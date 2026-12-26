package handlers

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strconv"
	"strings"
	"testing"

	"shenliyuan/internal/models"

	"github.com/gin-gonic/gin"
	"github.com/stretchr/testify/require"
)

func performArticlePostRequest(
	t *testing.T,
	handler func(*gin.Context),
	userID uint,
	role string,
	postID uint,
	form url.Values,
) *httptest.ResponseRecorder {
	t.Helper()
	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	c.Set("user_id", userID)
	if role != "" {
		c.Set("role", role)
	}
	method := http.MethodPost
	target := "/api/posts"
	if postID > 0 {
		method = http.MethodPut
		idStr := strconv.FormatUint(uint64(postID), 10)
		target = "/api/posts/" + idStr
		c.Params = gin.Params{{Key: "id", Value: idStr}}
	}
	req := httptest.NewRequest(method, target, strings.NewReader(form.Encode()))
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	c.Request = req
	handler(c)
	return w
}

func getPostDetailRequest(t *testing.T, h *PostHandler, viewerID uint, role string, postID uint) *httptest.ResponseRecorder {
	t.Helper()
	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	if viewerID > 0 {
		c.Set("user_id", viewerID)
	}
	if role != "" {
		c.Set("role", role)
	}
	idStr := strconv.FormatUint(uint64(postID), 10)
	c.Params = gin.Params{{Key: "id", Value: idStr}}
	c.Request = httptest.NewRequest(http.MethodGet, "/api/posts/"+idStr, nil)
	h.GetOne(c)
	return w
}

