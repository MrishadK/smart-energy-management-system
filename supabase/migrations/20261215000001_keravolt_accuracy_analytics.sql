-- Keravolt Performance, Accuracy & Security Upgrade Migration
-- Safe, additive, non-destructive: preserves all existing telemetry_data and device_config rows.
-- Review before applying to production.

-- 1. Composite covering index for fast device + timestamp range scans
CREATE INDEX IF NOT EXISTS idx_telemetry_device_created_at_cover
  ON public.telemetry_data (device_id, created_at DESC)
  INCLUDE (
    solar_voltage,
    solar_current,
    solar_power,
    battery_voltage,
    grid_voltage,
    grid_current,
    grid_power,
    grid_frequency
  );

-- 2. Additive relay lifecycle & telemetry columns (backward-compatible with ESP32 v2/v5)
ALTER TABLE public.device_config
  ADD COLUMN IF NOT EXISTS control_mode text DEFAULT 'manual',
  ADD COLUMN IF NOT EXISTS control_revision timestamptz,
  ADD COLUMN IF NOT EXISTS ack_revision timestamptz,
  ADD COLUMN IF NOT EXISTS ack_status text,
  ADD COLUMN IF NOT EXISTS ack_at timestamptz;

ALTER TABLE public.telemetry_data
  ADD COLUMN IF NOT EXISTS grid_energy double precision,
  ADD COLUMN IF NOT EXISTS grid_power_factor double precision,
  ADD COLUMN IF NOT EXISTS grid_available boolean,
  ADD COLUMN IF NOT EXISTS relay_status boolean,
  ADD COLUMN IF NOT EXISTS auto_mode boolean,
  ADD COLUMN IF NOT EXISTS auto_ready boolean,
  ADD COLUMN IF NOT EXISTS uptime_s bigint,
  ADD COLUMN IF NOT EXISTS free_heap integer,
  ADD COLUMN IF NOT EXISTS firmware_version text;

-- 3. Per-device MQTT credential metadata table (never store plaintext shared admin secrets in Flutter)
CREATE TABLE IF NOT EXISTS public.device_mqtt_credentials (
  device_id text PRIMARY KEY REFERENCES public.device_config(device_id) ON DELETE CASCADE,
  owner_id uuid REFERENCES auth.users(id) NOT NULL,
  broker_host text NOT NULL,
  broker_port integer NOT NULL DEFAULT 8883,
  mqtt_username text NOT NULL,
  allowed_topic_prefix text NOT NULL DEFAULT 'keravolt/',
  updated_at timestamptz NOT NULL DEFAULT timezone('utc', now())
);

ALTER TABLE public.device_mqtt_credentials ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'device_mqtt_credentials'
      AND policyname = 'Owners can read their device mqtt metadata'
  ) THEN
    CREATE POLICY "Owners can read their device mqtt metadata"
      ON public.device_mqtt_credentials
      FOR SELECT
      TO authenticated
      USING ((SELECT auth.uid()) = owner_id);
  END IF;
END $$;

