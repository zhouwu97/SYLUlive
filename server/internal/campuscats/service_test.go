package campuscats

import (
	"bytes"
	"encoding/json"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/driver/postgres"
	"gorm.io/gorm"

	"shenliyuan/internal/ai"
	"shenliyuan/internal/middleware"
	"shenliyuan/internal/models"
)

func TestCampusCatsPostgresAPI(t *testing.T) {
	db := campusCatsTestDB(t)
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}))
	require.NoError(t, Migrate(db))
	require.NoError(t, Migrate(db))

	gin.SetMode(gin.TestMode)
	const jwtSecret = "campus-cats-local-jwt"
	userToken := func() (uint, string) {
		user := models.User{PasswordHash: "fixture-only", Role: models.RoleUser, AccountStatus: "active"}
		require.NoError(t, db.Create(&user).Error)
		middleware.InvalidateTokenVersionCache(user.ID)
		token, err := middleware.GenerateToken(user.ID, string(user.Role), 0, jwtSecret)
		require.NoError(t, err)
		return user.ID, token
	}
	ownerID, ownerToken := userToken()
	otherID, otherToken := userToken()

	var calls atomic.Int32
	replies := make(chan string, 1)
	gateway := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		if r.URL.Path != "/v1/chat/completions" || r.Header.Get("Authorization") != "Bearer fixture-gateway-key" {
			t.Error("视觉请求未使用统一网关的路径和凭据")
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		var request struct {
			Model    string `json:"model"`
			Store    *bool  `json:"store"`
			Messages []struct {
				Content json.RawMessage `json:"content"`
			} `json:"messages"`
		}
		if err := json.NewDecoder(r.Body).Decode(&request); err != nil || request.Model != "fixture-vision" ||
			request.Store == nil || *request.Store || len(request.Messages) != 2 ||
			!bytes.Contains(request.Messages[1].Content, []byte("data:image/jpeg;base64,")) ||
			bytes.Contains(request.Messages[1].Content, []byte(ownerToken)) {
			t.Error("视觉请求应携带规范化图片和视觉模型，且关闭模型存储")
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		select {
		case reply := <-replies:
			_ = json.NewEncoder(w).Encode(gin.H{"choices": []gin.H{{"message": gin.H{"content": reply}}}})
		default:
			w.WriteHeader(http.StatusServiceUnavailable)
		}
	}))
	t.Cleanup(gateway.Close)
	provider, err := ai.NewOpenAICompatibleProvider(gateway.URL+"/v1", "fixture-gateway-key", "fixture-vision", "", gateway.Client())
	require.NoError(t, err)
	router := gin.New()
	router.Use(middleware.RequestBodyLimitMiddleware(1<<20, middleware.BodyLimitRule{
		Prefix: "/api/campus-cats/recognitions", Limit: BodyLimit,
	}))
	Register(t.Context(), router, db, jwtSecret, provider)
	request := func(method, path, token string, body any, want int) *httptest.ResponseRecorder {
		t.Helper()
		data, err := json.Marshal(body)
		require.NoError(t, err)
		req := httptest.NewRequest(method, path, bytes.NewReader(data))
		req.Header.Set("Content-Type", "application/json")
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		result := httptest.NewRecorder()
		router.ServeHTTP(result, req)
		require.Equal(t, want, result.Code, "%s %s: %s", method, path, result.Body.String())
		return result
	}

	photo := image.NewRGBA(image.Rect(0, 0, 100, 80))
	for x := 0; x < photo.Bounds().Dx(); x++ {
		for y := 0; y < photo.Bounds().Dy(); y++ {
			photo.SetRGBA(x, y, color.RGBA{R: uint8(x), G: uint8(y), B: 80, A: 255})
		}
	}
	var encoded bytes.Buffer
	require.NoError(t, jpeg.Encode(&encoded, photo, nil))
	input := func(cloud, publish bool) gin.H {
		return gin.H{"photo": encoded.Bytes(), "cloud_photo": cloud, "publish_photo": publish}
	}

	const prefix = "/api/campus-cats"
	recognitionPath := func(n int) string {
		return fmt.Sprintf("%s/recognitions/cats-%032x", prefix, n)
	}
	poll := func(path string) task {
		t.Helper()
		var found task
		for until := time.Now().Add(4 * time.Second); time.Now().Before(until); {
			res := request(http.MethodGet, path, ownerToken, nil, http.StatusOK)
			require.NoError(t, json.Unmarshal(res.Body.Bytes(), &found))
			if found.State == "done" || found.State == "failed" {
				return found
			}
			time.Sleep(15 * time.Millisecond)
		}
		t.Fatalf("任务未完成: %+v", found)
		return task{}
	}

	home := request(http.MethodGet, "/cats/api/home", "", nil, http.StatusOK)
	require.Contains(t, home.Body.String(), `"cats":[]`)
	request(http.MethodPut, recognitionPath(1), "", input(true, true), http.StatusUnauthorized)
	request(http.MethodPut, recognitionPath(1), ownerToken, input(false, true), http.StatusBadRequest)
	require.Zero(t, calls.Load())

	const newCatReply = `{"cats":[{"box":[0.1,0.1,0.6,0.7],"publishable":true,"new_score":0.95,"candidates":[]}]}`
	replies <- newCatReply
	request(http.MethodPut, recognitionPath(1), ownerToken, input(true, false), http.StatusAccepted)
	private := poll(recognitionPath(1))
	require.Equal(t, "done", private.State, private.Code)
	require.Len(t, private.Result.Cats, 1)
	require.Zero(t, private.Result.Cats[0].SightingID)
	request(http.MethodPut, recognitionPath(1), ownerToken, input(true, true), http.StatusAccepted)
	request(http.MethodGet, recognitionPath(1), otherToken, nil, http.StatusNotFound)
	require.EqualValues(t, 1, calls.Load())

	replies <- newCatReply
	request(http.MethodPut, recognitionPath(2), ownerToken, input(true, true), http.StatusAccepted)
	public := poll(recognitionPath(2))
	require.Equal(t, "done", public.State, public.Code)
	require.Equal(t, "new", public.Result.Cats[0].Decision)
	catID, original := *public.Result.Cats[0].CatID, public.Result.Cats[0].SightingID
	detail := request(http.MethodGet, fmt.Sprintf("/cats/api/cats/%d", catID), "", nil, http.StatusOK)
	require.Contains(t, detail.Body.String(), mediaURL("crop", original))
	saved := request(http.MethodGet, mediaURL("crop", original), "", nil, http.StatusOK)
	cfg, err := jpeg.DecodeConfig(saved.Body)
	require.NoError(t, err)
	require.Less(t, cfg.Width, photo.Bounds().Dx())
	require.Equal(t, "no-store", saved.Header().Get("Cache-Control"))

	replies <- fmt.Sprintf(`{"cats":[
		{"box":[0.1,0.1,0.45,0.7],"publishable":true,"new_score":0.58,"candidates":[{"id":%d,"score":0.55}]},
		{"box":[0.55,0.1,0.95,0.7],"publishable":true,"new_score":0.58,"candidates":[{"id":%d,"score":0.55}]}
	]}`, catID, catID)
	request(http.MethodPut, recognitionPath(3), ownerToken, input(true, true), http.StatusAccepted)
	recognized := poll(recognitionPath(3))
	require.Equal(t, "done", recognized.State, recognized.Code)
	require.Len(t, recognized.Result.Cats, 2)
	var ids []uint
	for _, item := range recognized.Result.Cats {
		require.Equal(t, "ballot", item.Decision)
		ids = append(ids, item.SightingID)
		request(http.MethodGet, mediaURL("crop", item.SightingID), "", nil, http.StatusNotFound)
	}
	ballots := request(http.MethodGet, prefix+"/ballots", otherToken, nil, http.StatusOK)
	var list struct{ Ballots []ballotCard }
	require.NoError(t, json.Unmarshal(ballots.Body.Bytes(), &list))
	require.Len(t, list.Ballots, 2)
	for _, item := range list.Ballots {
		require.Len(t, item.Options, 2)
		require.NotNil(t, item.Options[0].CatID)
		require.Equal(t, catID, *item.Options[0].CatID)
		photoPath := fmt.Sprintf("%s/ballots/%d/photo", prefix, item.ID)
		request(http.MethodGet, photoPath, "", nil, http.StatusUnauthorized)
		request(http.MethodGet, photoPath, otherToken, nil, http.StatusOK)
		request(http.MethodPost, fmt.Sprintf("%s/ballots/%d/vote", prefix, item.ID), otherToken,
			gin.H{"option_id": item.Options[0].ID}, http.StatusOK)
	}
	request(http.MethodPost, fmt.Sprintf("%s/ballots/%d/vote", prefix, ids[0]), otherToken,
		gin.H{"option_id": list.Ballots[1].Options[0].ID}, http.StatusBadRequest)

	now := time.Now()
	require.NoError(t, db.Model(&models.CampusCatSighting{}).Where("id IN ?", ids).
		Update("expires_at", now.Add(-time.Minute)).Error)
	request(http.MethodPost, fmt.Sprintf("%s/ballots/%d/vote", prefix, ids[0]), otherToken,
		gin.H{"option_id": list.Ballots[0].Options[0].ID}, http.StatusConflict)
	var waiter sync.WaitGroup
	errs := make(chan error, len(ids))
	settler := &Service{db: db}
	for _, id := range ids {
		waiter.Go(func() { errs <- settler.settle(t.Context(), id, ownerID, now) })
	}
	waiter.Wait()
	close(errs)
	for err := range errs {
		require.NoError(t, err)
	}
	var resolved []models.CampusCatSighting
	require.NoError(t, db.Where("id IN ?", ids).Find(&resolved).Error)
	require.Len(t, resolved, 2)
	require.ElementsMatch(t, []string{confirmed, unresolved}, []string{resolved[0].Status, resolved[1].Status})
	for _, row := range resolved {
		if row.Status == unresolved {
			require.Empty(t, row.Crop)
			request(http.MethodGet, mediaURL("crop", row.ID), "", nil, http.StatusNotFound)
		}
	}
	var count int64
	require.NoError(t, db.Model(&models.CampusCatVote{}).Where("user_id = ?", otherID).Count(&count).Error)
	require.Zero(t, count)
	ballots = request(http.MethodGet, prefix+"/ballots", otherToken, nil, http.StatusOK)
	require.Contains(t, ballots.Body.String(), `"ballots":[]`)

	sightingPath := fmt.Sprintf("%s/sightings/%d", prefix, original)
	request(http.MethodDelete, sightingPath, otherToken, nil, http.StatusNotFound)
	request(http.MethodDelete, sightingPath, ownerToken, nil, http.StatusNoContent)
	request(http.MethodGet, mediaURL("crop", original), "", nil, http.StatusNotFound)
	require.NoError(t, db.Transaction(func(tx *gorm.DB) error {
		return models.DeleteCampusCatData(tx, ownerID)
	}))
	request(http.MethodGet, fmt.Sprintf("/cats/api/cats/%d", catID), "", nil, http.StatusNotFound)

	replies <- `{"cats":[{"box":[0.4,0.1,0.2,0.7],"publishable":true,"new_score":0.95,"candidates":[]}]}`
	request(http.MethodPut, recognitionPath(4), ownerToken, input(true, true), http.StatusAccepted)
	malformed := poll(recognitionPath(4))
	require.Equal(t, "failed", malformed.State)
	require.Equal(t, "campus_cat_vision_failed", malformed.Code)
	require.NoError(t, db.Model(&models.CampusCatSighting{}).Count(&count).Error)
	require.Zero(t, count)
}