func TestArticleCreateReadUpdateAndCompat(t *testing.T) {
	db := newMarketTagsTestDB(t)
	require.NoError(t, db.AutoMigrate(
		&models.WaterSectionPin{},
		&models.WaterSectionFeaturedPost{},
		&models.WaterSectionUserStat{},
		&models.WaterSectionMute{},
		&models.WaterTeamRecruitment{},
		&models.CollaborationApplication{},
	))
	require.NoError(t, db.Create(&models.WaterSection{
		Slug: "campus_life", Title: "校园生活", Status: "active", SortOrder: 1,
	}).Error)
	author := createMarketTagsTestUser(t, db, "2026122601")
	admin := createMarketTagsTestUser(t, db, "2026122602")
	other := createMarketTagsTestUser(t, db, "2026122603")
	h := NewPostHandler(db, "", "")

	img1 := createMarketTagsTestImage(t, db, author.ID)
	img2 := createMarketTagsTestImage(t, db, author.ID)
	otherImg := createMarketTagsTestImage(t, db, other.ID)
	require.NoError(t, db.Model(&models.File{}).Where("id = ?", otherImg.ID).Update("access_scope", models.FileAccessPrivate).Error)

	// 1. 正向创建（带标题、小标题、正文、2 张图+图注、首尾冗余分割线规范化）
	blocksPayload := fmt.Sprintf(`{
		"version": 1,
		"blocks": [
			{"id":"b0","type":"divider"},
			{"id":"b1","type":"paragraph","text":"  第一段正文  "},
			{"id":"b2","type":"heading","level":2,"text":"一、核心更新"},
			{"id":"b3","type":"image","file_id":%d,"caption":"首图描述"},
			{"id":"b4","type":"divider"},
			{"id":"b5","type":"divider"},
			{"id":"b6","type":"image","file_id":%d,"caption":"第二张图"},
			{"id":"b7","type":"paragraph","text":"结尾段落"},
			{"id":"b8","type":"divider"}
		]
	}`, img1.ID, img2.ID)
	form := url.Values{}
	form.Set("board_id", "1")
	form.Set("post_type", "campus_life")
	form.Set("content_kind", "article")
	form.Set("title", "沈理校园更新报告")
	form.Set("content_blocks_json", blocksPayload)

	resp := performArticlePostRequest(t, h.Create, author.ID, "user", 0, form)
	require.Equal(t, http.StatusCreated, resp.Code, resp.Body.String())

	var created models.Post
	require.NoError(t, json.Unmarshal(resp.Body.Bytes(), &created))
	require.Equal(t, models.PostContentKindArticle, created.ContentKind)
	require.Equal(t, "沈理校园更新报告", created.Title)
	// 图注也纳入兼容纯文本，使全文搜索、文本治理与旧端降级阅读均可覆盖图注。
	require.Equal(t, "第一段正文\n\n一、核心更新\n\n首图描述\n\n第二张图\n\n结尾段落", created.Content)
	require.Equal(t, 1, created.Revision)
	require.NotNil(t, created.ArticleBlocks)
	require.Equal(t, 1, created.ArticleBlocks.Version)
	// 首尾分割线和连续重复分割线被规范化，剩 6 块。
	require.Len(t, created.ArticleBlocks.Blocks, 6)
	require.Len(t, created.Images, 2)
	require.Equal(t, img1.ID, created.Images[0].FileID)
	require.Equal(t, img2.ID, created.Images[1].FileID)

	// 2. 列表接口不传输大体积 content_blocks，但返回标题、派生正文与缩略图（旧端/信息流轻量兼容）
	listResp := getListRequest(t, h, author.ID, "board=1&type=campus_life")
	require.Equal(t, http.StatusOK, listResp.Code, listResp.Body.String())
	listPosts := decodeFeedList(t, listResp).Posts
	require.Len(t, listPosts, 1)
	require.Nil(t, listPosts[0].ArticleBlocks)
	require.Equal(t, models.PostContentKindArticle, listPosts[0].ContentKind)
	require.Equal(t, "第一段正文\n\n一、核心更新\n\n首图描述\n\n第二张图\n\n结尾段落", listPosts[0].Content)

	// 3. 详情接口返回完整 content_blocks
	detailResp := getPostDetailRequest(t, h, author.ID, "user", created.ID)
	require.Equal(t, http.StatusOK, detailResp.Code, detailResp.Body.String())
	var detail models.Post
	require.NoError(t, json.Unmarshal(detailResp.Body.Bytes(), &detail))
	require.NotNil(t, detail.ArticleBlocks)
	require.Len(t, detail.ArticleBlocks.Blocks, 6)

	// 4. 旧客户端直接用普通编辑接口覆盖文章 -> 必须拒绝（P0）
	legacyUpdate := url.Values{}
	legacyUpdate.Set("post_type", "campus_life")
	legacyUpdate.Set("title", "被旧端破坏")
	legacyUpdate.Set("content", "旧端纯文本")
	legacyResp := performArticlePostRequest(t, h.Update, author.ID, "user", created.ID, legacyUpdate)
	require.Equal(t, http.StatusBadRequest, legacyResp.Code, legacyResp.Body.String())
	require.Contains(t, legacyResp.Body.String(), "article_requires_article_payload")

	// 5. 并发编辑：缺少或错误的 expected_revision -> 409 revision_conflict
	staleUpdate := url.Values{}
	staleUpdate.Set("post_type", "campus_life")
	staleUpdate.Set("title", "改标题")
	staleUpdate.Set("expected_revision", "99")
	staleUpdate.Set("content_blocks_json", fmt.Sprintf(`{"version":1,"blocks":[{"id":"b1","type":"paragraph","text":"新版正文"},{"id":"b2","type":"image","file_id":%d}]}`, img2.ID))
	staleResp := performArticlePostRequest(t, h.Update, author.ID, "user", created.ID, staleUpdate)
	require.Equal(t, http.StatusConflict, staleResp.Code, staleResp.Body.String())
	require.Contains(t, staleResp.Body.String(), "revision_conflict")

	// 6. 正确携带 expected_revision 更新文章，并验证治理隐藏状态不被自动恢复
	require.NoError(t, db.Model(&models.Post{}).Where("id = ?", created.ID).Update("status", models.PostStatusModeratedHidden).Error)
	img3 := createMarketTagsTestImage(t, db, author.ID)
	validUpdate := url.Values{}
	validUpdate.Set("post_type", "campus_life")
	validUpdate.Set("title", "") // 允许清空标题（选填）
	validUpdate.Set("expected_revision", "1")
	validUpdate.Set("content_blocks_json", fmt.Sprintf(`{"version":1,"blocks":[{"id":"b1","type":"paragraph","text":"整改后的正文"},{"id":"b2","type":"image","file_id":%d,"caption":"新图"}]}`, img3.ID))
	upResp := performArticlePostRequest(t, h.Update, author.ID, "user", created.ID, validUpdate)
	require.Equal(t, http.StatusOK, upResp.Code, upResp.Body.String())

	var updated models.Post
	require.NoError(t, json.Unmarshal(upResp.Body.Bytes(), &updated))
	require.Equal(t, 2, updated.Revision)
	require.Equal(t, "", updated.Title)
	require.Equal(t, "整改后的正文\n\n新图", updated.Content)
	require.Equal(t, models.PostStatusModeratedHidden, updated.Status)
	require.Len(t, updated.Images, 1)
	require.Equal(t, img3.ID, updated.Images[0].FileID)

	// 7. 管理员带正确 revision 编辑文章并保留作者原图 -> 成功
	adminUpdate := url.Values{}
	adminUpdate.Set("post_type", "campus_life")
	adminUpdate.Set("title", "管理员修订")
	adminUpdate.Set("expected_revision", "2")
	adminUpdate.Set("content_blocks_json", fmt.Sprintf(`{"version":1,"blocks":[{"id":"b1","type":"paragraph","text":"管理员补充"},{"id":"b2","type":"image","file_id":%d,"caption":"保留原图"}]}`, img3.ID))
	adminResp := performArticlePostRequest(t, h.Update, admin.ID, "admin", created.ID, adminUpdate)
	require.Equal(t, http.StatusOK, adminResp.Code, adminResp.Body.String())

	// 8. 反向边界测试（表驱动）
	img21 := make([]string, 0, 21)
	for i := 0; i < 21; i++ {
		im := createMarketTagsTestImage(t, db, author.ID)
		img21 = append(img21, fmt.Sprintf(`{"id":"i%d","type":"image","file_id":%d}`, i, im.ID))
	}
	badCases := []struct {
		name     string
		form     url.Values
		wantCode string
	}{
		{
			name: "集市禁止发布文章",
			form: url.Values{
				"board_id": {"2"}, "post_type": {"sell"}, "content_kind": {"article"},
				"content_blocks_json": {`{"version":1,"blocks":[{"id":"b1","type":"paragraph","text":"hi"}]}`},
			},
			wantCode: "article_board_unsupported",
		},
		{
			name: "文章禁止提交组队字段",
			form: url.Values{
				"board_id": {"1"}, "post_type": {"campus_life"}, "content_kind": {"article"},
				"team_needed_count":   {"3"},
				"content_blocks_json": {`{"version":1,"blocks":[{"id":"b1","type":"paragraph","text":"hi"}]}`},
			},
			wantCode: "article_team_unsupported",
		},
		{
			name: "标题超过60字拒绝",
			form: url.Values{
				"board_id": {"1"}, "post_type": {"campus_life"}, "content_kind": {"article"},
				"title":               {strings.Repeat("字", 61)},
				"content_blocks_json": {`{"version":1,"blocks":[{"id":"b1","type":"paragraph","text":"hi"}]}`},
			},
			wantCode: "invalid_article_title",
		},
		{
			name: "超过20张图片拒绝",
			form: url.Values{
				"board_id": {"1"}, "post_type": {"campus_life"}, "content_kind": {"article"},
				"content_blocks_json": {fmt.Sprintf(`{"version":1,"blocks":[%s]}`, strings.Join(img21, ","))},
			},
			wantCode: "invalid_article_blocks",
		},
		{
			name: "重复引用同一file_id超过20个图片块也拒绝",
			form: url.Values{
				"board_id": {"1"}, "post_type": {"campus_life"}, "content_kind": {"article"},
				"content_blocks_json": {func() string {
					dup21 := make([]string, 0, 21)
					for i := 1; i <= 21; i++ {
						dup21 = append(dup21, fmt.Sprintf(`{"id":"d%d","type":"image","file_id":%d}`, i, img1.ID))
					}
					return fmt.Sprintf(`{"version":1,"blocks":[%s]}`, strings.Join(dup21, ","))
				}()},
			},
			wantCode: "invalid_article_blocks",
		},
		{
			name: "未知协议版本拒绝",
			form: url.Values{
				"board_id": {"1"}, "post_type": {"campus_life"}, "content_kind": {"article"},
				"content_blocks_json": {`{"version":2,"blocks":[{"id":"b1","type":"paragraph","text":"hi"}]}`},
			},
			wantCode: "invalid_article_blocks",
		},
		{
			name: "引用他人私有图片拒绝",
			form: url.Values{
				"board_id": {"1"}, "post_type": {"campus_life"}, "content_kind": {"article"},
				"content_blocks_json": {fmt.Sprintf(`{"version":1,"blocks":[{"id":"b1","type":"image","file_id":%d}]}`, otherImg.ID)},
			},
			wantCode: "无权引用文件",
		},
	}
	for _, tc := range badCases {
		t.Run(tc.name, func(t *testing.T) {
			r := performArticlePostRequest(t, h.Create, author.ID, "user", 0, tc.form)
			require.Equal(t, http.StatusBadRequest, r.Code, r.Body.String())
			require.Contains(t, r.Body.String(), tc.wantCode)
		})
	}

	// 9. 文章禁止发起共同创作申请，且普通帖禁止通过编辑接口改为文章
	require.NoError(t, db.Model(&models.Post{}).Where("id = ?", created.ID).Updates(map[string]interface{}{
		"status": models.PostStatusNormal, "is_featured": true,
	}).Error)
	collabW := httptest.NewRecorder()
	collabC, _ := gin.CreateTestContext(collabW)
	collabC.Set("user_id", other.ID)
	collabC.Params = gin.Params{{Key: "id", Value: strconv.FormatUint(uint64(created.ID), 10)}}
	collabReq := httptest.NewRequest(http.MethodPost, "/api/posts/x/collaboration", strings.NewReader(`{"reason":"想补充"}`))
	collabReq.Header.Set("Content-Type", "application/json")
	collabC.Request = collabReq
	h.CreateCollaborationApplication(collabC)
	require.Equal(t, http.StatusBadRequest, collabW.Code, collabW.Body.String())
	require.Contains(t, collabW.Body.String(), "article_collaboration_unsupported")

	normalForm := url.Values{"board_id": {"1"}, "post_type": {"campus_life"}, "content": {"普通水帖内容"}}
	normalResp := performArticlePostRequest(t, h.Create, author.ID, "user", 0, normalForm)
	require.Equal(t, http.StatusCreated, normalResp.Code, normalResp.Body.String())
	var normalPost models.Post
	require.NoError(t, json.Unmarshal(normalResp.Body.Bytes(), &normalPost))
	convertForm := url.Values{
		"post_type":           {"campus_life"},
		"content_blocks_json": {`{"version":1,"blocks":[{"id":"b1","type":"paragraph","text":"尝试转文章"}]}`},
	}
	convertResp := performArticlePostRequest(t, h.Update, author.ID, "user", normalPost.ID, convertForm)
	require.Equal(t, http.StatusBadRequest, convertResp.Code, convertResp.Body.String())
	require.Contains(t, convertResp.Body.String(), "cannot_change_post_kind")

	// 10. 服务端已存储未来协议版本（version=2）的文章允许降级阅读，但禁止旧协议覆盖编辑（P0-06）
	require.NoError(t, db.Model(&models.Post{}).Where("id = ?", created.ID).Updates(map[string]interface{}{
		"content_blocks": `{"version":2,"blocks":[{"id":"b1","type":"paragraph","text":"未来版本正文"}]}`,
	}).Error)
	v2Detail := getPostDetailRequest(t, h, author.ID, "user", created.ID)
	require.Equal(t, http.StatusOK, v2Detail.Code, v2Detail.Body.String())
	v2Overwrite := url.Values{
		"post_type":           {"campus_life"},
		"expected_revision":   {"3"},
		"content_blocks_json": {`{"version":1,"blocks":[{"id":"b1","type":"paragraph","text":"旧版降级覆盖"}]}`},
	}
	v2UpdateResp := performArticlePostRequest(t, h.Update, author.ID, "user", created.ID, v2Overwrite)
	require.Equal(t, http.StatusBadRequest, v2UpdateResp.Code, v2UpdateResp.Body.String())
	require.Contains(t, v2UpdateResp.Body.String(), "article_version_unsupported")
}
