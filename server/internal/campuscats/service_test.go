package campuscats

import (
	"bytes"
	"encoding/json"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"io"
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
	require.NoError(t, db.AutoMigrate(&models.User{}, &models.UserLegalConsent{}, &models.AdminLog{}))
	require.NoError(t, Migrate(db))
	require.NoError(t, Migrate(db))

	gin.SetMode(gin.TestMode)
	const jwtSecret = "campus-cats-local-jwt"
	userToken := func(role models.Role) (uint, string) {
		user := models.User{PasswordHash: "fixture-only", Role: role, AccountStatus: "active"}
		require.NoError(t, db.Create(&user).Error)
		middleware.InvalidateTokenVersionCache(user.ID)
		token, err := middleware.GenerateToken(user.ID, string(user.Role), 0, jwtSecret)
		require.NoError(t, err)
		return user.ID, token
	}
	ownerID, ownerToken := userToken(models.RoleUser)
	otherID, otherToken := userToken(models.RoleUser)
	_, voterToken := userToken(models.RoleUser)
	_, adminToken := userToken(models.RoleAdmin)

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
		return gin.H{"site": gin.H{"source": "photo", "lat_e3": 41727, "lon_e3": 123488}, "photo": encoded.Bytes(), "cloud_photo": cloud, "publish_photo": publish}
	}

	const prefix = "/api/campus-cats"
	const reviewsPath = "/api/admin/campus-cats/reviews"
	reviewPath := func(id uint) string { return fmt.Sprintf("%s/%d", reviewsPath, id) }
	approve := func(id uint) {
		t.Helper()
		request(http.MethodPost, reviewPath(id), adminToken, gin.H{"action": "approve"}, http.StatusOK)
	}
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
	for _, site := range []any{nil, gin.H{"source": "photo", "lat_e3": 41732, "lon_e3": 123481}, gin.H{"source": "camera", "lat_e3": 41727, "lon_e3": 123488}} {
		upload := input(true, true)
		upload["site"] = site
		request(http.MethodPut, recognitionPath(9), ownerToken, upload, http.StatusUnprocessableEntity)
	}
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
	require.Equal(t, awaitingReview, public.Result.Cats[0].Decision)
	original := public.Result.Cats[0].SightingID
	request(http.MethodGet, mediaURL("crop", original), "", nil, http.StatusNotFound)
	request(http.MethodGet, reviewsPath, ownerToken, nil, http.StatusForbidden)
	request(http.MethodGet, reviewPath(original)+"/photo", otherToken, nil, http.StatusForbidden)
	request(http.MethodGet, reviewPath(original)+"/photo", adminToken, nil, http.StatusOK)
	request(http.MethodPost, reviewPath(original), otherToken, gin.H{"action": "approve"}, http.StatusForbidden)
	approve(original)
	request(http.MethodPost, reviewPath(original), adminToken, gin.H{"action": "approve"}, http.StatusConflict)
	var archived models.CampusCatSighting
	require.NoError(t, db.Take(&archived, original).Error)
	require.NotNil(t, archived.CatID)
	catID := *archived.CatID
	detail := request(http.MethodGet, fmt.Sprintf("/cats/api/cats/%d", catID), "", nil, http.StatusOK)
	require.Contains(t, detail.Body.String(), mediaURL("crop", original))
	saved := request(http.MethodGet, mediaURL("crop", original), "", nil, http.StatusOK)
	cfg, err := jpeg.DecodeConfig(saved.Body)
	require.NoError(t, err)
	require.Less(t, cfg.Width, photo.Bounds().Dx())
	require.Equal(t, "public, max-age=0, must-revalidate", saved.Header().Get("Cache-Control"))
	etag := saved.Header().Get("ETag")
	require.NotEmpty(t, etag)
	notModifiedReq := httptest.NewRequest(http.MethodGet, mediaURL("crop", original), nil)
	notModifiedReq.Header.Set("If-None-Match", etag)
	notModifiedRes := httptest.NewRecorder()
	router.ServeHTTP(notModifiedRes, notModifiedReq)
	require.Equal(t, http.StatusNotModified, notModifiedRes.Code)

	// 普通用户提交命名/特征建议，管理员审核通过后写入公开档案。
	sugRes := request(http.MethodPost, fmt.Sprintf("%s/cats/%d/suggestions", prefix, catID), otherToken,
		gin.H{"name": "大橘", "coat": "橘猫", "area": "图书馆草坪", "neutered": "yes", "note": "左耳有剪耳"}, http.StatusCreated)
	var createdSug struct{ ID uint }
	require.NoError(t, json.Unmarshal(sugRes.Body.Bytes(), &createdSug))
	request(http.MethodPost, fmt.Sprintf("%s/cats/%d/suggestions", prefix, catID), otherToken,
		gin.H{"name": "重复建议"}, http.StatusConflict)
	request(http.MethodPost, fmt.Sprintf("/api/admin/campus-cats/suggestions/%d", createdSug.ID), adminToken,
		gin.H{"action": "approve"}, http.StatusOK)
	detail = request(http.MethodGet, fmt.Sprintf("/cats/api/cats/%d", catID), "", nil, http.StatusOK)
	require.Contains(t, detail.Body.String(), `"name":"大橘"`)
	require.Contains(t, detail.Body.String(), `"coat":"橘猫"`)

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
		require.Equal(t, awaitingReview, item.Decision)
		ids = append(ids, item.SightingID)
		request(http.MethodGet, mediaURL("crop", item.SightingID), "", nil, http.StatusNotFound)
		approve(item.SightingID)
	}
	// 公共待辨认队列不向投稿人自己展示，禁止自投；需要至少 2 票且无平票才自动归档。
	ownQueue := request(http.MethodGet, prefix+"/ballots", ownerToken, nil, http.StatusOK)
	require.Contains(t, ownQueue.Body.String(), `"ballots":[]`)
	ballots := request(http.MethodGet, prefix+"/ballots", otherToken, nil, http.StatusOK)
	var list struct{ Ballots []ballotCard }
	require.NoError(t, json.Unmarshal(ballots.Body.Bytes(), &list))
	require.Len(t, list.Ballots, 2)
	for _, item := range list.Ballots {
		require.Len(t, item.Options, 2)
		require.NotNil(t, item.Options[0].CatID)
		require.Equal(t, catID, *item.Options[0].CatID)
		require.Equal(t, mediaURL("thumb", original), item.Options[0].ThumbnailURL)
		require.Equal(t, mediaURL("crop", original), item.Options[0].PhotoURL)
		photoPath := fmt.Sprintf("%s/ballots/%d/photo", prefix, item.ID)
		request(http.MethodGet, photoPath, "", nil, http.StatusUnauthorized)
		request(http.MethodGet, photoPath, otherToken, nil, http.StatusOK)
		request(http.MethodPost, fmt.Sprintf("%s/ballots/%d/vote", prefix, item.ID), ownerToken,
			gin.H{"option_id": item.Options[0].ID}, http.StatusForbidden)
		request(http.MethodPost, fmt.Sprintf("%s/ballots/%d/vote", prefix, item.ID), otherToken,
			gin.H{"option_id": item.Options[0].ID}, http.StatusOK)
		request(http.MethodPost, fmt.Sprintf("%s/ballots/%d/vote", prefix, item.ID), voterToken,
			gin.H{"cat_id": catID}, http.StatusOK)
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

	replies <- `{"cats":[
		{"box":[0.1,0.1,0.4,0.7],"publishable":true,"new_score":0.92,"candidates":[]},
		{"box":[0.55,0.1,0.95,0.7],"publishable":true,"new_score":0.93,"candidates":[]},
		{"box":[0.2,0.1,0.6,0.7],"publishable":false,"new_score":0.94,"candidates":[]}
	]}`
	stagedInput := input(true, false)
	stagedInput["stage_publication"] = true
	stagePath := recognitionPath(5)
	request(http.MethodPut, stagePath, ownerToken, stagedInput, http.StatusAccepted)
	staged := poll(stagePath)
	require.Equal(t, "done", staged.State, staged.Code)
	require.True(t, staged.Result.Cats[1].Publishable)
	require.False(t, staged.Result.Cats[2].Publishable)
	require.NoError(t, db.Model(&models.CampusCatSighting{}).Count(&count).Error)
	require.Zero(t, count)
	request(http.MethodGet, stagePath+"/crops/1", otherToken, nil, http.StatusNotFound)
	preview := request(http.MethodGet, stagePath+"/crops/1", ownerToken, nil, http.StatusOK)
	require.Equal(t, "no-store", preview.Header().Get("Cache-Control"))
	request(http.MethodGet, stagePath+"/crops/2", ownerToken, nil, http.StatusNotFound)
	observed := time.Now().UTC().AddDate(0, 0, -3).Truncate(time.Second)
	payload := gin.H{"observation": strings.Repeat("猫", 121), "regions": []int{1}, "publish_photo": true, "observed_at": observed}
	request(http.MethodPost, stagePath+"/publish", ownerToken, payload, http.StatusBadRequest)
	payload["observation"] = "  在草地上打了一个滚。  "
	payload["share_location"] = true
	// 拒绝把公开地点替换成另一个坐标，服务只取本次任务核验过的地点。
	payload["location"] = gin.H{"lat_e3": 0, "lon_e3": 0}
	request(http.MethodPost, stagePath+"/publish", otherToken, payload, http.StatusNotFound)
	request(http.MethodPost, stagePath+"/publish", ownerToken,
		gin.H{"regions": []int{2}, "publish_photo": true, "observed_at": observed}, http.StatusBadRequest)
	request(http.MethodPost, stagePath+"/publish", ownerToken, payload, http.StatusOK)
	request(http.MethodPost, stagePath+"/publish", ownerToken, payload, http.StatusOK)
	request(http.MethodGet, stagePath+"/crops/1", ownerToken, nil, http.StatusNotFound)
	var stagedRows []models.CampusCatSighting
	require.NoError(t, db.Find(&stagedRows).Error)
	require.Len(t, stagedRows, 1)
	row := stagedRows[0]
	require.Equal(t, 41727, *row.LatitudeE3)
	checkMapped := func(ids ...uint) {
		t.Helper()
		resp := request(http.MethodGet, "/cats/api/feed?located=1", "", nil, 200)
		require.Equal(t, "no-store", resp.Header().Get("Cache-Control"))
		var page struct{ Sightings []publicSighting }
		require.NoError(t, json.Unmarshal(resp.Body.Bytes(), &page))
		got := make([]uint, 0, len(page.Sightings))
		for _, p := range page.Sightings {
			require.Equal(t, 41727, *p.LatitudeE3)
			require.Equal(t, 123488, *p.LongitudeE3)
			got = append(got, p.ID)
		}
		require.Len(t, got, len(ids))
		for i := range ids {
			require.Equal(t, ids[i], got[i])
		}
	}
	checkMapped()
	require.Equal(t, "在草地上打了一个滚。", row.Observation)
	require.Contains(t, request(http.MethodGet, reviewsPath, adminToken, nil, http.StatusOK).Body.String(), row.Observation)
	require.NotContains(t, request(http.MethodGet, "/cats/api/feed", "", nil, http.StatusOK).Body.String(), row.Observation)
	require.Equal(t, 1, row.Region)
	require.Equal(t, awaitingReview, row.Status)
	require.WithinDuration(t, observed, *row.ObservedAt, time.Microsecond)
	require.Equal(t, preview.Body.Bytes(), row.Crop)
	request(http.MethodGet, mediaURL("crop", row.ID), "", nil, http.StatusNotFound)
	request(http.MethodPost, reviewPath(row.ID), adminToken, gin.H{"action": "reject"}, http.StatusBadRequest)
	request(http.MethodPost, reviewPath(row.ID), adminToken,
		gin.H{"action": "reject", "reason": "图片过暗，猫咪特征不清楚"}, http.StatusOK)
	request(http.MethodGet, reviewPath(row.ID)+"/photo", adminToken, nil, http.StatusNotFound)
	receipt := request(http.MethodGet, prefix+"/sightings?status=rejected&sort=recent", ownerToken, nil, http.StatusOK)
	require.Contains(t, receipt.Body.String(), "图片过暗，猫咪特征不清楚")
	require.NotContains(t, request(http.MethodGet, prefix+"/sightings", otherToken, nil, http.StatusOK).Body.String(), "图片过暗")
	require.NoError(t, db.Take(&row, row.ID).Error)
	require.Empty(t, row.Crop)
	require.Empty(t, row.ReviewData)
	require.Empty(t, row.Observation)
	require.Nil(t, row.LatitudeE3)
	require.Nil(t, row.LongitudeE3)
	require.NoError(t, db.Model(&models.AdminLog{}).Where("action = ?", "驳回校园猫投稿").Count(&count).Error)
	require.EqualValues(t, 1, count)

	replies <- newCatReply
	another := recognitionPath(6)
	request(http.MethodPut, another, ownerToken, stagedInput, http.StatusAccepted)
	poll(another)
	payload["regions"] = []int{0}
	request(http.MethodPost, another+"/publish", ownerToken, payload, http.StatusOK)
	var entry models.CampusCatSighting
	require.NoError(t, db.Where("status = ?", awaitingReview).Take(&entry).Error)
	checkMapped()
	approve(entry.ID)
	checkMapped(entry.ID)
	request(http.MethodDelete, fmt.Sprintf("%s/sightings/%d", prefix, entry.ID), ownerToken, nil, 204)
	checkMapped()

	catalog := make([]models.CampusCat, pageSize+1)
	for i := range catalog {
		catalog[i].Name = "长尾"
	}
	require.NoError(t, db.Create(&catalog).Error)
	observations := make([]models.CampusCatSighting, len(catalog))
	for i := range observations {
		observations[i] = models.CampusCatSighting{
			CatID: &catalog[i].ID, OwnerID: ownerID, Recognition: fmt.Sprintf("cats-%032x", 100+i),
			CampusVerified: true, Status: confirmed, ObservedAt: &observed,
		}
	}
	require.NoError(t, db.Create(&observations).Error)
	type atlasPage struct {
		Cats     []catCard `json:"cats"`
		Next     uint      `json:"next_after_id"`
		NextSeen string    `json:"next_after_seen"`
	}
	var first, second atlasPage
	search := "/cats/api/home?sort=recent&q=" + url.QueryEscape("长尾")
	require.NoError(t, json.Unmarshal(request(http.MethodGet, search, "", nil, http.StatusOK).Body.Bytes(), &first))
	require.Len(t, first.Cats, pageSize)
	require.Equal(t, catalog[len(catalog)-1].ID, first.Cats[0].ID)
	require.WithinDuration(t, observed, first.Cats[0].LastSeen, time.Microsecond)
	page := fmt.Sprintf("%s&after_id=%d&after_seen=%s", search, first.Next, url.QueryEscape(first.NextSeen))
	require.NoError(t, json.Unmarshal(request(http.MethodGet, page, "", nil, http.StatusOK).Body.Bytes(), &second))
	require.Len(t, second.Cats, 1)
	require.Equal(t, catalog[0].ID, second.Cats[0].ID)
	require.Zero(t, second.Next)
	var feedPage struct {
		Sightings []publicSighting `json:"sightings"`
		Next      uint             `json:"next_after_id"`
		Seen      string           `json:"next_after_seen"`
	}
	require.NoError(t, json.Unmarshal(request(http.MethodGet, "/cats/api/feed", "", nil, http.StatusOK).Body.Bytes(), &feedPage))
	require.Len(t, feedPage.Sightings, pageSize)
	require.Equal(t, observations[len(observations)-1].ID, feedPage.Sightings[0].ID)
	require.Equal(t, "长尾", feedPage.Sightings[0].CatName)
	require.NoError(t, json.Unmarshal(request(http.MethodGet, fmt.Sprintf("/cats/api/feed?after_id=%d&after_seen=%s", feedPage.Next, url.QueryEscape(feedPage.Seen)), "", nil, http.StatusOK).Body.Bytes(), &feedPage))
	require.Len(t, feedPage.Sightings, 1)
	require.Equal(t, observations[0].ID, feedPage.Sightings[0].ID)
	matches := request(http.MethodGet, fmt.Sprintf("/cats/api/home?q=%%23%d", catalog[0].ID), "", nil, http.StatusOK)
	require.NoError(t, json.Unmarshal(matches.Body.Bytes(), &second))
	require.Len(t, second.Cats, 1)
	require.Equal(t, catalog[0].ID, second.Cats[0].ID)
	t.Run("合并保票并修正待审快照", func(t *testing.T) {
		src, dst := catalog[0].ID, catalog[1].ID
		ballot := models.CampusCatSighting{OwnerID: ownerID, Recognition: "merge-ballot", Status: pending, CampusVerified: true}
		require.NoError(t, db.Create(&ballot).Error)
		oa := models.CampusCatOption{SightingID: ballot.ID, CatID: &src}
		ob := models.CampusCatOption{SightingID: ballot.ID, CatID: &dst}
		require.NoError(t, db.Create(&oa).Error)
		require.NoError(t, db.Create(&ob).Error)
		require.NoError(t, db.Create(&models.CampusCatVote{SightingID: ballot.ID, UserID: otherID, OptionID: oa.ID}).Error)
		snap, err := json.Marshal(reviewEvidence{Candidates: []candidate{{ID: src, Score: .95}, {ID: dst, Score: .8}}, NewScore: .1, ReferenceComplete: true})
		require.NoError(t, err)
		draft := models.CampusCatSighting{OwnerID: ownerID, Recognition: "merge-draft", Status: awaitingReview, CampusVerified: true, ReviewData: snap}
		require.NoError(t, db.Create(&draft).Error)
		request(http.MethodPost, fmt.Sprintf("/api/admin/campus-cats/cats/%d/merge", src), adminToken, gin.H{"target_cat_id": dst}, 200)
		var vote models.CampusCatVote
		require.NoError(t, db.Where("sighting_id = ? AND user_id = ?", ballot.ID, otherID).Take(&vote).Error)
		require.Equal(t, ob.ID, vote.OptionID)
		reply := request(http.MethodPost, reviewPath(draft.ID), adminToken, gin.H{"action": "approve"}, 200)
		var assigned struct {
			CatID uint `json:"cat_id"`
		}
		require.NoError(t, json.Unmarshal(reply.Body.Bytes(), &assigned))
		require.Equal(t, dst, assigned.CatID)
	})

}

