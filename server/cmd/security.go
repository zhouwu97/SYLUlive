package main

import (
	"log"
	"time"

	"gorm.io/gorm"

	"shenliyuan/internal/config"
	"shenliyuan/internal/handlers"
	"shenliyuan/internal/services"
)

type securityServices struct {
	events       *services.SecurityEventService
	verification *services.EmailVerificationService
	admin        *handlers.SecurityAdminHandler
}

func newSecurityServices(db *gorm.DB, cfg *config.Config) securityServices {
	securityEvents := services.NewSecurityEventService(db, cfg.SecurityEventHMACSecret, time.Now)
	securityIPLocator, locationErr := services.NewOfflineSecurityIPLocator(cfg.SecurityIPV4DBPath, cfg.SecurityIPV6DBPath)
	if locationErr != nil {
		log.Printf("SECURITY_IP_LOCATION_DEGRADED 离线归属地查询降级: %v", locationErr)
	}
	if err := securityEvents.SetSourceAttributionValidFrom(cfg.SecurityAttributionValidFrom); err != nil {
		log.Printf("SECURITY_SOURCE_ATTRIBUTION_VALID_FROM 无效，将不标记历史归因起点: %v", err)
	}
	// 高危安全事件的外部主动告警：没有它，管理员不打开安全中心就不会知道出了事。
	// 只做「高危/严重 -> 去重冷却 -> 一封邮件」，规模不需要 SIEM，但必须真的会把人叫醒。
	if emails := cfg.SecurityAlertEmails; len(emails) > 0 {
		alerts := services.NewSecurityAlertService(
			services.NewSMTPSecurityAlertMailer(services.SMTPConfig{
				Host: cfg.SMTPHost, Port: cfg.SMTPPort, User: cfg.SMTPUser, Pass: cfg.SMTPPass, From: cfg.SMTPFrom,
			}), emails, time.Now)
		securityEvents.SetAlertService(alerts)
		if alerts.Configured() {
			log.Printf("SECURITY_ALERTS_ENABLED recipients=%d", len(emails))
		} else {
			log.Println("SECURITY_ALERTS_NOT_CONFIGURED 请同时配置有效收件人和 SMTP 发件参数")
		}
	} else {
		log.Println("SECURITY_ALERTS_DISABLED 未配置 SECURITY_ALERT_EMAILS，高危事件只入库、不会主动通知")
	}

	handlers.VerifyCodeConfig.SMTPHost = cfg.SMTPHost
	handlers.VerifyCodeConfig.SMTPPort = cfg.SMTPPort
	handlers.VerifyCodeConfig.SMTPUser = cfg.SMTPUser
	handlers.VerifyCodeConfig.SMTPPass = cfg.SMTPPass
	handlers.VerifyCodeConfig.SMTPFrom = cfg.SMTPFrom
	verificationMailer := services.NewSMTPVerificationMailer(services.SMTPConfig{
		Host: cfg.SMTPHost, Port: cfg.SMTPPort, User: cfg.SMTPUser, Pass: cfg.SMTPPass, From: cfg.SMTPFrom,
	})
	emailVerification := services.NewEmailVerificationService(
		db,
		verificationMailer,
		cfg.JWTSecret,
		time.Now,
	)
	emailVerification.SetSecurityEventService(securityEvents)

	securityAdminHandler := handlers.NewSecurityAdminHandler(db, securityEvents)
	securityAdminHandler.SetProtectionConfig(cfg.SecurityBlockEnabled, cfg.TrustedProxyCIDRs, cfg.SecurityAttributionValidFrom)
	securityAdminHandler.SetIPLocator(securityIPLocator)
	// 安全中心的验证码额度一行要报真实阈值与可读性，而不是写死的 enabled。
	securityAdminHandler.SetVerificationLimitProber(emailVerification)

	return securityServices{events: securityEvents, verification: emailVerification, admin: securityAdminHandler}
}
