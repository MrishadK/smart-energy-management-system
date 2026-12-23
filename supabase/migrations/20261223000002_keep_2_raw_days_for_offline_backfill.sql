-- Migration: 20261223000002_keep_2_raw_days_for_offline_backfill
-- Purpose: Keep 2 IST days raw (today + yesterday) before archiving and purging,
-- so ESP32 LittleFS offline telemetry uploaded after midnight can never cause
-- a completed day's telemetry_daily summary to be overwritten by a partial batch.

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobid = 1) THEN
    PERFORM cron.alter_job(
      job_id := 1,
      schedule := '35 18 * * *',
      command := 'SELECT public.archive_and_prune_telemetry(2);',
      active := true
    );
  ELSE
    PERFORM cron.schedule(
      'aggregate-daily-telemetry',
      '35 18 * * *',
      'SELECT public.archive_and_prune_telemetry(2);'
    );
  END IF;
END $$;
