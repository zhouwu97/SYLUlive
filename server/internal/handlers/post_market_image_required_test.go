package handlers

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strconv"
	"strings"
	"testing"
	"time"

	"shenliyuan/internal/models"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"
)

func TestMarketPostRequiresImage(t *testing.T) {
	tests := []struct {
		name     string
		boardID  models.BoardID
		postType string
		want     bool
	}{
		{name: "普通集市帖子", boardID: models.BoardMarket, postType: "sell", want: true},
		{name: "历史集市帖子类型", boardID: models.BoardMarket, postType: "marketplace_sell", want: true},
		{name: "曝光帖子", boardID: models.BoardMarket, postType: "exposure", want: false},
		{name: "寻物", boardID: models.BoardMarket, postType: "lost", want: true},
		{name: "招领", boardID: models.BoardMarket, postType: "found", want: true},
		{name: "非集市帖子", boardID: models.BoardShuitie, postType: "sell", want: false},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := marketPostRequiresImage(tt.boardID, tt.postType); got != tt.want {
				t.Fatalf("marketPostRequiresImage()=%v, want %v", got, tt.want)
			}
		})
	}
}

func TestMarketTaskDeadlineAndRenewal(t *testing.T) {
	db := newMarketTagsTestDB(t)
	user := createMarketTagsTestUser(t, db, "20261205")
	h := NewPostHandler(db, "", "")
	form := marketImageRequiredForm("proxy")
	image := createMarketTagsTestImage(t, db, user.ID)
	form.Set("file_ids", strconv.FormatUint(uint64(image.ID), 10))
	for _, hours := range []string{"0", "169", "2.5"} {
		form.Set("market_duration_hours", hours)
		response := performMarketContactRequest(t, h.Create, user.ID, 0, form)
		require.Equal(t, http.StatusBadRequest, response.Code, response.Body.String())
	}
	form.Set("market_duration_hours", "36")
	response := performMarketContactRequest(t, h.Create, user.ID, 0, form)
	require.Equal(t, http.StatusCreated, response.Code, response.Body.String())
	var post models.Post
	require.NoError(t, json.Unmarshal(response.Body.Bytes(), &post))
	require.NotNil(t, post.MarketExpiresAt)
	require.Equal(t, 36*time.Hour, post.MarketExpiresAt.Sub(post.CreatedAt))

	require.NoError(t, db.Model(&post).UpdateColumn("market_expires_at", time.Now().Add(-time.Hour)).Error)
	before := getListRequest(t, h, 0, "board=2&type=proxy")
	require.Equal(t, http.StatusOK, before.Code, before.Body.String())
	require.Empty(t, decodeFeedList(t, before).Posts)

	other := createMarketTagsTestUser(t, db, "20261206")
	patchStatus := func(viewer uint, body string) *httptest.ResponseRecorder {
		t.Helper()
		id := strconv.FormatUint(uint64(post.ID), 10)
		recorder := httptest.NewRecorder()
		c, _ := gin.CreateTestContext(recorder)
		c.Params = gin.Params{{Key: "id", Value: id}}
		c.Set("user_id", viewer)
		c.Request = httptest.NewRequest(http.MethodPatch, "/api/posts/"+id+"/status", strings.NewReader(body))
		c.Request.Header.Set("Content-Type", "application/json")
		h.UpdateStatus(c)
		return recorder
	}
	require.Equal(t, http.StatusForbidden, patchStatus(other.ID, "{\"status\":\"normal\",\"market_duration_hours\":48}").Code)
	require.Equal(t, http.StatusBadRequest, patchStatus(user.ID, "{\"status\":\"normal\",\"market_duration_hours\":169}").Code)
	renewedAt := time.Now()
	renewed := patchStatus(user.ID, "{\"status\":\"normal\",\"market_duration_hours\":48}")
	require.Equal(t, http.StatusOK, renewed.Code, renewed.Body.String())

	var after models.Post
	require.NoError(t, json.Unmarshal(renewed.Body.Bytes(), &after))
	require.Equal(t, post.ID, after.ID)
	require.True(t, post.CreatedAt.Equal(after.CreatedAt))
	require.NotNil(t, after.MarketExpiresAt)
	require.WithinDuration(t, renewedAt.Add(48*time.Hour), *after.MarketExpiresAt, time.Second)
	list := getListRequest(t, h, 0, "board=2&type=proxy")
	require.Equal(t, http.StatusOK, list.Code, list.Body.String())
	require.Len(t, decodeFeedList(t, list).Posts, 1)
}

