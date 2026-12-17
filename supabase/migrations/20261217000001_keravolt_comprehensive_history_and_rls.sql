-- Keravolt comprehensive historical retention, household RLS, non-destructive daily rollup,
-- midnight/ToD boundary trapezoidal integration, 60-day calendar markers, 12-metric chart buckets,
-- and system reliability analytics.
-- Note: Split cleanly on remote Supabase as:
--   1. keravolt_daily_rls_and_security_hardening
--   2. keravolt_non_destructive_rollup_and_analytics
--   3. keravolt_calendar_buckets_v2_and_reliability

ALTER TABLE public.telemetry_daily
  ADD COLUMN IF NOT EXISTS sample_count integer,
  ADD COLUMN IF NOT EXISTS covered_seconds double precision,
  ADD COLUMN IF NOT EXISTS missing_seconds double precision,
  ADD COLUMN IF NOT EXISTS coverage_pct double precision,
  ADD COLUMN IF NOT EXISTS solar_kwh double precision,
  ADD COLUMN IF NOT EXISTS ac_total_kwh double precision,
  ADD COLUMN IF NOT EXISTS kseb_grid_kwh double precision,
  ADD COLUMN IF NOT EXISTS inverter_ac_kwh double precision,
  ADD COLUMN IF NOT EXISTS ac_nl_kwh double precision,
  ADD COLUMN IF NOT EXISTS ac_op_kwh double precision,
  ADD COLUMN IF NOT EXISTS ac_pk_kwh double precision,
  ADD COLUMN IF NOT EXISTS kseb_nl_kwh double precision,
  ADD COLUMN IF NOT EXISTS kseb_op_kwh double precision,
  ADD COLUMN IF NOT EXISTS kseb_pk_kwh double precision,
  ADD COLUMN IF NOT EXISTS grid_power_factor_avg double precision,
  ADD COLUMN IF NOT EXISTS chip_temp_avg_c double precision,
  ADD COLUMN IF NOT EXISTS chip_temp_peak_c double precision,
  ADD COLUMN IF NOT EXISTS min_free_heap integer,
  ADD COLUMN IF NOT EXISTS gap_count integer,
  ADD COLUMN IF NOT EXISTS max_outage_seconds double precision,
  ADD COLUMN IF NOT EXISTS reboot_count integer,
  ADD COLUMN IF NOT EXISTS source_kind text DEFAULT 'legacy_summary';

UPDATE public.telemetry_daily
SET source_kind = 'legacy_summary'
WHERE sample_count IS NULL AND (source_kind IS NULL OR source_kind = '');

ALTER TABLE public.telemetry_daily ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Household owner reads daily telemetry" ON public.telemetry_daily;
CREATE POLICY "Household owner reads daily telemetry"
  ON public.telemetry_daily
  FOR SELECT
  TO authenticated
  USING ((SELECT auth.uid()) = '8d27dbab-a1b6-4299-80be-f09b9c311bbd'::uuid);

ALTER VIEW public.daily_energy_summary SET (security_invoker = true);
REVOKE SELECT ON public.daily_energy_summary FROM anon;
REVOKE SELECT ON public.telemetry_daily FROM anon;
REVOKE SELECT ON public.device_mqtt_credentials FROM anon;

ALTER FUNCTION public.handle_new_user() SET search_path = public, pg_temp;
REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;

ALTER FUNCTION public.get_analytics_summary(text, timestamp with time zone) SET search_path = public, pg_temp;