-- 4. Server-side timestamp trapezoidal energy analytics (SECURITY INVOKER preserves RLS)
CREATE OR REPLACE FUNCTION public.get_energy_analytics(
  p_device_id text,
  p_from timestamptz,
  p_to timestamptz DEFAULT timezone('utc', now()),
  p_kseb_threshold double precision DEFAULT 230.0,
  p_max_gap_seconds integer DEFAULT 30
)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
WITH dedup AS (
  SELECT DISTINCT ON (created_at)
    created_at,
    GREATEST(COALESCE(ABS(solar_power), 0), 0) AS s_w,
    GREATEST(COALESCE(solar_voltage, 0), 0) AS s_v,
    COALESCE(ABS(solar_current), 0) AS s_i,
    CASE
      WHEN battery_voltage IS NOT NULL AND battery_voltage > 0.5 THEN battery_voltage
      ELSE NULL
    END AS b_v,
    CASE
      WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0
      THEN GREATEST(COALESCE(ABS(grid_power), 0), 0)
      ELSE 0
    END AS ac_w,
    CASE
      WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) >= p_kseb_threshold
      THEN GREATEST(COALESCE(ABS(grid_power), 0), 0)
      ELSE 0
    END AS kseb_w,
    CASE
      WHEN COALESCE(grid_available, TRUE)
       AND COALESCE(grid_voltage, 0) > 5.0
       AND COALESCE(grid_voltage, 0) < p_kseb_threshold
      THEN GREATEST(COALESCE(ABS(grid_power), 0), 0)
      ELSE 0
    END AS inv_w,
    CASE
      WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0
      THEN grid_voltage
      ELSE NULL
    END AS ac_v,
    (solar_voltage IS NOT NULL AND (solar_power IS NOT NULL OR solar_current IS NOT NULL)) AS s_valid,
    (grid_voltage IS NOT NULL OR grid_power IS NOT NULL) AS ac_valid
  FROM public.telemetry_data
  WHERE device_id = p_device_id
    AND created_at >= p_from
    AND created_at <= p_to
  ORDER BY created_at ASC, id DESC
),
stepped AS (
  SELECT
    created_at,
    LAG(created_at) OVER (ORDER BY created_at) AS prev_at,
    EXTRACT(EPOCH FROM (created_at - LAG(created_at) OVER (ORDER BY created_at))) AS dt_s,
    s_w,
    LAG(s_w) OVER (ORDER BY created_at) AS prev_s_w,
    s_v,
    LAG(s_v) OVER (ORDER BY created_at) AS prev_s_v,
    s_i,
    LAG(s_i) OVER (ORDER BY created_at) AS prev_s_i,
    b_v,
    ac_w,
    LAG(ac_w) OVER (ORDER BY created_at) AS prev_ac_w,
    kseb_w,
    LAG(kseb_w) OVER (ORDER BY created_at) AS prev_kseb_w,
    inv_w,
    LAG(inv_w) OVER (ORDER BY created_at) AS prev_inv_w,
    ac_v,
    s_valid,
    LAG(s_valid) OVER (ORDER BY created_at) AS prev_s_valid,
    ac_valid,
    LAG(ac_valid) OVER (ORDER BY created_at) AS prev_ac_valid
  FROM dedup
),
agg AS (
  SELECT
    COUNT(*)::bigint AS total_readings,
    MAX(created_at) AS last_reading_at,
    MIN(created_at) AS first_reading_at,
    COALESCE(MAX(s_w) FILTER (WHERE s_valid), 0)::double precision AS peak_solar_w,
    COALESCE(MAX(kseb_w) FILTER (WHERE ac_valid), 0)::double precision AS peak_kseb_w,
    COALESCE(MAX(inv_w) FILTER (WHERE ac_valid), 0)::double precision AS peak_inverter_w,
    COALESCE(MAX(ac_w) FILTER (WHERE ac_valid), 0)::double precision AS peak_ac_w,
    AVG(b_v)::double precision AS avg_battery_v,
    AVG(ac_v)::double precision AS avg_ac_v,
    COALESCE(SUM(
      CASE
        WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND s_valid AND prev_s_valid
        THEN ((prev_s_w + s_w) * 0.5) * dt_s / 3600000.0
        ELSE 0
      END
    ), 0)::double precision AS solar_kwh,
    COALESCE(SUM(
      CASE
        WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid
        THEN ((prev_ac_w + ac_w) * 0.5) * dt_s / 3600000.0
        ELSE 0
      END
    ), 0)::double precision AS ac_total_kwh,
    COALESCE(SUM(
      CASE
        WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid
        THEN ((prev_kseb_w + kseb_w) * 0.5) * dt_s / 3600000.0
        ELSE 0
      END
    ), 0)::double precision AS kseb_grid_kwh,
    COALESCE(SUM(
      CASE
        WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid
        THEN ((prev_inv_w + inv_w) * 0.5) * dt_s / 3600000.0
        ELSE 0
      END
    ), 0)::double precision AS inverter_ac_kwh,
    COALESCE(SUM(
      CASE
        WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND s_valid AND prev_s_valid
         AND (s_v > 5.0 OR s_i > 0.05) AND (prev_s_v > 5.0 OR prev_s_i > 0.05)
        THEN dt_s
        WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND s_valid AND prev_s_valid
         AND ((s_v > 5.0 OR s_i > 0.05) OR (prev_s_v > 5.0 OR prev_s_i > 0.05))
        THEN dt_s * 0.5
        ELSE 0
      END
    ), 0)::double precision / 3600.0 AS solar_uptime_hours,
    COALESCE(SUM(
      CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds THEN dt_s ELSE 0 END
    ), 0)::double precision AS covered_seconds,
    COUNT(*) FILTER (WHERE dt_s > p_max_gap_seconds)::bigint AS gap_count
  FROM stepped
)
SELECT jsonb_build_object(
  'total_readings', total_readings,
  'first_reading_at', first_reading_at,
  'last_reading_at', last_reading_at,
  'solar_kwh', solar_kwh,
  'ac_total_kwh', ac_total_kwh,
  'kseb_grid_kwh', kseb_grid_kwh,
  'inverter_ac_kwh', inverter_ac_kwh,
  'solar_uptime_hours', solar_uptime_hours,
  'peak_solar_w', peak_solar_w,
  'avg_solar_w', CASE WHEN covered_seconds > 0 THEN (solar_kwh * 3600000.0) / covered_seconds ELSE 0 END,
  'peak_kseb_w', peak_kseb_w,
  'peak_inverter_w', peak_inverter_w,
  'peak_ac_w', peak_ac_w,
  'avg_battery_v', avg_battery_v,
  'avg_ac_v', avg_ac_v,
  'covered_seconds', covered_seconds,
  'missing_seconds', GREATEST(0, EXTRACT(EPOCH FROM (p_to - p_from)) - covered_seconds),
  'coverage_pct', CASE
    WHEN EXTRACT(EPOCH FROM (p_to - p_from)) > 0
    THEN LEAST(100.0, GREATEST(0.0, (covered_seconds / EXTRACT(EPOCH FROM (p_to - p_from))) * 100.0))
    ELSE 0.0
  END,
  'gap_count', gap_count
)
FROM agg;
$$;

