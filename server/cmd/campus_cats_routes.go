package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"shenliyuan/internal/middleware"
)

const (
	catPhotoLimit  = 9 << 20
	catJobLifetime = 30 * time.Minute
	catUserLimit   = 6
)

var (
	catJobID      = regexp.MustCompile(`^cats-[0-9a-f]{32}$`)
	catPublicPath = regexp.MustCompile(`^/(api/(home|cats/[0-9]{1,18})|media/(crop|thumb)/[0-9]{1,18}\.jpg)$`)
)

type catJob struct {
	id, state string
	user      uint
	created   time.Time
	result    json.RawMessage
	photo     []byte
}

type campusCatsRoutes struct {
	base, token           string
	atlasHTTP, visionHTTP *http.Client
	mu                    sync.Mutex
	jobs                  map[string]*catJob
	queue                 chan *catJob
	uploading             int
}

func registerCampusCatsRoutes(r *gin.Engine, db *gorm.DB, jwtSecret string) {
	base := strings.TrimRight(strings.TrimSpace(os.Getenv("CAMPUS_CATS_INTERNAL_URL")), "/")
	token := strings.TrimSpace(os.Getenv("CAMPUS_CATS_SERVICE_TOKEN"))
	if base == "" || token == "" {
		return
	}
	upstream, err := url.Parse(base)
	if err != nil || upstream.Host == "" || upstream.User != nil ||
		upstream.Path != "" || upstream.RawQuery != "" || upstream.Fragment != "" ||
		(upstream.Scheme != "http" && upstream.Scheme != "https") {
		log.Print("Campus cats disabled: invalid internal service URL")
		return
	}
	noRedirect := func(_ *http.Request, _ []*http.Request) error { return http.ErrUseLastResponse }
	h := &campusCatsRoutes{
		base: base, token: token,
		atlasHTTP:  &http.Client{Timeout: 8 * time.Second, CheckRedirect: noRedirect},
		visionHTTP: &http.Client{Timeout: 110 * time.Second, CheckRedirect: noRedirect},
		jobs:       make(map[string]*catJob), queue: make(chan *catJob, 4),
	}
	go h.work()
	r.GET("/cats/*path", h.public)
	r.HEAD("/cats/*path", h.public)
	group := r.Group("/api/campus-cats/recognitions", middleware.AuthMiddleware(db, jwtSecret))
	group.GET("/latest", h.latest)
	group.GET("/:id", h.get)
	group.PUT("/:id", h.submit)
	ballots := r.Group("/api/campus-cats/ballots", middleware.AuthMiddleware(db, jwtSecret))
	ballots.GET("", h.ballots)
	ballots.GET("/:id/photo", h.ballotPhoto)
	ballots.POST("/:id/vote", h.vote)
}

func (h *campusCatsRoutes) public(c *gin.Context) {
	path := c.Param("path")
	if !catPublicPath.MatchString(path) {
		c.Status(http.StatusNotFound)
		return
	}
	req, err := http.NewRequestWithContext(c.Request.Context(), c.Request.Method, h.base+path, nil)
	if err != nil {
		c.Status(http.StatusBadGateway)
		return
	}
	response, err := h.atlasHTTP.Do(req)
	if err != nil {
		c.Status(http.StatusBadGateway)
		return
	}
	defer response.Body.Close()
	if response.StatusCode >= 300 && response.StatusCode < 400 {
		c.Status(http.StatusBadGateway)
		return
	}
	for _, name := range []string{"Content-Type", "Content-Length", "Cache-Control", "X-Content-Type-Options"} {
		if value := response.Header.Get(name); value != "" {
			c.Header(name, value)
		}
	}
	c.Status(response.StatusCode)
	if c.Request.Method != http.MethodHead {
		_, _ = io.Copy(c.Writer, response.Body)
	}
}

