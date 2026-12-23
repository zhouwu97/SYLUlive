package handlers

import (
	"bytes"
	"context"
	"crypto/aes"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"time"

	"shenliyuan/internal/models"
)

const (
	defaultGraduateProviderURL = "https://yjsgl.sylu.edu.cn"
	graduateProviderTimeout    = 15 * time.Second
	graduateMaxResponseBytes   = 4 * 1024 * 1024
	graduateAESKey             = "southsoft12345!#"
	graduateUserAgent          = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/152.0.0.0 Safari/537.36"
)

var graduateValidatedSessionPrefix = regexp.MustCompile(`^/\(S\([A-Za-z0-9_-]{1,128}\)\)$`)

// GraduateAcademicIdentityProvider 是研究生 SouthSoft/GMIS 协议的最小身份验证实现。
type GraduateAcademicIdentityProvider struct {
	baseURL   *url.URL
	transport http.RoundTripper
}

// SetLoopbackTunnel 仅替换学校的 TCP 出口，HTTPS 域名、SNI 和证书校验仍由原请求决定。
// 隧道只允许本机端口，且不能承载其他目标，避免配置意外变成通用代理。
func (p *GraduateAcademicIdentityProvider) SetLoopbackTunnel(address string) error {
	host, port, err := net.SplitHostPort(address)
	if err != nil || net.ParseIP(host) == nil || !net.ParseIP(host).IsLoopback() || port == "0" {
		return errors.New("研究生教务隧道必须使用本机 IP 和有效端口")
	}
	if _, err := net.LookupPort("tcp", port); err != nil {
		return errors.New("研究生教务隧道端口无效")
	}
	if p.baseURL.String() != defaultGraduateProviderURL {
		return errors.New("研究生教务隧道只允许固定学校域名")
	}
	transport := http.DefaultTransport.(*http.Transport).Clone()
	transport.Proxy = nil
	dialer := &net.Dialer{Timeout: graduateProviderTimeout, KeepAlive: 30 * time.Second}
	transport.DialContext = func(ctx context.Context, network, target string) (net.Conn, error) {
		if target != "yjsgl.sylu.edu.cn:443" {
			return nil, errors.New("研究生教务隧道拒绝非学校目标")
		}
		return dialer.DialContext(ctx, network, address)
	}
	p.transport = transport
	return nil
}

// graduateProviderStageError 只携带固定阶段和 HTTP 状态，便于定位学校协议失败，
// 不把 URL、响应体、Cookie 或任何凭据带入日志。
type graduateProviderStageError struct {
	Stage  string
	Status int
}

func (e *graduateProviderStageError) Error() string {
	return "研究生教务 Provider 请求阶段失败"
}

func (e *graduateProviderStageError) Unwrap() error { return ErrAcademicProviderUnavailable }

func graduateProviderUnavailable(stage string, status int) error {
	return &graduateProviderStageError{Stage: stage, Status: status}
}

// NewGraduateAcademicIdentityProvider 创建真实研究生学校协议 Provider。
// URL 为空时使用实测的学校域名；不把账号、密码或 Cookie 放入配置和数据库。
func NewGraduateAcademicIdentityProvider(rawBaseURL string) (*GraduateAcademicIdentityProvider, error) {
	if strings.TrimSpace(rawBaseURL) == "" {
		rawBaseURL = defaultGraduateProviderURL
	}
	parsed, err := url.Parse(strings.TrimRight(strings.TrimSpace(rawBaseURL), "/"))
	if err != nil || parsed.Scheme != "https" || parsed.Host == "" || parsed.User != nil || parsed.Path != "" {
		return nil, errors.New("研究生教务 Provider URL 必须是无路径 HTTPS 地址")
	}
	return &GraduateAcademicIdentityProvider{baseURL: parsed}, nil
}

func (p *GraduateAcademicIdentityProvider) ProviderID() models.AcademicProviderID {
	return models.AcademicProviderGraduate
}

