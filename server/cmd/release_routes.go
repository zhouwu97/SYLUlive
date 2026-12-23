package main

import (
	"errors"
	"log"
	"net/http"
	"os"
	"strconv"
	"strings"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"shenliyuan/internal/config"
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
	staticassets "shenliyuan/static"
)

func newAppReleaseService(db *gorm.DB, cfg *config.Config) *services.AppReleaseService {
	// 应用内更新：阶段 A 暴露公开版本检查接口。APK 下载路由在阶段 A5 追加。
	appReleaseService := services.NewAppReleaseService(db, cfg.AppReleaseDir, cfg.AppReleaseMaxSize)
	// 修复旧 APK 权限，并确保 nginx 的只读挂载可通过 internal X-Accel 读取最终包体。
	if err := appReleaseService.EnsureStoragePermissions(); err != nil {
		log.Fatal("初始化 APK 发布目录权限失败:", err)
	}
	if strings.EqualFold(strings.TrimSpace(os.Getenv("GIN_MODE")), "release") {
		appReleaseService.SetAndroidAPKValidationPolicy(
			cfg.AndroidPackageName,
			cfg.AndroidSigningCertificate,
			cfg.AndroidAAPT2Path,
			cfg.AndroidAPKSignerPath,
		)
	}
	appReleaseService.SetExternalMarketAllowlist(cfg.AppReleaseAllowedMarketHosts)

	return appReleaseService
}

func (api routes) registerAppUpdates(appUpdateHandler *handlers.AppUpdateHandler) {
	r := api.engine

	// 应用内更新：公开版本检查接口，不需要登录。下载路由在阶段 A5 追加。

	appPublic := r.Group("/api/app")
	assets := appPublic.Group("/assets/v1", func(c *gin.Context) {
		c.Header("Cache-Control", "public, max-age=31536000, immutable")
		c.Header("X-Content-Type-Options", "nosniff")
	})
	for _, name := range []string{
		"wallpaper_custom_01.png", "tablet_default_landscape.png", "bg-mobile.webp",
		"map.png", "NotoSansCJKsc-Regular.otf",
	} {
		assets.StaticFileFS("/"+name, "app-assets/v1/"+name, http.FS(staticassets.AppAssets))
	}
	{
		appPublic.GET("/update", appUpdateHandler.CheckUpdate)
		appPublic.GET("/releases/:id/download", appUpdateHandler.Download)
		appPublic.HEAD("/releases/:id/download", appUpdateHandler.Download)
	}
}

func (api routes) registerLegacyVersion(appReleaseService *services.AppReleaseService) {
	r, cfg := api.engine, api.cfg

	// 版本信息。/api/version 是旧客户端兼容适配器，发布版本统一从

	// AppRelease 读取，避免与 /api/app/update 维护两套版本真相。
	r.GET("/api/version", func(c *gin.Context) {
		latest, err := appReleaseService.GetLatestPublished(c.Request.Context(), models.AppReleasePlatformAndroid, models.AppReleaseChannelStable)
		if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
			c.JSON(http.StatusServiceUnavailable, gin.H{"code": "version_service_unavailable", "error": "版本服务暂不可用"})
			return
		}
		response := gin.H{
			"status":      "ok",
			"git_sha":     GitSHA,
			"build_time":  BuildTime,
			"api_version": APIVersion,
			"capabilities": gin.H{
				"teacher_governance_v1":  true,
				"device_bridge_v1":       !cfg.SchoolDeviceCapabilityCut,
				"managed_bot_v1":         cfg.IntegrationsEnabled,
				"managed_bot_runtime_v1": cfg.IntegrationsEnabled,
			},
			"version":             "",
			"min_version":         "",
			"min_version_code":    int64(0),
			"force_update":        false,
			"download_url":        "",
			"github_download_url": "https://github.com/zhouwu97/SYLUlive/releases",
			"gitee_download_url":  "https://gitee.com/chunhezi/SYLUlive/releases",
			"update_msg":          "",
		}
		if latest == nil {
			c.JSON(http.StatusOK, response)
			return
		}
		currentVersionRaw := strings.TrimSpace(c.Query("version_code"))
		if currentVersionRaw == "" {
			currentVersionRaw = strings.TrimSpace(c.GetHeader("X-App-Version-Code"))
		}
		currentVersion, parseErr := strconv.ParseInt(currentVersionRaw, 10, 64)
		forceUpdate := parseErr == nil && currentVersion > 0 && currentVersion < latest.MinimumSupportedVersionCode
		downloadURL := "/api/app/releases/" + strconv.FormatUint(uint64(latest.ID), 10) + "/download"
		if latest.DeliveryMode == models.AppReleaseDeliveryModeExternalMarket {
			downloadURL = latest.ActionURL
		}
		response["version"] = latest.VersionName
		// 旧协议只有字符串字段，使用同源的最低支持构建号，同时提供
		// min_version_code 供能理解新协议的客户端使用。
		response["min_version"] = strconv.FormatInt(latest.MinimumSupportedVersionCode, 10)
		response["min_version_code"] = latest.MinimumSupportedVersionCode
		response["force_update"] = forceUpdate
		response["download_url"] = downloadURL
		response["update_msg"] = latest.Changelog
		c.JSON(http.StatusOK, response)
	})
}
