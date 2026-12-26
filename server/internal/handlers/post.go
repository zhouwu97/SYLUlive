package handlers

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"shenliyuan/internal/middleware"
	"shenliyuan/internal/models"
	"shenliyuan/internal/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// PostHandler 帖子处理器
type PostHandler struct {
	db                *gorm.DB
	jpushAppKey       string
	jpushMasterSecret string
	security          *services.SecurityEventService

	// FEED-5：个性化 shadow 开关与 active rollout 百分比。
	feedShadow  bool
	feedRollout int
	// FEED-V5：独立 shadow/rollout。
	feedV5Shadow  bool
	feedV5Rollout int
}

// SetFeedPersonalization 注入 FEED-5 个性化配置（shadow 计算 + rollout 百分比）。
func (h *PostHandler) SetFeedPersonalization(shadow bool, percent int) {
	h.feedShadow = shadow
	h.feedRollout = percent
}

// SetFeedPersonalizationV5 注入 FEED-V5 个性化配置（shadow 计算 + rollout 百分比）。
func (h *PostHandler) SetFeedPersonalizationV5(shadow bool, percent int) {
	h.feedV5Shadow = shadow
	h.feedV5Rollout = percent
}

// NewPostHandler 创建帖子处理器
func NewPostHandler(db *gorm.DB, jpushAppKey, jpushMasterSecret string, security ...*services.SecurityEventService) *PostHandler {
	var securityService *services.SecurityEventService
	if len(security) > 0 {
		securityService = security[0]
	}
	return &PostHandler{db: db, jpushAppKey: jpushAppKey, jpushMasterSecret: jpushMasterSecret, security: securityService}
}

// withPostImageVariants 一次加载支持的配方，序列化时再按原图 MIME 选择。
func withPostImageVariants(db *gorm.DB) *gorm.DB {
	return db.Preload("Images.Variants", "recipe_version IN ?", []int{models.ImageVariantRecipeVersion, models.ImageVariantGIFRecipeVersion})
}

// latestFeedCursor 是最新 Feed 的稳定游标。created_at 相同时使用 ID
// 作为第二排序键，避免同一时间写入的帖子在翻页时重复或丢失。
type latestFeedCursor struct {
	CreatedAt time.Time `json:"created_at"`
	ID        uint      `json:"id"`
}

func parseLatestFeedCursor(c *gin.Context) (*latestFeedCursor, error) {
	raw := strings.TrimSpace(c.Query("cursor"))
	createdAtRaw := firstNonEmpty(c.Query("cursor_created_at"), c.Query("cursor_time"))
	idRaw := strings.TrimSpace(c.Query("cursor_id"))
	if raw != "" {
		payload := []byte(raw)
		if !strings.HasPrefix(raw, "{") {
			decoded, err := base64.RawURLEncoding.DecodeString(raw)
			if err != nil {
				return nil, fmt.Errorf("游标编码无效")
			}
			payload = decoded
		}
		var cursor latestFeedCursor
		if err := json.Unmarshal(payload, &cursor); err != nil {
			return nil, fmt.Errorf("游标格式无效")
		}
		if cursor.ID == 0 || cursor.CreatedAt.IsZero() {
			return nil, fmt.Errorf("游标字段不完整")
		}
		return &cursor, nil
	}
	if createdAtRaw == "" && idRaw == "" {
		return nil, nil
	}
	if createdAtRaw == "" || idRaw == "" {
		return nil, fmt.Errorf("游标字段不完整")
	}
	createdAt, err := time.Parse(time.RFC3339Nano, createdAtRaw)
	if err != nil {
		return nil, fmt.Errorf("游标时间无效")
	}
	id, err := strconv.ParseUint(idRaw, 10, strconv.IntSize)
	if err != nil || id == 0 {
		return nil, fmt.Errorf("游标 ID 无效")
	}
	return &latestFeedCursor{CreatedAt: createdAt, ID: uint(id)}, nil
}

func encodeLatestFeedCursor(cursor latestFeedCursor) string {
	payload, _ := json.Marshal(cursor)
	return base64.RawURLEncoding.EncodeToString(payload)
}

// 用户快照先占位再生成候选，让构建期间提交的负反馈也能使它失效。
func (h *PostHandler) beginSnapshot(c *gin.Context, meta models.FeedSnapshot) *models.FeedSnapshot {
	meta.SessionID = uuid.NewString()
	meta.UserID = optionalFeedUserID(c)
	meta.ExpiredAt = time.Now().UTC().Add(10 * time.Minute)
	if meta.UserID != 0 {
		err := h.db.WithContext(c.Request.Context()).Transaction(func(tx *gorm.DB) error {
			if err := lockFeedUser(tx, meta.UserID, "SHARE"); err != nil {
				return err
			}
			return tx.Create(&meta).Error
		})
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": "保存信息流快照失败"})
			return nil
		}
	}
	return &meta
}

func (h *PostHandler) finishSnapshot(c *gin.Context, snapshot *models.FeedSnapshot, ids []uint) bool {
	db := h.db.WithContext(c.Request.Context())
	snapshot.PostIDs = ids
	var result *gorm.DB
	if snapshot.UserID == 0 {
		result = db.Create(snapshot)
	} else {
		result = db.Model(snapshot).Select("PostIDs").Updates(snapshot)
	}
	if result.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "保存信息流快照失败"})
		return false
	}
	if result.RowsAffected == 0 {
		expiredFeedSession(c)
		return false
	}
	return true
}

func expiredFeedSession(c *gin.Context) {
	c.JSON(http.StatusConflict, gin.H{"error": "信息流已更新，请重新刷新", "code": "feed_session_expired"})
}

// 找不到、过期与归属不符使用相同响应；存储错误单独报告，避免客户端反复刷新。
func (h *PostHandler) readSnapshot(c *gin.Context, sessionID string) (*models.FeedSnapshot, error) {
	var snap models.FeedSnapshot
	result := h.db.WithContext(c.Request.Context()).Where("session_id = ? AND user_id = ? AND expired_at > ?", sessionID, optionalFeedUserID(c), time.Now().UTC()).Limit(1).Find(&snap)
	if result.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "读取信息流快照失败"})
		return nil, result.Error
	}
	if result.RowsAffected == 0 {
		return nil, nil
	}
	return &snap, nil
}

var allowedWaterPostTypes = map[string]struct{}{
	"freshman_help": {},
	"course_study":  {},
	"competition":   {},
	"campus_life":   {},
	"complaint":     {},
	"experience":    {},
	"campus_news":   {},
}

// 与客户端 market_publish_form.dart 的 _availableMarketTags 保持同步：
// sell/buy/lost/found/proxy 五种发布类型的全部快捷标签都在此白名单内。
var allowedMarketTags = map[string]struct{}{
	// sell 出售
	"自提":     {},
	"可送宿舍楼下": {},
	"可小刀":    {},
	"急出":     {},
	// buy 求购
	"可上门": {},
	"长期求": {},
	"急需":  {},
	// lost 失物 / found 招领 共用
	"急寻":   {},
	"有酬谢":  {},
	"可面交":  {},
	"待认领":  {},
	"已交宿管": {},
	// proxy 办事
	"可跑腿":  {},
	"当日完成": {},
	"可议价":  {},
}

var errMarketImageRequired = errors.New("market_image_required")

// 集市准入拒绝的哨兵错误。历史实现只有 market_graduated 一个出口，
// 把"没有服务器可核验的学生身份"说成"毕业用户"，用户会据此去改学历或反复重绑。
var (
	errMarketStudentUnverified = errors.New("market_student_unverified")
	errMarketAccountRestricted = errors.New("market_account_restricted")
)

// marketPublishDenialBody 把准入拒绝表达成用户当下能执行的事实。
func marketPublishDenialBody(action string) (string, string) {
	return "market_student_unverified", action + "集市帖子需要先登记教务配置，请在教务入口完成登记。"
}

// mapMarketPublishDenial 把策略结论翻译成哨兵错误。
func mapMarketPublishDenial(denial services.MarketPublishDenial) error {
	switch denial {
	case services.MarketPublishAllowed:
		return nil
	case services.MarketPublishAccountRestricted:
		return errMarketAccountRestricted
	default:
		return errMarketStudentUnverified
	}
}

// marketPostRequiresImage 判断集市帖子最终是否必须保留至少一张图片。
// exposure 是独立的曝光流程，允许在没有证据图片时提交文字说明。
func marketPostRequiresImage(boardID models.BoardID, postType string) bool {
	return boardID == models.BoardMarket && !strings.EqualFold(strings.TrimSpace(postType), "exposure")
}

var (
	marketWeChatPattern = regexp.MustCompile(`^[A-Za-z0-9_.-]+$`)
	marketQQPattern     = regexp.MustCompile(`^[0-9]+$`)
	marketPhonePattern  = regexp.MustCompile(`^[0-9 +\-]+$`)
)

func normalizeMarketContact(
	boardID models.BoardID,
	contactType string,
	contact string,
) (models.MarketContactType, string, error) {
	if boardID != models.BoardMarket {
		return "", "", nil
	}

	contactType = strings.TrimSpace(strings.ToLower(contactType))
	contact = strings.TrimSpace(contact)
	if contactType == "" && contact == "" {
		return "", "", nil
	}
	if contactType == "" {
		// 旧客户端只提交 contact；缺失类型时沿用历史数据解析规则。
		legacyType, legacyContact := models.ParseLegacyMarketContact(contact)
		return legacyType, legacyContact, nil
	}

	var normalizedType models.MarketContactType
	var emptyMessage string
	var pattern *regexp.Regexp
	switch models.MarketContactType(contactType) {
	case models.MarketContactTypeWeChat:
		normalizedType = models.MarketContactTypeWeChat
		emptyMessage = "请输入微信号"
		pattern = marketWeChatPattern
	case models.MarketContactTypeQQ:
		normalizedType = models.MarketContactTypeQQ
		emptyMessage = "请输入QQ号"
		pattern = marketQQPattern
	case models.MarketContactTypePhone:
		normalizedType = models.MarketContactTypePhone
		emptyMessage = "请输入电话号码"
		pattern = marketPhonePattern
	default:
		return "", "", fmt.Errorf("不支持的联系方式类型")
	}

	if contact == "" {
		return "", "", fmt.Errorf("%s", emptyMessage)
	}
	if utf8.RuneCountInString(contact) > 100 {
		return "", "", fmt.Errorf("联系方式不能超过100个字符")
	}
	if !pattern.MatchString(contact) {
		return "", "", fmt.Errorf("%s格式不正确", marketContactTypeName(normalizedType))
	}
	return normalizedType, contact, nil
}

func marketContactTypeName(contactType models.MarketContactType) string {
	switch contactType {
	case models.MarketContactTypeWeChat:
		return "微信号"
	case models.MarketContactTypeQQ:
		return "QQ号"
	default:
		return "电话号码"
	}
}

func canonicalMarketPostType(postType string) string {
	switch postType {
	case "marketplace_sell":
		return "sell"
	case "marketplace_buy":
		return "buy"
	default:
		return postType
	}
}

func marketDeadline(boardID models.BoardID, postType string, durationHours *int, now time.Time) (*time.Time, error) {
	hours := 0
	if boardID == models.BoardMarket {
		hours = models.MarketListingHours(postType)
	}
	if durationHours != nil {
		if boardID != models.BoardMarket || postType != "proxy" || *durationHours < 1 || *durationHours > models.MarketTaskMaxHours {
			return nil, errors.New("办事期限须为 1 至 168 小时")
		}
		hours = *durationHours
	}
	if hours == 0 {
		return nil, nil
	}
	deadline := now.UTC().Add(time.Duration(hours) * time.Hour)
	return &deadline, nil
}

func normalizePostType(boardID models.BoardID, postType string) (string, error) {
	postType = strings.TrimSpace(postType)
	if boardID == models.BoardMarket {
		return canonicalMarketPostType(postType), nil
	}
	if boardID != models.BoardShuitie {
		return postType, nil
	}
	if postType == "" {
		return "campus_life", nil
	}
	if _, ok := allowedWaterPostTypes[postType]; ok {
		return postType, nil
	}
	return "", fmt.Errorf("invalid water post_type: %s", postType)
}

func normalizeMarketTags(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	seen := map[string]struct{}{}
	tags := []string{}
	for _, item := range strings.Split(raw, ",") {
		tag := strings.TrimSpace(item)
		if tag == "" {
			continue
		}
		if _, ok := allowedMarketTags[tag]; !ok {
			continue
		}
		if _, exists := seen[tag]; exists {
			continue
		}
		seen[tag] = struct{}{}
		tags = append(tags, tag)
	}
	return strings.Join(tags, ",")
}

// validateWaterSectionActive 校验 post_type 对应的版块存在且 active；返回版块 ID。
func validateWaterSectionActive(db *gorm.DB, postType string) (uint, error) {
	var section models.WaterSection
	err := db.Where("slug = ? AND status = ?", postType, "active").First(&section).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return 0, fmt.Errorf("无效版块")
	}
	if err != nil {
		return 0, err
	}
	return section.ID, nil
}

// validateWaterTagBelongsToSection 校验标签属于该版块且启用；返回标签 ID（uint）以备写入。
func validateWaterTagBelongsToSection(db *gorm.DB, tagID uint, sectionID uint) error {
	var tag models.WaterSectionTag
	err := db.Where("id = ? AND section_id = ? AND is_enabled = ?", tagID, sectionID, true).First(&tag).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return fmt.Errorf("标签不属于该版块")
	}
	return err
}

func applyPostTypeFilter(query *gorm.DB, requestedBoardID *models.BoardID, postType string) *gorm.DB {
	if postType == "" {
		return query
	}
	if requestedBoardID != nil && *requestedBoardID == models.BoardMarket {
		// 历史网页与 App 写入的类型不同，筛选时一起读取以保留两端的发布。
		switch canonicalMarketPostType(postType) {
		case "trade":
			return query.Where("post_type IN ?", []string{"sell", "marketplace_sell", "buy", "marketplace_buy", "proxy"})
		case "lost_found":
			return query.Where("post_type IN ?", []string{"lost", "found"})
		case "sell":
			return query.Where("post_type IN ?", []string{"sell", "marketplace_sell"})
		case "buy":
			return query.Where("post_type IN ?", []string{"buy", "marketplace_buy"})
		}
	}
	if requestedBoardID != nil &&
		*requestedBoardID == models.BoardShuitie &&
		postType == "campus_life" {
		return query.Where(
			"(post_type = ? OR post_type IS NULL OR post_type = '')",
			postType,
		)
	}
	return query.Where("post_type = ?", postType)
}

