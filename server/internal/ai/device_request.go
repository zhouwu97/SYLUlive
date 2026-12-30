package ai

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"image/jpeg"
	"regexp"
	"slices"
	"strings"
	"unicode/utf8"
)

type deviceArgument func(any) bool

func deviceInteger(minimum, maximum int64) deviceArgument {
	return func(value any) bool {
		number, _ := value.(json.Number)
		n, err := number.Int64()
		return err == nil && n >= minimum && n <= maximum
	}
}

func deviceText(maximum int) deviceArgument {
	return func(value any) bool {
		s, ok := value.(string)
		return ok && strings.TrimSpace(s) != "" && utf8.RuneCountInString(s) <= maximum
	}
}

func deviceEnum(options ...string) deviceArgument {
	return func(value any) bool {
		s, ok := value.(string)
		return ok && slices.Contains(options, s)
	}
}

var deviceColumn = deviceInteger(1, 100)

// 代理只接受已开放的只读参数。楼栋、设备身份和账号由本机业务页确定。
var deviceInputs = map[string]map[string]deviceArgument{
	"get_erke": {"year": deviceText(16), "category": deviceText(32), "query": deviceText(80), "offset": deviceInteger(0, 10000)},
	"get_laundry_status": {
		"floor": deviceInteger(1, 99), "position": deviceInteger(1, 99),
		"view": deviceEnum("status", "devices", "programs", "orders"),
	},
	"get_water_status":   {"floor": deviceInteger(1, 99), "position": deviceInteger(1, 99)},
	"get_dryer_status":   {"scan": func(v any) bool { _, ok := v.(bool); return ok }},
	"get_campus_polls":   {"sort": deviceEnum("latest", "ending"), "category": deviceEnum("all", "campus_life", "study", "activity", "other")},
	"get_lottery_status": {},
	"read_file":          {"part": deviceInteger(1, 50000), "offset": deviceInteger(0, 2000000), "view": deviceEnum("text", "overview")},
	"search_file":        {"part": deviceInteger(1, 50000), "query": deviceText(96)},
	"calculate":          {"expression": deviceText(256)},
	"search_policies":    {"query": deviceText(500)},
	"load_skill":         {"id": deviceText(64)},
	"file_stats":         {"value": deviceColumn, "group": deviceColumn},
	"file_table": {
		"columns": func(v any) bool {
			cols, ok := v.([]any)
			if !ok || len(cols) < 1 || len(cols) > 12 {
				return false
			}
			for _, col := range cols {
				if !deviceColumn(col) {
					return false
				}
			}
			return true
		},
		"offset": deviceInteger(0, 50000), "limit": deviceInteger(1, 200),
	},
	"_guga_invalid": {},
}

var deviceFieldName = strings.NewReplacer("_", "", "-", "")

// 问题、历史与文件共用客户端的格式边界。变量名、教材示例和普通数字不代表凭据。
var privateDevicePattern = regexp.MustCompile(`(?i)(?:^|[^a-z\d.-])(?:h5\.qiekj\.com|q\.ujing\.com\.cn|(?:i|cloud)\.hnkzy\.com|(?:www\.)?weimaqi\.net)/|` +
	`\bnqt\s*=\s*(?:\\?["'])?[a-f\d]{8}-(?:[a-f\d]{4}-){3}[a-f\d]{12}\b|` +
	`\bsk-(?:(?:proj|svcacct|admin)-[a-z\d_-]{32,}|[a-z\d]{32,})\b`)
var bearerHeader = regexp.MustCompile(`(?i)\bauthorization(?:\\?["'])?[ \t]*:[ \t]*(?:\\?["'])?bearer[ \t]+([a-z\d._~+/-]{16,})`)

func privateDeviceText(text string) bool {
	if privateDevicePattern.MatchString(text) {
		return true
	}
	// 教材会讨论认证方案。仅带有足够长且含数字的实际授权头才视为凭据。
	for _, header := range bearerHeader.FindAllStringSubmatch(text, -1) {
		if strings.ContainsAny(header[1], "0123456789") {
			return true
		}
	}
	return false
}

// 宿舍设备工具返回的结构化业务数据仍须去除设备序列号和标识符。
var dormIdentifier = regexp.MustCompile(`(?i)[a-f\d]{8}-(?:[a-f\d]{4}-){3}[a-f\d]{12}|(?:^|[^\d])\d{15,18}(?:$|[^\d])`)