func TestMarketLostFoundDetails(t *testing.T) {
	db := newMarketTagsTestDB(t)
	user := createMarketTagsTestUser(t, db, "20261207")
	h := NewPostHandler(db, "", "")
	form := marketImageRequiredForm("found")
	eventAt := time.Now().UTC().Add(-time.Hour).Truncate(time.Second)
	form.Set("lost_found_at", eventAt.Format(time.RFC3339))
	form.Set("lost_found_place", "图书馆二楼")
	form.Set("lost_found_area", "off-campus")
	response := performMarketContactRequest(t, h.Create, user.ID, 0, form)
	require.Equal(t, http.StatusBadRequest, response.Code, response.Body.String())
	form.Set("lost_found_area", "central")
	response = performMarketContactRequest(t, h.Create, user.ID, 0, form)
	assertMarketImageRequired(t, response)
	image := createMarketTagsTestImage(t, db, user.ID)
	form.Set("file_ids", strconv.FormatUint(uint64(image.ID), 10))
	response = performMarketContactRequest(t, h.Create, user.ID, 0, form)
	require.Equal(t, http.StatusCreated, response.Code, response.Body.String())
	var post models.Post
	require.NoError(t, json.Unmarshal(response.Body.Bytes(), &post))
	require.Equal(t, eventAt, *post.LostFoundAt)
	require.Equal(t, "图书馆二楼", post.LostFoundPlace)
	require.Equal(t, "central", post.LostFoundArea)
	require.Len(t, post.Images, 1)

	form.Del("lost_found_at")
	form.Del("lost_found_place")
	form.Del("lost_found_area")
	form.Del("file_ids")
	response = performMarketContactRequest(t, h.Update, user.ID, post.ID, form)
	require.Equal(t, http.StatusOK, response.Code, response.Body.String())
	require.NoError(t, db.First(&post, post.ID).Error)
	require.Equal(t, "图书馆二楼", post.LostFoundPlace)

	form.Set("file_ids", "")
	response = performMarketContactRequest(t, h.Update, user.ID, post.ID, form)
	assertMarketImageRequired(t, response)
	var imageCount int64
	require.NoError(t, db.Model(&models.PostImage{}).Where("post_id = ?", post.ID).Count(&imageCount).Error)
	require.EqualValues(t, 1, imageCount)
}

