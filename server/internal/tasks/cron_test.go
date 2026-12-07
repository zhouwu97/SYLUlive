package tasks

import (
	"context"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/glebarez/sqlite"
	"gorm.io/gorm"

	"shenliyuan/internal/models"
	"shenliyuan/internal/services"
)

type examPaperStorageJobProcessorStub struct {
	called chan int
}

func (s *examPaperStorageJobProcessorStub) ProcessDue(_ context.Context, limit int) (services.ExamPaperStorageJobProcessReport, error) {
	s.called <- limit
	return services.ExamPaperStorageJobProcessReport{Processed: 2, Completed: 2}, nil
}

type examPaperStorageMaintenanceStub struct {
	called chan context.Context
}

type eduCredentialCleanupJobProcessorStub struct {
	called chan int
}

func (s *eduCredentialCleanupJobProcessorStub) ProcessDue(_ context.Context, limit int) (services.EduCredentialCleanupJobProcessReport, error) {
	s.called <- limit
	return services.EduCredentialCleanupJobProcessReport{Processed: 1, Completed: 1}, nil
}

type eduBindingRecoveryProcessorStub struct {
	called chan int
}

func (s *eduBindingRecoveryProcessorStub) ProcessDue(_ context.Context, limit int) (services.EduBindingRecoveryReport, error) {
	s.called <- limit
	return services.EduBindingRecoveryReport{Processed: 1, Completed: 1}, nil
}

func (s *examPaperStorageMaintenanceStub) Run(ctx context.Context) (services.ExamPaperStorageMaintenanceReport, error) {
	s.called <- ctx
	return services.ExamPaperStorageMaintenanceReport{Referenced: 3}, nil
}

func TestStartExamPaperStorageCronRunsJobsAndMaintenanceImmediately(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	jobs := &examPaperStorageJobProcessorStub{called: make(chan int, 1)}
	maintenance := &examPaperStorageMaintenanceStub{called: make(chan context.Context, 1)}

	cron := StartExamPaperStorageCron(ctx, jobs, maintenance)

	select {
	case limit := <-jobs.called:
		if limit != 50 {
			t.Fatalf("后台任务批量大小错误: %d", limit)
		}
	case <-time.After(time.Second):
		t.Fatal("后台任务未在启动后立即消费 outbox")
	}
	select {
	case maintenanceCtx := <-maintenance.called:
		deadline, ok := maintenanceCtx.Deadline()
		if !ok {
			t.Fatal("完整性维护每轮必须设置截止时间")
		}
		remaining := time.Until(deadline)
		if remaining <= 29*time.Minute || remaining > examPaperStorageMaintenanceTimeout {
			t.Fatalf("完整性维护截止时间错误: %v", remaining)
		}
		select {
		case <-maintenanceCtx.Done():
		case <-time.After(time.Second):
			t.Fatal("维护返回后应释放子 context")
		}
	case <-time.After(time.Second):
		t.Fatal("后台任务未在启动后立即执行完整性维护")
	}
	cancel()
	done := make(chan struct{})
	go func() {
		cron.Wait()
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("取消后存储后台任务未退出")
	}
	if len(jobs.called) != 0 || len(maintenance.called) != 0 {
		t.Fatal("取消后存储后台任务发生重入")
	}
}

func TestStartEduCredentialCleanupCronRunsJobsImmediately(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	jobs := &eduCredentialCleanupJobProcessorStub{called: make(chan int, 1)}
	cron := StartEduCredentialCleanupCron(ctx, jobs)

	select {
	case limit := <-jobs.called:
		if limit != 50 {
			t.Fatalf("后台任务批量大小错误: %d", limit)
		}
	case <-time.After(time.Second):
		t.Fatal("后台任务未在启动后立即消费教务凭证清理任务")
	}
	cancel()
	done := make(chan struct{})
	go func() {
		cron.Wait()
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("取消后教务凭证清理任务未退出")
	}
}

func TestStartEduBindingRecoveryCronRunsJobsImmediately(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	recovery := &eduBindingRecoveryProcessorStub{called: make(chan int, 1)}
	cron := StartEduBindingRecoveryCron(ctx, recovery)

	select {
	case limit := <-recovery.called:
		if limit != 50 {
			t.Fatalf("后台恢复批量大小错误: %d", limit)
		}
	case <-time.After(time.Second):
		t.Fatal("后台恢复任务未在启动后立即执行")
	}
	cancel()
	done := make(chan struct{})
	go func() {
		cron.Wait()
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("取消后教务绑定恢复任务未退出")
	}
}