GRANT EXECUTE ON FUNCTION public.get_energy_analytics(text, timestamptz, timestamptz, double precision, integer) TO authenticated;

-- 5. Server-side time-bucketed telemetry for charts (preserves min/max spikes + energy)
CREATE OR REPLACE FUNCTION public.get_telemetry_buckets(
  p_device_id text,
  p_from timestamptz,
  p_to timestamptz DEFAULT timezone('utc', now()),
  p_bucket_seconds integer DEFAULT 60,
  p_kseb_threshold double precision DEFAULT 230.0,
  p_max_gap_seconds integer DEFAULT 30
)
RETURNS TABLE (
  bucket_start timestamptz,
  solar_avg_w double precision,
  solar_min_w double precision,
  solar_max_w double precision,
  solar_kwh double precision,
  ac_avg_w double precision,
  ac_min_w double precision,
  ac_max_w double precision,
  ac_kwh double precision,
  kseb_avg_w double precision,
  kseb_kwh double precision,
  inverter_kwh double precision,
  battery_avg_v double precision,
  battery_min_v double precision,
  battery_max_v double precision,
  grid_avg_v double precision,
  grid_avg_hz double precision,
  sample_count bigint
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
WITH dedup AS (
  SELECT DISTINCT ON (created_at)
    created_at,
    GREATEST(COALESCE(ABS(solar_power), 0), 0) AS s_w,
    CASE WHEN battery_voltage IS NOT NULL AND battery_voltage > 0.5 THEN battery_voltage ELSE NULL END AS b_v,
    CASE WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0 THEN GREATEST(COALESCE(ABS(grid_power), 0), 0) ELSE 0 END AS ac_w,
    CASE WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) >= p_kseb_threshold THEN GREATEST(COALESCE(ABS(grid_power), 0), 0) ELSE 0 END AS kseb_w,
    CASE WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0 AND COALESCE(grid_voltage, 0) < p_kseb_threshold THEN GREATEST(COALESCE(ABS(grid_power), 0), 0) ELSE 0 END AS inv_w,
    CASE WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0 THEN grid_voltage ELSE 0 END AS ac_v,
    CASE WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0 THEN COALESCE(grid_frequency, 0) ELSE 0 END AS ac_hz
  FROM public.telemetry_data
  WHERE device_id = p_device_id
    AND created_at >= p_from
    AND created_at <= p_to
  ORDER BY created_at ASC, id DESC
),
stepped AS (
  SELECT
    to_timestamp(floor(extract(epoch from created_at) / GREATEST(1, p_bucket_seconds)) * GREATEST(1, p_bucket_seconds)) AT TIME ZONE 'UTC' AS bucket_ts,
    EXTRACT(EPOCH FROM (created_at - LAG(created_at) OVER (ORDER BY created_at))) AS dt_s,
    s_w,
    LAG(s_w) OVER (ORDER BY created_at) AS prev_s_w,
    ac_w,
    LAG(ac_w) OVER (ORDER BY created_at) AS prev_ac_w,
    kseb_w,
    LAG(kseb_w) OVER (ORDER BY created_at) AS prev_kseb_w,
    inv_w,
    LAG(inv_w) OVER (ORDER BY created_at) AS prev_inv_w,
    b_v,
    ac_v,
    ac_hz
  FROM dedup
)
SELECT
  bucket_ts::timestamptz AS bucket_start,
  AVG(s_w)::double precision AS solar_avg_w,
  MIN(s_w)::double precision AS solar_min_w,
  MAX(s_w)::double precision AS solar_max_w,
  COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds THEN ((prev_s_w + s_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS solar_kwh,
  AVG(ac_w)::double precision AS ac_avg_w,
  MIN(ac_w)::double precision AS ac_min_w,
  MAX(ac_w)::double precision AS ac_max_w,
  COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds THEN ((prev_ac_w + ac_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS ac_kwh,
  AVG(kseb_w)::double precision AS kseb_avg_w,
  COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds THEN ((prev_kseb_w + kseb_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS kseb_kwh,
  COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds THEN ((prev_inv_w + inv_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS inverter_kwh,
  AVG(b_v)::double precision AS battery_avg_v,
  MIN(b_v)::double precision AS battery_min_v,
  MAX(b_v)::double precision AS battery_max_v,
  AVG(ac_v)::double precision AS grid_avg_v,
  AVG(ac_hz)::double precision AS grid_avg_hz,
  COUNT(*)::bigint AS sample_count
FROM stepped
GROUP BY bucket_ts
ORDER BY bucket_ts ASC;
$$;

GRANT EXECUTE ON FUNCTION public.get_telemetry_buckets(text, timestamptz, timestamptz, integer, double precision, integer) TO authenticated;

-- 6. Daily summary view using security_invoker = true (enforces caller RLS)
CREATE OR REPLACE VIEW public.daily_energy_summary
WITH (security_invoker = true) AS
SELECT
  device_id,
  date_trunc('day', created_at) AS utc_day,
  COUNT(*) AS sample_count,
  AVG(solar_power) AS avg_solar_w,
  MAX(solar_power) AS peak_solar_w,
  AVG(battery_voltage) AS avg_battery_v,
  MIN(battery_voltage) AS min_battery_v,
  MAX(battery_voltage) AS max_battery_v,
  AVG(grid_power) AS avg_ac_w,
  MAX(grid_power) AS peak_ac_w
FROM public.telemetry_data
GROUP BY device_id, date_trunc('day', created_at);