// 保留图解引用、二课分类代码和历史回放外层，禁止透传业务对象中的凭据和设备标识。
func safeAgentData(data any, dorm bool) bool {
	switch v := data.(type) {
	case map[string]any:
		for raw, value := range v {
			key := deviceFieldName.Replace(strings.ToLower(raw))
			switch key {
			case "password", "cookie", "authorization", "apikey", "secret", "token", "accesstoken", "refreshtoken", "credential", "sessionid", "devicecode", "deviceid", "machinecode", "washercode", "qrcode", "nqt":
				return false
			case "code", "serial", "orderid", "orderno", "storeid", "payment", "deviceno", "devicename", "sn", "imei", "id", "phone", "mobile", "buildingid", "homeid", "userid":
				if dorm {
					return false
				}
			}
			if !safeAgentData(value, dorm) {
				return false
			}
		}
	case []any:
		for _, value := range v {
			if !safeAgentData(value, dorm) {
				return false
			}
		}
	case string:
		return !privateDeviceText(v) && (!dorm || (!strings.Contains(v, "://") && !dormIdentifier.MatchString(v)))
	case json.Number:
		return !dorm || !dormIdentifier.MatchString(v.String())
	}
	return true
}

func (a *DeviceAgent) allowsTool(name string) bool {
	return a.defaults.Tools[name] != "" || name == "load_skill" || name == "read_file" || name == "search_file" || (name == "calculate" && a.defaults.Calculate)
}

func decodeDeviceField(data []byte, target any) bool {
	d := json.NewDecoder(bytes.NewReader(data))
	d.UseNumber()
	d.DisallowUnknownFields()
	return d.Decode(target) == nil && len(bytes.TrimSpace(data[d.InputOffset():])) == 0
}

func validDeviceInput(name string, args map[string]any, schema bool) bool {
	if args == nil || !safeAgentData(args, false) {
		return false
	}
	rules, limited := deviceInputs[name]
	if !limited {
		return true
	}
	for key, value := range args {
		validate, ok := rules[key]
		if !ok || (!schema && !validate(value)) {
			return false
		}
	}
	switch name {
	case "file_stats":
		return args["value"] != nil
	case "file_table":
		return args["columns"] != nil
	case "calculate":
		if schema {
			field, _ := args["expression"].(map[string]any)
			return field["type"] == "string" && field["minLength"] == json.Number("1") && field["maxLength"] == json.Number("256")
		}
		return args["expression"] != nil
	case "read_file":
		if raw, exists := args["view"]; schema && exists {
			view, _ := raw.(map[string]any)
			options, _ := view["enum"].([]any)
			if view["type"] != "string" || len(options) == 0 {
				return false
			}
			for _, option := range options {
				if !rules["view"](option) {
					return false
				}
			}
		}
		return args["part"] != nil
	case "search_file", "search_policies":
		return args["query"] != nil
	case "load_skill":
		return args["id"] != nil
	}
	return true
}

func (a *DeviceAgent) validDeviceTools(fields map[string]json.RawMessage) bool {
	var tools []struct {
		Type     string         `json:"type"`
		Function ToolDefinition `json:"function"`
	}
	if raw, exists := fields["tools"]; exists && (!decodeDeviceField(raw, &tools) || tools == nil) {
		return false
	}
	seen := make(map[string]bool, len(tools))
	for _, tool := range tools {
		fn := tool.Function
		props, _ := fn.Parameters["properties"].(map[string]any)
		if tool.Type != "function" || seen[fn.Name] || !a.allowsTool(fn.Name) || privateDeviceText(fn.Description) ||
			fn.Parameters["type"] != "object" || fn.Parameters["additionalProperties"] != false || !validDeviceInput(fn.Name, props, true) {
			return false
		}
		seen[fn.Name] = true
	}
	if raw, ok := fields["tool_choice"]; ok {
		var choice string
		if json.Unmarshal(raw, &choice) == nil {
			return slices.Contains([]string{"auto", "none", "required"}, choice)
		}
		var selected struct {
			Type     string `json:"type"`
			Function struct {
				Name string `json:"name"`
			} `json:"function"`
		}
		return decodeDeviceField(raw, &selected) && selected.Type == "function" && seen[selected.Function.Name]
	}
	return true
}