func supportsPollRequest(c *gin.Context) bool {
	feedVersion, _ := strconv.Atoi(c.Query("feed_version"))
	if feedVersion >= 3 {
		return true
	}
	for _, capability := range strings.Split(c.Query("capabilities"), ",") {
		if strings.TrimSpace(capability) == "poll_v1" {
			return true
		}
	}
	return false
}

// GetList 获取帖子列表
func (h *PostHandler) GetList(c *gin.Context) {
	requestDB := h.db.WithContext(c.Request.Context())
	boardIDStr := c.Query("board")
	var requestedBoardID *models.BoardID
	if boardIDStr != "" {
		if boardID, err := strconv.Atoi(boardIDStr); err == nil {
			bid := models.BoardID(boardID)
			requestedBoardID = &bid
		}
	}
	visiblePostStatuses := publicPostStatusesForBoard(requestedBoardID)
	postType := c.Query("type")
	searchQuery := strings.TrimSpace(strings.ToLower(c.Query("q")))
	sort := c.DefaultQuery("sort", "time")
	sinceStr := c.Query("since")
	feedVersion, _ := strconv.Atoi(c.Query("feed_version"))
	supportsPoll := supportsPollRequest(c)
	genericFeedKind := "generic"
	if supportsPoll {
		genericFeedKind = "generic_poll_v1"
	}

	scene := c.Query("scene") // refresh 或 loadmore
	sessionID := c.Query("session_id")

	// 分页参数统一在真实请求入口校验：显式传负数、非数字、超出 int 表示范围
	// 一律 400，不再由 Atoi 错误被丢弃后碰巧得到 0 继续进入切片。
	page, limit, paginationOffset, paginationErr := ParsePaginationStrict(c, 20, 50)
	if paginationErr != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"error": "分页参数无效",
			"code":  "invalid_pagination",
			"field": paginationErr.Error(),
		})
		return
	}
	offset, offsetProvided, offsetErr := ParseOffsetStrict(c, paginationOffset)
	if offsetErr != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"error": "分页参数无效",
			"code":  "invalid_pagination",
			"field": offsetErr.Error(),
		})
		return
	}
	// 常规分页（未带 scene）显式传 offset=0 时沿用 page 推导出的偏移，
	// 保持与旧行为一致的兼容语义。
	if !offsetProvided || (scene == "" && offset == 0) {
		offset = paginationOffset
	}

	var posts []models.Post
	var total int64
	// nextOffset/hasMore 是本轮新增的分页元数据：next_offset 表示原始候选
	// 消费位置，has_more 表示是否还有未扫描候选（不保证它们最终都公开）。
	nextOffset := offset
	hasMore := false
	now := time.Now()
	marketValidity := marketListingValidity(requestedBoardID, now)
	var waterSectionFeedID uint

	isHomeFeedV2 := boardIDStr == "1" &&
		strings.TrimSpace(postType) == "" &&
		c.Query("tag_id") == "" &&
		c.Query("topic_id") == "" &&
		feedVersion >= 2 &&
		(sort == "all" || sort == "time") &&
		searchQuery == "" &&
		sinceStr == ""

	if isHomeFeedV2 {
		h.getHomeFeedV2(c, sort, scene, sessionID, page, limit, offset, now, feedVersion >= 3)
		return
	}

	isLegacyHomeFeed := boardIDStr == "1" &&
		strings.TrimSpace(postType) == "" &&
		c.Query("tag_id") == "" &&
		c.Query("topic_id") == "" &&
		feedVersion < 2 &&
		sort == "all" &&
		searchQuery == "" &&
		sinceStr == ""

	if isLegacyHomeFeed {
		h.getLegacyHomeFeedCompat(c, scene, sessionID, page, limit, offset, now)
		return
	}

	// 如果是加载更多，并且带有有效的 session_id，尝试走快照
	if scene == "loadmore" && sessionID != "" {
		snapshot, err := h.readSnapshot(c, sessionID)
		if err != nil {
			return
		}
		if snapshot != nil && snapshotUsable(snapshot, genericFeedKind, snapshotFilterKey(c)) {
			window := sliceFeedWindow(len(snapshot.PostIDs), offset, limit)
			targetIDs := snapshot.PostIDs[window.Start:window.End]

			// 固定候选窗口后应用当前可见性过滤，允许短页；
			// 不跨全量快照循环补满一页，避免一次请求变成不受控扫描。
			visiblePosts, loadErr := h.loadPostsInOrderWithContext(c.Request.Context(), targetIDs, visiblePostStatuses, marketValidity)
			if loadErr != nil {
				log.Printf("[DB_ERROR] GetList hot-feed Find failed: %v", loadErr)
				c.JSON(http.StatusInternalServerError, gin.H{"error": "获取帖子列表失败"})
				return
			}
			shortPage := len(visiblePosts) < len(targetIDs)
			if shortPage && !supportsFeedPaginationMeta(c) {
				// 旧客户端按“已返回条数”推进 offset，过滤后的短页会让它重复扫描
				// 同一批候选甚至在尾部空转。安全优先：让它刷新当前列表，
				// 而不是返回受限内容来维持旧体验。
				c.JSON(http.StatusConflict, gin.H{"error": "信息流已更新，请重新刷新", "code": "feed_session_expired"})
				return
			}

			posts = visiblePosts
			h.hydratePosts(c, posts, time.Now())
			if posts == nil {
				posts = []models.Post{}
			}
			c.JSON(http.StatusOK, gin.H{
				"posts": posts,
				// total 语义：原始快照候选数（含当前已不可见的候选），
				// 不代表当前精确可见数量；不为了显示总数做全表扫描。
				"total":       len(snapshot.PostIDs),
				"total_kind":  "snapshot_candidates",
				"page":        page,
				"limit":       limit,
				"session_id":  sessionID,
				"next_offset": window.NextOffset,
				"has_more":    window.HasMore,
			})
			return
		}
	}

	// 走正常的查询（或 refresh 阶段）
	query := requestDB.Model(&models.Post{}).
		Where("posts.status IN ?", visiblePostStatuses).
		Where("NOT EXISTS (SELECT 1 FROM water_team_recruitments wtr WHERE wtr.post_id = posts.id)").
		Preload("Author").Preload("Images").Preload("Images.File").Scopes(withPostImageVariants, marketValidity)
	if !supportsPoll {
		query = query.Where("posts.content_kind <> ?", models.PostContentKindPoll)
	}

	if requestedBoardID != nil {
		query = query.Where("board_id = ?", *requestedBoardID)
	}

	query = applyPostTypeFilter(query, requestedBoardID, postType)
	if requestedBoardID != nil && *requestedBoardID == models.BoardShuitie && postType != "" {
		if sectionID, err := validateWaterSectionActive(requestDB, postType); err == nil {
			waterSectionFeedID = sectionID
		}
	}

	// tag_id 过滤：仅水帖版块生效
	tagIDStr := c.Query("tag_id")
	tagIDProvided := tagIDStr != ""
	var tagID uint
	if tagIDProvided {
		parsed, err := strconv.ParseUint(tagIDStr, 10, strconv.IntSize)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"error": "无效的标签ID"})
			return
		}
		tagID = uint(parsed)
		// tag_id 仅支持水帖版块
		parsedBoard, boardErr := strconv.Atoi(boardIDStr)
		if boardErr != nil || models.BoardID(parsedBoard) != models.BoardShuitie {
			c.JSON(http.StatusBadRequest, gin.H{"error": "tag_id 仅支持水帖版块"})
			return
		}
		// 校验标签存在且属于 type 对应 section
		if postType != "" {
			sectionID, secErr := validateWaterSectionActive(requestDB, postType)
			if secErr != nil {
				c.JSON(http.StatusBadRequest, gin.H{"error": "标签不属于该版块"})
				return
			}
			if tagErr := validateWaterTagBelongsToSection(requestDB, tagID, sectionID); tagErr != nil {
				c.JSON(http.StatusBadRequest, gin.H{"error": tagErr.Error()})
				return
			}
		} else {
			// 未指定 type：只要标签存在且属于任意 active section
			var exists int64
			requestDB.Model(&models.WaterSectionTag{}).
				Joins("JOIN water_sections ON water_sections.id = water_section_tags.section_id").
				Where("water_section_tags.id = ? AND water_section_tags.is_enabled = ? AND water_sections.status = ?",
					tagID, true, "active").
				Count(&exists)
			if exists == 0 {
				c.JSON(http.StatusBadRequest, gin.H{"error": "标签不属于该版块"})
				return
			}
		}
		query = query.Where("water_tag_id = ?", tagID)
	}

	// topic_id 过滤使用 EXISTS，避免关联表导致帖子重复。
	topicIDStr := strings.TrimSpace(c.Query("topic_id"))
	topicIDProvided := topicIDStr != ""
	var topicID uint
	if topicIDProvided {
		parsed, parseErr := strconv.ParseUint(topicIDStr, 10, strconv.IntSize)
		if parseErr != nil || parsed == 0 {
			c.JSON(http.StatusBadRequest, gin.H{"error": "无效的话题ID"})
			return
		}
		topicID = uint(parsed)
		query = query.Where("EXISTS (SELECT 1 FROM post_topics JOIN topics ON topics.id = post_topics.topic_id WHERE post_topics.post_id = posts.id AND post_topics.topic_id = ? AND topics.status = ?)", topicID, models.TopicStatusActive)
	}

	// 版块“推荐”使用独立快照算法；带标签、搜索或增量条件的请求继续走通用查询。
	isSectionRecommend := requestedBoardID != nil &&
		*requestedBoardID == models.BoardShuitie &&
		postType != "" &&
		waterSectionFeedID > 0 &&
		!tagIDProvided &&
		!topicIDProvided &&
		sort == "all" &&
		searchQuery == "" &&
		sinceStr == ""

	if sinceStr != "" {
		sinceTime, err := time.Parse(time.RFC3339, sinceStr)
		if err == nil {
			query = query.Where("updated_at > ?", sinceTime)
		}
	}

	// Feed 负反馈过滤（FEED-1）：仅水帖首页 Tab（综合/最新/精华/关注）生效。
	// 搜索、集市、版块内页、带标签页、增量请求不受影响。
	if requestedBoardID != nil &&
		*requestedBoardID == models.BoardShuitie &&
		postType == "" &&
		!tagIDProvided &&
		searchQuery == "" &&
		sinceStr == "" {
		query = services.NewFeedVisibilityService(requestDB).ApplyFeedVisibility(query, optionalFeedUserID(c), sort, now)
	}

	// 关注信息：关注的作者 + 关注的版块（FEED-6）
	if sort == "following" {
		rawUserID, exists := c.Get("user_id")
		userID, ok := rawUserID.(uint)
		if !exists || !ok || userID == 0 {
			c.JSON(http.StatusUnauthorized, gin.H{
				"error": "请先登录查看关注动态",
				"code":  "authentication_required",
			})
			return
		}
		followedAuthorsSub := requestDB.
			Model(&models.UserFollow{}).
			Select("following_id").
			Where("follower_id = ?", userID)
		followedSectionsSub := requestDB.
			Model(&models.WaterSectionFollow{}).
			Joins("JOIN water_sections ON water_sections.id = water_section_follows.section_id").
			Select("water_sections.slug").
			Where("water_section_follows.user_id = ?", userID)
		query = query.Where(
			"posts.board_id = ? AND (posts.author_id IN (?) OR posts.post_type IN (?))",
			models.BoardShuitie, followedAuthorsSub, followedSectionsSub,
		)
	}

	if searchQuery != "" {
		searchLike := "%" + searchQuery + "%"
		if requestedBoardID != nil && *requestedBoardID == models.BoardMarket {
			query = query.Where("(LOWER(title) LIKE ? OR LOWER(content) LIKE ? OR LOWER(lost_found_place) LIKE ?)", searchLike, searchLike, searchLike)
		} else {
			query = query.Where("(LOWER(title) LIKE ? OR LOWER(content) LIKE ?)", searchLike, searchLike)
		}
		query = query.Clauses(clause.OrderBy{
			Expression: clause.Expr{
				SQL: `CASE
				WHEN LOWER(title) = ? THEN 0
				WHEN LOWER(title) LIKE ? THEN 1
				WHEN LOWER(title) LIKE ? THEN 2
				WHEN LOWER(content) LIKE ? THEN 3
				ELSE 4
			END ASC,
			CASE
				WHEN is_pinned = ? AND (pinned_until IS NULL OR pinned_until > ?)
				THEN 0 ELSE 1
			END ASC,
			CASE WHEN is_pinned = ? AND (pinned_until IS NULL OR pinned_until > ?) THEN posts.pinned_weight ELSE 0 END DESC,
			CASE WHEN is_pinned = ? AND (pinned_until IS NULL OR pinned_until > ?) THEN posts.pinned_at ELSE NULL END DESC NULLS LAST,
			posts.created_at DESC`,
				Vars: []interface{}{
					searchQuery,
					searchQuery + "%",
					searchLike,
					searchLike,
					true,
					now,
					true,
					now,
					true,
					now,
				},
				WithoutParentheses: true,
			},
		})
	}

	// 动态算法拦截
	isSnapshotting := false
	if scene != "loadmore" && (sort == "all" || sort == "hot") && searchQuery == "" && sinceStr == "" {
		isSnapshotting = true
		if sort == "all" {
			query = applyWaterSectionPinOrder(query, waterSectionFeedID, now)
			query = applyPinnedOrder(query, now)

			var isTeamTag bool
			if tagIDProvided {
				var tag models.WaterSectionTag
				if requestDB.First(&tag, tagID).Error == nil && tag.ContentMode == models.WaterTagModeTeamRecruitment {
					isTeamTag = true
				}
			}
			if isTeamTag {
				query = query.Joins("LEFT JOIN water_team_recruitments wtr ON wtr.post_id = posts.id")
				query = query.Order(clause.Expr{SQL: `CASE WHEN wtr.status = ? AND (wtr.deadline IS NULL OR wtr.deadline > ?) THEN 0 WHEN wtr.status = ? THEN 1 ELSE 2 END ASC`, Vars: []interface{}{models.RecruitmentStatusRecruiting, now, models.RecruitmentStatusFull}})
			}

			query = query.Order(clause.Expr{SQL: "(10.0 + posts.like_count*5 + posts.reply_count*10 + posts.view_count*0.2) / POWER((EXTRACT(EPOCH FROM (? - posts.created_at))/3600.0 + 2), 2) DESC", Vars: []interface{}{now}})
		} else if sort == "hot" {
			query = applyWaterSectionPinOrder(query, waterSectionFeedID, now)
			query = query.Order("(posts.view_count*1 + posts.like_count*20 + posts.reply_count*50) DESC")
		}
	} else {
		// 常规排序
		switch sort {
		case "price":
			query = query.Order("posts.price ASC").Order("posts.created_at DESC")
		case "price_desc":
			query = query.Order("posts.price DESC").Order("posts.created_at DESC")
		case "following":
			query = query.Order("posts.created_at DESC")
		case "featured":
			if postType != "" && waterSectionFeedID > 0 {
				query = query.Joins("JOIN water_section_featured_posts ON water_section_featured_posts.post_id = posts.id").
					Where("water_section_featured_posts.section_id = ? AND water_section_featured_posts.status = ?", waterSectionFeedID, models.SectionFeaturedStatusActive).
					Order("water_section_featured_posts.created_at DESC")
			} else {
				query = query.Where("posts.is_featured = ?", true).Order("posts.created_at DESC")
			}
		default:
			if searchQuery == "" {
				query = applyWaterSectionPinOrder(query, waterSectionFeedID, now)
				query = applyPinnedOrder(query, now)
				if requestedBoardID != nil && *requestedBoardID == models.BoardMarket &&
					(postType == "lost" || postType == "found" || postType == "lost_found") {
					query = query.Order("COALESCE(posts.lost_found_at, posts.created_at) DESC").Order("posts.id DESC")
				}

				var isTeamTag bool
				if tagIDProvided {
					var tag models.WaterSectionTag
					if requestDB.First(&tag, tagID).Error == nil && tag.ContentMode == models.WaterTagModeTeamRecruitment {
						isTeamTag = true
					}
				}
				if isTeamTag && (sort == "all" || sort == "recommend") {
					query = query.Joins("LEFT JOIN water_team_recruitments wtr ON wtr.post_id = posts.id")
					query = query.Order(clause.Expr{SQL: `CASE WHEN wtr.status = ? AND (wtr.deadline IS NULL OR wtr.deadline > ?) THEN 0 WHEN wtr.status = ? THEN 1 ELSE 2 END ASC`, Vars: []interface{}{models.RecruitmentStatusRecruiting, now, models.RecruitmentStatusFull}})
				}
				query = query.Order("posts.created_at DESC")
			}
		}
	}

	query.Session(&gorm.Session{}).Count(&total)

	if isSnapshotting {
		snapshot := h.beginSnapshot(c, models.FeedSnapshot{Sort: sort, FeedKind: genericFeedKind, FilterKey: snapshotFilterKey(c)})
		if snapshot == nil {
			return
		}
		var allIDs []uint
		if isSectionRecommend {
			sectionIDs, sectionErr := services.NewSectionFeedService(requestDB, supportsPoll).BuildSnapshot(c.Request.Context(), waterSectionFeedID, postType, now)
			if sectionErr != nil {
				log.Printf("[DB_ERROR] GetList section feed snapshot failed: %v", sectionErr)
				c.JSON(http.StatusInternalServerError, gin.H{"error": "构建版块推荐失败"})
				return
			}
			allIDs = sectionIDs
		} else {
			// 这里必须清除Preload等，单纯Pluck
			snapshotQuery := requestDB.Model(&models.Post{}).
				Where("posts.status IN ?", visiblePostStatuses).
				Where("NOT EXISTS (SELECT 1 FROM water_team_recruitments wtr WHERE wtr.post_id = posts.id)").
				Scopes(marketValidity)
			if !supportsPoll {
				snapshotQuery = snapshotQuery.Where("posts.content_kind <> ?", models.PostContentKindPoll)
			}
			if boardIDStr != "" {
				boardID, err := strconv.Atoi(boardIDStr)
				if err == nil {
					snapshotQuery = snapshotQuery.Where("board_id = ?", boardID)
				}
			}
			snapshotQuery = applyPostTypeFilter(snapshotQuery, requestedBoardID, postType)
			if tagIDProvided {
				snapshotQuery = snapshotQuery.Where("water_tag_id = ?", tagID)
			}
			if topicIDProvided {
				snapshotQuery = snapshotQuery.Where("EXISTS (SELECT 1 FROM post_topics JOIN topics ON topics.id = post_topics.topic_id WHERE post_topics.post_id = posts.id AND post_topics.topic_id = ? AND topics.status = ?)", topicID, models.TopicStatusActive)
			}
			if sort == "all" {
				snapshotQuery = applyWaterSectionPinOrder(snapshotQuery, waterSectionFeedID, now)
				snapshotQuery = applyPinnedOrder(snapshotQuery, now)

				var isTeamTag bool
				if tagIDProvided {
					var tag models.WaterSectionTag
					if requestDB.First(&tag, tagID).Error == nil && tag.ContentMode == models.WaterTagModeTeamRecruitment {
						isTeamTag = true
					}
				}
				if isTeamTag {
					snapshotQuery = snapshotQuery.Joins("LEFT JOIN water_team_recruitments wtr ON wtr.post_id = posts.id")
					snapshotQuery = snapshotQuery.Order(clause.Expr{SQL: `CASE WHEN wtr.status = ? AND (wtr.deadline IS NULL OR wtr.deadline > ?) THEN 0 WHEN wtr.status = ? THEN 1 ELSE 2 END ASC`, Vars: []interface{}{models.RecruitmentStatusRecruiting, now, models.RecruitmentStatusFull}})
				}

				snapshotQuery = snapshotQuery.Order(clause.Expr{SQL: "(10.0 + posts.like_count*5 + posts.reply_count*10 + posts.view_count*0.2) / POWER((EXTRACT(EPOCH FROM (? - posts.created_at))/3600.0 + 2), 2) DESC", Vars: []interface{}{now}})
			} else if sort == "hot" {
				snapshotQuery = applyWaterSectionPinOrder(snapshotQuery, waterSectionFeedID, now)
				snapshotQuery = snapshotQuery.Order("(posts.view_count*1 + posts.like_count*20 + posts.reply_count*50) DESC")
			}
			if sort == "hot" {
				snapshotQuery = snapshotQuery.Limit(500)
			}
			if err := snapshotQuery.Pluck("posts.id", &allIDs).Error; err != nil {
				log.Printf("[DB_ERROR] GetList snapshot Pluck failed: %v", err)
				c.JSON(http.StatusInternalServerError, gin.H{"error": "获取帖子列表失败"})
				return
			}
		}

		if !h.finishSnapshot(c, snapshot, allIDs) {
			return
		}
		sessionID = snapshot.SessionID

		// 取出第一页：固定候选窗口后按当前可见状态过滤，允许短页。
		window := sliceFeedWindow(len(allIDs), 0, limit)
		firstPage, firstPageErr := h.loadPostsInOrderWithContext(c.Request.Context(), allIDs[window.Start:window.End], visiblePostStatuses, marketValidity)
		if firstPageErr != nil {
			log.Printf("[DB_ERROR] GetList common feed Find failed: %v", firstPageErr)
			c.JSON(http.StatusInternalServerError, gin.H{"error": "获取帖子列表失败"})
			return
		}
		posts = firstPage
		nextOffset = window.NextOffset
		hasMore = window.HasMore
	} else {
		if scene == "loadmore" && (sort == "all" || sort == "hot") {
			c.JSON(http.StatusConflict, gin.H{"error": "信息流已更新，请重新刷新", "code": "feed_session_expired"})
			return
		}
		// 普通查询分页：offset 已在入口校验为 0..MaxInt，且不会与 limit 相加溢出。
		if err := query.Offset(offset).Limit(limit).Find(&posts).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": "获取帖子列表失败"})
			return
		}
		nextOffset = offset + len(posts)
		hasMore = int64(nextOffset) < total
	}
	h.hydratePosts(c, posts, now)
	if posts == nil {
		posts = []models.Post{}
	}

	c.JSON(http.StatusOK, gin.H{
		"posts":      posts,
		"total":      total,
		"page":       page,
		"limit":      limit,
		"session_id": sessionID,
		// next_offset 是原始候选消费位置（不是已显示条数）：
		// 可见性过滤会产生短页，按已显示条数推进会重复扫描同一批候选。
		"next_offset": nextOffset,
		"has_more":    hasMore,
	})
}

