BEGIN;

ALTER TABLE ai_quota_entries
    ADD COLUMN IF NOT EXISTS device_task_id VARCHAR(36);

-- 端侧调用只有计量 ID，没有 ai_runs 正文记录。旧会话删除仍由 handler 显式删除用量。
ALTER TABLE ai_usage_records
    DROP CONSTRAINT IF EXISTS ai_usage_records_run_id_fkey;

COMMIT;
