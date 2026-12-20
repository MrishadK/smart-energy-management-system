-- Local archive of migration 5 applied on Supabase project bhnvknbfimtalosfczcf
-- (keravolt_cycle_billing_and_5min_graphs)
-- Adds SECURITY INVOKER RPC get_cycle_billing_telemetry() sourcing historical days
-- from public.telemetry_daily + raw today telemetry, and updates
-- get_telemetry_buckets_v2() to read public.telemetry_5min when raw buckets are unavailable.

CREATE OR REPLACE FUNCTION public.get_cycle_billing_telemetry(
  p_device_id text,
  p_from_date date,
  p_to_date date,
  p_kseb_threshold double precision DEFAULT 230.0,
  p_max_gap_seconds integer DEFAULT 30,
  p_tz text DEFAULT 'Asia/Kolkata'::text
)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path TO 'public', 'pg_temp'
AS $function$
WITH bounds AS (
  SELECT
    p_from_date AS start_day,
    GREATEST(p_from_date, p_to_date) AS end_day,
    (now() AT TIME ZONE p_tz)::date AS today_ist
),
day_series AS (
  SELECT gs::date AS day_date
  FROM bounds b,
       generate_series(b.start_day, b.end_day, interval '1 day') AS gs
),
daily_rolled AS (
  SELECT
    td.telemetry_date,
    td.source_kind,
    td.coverage_pct,
    td.covered_seconds,
    td.solar_kwh,
    td.ac_total_kwh,
    td.kseb_grid_kwh,
    td.inverter_ac_kwh,
    td.ac_nl_kwh,
    td.ac_op_kwh,
    td.ac_pk_kwh,
    td.kseb_nl_kwh,
    td.kseb_op_kwh,
    td.kseb_pk_kwh
  FROM public.telemetry_daily td, bounds b
  WHERE td.device_id = p_device_id
    AND td.telemetry_date >= b.start_day
    AND td.telemetry_date <= b.end_day
),
need_raw_days AS (
  SELECT ds.day_date
  FROM day_series ds
  CROSS JOIN bounds b
  LEFT JOIN daily_rolled dr ON dr.telemetry_date = ds.day_date
  WHERE ds.day_date = b.today_ist
     OR dr.telemetry_date IS NULL
     OR (dr.source_kind = 'raw_rollup' AND dr.ac_nl_kwh IS NULL)
),
raw_rows AS (
  SELECT
    (t.created_at AT TIME ZONE p_tz)::date AS ist_day,
    t.created_at,
    GREATEST(COALESCE(ABS(t.solar_power), 0), 0)::double precision AS s_w,
    (t.solar_power IS NOT NULL) AS s_valid,
    CASE
      WHEN COALESCE(t.grid_available, TRUE) AND COALESCE(t.grid_voltage, 0) > 5.0
      THEN GREATEST(COALESCE(ABS(t.grid_power), 0), 0)::double precision
      ELSE 0.0
    END AS ac_w,
    CASE
      WHEN COALESCE(t.grid_available, TRUE) AND COALESCE(t.grid_voltage, 0) >= p_kseb_threshold
      THEN GREATEST(COALESCE(ABS(t.grid_power), 0), 0)::double precision
      ELSE 0.0
    END AS kseb_w,
    CASE
      WHEN COALESCE(t.grid_available, TRUE) AND COALESCE(t.grid_voltage, 0) > 5.0 AND COALESCE(t.grid_voltage, 0) < p_kseb_threshold
      THEN GREATEST(COALESCE(ABS(t.grid_power), 0), 0)::double precision
      ELSE 0.0
    END AS inv_w,
    (t.grid_voltage IS NOT NULL AND t.grid_power IS NOT NULL) AS ac_valid
  FROM public.telemetry_data t
  JOIN need_raw_days nd
    ON t.created_at >= (nd.day_date::timestamp AT TIME ZONE p_tz)
   AND t.created_at < ((nd.day_date + 1)::timestamp AT TIME ZONE p_tz)
  WHERE t.device_id = p_device_id
),
raw_dedup AS (
  SELECT DISTINCT ON (ist_day, created_at) *
  FROM raw_rows
  ORDER BY ist_day, created_at ASC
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
    LAG(inv_w) OVER (PARTITION BY ist_day ORDER BY created_at) AS prev_inv_w,
    LAG(ac_valid) OVER (PARTITION BY ist_day ORDER BY created_at) AS prev_ac_valid
  FROM raw_dedup
),
raw_tod AS (
  SELECT
    r.*,
    ac_t.nl_kwh AS ac_nl_step,
    ac_t.op_kwh AS ac_op_step,
    ac_t.pk_kwh AS ac_pk_step,
    ks_t.nl_kwh AS kseb_nl_step,
    ks_t.op_kwh AS kseb_op_step,
    ks_t.pk_kwh AS kseb_pk_step
  FROM raw_stepped r
  LEFT JOIN LATERAL public._keravolt_split_tod_kwh(
    r.prev_at, r.created_at, r.prev_ac_w, r.ac_w, p_tz
  ) ac_t ON (r.prev_at IS NOT NULL AND r.dt_s > 0 AND r.dt_s <= p_max_gap_seconds AND r.ac_valid AND r.prev_ac_valid)
  LEFT JOIN LATERAL public._keravolt_split_tod_kwh(
    r.prev_at, r.created_at, r.prev_kseb_w, r.kseb_w, p_tz
  ) ks_t ON (r.prev_at IS NOT NULL AND r.dt_s > 0 AND r.dt_s <= p_max_gap_seconds AND r.ac_valid AND r.prev_ac_valid)
),
raw_by_day AS (
  SELECT
    ist_day AS day_date,
    COUNT(*)::integer AS sample_count,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds THEN dt_s ELSE 0 END), 0)::double precision AS covered_seconds,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND s_valid AND prev_s_valid THEN ((prev_s_w + s_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS solar_kwh,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN ((prev_ac_w + ac_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS ac_total_kwh,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN ((prev_kseb_w + kseb_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS kseb_grid_kwh,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN ((prev_inv_w + inv_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS inverter_ac_kwh,
    COALESCE(SUM(ac_nl_step), 0)::double precision AS ac_nl_kwh,
    COALESCE(SUM(ac_op_step), 0)::double precision AS ac_op_kwh,
    COALESCE(SUM(ac_pk_step), 0)::double precision AS ac_pk_kwh,
    COALESCE(SUM(kseb_nl_step), 0)::double precision AS kseb_nl_kwh,
    COALESCE(SUM(kseb_op_step), 0)::double precision AS kseb_op_kwh,
    COALESCE(SUM(kseb_pk_step), 0)::double precision AS kseb_pk_kwh
  FROM raw_tod
  GROUP BY ist_day
),
merged_days AS (
  SELECT
    ds.day_date,
    (ds.day_date = b.today_ist) AS is_today,
    CASE
      WHEN ds.day_date < b.today_ist AND dr.telemetry_date IS NOT NULL AND dr.ac_nl_kwh IS NOT NULL THEN 'telemetry_daily'
      WHEN rb.day_date IS NOT NULL AND rb.covered_seconds > 0 THEN 'raw_telemetry'
      WHEN dr.telemetry_date IS NOT NULL THEN 'legacy_summary_only'
      ELSE 'missing'
    END AS day_source,
    COALESCE(
      CASE WHEN ds.day_date < b.today_ist AND dr.telemetry_date IS NOT NULL AND dr.ac_nl_kwh IS NOT NULL THEN dr.covered_seconds END,
      rb.covered_seconds,
      0.0
    )::double precision AS covered_seconds,
    CASE
      WHEN ds.day_date = b.today_ist THEN
        LEAST(100.0, GREATEST(0.0, COALESCE(rb.covered_seconds, 0.0) / GREATEST(60.0, EXTRACT(EPOCH FROM (now() - (b.today_ist::timestamp AT TIME ZONE p_tz)))) * 100.0))
      WHEN ds.day_date < b.today_ist AND dr.telemetry_date IS NOT NULL AND dr.ac_nl_kwh IS NOT NULL THEN
        COALESCE(dr.coverage_pct, 0.0)
      WHEN rb.covered_seconds IS NOT NULL THEN
        LEAST(100.0, GREATEST(0.0, rb.covered_seconds / 86400.0 * 100.0))
      ELSE 0.0
    END AS coverage_pct,
    CASE
      WHEN ds.day_date < b.today_ist AND dr.telemetry_date IS NOT NULL AND dr.ac_nl_kwh IS NOT NULL THEN dr.solar_kwh
      ELSE rb.solar_kwh
    END AS solar_kwh,
    CASE
      WHEN ds.day_date < b.today_ist AND dr.telemetry_date IS NOT NULL AND dr.ac_nl_kwh IS NOT NULL THEN dr.ac_total_kwh
      ELSE rb.ac_total_kwh
    END AS ac_total_kwh,
    CASE
      WHEN ds.day_date < b.today_ist AND dr.telemetry_date IS NOT NULL AND dr.kseb_nl_kwh IS NOT NULL THEN dr.kseb_grid_kwh
      ELSE rb.kseb_grid_kwh
    END AS kseb_grid_kwh,
    CASE
      WHEN ds.day_date < b.today_ist AND dr.telemetry_date IS NOT NULL AND dr.inverter_ac_kwh IS NOT NULL THEN dr.inverter_ac_kwh
      ELSE rb.inverter_ac_kwh
    END AS inverter_ac_kwh,
    CASE
      WHEN ds.day_date < b.today_ist AND dr.telemetry_date IS NOT NULL AND dr.ac_nl_kwh IS NOT NULL THEN dr.ac_nl_kwh
      ELSE rb.ac_nl_kwh
    END AS ac_nl_kwh,
    CASE
      WHEN ds.day_date < b.today_ist AND dr.telemetry_date IS NOT NULL AND dr.ac_nl_kwh IS NOT NULL THEN dr.ac_op_kwh
      ELSE rb.ac_op_kwh
    END AS ac_op_kwh,
    CASE
      WHEN ds.day_date < b.today_ist AND dr.telemetry_date IS NOT NULL AND dr.ac_nl_kwh IS NOT NULL THEN dr.ac_pk_kwh
      ELSE rb.ac_pk_kwh
    END AS ac_pk_kwh,
    CASE
      WHEN ds.day_date < b.today_ist AND dr.telemetry_date IS NOT NULL AND dr.kseb_nl_kwh IS NOT NULL THEN dr.kseb_nl_kwh
      ELSE rb.kseb_nl_kwh
    END AS kseb_nl_kwh,
    CASE
      WHEN ds.day_date < b.today_ist AND dr.telemetry_date IS NOT NULL AND dr.kseb_nl_kwh IS NOT NULL THEN dr.kseb_op_kwh
      ELSE rb.kseb_op_kwh
    END AS kseb_op_kwh,
    CASE
      WHEN ds.day_date < b.today_ist AND dr.telemetry_date IS NOT NULL AND dr.kseb_nl_kwh IS NOT NULL THEN dr.kseb_pk_kwh
      ELSE rb.kseb_pk_kwh
    END AS kseb_pk_kwh
  FROM day_series ds
  CROSS JOIN bounds b
  LEFT JOIN daily_rolled dr ON dr.telemetry_date = ds.day_date
  LEFT JOIN raw_by_day rb ON rb.day_date = ds.day_date
)
SELECT jsonb_build_object(
  'total_days', COUNT(*)::integer,
  'valid_tod_days', COUNT(*) FILTER (WHERE day_source IN ('telemetry_daily', 'raw_telemetry'))::integer,
  'adequate_days', COUNT(*) FILTER (WHERE day_source IN ('telemetry_daily', 'raw_telemetry') AND (covered_seconds >= 21600 OR is_today AND coverage_pct >= 25.0))::integer,
  'legacy_summary_days', COUNT(*) FILTER (WHERE day_source = 'legacy_summary_only')::integer,
  'missing_days', COUNT(*) FILTER (WHERE day_source = 'missing')::integer,
  'observed_day_equivalents', COALESCE(SUM(
    CASE
      WHEN day_source IN ('telemetry_daily', 'raw_telemetry') THEN LEAST(1.0, covered_seconds / 86400.0)
      ELSE 0.0
    END
  ), 0.0)::double precision,
  'cycle_solar_kwh', COALESCE(SUM(solar_kwh), 0.0)::double precision,
  'cycle_ac_total_kwh', COALESCE(SUM(ac_total_kwh), 0.0)::double precision,
  'cycle_kseb_grid_kwh', COALESCE(SUM(kseb_grid_kwh), 0.0)::double precision,
  'cycle_inverter_ac_kwh', COALESCE(SUM(inverter_ac_kwh), 0.0)::double precision,
  'cycle_ac_nl_kwh', COALESCE(SUM(ac_nl_kwh), 0.0)::double precision,
  'cycle_ac_op_kwh', COALESCE(SUM(ac_op_kwh), 0.0)::double precision,
  'cycle_ac_pk_kwh', COALESCE(SUM(ac_pk_kwh), 0.0)::double precision,
  'cycle_kseb_nl_kwh', COALESCE(SUM(kseb_nl_kwh), 0.0)::double precision,
  'cycle_kseb_op_kwh', COALESCE(SUM(kseb_op_kwh), 0.0)::double precision,
  'cycle_kseb_pk_kwh', COALESCE(SUM(kseb_pk_kwh), 0.0)::double precision,
  'today_solar_kwh', COALESCE(MAX(solar_kwh) FILTER (WHERE is_today), 0.0)::double precision,
  'today_ac_total_kwh', COALESCE(MAX(ac_total_kwh) FILTER (WHERE is_today), 0.0)::double precision,
  'today_kseb_grid_kwh', COALESCE(MAX(kseb_grid_kwh) FILTER (WHERE is_today), 0.0)::double precision,
  'today_inverter_ac_kwh', COALESCE(MAX(inverter_ac_kwh) FILTER (WHERE is_today), 0.0)::double precision,
  'today_ac_nl_kwh', COALESCE(MAX(ac_nl_kwh) FILTER (WHERE is_today), 0.0)::double precision,
  'today_ac_op_kwh', COALESCE(MAX(ac_op_kwh) FILTER (WHERE is_today), 0.0)::double precision,
  'today_ac_pk_kwh', COALESCE(MAX(ac_pk_kwh) FILTER (WHERE is_today), 0.0)::double precision,
  'today_kseb_nl_kwh', COALESCE(MAX(kseb_nl_kwh) FILTER (WHERE is_today), 0.0)::double precision,
  'today_kseb_op_kwh', COALESCE(MAX(kseb_op_kwh) FILTER (WHERE is_today), 0.0)::double precision,
  'today_kseb_pk_kwh', COALESCE(MAX(kseb_pk_kwh) FILTER (WHERE is_today), 0.0)::double precision,
  'today_coverage_pct', COALESCE(MAX(coverage_pct) FILTER (WHERE is_today), 0.0)::double precision
)
FROM merged_days;
$function$;

REVOKE ALL ON FUNCTION public.get_cycle_billing_telemetry(text, date, date, double precision, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_cycle_billing_telemetry(text, date, date, double precision, integer, text) TO authenticated;