// 提取共用方法
func (h *PostHandler) fillLikes(c *gin.Context, posts []models.Post) {
	if userID, exists := c.Get("user_id"); exists {
		uid := userID.(uint)
		var postIDs []uint
		for _, p := range posts {
			postIDs = append(postIDs, p.ID)
		}
		if len(postIDs) > 0 {
			var likedPostIDs []uint
			h.db.WithContext(c.Request.Context()).Model(&models.Like{}).Where("user_id = ? AND target_type = ? AND target_id IN ?", uid, "post", postIDs).Pluck("target_id", &likedPostIDs)
			likedMap := make(map[uint]bool)
			for _, id := range likedPostIDs {
				likedMap[id] = true
			}
			for i := range posts {
				if likedMap[posts[i].ID] {
					posts[i].IsLiked = true
				}
			}
		}
	}
}

func applyWaterSectionPinOrder(query *gorm.DB, sectionID uint, now time.Time) *gorm.DB {
	if sectionID == 0 {
		return query
	}
	return query.
		Joins(
			`LEFT JOIN water_section_pins wsp_active ON wsp_active.post_id = posts.id
				AND wsp_active.section_id = ?
				AND wsp_active.status = ?
				AND (wsp_active.pinned_until IS NULL OR wsp_active.pinned_until > ?)`,
			sectionID,
			models.PinStatusActive,
			now,
		).
		Order("CASE WHEN wsp_active.id IS NULL THEN 1 ELSE 0 END ASC").
		Order("wsp_active.weight DESC").
		Order("wsp_active.created_at DESC NULLS LAST")
}

func (h *PostHandler) fillWaterSectionPinState(c *gin.Context, posts []models.Post, now time.Time) {
	if len(posts) == 0 {
		return
	}
	db := h.db.WithContext(c.Request.Context())

	postIDs := make([]uint, 0, len(posts))
	slugs := map[string]struct{}{}
	for _, post := range posts {
		if post.BoardID != models.BoardShuitie || post.PostType == "" {
			continue
		}
		postIDs = append(postIDs, post.ID)
		slugs[post.PostType] = struct{}{}
	}
	if len(postIDs) == 0 {
		return
	}

	slugList := make([]string, 0, len(slugs))
	for slug := range slugs {
		slugList = append(slugList, slug)
	}
	var sections []models.WaterSection
	if err := db.Where("slug IN ?", slugList).Find(&sections).Error; err != nil {
		return
	}
	sectionIDBySlug := map[string]uint{}
	sectionIDs := make([]uint, 0, len(sections))
	for _, section := range sections {
		sectionIDBySlug[section.Slug] = section.ID
		sectionIDs = append(sectionIDs, section.ID)
	}
	if len(sectionIDs) == 0 {
		return
	}

	var pins []models.WaterSectionPin
	if err := db.
		Where("post_id IN ? AND section_id IN ? AND status = ? AND (pinned_until IS NULL OR pinned_until > ?)",
			postIDs, sectionIDs, models.PinStatusActive, now).
		Find(&pins).Error; err != nil {
		return
	}
	pinIDByPostAndSection := map[string]uint{}
	for _, pin := range pins {
		key := fmt.Sprintf("%d:%d", pin.PostID, pin.SectionID)
		pinIDByPostAndSection[key] = pin.ID
	}
	for i := range posts {
		sectionID := sectionIDBySlug[posts[i].PostType]
		if sectionID == 0 {
			continue
		}
		key := fmt.Sprintf("%d:%d", posts[i].ID, sectionID)
		if pinID, ok := pinIDByPostAndSection[key]; ok {
			posts[i].WaterSectionPinned = true
			posts[i].WaterSectionPinID = &pinID
		}
	}
}

func (h *PostHandler) fillWaterSectionFeaturedState(c *gin.Context, posts []models.Post) {
	if len(posts) == 0 {
		return
	}
	db := h.db.WithContext(c.Request.Context())

	postIDs := make([]uint, 0, len(posts))
	slugs := map[string]struct{}{}
	for _, post := range posts {
		if post.BoardID != models.BoardShuitie || post.PostType == "" {
			continue
		}
		postIDs = append(postIDs, post.ID)
		slugs[post.PostType] = struct{}{}
	}
	if len(postIDs) == 0 {
		return
	}

	slugList := make([]string, 0, len(slugs))
	for slug := range slugs {
		slugList = append(slugList, slug)
	}
	var sections []models.WaterSection
	if err := db.Where("slug IN ?", slugList).Find(&sections).Error; err != nil {
		return
	}
	sectionIDBySlug := map[string]uint{}
	sectionIDs := make([]uint, 0, len(sections))
	for _, section := range sections {
		sectionIDBySlug[section.Slug] = section.ID
		sectionIDs = append(sectionIDs, section.ID)
	}
	if len(sectionIDs) == 0 {
		return
	}

	var featureds []models.WaterSectionFeaturedPost
	if err := db.
		Where("post_id IN ? AND section_id IN ? AND status = ?",
			postIDs, sectionIDs, models.SectionFeaturedStatusActive).
		Find(&featureds).Error; err != nil {
		return
	}
	featuredIDByPostAndSection := map[string]uint{}
	for _, f := range featureds {
		key := fmt.Sprintf("%d:%d", f.PostID, f.SectionID)
		featuredIDByPostAndSection[key] = f.ID
	}
	var pendingApps []models.FeaturedApplication
	if err := db.
		Where("post_id IN ? AND status = ?", postIDs, "pending").
		Find(&pendingApps).Error; err != nil {
		return
	}
	pendingByPost := map[uint]struct{}{}
	for _, app := range pendingApps {
		pendingByPost[app.PostID] = struct{}{}
	}
	for i := range posts {
		sectionID := sectionIDBySlug[posts[i].PostType]
		if sectionID == 0 {
			continue
		}
		key := fmt.Sprintf("%d:%d", posts[i].ID, sectionID)
		if fID, ok := featuredIDByPostAndSection[key]; ok {
			posts[i].WaterSectionFeatured = true
			posts[i].WaterSectionFeaturedID = &fID
		}
		if _, ok := pendingByPost[posts[i].ID]; ok {
			posts[i].HomeFeaturedPending = true
		}
	}
}

