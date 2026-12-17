-- Local archive of migrations 3 & 4 applied on Supabase project bhnvknbfimtalosfczcf
-- (keravolt_calendar_buckets_v2_and_reliability + keravolt_fix_reboot_out_of_order_detection)
-- Provides SECURITY INVOKER RPCs for 60-day IST calendar summaries,
-- 12-metric min/max/avg telemetry buckets (NULL gap preservation),
-- and system reliability outage/reboot attribution.

CREATE OR REPLACE FUNCTION public.get_historical_calendar_days(
  p_device_id text,
  p_from_date date,
  p_to_date date,
  p_tz text DEFAULT 'Asia/Kolkata'::text,
  p_max_gap_seconds integer DEFAULT 30
)
RETURNS TABLE(
  day_date date,
  has_raw_data boolean,
  has_daily_summary boolean,
  sample_count bigint,
  covered_seconds double precision,
  coverage_pct double precision,
  solar_kwh double precision,
  ac_total_kwh double precision,
  kseb_grid_kwh double precision,
  peak_solar_w double precision,
  peak_ac_w double precision,
  avg_solar_w double precision,
  avg_ac_w double precision,
  battery_min_v double precision,
  battery_max_v double precision,
  wifi_rssi_avg double precision,
  chip_temp_peak_c double precision,
  min_free_heap integer,
  data_status text
)
LANGUAGE sql
STABLE
SET search_path TO 'public', 'pg_temp'
AS $function$
WITH bounds AS (
  SELECT
    (p_from_date::timestamp AT TIME ZONE p_tz) AS from_ts,
    ((p_to_date + 1)::timestamp AT TIME ZONE p_tz) AS to_ts,
    (now() AT TIME ZONE p_tz)::date AS today_local
),
raw_rows AS (
  SELECT
    (t.created_at AT TIME ZONE p_tz)::date AS ist_day,
    t.created_at,
    GREATEST(COALESCE(ABS(t.solar_power), 0), 0)::double precision AS s_w,
    (t.solar_power IS NOT NULL) AS s_valid,
    CASE WHEN COALESCE(t.grid_available, TRUE) AND COALESCE(t.grid_voltage, 0) > 5.0 THEN GREATEST(COALESCE(ABS(t.grid_power), 0), 0)::double precision ELSE 0.0 END AS ac_w,
    CASE WHEN COALESCE(t.grid_available, TRUE) AND COALESCE(t.grid_voltage, 0) >= 230.0 THEN GREATEST(COALESCE(ABS(t.grid_power), 0), 0)::double precision ELSE 0.0 END AS kseb_w,
    (t.grid_voltage IS NOT NULL AND t.grid_power IS NOT NULL) AS ac_valid,
    CASE WHEN t.battery_voltage IS NOT NULL AND t.battery_voltage > 0.5 THEN t.battery_voltage::double precision ELSE NULL END AS b_v,
    t.wifi_rssi,
    CASE WHEN t.free_heap IS NOT NULL AND t.free_heap > 0 THEN t.free_heap ELSE NULL END AS f_heap,
    CASE WHEN (t.diagnostics->>'chip_temperature_peak_c') ~ '^-?[0-9]+(\.[0-9]+)?$' THEN (t.diagnostics->>'chip_temperature_peak_c')::double precision
         WHEN (t.diagnostics->>'chip_temperature_c') ~ '^-?[0-9]+(\.[0-9]+)?$' THEN (t.diagnostics->>'chip_temperature_c')::double precision
         ELSE NULL END AS chip_temp
  FROM public.telemetry_data t, bounds b
  WHERE t.device_id = p_device_id
    AND t.created_at >= b.from_ts
    AND t.created_at < b.to_ts
),
raw_stepped AS (
  SELECT
    *,
    LAG(created_at) OVER (PARTITION BY ist_day ORDER BY created_at) AS prev_at,
    EXTRACT(EPOCH FROM (created_at - LAG(created_at) OVER (PARTITION BY ist_day ORDER BY created_at)))::double precision AS dt_s,
    LAG(s_w) OVER (PARTITION BY ist_day ORDER BY created_at) AS prev_s_w,
    LAG(s_valid) OVER (PARTITION BY ist_day ORDER BY created_at) AS prev_s_valid,
    LAG(ac_w) OVER (PARTITION BY ist_day ORDER BY created_at) AS prev_ac_w,
    LAG(kseb_w) OVER (PARTITION BY ist_day ORDER BY created_at) AS prev_kseb_w,
    LAG(ac_valid) OVER (PARTITION BY ist_day ORDER BY created_at) AS prev_ac_valid
  FROM raw_rows
),
raw_days AS (
  SELECT
    ist_day AS day_date,
    COUNT(*)::bigint AS sample_count,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds THEN dt_s ELSE 0 END), 0)::double precision AS covered_seconds,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND s_valid AND prev_s_valid THEN ((prev_s_w + s_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS solar_kwh,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN ((prev_ac_w + ac_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS ac_total_kwh,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN ((prev_kseb_w + kseb_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS kseb_grid_kwh,
    COALESCE(MAX(s_w) FILTER (WHERE s_valid), 0)::double precision AS peak_solar_w,
    COALESCE(MAX(ac_w) FILTER (WHERE ac_valid), 0)::double precision AS peak_ac_w,
    MIN(b_v)::double precision AS battery_min_v,
    MAX(b_v)::double precision AS battery_max_v,
    AVG(wifi_rssi)::double precision AS wifi_rssi_avg,
    MAX(chip_temp)::double precision AS chip_temp_peak_c,
    MIN(f_heap)::integer AS min_free_heap
  FROM raw_stepped
  GROUP BY ist_day
),
daily_rows AS (
  SELECT *
  FROM public.telemetry_daily td
  WHERE td.device_id = p_device_id
    AND td.telemetry_date >= p_from_date
    AND td.telemetry_date <= p_to_date
),
combined AS (
  SELECT
    COALESCE(r.day_date, d.telemetry_date) AS day_date,
    (r.day_date IS NOT NULL AND COALESCE(r.sample_count, 0) > 0) AS has_raw_data,
    (d.telemetry_date IS NOT NULL) AS has_daily_summary,
    COALESCE(r.sample_count, d.sample_count::bigint, 0) AS sample_count,
    COALESCE(r.covered_seconds, d.covered_seconds, 0.0)::double precision AS covered_seconds,
    CASE
      WHEN COALESCE(r.day_date, d.telemetry_date) = b.today_local THEN
        LEAST(100.0, GREATEST(0.0,
          COALESCE(r.covered_seconds, d.covered_seconds, 0.0) /
          GREATEST(60.0, EXTRACT(EPOCH FROM (now() - (b.today_local::timestamp AT TIME ZONE p_tz)))) * 100.0
        ))
      WHEN r.covered_seconds IS NOT NULL THEN LEAST(100.0, GREATEST(0.0, r.covered_seconds / 86400.0 * 100.0))
      WHEN d.coverage_pct IS NOT NULL THEN d.coverage_pct
      ELSE 0.0
    END AS coverage_pct,
    COALESCE(r.solar_kwh, d.solar_kwh)::double precision AS solar_kwh,
    COALESCE(r.ac_total_kwh, d.ac_total_kwh)::double precision AS ac_total_kwh,
    COALESCE(r.kseb_grid_kwh, d.kseb_grid_kwh)::double precision AS kseb_grid_kwh,
    COALESCE(r.peak_solar_w, d.solar_power_max::double precision) AS peak_solar_w,
    COALESCE(r.peak_ac_w, d.grid_power_max::double precision) AS peak_ac_w,
    CASE
      WHEN r.covered_seconds IS NOT NULL AND r.covered_seconds > 0 THEN (r.solar_kwh * 3600000.0) / r.covered_seconds
      ELSE d.solar_power_avg::double precision
    END AS avg_solar_w,
    CASE
      WHEN r.covered_seconds IS NOT NULL AND r.covered_seconds > 0 THEN (r.ac_total_kwh * 3600000.0) / r.covered_seconds
      ELSE d.grid_power_avg::double precision
    END AS avg_ac_w,
    COALESCE(r.battery_min_v, d.battery_voltage_min::double precision) AS battery_min_v,
    COALESCE(r.battery_max_v, d.battery_voltage_max::double precision) AS battery_max_v,
    COALESCE(r.wifi_rssi_avg, d.wifi_rssi_avg::double precision) AS wifi_rssi_avg,
    COALESCE(r.chip_temp_peak_c, d.chip_temp_peak_c) AS chip_temp_peak_c,
    COALESCE(r.min_free_heap, d.min_free_heap) AS min_free_heap,
    r.day_date AS raw_present,
    r.covered_seconds AS raw_cov,
    d.telemetry_date AS daily_present
  FROM raw_days r
  FULL OUTER JOIN daily_rows d ON r.day_date = d.telemetry_date
  CROSS JOIN bounds b
)
SELECT
  day_date,
  has_raw_data,
  has_daily_summary,
  sample_count,
  covered_seconds,
  coverage_pct,
  solar_kwh,
  ac_total_kwh,
  kseb_grid_kwh,
  peak_solar_w,
  peak_ac_w,
  avg_solar_w,
  avg_ac_w,
  battery_min_v,
  battery_max_v,
  wifi_rssi_avg,
  chip_temp_peak_c,
  min_free_heap,
  CASE
    WHEN raw_present IS NOT NULL AND coverage_pct >= 80.0 THEN 'complete'
    WHEN raw_present IS NOT NULL AND COALESCE(raw_cov, 0) > 0 THEN 'partial'
    WHEN raw_present IS NOT NULL THEN 'sparse'
    WHEN daily_present IS NOT NULL THEN 'summary_only'
    ELSE 'unavailable'
  END AS data_status
FROM combined
ORDER BY day_date ASC;
$function$;

REVOKE ALL ON FUNCTION public.get_historical_calendar_days(text, date, date, text, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_historical_calendar_days(text, date, date, text, integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_telemetry_buckets_v2(
  p_device_id text,
  p_from timestamp with time zone,
  p_to timestamp with time zone DEFAULT timezone('utc'::text, now()),
  p_bucket_seconds integer DEFAULT 60,
  p_kseb_threshold double precision DEFAULT 230.0,
  p_max_gap_seconds integer DEFAULT 30
)
RETURNS TABLE(
  bucket_start timestamp with time zone,
  solar_avg_w double precision,
  solar_min_w double precision,
  solar_max_w double precision,
  solar_kwh double precision,
  solar_avg_v double precision,
  solar_min_v double precision,
  solar_max_v double precision,
  solar_avg_i double precision,
  solar_min_i double precision,
  solar_max_i double precision,
  battery_avg_v double precision,
  battery_min_v double precision,
  battery_max_v double precision,
  grid_avg_v double precision,
  grid_min_v double precision,
  grid_max_v double precision,
  grid_avg_i double precision,
  grid_max_i double precision,
  ac_avg_w double precision,
  ac_min_w double precision,
  ac_max_w double precision,
  ac_kwh double precision,
  kseb_avg_w double precision,
  kseb_kwh double precision,
  inverter_kwh double precision,
  grid_avg_pf double precision,
  grid_min_pf double precision,
  grid_avg_hz double precision,
  grid_min_hz double precision,
  grid_max_hz double precision,
  chip_temp_avg_c double precision,
  chip_temp_min_c double precision,
  chip_temp_max_c double precision,
  wifi_rssi_avg double precision,
  wifi_rssi_min integer,
  wifi_rssi_max integer,
  free_heap_avg double precision,
  free_heap_min integer,
  sample_count bigint
)
LANGUAGE sql
STABLE
SET search_path TO 'public', 'pg_temp'
AS $function$
WITH dedup AS (
  SELECT DISTINCT ON (created_at)
    created_at,
    CASE WHEN solar_power IS NOT NULL THEN GREATEST(ABS(solar_power), 0)::double precision ELSE NULL END AS s_w,
    CASE WHEN solar_voltage IS NOT NULL THEN GREATEST(solar_voltage, 0)::double precision ELSE NULL END AS s_v,
    CASE WHEN solar_current IS NOT NULL THEN ABS(solar_current)::double precision ELSE NULL END AS s_i,
    CASE WHEN battery_voltage IS NOT NULL AND battery_voltage > 0.5 THEN battery_voltage::double precision ELSE NULL END AS b_v,
    CASE
      WHEN grid_voltage IS NOT NULL AND COALESCE(grid_available, TRUE) AND grid_voltage > 5.0 THEN grid_voltage::double precision
      WHEN grid_voltage IS NOT NULL AND NOT COALESCE(grid_available, TRUE) THEN 0.0
      ELSE NULL
    END AS ac_v,
    CASE
      WHEN grid_current IS NOT NULL AND COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0 THEN GREATEST(grid_current, 0)::double precision
      WHEN grid_current IS NOT NULL AND grid_voltage IS NOT NULL THEN 0.0
      ELSE NULL
    END AS ac_i,
    CASE
      WHEN grid_power IS NOT NULL AND COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0 THEN GREATEST(ABS(grid_power), 0)::double precision
      WHEN grid_power IS NOT NULL AND grid_voltage IS NOT NULL THEN 0.0
      ELSE NULL
    END AS ac_w,
    CASE
      WHEN grid_power IS NOT NULL AND COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) >= p_kseb_threshold THEN GREATEST(ABS(grid_power), 0)::double precision
      WHEN grid_power IS NOT NULL AND grid_voltage IS NOT NULL THEN 0.0
      ELSE NULL
    END AS kseb_w,
    CASE
      WHEN grid_power IS NOT NULL AND COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0 AND COALESCE(grid_voltage, 0) < p_kseb_threshold THEN GREATEST(ABS(grid_power), 0)::double precision
      WHEN grid_power IS NOT NULL AND grid_voltage IS NOT NULL THEN 0.0
      ELSE NULL
    END AS inv_w,
    CASE
      WHEN grid_power_factor IS NOT NULL AND COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0 AND grid_power_factor >= 0 AND grid_power_factor <= 1.05
      THEN grid_power_factor::double precision
      ELSE NULL
    END AS ac_pf,
    CASE
      WHEN grid_frequency IS NOT NULL AND COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0 AND grid_frequency > 1.0
      THEN grid_frequency::double precision
      ELSE NULL
    END AS ac_hz,
    CASE
      WHEN (diagnostics->>'chip_temperature_c') ~ '^-?[0-9]+(\.[0-9]+)?$'
      THEN (diagnostics->>'chip_temperature_c')::double precision
      ELSE NULL
    END AS chip_temp,
    wifi_rssi,
    CASE WHEN free_heap IS NOT NULL AND free_heap > 0 THEN free_heap ELSE NULL END AS f_heap
  FROM public.telemetry_data
  WHERE device_id = p_device_id
    AND created_at >= p_from
    AND created_at <= p_to
  ORDER BY created_at ASC, id DESC
),
stepped AS (
  SELECT
    to_timestamp(floor(extract(epoch from created_at) / GREATEST(1, p_bucket_seconds)) * GREATEST(1, p_bucket_seconds)) AT TIME ZONE 'UTC' AS bucket_ts,
    EXTRACT(EPOCH FROM (created_at - LAG(created_at) OVER (ORDER BY created_at)))::double precision AS dt_s,
    s_w,
    LAG(s_w) OVER (ORDER BY created_at) AS prev_s_w,
    s_v, s_i, b_v, ac_v, ac_i, ac_pf, ac_hz, chip_temp, wifi_rssi, f_heap,
    ac_w,
    LAG(ac_w) OVER (ORDER BY created_at) AS prev_ac_w,
    kseb_w,
    LAG(kseb_w) OVER (ORDER BY created_at) AS prev_kseb_w,
    inv_w,
    LAG(inv_w) OVER (ORDER BY created_at) AS prev_inv_w
  FROM dedup
)
SELECT
  bucket_ts::timestamptz AS bucket_start,
  AVG(s_w)::double precision AS solar_avg_w,
  MIN(s_w)::double precision AS solar_min_w,
  MAX(s_w)::double precision AS solar_max_w,
  COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND s_w IS NOT NULL AND prev_s_w IS NOT NULL THEN ((prev_s_w + s_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS solar_kwh,
  AVG(s_v)::double precision AS solar_avg_v,
  MIN(s_v)::double precision AS solar_min_v,
  MAX(s_v)::double precision AS solar_max_v,
  AVG(s_i)::double precision AS solar_avg_i,
  MIN(s_i)::double precision AS solar_min_i,
  MAX(s_i)::double precision AS solar_max_i,
  AVG(b_v)::double precision AS battery_avg_v,
  MIN(b_v)::double precision AS battery_min_v,
  MAX(b_v)::double precision AS battery_max_v,
  AVG(ac_v)::double precision AS grid_avg_v,
  MIN(ac_v)::double precision AS grid_min_v,
  MAX(ac_v)::double precision AS grid_max_v,
  AVG(ac_i)::double precision AS grid_avg_i,
  MAX(ac_i)::double precision AS grid_max_i,
  AVG(ac_w)::double precision AS ac_avg_w,
  MIN(ac_w)::double precision AS ac_min_w,
  MAX(ac_w)::double precision AS ac_max_w,
  COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_w IS NOT NULL AND prev_ac_w IS NOT NULL THEN ((prev_ac_w + ac_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS ac_kwh,
  AVG(kseb_w)::double precision AS kseb_avg_w,
  COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND kseb_w IS NOT NULL AND prev_kseb_w IS NOT NULL THEN ((prev_kseb_w + kseb_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS kseb_kwh,
  COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND inv_w IS NOT NULL AND prev_inv_w IS NOT NULL THEN ((prev_inv_w + inv_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS inverter_kwh,
  AVG(ac_pf)::double precision AS grid_avg_pf,
  MIN(ac_pf)::double precision AS grid_min_pf,
  AVG(ac_hz)::double precision AS grid_avg_hz,
  MIN(ac_hz)::double precision AS grid_min_hz,
  MAX(ac_hz)::double precision AS grid_max_hz,
  AVG(chip_temp)::double precision AS chip_temp_avg_c,
  MIN(chip_temp)::double precision AS chip_temp_min_c,
  MAX(chip_temp)::double precision AS chip_temp_max_c,
  AVG(wifi_rssi)::double precision AS wifi_rssi_avg,
  MIN(wifi_rssi)::integer AS wifi_rssi_min,
  MAX(wifi_rssi)::integer AS wifi_rssi_max,
  AVG(f_heap)::double precision AS free_heap_avg,
  MIN(f_heap)::integer AS free_heap_min,
  COUNT(*)::bigint AS sample_count
FROM stepped
GROUP BY bucket_ts
ORDER BY bucket_ts ASC;
$function$;

REVOKE ALL ON FUNCTION public.get_telemetry_buckets_v2(text, timestamp with time zone, timestamp with time zone, integer, double precision, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_telemetry_buckets_v2(text, timestamp with time zone, timestamp with time zone, integer, double precision, integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_system_reliability(
  p_device_id text,
  p_from timestamp with time zone,
  p_to timestamp with time zone DEFAULT timezone('utc'::text, now()),
  p_max_gap_seconds integer DEFAULT 30,
  p_tz text DEFAULT 'Asia/Kolkata'::text
)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path TO 'public', 'pg_temp'
AS $function$
WITH dedup AS (
  SELECT DISTINCT ON (created_at)
    created_at,
    (created_at AT TIME ZONE p_tz)::date AS ist_day,
    uptime_s,
    CASE WHEN free_heap IS NOT NULL AND free_heap > 0 THEN free_heap ELSE NULL END AS f_heap,
    diagnostics->>'boot_id' AS boot_id,
    CASE WHEN (diagnostics->>'boot_count') ~ '^[0-9]+$' THEN (diagnostics->>'boot_count')::integer ELSE NULL END AS boot_count,
    CASE WHEN (diagnostics->>'reset_reason') ~ '^-?[0-9]+$' THEN (diagnostics->>'reset_reason')::integer ELSE NULL END AS reset_reason,
    CASE WHEN (diagnostics->>'wifi_disconnect_count') ~ '^[0-9]+$' THEN (diagnostics->>'wifi_disconnect_count')::integer ELSE NULL END AS wifi_disc,
    CASE WHEN (diagnostics->>'http_failures') ~ '^[0-9]+$' THEN (diagnostics->>'http_failures')::integer ELSE NULL END AS http_fail,
    CASE WHEN (diagnostics->>'chip_temperature_peak_c') ~ '^-?[0-9]+(\.[0-9]+)?$' THEN (diagnostics->>'chip_temperature_peak_c')::double precision
         WHEN (diagnostics->>'chip_temperature_c') ~ '^-?[0-9]+(\.[0-9]+)?$' THEN (diagnostics->>'chip_temperature_c')::double precision
         ELSE NULL END AS chip_temp,
    CASE
      WHEN diagnostics ? 'current_sensor_valid' THEN (diagnostics->>'current_sensor_valid')::boolean
      ELSE (solar_current IS NOT NULL)
    END AS curr_ok,
    CASE
      WHEN diagnostics ? 'solar_sensor_valid' THEN (diagnostics->>'solar_sensor_valid')::boolean
      ELSE (solar_voltage IS NOT NULL)
    END AS solar_ok,
    CASE
      WHEN diagnostics ? 'battery_sensor_valid' THEN (diagnostics->>'battery_sensor_valid')::boolean
      ELSE (battery_voltage IS NOT NULL AND battery_voltage > 0.5)
    END AS batt_ok,
    CASE
      WHEN diagnostics ? 'pzem_sensor_valid' THEN (diagnostics->>'pzem_sensor_valid')::boolean
      ELSE (grid_voltage IS NOT NULL AND grid_power IS NOT NULL)
    END AS pzem_ok
  FROM public.telemetry_data
  WHERE device_id = p_device_id
    AND created_at >= p_from
    AND created_at <= p_to
  ORDER BY created_at ASC, id DESC
),
stepped AS (
  SELECT
    *,
    LAG(created_at) OVER (ORDER BY created_at) AS prev_at,
    EXTRACT(EPOCH FROM (created_at - LAG(created_at) OVER (ORDER BY created_at)))::double precision AS dt_s,
    LAG(boot_id) OVER (ORDER BY created_at) AS prev_boot_id,
    LAG(boot_count) OVER (ORDER BY created_at) AS prev_boot_count,
    LAG(uptime_s) OVER (ORDER BY created_at) AS prev_uptime_s,
    LAG(wifi_disc) OVER (ORDER BY created_at) AS prev_wifi_disc,
    LAG(http_fail) OVER (ORDER BY created_at) AS prev_http_fail
  FROM dedup
),
classified AS (
  SELECT
    *,
    (
      (boot_id IS NOT NULL AND prev_boot_id IS NOT NULL AND boot_id <> prev_boot_id)
      OR (boot_count IS NOT NULL AND prev_boot_count IS NOT NULL AND boot_count > prev_boot_count)
      OR ((boot_id IS NULL OR prev_boot_id IS NULL) AND uptime_s IS NOT NULL AND prev_uptime_s IS NOT NULL AND uptime_s + 5 < prev_uptime_s)
    ) AS is_reboot
  FROM stepped
),
events_cte AS (
  SELECT
    prev_at AS started_at,
    created_at AS ended_at,
    dt_s AS duration_s,
    CASE
      WHEN is_reboot THEN 'probable_reboot'
      WHEN boot_id IS NOT NULL AND prev_boot_id IS NOT NULL AND boot_id = prev_boot_id THEN 'network_or_cloud_gap'
      ELSE 'unknown'
    END AS cause,
    reset_reason,
    boot_id,
    boot_count,
    CASE WHEN wifi_disc IS NOT NULL AND prev_wifi_disc IS NOT NULL AND wifi_disc >= prev_wifi_disc THEN wifi_disc - prev_wifi_disc ELSE 0 END AS wifi_disc_delta,
    CASE WHEN http_fail IS NOT NULL AND prev_http_fail IS NOT NULL AND http_fail >= prev_http_fail THEN http_fail - prev_http_fail ELSE 0 END AS http_fail_delta
  FROM classified
  WHERE prev_at IS NOT NULL
    AND (dt_s > p_max_gap_seconds OR is_reboot)
  ORDER BY created_at DESC
  LIMIT 150
),
daily_avail AS (
  SELECT
    ist_day AS day_date,
    COUNT(*)::bigint AS sample_count,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds THEN dt_s ELSE 0 END), 0)::double precision AS covered_seconds,
    COUNT(*) FILTER (WHERE dt_s > p_max_gap_seconds)::integer AS outage_count,
    COALESCE(MAX(dt_s) FILTER (WHERE dt_s > p_max_gap_seconds), 0)::double precision AS longest_gap_seconds,
    MIN(f_heap)::integer AS min_free_heap,
    MAX(chip_temp)::double precision AS peak_chip_temp_c
  FROM classified
  GROUP BY ist_day
  ORDER BY ist_day ASC
),
totals AS (
  SELECT
    COUNT(*)::bigint AS total_samples,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds THEN dt_s ELSE 0 END), 0)::double precision AS covered_seconds,
    COUNT(*) FILTER (WHERE dt_s > p_max_gap_seconds)::integer AS outage_count,
    COALESCE(MAX(dt_s) FILTER (WHERE dt_s > p_max_gap_seconds), 0)::double precision AS longest_gap_seconds,
    COUNT(*) FILTER (WHERE is_reboot)::integer AS reboot_count,
    SUM(CASE WHEN wifi_disc IS NOT NULL AND prev_wifi_disc IS NOT NULL AND wifi_disc > prev_wifi_disc THEN wifi_disc - prev_wifi_disc ELSE 0 END)::integer AS wifi_disconnects_delta,
    SUM(CASE WHEN http_fail IS NOT NULL AND prev_http_fail IS NOT NULL AND http_fail > prev_http_fail THEN http_fail - prev_http_fail ELSE 0 END)::integer AS http_failures_delta,
    MAX(wifi_disc)::integer AS max_wifi_disconnect_count,
    MAX(http_fail)::integer AS max_http_failures,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND NOT curr_ok THEN dt_s ELSE 0 END), 0)::double precision AS current_unavail_s,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND NOT solar_ok THEN dt_s ELSE 0 END), 0)::double precision AS solar_unavail_s,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND NOT batt_ok THEN dt_s ELSE 0 END), 0)::double precision AS batt_unavail_s,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND NOT pzem_ok THEN dt_s ELSE 0 END), 0)::double precision AS pzem_unavail_s,
    CASE WHEN COUNT(*) > 0 THEN COUNT(*) FILTER (WHERE pzem_ok)::double precision / COUNT(*) * 100.0 ELSE 0.0 END AS pzem_availability_pct,
    MIN(f_heap)::integer AS min_free_heap,
    MAX(chip_temp)::double precision AS peak_chip_temp_c
  FROM classified
)
SELECT jsonb_build_object(
  'total_samples', t.total_samples,
  'covered_seconds', t.covered_seconds,
  'window_seconds', GREATEST(0, EXTRACT(EPOCH FROM (p_to - p_from))),
  'availability_pct', CASE WHEN EXTRACT(EPOCH FROM (p_to - p_from)) > 0 THEN LEAST(100.0, GREATEST(0.0, t.covered_seconds / EXTRACT(EPOCH FROM (p_to - p_from)) * 100.0)) ELSE 0.0 END,
  'outage_count', t.outage_count,
  'longest_gap_seconds', t.longest_gap_seconds,
  'reboot_count', t.reboot_count,
  'wifi_disconnects_delta', t.wifi_disconnects_delta,
  'http_failures_delta', t.http_failures_delta,
  'max_wifi_disconnect_count', t.max_wifi_disconnect_count,
  'max_http_failures', t.max_http_failures,
  'current_unavailable_seconds', t.current_unavail_s,
  'solar_unavailable_seconds', t.solar_unavail_s,
  'battery_unavailable_seconds', t.batt_unavail_s,
  'pzem_unavailable_seconds', t.pzem_unavail_s,
  'pzem_availability_pct', t.pzem_availability_pct,
  'min_free_heap', t.min_free_heap,
  'peak_chip_temp_c', t.peak_chip_temp_c,
  'events', COALESCE((SELECT jsonb_agg(row_to_json(e)) FROM events_cte e), '[]'::jsonb),
  'daily_availability', COALESCE((SELECT jsonb_agg(row_to_json(da)) FROM daily_avail da), '[]'::jsonb)
)
FROM totals t;
$function$;

REVOKE ALL ON FUNCTION public.get_system_reliability(text, timestamp with time zone, timestamp with time zone, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_system_reliability(text, timestamp with time zone, timestamp with time zone, integer, text) TO authenticated;
