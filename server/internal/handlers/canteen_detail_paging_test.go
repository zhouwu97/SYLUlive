package handlers

import (
	"encoding/json"
	"fmt"
	"math"
	"net/http"
	"slices"
	"testing"
	"time"

	"shenliyuan/internal/models"
)

func seedDetailReviews(t *testing.T, h *CanteenHandler, n int) {
	t.Helper()
	for i := 0; i < n; i++ {
		u := createVerifiedUser(t, h.db, uint(700+i), fmt.Sprintf("评价者%d", i))
		taste := 1 + i%5
		resp := performCanteenRequest(t, h.CreateReview, http.MethodPost, "/api/canteens/88/reviews", mapParams("id", "88"), u.ID,
			fmt.Sprintf(`{"taste_score":%d,"value_score":%d,"queue_score":%d,"hygiene_score":%d,"service_score":%d,"comment":"第%d条"}`, taste, taste, taste, taste, taste, i))
		if resp.Code != http.StatusCreated {
			t.Fatalf("seed review %d status=%d body=%s", i, resp.Code, resp.Body.String())
		}
	}
	// 一条旧版评分，确认混合流仍包含 legacy 数据。
	legacyUser := createVerifiedUser(t, h.db, 799, "老用户")
	if err := h.db.Create(&models.CanteenRating{CanteenID: 88, UserID: legacyUser.ID, Star: 5, Comment: "旧版好评", Status: "active"}).Error; err != nil {
		t.Fatal(err)
	}
}

func TestDetailCompactReturnsFirstPageOnly(t *testing.T) {
	h, _, _ := prepareReviewV2DB(t)
	seedDetailReviews(t, h, 7)

	// 跨过半衰期、最低权重和旧评分三种边界，对照排行榜的 Go 聚合结果。
	if err := h.db.Model(&models.CanteenReviewEvent{}).Where("user_id = ?", 700).Update("created_at", time.Now().AddDate(0, 0, -180)).Error; err != nil {
		t.Fatal(err)
	}
	if err := h.db.Model(&models.CanteenRating{}).Where("user_id = ?", 799).Update("created_at", time.Now().AddDate(-3, 0, 0)).Error; err != nil {
		t.Fatal(err)
	}
	if err := h.db.Model(&models.User{}).Where("id = ?", 700).Update("credit_score", 20).Error; err != nil {
		t.Fatal(err)
	}
	expected, err := h.queryCanteenStatsFor([]uint{88}, true)
	if err != nil || len(expected) != 1 {
		t.Fatalf("ranking stats: %v, %v", expected, err)
	}

	full := performCanteenRequest(t, h.GetDetail, http.MethodGet, "/api/canteens/88", mapParams("id", "88"), 0, "")
	if full.Code != http.StatusOK {
		t.Fatalf("full status=%d body=%s", full.Code, full.Body.String())
	}
	var fullBody map[string]interface{}
	_ = json.Unmarshal(full.Body.Bytes(), &fullBody)
	if len(fullBody["display_reviews"].([]interface{})) != 8 || len(fullBody["reviews"].([]interface{})) != 7 {
		t.Fatalf("full mode must keep old payload: display=%d reviews=%d",
			len(fullBody["display_reviews"].([]interface{})), len(fullBody["reviews"].([]interface{})))
	}

	compact := performCanteenRequest(t, h.GetDetail, http.MethodGet, "/api/canteens/88?compact=1&review_limit=3", mapParams("id", "88"), 0, "")
	if compact.Code != http.StatusOK {
		t.Fatalf("compact status=%d body=%s", compact.Code, compact.Body.String())
	}
	var body map[string]interface{}
	_ = json.Unmarshal(compact.Body.Bytes(), &body)
	if len(body["display_reviews"].([]interface{})) != 3 || body["display_reviews_total"].(float64) != 8 ||
		body["display_reviews_has_more"] != true {
		t.Fatalf("compact page=%v total=%v has_more=%v", len(body["display_reviews"].([]interface{})), body["display_reviews_total"], body["display_reviews_has_more"])
	}
	if len(body["reviews"].([]interface{})) != 0 || len(body["ratings"].([]interface{})) != 0 {
		t.Fatalf("compact mode should not resend legacy lists")
	}
	if body["average_star"] != expected[0].AverageStar || body["visit_review_count"] != float64(expected[0].VisitReviewCount) || body["rating_count"] != float64(expected[0].RatingCount) {
		t.Fatalf("detail count=%v visits=%v average=%v, ranking=%+v", body["rating_count"], body["visit_review_count"], body["average_star"], expected[0])
	}
	for key, want := range expected[0].DimensionScores {
		if got := body["dimension_scores"].(map[string]interface{})[key]; got != want {
			t.Fatalf("dimension %s=%v want %v", key, got, want)
		}
	}
	// 摘要只统计这一家店，结果必须和全量统计一致。
	// 时间衰减让两次请求之间的平均分有极小差异，用容差比较。
	if body["rating_count"] != fullBody["rating_count"] ||
		math.Abs(body["average_star"].(float64)-fullBody["average_star"].(float64)) > 1e-6 ||
		body["visit_review_count"] != fullBody["visit_review_count"] {
		t.Fatalf("compact stats differ: %v/%v/%v vs %v/%v/%v", body["rating_count"], body["average_star"], body["visit_review_count"],
			fullBody["rating_count"], fullBody["average_star"], fullBody["visit_review_count"])
	}
}