// fillWaterSectionAuthorMeta 为水帖帖子的作者填充当前帖子所属版块内的等级与称号。
// 仅当 board_id=BoardShuitie 且 post_type 有效时填充；其余帖子保持 WaterSectionAuthorMeta 为 nil。
func (h *PostHandler) fillWaterSectionAuthorMeta(c *gin.Context, posts []models.Post) {
	if len(posts) == 0 {
		return
	}
	db := h.db.WithContext(c.Request.Context())

	type userSectionKey struct {
		UserID    uint
		SectionID uint
	}

	postTypeSet := map[string]struct{}{}
	authorSectionSet := map[userSectionKey]struct{}{}
	requireFill := false
	for _, p := range posts {
		if p.BoardID != models.BoardShuitie || p.ContentKind == models.PostContentKindPoll || p.PostType == "" {
			continue
		}
		requireFill = true
		postTypeSet[p.PostType] = struct{}{}
		authorSectionSet[userSectionKey{UserID: p.AuthorID, SectionID: 0}] = struct{}{} // 占位
	}
	if !requireFill {
		return
	}

	// 第一阶段：拉取所有涉及到的 WaterSection（slug → section）
	slugList := make([]string, 0, len(postTypeSet))
	for slug := range postTypeSet {
		slugList = append(slugList, slug)
	}
	var sections []models.WaterSection
	if err := db.Where("slug IN ?", slugList).Find(&sections).Error; err != nil {
		return
	}
	sectionBySlug := map[string]models.WaterSection{}
	sectionIDSet := map[uint]struct{}{}
	for _, s := range sections {
		sectionBySlug[s.Slug] = s
		sectionIDSet[s.ID] = struct{}{}
	}
	if len(sectionIDSet) == 0 {
		return
	}

	// 第二阶段：组装实际的 (author, section) 二元组
	authorSectionSet = map[userSectionKey]struct{}{}
	for _, p := range posts {
		if p.BoardID != models.BoardShuitie || p.ContentKind == models.PostContentKindPoll || p.PostType == "" {
			continue
		}
		sec, ok := sectionBySlug[p.PostType]
		if !ok {
			continue
		}
		authorSectionSet[userSectionKey{UserID: p.AuthorID, SectionID: sec.ID}] = struct{}{}
	}
	if len(authorSectionSet) == 0 {
		return
	}

	// 第三阶段：批量查 WaterSectionUserStat
	userIDs := make([]uint, 0, len(authorSectionSet))
	sectionIDs := make([]uint, 0, len(sectionIDSet))
	seenUsers := map[uint]struct{}{}
	for k := range authorSectionSet {
		if _, ok := seenUsers[k.UserID]; !ok {
			seenUsers[k.UserID] = struct{}{}
			userIDs = append(userIDs, k.UserID)
		}
	}
	for id := range sectionIDSet {
		sectionIDs = append(sectionIDs, id)
	}

	var stats []models.WaterSectionUserStat
	if err := db.
		Where("user_id IN ? AND section_id IN ?", userIDs, sectionIDs).
		Find(&stats).Error; err != nil {
		return
	}
	statByUserSection := map[userSectionKey]models.WaterSectionUserStat{}
	for _, s := range stats {
		statByUserSection[userSectionKey{UserID: s.UserID, SectionID: s.SectionID}] = s
	}

	// 第四阶段：批量查 WaterSectionLevelTitle（自定义称号），避免 N+1
	// 既然 section 范围有限，按段查询每个 section 的全部 1-8 称号。
	customTitles := map[userSectionKey]string{} // (section, level) → title
	{
		var titles []models.WaterSectionLevelTitle
		if err := db.Where("section_id IN ?", sectionIDs).Find(&titles).Error; err == nil {
			for _, t := range titles {
				customTitles[userSectionKey{UserID: t.SectionID, SectionID: uint(t.Level)}] = t.Title
			}
		}
	}

	// 第五阶段：按帖子回填
	for i := range posts {
		p := &posts[i]
		if p.BoardID != models.BoardShuitie || p.ContentKind == models.PostContentKindPoll || p.PostType == "" {
			continue
		}
		sec, ok := sectionBySlug[p.PostType]
		if !ok {
			continue
		}
		key := userSectionKey{UserID: p.AuthorID, SectionID: sec.ID}
		level := 1
		exp := 0
		if stat, found := statByUserSection[key]; found {
			exp = stat.Exp
			level = services.CalculateWaterSectionLevel(exp)
		}
		title := services.DefaultWaterSectionLevelTitle(level)
		if custom, ok := customTitles[userSectionKey{UserID: sec.ID, SectionID: uint(level)}]; ok && custom != "" {
			title = custom
		}
		p.WaterSectionAuthorMeta = &models.WaterSectionAuthorMeta{
			SectionID:    sec.ID,
			SectionSlug:  sec.Slug,
			SectionTitle: sec.Title,
			Level:        level,
			Exp:          exp,
			Title:        title,
		}
	}
}

// getHomeFeedV2 返回独立置顶和普通首页帖子；普通快照不会包含有效置顶。
func (h *PostHandler) getHomeFeedV2(c *gin.Context, sortName, scene, sessionID string, page, limit, offset int, now time.Time, supportsPoll bool) {
	feed := services.NewHomeFeedService(h.db)
	feed.SetPersonalization(h.feedShadow, h.feedRollout)
	feed.SetPersonalizationV5(h.feedV5Shadow, h.feedV5Rollout)
	feedKind := "home_v2"
	if supportsPoll {
		feed = services.NewHomeFeedServiceWithPoll(h.db)
		feed.SetPersonalization(h.feedShadow, h.feedRollout)
		feed.SetPersonalizationV5(h.feedV5Shadow, h.feedV5Rollout)
		feedKind = "home_v3_poll"
	}
	userID := optionalFeedUserID(c)
	pinned, err := feed.PinnedPosts(c.Request.Context(), now)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取置顶帖子失败"})
		return
	}
	var ids []uint
	algorithm := "home_all_v2"
	if sortName == "time" {
		algorithm = "home_time_v2"
	}
	if supportsPoll {
		algorithm = "home_all_v3_poll"
		if sortName == "time" {
			algorithm = "home_time_v3_poll"
		}
	}
	if sortName == "time" {
		h.getHomeLatestFeedV2(c, pinned, page, limit, offset, now, supportsPoll, algorithm)
		return
	}
	if sortName == "all" && scene == "loadmore" {
		snapshot, loadErr := h.readSnapshot(c, sessionID)
		if loadErr != nil {
			return
		}
		if snapshot == nil || snapshot.Sort != "all" || snapshot.AlgorithmVersion != algorithm || snapshot.FeedKind != feedKind {
			expiredFeedSession(c)
			return
		}
		ids = snapshot.PostIDs
	} else if sortName == "all" {
		snapshot := h.beginSnapshot(c, models.FeedSnapshot{Sort: "all", AlgorithmVersion: algorithm, FeedKind: feedKind})
		if snapshot == nil {
			return
		}
		ids, err = feed.BuildSnapshot(c.Request.Context(), now, userID)
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": "构建首页信息流失败"})
			return
		}
		if !h.finishSnapshot(c, snapshot, ids) {
			return
		}
		sessionID = snapshot.SessionID
	} else {
		var normal []models.Post
		timeQuery := h.db.WithContext(c.Request.Context()).Model(&models.Post{}).Where("board_id = ? AND status = ?", models.BoardShuitie, models.PostStatusNormal).
			Where("NOT EXISTS (SELECT 1 FROM water_team_recruitments wtr WHERE wtr.post_id = posts.id)").
			Where("NOT (is_pinned = ? AND (pinned_until IS NULL OR pinned_until > ?))", true, now)
		if !supportsPoll {
			timeQuery = timeQuery.Where("content_kind <> ?", models.PostContentKindPoll)
		}
		timeQuery = services.NewFeedVisibilityService(h.db.WithContext(c.Request.Context())).ApplyFeedVisibility(timeQuery, userID, "time", now)
		err = timeQuery.Order("created_at DESC, id DESC").Find(&normal).Error
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": "获取帖子列表失败"})
			return
		}
		for _, post := range normal {
			ids = append(ids, post.ID)
		}
	}
	// 固定候选窗口后按当前可见状态过滤：快照生成后帖子可能已被删除/隐藏，
	// 不能把历史快照当成访问许可。过滤后允许短页，由 next_offset 负责推进。
	window := sliceFeedWindow(len(ids), offset, limit)
	pageIDs := ids[window.Start:window.End]
	posts, err := h.loadPostsInOrderWithContext(c.Request.Context(), pageIDs, homeFeedPostStatuses)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取帖子列表失败"})
		return
	}
	shortPage := len(posts) < len(pageIDs)
	if scene == "loadmore" && shortPage && !supportsFeedPaginationMeta(c) {
		// 旧客户端无法按 next_offset 推进：安全优先，要求刷新列表。
		c.JSON(http.StatusConflict, gin.H{"error": "信息流已更新，请重新刷新", "code": "feed_session_expired"})
		return
	}
	h.hydratePosts(c, posts, now)
	h.hydratePosts(c, pinned, now)
	if posts == nil {
		posts = []models.Post{}
	}
	if pinned == nil {
		pinned = []models.Post{}
	}
	c.JSON(http.StatusOK, gin.H{
		"pinned_posts": pinned,
		"posts":        posts,
		// total 语义：原始快照候选数（含当前已不可见的候选），不是精确可见数量。
		"total":             len(ids),
		"total_kind":        "snapshot_candidates",
		"page":              page,
		"limit":             limit,
		"session_id":        sessionID,
		"algorithm_version": algorithm,
		"next_offset":       window.NextOffset,
		"has_more":          window.HasMore,
	})
}

// getHomeLatestFeedV2 使用数据库 keyset 游标读取“最新”Feed，不再先把结果
// 截断到 500 条再在内存中分页。旧客户端仍可使用 page/offset；支持游标的
// 客户端应优先传 cursor_created_at + cursor_id，或传 next_cursor_token。
func (h *PostHandler) getHomeLatestFeedV2(c *gin.Context, pinned []models.Post, page, limit, offset int, now time.Time, supportsPoll bool, algorithm string) {
	userID := optionalFeedUserID(c)
	query := h.db.WithContext(c.Request.Context()).Model(&models.Post{}).
		Where("board_id = ? AND status = ?", models.BoardShuitie, models.PostStatusNormal).
		Where("NOT EXISTS (SELECT 1 FROM water_team_recruitments wtr WHERE wtr.post_id = posts.id)").
		Where("NOT (is_pinned = ? AND (pinned_until IS NULL OR pinned_until > ?))", true, now)
	if !supportsPoll {
		query = query.Where("content_kind <> ?", models.PostContentKindPoll)
	}
	query = services.NewFeedVisibilityService(h.db.WithContext(c.Request.Context())).ApplyFeedVisibility(query, userID, "time", now)

	var total int64
	if err := query.Session(&gorm.Session{}).Count(&total).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "统计最新帖子失败"})
		return
	}

	cursor, err := parseLatestFeedCursor(c)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_feed_cursor", "error": err.Error()})
		return
	}
	pageQuery := query
	if cursor != nil {
		pageQuery = pageQuery.Where("created_at < ? OR (created_at = ? AND id < ?)", cursor.CreatedAt, cursor.CreatedAt, cursor.ID)
	} else if offset > 0 {
		// 兼容旧客户端的 page/offset 请求，但不再把可见结果截断到 500。
		pageQuery = pageQuery.Offset(offset)
	}

	var rows []models.Post
	if err := pageQuery.Order("created_at DESC, id DESC").Limit(limit + 1).Find(&rows).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取最新帖子失败"})
		return
	}
	hasMore := len(rows) > limit
	if hasMore {
		rows = rows[:limit]
	}
	ids := make([]uint, 0, len(rows))
	for _, post := range rows {
		ids = append(ids, post.ID)
	}
	// 同一请求内的两次查询之间帖子可能已被删除/隐藏，二次回读仍按状态过滤。
	posts, err := h.loadPostsInOrderWithContext(c.Request.Context(), ids, homeFeedPostStatuses)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取最新帖子失败"})
		return
	}
	h.hydratePosts(c, posts, now)
	h.hydratePosts(c, pinned, now)
	if posts == nil {
		posts = []models.Post{}
	}
	if pinned == nil {
		pinned = []models.Post{}
	}

	var nextCursor *latestFeedCursor
	if hasMore && len(rows) > 0 {
		last := rows[len(rows)-1]
		nextCursor = &latestFeedCursor{CreatedAt: last.CreatedAt, ID: last.ID}
	}
	c.JSON(http.StatusOK, gin.H{
		"pinned_posts":      pinned,
		"posts":             posts,
		"total":             total,
		"page":              page,
		"limit":             limit,
		"session_id":        "",
		"algorithm_version": algorithm,
		"has_more":          hasMore,
		// 兼容仅使用 page/offset 的旧客户端：next_offset 是原始候选消费位置。
		"next_offset": offset + len(rows),
		"next_cursor": nextCursor,
		"next_cursor_token": func() string {
			if nextCursor == nil {
				return ""
			}
			return encodeLatestFeedCursor(*nextCursor)
		}(),
	})
}