// fetchGraduateProfile 先走探针确认成功的 GET；学校不同版本若只接受 POST，
// 则用同一 Cookie 和同源地址回退空表单 POST。HTML 登录页代表会话过期，
// 需要客户端重新登录学校，不能把它当成可信 profile。
func (p *GraduateAcademicIdentityProvider) fetchGraduateProfile(ctx context.Context, client *http.Client, endpoint, referer string) (AcademicVerifiedProfile, error) {
	var firstErr error
	getRequest, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint+"?_="+fmt.Sprintf("%d", time.Now().UnixMilli()), nil)
	if err == nil {
		setGraduateRequestHeaders(getRequest)
		getRequest.Header.Set("Referer", referer)
		response, requestErr := client.Do(getRequest)
		if requestErr == nil {
			body, readErr := readGraduateResponseBody(response)
			statusOK := response.StatusCode >= 200 && response.StatusCode < 300
			response.Body.Close()
			if readErr == nil && statusOK {
				profile, parseErr := parseGraduateProfileResponse(body)
				if parseErr == nil {
					return profile, nil
				}
				if graduateHTMLResponse(body) {
					firstErr = ErrAcademicChallengeRejected
				} else {
					firstErr = graduateProviderUnavailable("profile_get_decode", response.StatusCode)
				}
			} else {
				stage := "profile_get_status"
				if readErr != nil {
					stage = "profile_get_read"
				}
				firstErr = graduateProviderUnavailable(stage, response.StatusCode)
			}
		} else {
			firstErr = graduateProviderUnavailable("profile_get_transport", 0)
		}
	} else {
		firstErr = graduateProviderUnavailable("profile_get_request", 0)
	}

	postRequest, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(nil))
	if err != nil {
		return AcademicVerifiedProfile{}, firstErr
	}
	setGraduateRequestHeaders(postRequest)
	postRequest.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	postRequest.Header.Set("X-Requested-With", "XMLHttpRequest")
	postRequest.Header.Set("Referer", referer)
	response, err := client.Do(postRequest)
	if err != nil {
		if firstErr == nil || errors.Is(firstErr, ErrAcademicProviderUnavailable) {
			return AcademicVerifiedProfile{}, graduateProviderUnavailable("profile_post_transport", 0)
		}
		return AcademicVerifiedProfile{}, firstErr
	}
	body, readErr := readGraduateResponseBody(response)
	statusOK := response.StatusCode >= 200 && response.StatusCode < 300
	response.Body.Close()
	if readErr != nil || !statusOK {
		if firstErr == nil || errors.Is(firstErr, ErrAcademicProviderUnavailable) {
			stage := "profile_post_status"
			if readErr != nil {
				stage = "profile_post_read"
			}
			return AcademicVerifiedProfile{}, graduateProviderUnavailable(stage, response.StatusCode)
		}
		return AcademicVerifiedProfile{}, firstErr
	}
	profile, parseErr := parseGraduateProfileResponse(body)
	if parseErr == nil {
		return profile, nil
	}
	if graduateHTMLResponse(body) {
		return AcademicVerifiedProfile{}, ErrAcademicChallengeRejected
	}
	if firstErr == nil || errors.Is(firstErr, ErrAcademicProviderUnavailable) {
		return AcademicVerifiedProfile{}, graduateProviderUnavailable("profile_post_decode", response.StatusCode)
	}
	return AcademicVerifiedProfile{}, firstErr
}

func graduateHTMLResponse(body []byte) bool {
	trimmed := strings.TrimSpace(strings.ToLower(string(body)))
	return strings.HasPrefix(trimmed, "<!doctype html") || strings.HasPrefix(trimmed, "<html") || strings.Contains(trimmed, "<title>登录")
}

func setGraduateRequestHeaders(request *http.Request) {
	request.Header.Set("User-Agent", graduateUserAgent)
	request.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")
}

func (p *GraduateAcademicIdentityProvider) newClient(jar http.CookieJar) *http.Client {
	baseOrigin := p.baseURL
	transport := http.DefaultTransport
	if p.transport != nil {
		transport = p.transport
	}
	return &http.Client{Jar: jar, Timeout: graduateProviderTimeout, Transport: transport, CheckRedirect: func(request *http.Request, via []*http.Request) error {
		if !sameGraduateOrigin(baseOrigin, request.URL) {
			return errors.New("研究生教务重定向跨源")
		}
		if len(via) >= 5 {
			return errors.New("研究生教务重定向过多")
		}
		return nil
	}}
}

func (p *GraduateAcademicIdentityProvider) endpoint(path string) string {
	return p.endpointWithPrefix("", path)
}