func TestMarketTypeChangeTightensOrSetsExpiry(t *testing.T) {
	db := newMarketTagsTestDB(t)
	user := createMarketTagsTestUser(t, db, "20261208")
	h := NewPostHandler(db, "", "")
	image := createMarketTagsTestImage(t, db, user.ID)

	exposureForm := marketImageRequiredForm("exposure")
	createResp := performMarketContactRequest(t, h.Create, user.ID, 0, exposureForm)
	require.Equal(t, http.StatusCreated, createResp.Code, createResp.Body.String())
	var post models.Post
	require.NoError(t, json.Unmarshal(createResp.Body.Bytes(), &post))
	require.Nil(t, post.MarketExpiresAt)

	sellForm := marketImageRequiredForm("sell")
	sellForm.Set("file_ids", strconv.FormatUint(uint64(image.ID), 10))
	updateResp := performMarketContactRequest(t, h.Update, user.ID, post.ID, sellForm)
	require.Equal(t, http.StatusOK, updateResp.Code, updateResp.Body.String())
	require.NoError(t, db.First(&post, post.ID).Error)
	require.NotNil(t, post.MarketExpiresAt)
	require.WithinDuration(t, post.CreatedAt.Add(30*24*time.Hour), *post.MarketExpiresAt, time.Second)

	buyForm := marketImageRequiredForm("buy")
	buyForm.Set("file_ids", strconv.FormatUint(uint64(image.ID), 10))
	updateResp = performMarketContactRequest(t, h.Update, user.ID, post.ID, buyForm)
	require.Equal(t, http.StatusOK, updateResp.Code, updateResp.Body.String())
	require.NoError(t, db.First(&post, post.ID).Error)
	require.NotNil(t, post.MarketExpiresAt)
	require.WithinDuration(t, post.CreatedAt.Add(14*24*time.Hour), *post.MarketExpiresAt, time.Second)

	// 从较短的 buy 切回较长的 sell 时不得推迟既有截止时间。
	beforeDeadline := *post.MarketExpiresAt
	updateResp = performMarketContactRequest(t, h.Update, user.ID, post.ID, sellForm)
	require.Equal(t, http.StatusOK, updateResp.Code, updateResp.Body.String())
	require.NoError(t, db.First(&post, post.ID).Error)
	require.True(t, beforeDeadline.Equal(*post.MarketExpiresAt))
}

func TestMarketRenewReturnsStructuredDenialCode(t *testing.T) {
	db := newMarketTagsTestDB(t)
	user := createMarketTagsTestUser(t, db, "20261209")
	h := NewPostHandler(db, "", "")
	image := createMarketTagsTestImage(t, db, user.ID)
	form := marketImageRequiredForm("sell")
	form.Set("file_ids", strconv.FormatUint(uint64(image.ID), 10))
	createResp := performMarketContactRequest(t, h.Create, user.ID, 0, form)
	require.Equal(t, http.StatusCreated, createResp.Code, createResp.Body.String())
	var post models.Post
	require.NoError(t, json.Unmarshal(createResp.Body.Bytes(), &post))

	require.NoError(t, db.Where("user_id = ?", user.ID).Delete(&models.AcademicIdentityBinding{}).Error)
	require.NoError(t, db.Where("user_id = ?", user.ID).Delete(&models.AcademicAccountConfig{}).Error)
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", user.ID).Updates(map[string]any{
		"edu_bound":           false,
		"edu_authorized":      false,
		"student_verified_at": nil,
	}).Error)

	id := strconv.FormatUint(uint64(post.ID), 10)
	renew := func() *httptest.ResponseRecorder {
		recorder := httptest.NewRecorder()
		c, _ := gin.CreateTestContext(recorder)
		c.Params = gin.Params{{Key: "id", Value: id}}
		c.Set("user_id", user.ID)
		c.Request = httptest.NewRequest(http.MethodPatch, "/api/posts/"+id+"/status", strings.NewReader(`{"status":"normal"}`))
		c.Request.Header.Set("Content-Type", "application/json")
		h.UpdateStatus(c)
		return recorder
	}

	recorder := renew()
	require.Equal(t, http.StatusForbidden, recorder.Code, recorder.Body.String())
	var body map[string]string
	require.NoError(t, json.Unmarshal(recorder.Body.Bytes(), &body))
	require.Equal(t, "market_student_unverified", body["code"])

	require.NoError(t, db.Model(&models.User{}).Where("id = ?", user.ID).Update("account_status", "disabled").Error)
	recorder = renew()
	require.Equal(t, http.StatusForbidden, recorder.Code, recorder.Body.String())
	body = map[string]string{}
	require.NoError(t, json.Unmarshal(recorder.Body.Bytes(), &body))
	require.Equal(t, "market_account_restricted", body["code"])
}

