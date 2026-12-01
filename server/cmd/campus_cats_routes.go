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
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"shenliyuan/internal/middleware"
)

const (
	catPhotoLimit = 9 << 20
)

var (
	catJobID      = regexp.MustCompile(`^cats-[0-9a-f]{32}$`)
	catPublicPath = regexp.MustCompile(`^/(api/(home|cats/[0-9]{1,18})|media/(crop|thumb)/[0-9]{1,18}\.jpg)$`)
)

type campusCatsRoutes struct {
	base, token string
	atlasHTTP   *http.Client
	uploads     chan struct{}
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
		atlasHTTP: &http.Client{Timeout: 8 * time.Second, CheckRedirect: noRedirect},
		uploads:   make(chan struct{}, 4),
	}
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
	reviews := r.Group("/api/campus-cats/reviews", middleware.AuthMiddleware(db, jwtSecret), middleware.AdminMiddleware())
	reviews.GET("", h.reviews)
	reviews.GET("/:id/photo", h.reviewPhoto)
	reviews.POST("/:id", h.review)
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

func (h *campusCatsRoutes) latest(c *gin.Context) {
	h.forwardJSON(c, http.MethodGet, "/internal/recognitions/latest", nil, false)
}

func (h *campusCatsRoutes) get(c *gin.Context) {
	id := c.Param("id")
	if !catJobID.MatchString(id) {
		c.JSON(http.StatusNotFound, gin.H{"message": "这次识别已过期或不存在。"})
		return
	}
	h.forwardJSON(c, http.MethodGet, "/internal/recognitions/"+id, nil, false)
}

func (h *campusCatsRoutes) submit(c *gin.Context) {
	id := c.Param("id")
	if !catJobID.MatchString(id) {
		c.JSON(http.StatusBadRequest, gin.H{"message": "识别编号无效。"})
		return
	}
	select {
	case h.uploads <- struct{}{}:
		defer func() { <-h.uploads }()
	default:
		c.JSON(http.StatusServiceUnavailable, gin.H{"message": "识别繁忙，请稍后重试。"})
		return
	}
	c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, catPhotoLimit)
	body, err := io.ReadAll(c.Request.Body)
	if err != nil {
		if middleware.IsRequestBodyTooLarge(err) {
			c.JSON(http.StatusRequestEntityTooLarge, gin.H{"message": "照片超过上传限制。"})
		} else {
			c.JSON(http.StatusBadRequest, gin.H{"message": "无法完整读取照片，请重新提交。"})
		}
		return
	}
	h.forwardJSON(c, http.MethodPut, "/internal/recognitions/"+id, body, false)
}

var catBallotID = regexp.MustCompile("^[0-9]{1,18}$")

func (h *campusCatsRoutes) ballots(c *gin.Context) {
	h.forwardJSON(c, http.MethodGet, "/internal/ballots", nil, false)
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
	h.forwardJSON(c, http.MethodPost, "/internal/ballots/"+id+"/vote", body, false)
}

func (h *campusCatsRoutes) reviews(c *gin.Context) {
	h.forwardJSON(c, http.MethodGet, "/internal/reviews", nil, true)
}

func (h *campusCatsRoutes) review(c *gin.Context) {
	id := c.Param("id")
	if !catBallotID.MatchString(id) {
		c.JSON(http.StatusBadRequest, gin.H{"message": "审核编号无效。"})
		return
	}
	c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, 4096)
	body, err := io.ReadAll(c.Request.Body)
	if err != nil || len(body) == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"message": "审核内容无效。"})
		return
	}
	h.forwardJSON(c, http.MethodPost, "/internal/reviews/"+id, body, true)
}

func (h *campusCatsRoutes) forwardJSON(c *gin.Context, method, path string, body []byte, reviewer bool) {
	c.Header("Cache-Control", "no-store")
	req, err := http.NewRequestWithContext(c.Request.Context(), method, h.base+path, bytes.NewReader(body))
	if err != nil {
		c.JSON(http.StatusBadGateway, gin.H{"message": "校园猫服务暂时不可用。"})
		return
	}
	req.Header.Set("Authorization", "Bearer "+h.token)
	req.Header.Set("X-Campus-Cats-User", fmt.Sprint(c.GetUint("user_id")))
	req.Header.Set("X-Request-Id", c.Writer.Header().Get("X-Request-Id"))
	if reviewer {
		req.Header.Set("X-Campus-Cats-Reviewer", "1")
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	response, err := h.atlasHTTP.Do(req)
	if err != nil {
		c.JSON(http.StatusBadGateway, gin.H{"message": "校园猫服务暂时不可用。"})
		return
	}
	defer response.Body.Close()
	if response.StatusCode == http.StatusUnauthorized || (response.StatusCode >= 300 && response.StatusCode < 400) {
		c.JSON(http.StatusBadGateway, gin.H{"message": "校园猫服务暂时不可用。"})
		return
	}
	result, readErr := io.ReadAll(io.LimitReader(response.Body, 1<<20))
	if readErr != nil {
		c.JSON(http.StatusBadGateway, gin.H{"message": "校园猫服务暂时不可用。"})
		return
	}
	if !json.Valid(result) {
		c.Status(http.StatusBadGateway)
		return
	}
	c.Data(response.StatusCode, "application/json; charset=utf-8", result)
}

func (h *campusCatsRoutes) ballotPhoto(c *gin.Context) {
	h.privatePhoto(c, "/internal/ballots/", false)
}

func (h *campusCatsRoutes) reviewPhoto(c *gin.Context) {
	h.privatePhoto(c, "/internal/reviews/", true)
}

func (h *campusCatsRoutes) privatePhoto(c *gin.Context, prefix string, reviewer bool) {
	id := c.Param("id")
	if !catBallotID.MatchString(id) {
		c.Status(http.StatusBadRequest)
		return
	}
	req, err := http.NewRequestWithContext(c.Request.Context(), http.MethodGet, h.base+prefix+id+"/photo", nil)
	if err != nil {
		c.Status(http.StatusBadGateway)
		return
	}
	req.Header.Set("Authorization", "Bearer "+h.token)
	req.Header.Set("X-Campus-Cats-User", fmt.Sprint(c.GetUint("user_id")))
	if reviewer {
		req.Header.Set("X-Campus-Cats-Reviewer", "1")
	}
	response, err := h.atlasHTTP.Do(req)
	if err != nil {
		c.Status(http.StatusBadGateway)
		return
	}
	defer response.Body.Close()
	if response.StatusCode == http.StatusUnauthorized {
		c.Status(http.StatusBadGateway)
		return
	}
	if response.StatusCode >= 300 && response.StatusCode < 400 {
		c.Status(http.StatusBadGateway)
		return
	}
	if response.StatusCode >= 400 {
		c.Status(response.StatusCode)
		return
	}
	c.Header("Cache-Control", "no-store")
	c.Header("X-Content-Type-Options", "nosniff")
	c.Header("Content-Type", "image/jpeg")
	c.Status(http.StatusOK)
	_, _ = io.Copy(c.Writer, response.Body)
}