func (h *campusCatsRoutes) lookup(c *gin.Context, latest bool) {
	user, id := c.GetUint("user_id"), c.Param("id")
	h.mu.Lock()
	var found *catJob
	if latest {
		for _, job := range h.jobs {
			if job.user == user && time.Since(job.created) < catJobLifetime &&
				(found == nil || job.created.After(found.created)) {
				found = job
			}
		}
	} else {
		job := h.jobs[catJobKey(user, id)]
		if job != nil && time.Since(job.created) < catJobLifetime {
			found = job
		}
	}
	var payload gin.H
	if found != nil {
		payload = catJobJSON(found)
	}
	h.mu.Unlock()
	c.Header("Cache-Control", "no-store")
	if payload == nil {
		c.JSON(http.StatusNotFound, gin.H{"message": "这次识别已过期或不存在。"})
		return
	}
	c.JSON(http.StatusOK, payload)
}

func (h *campusCatsRoutes) get(c *gin.Context)    { h.lookup(c, false) }
func (h *campusCatsRoutes) latest(c *gin.Context) { h.lookup(c, true) }

func (h *campusCatsRoutes) submit(c *gin.Context) {
	user, id := c.GetUint("user_id"), c.Param("id")
	if !catJobID.MatchString(id) {
		c.JSON(http.StatusBadRequest, gin.H{"message": "识别编号无效。"})
		return
	}
	c.Header("Cache-Control", "no-store")
	h.mu.Lock()
	status, reply := h.admitLocked(user, id, nil)
	h.mu.Unlock()
	if status != 0 {
		c.JSON(status, reply)
		return
	}
	c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, catPhotoLimit)
	body, err := io.ReadAll(c.Request.Body)
	// An upload holds a queue slot from the first byte until it is either
	// enqueued or discarded. Slow clients cannot accumulate unbounded bodies.
	h.mu.Lock()
	h.uploading--
	if err != nil || len(body) == 0 {
		h.mu.Unlock()
		if middleware.IsRequestBodyTooLarge(err) {
			c.JSON(http.StatusRequestEntityTooLarge, gin.H{"message": "照片超过上传限制。"})
		} else {
			c.JSON(http.StatusBadRequest, gin.H{"message": "无法完整读取照片，请重新提交。"})
		}
		return
	}
	status, reply = h.admitLocked(user, id, body)
	h.mu.Unlock()
	c.JSON(status, reply)
}

func (h *campusCatsRoutes) admitLocked(user uint, id string, photo []byte) (int, gin.H) {
	key := catJobKey(user, id)
	var count int
	for key, job := range h.jobs {
		if time.Since(job.created) >= catJobLifetime {
			delete(h.jobs, key)
		} else if job.user == user {
			count++
		}
	}
	if previous := h.jobs[key]; previous != nil {
		return http.StatusAccepted, catJobJSON(previous)
	}
	if count >= catUserLimit {
		return http.StatusTooManyRequests, gin.H{"message": "近期识别次数已达上限，请稍后重试。"}
	}
	if len(h.queue)+h.uploading >= cap(h.queue) {
		return http.StatusServiceUnavailable, gin.H{"message": "识别繁忙，请稍后重试。"}
	}
	if photo == nil {
		h.uploading++
		return 0, nil
	}
	job := &catJob{id: id, state: "queued", user: user, created: time.Now(), photo: photo}
	h.jobs[key] = job
	time.AfterFunc(catJobLifetime, func() {
		h.mu.Lock()
		defer h.mu.Unlock()
		if h.jobs[key] == job {
			delete(h.jobs, key)
		}
	})
	h.queue <- job
	return http.StatusAccepted, catJobJSON(job)
}

func catJobKey(user uint, id string) string { return fmt.Sprintf("%d/%s", user, id) }

func catJobJSON(job *catJob) gin.H {
	payload := gin.H{"id": job.id, "state": job.state}
	if job.result != nil {
		payload["result"] = job.result
	}
	return payload
}

func (h *campusCatsRoutes) work() {
	for job := range h.queue {
		h.mu.Lock()
		photo := job.photo
		job.photo = nil
		job.state = "running"
		h.mu.Unlock()
		start := time.Now()
		result, state := h.infer(photo, job.user)
		h.mu.Lock()
		job.result, job.state = result, state
		h.mu.Unlock()
		log.Printf("campus_cats job=%s state=%s queued_ms=%d inference_ms=%d", job.id, state,
			start.Sub(job.created).Milliseconds(), time.Since(start).Milliseconds())
	}
}