func newLotteryTaskTestDB(t *testing.T) *gorm.DB {
	t.Helper()
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	if err != nil {
		t.Fatalf("open database: %v", err)
	}
	if err := db.AutoMigrate(
		&models.User{},
		&models.LotteryEvent{},
		&models.LotteryParticipant{},
		&models.LotteryWinner{},
		&models.Announcement{},
		&models.Notification{},
	); err != nil {
		t.Fatalf("migrate database: %v", err)
	}
	return db
}

func TestExecuteDrawCreatesAnnouncementWhenSystemUserDoesNotExist(t *testing.T) {
	db := newLotteryTaskTestDB(t)

	user := models.User{
		StudentID:    "winner-001",
		PasswordHash: "test",
		Nickname:     "中奖同学",
		Exp:          10,
	}
	if err := db.Create(&user).Error; err != nil {
		t.Fatalf("create user: %v", err)
	}

	event := models.LotteryEvent{
		Title:       "补偿抽奖",
		Description: "图片事故补偿",
		PrizeName:   "奶茶券",
		DrawTime:    time.Now().Add(-time.Minute),
		Status:      0,
	}
	if err := db.Create(&event).Error; err != nil {
		t.Fatalf("create event: %v", err)
	}

	participant := models.LotteryParticipant{
		LotteryID: event.ID,
		UserID:    user.ID,
		Weight:    1,
	}
	if err := db.Create(&participant).Error; err != nil {
		t.Fatalf("create participant: %v", err)
	}

	if err := ExecuteDraw(db, event.ID); err != nil {
		t.Fatalf("execute draw: %v", err)
	}

	var updated models.LotteryEvent
	if err := db.First(&updated, event.ID).Error; err != nil {
		t.Fatalf("load event: %v", err)
	}
	if updated.Status != 1 {
		t.Fatalf("expected event drawn, got status %d", updated.Status)
	}
	if updated.WinnerID == nil || *updated.WinnerID != user.ID {
		t.Fatalf("expected winner %d, got %v", user.ID, updated.WinnerID)
	}

	var announcement models.Announcement
	if err := db.First(&announcement).Error; err != nil {
		t.Fatalf("load announcement: %v", err)
	}
	if !strings.Contains(announcement.Title, event.Title) {
		t.Fatalf("announcement title %q does not mention event %q", announcement.Title, event.Title)
	}
	if !strings.Contains(announcement.Content, user.Nickname) {
		t.Fatalf("announcement content %q does not mention winner %q", announcement.Content, user.Nickname)
	}
	if !announcement.IsPinned {
		t.Fatal("lottery result announcement should be pinned so it is visible in active announcements")
	}

	var systemUser models.User
	if err := db.Where("student_id = ?", "system_auto").First(&systemUser).Error; err != nil {
		t.Fatalf("load system user: %v", err)
	}
	if systemUser.PasswordHash == "" {
		t.Fatal("system user should have a password hash placeholder")
	}
}

func TestExecuteDrawRejectsFutureDeadline(t *testing.T) {
	for _, mode := range []string{models.LotteryDrawModeAuto, models.LotteryDrawModeManual} {
		t.Run(mode, func(t *testing.T) {
			db := newLotteryTaskTestDB(t)
			event := models.LotteryEvent{Title: "未来活动", PrizeName: "合成奖品", DrawTime: time.Now().Add(time.Hour)}
			if err := db.Create(&event).Error; err != nil {
				t.Fatal(err)
			}
			if err := ExecuteDrawWithMode(db, event.ID, mode); err == nil {
				t.Fatal("未来活动不应开奖")
			}
			var saved models.LotteryEvent
			if err := db.First(&saved, event.ID).Error; err != nil {
				t.Fatal(err)
			}
			if saved.Status != models.LotteryStatusOngoing || saved.DrawnAt != nil || saved.WinnerID != nil {
				t.Fatalf("未来活动被修改：%+v", saved)
			}
			var count int64
			if err := db.Model(&models.Announcement{}).Count(&count).Error; err != nil {
				t.Fatal(err)
			}
			if count != 0 {
				t.Fatalf("未来活动创建了%d条公告", count)
			}
		})
	}
}

