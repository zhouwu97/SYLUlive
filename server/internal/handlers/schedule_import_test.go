package handlers

import (
	"bytes"
	"encoding/json"
	"image"
	"image/png"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"
	"shenliyuan/internal/ai"
	"shenliyuan/internal/middleware"
)

const scheduleImportPath = "/api/ai/schedule-import"

func TestScheduleImportTextAndClassImage(t *testing.T) {
	notice := "明天11月30日实验【数据整理实训】，第1-12节，实验楼B206。"
	relativeNotice := "下周三上午八点五十五到十点四十五上数据整理实训，实验楼B206。"
	inconsistentNotice := "不一致的模型输出夹具"
	note := "考试时间段自行去考试"
	firstCourse := ai.ScheduleImportCourse{
		Name: "数据整理实训", Date: "2026-11-30", StartSection: 1, EndSection: 12,
		Location: "实验楼B206", Note: note, Weeks: []int{},
	}
	classCourse := ai.ScheduleImportCourse{
		Name: "数据整理实训", Weekday: 2, StartSection: 3, EndSection: 4,
		Weeks: []int{1, 3, 5},
	}
	nextWeek := 1
	relativeCourse := ai.ScheduleImportCourse{
		Name: "数据整理实训", Weekday: 3, Weeks: []int{},
		RelativeWeekOffset: &nextWeek, StartTime: "8:55", EndTime: "10:45", Location: "实验楼B206",
	}
	resolvedCourse := relativeCourse
	resolvedCourse.Date, resolvedCourse.Weekday, resolvedCourse.RelativeWeekOffset = "2026-12-02", 0, nil
	resolvedCourse.StartTime = "08:55"
	type requestMessage struct {
		Role    string          `json:"role"`
		Content json.RawMessage `json:"content"`
	}
	upstream := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Model          string           `json:"model"`
			Store          *bool            `json:"store"`
			ResponseFormat json.RawMessage  `json:"response_format"`
			Messages       []requestMessage `json:"messages"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil || len(body.Messages) != 2 {
			t.Error("未收到有效的模型输入")
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		if r.URL.Path != "/v1/chat/completions" || r.Header.Get("Authorization") != "Bearer fixture-key" ||
			body.Model != "gpt-6.2-sol" || body.Store == nil || *body.Store ||
			!bytes.Contains(body.ResponseFormat, []byte(`"strict":true`)) ||
			body.Messages[0].Role != "system" || body.Messages[1].Role != "user" {
			t.Error("上游请求没有使用预期的鉴权、模型和结构化输出")
		}
		var system string
		_ = json.Unmarshal(body.Messages[0].Content, &system)
		if !strings.Contains(system, "北京时间参考日期：2026-11-29") ||
			!strings.Contains(system, "明天 2026-11-30") || !strings.Contains(system, "本周一 2026-11-23") {
			t.Error("未按北京时间参考日期生成自然日及自然周基准")
		}
		result := ai.ScheduleImportResult{Courses: []ai.ScheduleImportCourse{}, Classes: []string{}}
		var text string
		if err := json.Unmarshal(body.Messages[1].Content, &text); err == nil {
			if strings.Contains(system, "19999901") {
				t.Error("文字请求输入混入了班级")
			}
			switch text {
			case notice:
				result.Courses = append(result.Courses, firstCourse)
			case relativeNotice:
				result.Courses = append(result.Courses, relativeCourse)
			case inconsistentNotice:
				inconsistentCourse := relativeCourse
				inconsistentCourse.Date = "2026-11-30"
				result.Courses = append(result.Courses, inconsistentCourse)
			default:
				t.Error("未收到预期的课程通知")
			}
		} else {
			user := string(body.Messages[1].Content)
			if !strings.Contains(user, "data:image/png;base64,") || !strings.Contains(user, "补充说明") {
				t.Error("图片与文字未共同提交给模型")
			}
			if strings.Contains(system, `"19999901班"`) {
				result.Courses = append(result.Courses, classCourse)
			} else {
				result.Classes = []string{"19999901班", "19999902班"}
			}
		}
		extracted, _ := json.Marshal(result)
		_ = json.NewEncoder(w).Encode(gin.H{
			"choices": []gin.H{{"message": gin.H{"content": string(extracted)}}},
		})
	}))
	defer upstream.Close()

	importer, err := ai.NewScheduleImporter(upstream.URL+"/v1", "fixture-key", "gpt-6.2-sol", upstream.Client())
	require.NoError(t, err)
	router := gin.New()
	router.POST(scheduleImportPath, func(c *gin.Context) { c.Set("user_id", uint(1)) }, NewScheduleImportHandler(importer))
	var img bytes.Buffer
	require.NoError(t, png.Encode(&img, image.NewRGBA(image.Rect(0, 0, 32, 32))))
	for _, test := range []struct {
		name    string
		text    string
		class   string
		img     []byte
		courses []ai.ScheduleImportCourse
		classes []string
		bad     bool
	}{
		{name: "文字", text: notice, courses: []ai.ScheduleImportCourse{firstCourse}},
		{name: "周日识别下周三并规范化钟点", text: relativeNotice, courses: []ai.ScheduleImportCourse{resolvedCourse}},
		{name: "拒绝同时提供绝对和相对日期", text: inconsistentNotice, bad: true},
		{name: "图片与补充文字", text: "补充说明", img: img.Bytes(), classes: []string{"19999901班", "19999902班"}},
		{name: "选班后识别", text: "补充说明", img: img.Bytes(), class: "19999901班", courses: []ai.ScheduleImportCourse{classCourse}},
	} {
		t.Run(test.name, func(t *testing.T) {
			w := httptest.NewRecorder()
			router.ServeHTTP(w, scheduleImportRequest(t, test.text, test.class, test.img))
			if test.bad {
				require.Equal(t, http.StatusBadGateway, w.Code, w.Body.String())
				return
			}
			require.Equal(t, http.StatusOK, w.Code, w.Body.String())
			require.Equal(t, "no-store", w.Header().Get("Cache-Control"))
			var response ai.ScheduleImportResult
			require.NoError(t, json.Unmarshal(w.Body.Bytes(), &response))
			require.ElementsMatch(t, test.courses, response.Courses)
			require.ElementsMatch(t, test.classes, response.Classes)
		})
	}
}

func TestScheduleImportBoundaryAndQuota(t *testing.T) {
	upstream := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(`{"choices":[{"message":{"content":"{\"courses\":[],\"classes\":[]}"}}]}`))
	}))
	defer upstream.Close()
	importer, err := ai.NewScheduleImporter(upstream.URL, "fixture-key", "gpt-6.2-sol", upstream.Client())
	require.NoError(t, err)

	anonymous := gin.New()
	anonymous.POST(scheduleImportPath, middleware.AuthMiddleware(nil, "test-secret"), NewScheduleImportHandler(importer))
	unauthorized := httptest.NewRecorder()
	anonymous.ServeHTTP(unauthorized, scheduleImportRequest(t, "文字", "", nil))
	require.Equal(t, http.StatusUnauthorized, unauthorized.Code)

	router := gin.New()
	router.Use(middleware.RequestBodyLimitMiddleware(1<<20, middleware.BodyLimitRule{
		Prefix: scheduleImportPath, Limit: ScheduleImportBodyLimit,
	}))
	router.POST(scheduleImportPath, func(c *gin.Context) { c.Set("user_id", uint(1)) },
		middleware.ScheduleImportRateLimit(), NewScheduleImportHandler(importer))
	for _, test := range []struct {
		request *http.Request
		code    int
	}{
		{scheduleImportRequest(t, "", "", nil), http.StatusBadRequest},
		{scheduleImportRequest(t, "文字", "", []byte("invalid")), http.StatusBadRequest},
		{scheduleImportRequest(t, "文字", "第一行\n第二行", nil), http.StatusBadRequest},
		{scheduleImportRequest(t, "文字", "", make([]byte, ScheduleImportBodyLimit)), http.StatusRequestEntityTooLarge},
		{scheduleImportRequest(t, "文字", "", nil), http.StatusUnprocessableEntity},
	} {
		w := httptest.NewRecorder()
		router.ServeHTTP(w, test.request)
		require.Equal(t, test.code, w.Code, w.Body.String())
	}
	for i := 0; i < 4; i++ {
		w := httptest.NewRecorder()
		router.ServeHTTP(w, scheduleImportRequest(t, "文字", "", nil))
		require.Equal(t, http.StatusUnprocessableEntity, w.Code)
	}
	limited := httptest.NewRecorder()
	router.ServeHTTP(limited, scheduleImportRequest(t, "文字", "", nil))
	require.Equal(t, http.StatusTooManyRequests, limited.Code)
	require.NotEmpty(t, limited.Header().Get("Retry-After"))
}

func scheduleImportRequest(t *testing.T, text, classLabel string, img []byte) *http.Request {
	t.Helper()
	var body bytes.Buffer
	form := multipart.NewWriter(&body)
	require.NoError(t, form.WriteField("text", text))
	require.NoError(t, form.WriteField("reference_date", "2026-11-29"))
	if classLabel != "" {
		require.NoError(t, form.WriteField("class_label", classLabel))
	}
	if img != nil {
		file, err := form.CreateFormFile("image", "fixture.png")
		require.NoError(t, err)
		_, err = file.Write(img)
		require.NoError(t, err)
	}
	require.NoError(t, form.Close())
	r := httptest.NewRequest(http.MethodPost, scheduleImportPath, &body)
	r.Header.Set("Content-Type", form.FormDataContentType())
	return r
}

func TestExamImportTextImageAndBoundary(t *testing.T) {
	const path = "/api/ai/exam-import"
	var modelReply string
	upstream := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Messages []struct {
				Content json.RawMessage `json:"content"`
			} `json:"messages"`
			ResponseFormat json.RawMessage `json:"response_format"`
			Store          bool            `json:"store"`
		}
		require.NoError(t, json.NewDecoder(r.Body).Decode(&body))
		require.Contains(t, string(body.ResponseFormat), `"name":"exam_import"`)
		require.False(t, body.Store)
		require.Contains(t, string(body.Messages[0].Content), "考试安排提取器")
		if strings.Contains(string(body.Messages[1].Content), "image_url") {
			require.Contains(t, string(body.Messages[1].Content), "data:image/png;base64,")
		}
		_ = json.NewEncoder(w).Encode(gin.H{"choices": []gin.H{{"message": gin.H{"content": modelReply}}}})
	}))
	defer upstream.Close()
	importer, err := ai.NewScheduleImporter(upstream.URL, "fixture-key", "gpt-6.2-sol", upstream.Client())
	require.NoError(t, err)
	router := gin.New()
	router.Use(middleware.RequestBodyLimitMiddleware(1<<20, middleware.BodyLimitRule{Prefix: path, Limit: ScheduleImportBodyLimit}))
	router.POST(path, func(c *gin.Context) { c.Set("user_id", uint(1)) }, NewExamImportHandler(importer))
	var img bytes.Buffer
	require.NoError(t, png.Encode(&img, image.NewRGBA(image.Rect(0, 0, 32, 32))))
	valid := `{"exams":[{"name":"高等数学","date":"2027-01-06","start_time":"9:00","end_time":"11:00","location":"A101"}],"classes":[]}`
	for _, test := range []struct {
		name, reply, class string
		image              []byte
		code               int
	}{
		{name: "文字考试保留跨年与精确钟点", reply: valid, code: 200},
		{name: "图片和补充说明", reply: valid, image: img.Bytes(), code: 200},
		{name: "分班候选", reply: `{"exams":[],"classes":["测试一班","测试二班"]}`, image: img.Bytes(), code: 200},
		{name: "班级筛选", reply: valid, class: "测试二班", image: img.Bytes(), code: 200},
		{name: "缺失时刻不补造", reply: strings.Replace(valid, `"end_time":"11:00"`, `"end_time":""`, 1), code: 200},
		{name: "无考试", reply: `{"exams":[],"classes":[]}`, code: 422},
		{name: "畸形日期", reply: strings.Replace(valid, "2027-01-06", "2027-02-30", 1), code: 502},
		{name: "结束早于开始", reply: strings.Replace(valid, "11:00", "08:00", 1), code: 502},
		{name: "无效钟点", reply: strings.Replace(valid, "11:00", "25:00", 1), code: 502},
		{name: "重复班级", reply: `{"exams":[],"classes":["测试一班","测试一班"]}`, code: 502},
		{name: "已选班级仍返回候选", reply: `{"exams":[],"classes":["测试一班","测试二班"]}`, class: "测试一班", code: 502},
		{name: "无效图片", reply: valid, image: []byte("invalid"), code: 400},
	} {
		t.Run(test.name, func(t *testing.T) {
			modelReply = test.reply
			request := scheduleImportRequest(t, "考试通知补充说明", test.class, test.image)
			request.URL.Path = path
			w := httptest.NewRecorder()
			router.ServeHTTP(w, request)
			require.Equal(t, test.code, w.Code, w.Body.String())
			require.Equal(t, "no-store", w.Header().Get("Cache-Control"))
			if test.code == 200 && strings.Contains(test.reply, `"start_time"`) {
				var result ai.ExamImportResult
				require.NoError(t, json.Unmarshal(w.Body.Bytes(), &result))
				require.Equal(t, "09:00", result.Exams[0].StartTime)
			}
		})
	}
	unavailable := gin.New()
	unavailable.POST(path, func(c *gin.Context) { c.Set("user_id", uint(1)) }, NewExamImportHandler(nil))
	w := httptest.NewRecorder()
	r := scheduleImportRequest(t, "文字", "", nil)
	r.URL.Path = path
	unavailable.ServeHTTP(w, r)
	require.Equal(t, 503, w.Code)
	require.Contains(t, w.Body.String(), "exam_import_unavailable")
	anonymous := gin.New()
	anonymous.POST(path, middleware.AuthMiddleware(nil, "fixture-secret"), NewExamImportHandler(importer))
	w = httptest.NewRecorder()
	r = scheduleImportRequest(t, "文字", "", nil)
	r.URL.Path = path
	anonymous.ServeHTTP(w, r)
	require.Equal(t, 401, w.Code)
	limited := gin.New()
	limited.POST(path, func(c *gin.Context) { c.Set("user_id", uint(2)) }, middleware.ExamImportRateLimit(), NewExamImportHandler(nil))
	for i := 0; i < 9; i++ {
		w = httptest.NewRecorder()
		r = scheduleImportRequest(t, "文字", "", nil)
		r.URL.Path = path
		limited.ServeHTTP(w, r)
		if i < 8 {
			require.Equal(t, 503, w.Code)
		} else {
			require.Equal(t, 429, w.Code)
			require.NotEmpty(t, w.Header().Get("Retry-After"))
		}
	}
}
