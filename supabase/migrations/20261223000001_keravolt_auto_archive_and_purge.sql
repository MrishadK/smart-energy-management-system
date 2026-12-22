-- Migration: 20261223000001_keravolt_auto_archive_and_purge
-- Purpose: Automatically archive completed IST days from public.telemetry_data
-- into public.telemetry_daily (summary) and public.telemetry_5min (graph buckets),
-- verify exact row/bucket counts, and delete the archived raw rows to keep DB size tiny.

CREATE OR REPLACE FUNCTION public.archive_and_prune_telemetry(
  p_keep_raw_days integer DEFAULT 1,
  p_tz text DEFAULT 'Asia/Kolkata'::text,
  p_kseb_threshold double precision DEFAULT 230.0,
  p_max_gap_seconds integer DEFAULT 30
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_keep_days integer := GREATEST(1, COALESCE(p_keep_raw_days, 1));
  v_cutoff_date date := (now() AT TIME ZONE p_tz)::date - (v_keep_days - 1);
  v_rec record;
  v_from timestamptz;
  v_to timestamptz;
  v_raw_count bigint;
  v_bucket_count integer;
  v_verify_daily_raw bigint;
  v_verify_daily_buckets integer;
  v_verify_5min_count integer;
  v_deleted bigint;
  v_total_deleted bigint := 0;
  v_days_archived integer := 0;
  v_days_purged integer := 0;
  v_results jsonb := '[]'::jsonb;
BEGIN
  FOR v_rec IN
    SELECT DISTINCT
      t.device_id,
      (t.created_at AT TIME ZONE p_tz)::date AS day_date
    FROM public.telemetry_data t
    WHERE t.device_id IS NOT NULL
      AND t.created_at < (v_cutoff_date::timestamp AT TIME ZONE p_tz)
    ORDER BY day_date ASC, t.device_id ASC
  LOOP
    v_from := (v_rec.day_date::timestamp AT TIME ZONE p_tz);
    v_to := ((v_rec.day_date + 1)::timestamp AT TIME ZONE p_tz);

    SELECT COUNT(*) INTO v_raw_count
    FROM public.telemetry_data
    WHERE device_id = v_rec.device_id
      AND created_at >= v_from
      AND created_at < v_to;

    IF v_raw_count = 0 THEN
      CONTINUE;
    END IF;

    -- 1. Archive 5-minute graph buckets (288 rows/day max, ~65 KB/day)
    WITH dedup AS (
      SELECT DISTINCT ON (created_at)
        created_at,
        solar_voltage,
        solar_current,
        solar_power,
        battery_voltage,
        grid_voltage,
        grid_current,
        grid_power,
        grid_frequency,
        grid_power_factor,
        grid_available,
        wifi_rssi,
        free_heap,
        CASE
          WHEN (diagnostics->>'chip_temperature_c') ~ '^-?[0-9]+(\.[0-9]+)?$'
          THEN (diagnostics->>'chip_temperature_c')::double precision
          ELSE NULL
        END AS chip_temp_c,
        CASE
          WHEN (diagnostics->>'chip_temperature_peak_c') ~ '^-?[0-9]+(\.[0-9]+)?$'
          THEN (diagnostics->>'chip_temperature_peak_c')::double precision
          ELSE NULL
        END AS chip_temp_peak_c,
        GREATEST(COALESCE(ABS(solar_power), 0), 0)::double precision AS s_w,
        (solar_power IS NOT NULL) AS s_valid,
        CASE
          WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0
          THEN GREATEST(COALESCE(ABS(grid_power), 0), 0)::double precision
          ELSE 0.0
        END AS ac_w,
        CASE
          WHEN COALESCE(grid_available, TRUE)
           AND (
             COALESCE(grid_voltage, 0) >= p_kseb_threshold
             OR (COALESCE(grid_voltage, 0) > 5.0 AND GREATEST(COALESCE(ABS(grid_power), 0), 0) > 1296.0)
             OR (COALESCE(grid_voltage, 0) > 5.0 AND COALESCE(grid_voltage, 0) * COALESCE(ABS(grid_current), 0) > 1350.0)
           )
          THEN GREATEST(COALESCE(ABS(grid_power), 0), 0)::double precision
          ELSE 0.0
        END AS kseb_w,
        CASE
          WHEN COALESCE(grid_available, TRUE)
           AND COALESCE(grid_voltage, 0) > 5.0
           AND COALESCE(grid_voltage, 0) < p_kseb_threshold
           AND GREATEST(COALESCE(ABS(grid_power), 0), 0) <= 1296.0
           AND COALESCE(grid_voltage, 0) * COALESCE(ABS(grid_current), 0) <= 1350.0
          THEN GREATEST(COALESCE(ABS(grid_power), 0), 0)::double precision
          ELSE 0.0
        END AS inv_w,
        (grid_power IS NOT NULL AND grid_voltage IS NOT NULL) AS ac_valid
      FROM public.telemetry_data
      WHERE device_id = v_rec.device_id
        AND created_at >= v_from
        AND created_at < v_to
      ORDER BY created_at ASC, id DESC
    ),
    stepped AS (
      SELECT
        *,
        date_trunc('hour', created_at) + (floor(EXTRACT(minute FROM created_at) / 5.0)::int * interval '5 minutes') AS bucket_start,
        EXTRACT(EPOCH FROM (created_at - LAG(created_at) OVER (ORDER BY created_at)))::double precision AS dt_s,
        LAG(s_w) OVER (ORDER BY created_at) AS prev_s_w,
        LAG(s_valid) OVER (ORDER BY created_at) AS prev_s_valid,
        LAG(ac_w) OVER (ORDER BY created_at) AS prev_ac_w,
        LAG(kseb_w) OVER (ORDER BY created_at) AS prev_kseb_w,
        LAG(inv_w) OVER (ORDER BY created_at) AS prev_inv_w,
        LAG(ac_valid) OVER (ORDER BY created_at) AS prev_ac_valid
      FROM dedup
    )
    INSERT INTO public.telemetry_5min (
      device_id, telemetry_date, bucket_start, sample_count,
      solar_avg_w, solar_min_w, solar_max_w, solar_kwh,
      ac_avg_w, ac_min_w, ac_max_w, ac_kwh,
      kseb_avg_w, kseb_kwh, inverter_kwh, unknown_ac_kwh,
      battery_avg_v, battery_min_v, battery_max_v,
      grid_avg_v, grid_avg_hz, grid_current_avg, grid_power_factor_avg,
      solar_voltage_avg, solar_current_avg,
      chip_temp_avg_c, chip_temp_peak_c,
      wifi_rssi_avg, wifi_rssi_min, min_free_heap,
      covered_seconds, solar_covered_seconds, ac_covered_seconds,
      tariff_period
    )
    SELECT
      v_rec.device_id,
      v_rec.day_date,
      bucket_start,
      COUNT(*)::bigint,
      AVG(s_w) FILTER (WHERE s_valid),
      MIN(s_w) FILTER (WHERE s_valid),
      MAX(s_w) FILTER (WHERE s_valid),
      COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND s_valid AND prev_s_valid THEN ((prev_s_w + s_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0),
      AVG(ac_w) FILTER (WHERE ac_valid),
      MIN(ac_w) FILTER (WHERE ac_valid),
      MAX(ac_w) FILTER (WHERE ac_valid),
      COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN ((prev_ac_w + ac_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0),
      AVG(kseb_w) FILTER (WHERE ac_valid),
      COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN ((prev_kseb_w + kseb_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0),
      COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN ((prev_inv_w + inv_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0),
      0.0,
      AVG(battery_voltage) FILTER (WHERE battery_voltage > 0.5),
      MIN(battery_voltage) FILTER (WHERE battery_voltage > 0.5),
      MAX(battery_voltage) FILTER (WHERE battery_voltage > 0.5),
      AVG(grid_voltage) FILTER (WHERE grid_voltage > 5.0),
      AVG(grid_frequency) FILTER (WHERE grid_frequency > 1.0),
      AVG(grid_current) FILTER (WHERE grid_voltage > 5.0),
      AVG(grid_power_factor) FILTER (WHERE grid_power_factor IS NOT NULL AND grid_power_factor >= 0 AND grid_power_factor <= 1.05),
      AVG(solar_voltage),
      AVG(solar_current),
      AVG(chip_temp_c),
      COALESCE(MAX(chip_temp_peak_c), MAX(chip_temp_c)),
      AVG(wifi_rssi),
      MIN(wifi_rssi),
      MIN(free_heap) FILTER (WHERE free_heap > 0),
      LEAST(300.0, GREATEST(0.0, COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds THEN dt_s ELSE 0 END), 0))),
      LEAST(300.0, GREATEST(0.0, COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND s_valid AND prev_s_valid THEN dt_s ELSE 0 END), 0))),
      LEAST(300.0, GREATEST(0.0, COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN dt_s ELSE 0 END), 0))),
      CASE
        WHEN EXTRACT(hour FROM (bucket_start AT TIME ZONE p_tz)) >= 6
         AND EXTRACT(hour FROM (bucket_start AT TIME ZONE p_tz)) < 18 THEN 'NL'
        WHEN EXTRACT(hour FROM (bucket_start AT TIME ZONE p_tz)) >= 18
         AND EXTRACT(hour FROM (bucket_start AT TIME ZONE p_tz)) < 22 THEN 'PK'
        ELSE 'OP'
      END
    FROM stepped
    GROUP BY bucket_start
    ON CONFLICT (device_id, bucket_start) DO UPDATE SET
      telemetry_date = EXCLUDED.telemetry_date,
      sample_count = EXCLUDED.sample_count,
      solar_avg_w = EXCLUDED.solar_avg_w,
      solar_min_w = EXCLUDED.solar_min_w,
      solar_max_w = EXCLUDED.solar_max_w,
      solar_kwh = EXCLUDED.solar_kwh,
      ac_avg_w = EXCLUDED.ac_avg_w,
      ac_min_w = EXCLUDED.ac_min_w,
      ac_max_w = EXCLUDED.ac_max_w,
      ac_kwh = EXCLUDED.ac_kwh,
      kseb_avg_w = EXCLUDED.kseb_avg_w,
      kseb_kwh = EXCLUDED.kseb_kwh,
      inverter_kwh = EXCLUDED.inverter_kwh,
      unknown_ac_kwh = EXCLUDED.unknown_ac_kwh,
      battery_avg_v = EXCLUDED.battery_avg_v,
      battery_min_v = EXCLUDED.battery_min_v,
      battery_max_v = EXCLUDED.battery_max_v,
      grid_avg_v = EXCLUDED.grid_avg_v,
      grid_avg_hz = EXCLUDED.grid_avg_hz,
      grid_current_avg = EXCLUDED.grid_current_avg,
      grid_power_factor_avg = EXCLUDED.grid_power_factor_avg,
      solar_voltage_avg = EXCLUDED.solar_voltage_avg,
      solar_current_avg = EXCLUDED.solar_current_avg,
      chip_temp_avg_c = EXCLUDED.chip_temp_avg_c,
      chip_temp_peak_c = EXCLUDED.chip_temp_peak_c,
      wifi_rssi_avg = EXCLUDED.wifi_rssi_avg,
      wifi_rssi_min = EXCLUDED.wifi_rssi_min,
      min_free_heap = EXCLUDED.min_free_heap,
      covered_seconds = EXCLUDED.covered_seconds,
      solar_covered_seconds = EXCLUDED.solar_covered_seconds,
      ac_covered_seconds = EXCLUDED.ac_covered_seconds,
      tariff_period = EXCLUDED.tariff_period;

    SELECT COUNT(*)::integer INTO v_bucket_count
    FROM public.telemetry_5min
    WHERE device_id = v_rec.device_id
      AND telemetry_date = v_rec.day_date;

    -- 2. Archive daily summary into public.telemetry_daily with verification metadata
    WITH dedup AS (
      SELECT DISTINCT ON (created_at)
        created_at,
        solar_voltage,
        solar_current,
        solar_power,
        battery_voltage,
        battery_current,
        battery_power,
        wifi_rssi,
        grid_voltage,
        grid_current,
        grid_power,
        grid_frequency,
        grid_power_factor,
        grid_available,
        uptime_s,
        free_heap,
        diagnostics->>'boot_id' AS boot_id,
        CASE
          WHEN (diagnostics->>'chip_temperature_c') ~ '^-?[0-9]+(\.[0-9]+)?$'
          THEN (diagnostics->>'chip_temperature_c')::double precision
          ELSE NULL
        END AS chip_temp_c,
        CASE
          WHEN (diagnostics->>'chip_temperature_peak_c') ~ '^-?[0-9]+(\.[0-9]+)?$'
          THEN (diagnostics->>'chip_temperature_peak_c')::double precision
          ELSE NULL
        END AS chip_temp_peak_c,
        GREATEST(COALESCE(ABS(solar_power), 0), 0)::double precision AS s_w,
        (solar_power IS NOT NULL) AS s_valid,
        CASE
          WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0
          THEN GREATEST(COALESCE(ABS(grid_power), 0), 0)::double precision
          ELSE 0.0
        END AS ac_w,
        CASE
          WHEN COALESCE(grid_available, TRUE)
           AND (
             COALESCE(grid_voltage, 0) >= p_kseb_threshold
             OR (COALESCE(grid_voltage, 0) > 5.0 AND GREATEST(COALESCE(ABS(grid_power), 0), 0) > 1296.0)
             OR (COALESCE(grid_voltage, 0) > 5.0 AND COALESCE(grid_voltage, 0) * COALESCE(ABS(grid_current), 0) > 1350.0)
           )
          THEN GREATEST(COALESCE(ABS(grid_power), 0), 0)::double precision
          ELSE 0.0
        END AS kseb_w,
        CASE
          WHEN COALESCE(grid_available, TRUE)
           AND COALESCE(grid_voltage, 0) > 5.0
           AND COALESCE(grid_voltage, 0) < p_kseb_threshold
           AND GREATEST(COALESCE(ABS(grid_power), 0), 0) <= 1296.0
           AND COALESCE(grid_voltage, 0) * COALESCE(ABS(grid_current), 0) <= 1350.0
          THEN GREATEST(COALESCE(ABS(grid_power), 0), 0)::double precision
          ELSE 0.0
        END AS inv_w,
        (grid_power IS NOT NULL AND grid_voltage IS NOT NULL) AS ac_valid
      FROM public.telemetry_data
      WHERE device_id = v_rec.device_id
        AND created_at >= v_from
        AND created_at < v_to
      ORDER BY created_at ASC, id DESC
    ),
    stepped AS (
      SELECT
        *,
        LAG(created_at) OVER (ORDER BY created_at) AS prev_at,
        EXTRACT(EPOCH FROM (created_at - LAG(created_at) OVER (ORDER BY created_at)))::double precision AS dt_s,
        LAG(s_w) OVER (ORDER BY created_at) AS prev_s_w,
        LAG(s_valid) OVER (ORDER BY created_at) AS prev_s_valid,
        LAG(ac_w) OVER (ORDER BY created_at) AS prev_ac_w,
        LAG(kseb_w) OVER (ORDER BY created_at) AS prev_kseb_w,
        LAG(inv_w) OVER (ORDER BY created_at) AS prev_inv_w,
        LAG(ac_valid) OVER (ORDER BY created_at) AS prev_ac_valid,
        LAG(boot_id) OVER (ORDER BY created_at) AS prev_boot_id,
        LAG(uptime_s) OVER (ORDER BY created_at) AS prev_uptime_s
      FROM dedup
    ),
    with_tod AS (
      SELECT
        s.*,
        ac_t.nl_kwh AS ac_nl_step,
        ac_t.op_kwh AS ac_op_step,
        ac_t.pk_kwh AS ac_pk_step,
        ks_t.nl_kwh AS kseb_nl_step,
        ks_t.op_kwh AS kseb_op_step,
        ks_t.pk_kwh AS kseb_pk_step
      FROM stepped s
      LEFT JOIN LATERAL public._keravolt_split_tod_kwh(
        s.prev_at, s.created_at, s.prev_ac_w, s.ac_w, p_tz
      ) ac_t ON (s.prev_at IS NOT NULL AND s.dt_s > 0 AND s.dt_s <= p_max_gap_seconds AND s.ac_valid AND s.prev_ac_valid)
      LEFT JOIN LATERAL public._keravolt_split_tod_kwh(
        s.prev_at, s.created_at, s.prev_kseb_w, s.kseb_w, p_tz
      ) ks_t ON (s.prev_at IS NOT NULL AND s.dt_s > 0 AND s.dt_s <= p_max_gap_seconds AND s.ac_valid AND s.prev_ac_valid)
    )
    INSERT INTO public.telemetry_daily (
      device_id, telemetry_date,
      solar_voltage_avg, solar_voltage_max, solar_current_avg, solar_current_max, solar_power_avg, solar_power_max,
      battery_voltage_avg, battery_voltage_min, battery_voltage_max,
      battery_current_avg, battery_current_max, battery_power_avg, battery_power_max,
      wifi_rssi_avg, wifi_rssi_min,
      grid_voltage_avg, grid_voltage_max, grid_current_avg, grid_current_max, grid_power_avg, grid_power_max, grid_frequency_avg,
      grid_power_factor_avg,
      sample_count, covered_seconds, missing_seconds, coverage_pct,
      solar_covered_seconds, ac_covered_seconds, solar_coverage_pct, ac_coverage_pct,
      solar_kwh, ac_total_kwh, kseb_grid_kwh, inverter_ac_kwh, unknown_ac_kwh,
      ac_nl_kwh, ac_op_kwh, ac_pk_kwh, kseb_nl_kwh, kseb_op_kwh, kseb_pk_kwh,
      chip_temp_avg_c, chip_temp_peak_c, min_free_heap, gap_count, max_outage_seconds, reboot_count,
      first_reading_at, last_reading_at,
      archive_raw_count, archive_bucket_count, archive_verified_at,
      source_kind
    )
    SELECT
      v_rec.device_id,
      v_rec.day_date,
      ROUND(AVG(solar_voltage)::numeric, 2),
      ROUND(MAX(solar_voltage)::numeric, 2),
      ROUND(AVG(solar_current)::numeric, 2),
      ROUND(MAX(solar_current)::numeric, 2),
      ROUND(AVG(solar_power)::numeric, 2),
      ROUND(MAX(solar_power)::numeric, 2),
      ROUND(AVG(battery_voltage) FILTER (WHERE battery_voltage > 0.5)::numeric, 2),
      ROUND(MIN(battery_voltage) FILTER (WHERE battery_voltage > 0.5)::numeric, 2),
      ROUND(MAX(battery_voltage) FILTER (WHERE battery_voltage > 0.5)::numeric, 2),
      ROUND(AVG(battery_current)::numeric, 2),
      ROUND(MAX(battery_current)::numeric, 2),
      ROUND(AVG(battery_power)::numeric, 2),
      ROUND(MAX(battery_power)::numeric, 2),
      ROUND(AVG(wifi_rssi))::integer,
      MIN(wifi_rssi),
      ROUND(AVG(grid_voltage) FILTER (WHERE grid_voltage > 5.0)::numeric, 2),
      ROUND(MAX(grid_voltage) FILTER (WHERE grid_voltage > 5.0)::numeric, 2),
      ROUND(AVG(grid_current)::numeric, 2),
      ROUND(MAX(grid_current)::numeric, 2),
      ROUND(AVG(grid_power)::numeric, 2),
      ROUND(MAX(grid_power)::numeric, 2),
      ROUND(AVG(grid_frequency) FILTER (WHERE grid_frequency > 1.0)::numeric, 2),
      ROUND(AVG(grid_power_factor) FILTER (WHERE grid_power_factor IS NOT NULL)::numeric, 3)::double precision,
      COUNT(*)::integer,
      COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds THEN dt_s ELSE 0 END), 0)::double precision,
      GREATEST(0, 86400.0 - COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds THEN dt_s ELSE 0 END), 0))::double precision,
      LEAST(100.0, GREATEST(0.0, COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds THEN dt_s ELSE 0 END), 0) / 86400.0 * 100.0))::double precision,
      COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND s_valid AND prev_s_valid THEN dt_s ELSE 0 END), 0)::double precision,
      COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN dt_s ELSE 0 END), 0)::double precision,
      LEAST(100.0, GREATEST(0.0, COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND s_valid AND prev_s_valid THEN dt_s ELSE 0 END), 0) / 86400.0 * 100.0))::double precision,
      LEAST(100.0, GREATEST(0.0, COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN dt_s ELSE 0 END), 0) / 86400.0 * 100.0))::double precision,
      COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND s_valid AND prev_s_valid THEN ((prev_s_w + s_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision,
      COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN ((prev_ac_w + ac_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision,
      COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN ((prev_kseb_w + kseb_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision,
      COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN ((prev_inv_w + inv_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision,
      0.0,
      COALESCE(SUM(ac_nl_step), 0)::double precision,
      COALESCE(SUM(ac_op_step), 0)::double precision,
      COALESCE(SUM(ac_pk_step), 0)::double precision,
      COALESCE(SUM(kseb_nl_step), 0)::double precision,
      COALESCE(SUM(kseb_op_step), 0)::double precision,
      COALESCE(SUM(kseb_pk_step), 0)::double precision,
      AVG(chip_temp_c)::double precision,
      COALESCE(MAX(chip_temp_peak_c), MAX(chip_temp_c))::double precision,
      MIN(free_heap) FILTER (WHERE free_heap > 0),
      COUNT(*) FILTER (WHERE dt_s > p_max_gap_seconds)::integer,
      COALESCE(MAX(dt_s) FILTER (WHERE dt_s > p_max_gap_seconds), 0)::double precision,
      COUNT(*) FILTER (WHERE (boot_id IS NOT NULL AND prev_boot_id IS NOT NULL AND boot_id <> prev_boot_id) OR (uptime_s IS NOT NULL AND prev_uptime_s IS NOT NULL AND uptime_s < prev_uptime_s))::integer,
      MIN(created_at),
      MAX(created_at),
      v_raw_count,
      v_bucket_count,
      now(),
      'raw_rollup'
    FROM with_tod
    ON CONFLICT (device_id, telemetry_date)
    DO UPDATE SET
      solar_voltage_avg = EXCLUDED.solar_voltage_avg,
      solar_voltage_max = EXCLUDED.solar_voltage_max,
      solar_current_avg = EXCLUDED.solar_current_avg,
      solar_current_max = EXCLUDED.solar_current_max,
      solar_power_avg = EXCLUDED.solar_power_avg,
      solar_power_max = EXCLUDED.solar_power_max,
      battery_voltage_avg = EXCLUDED.battery_voltage_avg,
      battery_voltage_min = EXCLUDED.battery_voltage_min,
      battery_voltage_max = EXCLUDED.battery_voltage_max,
      battery_current_avg = EXCLUDED.battery_current_avg,
      battery_current_max = EXCLUDED.battery_current_max,
      battery_power_avg = EXCLUDED.battery_power_avg,
      battery_power_max = EXCLUDED.battery_power_max,
      wifi_rssi_avg = EXCLUDED.wifi_rssi_avg,
      wifi_rssi_min = EXCLUDED.wifi_rssi_min,
      grid_voltage_avg = EXCLUDED.grid_voltage_avg,
      grid_voltage_max = EXCLUDED.grid_voltage_max,
      grid_current_avg = EXCLUDED.grid_current_avg,
      grid_current_max = EXCLUDED.grid_current_max,
      grid_power_avg = EXCLUDED.grid_power_avg,
      grid_power_max = EXCLUDED.grid_power_max,
      grid_frequency_avg = EXCLUDED.grid_frequency_avg,
      grid_power_factor_avg = EXCLUDED.grid_power_factor_avg,
      sample_count = EXCLUDED.sample_count,
      covered_seconds = EXCLUDED.covered_seconds,
      missing_seconds = EXCLUDED.missing_seconds,
      coverage_pct = EXCLUDED.coverage_pct,
      solar_covered_seconds = EXCLUDED.solar_covered_seconds,
      ac_covered_seconds = EXCLUDED.ac_covered_seconds,
      solar_coverage_pct = EXCLUDED.solar_coverage_pct,
      ac_coverage_pct = EXCLUDED.ac_coverage_pct,
      solar_kwh = EXCLUDED.solar_kwh,
      ac_total_kwh = EXCLUDED.ac_total_kwh,
      kseb_grid_kwh = EXCLUDED.kseb_grid_kwh,
      inverter_ac_kwh = EXCLUDED.inverter_ac_kwh,
      unknown_ac_kwh = EXCLUDED.unknown_ac_kwh,
      ac_nl_kwh = EXCLUDED.ac_nl_kwh,
      ac_op_kwh = EXCLUDED.ac_op_kwh,
      ac_pk_kwh = EXCLUDED.ac_pk_kwh,
      kseb_nl_kwh = EXCLUDED.kseb_nl_kwh,
      kseb_op_kwh = EXCLUDED.kseb_op_kwh,
      kseb_pk_kwh = EXCLUDED.kseb_pk_kwh,
      chip_temp_avg_c = EXCLUDED.chip_temp_avg_c,
      chip_temp_peak_c = EXCLUDED.chip_temp_peak_c,
      min_free_heap = EXCLUDED.min_free_heap,
      gap_count = EXCLUDED.gap_count,
      max_outage_seconds = EXCLUDED.max_outage_seconds,
      reboot_count = EXCLUDED.reboot_count,
      first_reading_at = EXCLUDED.first_reading_at,
      last_reading_at = EXCLUDED.last_reading_at,
      archive_raw_count = EXCLUDED.archive_raw_count,
      archive_bucket_count = EXCLUDED.archive_bucket_count,
      archive_verified_at = EXCLUDED.archive_verified_at,
      source_kind = EXCLUDED.source_kind;

    v_days_archived := v_days_archived + 1;

    -- 3. Strict verification before deleting any raw row
    SELECT archive_raw_count, archive_bucket_count
      INTO v_verify_daily_raw, v_verify_daily_buckets
    FROM public.telemetry_daily
    WHERE device_id = v_rec.device_id
      AND telemetry_date = v_rec.day_date;

    SELECT COUNT(*)::integer INTO v_verify_5min_count
    FROM public.telemetry_5min
    WHERE device_id = v_rec.device_id
      AND telemetry_date = v_rec.day_date;

    v_deleted := 0;
    IF v_verify_daily_raw = v_raw_count
       AND v_verify_daily_buckets > 0
       AND v_verify_5min_count = v_verify_daily_buckets THEN
      DELETE FROM public.telemetry_data
      WHERE device_id = v_rec.device_id
        AND created_at >= v_from
        AND created_at < v_to;
      GET DIAGNOSTICS v_deleted = ROW_COUNT;

      UPDATE public.telemetry_daily
      SET raw_purged_at = now()
      WHERE device_id = v_rec.device_id
        AND telemetry_date = v_rec.day_date;

      v_total_deleted := v_total_deleted + v_deleted;
      v_days_purged := v_days_purged + 1;
    END IF;

    v_results := v_results || jsonb_build_object(
      'device_id', v_rec.device_id,
      'date', v_rec.day_date,
      'raw_count', v_raw_count,
      'buckets_5min', v_verify_5min_count,
      'deleted_rows', v_deleted
    );
  END LOOP;

  RETURN jsonb_build_object(
    'cutoff_ist_date', v_cutoff_date,
    'days_archived', v_days_archived,
    'days_purged', v_days_purged,
    'total_raw_deleted', v_total_deleted,
    'details', v_results
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.archive_and_prune_telemetry(integer, text, double precision, integer) FROM PUBLIC, anon, authenticated;

-- Keep legacy cron entry point working cleanly by delegating to archive_and_prune_telemetry(1).
CREATE OR REPLACE FUNCTION public.aggregate_yesterday_telemetry()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  PERFORM public.archive_and_prune_telemetry(1);
END;
$function$;

REVOKE ALL ON FUNCTION public.aggregate_yesterday_telemetry() FROM PUBLIC, anon, authenticated;

-- Activate nightly pg_cron job at 00:05 IST (18:35 UTC) to roll up + verify + delete completed days.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobid = 1) THEN
    PERFORM cron.alter_job(
      job_id := 1,
      schedule := '35 18 * * *',
      command := 'SELECT public.archive_and_prune_telemetry(1);',
      active := true
    );
  ELSE
    PERFORM cron.schedule(
      'aggregate-daily-telemetry',
      '35 18 * * *',
      'SELECT public.archive_and_prune_telemetry(1);'
    );
  END IF;
END $$;