type mapRoundTrip func(*http.Request) (*http.Response, error)

func (f mapRoundTrip) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestMapProxy(t *testing.T) {
	const secret, key = "qa-private", "qa-public"
	for _, path := range []string{"/v3/log/init", "/v3/assistant/coordinate/convert"} {
		t.Run(path, func(t *testing.T) {
			client := &http.Client{Transport: mapRoundTrip(func(r *http.Request) (*http.Response, error) {
				require.Equal(t, "restapi.amap.com", r.URL.Host)
				require.Equal(t, path, r.URL.Path)
				require.Equal(t, secret, r.URL.Query().Get("jscode"))
				require.Empty(t, r.Header.Get("Cookie"))
				require.Empty(t, r.Header.Get("Authorization"))
				return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader("cb({});"))}, nil
			})}
			r := gin.New()
			r.GET("/_AMapService"+path, mapProxy(path, key, secret, client))
			for _, tc := range []struct {
				ref    string
				status int
			}{{"https://campus.test/cats/map", 200}, {"https://campus.test/not-the-map", 403}, {"https://other.test/cats/map", 403}} {
				req := httptest.NewRequest("GET", "https://campus.test/_AMapService"+path+"?key=qa-public&callback=cb&jscode=ignore", nil)
				req.Header.Set("Referer", tc.ref)
				req.Header.Set("Cookie", "qa=ignored")
				req.Header.Set("Authorization", "Bearer ignored")
				w := httptest.NewRecorder()
				r.ServeHTTP(w, req)
				require.Equal(t, tc.status, w.Code)
				require.NotContains(t, w.Body.String(), secret)
			}
		})
	}
}

