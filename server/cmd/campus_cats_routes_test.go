package main

import (
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"
	"shenliyuan/internal/middleware"
)

func TestCampusCatsRouteIsolationAndRetry(t *testing.T) {
	var calls atomic.Int32
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/home":
			if r.Header.Get("Authorization") != "" || r.Header.Get("Cookie") != "" {
				w.WriteHeader(http.StatusBadRequest)
				return
			}
			_, _ = w.Write([]byte(`{"cats":[]}`))
		case "/internal/identify":
			if r.Header.Get("Authorization") != "Bearer fixture-service-token" {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			calls.Add(1)
			_, _ = w.Write([]byte(`{"cloud_enabled":false,"scene_status":"unconfirmed","cats":[]}`))
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	t.Cleanup(upstream.Close)
	t.Setenv("CAMPUS_CATS_INTERNAL_URL", upstream.URL)
	t.Setenv("CAMPUS_CATS_SERVICE_TOKEN", "fixture-service-token")
	fixture := newEmojiPackRoutesFixture(t)
	fixture.router = gin.New()
	fixture.router.Use(middleware.RequestBodyLimitMiddleware(1<<20,
		middleware.BodyLimitRule{Prefix: "/api/campus-cats/recognitions", Limit: catPhotoLimit}))
	fixture.router.Use(middleware.IdempotencyMiddlewareWithJWT(fixture.db, "emoji-test-secret"))
	registerCampusCatsRoutes(fixture.router, fixture.db, "emoji-test-secret")

	public := fixture.request(http.MethodGet, "/cats/api/home", 1, nil, map[string]string{"Cookie": "fixture=cookie"})
	require.Equal(t, http.StatusOK, public.Code)
	require.Equal(t, http.StatusNotFound, fixture.request(http.MethodGet, "/cats/internal/identify", 0, nil, nil).Code)
	path := "/api/campus-cats/recognitions/cats-00112233445566778899aabbccddeeff"
	body := `{"photo":"` + strings.Repeat("A", 2<<20) + `","cloud_photo":true}`
	headers := map[string]string{"Idempotency-Key": "cats-first-upload"}
	require.Equal(t, http.StatusUnauthorized, fixture.request(http.MethodPut, path, 0, strings.NewReader(body), nil).Code)
	require.Equal(t, http.StatusAccepted, fixture.request(http.MethodPut, path, 1, strings.NewReader(body), headers).Code)
	require.Equal(t, http.StatusAccepted, fixture.request(http.MethodPut, path, 1, strings.NewReader(body), nil).Code)
	require.Equal(t, http.StatusNotFound, fixture.request(http.MethodGet, path, 2, nil, nil).Code)
	require.Equal(t, http.StatusNotFound, fixture.request(http.MethodGet, "/api/campus-cats/recognitions/latest", 2, nil, nil).Code)
	require.Eventually(t, func() bool {
		response := fixture.request(http.MethodGet, "/api/campus-cats/recognitions/latest", 1, nil, nil)
		return response.Code == http.StatusOK && strings.Contains(response.Body.String(), `"result":{"cloud_enabled":false`)
	}, 3*time.Second, 20*time.Millisecond)
	require.EqualValues(t, 1, calls.Load())
	again := fixture.request(http.MethodPut, path, 1, nil, headers)
	require.Equal(t, http.StatusAccepted, again.Code)
	require.Contains(t, again.Body.String(), `"state":"done"`)
}

func TestCampusCatsUploadAdmissionAndCapacityRecovery(t *testing.T) {
	h := &campusCatsRoutes{jobs: make(map[string]*catJob), queue: make(chan *catJob, 4)}
	router := gin.New()
	router.PUT("/:id", func(c *gin.Context) {
		c.Set("user_id", uint(1))
		h.submit(c)
	})
	submit := func(id int, body io.Reader) int {
		request := httptest.NewRequest("PUT", fmt.Sprintf("/cats-%032x", id), body)
		out := httptest.NewRecorder()
		router.ServeHTTP(out, request)
		return out.Code
	}
	for i := 1; i <= 3; i++ {
		require.Equal(t, http.StatusAccepted, submit(i, strings.NewReader("{}")))
	}
	// Keep the fourth photo in transit while another request arrives.
	reader, writer := io.Pipe()
	defer reader.Close()
	defer writer.Close()
	completed := make(chan int, 1)
	go func() { completed <- submit(4, reader) }()
	_, err := writer.Write([]byte("{"))
	require.NoError(t, err)
	require.Equal(t, http.StatusServiceUnavailable, submit(5, nil))
	require.Equal(t, http.StatusAccepted, submit(1, nil))
	require.NoError(t, writer.CloseWithError(io.ErrUnexpectedEOF))
	require.Equal(t, http.StatusBadRequest, <-completed)
	require.Equal(t, http.StatusRequestEntityTooLarge, submit(5, strings.NewReader(strings.Repeat("A", catPhotoLimit+1))))
	require.Equal(t, http.StatusAccepted, submit(5, strings.NewReader("{}")))
	require.Len(t, h.queue, 4)
	require.Equal(t, 0, h.uploading)
}

func TestCampusCatsPerUserLimitAndExpiry(t *testing.T) {
	h := &campusCatsRoutes{jobs: make(map[string]*catJob), queue: make(chan *catJob, 4)}
	router := gin.New()
	router.Use(func(c *gin.Context) {
		if c.GetHeader("X-Test-User") == "2" {
			c.Set("user_id", uint(2))
		} else {
			c.Set("user_id", uint(1))
		}
	})
	router.PUT("/:id", h.submit)
	router.GET("/:id", h.get)
	router.GET("/latest", h.latest)
	request := func(method string, path string, user string) *httptest.ResponseRecorder {
		out := httptest.NewRecorder()
		req := httptest.NewRequest(method, path, strings.NewReader("{}"))
		req.Header.Set("X-Test-User", user)
		router.ServeHTTP(out, req)
		return out
	}
	paths := make([]string, catUserLimit+1)
	for i := range paths {
		paths[i] = fmt.Sprintf("/cats-%032x", i)
	}
	for _, path := range paths[:catUserLimit] {
		require.Equal(t, http.StatusAccepted, request("PUT", path, "1").Code)
		(<-h.queue).state = "done"
	}
	require.Equal(t, http.StatusTooManyRequests, request("PUT", paths[catUserLimit], "1").Code)
	require.Equal(t, http.StatusAccepted, request("PUT", paths[0], "1").Code)
	require.Equal(t, http.StatusAccepted, request("PUT", paths[catUserLimit], "2").Code)
	(<-h.queue).state = "done"
	for _, job := range h.jobs {
		if job.user == 1 {
			job.created = time.Now().Add(-catJobLifetime)
		}
	}
	require.Equal(t, http.StatusNotFound, request("GET", paths[0], "1").Code)
	require.Equal(t, http.StatusNotFound, request("GET", "/latest", "1").Code)
	require.Equal(t, http.StatusOK, request("GET", "/latest", "2").Code)
	require.Equal(t, http.StatusAccepted, request("PUT", paths[catUserLimit], "1").Code)
}