// loadPostsInOrder 按给定 ID 顺序回读帖子。
//
// 关键约束：这里必须按**数据库当前可见状态**过滤，不能只凭 `id IN (...)`。
// 快照只保存 ID，帖子在快照生成后可能被删除或治理隐藏；按 ID 直接回读会把
// 正文、图片地址、联系方式等载荷重新返回给公共读取方。
//
// statuses 为空时回退到 publicPostStatuses（正向白名单），未知状态默认不公开。
func (h *PostHandler) loadPostsInOrder(ids []uint, statuses []models.PostStatus) ([]models.Post, error) {
	return h.loadPostsInOrderWithContext(context.Background(), ids, statuses)
}

func (h *PostHandler) loadPostsInOrderWithContext(ctx context.Context, ids []uint, statuses []models.PostStatus, scopes ...func(*gorm.DB) *gorm.DB) ([]models.Post, error) {
	if len(ids) == 0 {
		return []models.Post{}, nil
	}
	db := h.db
	if ctx != nil {
		db = db.WithContext(ctx)
	}
	query := db.Model(&models.Post{}).Where("posts.id IN ?", ids)
	query = applyPublicPostStatus(query, statuses)
	var raw []models.Post
	if err := query.Preload("Author").Preload("Images").Preload("Images.File").Scopes(withPostImageVariants).Scopes(scopes...).Find(&raw).Error; err != nil {
		return nil, err
	}
	byID := make(map[uint]models.Post, len(raw))
	for _, post := range raw {
		byID[post.ID] = post
	}
	ordered := make([]models.Post, 0, len(ids))
	for _, id := range ids {
		if post, ok := byID[id]; ok {
			ordered = append(ordered, post)
		}
	}
	return ordered, nil
}

// getLegacyHomeFeedCompat 兼容旧版本首页请求
func (h *PostHandler) getLegacyHomeFeedCompat(c *gin.Context, scene, sessionID string, page, limit, offset int, now time.Time) {
	feed := services.NewHomeFeedService(h.db)
	feed.SetPersonalization(h.feedShadow, h.feedRollout)
	feed.SetPersonalizationV5(h.feedV5Shadow, h.feedV5Rollout)
	pinned, err := feed.PinnedPosts(c.Request.Context(), now)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "获取置顶帖子失败"})
		return
	}

	var ids []uint
	if scene == "loadmore" {
		snapshot, loadErr := h.readSnapshot(c, sessionID)
		if loadErr != nil {
			return
		}
		if snapshot == nil || snapshot.FeedKind != "legacy_hot" {
			expiredFeedSession(c)
			return
		}
		ids = snapshot.PostIDs
	} else {
		userID := optionalFeedUserID(c)
		snapshot := h.beginSnapshot(c, models.FeedSnapshot{Sort: "all", FeedKind: "legacy_hot"})
		if snapshot == nil {
			return
		}
		ids, err = feed.BuildSnapshot(c.Request.Context(), now, userID)
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": "构建首页信息流失败"})
			return
		}

		// 把置顶帖的ID放在前面
		var finalIDs []uint
		seen := map[uint]bool{}
		for _, p := range pinned {
			finalIDs = append(finalIDs, p.ID)
			seen[p.ID] = true
		}
		for _, id := range ids {
			if !seen[id] {
				finalIDs = append(finalIDs, id)
				seen[id] = true
			}
		}
		ids = finalIDs

		if !h.finishSnapshot(c, snapshot, ids) {
			return
		}
		sessionID = snapshot.SessionID
	}

	window := sliceFeedWindow(len(ids), offset, limit)
	pageIDs := ids[window.Start:window.End]
	// 旧版首页快照里可能混入置顶帖（normal/sold/closed），因此这里使用公共
	// 可见状态白名单而不是首页水帖的 normal-only 约束，避免误伤合法置顶。
	posts, err := h.loadPostsInOrderWithContext(c.Request.Context(), pageIDs, publicPostStatuses)
	if err != nil {
		log.Printf("[DB_ERROR] legacy home feed load posts: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"error": "获取首页帖子失败",
			"code":  "home_feed_query_failed",
		})
		return
	}
	shortPage := len(posts) < len(pageIDs)
	if scene == "loadmore" && shortPage && !supportsFeedPaginationMeta(c) {
		c.JSON(http.StatusConflict, gin.H{"error": "信息流已更新，请重新刷新", "code": "feed_session_expired"})
		return
	}
	h.hydratePosts(c, posts, now)
	if posts == nil {
		posts = []models.Post{}
	}
	c.JSON(http.StatusOK, gin.H{
		"posts": posts,
		// total 语义：原始快照候选数（含已不可见候选）。
		"total":       len(ids),
		"total_kind":  "snapshot_candidates",
		"page":        page,
		"limit":       limit,
		"session_id":  sessionID,
		"next_offset": window.NextOffset,
		"has_more":    window.HasMore,
	})
}

// CreatePostInput 创建帖子输入
type CreatePostInput struct {
	Title               string  `form:"title"`
	Content             string  `form:"content"`
	ContentKind         string  `form:"content_kind"`
	ContentBlocksJSON   string  `form:"content_blocks_json"`
	BoardID             int     `form:"board_id" binding:"required"`
	PostType            string  `form:"post_type"`
	Price               float64 `form:"price"`
	Contact             string  `form:"contact"`
	ContactType         string  `form:"contact_type"`
	MarketTags          string  `form:"market_tags"`
	MarketDurationHours *int    `form:"market_duration_hours"`
	LostFoundAt         string  `form:"lost_found_at"`
	LostFoundPlace      string  `form:"lost_found_place"`
	LostFoundArea       string  `form:"lost_found_area"`
	WaterTagID          *uint   `form:"water_tag_id"`
	TeamNeededCount     int     `form:"team_needed_count"`
	TeamRolesJSON       string  `form:"team_roles_json"`
	TeamDeadline        string  `form:"team_deadline"`
}

// Create 创建帖子
func (h *PostHandler) Create(c *gin.Context) {
	userID, _ := c.Get("user_id")

	var input CreatePostInput
	if err := c.ShouldBind(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	input.Title = strings.TrimSpace(input.Title)
	input.Content = strings.TrimSpace(input.Content)
	contentKind := models.PostContentKind(strings.TrimSpace(input.ContentKind))
	if contentKind == "" {
		contentKind = models.PostContentKindNormal
	}
	if contentKind != models.PostContentKindNormal && contentKind != models.PostContentKindArticle {
		c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_content_kind", "error": "不支持的帖子类型"})
		return
	}

	var (
		fileIDs       []uint
		maxImages     = 9
		contentBlocks string
		err           error
	)
	if contentKind == models.PostContentKindArticle {
		if models.BoardID(input.BoardID) != models.BoardShuitie {
			c.JSON(http.StatusBadRequest, gin.H{"code": "article_board_unsupported", "error": "仅水帖版块支持发布图文文章"})
			return
		}
		if utf8.RuneCountInString(input.Title) > models.ArticleMaxTitleRunes {
			c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_article_title", "error": fmt.Sprintf("文章标题不能超过 %d 字", models.ArticleMaxTitleRunes)})
			return
		}
		if input.TeamNeededCount != 0 || strings.TrimSpace(input.TeamRolesJSON) != "" || strings.TrimSpace(input.TeamDeadline) != "" {
			c.JSON(http.StatusBadRequest, gin.H{"code": "article_team_unsupported", "error": "图文文章不支持组队招募"})
			return
		}
		parsed, parseErr := models.ParseArticleBlocks(input.ContentBlocksJSON)
		if parseErr != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_article_blocks", "error": parseErr.Error()})
			return
		}
		contentBlocks = parsed.NormalizedJSON
		input.Content = parsed.DerivedContent
		fileIDs = parsed.ImageFileIDs
		maxImages = models.ArticleMaxImages
	} else {
		if input.Content == "" {
			c.JSON(http.StatusBadRequest, gin.H{"error": "帖子内容不能为空"})
			return
		}
		if utf8.RuneCountInString(input.Title) > 120 || utf8.RuneCountInString(input.Content) > 10000 {
			c.JSON(http.StatusBadRequest, gin.H{"error": "帖子内容过长"})
			return
		}
		fileIDsRaw := c.PostForm("file_ids")
		if fileIDsRaw == "" {
			fileIDsRaw = c.PostForm("file_ids[]")
		}
		if fileIDsRaw == "" && c.Request.MultipartForm != nil {
			for key, values := range c.Request.MultipartForm.Value {
				if strings.Contains(key, "file_ids") && len(values) > 0 {
					fileIDsRaw = values[0]
					break
				}
			}
		}
		fileIDs, err = services.ParseImageFileIDs(fileIDsRaw)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
			return
		}
	}
	topicsRaw, topicsProvided := c.GetPostForm("topics_json")
	topicSelections, err := services.ParseTopicSelections(topicsRaw, topicsProvided)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error(), "code": "invalid_topics"})
		return
	}
	if models.BoardID(input.BoardID) == models.BoardShuitie && strings.TrimSpace(input.PostType) == "poll" {
		c.JSON(http.StatusBadRequest, gin.H{"code": "poll_requires_poll_api", "error": "请使用投票发布接口"})
		return
	}

	var user models.User
	if err := h.db.Select("id").First(&user, userID).Error; err != nil {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "用户不存在", "code": "authentication_required"})
		return
	}
	if models.BoardID(input.BoardID) == models.BoardMarket {
		denial, err := (services.MarketPublishPolicy{DB: h.db}).Evaluate(user.ID)
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": "集市资格查询失败"})
			return
		}
		if denial == services.MarketPublishAccountRestricted {
			c.JSON(http.StatusForbidden, gin.H{
				"code": "market_account_restricted", "error": "当前账号受限，暂时不能发布集市帖子",
			})
			return
		}
		if denial != services.MarketPublishAllowed {
			code, message := marketPublishDenialBody("发布")
			c.JSON(http.StatusForbidden, gin.H{"code": code, "error": message})
			return
		}
	}

	normalizedType, err := normalizePostType(models.BoardID(input.BoardID), input.PostType)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效的水帖分类"})
		return
	}
	contactType, contact, err := normalizeMarketContact(
		models.BoardID(input.BoardID),
		input.ContactType,
		input.Contact,
	)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	// 先创建帖子
	now := time.Now()
	marketExpiresAt, err := marketDeadline(models.BoardID(input.BoardID), normalizedType, input.MarketDurationHours, now)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_market_duration", "error": err.Error()})
		return
	}
	post := models.Post{
		Title:           input.Title,
		Content:         input.Content,
		BoardID:         models.BoardID(input.BoardID),
		AuthorID:        userID.(uint),
		PostType:        normalizedType,
		ContentKind:     contentKind,
		ContentBlocks:   contentBlocks,
		Price:           input.Price,
		ContactType:     contactType,
		Contact:         contact,
		MarketTags:      normalizeMarketTags(input.MarketTags),
		MarketExpiresAt: marketExpiresAt,
		Status:          models.PostStatusNormal,
		CreatedAt:       now,
		LastActivityAt:  now,
	}
	if err := setLostFoundDetails(&post, input.LostFoundAt, input.LostFoundPlace, input.LostFoundArea, now); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_lost_found_details", "error": err.Error()})
		return
	}

	// 水帖版块额外校验版块活跃状态与标签归属
	var sectionIDPtr *uint
	var isTeamRecruitment bool
	var roles []string
	var parsedDeadline *time.Time
	var rolesJSON string

	if post.BoardID == models.BoardShuitie {
		sectionID, secErr := validateWaterSectionActive(h.db, normalizedType)
		if secErr != nil {
			c.JSON(http.StatusBadRequest, gin.H{"error": secErr.Error()})
			return
		}
		sectionIDPtr = &sectionID
		// 禁言检查：admin/super_admin 可绕过
		role, _ := c.Get("role")
		if role != "admin" && role != "super_admin" {
			permSvc := services.NewWaterPermissionService(h.db)
			if permSvc.IsMuted(sectionID, userID.(uint)) {
				c.JSON(http.StatusForbidden, gin.H{"error": "你已被该版块禁言，暂时无法发布内容"})
				return
			}
		}
		if input.WaterTagID != nil && *input.WaterTagID != 0 {
			if tagErr := validateWaterTagBelongsToSection(h.db, *input.WaterTagID, sectionID); tagErr != nil {
				c.JSON(http.StatusBadRequest, gin.H{"error": tagErr.Error()})
				return
			}
			post.WaterTagID = input.WaterTagID

			var tag models.WaterSectionTag
			if err := h.db.First(&tag, *post.WaterTagID).Error; err == nil {
				if tag.ContentMode == models.WaterTagModeTeamRecruitment {
					if contentKind == models.PostContentKindArticle {
						c.JSON(http.StatusBadRequest, gin.H{"code": "article_team_unsupported", "error": "图文文章不能选择组队招募标签"})
						return
					}
					isTeamRecruitment = true
					validRoles, pdl, err := validateTeamFields(input.TeamNeededCount, input.TeamRolesJSON, input.TeamDeadline)
					if err != nil {
						c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
						return
					}
					roles = validRoles
					parsedDeadline = pdl
					bytes, _ := json.Marshal(roles)
					rolesJSON = string(bytes)
				} else {
					if input.TeamNeededCount != 0 || input.TeamRolesJSON != "" || input.TeamDeadline != "" {
						c.JSON(http.StatusBadRequest, gin.H{"error": "普通栏目不能提交组队招募字段"})
						return
					}
				}
			}
		}
	}

	// 额度检查与内容创建必须在同一事务内完成：先锁定发布用户行，等待锁结束后
	// 再执行计数查询（READ COMMITTED 下才能看到此前已提交的内容），最后才创建正文。
	// 原实现把 Count 放在事务外且忽略错误，Count 失败会被当作 0 次直接放行。
	releaseSerial := services.AcquireContentWriteSerialLock(h.db)
	defer releaseSerial()

	// 使用请求 context 启动事务：客户端断开时事务随之取消，避免无界等待。
	// 隔离级别保持数据库默认（PostgreSQL 为 READ COMMITTED），不在此处改动全局设置。
	err = h.db.WithContext(c.Request.Context()).Transaction(func(tx *gorm.DB) error {
		if lockErr := services.LockUserForContentWrite(tx, user.ID); lockErr != nil {
			return lockErr
		}
		// 等待锁之后再确定发表时刻，避免长时间等待导致额度窗口与 CreatedAt 不一致。
		txNow := time.Now()
		if quotaErr := services.PreparePostPublish(tx, &post, txNow); quotaErr != nil {
			return quotaErr
		}
		if post.MarketExpiresAt != nil {
			deadline := txNow.Add(post.MarketExpiresAt.Sub(now))
			post.MarketExpiresAt = &deadline
		}
		post.CreatedAt = txNow
		post.LastActivityAt = txNow
		now = txNow
		if _, err := services.ValidateImageFileIDs(tx, fileIDs, maxImages, userID.(uint)); err != nil {
			return err
		}
		if marketPostRequiresImage(post.BoardID, post.PostType) && len(fileIDs) == 0 {
			return errMarketImageRequired
		}
		if err := services.ClaimPublicImageFiles(tx, fileIDs); err != nil {
			return err
		}
		if err := tx.Create(&post).Error; err != nil {
			return err
		}
		if err := services.ReplacePostTopics(tx, post.ID, topicSelections, topicsProvided); err != nil {
			return err
		}

		if isTeamRecruitment && sectionIDPtr != nil {
			recruitment := models.WaterTeamRecruitment{
				PostID:      post.ID,
				SectionID:   *sectionIDPtr,
				TagID:       *post.WaterTagID,
				NeededCount: input.TeamNeededCount,
				RolesJSON:   rolesJSON,
				Deadline:    parsedDeadline,
				Status:      models.RecruitmentStatusRecruiting,
			}
			if err := tx.Create(&recruitment).Error; err != nil {
				return err
			}
		}

		if len(fileIDs) > 0 {
			for i, fileID := range fileIDs {
				postImage := models.PostImage{
					PostID:    post.ID,
					FileID:    fileID,
					SortOrder: i,
				}
				if err := tx.Create(&postImage).Error; err != nil {
					return err
				}
			}
		}
		return nil
	})

	if err != nil {
		if errors.Is(err, errMarketImageRequired) {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":  "market_image_required",
				"error": "普通集市帖子至少需要上传 1 张图片",
			})
			return
		}
		if errors.Is(err, services.ErrInvalidImageFileReference) {
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
			return
		}
		if errors.Is(err, models.ErrInvalidArticleBlocks) {
			c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_article_blocks", "error": err.Error()})
			return
		}
		var topicErr *services.TopicInputError
		if errors.As(err, &topicErr) {
			c.JSON(http.StatusBadRequest, gin.H{"error": topicErr.Error(), "code": "invalid_topics"})
			return
		}
		if errors.Is(err, services.ErrContentRateLimited) {
			// 额度已满：保留兼容的 content_rate_limited，不触发登出/封号/积分处罚。
			if h.security != nil {
				_ = h.security.RecordContext(securityAuditContext(c), services.SecurityEventInput{
					EventType: "content_post_flood", Severity: models.SecuritySeverityInfo, Route: "/api/posts", Method: c.Request.Method,
					ClientIP: c.ClientIP(), UserAgent: c.GetHeader("User-Agent"), ActorUserID: &user.ID,
					TargetType: "user", TargetValue: fmt.Sprintf("user:%d", user.ID), TargetMasked: fmt.Sprintf("用户 #%d", user.ID),
					Blocked: true, Action: "rate_limited",
					Metadata: map[string]interface{}{
						"window": "5m/24h", "route_group": "content", "reason": "publish_quota_exhausted",
						"content_kind":   postContentSecurityKind(input.Content, len(fileIDs) > 0),
						"content_length": utf8.RuneCountInString(input.Content),
						"rule":           "5分钟6条或24小时30条",
					},
				})
			}
			c.Header("Retry-After", "60")
			c.JSON(http.StatusTooManyRequests, gin.H{
				"error":  "发帖过于频繁，请稍后再试",
				"code":   "content_rate_limited",
				"reason": "publish_quota_exhausted",
			})
			return
		}
		if errors.Is(err, services.ErrContentQuotaUnavailable) {
			// 额度服务暂不可用：属服务端问题，不能当作“0 次”放行，也不能算作用户违规。
			requestID := middleware.EnsureRequestID(c)
			log.Printf("[POST_QUOTA_UNAVAILABLE] request_id=%s user_id=%v err=%v", requestID, userID, err)
			c.Header("Retry-After", "5")
			c.JSON(http.StatusServiceUnavailable, gin.H{
				"error":      "服务暂时不可用，请稍后重试",
				"code":       "content_quota_unavailable",
				"request_id": requestID,
			})
			return
		}
		// 内部错误只写日志，不拼进响应体：数据库/驱动错误可能包含 SQL 片段、
		// 表结构甚至连接信息。对外只给稳定文案与可追踪的 request_id。
		requestID := middleware.EnsureRequestID(c)
		log.Printf("[POST_CREATE_FAILED] request_id=%s user_id=%v board_id=%v err=%v", requestID, userID, input.BoardID, err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"error":      "创建帖子失败，请稍后重试",
			"code":       "post_create_failed",
			"request_id": requestID,
		})
		return
	}

	// 发放每日首发经验 (全局 + 版块)
	awards := make([]models.ExpAward, 0, 2)
	awarded, globalAward, expErr := services.AwardDailyGlobalExp(h.db, userID.(uint), services.GlobalActionPostDaily, services.GlobalExpPostDaily, "post", post.ID)
	if expErr != nil {
		log.Printf("[EXP_AWARD] global post_daily failed user=%v post_id=%d err=%v", userID, post.ID, expErr)
	} else if awarded && globalAward != nil {
		awards = append(awards, *globalAward)
	}

	if post.BoardID == models.BoardShuitie && post.PostType != "" {
		var section models.WaterSection
		if secErr := h.db.Where("slug = ?", post.PostType).First(&section).Error; secErr == nil && section.ID != 0 {
			secAwarded, secAward, secErr := services.AwardDailySectionExp(h.db, userID.(uint), section.ID, section.Slug, section.Title, services.GlobalActionPostDaily, services.GlobalExpPostDaily, "post", post.ID)
			if secErr != nil {
				log.Printf("[EXP_AWARD] section post_daily failed user=%v section=%d post_id=%d err=%v", userID, section.ID, post.ID, secErr)
			} else if secAwarded && secAward != nil {
				awards = append(awards, *secAward)
			}
		}
	}

	if len(awards) > 0 {
		post.ExpAwards = awards
		for _, award := range awards {
			if award.Scope == "global" {
				post.ExpEarned = award.Exp
			}
		}
	}

	// 图片处理已移至事务内

	if err := h.db.Preload("Author").Preload("Images", func(db *gorm.DB) *gorm.DB {
		return db.Order("sort_order ASC, id ASC")
	}).Preload("Images.File").Scopes(withPostImageVariants).First(&post, post.ID).Error; err != nil {
		log.Printf("[DB_WARN] Failed to re-fetch post with preloads after create: %v", err)
	}

	responsePosts := []models.Post{post}
	h.hydratePosts(c, responsePosts, time.Now())
	responsePosts[0].HydrateArticleBlocks()

	c.JSON(http.StatusCreated, responsePosts[0])
}