func TestCreateMarketPostRequiresImage(t *testing.T) {
	db := newMarketTagsTestDB(t)
	user := createMarketTagsTestUser(t, db, "20260901")

	recorder := performMarketContactRequest(
		t,
		NewPostHandler(db, "", "").Create,
		user.ID,
		0,
		marketImageRequiredForm("sell"),
	)
	assertMarketImageRequired(t, recorder)

	var postCount int64
	if err := db.Model(&models.Post{}).Count(&postCount).Error; err != nil {
		t.Fatalf("count posts: %v", err)
	}
	if postCount != 0 {
		t.Fatalf("post count=%d, want 0", postCount)
	}
}

func TestCreateMarketPostAllowsValidImageAndExposureWithoutImage(t *testing.T) {
	t.Run("有效图片", func(t *testing.T) {
		db := newMarketTagsTestDB(t)
		user := createMarketTagsTestUser(t, db, "20260902")
		image := createMarketTagsTestImage(t, db, user.ID)
		form := marketImageRequiredForm("sell")
		form.Set("file_ids", strconv.FormatUint(uint64(image.ID), 10))

		recorder := performMarketContactRequest(
			t,
			NewPostHandler(db, "", "").Create,
			user.ID,
			0,
			form,
		)
		if recorder.Code != http.StatusCreated {
			t.Fatalf("status=%d body=%s", recorder.Code, recorder.Body.String())
		}

		var post models.Post
		if err := json.Unmarshal(recorder.Body.Bytes(), &post); err != nil {
			t.Fatalf("decode response: %v", err)
		}
		var imageCount int64
		if err := db.Model(&models.PostImage{}).Where("post_id = ?", post.ID).Count(&imageCount).Error; err != nil {
			t.Fatalf("count post images: %v", err)
		}
		if imageCount != 1 {
			t.Fatalf("image count=%d, want 1", imageCount)
		}
	})

	t.Run("曝光帖子", func(t *testing.T) {
		db := newMarketTagsTestDB(t)
		user := createMarketTagsTestUser(t, db, "20260903")

		recorder := performMarketContactRequest(
			t,
			NewPostHandler(db, "", "").Create,
			user.ID,
			0,
			marketImageRequiredForm("exposure"),
		)
		if recorder.Code != http.StatusCreated {
			t.Fatalf("status=%d body=%s", recorder.Code, recorder.Body.String())
		}
	})
}

func TestUpdateMarketPostRejectsRemovingLastImage(t *testing.T) {
	db := newMarketTagsTestDB(t)
	user := createMarketTagsTestUser(t, db, "20260904")
	post := createMarketTagsTestPost(t, db, user.ID, "")

	var originalImage models.PostImage
	if err := db.Where("post_id = ?", post.ID).First(&originalImage).Error; err != nil {
		t.Fatalf("load original image: %v", err)
	}
	form := marketImageRequiredForm("sell")
	form.Del("board_id")
	form.Set("file_ids", "")

	recorder := performMarketContactRequest(
		t,
		NewPostHandler(db, "", "").Update,
		user.ID,
		post.ID,
		form,
	)
	assertMarketImageRequired(t, recorder)

	var imageCount int64
	if err := db.Model(&models.PostImage{}).Where("post_id = ?", post.ID).Count(&imageCount).Error; err != nil {
		t.Fatalf("count original images: %v", err)
	}
	if imageCount != 1 {
		t.Fatalf("image count=%d, want 1", imageCount)
	}
	var file models.File
	if err := db.First(&file, originalImage.FileID).Error; err != nil {
		t.Fatalf("load original file: %v", err)
	}
	if file.AccessScope != models.FileAccessPublic {
		t.Fatalf("file scope=%q, want %q", file.AccessScope, models.FileAccessPublic)
	}
}