func TestDisplayReviewsPagingMatchesFullOrder(t *testing.T) {
	h, _, _ := prepareReviewV2DB(t)
	seedDetailReviews(t, h, 7)
	fetch := func(query string) map[string]interface{} {
		resp := performCanteenRequest(t, h.GetDisplayReviews, http.MethodGet, "/api/canteens/88/display-reviews"+query, mapParams("id", "88"), 0, "")
		if resp.Code != http.StatusOK {
			t.Fatalf("%s status=%d body=%s", query, resp.Code, resp.Body.String())
		}
		var body map[string]interface{}
		_ = json.Unmarshal(resp.Body.Bytes(), &body)
		return body
	}
	ids := func(items []interface{}) []string {
		out := make([]string, 0, len(items))
		for _, item := range items {
			m := item.(map[string]interface{})
			out = append(out, fmt.Sprintf("%v:%v", m["source"], m["id"]))
		}
		return out
	}
	all := ids(fetch("?sort=latest&limit=50")["items"].([]interface{}))
	if len(all) != 8 {
		t.Fatalf("all=%v", all)
	}
	first := fetch("?sort=latest&limit=5")
	second := fetch("?sort=latest&limit=5&offset=5")
	if first["has_more"] != true || second["has_more"] != false || second["next_offset"].(float64) != 8 {
		t.Fatalf("paging flags first=%v second=%v", first["has_more"], second["has_more"])
	}
	joined := append(ids(first["items"].([]interface{})), ids(second["items"].([]interface{}))...)
	if fmt.Sprint(joined) != fmt.Sprint(all) {
		t.Fatalf("paged order %v != full order %v", joined, all)
	}
	beyond := fetch("?offset=12&limit=5")
	if beyond["total"] != float64(8) || len(beyond["items"].([]interface{})) != 0 || beyond["has_more"] != false {
		t.Fatalf("beyond last page: %v", beyond)
	}
	low := fetch("?filter=low&limit=50")
	if low["total"].(float64) != 4 { // taste 1、2 各两人（共 7 人：1,2,3,4,5,1,2）
		t.Fatalf("low filter total=%v", low["total"])
	}
	if code := performCanteenRequest(t, h.GetDisplayReviews, http.MethodGet, "/x?limit=0", mapParams("id", "88"), 0, "").Code; code != http.StatusBadRequest {
		t.Fatalf("limit=0 status=%d", code)
	}
	if code := performCanteenRequest(t, h.GetDisplayReviews, http.MethodGet, "/x", mapParams("id", "999"), 0, "").Code; code != http.StatusNotFound {
		t.Fatalf("missing canteen status=%d", code)
	}
}