// postContentSecurityKind 只记录提交内容的形态，不把帖子正文写进安全事件。
func postContentSecurityKind(content string, hasImage bool) string {
	hasText := strings.TrimSpace(content) != ""
	switch {
	case hasText && hasImage:
		return "文字+图片"
	case hasText:
		return "文字"
	case hasImage:
		return "图片"
	default:
		return "其他"
	}
}

// GetOne 获取帖子详情
func (h *PostHandler) GetOne(c *gin.Context) {
	idStr := c.Param("id")
	id, err := strconv.ParseUint(idStr, 10, strconv.IntSize)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效的帖子ID"})
		return
	}

	var post models.Post
	if err := h.db.Preload("Author").Preload("Images", func(db *gorm.DB) *gorm.DB {
		return db.Order("sort_order ASC, id ASC")
	}).Preload("Images.File").Scopes(withPostImageVariants).First(&post, id).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "帖子不存在"})
		return
	}
	if post.Status == models.PostStatusDeleted || post.Status == models.PostStatusModeratedHidden {
		userID, loggedIn := c.Get("user_id")
		role, _ := c.Get("role")
		viewerID, _ := userID.(uint)
		if !loggedIn || (viewerID != post.AuthorID && role != "admin" && role != "super_admin") {
			c.JSON(http.StatusNotFound, gin.H{"error": "帖子不存在"})
			return
		}
	}

	// 增加观看次数
	h.db.Model(&post).UpdateColumn("view_count", gorm.Expr("view_count + 1"))
	post.ViewCount++

	responsePosts := []models.Post{post}
	h.hydratePosts(c, responsePosts, time.Now())
	post = responsePosts[0]
	viewerID, _ := c.Get("user_id")
	role, _ := c.Get("role")
	viewerUserID, _ := viewerID.(uint)
	isOwner := viewerUserID == post.AuthorID
	isAdmin := role == "admin" || role == "super_admin"
	isPublic := models.IsPublicPostStatus(post.Status)

	var pendingReview models.PostRectificationReview
	hasPendingRectification := false
	var pendingAppeal models.Appeal
	hasPendingAppeal := false
	var latestAppealID uint

	if post.Status == models.PostStatusModeratedHidden && (isOwner || isAdmin) {
		if err := h.db.Where("post_id = ? AND status = ?", post.ID, models.RectificationReviewPending).
			Order("created_at DESC").First(&pendingReview).Error; err == nil {
			hasPendingRectification = true
		}
		if err := h.db.Where("post_id = ? AND status IN (?, ?)", post.ID, models.AppealStatusPending, models.AppealStatusReview).
			Order("created_at DESC").First(&pendingAppeal).Error; err == nil {
			hasPendingAppeal = true
			latestAppealID = pendingAppeal.ID
		}
		if !hasPendingAppeal {
			// 兼容旧客户端只读查看最近一次已结案的记录。
			var closedAppeal models.Appeal
			if err := h.db.Select("id").
				Where("post_id = ? AND status IN ?", post.ID,
					[]models.AppealStatus{models.AppealStatusPass, models.AppealStatusReject}).
				Order("closed_at DESC").First(&closedAppeal).Error; err == nil {
				latestAppealID = closedAppeal.ID
			}
		}
	}

	post.ViewerPermissions = &models.PostViewerPermissions{
		CanView:                 true,
		CanEdit:                 isOwner || isAdmin,
		CanDelete:               isOwner || isAdmin,
		CanComment:              isPublic,
		CanLike:                 isPublic,
		CanShare:                isPublic,
		CanSubmitRectification:  isOwner && post.Status == models.PostStatusModeratedHidden && !hasPendingRectification,
		CanRestore:              isAdmin && post.Status == models.PostStatusModeratedHidden,
		HasPendingRectification: hasPendingRectification,
		HasPendingAppeal:        hasPendingAppeal,
		SubmittedRevision:       pendingReview.SubmittedRevision,
		LatestAppealID:          latestAppealID,
	}
	post.HydrateArticleBlocks()
	c.JSON(http.StatusOK, post)
}

// UpdatePostInput 更新帖子输入
type UpdatePostInput struct {
	Title             string  `form:"title"`
	Content           string  `form:"content"`
	ContentBlocksJSON *string `form:"content_blocks_json"`
	ExpectedRevision  *int    `form:"expected_revision"`
	PostType          string  `form:"post_type"`
	Price           float64 `form:"price"`
	Contact         string  `form:"contact"`
	ContactType     string  `form:"contact_type"`
	MarketTags      string  `form:"market_tags"`
	LostFoundAt     *string `form:"lost_found_at"`
	LostFoundPlace  string  `form:"lost_found_place"`
	LostFoundArea   string  `form:"lost_found_area"`
	WaterTagID      *uint   `form:"water_tag_id"`
	TeamNeededCount int     `form:"team_needed_count"`
	TeamRolesJSON   string  `form:"team_roles_json"`
	TeamDeadline    string  `form:"team_deadline"`
}