func TestUpdateLegacyMarketPostRequiresImageUntilSupplemented(t *testing.T) {
	db := newMarketTagsTestDB(t)
	user := createMarketTagsTestUser(t, db, "20260905")
	post := models.Post{
		Title:    "历史商品",
		Content:  "历史无图内容",
		BoardID:  models.BoardMarket,
		AuthorID: user.ID,
		PostType: "marketplace_sell",
		Status:   models.PostStatusNormal,
	}
	if err := db.Create(&post).Error; err != nil {
		t.Fatalf("create legacy post: %v", err)
	}

	form := marketImageRequiredForm("marketplace_sell")
	form.Del("board_id")
	recorder := performMarketContactRequest(
		t,
		NewPostHandler(db, "", "").Update,
		user.ID,
		post.ID,
		form,
	)
	assertMarketImageRequired(t, recorder)

	image := createMarketTagsTestImage(t, db, user.ID)
	form.Set("file_ids", strconv.FormatUint(uint64(image.ID), 10))
	recorder = performMarketContactRequest(
		t,
		NewPostHandler(db, "", "").Update,
		user.ID,
		post.ID,
		form,
	)
	if recorder.Code != http.StatusOK {
		t.Fatalf("supplement image status=%d body=%s", recorder.Code, recorder.Body.String())
	}
}

func TestUpdateExposureToMarketPostRequiresImage(t *testing.T) {
	db := newMarketTagsTestDB(t)
	user := createMarketTagsTestUser(t, db, "20260906")
	post := models.Post{
		Title:    "曝光记录",
		Content:  "曝光内容",
		BoardID:  models.BoardMarket,
		AuthorID: user.ID,
		PostType: "exposure",
		Status:   models.PostStatusNormal,
	}
	if err := db.Create(&post).Error; err != nil {
		t.Fatalf("create exposure post: %v", err)
	}

	form := marketImageRequiredForm("sell")
	form.Del("board_id")
	recorder := performMarketContactRequest(
		t,
		NewPostHandler(db, "", "").Update,
		user.ID,
		post.ID,
		form,
	)
	assertMarketImageRequired(t, recorder)
}

func TestUpdateMarketPostToExposureAllowsRemovingImages(t *testing.T) {
	db := newMarketTagsTestDB(t)
	user := createMarketTagsTestUser(t, db, "20260907")
	post := createMarketTagsTestPost(t, db, user.ID, "")

	form := marketImageRequiredForm("exposure")
	form.Del("board_id")
	form.Set("file_ids", "")
	recorder := performMarketContactRequest(
		t,
		NewPostHandler(db, "", "").Update,
		user.ID,
		post.ID,
		form,
	)
	if recorder.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", recorder.Code, recorder.Body.String())
	}

	var saved models.Post
	if err := db.First(&saved, post.ID).Error; err != nil {
		t.Fatalf("load updated post: %v", err)
	}
	if saved.PostType != "exposure" {
		t.Fatalf("post type=%q, want exposure", saved.PostType)
	}
	var imageCount int64
	if err := db.Model(&models.PostImage{}).Where("post_id = ?", post.ID).Count(&imageCount).Error; err != nil {
		t.Fatalf("count post images: %v", err)
	}
	if imageCount != 0 {
		t.Fatalf("image count=%d, want 0", imageCount)
	}
}

func marketImageRequiredForm(postType string) url.Values {
	return url.Values{
		"board_id":  {"2"},
		"title":     {"测试商品"},
		"content":   {"商品描述"},
		"post_type": {postType},
		"price":     {"99"},
	}
}

func assertMarketImageRequired(t *testing.T, recorder interface {
	Result() *http.Response
}) {
	t.Helper()
	response := recorder.Result()
	defer response.Body.Close()
	if response.StatusCode != http.StatusBadRequest {
		t.Fatalf("status=%d, want %d", response.StatusCode, http.StatusBadRequest)
	}
	var body struct {
		Code  string `json:"code"`
		Error string `json:"error"`
	}
	if err := json.NewDecoder(response.Body).Decode(&body); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if body.Code != "market_image_required" {
		t.Fatalf("code=%q, want market_image_required", body.Code)
	}
	if body.Error != "普通集市帖子至少需要上传 1 张图片" {
		t.Fatalf("error=%q", body.Error)
	}
}