func TestDisplayReviewPageCountsActiveHistoryPerAuthor(t *testing.T) {
	h, _, _ := prepareReviewV2DB(t)
	for i, n := range []int{2, 3, 1} {
		u := createVerifiedUser(t, h.db, uint(700+i), fmt.Sprintf("评价者%d", i))
		for j := 0; j < n; j++ {
			event := models.CanteenReviewEvent{CanteenID: 88, UserID: u.ID, OverallScore: float64(3 + i)}
			if err := h.db.Create(&event).Error; err != nil {
				t.Fatal(err)
			}
		}
	}
	hidden := models.CanteenReviewEvent{CanteenID: 88, UserID: 700, Status: models.ReviewEventStatusHidden}
	if err := h.db.Create(&hidden).Error; err != nil {
		t.Fatal(err)
	}
	resp := performCanteenRequest(t, h.GetDisplayReviews, http.MethodGet,
		"/api/canteens/88/display-reviews?sort=best&offset=1&limit=2", mapParams("id", "88"), 0, "")
	var body struct {
		Items []models.CanteenReviewEvent
		Total int
	}
	if err := json.Unmarshal(resp.Body.Bytes(), &body); err != nil || body.Total != 3 || len(body.Items) != 2 {
		t.Fatalf("unexpected page: %s", resp.Body.String())
	}
	for i, count := range []int{3, 2} {
		item := body.Items[i]
		if item.UserName != fmt.Sprintf("评价者%d", 1-i) || item.HistoryCount != count {
			t.Fatalf("item %d: author=%s history=%d, want %d", i, item.UserName, item.HistoryCount, count)
		}
	}
}

func seedReviewPhoto(t *testing.T, h *CanteenHandler, event models.CanteenReviewEvent, status string) {
	t.Helper()
	name := fmt.Sprintf("菜品%d", event.ID)
	dish := models.CanteenDish{CanteenID: event.CanteenID, Name: name, NormalizedName: name, Status: models.DishStatusActive, CreatedBy: event.UserID}
	if err := h.db.Create(&dish).Error; err != nil {
		t.Fatal(err)
	}
	file := createTestFile(t, h.db, event.ID, event.UserID, models.FileAccessPrivate)
	photo := models.CanteenDishPhoto{DishID: dish.ID, UserID: event.UserID, FileID: file.ID, ReviewEventID: &event.ID, Status: status}
	if err := h.db.Create(&photo).Error; err != nil {
		t.Fatal(err)
	}
}