func validDeviceContent(role string, content any) bool {
	if text, ok := content.(string); ok {
		return !privateDeviceText(text)
	}
	parts, ok := content.([]any)
	if !ok || len(parts) == 0 || role != "user" {
		return false
	}
	for _, part := range parts {
		obj, _ := part.(map[string]any)
		if len(obj) != 2 {
			return false
		}
		switch obj["type"] {
		case "text":
			text, ok := obj["text"].(string)
			if !ok || privateDeviceText(text) {
				return false
			}
		case "image_url":
			img, _ := obj["image_url"].(map[string]any)
			url, _ := img["url"].(string)
			b64, ok := strings.CutPrefix(url, "data:image/jpeg;base64,")
			if len(img) != 1 || !ok {
				return false
			}
			data, err := base64.StdEncoding.DecodeString(b64)
			if err != nil {
				return false
			}
			info, err := jpeg.DecodeConfig(bytes.NewReader(data))
			if err != nil || info.Width < 1 || info.Height < 1 || info.Width > 4096 || info.Height > 4096 {
				return false
			}
		default:
			return false
		}
	}
	return true
}

func validDeviceResult(tool string, content any) bool {
	text, ok := content.(string)
	if !ok {
		return false
	}
	var result any
	if !decodeDeviceField([]byte(text), &result) {
		return false
	}
	switch result.(type) {
	case map[string]any, []any:
	default:
		return false
	}
	if tool == "calculate" {
		obj, _ := result.(map[string]any)
		if message, ok := obj["error"].(string); ok {
			return len(obj) == 1 && deviceText(256)(message) && safeAgentData(message, false)
		}
		n, _ := obj["value"].(json.Number)
		value, err := n.Float64()
		if err != nil || value < -1e100 || value > 1e100 || (value != 0 && value > -1e-100 && value < 1e-100) {
			return false
		}
		// 可视化和本轮复用会在数值旁附带引用或来源提示。
		for key, field := range obj {
			switch key {
			case "value":
			case "figure_ref", "reminder":
				if !deviceText(256)(field) {
					return false
				}
			case "reused":
				if field != true {
					return false
				}
			default:
				return false
			}
		}
	}
	if tool == "_guga_invalid" {
		obj, _ := result.(map[string]any)
		message, _ := obj["error"].(string)
		return len(obj) == 1 && message != "" && !privateDeviceText(message)
	}
	dorm := tool == "get_laundry_status" || tool == "get_dryer_status" || tool == "get_water_status"
	return safeAgentData(result, dorm)
}

// 收尾请求会撤下工具，历史也会重建调用编号。按消息内的调用配对检查，不要求再次开放该工具。
func (a *DeviceAgent) ValidRequest(fields map[string]json.RawMessage) bool {
	if raw, ok := fields["temperature"]; ok {
		var temperature *float64
		if json.Unmarshal(raw, &temperature) != nil || temperature == nil || *temperature < 0 || *temperature > 2 {
			return false
		}
	}
	for _, key := range []string{"max_tokens", "max_completion_tokens"} {
		if raw, ok := fields[key]; ok {
			var count int
			if json.Unmarshal(raw, &count) != nil || count <= 0 || count > a.defaults.Budget.ContextTokens {
				return false
			}
		}
	}
	var messages []struct {
		Role      string            `json:"role"`
		Content   any               `json:"content"`
		Reasoning string            `json:"reasoning_content"`
		Calls     []ToolCallMessage `json:"tool_calls"`
		ID        string            `json:"tool_call_id"`
	}
	if !a.validDeviceTools(fields) || !decodeDeviceField(fields["messages"], &messages) || len(messages) == 0 {
		return false
	}
	pending := map[string]string{}
	for _, m := range messages {
		if m.Reasoning != "" && (m.Role != "assistant" || privateDeviceText(m.Reasoning)) {
			return false
		}
		if m.Role == "tool" {
			name, ok := pending[m.ID]
			if !ok || len(m.Calls) != 0 || !validDeviceResult(name, m.Content) {
				return false
			}
			delete(pending, m.ID)
			continue
		}
		if len(pending) != 0 || m.ID != "" || (m.Role != "user" && m.Role != "system" && m.Role != "assistant") ||
			(m.Role != "assistant" && len(m.Calls) != 0) || len(m.Calls) > a.defaults.Budget.MaxToolsPerRound {
			return false
		}
		if (m.Content != nil || len(m.Calls) == 0) && !validDeviceContent(m.Role, m.Content) {
			return false
		}
		for _, call := range m.Calls {
			name, input := call.Function.Name, []byte(call.Function.Arguments)
			var args map[string]any
			if call.ID == "" || pending[call.ID] != "" || call.Type != "function" ||
				(!a.allowsTool(name) && name != "_guga_invalid") ||
				!decodeDeviceField(input, &args) || !validDeviceInput(name, args, false) {
				return false
			}
			pending[call.ID] = name
		}
	}
	return len(pending) == 0
}
