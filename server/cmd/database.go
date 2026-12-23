package main

import (
	"errors"
	"log"
	"os"
	"strings"
	"time"

	"gorm.io/driver/postgres"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"shenliyuan/internal/config"
)

func openDatabase(cfg *config.Config) *gorm.DB {
	if strings.TrimSpace(cfg.DSN) == "" {
		log.Fatal("DSN 不能为空，后端仅支持 PostgreSQL")
	}

	db, err := gorm.Open(postgres.Open(cfg.DSN), &gorm.Config{
		// 日志使用参数化形式输出 SQL：SQL 语句本体（含表名/列名）保留，绑定值不落日志。
		// 否则 GORM 的错误日志会把帖子正文、联系方式、邮箱等绑定值内联打印出来，
		// 出现“HTTP 响应脱敏了、日志却把请求体完整写出来”的旁路泄漏。
		Logger: logger.New(log.New(os.Stdout, "\r\n", log.LstdFlags), logger.Config{
			SlowThreshold:             200 * time.Millisecond,
			LogLevel:                  logger.Warn,
			IgnoreRecordNotFoundError: true,
			ParameterizedQueries:      true,
		}),
	})
	if err != nil {
		log.Fatal("数据库连接失败:", err)
	}
	log.Println("使用 PostgreSQL 数据库")

	// 注册全局 GORM 错误日志钩子 (安全网)
	logDBError := func(db *gorm.DB) {
		if db.Error != nil && !errors.Is(db.Error, gorm.ErrRecordNotFound) {
			log.Printf("[DB_ERROR] table=%s statement=%s err=%v", db.Statement.Table, db.Statement.SQL.String(), db.Error)
		}
	}
	db.Callback().Query().After("gorm:query").Register("audit:log_errors_query", logDBError)
	db.Callback().Create().After("gorm:create").Register("audit:log_errors_create", logDBError)
	db.Callback().Update().After("gorm:update").Register("audit:log_errors_update", logDBError)
	db.Callback().Delete().After("gorm:delete").Register("audit:log_errors_delete", logDBError)
	db.Callback().Row().After("gorm:row").Register("audit:log_errors_row", logDBError)
	db.Callback().Raw().After("gorm:raw").Register("audit:log_errors_raw", logDBError)

	return db
}
