package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"os"
	"strconv"
	"strings"
	"time"

	"gorm.io/driver/postgres"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"
	"shenliyuan/internal/config"
	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
)

type releaseManifest struct {
	Version                     string `json:"version"`
	SHA256                      string `json:"sha256"`
	SourceCommit                string `json:"source_commit"`
	Candidate                   bool   `json:"candidate"`
	ReleaseDecision             string `json:"release_decision"`
	EvidenceStatus              string `json:"evidence_status"`
	SecurityEvidenceStatus      string `json:"security_evidence_status"`
	SignedByExpectedCertificate bool   `json:"signed_by_expected_release_certificate"`
}

func main() {
	apk := flag.String("apk", "", "已传到服务器的正式 APK")
	manifest := flag.String("manifest", "", "正式构建脚本生成的 release-manifest.json")
	notes := flag.String("notes", "", "更新说明文件")
	title := flag.String("title", "", "更新标题")
	actor := flag.Uint("actor-id", 0, "已授权本次操作的超级管理员 ID")
	minimum := flag.Int64("minimum", 0, "现有最低支持构建号")
	flag.Parse()
	if *apk == "" || *manifest == "" || *notes == "" || *title == "" || *actor == 0 || *minimum <= 0 || flag.NArg() != 0 {
		flag.Usage()
		os.Exit(2)
	}
	if err := run(*apk, *manifest, *notes, *title, *actor, *minimum); err != nil {
		log.Fatal(err)
	}
}

func run(apkPath, manifestPath, notesPath, title string, actor uint, minimum int64) error {
	data, err := os.ReadFile(manifestPath)
	if err != nil {
		return err
	}
	var manifest releaseManifest
	if err := json.Unmarshal(data, &manifest); err != nil {
		return err
	}
	if manifest.Candidate || manifest.ReleaseDecision != "passed" || manifest.EvidenceStatus != "verified" || manifest.SecurityEvidenceStatus != "verified" || !manifest.SignedByExpectedCertificate || len(manifest.SourceCommit) != 40 || len(manifest.SHA256) != 64 {
		return fmt.Errorf("只允许导入具备正式构建与安全证据的安装包")
	}
	name, codeText, ok := strings.Cut(manifest.Version, "+")
	code, err := strconv.ParseInt(codeText, 10, 64)
	if !ok || err != nil || code <= 0 {
		return fmt.Errorf("清单版本号无效")
	}
	notes, err := os.ReadFile(notesPath)
	if err != nil {
		return err
	}
	cfg := config.Load()
	db, err := gorm.Open(postgres.Open(cfg.DSN), &gorm.Config{Logger: logger.Default.LogMode(logger.Silent)})
	if err != nil {
		return fmt.Errorf("连接发布数据库失败")
	}
	pool, err := db.DB()
	if err != nil {
		return err
	}
	defer pool.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()
	var user models.User
	if err := db.WithContext(ctx).Select("id", "role", "account_status").First(&user, actor).Error; err != nil {
		return err
	}
	if user.Role != models.RoleSuperAdmin || (user.AccountStatus != "" && user.AccountStatus != "active") {
		return fmt.Errorf("署名账号必须是有效超级管理员")
	}
	file, err := os.Open(apkPath)
	if err != nil {
		return err
	}
	defer file.Close()
	svc := services.NewAppReleaseService(db, cfg.AppReleaseDir, cfg.AppReleaseMaxSize)
	svc.SetAndroidAPKValidationPolicy(cfg.AndroidPackageName, cfg.AndroidSigningCertificate, cfg.AndroidAAPT2Path, cfg.AndroidAPKSignerPath)
	release, err := svc.CreateDraft(ctx, services.AppReleaseDraftInput{
		Platform: models.AppReleasePlatformAndroid, Channel: models.AppReleaseChannelStable,
		VersionName: name, VersionCode: code, Title: title, Changelog: string(notes),
		MinimumSupportedVersionCode: minimum, CreatedBy: actor, DeliveryMode: models.AppReleaseDeliveryModeDirectPackage,
	}, "shenliyuan-release.apk", file, cfg.AppReleaseMaxSize)
	if err != nil {
		return err
	}
	if release.SHA256 != manifest.SHA256 {
		return fmt.Errorf("草稿安装包与构建清单不一致，禁止发布草稿 %d", release.ID)
	}
	return json.NewEncoder(os.Stdout).Encode(map[string]any{"id": release.ID, "status": release.Status, "version": manifest.Version, "sha256": release.SHA256})
}