func campusCatsTestDB(t *testing.T) *gorm.DB {
	t.Helper()
	rawDSN := os.Getenv("TEST_DATABASE_DSN")
	if rawDSN == "" && os.Getenv("REQUIRE_INTEGRATION_TESTS") != "1" {
		t.Skip("未配置隔离测试库 TEST_DATABASE_DSN")
	}
	target, err := url.Parse(rawDSN)
	require.NoError(t, err)
	require.True(t, net.ParseIP(target.Hostname()).IsLoopback() || target.Hostname() == "localhost", "必须使用本机的可丢弃 PostgreSQL")
	require.True(t, strings.HasSuffix(target.Path, "_test"), "必须使用专用测试库")
	admin, err := gorm.Open(postgres.Open(target.String()), &gorm.Config{})
	require.NoError(t, err)
	adminSQL, err := admin.DB()
	require.NoError(t, err)
	t.Cleanup(func() { _ = adminSQL.Close() })

	schema := "campus_cats_" + strings.ReplaceAll(uuid.NewString(), "-", "")
	require.NoError(t, admin.Exec("CREATE SCHEMA "+schema).Error)
	t.Cleanup(func() { require.NoError(t, admin.Exec("DROP SCHEMA "+schema+" CASCADE").Error) })
	params := target.Query()
	params.Set("search_path", schema)
	target.RawQuery = params.Encode()
	db, err := gorm.Open(postgres.Open(target.String()), &gorm.Config{})
	require.NoError(t, err)
	socket, err := db.DB()
	require.NoError(t, err)
	t.Cleanup(func() { _ = socket.Close() })
	return db
}