func TestCheckAndDrawLotteriesPublishesAnnouncementForDueEvent(t *testing.T) {
	db := newLotteryTaskTestDB(t)

	user := models.User{
		StudentID:    "due-winner-001",
		PasswordHash: "test",
		Nickname:     "到点中奖者",
	}
	if err := db.Create(&user).Error; err != nil {
		t.Fatalf("create user: %v", err)
	}

	event := models.LotteryEvent{
		Title:       "到点开奖活动",
		Description: "测试自动开奖",
		PrizeName:   "补偿奖品",
		DrawTime:    time.Now().Add(-time.Second),
		Status:      0,
	}
	if err := db.Create(&event).Error; err != nil {
		t.Fatalf("create event: %v", err)
	}
	if err := db.Create(&models.LotteryParticipant{
		LotteryID: event.ID,
		UserID:    user.ID,
		Weight:    1,
	}).Error; err != nil {
		t.Fatalf("create participant: %v", err)
	}

	checkAndDrawLotteries(db)

	var updated models.LotteryEvent
	if err := db.First(&updated, event.ID).Error; err != nil {
		t.Fatalf("load event: %v", err)
	}
	if updated.Status != 1 {
		t.Fatalf("expected due event drawn, got status %d", updated.Status)
	}

	var announcement models.Announcement
	if err := db.First(&announcement).Error; err != nil {
		t.Fatalf("load announcement: %v", err)
	}
	if !announcement.IsPinned {
		t.Fatal("expected automatic draw to publish a pinned announcement")
	}
}

func TestExecuteDrawSupportsMultipleWinnersWithoutReplacement(t *testing.T) {
	cases := []struct {
		name             string
		winnerCount      int
		participantCount int
		wantWinners      int
	}{
		{name: "two_winners_from_four", winnerCount: 2, participantCount: 4, wantWinners: 2},
		{name: "fewer_participants_than_slots", winnerCount: 5, participantCount: 3, wantWinners: 3},
		{name: "max_ten_winners", winnerCount: 10, participantCount: 12, wantWinners: 10},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			db := newLotteryTaskTestDB(t)
			users := make([]models.User, tc.participantCount)
			nickByID := make(map[uint]string, tc.participantCount)
			for i := 0; i < tc.participantCount; i++ {
				users[i] = models.User{
					StudentID:    fmt.Sprintf("multi-%s-%d", tc.name, i),
					PasswordHash: "test",
					Nickname:     fmt.Sprintf("同学%d", i+1),
					Exp:          (i + 1) * 50,
				}
				if err := db.Create(&users[i]).Error; err != nil {
					t.Fatalf("create user %d: %v", i, err)
				}
				nickByID[users[i].ID] = users[i].Nickname
			}

			event := models.LotteryEvent{
				Title:       "多人抽奖-" + tc.name,
				PrizeName:   "奶茶券",
				WinnerCount: tc.winnerCount,
				DrawTime:    time.Now().Add(-time.Minute),
				Status:      models.LotteryStatusOngoing,
			}
			if err := db.Create(&event).Error; err != nil {
				t.Fatalf("create event: %v", err)
			}
			for _, u := range users {
				if err := db.Create(&models.LotteryParticipant{
					LotteryID: event.ID,
					UserID:    u.ID,
					Weight:    1,
				}).Error; err != nil {
					t.Fatalf("create participant: %v", err)
				}
			}

			if err := ExecuteDraw(db, event.ID); err != nil {
				t.Fatalf("execute draw: %v", err)
			}

			var updated models.LotteryEvent
			if err := db.First(&updated, event.ID).Error; err != nil {
				t.Fatalf("load event: %v", err)
			}
			if updated.Status != models.LotteryStatusDrawn {
				t.Fatalf("expected drawn status, got %d", updated.Status)
			}

			var winners []models.LotteryWinner
			if err := db.Where("lottery_id = ?", event.ID).Order("rank ASC").Find(&winners).Error; err != nil {
				t.Fatalf("load winners: %v", err)
			}
			if len(winners) != tc.wantWinners {
				t.Fatalf("expected %d winners, got %d", tc.wantWinners, len(winners))
			}
			if updated.WinnerID == nil || *updated.WinnerID != winners[0].UserID {
				t.Fatalf("expected legacy winner_id to match first winner %d, got %v", winners[0].UserID, updated.WinnerID)
			}

			seen := make(map[uint]bool, len(winners))
			var announcement models.Announcement
			if err := db.First(&announcement).Error; err != nil {
				t.Fatalf("load announcement: %v", err)
			}
			for i, w := range winners {
				if seen[w.UserID] {
					t.Fatalf("duplicate winner user_id=%d", w.UserID)
				}
				seen[w.UserID] = true
				if w.Rank != i+1 {
					t.Fatalf("expected rank %d, got %d", i+1, w.Rank)
				}
				if !strings.Contains(announcement.Content, nickByID[w.UserID]) {
					t.Fatalf("announcement %q missing winner %q", announcement.Content, nickByID[w.UserID])
				}
			}

			var notifCount int64
			if err := db.Model(&models.Notification{}).Where("related_id = ? AND type = ?", event.ID, models.NotificationTypeLotteryWon).Count(&notifCount).Error; err != nil {
				t.Fatalf("count notifications: %v", err)
			}
			if int(notifCount) != tc.wantWinners {
				t.Fatalf("expected %d winner notifications, got %d", tc.wantWinners, notifCount)
			}
		})
	}
}
