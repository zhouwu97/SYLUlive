package main

import (
	"context"
	"errors"
	"net/http"
	"time"
)

type gracefulHTTPServer interface {
	ListenAndServe() error
	Shutdown(context.Context) error
}

func serveUntilShutdown(ctx context.Context, server gracefulHTTPServer, shutdownTimeout time.Duration) error {
	serveErr := make(chan error, 1)
	go func() { serveErr <- server.ListenAndServe() }()
	select {
	case err := <-serveErr:
		if errors.Is(err, http.ErrServerClosed) {
			return nil
		}
		return err
	case <-ctx.Done():
	}

	shutdownCtx, cancel := context.WithTimeout(context.Background(), shutdownTimeout)
	defer cancel()
	shutdownErr := server.Shutdown(shutdownCtx)
	select {
	case err := <-serveErr:
		if shutdownErr != nil {
			return shutdownErr
		}
		if err != nil && !errors.Is(err, http.ErrServerClosed) {
			return err
		}
		return nil
	case <-shutdownCtx.Done():
		if shutdownErr != nil {
			return shutdownErr
		}
		return shutdownCtx.Err()
	}
}

// 进程从收到停止信号开始计时，涵盖 HTTP 排空、后台任务和 run 的所有延迟清理。
// 超时由 main 返回非零退出码，避免在仍有任务使用连接时强行关闭连接池。
func runWithShutdownBudget(ctx context.Context, timeout time.Duration, run func() error) error {
	done := make(chan error, 1)
	go func() { done <- run() }()
	select {
	case err := <-done:
		return err
	case <-ctx.Done():
	}
	select {
	case err := <-done:
		return err
	case <-time.After(timeout):
		return context.DeadlineExceeded
	}
}
