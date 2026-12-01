package main

import (
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"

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
		case "/internal/recognitions/cats-00112233445566778899aabbccddeeff", "/internal/recognitions/latest":
			if r.Header.Get("Authorization") != "Bearer fixture-service-token" {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			if r.Header.Get("X-Campus-Cats-User") != "1" {
				w.WriteHeader(http.StatusNotFound)
				_, _ = w.Write([]byte("{}"))
				return
			}
			if r.Method == http.MethodPut {
				calls.Add(1)
				w.WriteHeader(http.StatusAccepted)
			}
			_, _ = w.Write([]byte(`{"state":"done","result":{"cats":[]}}`))
		case "/internal/reviews/7":
			if r.Header.Get("X-Campus-Cats-Reviewer") != "1" || r.Header.Get("X-Campus-Cats-User") != "3" {
				w.WriteHeader(http.StatusForbidden)
			}
			_, _ = w.Write([]byte("{}"))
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
	require.EqualValues(t, 2, calls.Load())
	response := fixture.request(http.MethodGet, "/api/campus-cats/recognitions/latest", 1, nil, nil)
	require.Equal(t, http.StatusOK, response.Code)
	require.Contains(t, response.Body.String(), `"state":"done"`)
	require.Equal(t, "no-store", response.Header().Get("Cache-Control"))

	review := "/api/campus-cats/reviews/7"
	headers = map[string]string{"X-Campus-Cats-Reviewer": "1", "X-Campus-Cats-User": "3"}
	require.Equal(t, http.StatusForbidden,
		fixture.request(http.MethodPost, review, 1, strings.NewReader("{}"), headers).Code)
	require.Equal(t, http.StatusOK,
		fixture.request(http.MethodPost, review, 3, strings.NewReader("{}"), nil).Code)
	fixture.router.GET("/unrelated", func(c *gin.Context) { c.Status(204) })
	upstream.Close()
	require.Equal(t, http.StatusBadGateway,
		fixture.request(http.MethodGet, "/cats/api/home", 0, nil, nil).Code)
	require.Equal(t, http.StatusNoContent,
		fixture.request(http.MethodGet, "/unrelated", 0, nil, nil).Code)
}

func TestCampusCatsUploadAdmissionAndCapacityRecovery(t *testing.T) {
	h := &campusCatsRoutes{uploads: make(chan struct{}, 1)}
	router := gin.New()
	router.PUT("/:id", h.submit)
	submit := func(id int, body io.Reader) int {
		request := httptest.NewRequest("PUT", fmt.Sprintf("/cats-%032x", id), body)
		out := httptest.NewRecorder()
		router.ServeHTTP(out, request)
		return out.Code
	}
	reader, writer := io.Pipe()
	defer reader.Close()
	defer writer.Close()
	completed := make(chan int, 1)
	go func() { completed <- submit(4, reader) }()
	_, err := writer.Write([]byte("{"))
	require.NoError(t, err)
	require.Equal(t, http.StatusServiceUnavailable, submit(5, nil))
	require.NoError(t, writer.CloseWithError(io.ErrUnexpectedEOF))
	require.Equal(t, http.StatusBadRequest, <-completed)
	require.Equal(t, http.StatusRequestEntityTooLarge, submit(5, strings.NewReader(strings.Repeat("A", catPhotoLimit+1))))
	require.Empty(t, h.uploads)
}
