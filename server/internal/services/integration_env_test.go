//go:build integration

package services

import (
	"os"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/stdlib"
	"github.com/stretchr/testify/require"
	"gorm.io/driver/postgres"
	"gorm.io/gorm"
)

// requireIntegrationEnv 决定集成测试在缺少环境时是「跳过」还是「直接失败」。
//
// 与 handlers 包中的同名辅助保持一致：CI 的 postgres-integration job 设置
// REQUIRE_INTEGRATION_TESTS=1，缺环境必须失败而不是静默跳过，否则用例被排除在
// 覆盖之外也不会有人发现。本地不设置该变量时仍只跳过。
func requireIntegrationEnv(t *testing.T, reason string) {
	t.Helper()
	if os.Getenv("REQUIRE_INTEGRATION_TESTS") == "1" {
		t.Fatalf("集成测试必须执行，但环境不满足：%s", reason)
	}
	t.Skip(reason)
}

func TestGovernancePostgres(t *testing.T) {
	dsn := os.Getenv("TEST_DATABASE_DSN")
	if dsn == "" || os.Getenv("ALLOW_DESTRUCTIVE_INTEGRATION_TESTS") != "1" {
		requireIntegrationEnv(t, "治理并发测试需要独立的 TEST_DATABASE_DSN 和 ALLOW_DESTRUCTIVE_INTEGRATION_TESTS=1")
	}
	db := prepareGovernanceDB(t, openIsolatedPostgres(t, dsn))
	exerciseTeacherMergeWithUniqueIndex(t, db)
	exerciseCourseRenameConflict(t, db)
	exerciseMergeConcurrency(t, db)
}

func openIsolatedPostgres(t *testing.T, dsn string) *gorm.DB {
	t.Helper()
	// 并发连接共享本轮独立 schema，固定账号与幂等键不会污染其他轮次。
	cfg, err := pgx.ParseConfig(dsn)
	require.NoError(t, err)
	schema := "isolated_" + strings.ReplaceAll(uuid.NewString(), "-", "")
	cfg.RuntimeParams["search_path"] = schema
	sqlDB := stdlib.OpenDB(*cfg)
	t.Cleanup(func() { _ = sqlDB.Close() })
	db, err := gorm.Open(postgres.New(postgres.Config{Conn: sqlDB}), &gorm.Config{})
	require.NoError(t, err)
	var dbName string
	require.NoError(t, db.Raw("SELECT current_database()").Scan(&dbName).Error)
	require.True(t, strings.HasSuffix(strings.ToLower(dbName), "_test"), "独立集成测试需要 *_test 数据库")
	require.NoError(t, db.Exec("CREATE SCHEMA "+schema).Error)
	t.Cleanup(func() { require.NoError(t, db.Exec("DROP SCHEMA "+schema+" CASCADE").Error) })
	return db
}