// Update 更新帖子
func (h *PostHandler) Update(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")
	idStr := c.Param("id")
	id, err := strconv.ParseUint(idStr, 10, strconv.IntSize)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效的帖子ID"})
		return
	}

	var input UpdatePostInput
	if err := c.ShouldBind(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	fileIDsRaw, replaceImages := c.GetPostForm("file_ids")
	var fileIDs []uint
	if replaceImages {
		fileIDs, err = services.ParseImageFileIDs(fileIDsRaw)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
			return
		}
	}
	topicsRaw, topicsProvided := c.GetPostForm("topics_json")
	topicSelections, err := services.ParseTopicSelections(topicsRaw, topicsProvided)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error(), "code": "invalid_topics"})
		return
	}

	var post models.Post
	err = h.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&post, id).Error; err != nil {
			return fmt.Errorf("post_not_found")
		}
		if post.ContentKind == models.PostContentKindPoll {
			return fmt.Errorf("poll_requires_poll_api")
		}
		if post.Status == models.PostStatusDeleted {
			return fmt.Errorf("post_deleted")
		}

		// 只有作者或管理员可以更新
		if post.AuthorID != userID.(uint) && role != "admin" && role != "super_admin" {
			return fmt.Errorf("unauthorized")
		}

		maxImages := 9
		var parsedArticle *models.ParsedArticle
		if post.ContentKind == models.PostContentKindArticle {
			if _, supported := models.InspectStoredArticleVersion(post.ContentBlocks); !supported {
				return fmt.Errorf("article_version_unsupported")
			}
			if input.ContentBlocksJSON == nil {
				return fmt.Errorf("article_requires_article_payload")
			}
			currentRevision := post.Revision
			if currentRevision < 1 {
				currentRevision = 1
			}
			if input.ExpectedRevision == nil || *input.ExpectedRevision != currentRevision {
				return fmt.Errorf("revision_conflict")
			}
			input.Title = strings.TrimSpace(input.Title)
			if utf8.RuneCountInString(input.Title) > models.ArticleMaxTitleRunes {
				return fmt.Errorf("文章标题不能超过 %d 字", models.ArticleMaxTitleRunes)
			}
			if input.TeamNeededCount != 0 || strings.TrimSpace(input.TeamRolesJSON) != "" || strings.TrimSpace(input.TeamDeadline) != "" {
				return fmt.Errorf("article_team_unsupported")
			}
			var parseErr error
			parsedArticle, parseErr = models.ParseArticleBlocks(*input.ContentBlocksJSON)
			if parseErr != nil {
				return parseErr
			}
			input.Content = parsedArticle.DerivedContent
			replaceImages = true
			fileIDs = parsedArticle.ImageFileIDs
			maxImages = models.ArticleMaxImages
		} else if input.ContentBlocksJSON != nil {
			return fmt.Errorf("cannot_change_post_kind")
		}

		if replaceImages {
			if _, err := services.ValidateImageFileIDs(tx, fileIDs, maxImages, userID.(uint)); err != nil {
				return err
			}
		}

		var user models.User
		if err := tx.Select("id").First(&user, userID).Error; err != nil {
			return fmt.Errorf("user_not_found")
		}
		if post.BoardID == models.BoardMarket {
			denial, err := (services.MarketPublishPolicy{DB: tx}).Evaluate(user.ID)
			if err != nil {
				return err
			}
			if err := mapMarketPublishDenial(denial); err != nil {
				return err
			}
		}

		normalizedType, err := normalizePostType(post.BoardID, input.PostType)
		if err != nil {
			return fmt.Errorf("invalid_post_type")
		}
		if marketPostRequiresImage(post.BoardID, normalizedType) {
			finalImageCount := len(fileIDs)
			if !replaceImages {
				var existingImageCount int64
				if err := tx.Model(&models.PostImage{}).
					Where("post_id = ?", post.ID).
					Count(&existingImageCount).Error; err != nil {
					return err
				}
				finalImageCount = int(existingImageCount)
			}
			if finalImageCount == 0 {
				return errMarketImageRequired
			}
		}
		if replaceImages {
			if err := services.ClaimPublicImageFiles(tx, fileIDs); err != nil {
				return err
			}
		}
		var contactType models.MarketContactType
		var contact string
		if post.BoardID == models.BoardMarket &&
			post.ContactType == models.MarketContactTypeOther &&
			models.MarketContactType(strings.TrimSpace(input.ContactType)) == models.MarketContactTypeOther &&
			strings.TrimSpace(input.Contact) == post.Contact {
			// 历史 other 类型只允许原样保留；修改账号时必须选择结构化类型。
			contactType = models.MarketContactTypeOther
			contact = post.Contact
		} else {
			contactType, contact, err = normalizeMarketContact(post.BoardID, input.ContactType, input.Contact)
			if err != nil {
				return err
			}
		}

		updates := map[string]interface{}{
			"title":        input.Title,
			"content":      input.Content,
			"post_type":    normalizedType,
			"price":        input.Price,
			"contact_type": contactType,
			"contact":      contact,
			"market_tags":  normalizeMarketTags(input.MarketTags),
		}
		if parsedArticle != nil {
			updates["content_blocks"] = parsedArticle.NormalizedJSON
		}
		if post.BoardID == models.BoardMarket {
			if normalizedType != "lost" && normalizedType != "found" {
				updates["lost_found_at"] = nil
				updates["lost_found_place"] = ""
				updates["lost_found_area"] = ""
			} else if input.LostFoundAt != nil {
				details := models.Post{BoardID: post.BoardID, PostType: normalizedType}
				if err := setLostFoundDetails(&details, *input.LostFoundAt, input.LostFoundPlace, input.LostFoundArea, time.Now()); err != nil {
					return err
				}
				updates["lost_found_at"] = details.LostFoundAt
				updates["lost_found_place"] = details.LostFoundPlace
				updates["lost_found_area"] = details.LostFoundArea
			}
		}
		if post.BoardID == models.BoardMarket &&
			canonicalMarketPostType(post.PostType) != normalizedType {
			// 编辑切换类型时按原发布日补齐或收紧期限，不得把更早的截止时间推迟。
			deadline, _ := marketDeadline(post.BoardID, normalizedType, nil, post.CreatedAt)
			if deadline != nil && (post.MarketExpiresAt == nil || deadline.Before(*post.MarketExpiresAt)) {
				updates["market_expires_at"] = deadline
			}
		}
		// 编辑只推进内容版本，不触碰治理状态；moderated_hidden 必须继续保持隐藏。
		if post.Revision < 1 {
			updates["revision"] = 2
		} else {
			updates["revision"] = gorm.Expr("revision + 1")
		}
		// 如果在治理隐藏下保存新编辑，标记旧 pending 的整改复审为 obsolete，以便作者重新提交最新版本复审
		if post.Status == models.PostStatusModeratedHidden {
			_ = tx.Model(&models.PostRectificationReview{}).
				Where("post_id = ? AND status = ?", post.ID, models.RectificationReviewPending).
				Update("status", models.RectificationReviewObsolete).Error
		}

		var isOriginalTeam bool
		var isNewTeam bool
		var originalRecruitment models.WaterTeamRecruitment
		var sectionID uint

		if post.BoardID == models.BoardShuitie {
			var secErr error
			sectionID, secErr = validateWaterSectionActive(tx, normalizedType)
			if secErr != nil {
				return secErr
			}

			if role != "admin" && role != "super_admin" {
				permSvc := services.NewWaterPermissionService(tx)
				if permSvc.IsMuted(sectionID, userID.(uint)) {
					return fmt.Errorf("user_muted")
				}
			}

			if post.WaterTagID != nil {
				var origTag models.WaterSectionTag
				if err := tx.First(&origTag, *post.WaterTagID).Error; err == nil && origTag.ContentMode == models.WaterTagModeTeamRecruitment {
					isOriginalTeam = true
					if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("post_id = ?", post.ID).First(&originalRecruitment).Error; err != nil {
						if errors.Is(err, gorm.ErrRecordNotFound) {
							return fmt.Errorf("recruitment_missing")
						}
						return err
					}
				}
			}

			finalTagID := post.WaterTagID
			if input.WaterTagID != nil {
				finalTagID = input.WaterTagID
			}

			if finalTagID != nil && *finalTagID != 0 {
				if tagErr := validateWaterTagBelongsToSection(tx, *finalTagID, sectionID); tagErr != nil {
					return tagErr
				}
				updates["water_tag_id"] = finalTagID

				var newTag models.WaterSectionTag
				if err := tx.First(&newTag, *finalTagID).Error; err == nil && newTag.ContentMode == models.WaterTagModeTeamRecruitment {
					isNewTeam = true
				}
			} else if input.WaterTagID != nil {
				updates["water_tag_id"] = nil
			}

			if isOriginalTeam != isNewTeam {
				if post.ContentKind == models.PostContentKindArticle {
					return fmt.Errorf("article_team_unsupported")
				}
				return fmt.Errorf("cannot_switch_team_mode")
			}

			if isNewTeam {
				var acceptedCount int64
				if err := tx.Model(&models.WaterTeamApplication{}).
					Where("recruitment_id = ? AND status = ?", originalRecruitment.ID, models.ApplicationStatusAccepted).
					Count(&acceptedCount).Error; err != nil {
					return err
				}

				if input.TeamNeededCount < int(acceptedCount) {
					return fmt.Errorf("招募人数不能低于已同意人数（%d）", acceptedCount)
				}

				validRoles, pdl, err := validateTeamFields(input.TeamNeededCount, input.TeamRolesJSON, input.TeamDeadline)
				if err != nil {
					return err
				}
				bytes, _ := json.Marshal(validRoles)
				rolesJSON := string(bytes)

				newStatus := originalRecruitment.Status
				if originalRecruitment.Status == models.RecruitmentStatusFull && input.TeamNeededCount > int(acceptedCount) {
					newStatus = models.RecruitmentStatusRecruiting
				} else if originalRecruitment.Status == models.RecruitmentStatusExpired && pdl != nil && pdl.After(time.Now()) {
					if input.TeamNeededCount > int(acceptedCount) {
						newStatus = models.RecruitmentStatusRecruiting
					} else {
						newStatus = models.RecruitmentStatusFull
					}
				}

				if err := tx.Model(&originalRecruitment).Updates(map[string]interface{}{
					"needed_count":   input.TeamNeededCount,
					"roles_json":     rolesJSON,
					"deadline":       pdl,
					"status":         newStatus,
					"accepted_count": int(acceptedCount),
				}).Error; err != nil {
					return fmt.Errorf("update_recruitment_failed")
				}
			} else {
				if input.TeamNeededCount != 0 || input.TeamRolesJSON != "" || input.TeamDeadline != "" {
					return fmt.Errorf("invalid_team_fields")
				}
			}
		}

		if err := tx.Model(&post).Updates(updates).Error; err != nil {
			return fmt.Errorf("update_post_failed")
		}
		if err := services.ReplacePostTopics(tx, post.ID, topicSelections, topicsProvided); err != nil {
			return err
		}

		if replaceImages {
			var oldImageRows []models.PostImage
			if err := tx.Select("file_id").Where("post_id = ?", post.ID).Find(&oldImageRows).Error; err != nil {
				return fmt.Errorf("update_images_failed")
			}
			if err := tx.Where("post_id = ?", post.ID).Delete(&models.PostImage{}).Error; err != nil {
				return fmt.Errorf("update_images_failed")
			}
			if len(fileIDs) > 0 {
				for i, fileID := range fileIDs {
					postImage := models.PostImage{
						PostID:    post.ID,
						FileID:    fileID,
						SortOrder: i,
					}
					if err := tx.Create(&postImage).Error; err != nil {
						log.Printf("更新 PostImage 失败: post_id=%d, file_id=%d, err=%v", post.ID, fileID, err)
						return fmt.Errorf("update_images_failed")
					}
				}
			}
			oldIDs := make([]uint, 0, len(oldImageRows))
			for _, row := range oldImageRows {
				oldIDs = append(oldIDs, row.FileID)
			}
			if err := services.ReconcileFilePublicAccess(tx, oldIDs...); err != nil {
				return fmt.Errorf("update_images_failed")
			}
		}

		return nil
	})

	if err != nil {
		if errors.Is(err, errMarketImageRequired) {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":  "market_image_required",
				"error": "普通集市帖子至少需要上传 1 张图片",
			})
			return
		}
		if errors.Is(err, services.ErrInvalidImageFileReference) {
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
			return
		}
		if errors.Is(err, models.ErrInvalidArticleBlocks) {
			c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_article_blocks", "error": err.Error()})
			return
		}
		switch err.Error() {
		case "post_not_found":
			c.JSON(http.StatusNotFound, gin.H{"error": "帖子不存在"})
		case "post_deleted":
			c.JSON(http.StatusNotFound, gin.H{"error": "帖子已删除，无法编辑"})
		case "poll_requires_poll_api":
			c.JSON(http.StatusBadRequest, gin.H{"code": "poll_requires_poll_api", "error": "投票内容请使用投票编辑接口"})
		case "article_requires_article_payload":
			c.JSON(http.StatusBadRequest, gin.H{"code": "article_requires_article_payload", "error": "请使用支持图文文章的新版客户端编辑该内容"})
		case "article_version_unsupported":
			c.JSON(http.StatusBadRequest, gin.H{"code": "article_version_unsupported", "error": "该文章使用当前服务不支持的协议版本，暂不可覆盖编辑"})
		case "revision_conflict":
			c.JSON(http.StatusConflict, gin.H{"code": "revision_conflict", "error": "文章已在其他设备更新，请刷新后重试"})
		case "cannot_change_post_kind":
			c.JSON(http.StatusBadRequest, gin.H{"code": "cannot_change_post_kind", "error": "已发布的帖子不能切换为其他内容类型"})
		case "article_team_unsupported":
			c.JSON(http.StatusBadRequest, gin.H{"code": "article_team_unsupported", "error": "图文文章不支持组队招募"})
		case "unauthorized":
			c.JSON(http.StatusForbidden, gin.H{"error": "无权限"})
		case "user_not_found":
			c.JSON(http.StatusUnauthorized, gin.H{"error": "用户不存在", "code": "authentication_required"})
		case errMarketStudentUnverified.Error():
			code, message := marketPublishDenialBody("编辑")
			c.JSON(http.StatusForbidden, gin.H{"code": code, "error": message})
		case errMarketAccountRestricted.Error():
			c.JSON(http.StatusForbidden, gin.H{
				"code": "market_account_restricted", "error": "当前账号受限，暂时不能编辑集市帖子",
			})
		case "invalid_post_type":
			c.JSON(http.StatusBadRequest, gin.H{"error": "无效的水帖分类"})
		case "user_muted":
			c.JSON(http.StatusForbidden, gin.H{"error": "你已被该版块禁言，暂时无法编辑内容"})
		case "cannot_switch_team_mode":
			c.JSON(http.StatusBadRequest, gin.H{"error": "不能在普通帖子和组队帖子之间切换"})
		case "invalid_team_fields":
			c.JSON(http.StatusBadRequest, gin.H{"error": "普通栏目不能提交组队招募字段"})
		case "update_recruitment_failed":
			c.JSON(http.StatusInternalServerError, gin.H{"error": "更新招募信息失败"})
		case "update_post_failed":
			c.JSON(http.StatusInternalServerError, gin.H{"error": "更新帖子失败"})
		case "update_images_failed":
			c.JSON(http.StatusInternalServerError, gin.H{"error": "更新帖子图片失败"})
		case "recruitment_missing":
			log.Printf("[TEAM_RECRUITMENT] post_id=%d missing recruitment record", post.ID)
			c.JSON(http.StatusInternalServerError, gin.H{"error": "组队招募数据异常，请稍后重试"})
		default:
			var locationErr *lostFoundDetailsError
			if errors.As(err, &locationErr) {
				c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_lost_found_details", "error": locationErr.Error()})
				return
			}
			var topicErr *services.TopicInputError
			if errors.As(err, &topicErr) {
				c.JSON(http.StatusBadRequest, gin.H{"error": topicErr.Error(), "code": "invalid_topics"})
				return
			}
			// Let validation errors pass through
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		}
		return
	}

	if err := h.db.Preload("Author").Preload("Images", func(db *gorm.DB) *gorm.DB {
		return db.Order("sort_order ASC, id ASC")
	}).Preload("Images.File").Scopes(withPostImageVariants).First(&post, post.ID).Error; err != nil {
		log.Printf("[DB_WARN] Failed to re-fetch post with preloads after update: %v", err)
	}

	responsePosts := []models.Post{post}
	h.hydratePosts(c, responsePosts, time.Now())
	responsePosts[0].HydrateArticleBlocks()

	c.JSON(http.StatusOK, responsePosts[0])
}