func (p *GraduateAcademicIdentityProvider) endpointWithPrefix(prefix, path string) string {
	prefix = strings.TrimRight(strings.TrimSpace(prefix), "/")
	if prefix != "" && !strings.HasPrefix(prefix, "/") {
		prefix = "/" + prefix
	}
	if prefix != "" && !graduateValidatedSessionPrefix.MatchString(prefix) {
		return ""
	}
	endpoint := *p.baseURL
	endpoint.Path = strings.TrimRight(endpoint.Path, "/") + prefix + "/" + strings.TrimLeft(path, "/")
	endpoint.RawPath, endpoint.RawQuery, endpoint.Fragment = "", "", ""
	// 学校的 ASP.NET 会话路径使用字面括号，保留该格式以免会话失效。
	endpoint.RawPath = strings.ReplaceAll(strings.ReplaceAll(endpoint.EscapedPath(), "%28", "("), "%29", ")")
	return endpoint.String()
}

func readGraduateResponseBody(response *http.Response) ([]byte, error) {
	if response == nil || response.Body == nil {
		return nil, errors.New("空学校响应")
	}
	body, err := io.ReadAll(io.LimitReader(response.Body, graduateMaxResponseBytes+1))
	if err != nil {
		return nil, err
	}
	if len(body) > graduateMaxResponseBytes {
		return nil, errors.New("学校响应过大")
	}
	return body, nil
}

func sameGraduateOrigin(expected, actual *url.URL) bool {
	return expected != nil && actual != nil && expected.Scheme == actual.Scheme && strings.EqualFold(expected.Host, actual.Host)
}

func decodeGraduateValue(body []byte) (interface{}, error) {
	text := strings.TrimSpace(string(body))
	var direct interface{}
	if json.Unmarshal([]byte(text), &direct) == nil {
		if encoded, ok := direct.(string); ok {
			text = encoded
		} else {
			return direct, nil
		}
	}
	decoded, err := base64.StdEncoding.DecodeString(text)
	if err != nil || len(decoded) == 0 || len(decoded)%aes.BlockSize != 0 {
		return nil, errors.New("学校响应不是 JSON 或 AES 密文")
	}
	block, err := aes.NewCipher([]byte(graduateAESKey))
	if err != nil {
		return nil, err
	}
	plain := make([]byte, len(decoded))
	for offset := 0; offset < len(decoded); offset += aes.BlockSize {
		block.Decrypt(plain[offset:offset+aes.BlockSize], decoded[offset:offset+aes.BlockSize])
	}
	if len(plain) == 0 {
		return nil, errors.New("学校响应为空")
	}
	padding := int(plain[len(plain)-1])
	if padding < 1 || padding > aes.BlockSize || padding > len(plain) {
		return nil, errors.New("学校响应填充无效")
	}
	for _, value := range plain[len(plain)-padding:] {
		if int(value) != padding {
			return nil, errors.New("学校响应填充无效")
		}
	}
	var result interface{}
	if err := json.Unmarshal(plain[:len(plain)-padding], &result); err != nil {
		return nil, err
	}
	return result, nil
}

func parseGraduateProfile(body []byte) (AcademicVerifiedProfile, error) {
	var rows []map[string]interface{}
	if err := json.Unmarshal(body, &rows); err != nil {
		return AcademicVerifiedProfile{}, err
	}
	if len(rows) != 1 {
		return AcademicVerifiedProfile{}, errors.New("研究生 profile 数量不是唯一一条")
	}
	row := rows[0]
	studentID := strings.TrimSpace(fmt.Sprint(row["xh"]))
	if studentID == "" || studentID == "<nil>" {
		return AcademicVerifiedProfile{}, errors.New("研究生 profile 缺少 xh")
	}
	name := strings.TrimSpace(fmt.Sprint(row["xm"]))
	if name == "<nil>" {
		name = ""
	}
	return AcademicVerifiedProfile{ProviderID: models.AcademicProviderGraduate, StudentID: studentID, Name: name}, nil
}

func parseGraduateProfileResponse(body []byte) (AcademicVerifiedProfile, error) {
	value, err := decodeGraduateValue(body)
	if err != nil {
		return AcademicVerifiedProfile{}, err
	}
	rows, ok := value.([]interface{})
	if !ok {
		return AcademicVerifiedProfile{}, errors.New("研究生 profile 不是 JSON 数组")
	}
	encoded, err := json.Marshal(rows)
	if err != nil {
		return AcademicVerifiedProfile{}, err
	}
	return parseGraduateProfile(encoded)
}
