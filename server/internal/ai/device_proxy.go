package ai

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"regexp"
	"strconv"
	"time"

	"shenliyuan/internal/models"
)

type deviceMeter struct {
	usage    *models.AIUsageRecord
	output   bool
	finished bool
}

type deviceMessage struct {
	Content   string            `json:"content"`
	Reasoning string            `json:"reasoning_content"`
	Thought   string            `json:"reasoning"`
	Refusal   string            `json:"refusal"`
	Tools     []json.RawMessage `json:"tool_calls"`
}

func (m deviceMessage) hasOutput() bool {
	return m.Content != "" || m.Reasoning != "" || m.Thought != "" || m.Refusal != "" || len(m.Tools) > 0
}

func (m *deviceMeter) observe(data []byte) {
	if bytes.Equal(data, []byte("[DONE]")) {
		m.finished = true
		return
	}
	var chunk struct {
		Error json.RawMessage `json:"error"`
		Usage *struct {
			Input   int `json:"prompt_tokens"`
			Output  int `json:"completion_tokens"`
			Details struct {
				Cached int `json:"cached_tokens"`
				Write  int `json:"cache_creation_tokens"`
			} `json:"prompt_tokens_details"`
		} `json:"usage"`
		Choices []struct {
			Message deviceMessage `json:"message"`
			Delta   deviceMessage `json:"delta"`
			Finish  string        `json:"finish_reason"`
		} `json:"choices"`
	}
	if json.Unmarshal(data, &chunk) != nil {
		m.usage.ErrorClass = "invalid_response"
		return
	}
	if u := chunk.Usage; u != nil {
		m.usage.InputTokens, m.usage.OutputTokens = u.Input, u.Output
		m.usage.CacheHitTokens, m.usage.CacheWriteTokens = u.Details.Cached, u.Details.Write
	}
	if len(chunk.Error) > 0 && string(chunk.Error) != "null" {
		m.usage.ErrorClass = "upstream_error"
		return
	}
	for _, choice := range chunk.Choices {
		m.output = m.output || choice.Message.hasOutput() || choice.Delta.hasOutput()
		m.finished = m.finished || choice.Finish != ""
	}
}

// 先转发每次 Read 的原始字节，再从旁路解析完整 data 行，保留 CRLF、注释和拆分的 JSON。
type streamWriter struct{ http.ResponseWriter }

func (w streamWriter) Write(p []byte) (int, error) {
	n, err := w.ResponseWriter.Write(p)
	if err == nil {
		err = http.NewResponseController(w.ResponseWriter).Flush()
	}
	return n, err
}

func (m *deviceMeter) stream(w http.ResponseWriter, body io.Reader) error {
	reader := bufio.NewReader(io.TeeReader(body, streamWriter{w}))
	for {
		line, err := reader.ReadBytes('\n')
		if data, ok := bytes.CutPrefix(line, []byte("data:")); ok {
			if data = bytes.TrimSpace(data); len(data) > 0 {
				m.observe(data)
			}
		}
		if err == io.EOF {
			return nil
		}
		if err != nil {
			return err
		}
	}
}

// 覆盖旧客户端会尝试移除强度重发的参数别名，避免把 reasoning_content 误判为强度。
var deviceEffortField = regexp.MustCompile(`(?i)reasoning[._ ]effort|\b(reasoning|thinking)\b|思考强度`)

func (a *DeviceAgent) Forward(ctx context.Context, w http.ResponseWriter, payload []byte, stream bool, usage *models.AIUsageRecord) bool {
	started := time.Now()
	defer func() { usage.LatencyMilliseconds = time.Since(started).Milliseconds() }()
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, a.cfg.AIBaseURL+"/chat/completions", bytes.NewReader(payload))
	if err != nil {
		usage.ErrorClass = "invalid_endpoint"
		return false
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+a.cfg.AIAPIKey)
	if stream {
		req.Header.Set("Accept", "text/event-stream")
	}
	resp, err := a.client.Do(req)
	if err != nil {
		usage.ErrorClass = deviceTransportError(ctx, err)
		return false
	}
	defer resp.Body.Close()
	meter := deviceMeter{usage: usage}
	w.Header().Set("Content-Type", resp.Header.Get("Content-Type"))
	w.Header().Set("Cache-Control", "no-store")
	status := resp.StatusCode
	if status == http.StatusTooManyRequests && resp.Header.Get("Retry-After") != "" {
		w.Header().Set("Retry-After", resp.Header.Get("Retry-After"))
	}
	if stream && status == http.StatusOK {
		w.Header().Set("X-Accel-Buffering", "no")
		err = meter.stream(w, resp.Body)
	} else {
		var body []byte
		body, err = io.ReadAll(resp.Body)
		if err == nil {
			// 内置模型必须能执行上限，不能去掉强度后依赖未知的网关默认值。
			if (status == http.StatusBadRequest || status == http.StatusUnprocessableEntity) && deviceEffortField.Match(body) {
				usage.ErrorClass = "agent_reasoning_unsupported"
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(http.StatusUnprocessableEntity)
				_, _ = io.WriteString(w, `{"code":"agent_reasoning_unsupported"}`)
				return false
			}
			meter.observe(body)
			meter.finished = true
			if status != http.StatusOK {
				usage.ErrorClass = "upstream_http_" + strconv.Itoa(status)
				meter.output = false
			}
			if len(body) > 0 || status != http.StatusOK {
				w.WriteHeader(status)
				_, err = w.Write(body)
			}
		}
	}
	switch {
	case err != nil:
		usage.ErrorClass = deviceTransportError(ctx, err)
	case usage.ErrorClass != "":
	case !meter.output:
		usage.ErrorClass = "empty_response"
	case !meter.finished:
		usage.ErrorClass = "incomplete_stream"
	}
	return meter.output
}

func deviceTransportError(ctx context.Context, err error) string {
	if ctx.Err() != nil {
		return "client_cancelled"
	}
	if errors.Is(err, context.DeadlineExceeded) {
		return "upstream_timeout"
	}
	return "upstream_io"
}