func TestMarketCampusMapWithoutCatFeed(t *testing.T) {
	t.Setenv("CAMPUS_CATS_AMAP_JS_KEY", "")
	t.Setenv("CAMPUS_CATS_AMAP_ANDROID_KEY", " android-test-key ")
	r := gin.New()
	RegisterMap(r, false)
	for _, area := range CampusAreas {
		code, _ := campusAdmission(&sightingSite{Lat: area.Lat, Lon: area.Lon, Source: "photo"}, time.Now())
		require.Empty(t, code, area.ID)
	}
	for _, route := range []struct {
		path   string
		status int
		body   string
	}{
		{"/cats/map", http.StatusNotFound, ""},
		{"/cats/map?mode=pick", http.StatusOK, "market-campus-area"},
		{"/cats/api/areas", http.StatusOK, "central"},
		{"/cats/api/map-config", http.StatusOK, `"android_key":"android-test-key"`},
	} {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, route.path, nil))
		require.Equal(t, route.status, w.Code)
		require.Contains(t, w.Body.String(), route.body)
	}
}

func TestCampusCatPureHelpers(t *testing.T) {
	cases := []struct {
		name string
		raw  string
		want string
	}{
		{name: "plain json", raw: `{"cats":[]}`, want: `{"cats":[]}`},
		{name: "fenced json", raw: "```json\n{\"cats\":[]}\n```", want: `{"cats":[]}`},
		{name: "with prefix text", raw: "结果如下：{\"cats\":[]}完毕", want: `{"cats":[]}`},
	}
	for _, tc := range cases {
		require.Equal(t, tc.want, extractJSONObject(tc.raw), tc.name)
	}

	cleaned, ok := sanitizeProfileInput(catProfileInput{Name: "  大橘  ", Coat: "橘猫", Neutered: "yes"}, true)
	require.True(t, ok)
	require.Equal(t, "大橘", cleaned.Name)
	_, ok = sanitizeProfileInput(catProfileInput{Neutered: "invalid"}, true)
	require.False(t, ok)
	_, ok = sanitizeProfileInput(catProfileInput{Name: strings.Repeat("猫", 41)}, true)
	require.False(t, ok)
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
