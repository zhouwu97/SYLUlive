package main

import (
	"context"
	"log"

	"gorm.io/gorm"

	"shenliyuan/internal/clients"
	"shenliyuan/internal/config"
	"shenliyuan/internal/services"
)

func newCampusSyncServices(db *gorm.DB, cfg *config.Config) []*services.CampusSyncService {
	// JWC 校园资讯同步
	var campusSyncServices []*services.CampusSyncService
	if cfg.JWCSyncEnabled {
		jwcClient := clients.NewJWCPythonClient(cfg.EduServiceURL, cfg.EduServiceToken)

		// JWC sync (教务通知 + 教务公告)
		jwcSpec := services.CrawlSourceSpec{
			Source:        "jwc",
			Categories:    []string{"jwtz", "jwgg"},
			ParserVersion: "jwc-v2",
			CrawlFunc: func(ctx context.Context, knownURLs map[string][]string, maxPages int, reconcile bool) (*clients.CrawlResponse, error) {
				return jwcClient.Crawl(ctx, &clients.CrawlRequest{
					Categories:      []string{"jwtz", "jwgg"},
					KnownSourceURLs: knownURLs,
					MaxPages:        maxPages,
					Reconcile:       reconcile,
				})
			},
		}
		campusSyncServices = append(campusSyncServices, services.NewCampusSyncService(db, jwcSpec))

		// Competition sync (创新创业学院比赛通知)
		competitionSpec := services.CrawlSourceSpec{
			Source:        "cxcy",
			Categories:    []string{"competition"},
			ParserVersion: "competition-v2",
			CrawlFunc: func(ctx context.Context, knownURLs map[string][]string, maxPages int, reconcile bool) (*clients.CrawlResponse, error) {
				// 合并所有已知 URL 为扁平列表（Python competition 端接收 list）
				var allURLs []string
				for _, urls := range knownURLs {
					allURLs = append(allURLs, urls...)
				}
				return jwcClient.CrawlCompetition(ctx, &clients.CompetitionCrawlRequest{
					KnownSourceURLs: allURLs,
					MaxPages:        maxPages,
					Reconcile:       reconcile,
				})
			},
		}
		campusSyncServices = append(campusSyncServices, services.NewCampusSyncService(db, competitionSpec))

		log.Println("校园资讯同步已启用 (JWC + Competition)")
	} else {
		log.Println("校园资讯同步未启用 (JWC_SYNC_ENABLED=false)")
	}

	return campusSyncServices
}