func (h *campusCatsRoutes) infer(photo []byte, user uint) (json.RawMessage, string) {
	req, err := http.NewRequest(http.MethodPost, h.base+"/internal/identify", bytes.NewReader(photo))
	if err != nil {
		return nil, "failed"
	}
	req.Header.Set("Authorization", "Bearer "+h.token)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Campus-Cats-User", fmt.Sprint(user))
	response, err := h.visionHTTP.Do(req)
	if err != nil {
		return nil, "failed"
	}
	defer response.Body.Close()
	result, err := io.ReadAll(io.LimitReader(response.Body, 1<<20))
	if err != nil || !json.Valid(result) || response.StatusCode >= 500 || response.StatusCode == 401 {
		return nil, "failed"
	}
	if response.StatusCode != 200 {
		return json.RawMessage(result), "failed"
	}
	return json.RawMessage(result), "done"
}

var catBallotID = regexp.MustCompile("^[0-9]{1,18}$")

func (h *campusCatsRoutes) ballots(c *gin.Context) {
	h.forwardBallotJSON(c, http.MethodGet, "/internal/ballots", nil)
}

func (h *campusCatsRoutes) vote(c *gin.Context) {
	id := c.Param("id")
	if !catBallotID.MatchString(id) {
		c.JSON(http.StatusBadRequest, gin.H{"message": "投票编号无效。"})
		return
	}
	c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, 4096)
	body, err := io.ReadAll(c.Request.Body)
	if err != nil || len(body) == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"message": "请选择一个投票选项。"})
		return
	}
	h.forwardBallotJSON(c, http.MethodPost, "/internal/ballots/"+id+"/vote", body)
}

func (h *campusCatsRoutes) forwardBallotJSON(c *gin.Context, method, path string, body []byte) {
	req, err := http.NewRequestWithContext(c.Request.Context(), method, h.base+path, bytes.NewReader(body))
	if err != nil {
		c.JSON(http.StatusBadGateway, gin.H{"message": "校园猫服务暂时不可用。"})
		return
	}
	req.Header.Set("Authorization", "Bearer "+h.token)
	req.Header.Set("X-Campus-Cats-User", fmt.Sprint(c.GetUint("user_id")))
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	response, err := h.atlasHTTP.Do(req)
	if err != nil {
		c.JSON(http.StatusBadGateway, gin.H{"message": "校园猫服务暂时不可用。"})
		return
	}
	defer response.Body.Close()
	if response.StatusCode >= 300 && response.StatusCode < 400 {
		c.JSON(http.StatusBadGateway, gin.H{"message": "校园猫服务暂时不可用。"})
		return
	}
	result, readErr := io.ReadAll(io.LimitReader(response.Body, 1<<20))
	if readErr != nil {
		c.JSON(http.StatusBadGateway, gin.H{"message": "校园猫服务暂时不可用。"})
		return
	}
	c.Header("Cache-Control", "no-store")
	if !json.Valid(result) {
		c.Status(http.StatusBadGateway)
		return
	}
	c.Data(response.StatusCode, "application/json; charset=utf-8", result)
}

func (h *campusCatsRoutes) ballotPhoto(c *gin.Context) {
	id := c.Param("id")
	if !catBallotID.MatchString(id) {
		c.Status(http.StatusBadRequest)
		return
	}
	req, err := http.NewRequestWithContext(c.Request.Context(), http.MethodGet, h.base+"/internal/ballots/"+id+"/photo", nil)
	if err != nil {
		c.Status(http.StatusBadGateway)
		return
	}
	req.Header.Set("Authorization", "Bearer "+h.token)
	req.Header.Set("X-Campus-Cats-User", fmt.Sprint(c.GetUint("user_id")))
	response, err := h.atlasHTTP.Do(req)
	if err != nil {
		c.Status(http.StatusBadGateway)
		return
	}
	defer response.Body.Close()
	if response.StatusCode >= 300 {
		c.Status(response.StatusCode)
		return
	}
	c.Header("Cache-Control", "private, max-age=300")
	c.Header("X-Content-Type-Options", "nosniff")
	c.Header("Content-Type", "image/jpeg")
	c.Status(http.StatusOK)
	_, _ = io.Copy(c.Writer, response.Body)
}