type UpdatePostStatusInput struct {
	Status              models.PostStatus `json:"status" binding:"required"`
	MarketDurationHours *int              `json:"market_duration_hours"`
}

// UpdateStatus 更新集市帖状态。成交状态只保留记录，不等同删除发布。
func (h *PostHandler) UpdateStatus(c *gin.Context) {
	userIDAny, _ := c.Get("user_id")
	userID := userIDAny.(uint)

	id, err := strconv.ParseUint(c.Param("id"), 10, strconv.IntSize)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效的帖子ID"})
		return
	}

	var input UpdatePostStatusInput
	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	if input.Status != models.PostStatusNormal &&
		input.Status != models.PostStatusSold &&
		input.Status != models.PostStatusClosed {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效的帖子状态"})
		return
	}

	var post models.Post
	if err := h.db.First(&post, id).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "帖子不存在"})
		return
	}
	if post.ContentKind == models.PostContentKindPoll {
		c.JSON(http.StatusBadRequest, gin.H{"code": "poll_requires_poll_api", "error": "投票状态不能通过普通帖子接口修改"})
		return
	}
	if post.AuthorID != userID {
		c.JSON(http.StatusForbidden, gin.H{"error": "只能修改自己的发布"})
		return
	}
	if post.Status == models.PostStatusModeratedHidden || post.Status == models.PostStatusDeleted {
		c.JSON(http.StatusConflict, gin.H{"code": "post_moderated", "error": "该发布处于治理限制或删除状态，无法变更状态"})
		return
	}
	if post.BoardID != models.BoardMarket {
		c.JSON(http.StatusBadRequest, gin.H{"error": "只有集市发布可以修改状态"})
		return
	}
	if input.Status == models.PostStatusSold && canonicalMarketPostType(post.PostType) != "sell" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "只有出售商品可以标记已售出"})
		return
	}

	updates := map[string]interface{}{"status": input.Status}
	if input.Status == models.PostStatusNormal {
		denial, err := (services.MarketPublishPolicy{DB: h.db}).Evaluate(userID)
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": "集市资格查询失败"})
			return
		}
		if err := mapMarketPublishDenial(denial); err != nil {
			if errors.Is(err, errMarketAccountRestricted) {
				c.JSON(http.StatusForbidden, gin.H{
					"code":  "market_account_restricted",
					"error": "当前账号受限，暂时不能续期集市帖子",
				})
				return
			}
			code, message := marketPublishDenialBody("续期")
			c.JSON(http.StatusForbidden, gin.H{"code": code, "error": message})
			return
		}
		deadline, err := marketDeadline(post.BoardID, post.PostType, input.MarketDurationHours, time.Now())
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_market_duration", "error": err.Error()})
			return
		}
		updates["market_expires_at"] = deadline
	} else if input.MarketDurationHours != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": "invalid_market_duration", "error": "仅续期时可设置办事期限"})
		return
	}

	updateQuery := h.db.Model(&post).Where("status = ? AND revision = ?", post.Status, post.Revision)
	if input.Status == models.PostStatusNormal {
		if post.MarketExpiresAt == nil {
			updateQuery = updateQuery.Where("market_expires_at IS NULL")
		} else if h.db.Dialector.Name() == "sqlite" {
			updateQuery = updateQuery.Where("julianday(market_expires_at) = julianday(?)", post.MarketExpiresAt)
		} else {
			updateQuery = updateQuery.Where("market_expires_at = ?", post.MarketExpiresAt)
		}
	}
	result := updateQuery.Updates(updates)
	if result.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "更新状态失败"})
		return
	}
	if result.RowsAffected == 0 {
		c.JSON(http.StatusConflict, gin.H{"error": "发布已变化，请刷新后再试"})
		return
	}
	if err := h.db.
		Preload("Author").
		Preload("Images").
		Preload("Images.File").
		Scopes(withPostImageVariants).
		First(&post, id).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "重新获取帖子失败"})
		return
	}
	responsePosts := []models.Post{post}
	_ = services.LoadTopicsForPosts(h.db, responsePosts)
	post = responsePosts[0]

	c.JSON(http.StatusOK, post)
}

// Delete 删除帖子
func (h *PostHandler) Delete(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")
	idStr := c.Param("id")
	id, err := strconv.ParseUint(idStr, 10, strconv.IntSize)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "无效的帖子ID"})
		return
	}

	var post models.Post
	if err := h.db.First(&post, id).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "帖子不存在"})
		return
	}
	if post.ContentKind == models.PostContentKindPoll {
		c.JSON(http.StatusBadRequest, gin.H{"code": "poll_requires_poll_api", "error": "投票内容请使用投票删除接口"})
		return
	}

	// 只有作者或管理员可以删除
	if post.AuthorID != userID.(uint) && role != "admin" && role != "super_admin" {
		c.JSON(http.StatusForbidden, gin.H{"error": "无权限"})
		return
	}

	if err := h.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Model(&post).Update("status", models.PostStatusDeleted).Error; err != nil {
			return err
		}
		// 关闭未决的整改复审与申诉
		_ = tx.Model(&models.PostRectificationReview{}).
			Where("post_id = ? AND status = ?", post.ID, models.RectificationReviewPending).
			Update("status", models.RectificationReviewObsolete).Error
		now := time.Now()
		_ = tx.Model(&models.Appeal{}).
			Where("post_id = ? AND status = ?", post.ID, models.AppealStatusPending).
			Updates(map[string]interface{}{
				"status":        models.AppealStatusReject,
				"closed_at":     &now,
				"closed_reason": "post_deleted_by_author",
			}).Error
		var rows []models.PostImage
		if err := tx.Select("file_id").Where("post_id = ?", post.ID).Find(&rows).Error; err != nil {
			return err
		}
		ids := make([]uint, 0, len(rows))
		for _, row := range rows {
			ids = append(ids, row.FileID)
		}
		return services.ReconcileFilePublicAccess(tx, ids...)
	}); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "数据库操作失败"})
		return
	}

	// 记录管理员操作 & 增加管理员经验
	if role == "admin" || role == "super_admin" {
		var u models.User
		h.db.Select("nickname").First(&u, userID)
		if err := h.db.Create(&models.AdminLog{
			AdminID: userID.(uint), AdminName: u.Nickname,
			Action: "删除帖子", Target: post.Title,
		}).Error; err != nil {
			log.Printf("[DB_WARN] Failed to write admin log: %v", err)
		}
		// 管理员每使用一次管理权限，经验+1
		if err := h.db.Model(&models.User{}).Where("id = ?", userID).UpdateColumn("admin_exp", gorm.Expr("COALESCE(admin_exp, 0) + 1")).Error; err != nil {
			log.Printf("[DB_WARN] Failed to update admin_exp: %v", err)
		}
	}

	c.JSON(http.StatusOK, gin.H{"message": "删除成功"})
}

// hydratePosts 统一对返回的 Post 进行关联数据和状态填充
func (h *PostHandler) hydratePosts(c *gin.Context, posts []models.Post, now time.Time) {
	if len(posts) == 0 {
		return
	}
	db := h.db.WithContext(c.Request.Context())

	if err := services.LoadTopicsForPosts(db, posts); err != nil {
		// Topic 表由独立 SQL/AutoMigrate 建立；兼容尚未执行迁移的旧环境，
		// 不让新增的旁路 hydration 阻断原有帖子读取。
		if !services.TopicSchemaUnavailable(err) {
			log.Printf("加载帖子话题失败: %v", err)
		}
	}
	h.fillLikes(c, posts)
	h.fillWaterSectionPinState(c, posts, now)
	h.fillWaterSectionFeaturedState(c, posts)
	h.fillWaterSectionAuthorMeta(c, posts)
	h.fillTeamRecruitmentMeta(c, posts, now)
	if supportsPollRequest(c) {
		_ = services.NewPollService(db).HydratePollPosts(posts, contextUserID(c))
	}
}

func (h *PostHandler) fillTeamRecruitmentMeta(c *gin.Context, posts []models.Post, now time.Time) {
	var teamPostIDs []uint
	for _, p := range posts {
		if p.BoardID == models.BoardShuitie && p.ContentKind != models.PostContentKindPoll {
			teamPostIDs = append(teamPostIDs, p.ID)
		}
	}
	if len(teamPostIDs) == 0 {
		return
	}
	db := h.db.WithContext(c.Request.Context())

	var recruitments []models.WaterTeamRecruitment
	if err := db.Where("post_id IN ?", teamPostIDs).Find(&recruitments).Error; err != nil {
		log.Printf("fillTeamRecruitmentMeta 获取招募信息失败: %v", err)
		return
	}
	if len(recruitments) == 0 {
		return
	}

	recMap := make(map[uint]models.WaterTeamRecruitment)
	var recIDs []uint
	for _, r := range recruitments {
		recMap[r.PostID] = r
		recIDs = append(recIDs, r.ID)
	}

	// Fetch application counts
	type AppCount struct {
		RecruitmentID uint
		Count         int64
	}
	var appCounts []AppCount
	if err := db.Model(&models.WaterTeamApplication{}).
		Select("recruitment_id, count(*) as count").
		Where("recruitment_id IN ?", recIDs).
		Group("recruitment_id").
		Find(&appCounts).Error; err != nil {
		log.Printf("fillTeamRecruitmentMeta 获取申请数量失败: %v", err)
	}
	countMap := make(map[uint]int64)
	for _, c := range appCounts {
		countMap[c.RecruitmentID] = c.Count
	}

	var userID uint
	if v, exists := c.Get("user_id"); exists {
		userID = v.(uint)
	}

	var myApps []models.WaterTeamApplication
	if userID != 0 {
		db.Where("recruitment_id IN ? AND applicant_id = ?", recIDs, userID).Find(&myApps)
	}
	myAppMap := make(map[uint]string)
	for _, app := range myApps {
		myAppMap[app.RecruitmentID] = app.Status
	}

	for i := range posts {
		p := &posts[i]
		rec, ok := recMap[p.ID]
		if !ok {
			continue
		}
		var roles []string
		json.Unmarshal([]byte(rec.RolesJSON), &roles)

		effectiveStatus := models.EffectiveRecruitmentStatus(rec, now)
		var myStatus *string
		if s, ok := myAppMap[rec.ID]; ok {
			statusCopy := s
			myStatus = &statusCopy
		}

		isOwner := false
		if userID != 0 && userID == p.AuthorID {
			isOwner = true
		}

		canApply := false
		if !isOwner && userID != 0 && effectiveStatus == models.RecruitmentStatusRecruiting {
			// 如果没有申请，或者申请被取消/拒绝了，可以申请
			if myStatus == nil || *myStatus == models.ApplicationStatusCancelled || *myStatus == models.ApplicationStatusRejected {
				canApply = true
			}
		}

		p.TeamRecruitmentMeta = &models.TeamRecruitmentMeta{
			RecruitmentID:       rec.ID,
			NeededCount:         rec.NeededCount,
			AcceptedCount:       rec.AcceptedCount,
			RemainingCount:      rec.NeededCount - rec.AcceptedCount,
			Roles:               roles,
			Deadline:            rec.Deadline,
			Status:              rec.Status,
			EffectiveStatus:     effectiveStatus,
			ApplicationCount:    countMap[rec.ID],
			MyApplicationStatus: myStatus,
			IsOwner:             isOwner,
			CanApply:            canApply,
			CanManage:           isOwner,
		}
	}
}

func validateTeamFields(neededCount int, rolesJSON string, deadline string) ([]string, *time.Time, error) {
	if neededCount < 1 || neededCount > 20 {
		return nil, nil, fmt.Errorf("招募人数必须在 1~20 之间")
	}
	var roles []string
	if err := json.Unmarshal([]byte(rolesJSON), &roles); err != nil {
		return nil, nil, fmt.Errorf("招募方向格式错误")
	}
	if len(roles) < 1 || len(roles) > 8 {
		return nil, nil, fmt.Errorf("招募方向必须在 1~8 项之间")
	}
	seen := make(map[string]bool)
	var finalRoles []string
	for _, r := range roles {
		r = strings.TrimSpace(r)
		if r == "" {
			continue
		}
		if utf8.RuneCountInString(r) > 20 {
			return nil, nil, fmt.Errorf("招募方向单项不能超过 20 字")
		}
		if !seen[r] {
			seen[r] = true
			finalRoles = append(finalRoles, r)
		}
	}
	if len(finalRoles) < 1 {
		return nil, nil, fmt.Errorf("至少需要填写一个有效的招募方向")
	}

	var parsedDeadline *time.Time
	if deadline != "" {
		t, err := time.Parse(time.RFC3339, deadline)
		if err != nil {
			return nil, nil, fmt.Errorf("截止时间格式错误 (需要 RFC3339 格式)")
		}
		if t.Before(time.Now()) {
			return nil, nil, fmt.Errorf("截止时间必须在未来")
		}
		parsedDeadline = &t
	}
	return finalRoles, parsedDeadline, nil
}