func TestReviewPagingFiltersAndOrder(t *testing.T) {
	h, shop, _ := prepareReviewV2DB(t)
	now := time.Date(2026, 6, 1, 11, 30, 0, 123000000, time.UTC)
	events := []models.CanteenReviewEvent{
		{ID: 1, UserID: 101, OverallScore: 5, Images: "[1]"},
		{ID: 2, UserID: 101, OverallScore: 2.0000001, Images: " [] "},
		{ID: 3, UserID: 102, OverallScore: 4, HelpfulCount: 4, UnhelpfulCount: 1},
		{ID: 4, UserID: 103, OverallScore: 4, Images: "[2]", HelpfulCount: 2, Comment: "好"},
		{ID: 5, UserID: 104, OverallScore: 3.9999999, Images: "null", Comment: "\t", HelpfulCount: 2},
		{ID: 6, UserID: 105, OverallScore: 3, CreatedAt: now.Add(time.Hour)},
		{ID: 7, UserID: 102, OverallScore: 5, Status: models.ReviewEventStatusHidden, CreatedAt: now.Add(2 * time.Hour)},
		{ID: 8, UserID: 106, OverallScore: 5, ScoreVersion: 1},
	}
	for i := range events {
		events[i].CanteenID = shop.ID
		if events[i].CreatedAt.IsZero() {
			events[i].CreatedAt = now
		}
	}
	if err := h.db.Create(&events).Error; err != nil {
		t.Fatal(err)
	}
	seedReviewPhoto(t, h, events[2], models.DishPhotoStatusApproved)
	seedReviewPhoto(t, h, events[4], models.DishPhotoStatusPending)
	ratings := []models.CanteenRating{
		{ID: 9, CanteenID: shop.ID, UserID: 101, Star: 5, Images: "[3]", CreatedAt: now},
		{ID: 10, CanteenID: shop.ID, UserID: 107, Star: 5, HelpfulCount: 3, CreatedAt: now},
		{ID: 11, CanteenID: shop.ID, UserID: 108, Star: 1, Images: "[4]", CreatedAt: now.Add(-time.Hour)},
	}
	if err := h.db.Create(&ratings).Error; err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		endpoint, query string
		viewer          uint
		want            []uint
	}{
		{"reviews", "sort=latest", 0, []uint{6, 5, 4, 3, 2}},
		{"reviews", "sort=best", 0, []uint{4, 3, 5, 6, 2}},
		{"reviews", "filter=high", 0, []uint{5, 4, 3}},
		{"reviews", "filter=low", 0, []uint{2}},
		{"reviews", "filter=with_image", 104, []uint{4, 3}},
		{"reviews", "history=1&sort=best", 0, []uint{1, 4, 3, 5, 6, 2}},
		{"display-reviews", "sort=latest", 0, []uint{6, 5, 4, 3, 2, 10, 11}},
		{"display-reviews", "sort=best", 0, []uint{10, 4, 3, 5, 6, 2, 11}},
		{"display-reviews", "filter=high", 0, []uint{10, 4, 3, 5}},
		{"display-reviews", "filter=low", 0, []uint{2, 11}},
		{"display-reviews", "filter=with_image", 0, []uint{4, 3, 11}},
		{"display-reviews", "filter=with_image", 104, []uint{4, 3, 5, 11}},
	} {
		t.Run(fmt.Sprintf("%s/%s/viewer%d", tc.endpoint, tc.query, tc.viewer), func(t *testing.T) {
			handler := h.GetReviews
			if tc.endpoint == "display-reviews" {
				handler = h.GetDisplayReviews
			}
			var got []uint
			var cursor string
			for offset := 0; offset < len(tc.want); offset += 2 {
				url := fmt.Sprintf("/api/canteens/88/%s?%s&limit=2", tc.endpoint, tc.query)
				if tc.endpoint == "reviews" {
					url += "&cursor=" + cursor
				} else {
					url += fmt.Sprintf("&offset=%d", offset)
				}
				resp := performCanteenRequest(t, handler, http.MethodGet, url, mapParams("id", "88"), tc.viewer, "")
				var page struct {
					Items      []models.CanteenReviewEvent
					NextCursor string `json:"next_cursor"`
					HasMore    bool   `json:"has_more"`
					Total      int
				}
				if err := json.Unmarshal(resp.Body.Bytes(), &page); err != nil || resp.Code != http.StatusOK || len(page.Items) != min(2, len(tc.want)-offset) {
					t.Fatalf("%s: %s", url, resp.Body.String())
				}
				for _, item := range page.Items {
					got = append(got, item.ID)
				}
				more := len(got) < len(tc.want)
				if tc.endpoint == "reviews" {
					cursor = page.NextCursor
					if (cursor != "") != more {
						t.Fatalf("cursor=%q more=%t", cursor, more)
					}
				} else if page.Total != len(tc.want) || page.HasMore != more {
					t.Fatalf("total=%d more=%t", page.Total, page.HasMore)
				}
			}
			if !slices.Equal(got, tc.want) {
				t.Fatalf("got %v want %v", got, tc.want)
			}
		})
	}
}
