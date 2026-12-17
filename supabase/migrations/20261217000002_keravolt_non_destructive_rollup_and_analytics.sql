-- Local archive of migration 2 applied on Supabase project bhnvknbfimtalosfczcf
-- (keravolt_non_destructive_rollup_and_analytics)
-- Includes ToD boundary splitting (_keravolt_tod_slot, _keravolt_split_tod_kwh),
-- non-destructive aggregate_yesterday_telemetry(), and upgraded get_energy_analytics().

CREATE OR REPLACE FUNCTION public._keravolt_tod_slot(p_ts_local timestamp without time zone)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT CASE
    WHEN EXTRACT(HOUR FROM p_ts_local) >= 6 AND EXTRACT(HOUR FROM p_ts_local) < 18 THEN 'nl'
    WHEN EXTRACT(HOUR FROM p_ts_local) >= 18 AND EXTRACT(HOUR FROM p_ts_local) < 22 THEN 'pk'
    ELSE 'op'
  END;
$function$;

CREATE OR REPLACE FUNCTION public._keravolt_split_tod_kwh(
  p_t1 timestamp with time zone,
  p_t2 timestamp with time zone,
  p_p1 double precision,
  p_p2 double precision,
  p_tz text DEFAULT 'Asia/Kolkata'::text
)
RETURNS TABLE(nl_kwh double precision, op_kwh double precision, pk_kwh double precision)
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH loc AS (
    SELECT
      (p_t1 AT TIME ZONE p_tz) AS t1_l,
      (p_t2 AT TIME ZONE p_tz) AS t2_l,
      EXTRACT(EPOCH FROM (p_t2 - p_t1))::double precision AS dt_s
  ),
  bounds AS (
    SELECT
      t1_l,
      t2_l,
      dt_s,
      (
        SELECT MIN(b)
        FROM (VALUES
          ((t1_l::date + TIME '06:00:00')),
          ((t1_l::date + TIME '18:00:00')),
          ((t1_l::date + TIME '22:00:00')),
          (((t1_l::date + 1) + TIME '00:00:00')),
          (((t1_l::date + 1) + TIME '06:00:00')),
          (((t1_l::date + 1) + TIME '18:00:00')),
          (((t1_l::date + 1) + TIME '22:00:00'))
        ) AS c(b)
        WHERE b > t1_l AND b < t2_l
      ) AS t_cut
    FROM loc
  ),
  segs AS (
    SELECT
      public._keravolt_tod_slot(t1_l) AS slot,
      CASE
        WHEN dt_s <= 0 THEN 0.0
        WHEN t_cut IS NULL THEN ((p_p1 + p_p2) * 0.5) * dt_s / 3600000.0
        ELSE (
          ((p_p1 + (p_p1 + (p_p2 - p_p1) * (EXTRACT(EPOCH FROM (t_cut - t1_l)) / dt_s))) * 0.5)
          * EXTRACT(EPOCH FROM (t_cut - t1_l)) / 3600000.0
        )
      END AS kwh
    FROM bounds
    UNION ALL
    SELECT
      public._keravolt_tod_slot(t_cut) AS slot,
      (
        (((p_p1 + (p_p2 - p_p1) * (EXTRACT(EPOCH FROM (t_cut - t1_l)) / dt_s)) + p_p2) * 0.5)
        * EXTRACT(EPOCH FROM (t2_l - t_cut)) / 3600000.0
      ) AS kwh
    FROM bounds
    WHERE t_cut IS NOT NULL AND dt_s > 0
  )
  SELECT
    COALESCE(SUM(kwh) FILTER (WHERE slot = 'nl'), 0.0)::double precision AS nl_kwh,
    COALESCE(SUM(kwh) FILTER (WHERE slot = 'op'), 0.0)::double precision AS op_kwh,
    COALESCE(SUM(kwh) FILTER (WHERE slot = 'pk'), 0.0)::double precision AS pk_kwh
  FROM segs;
$function$;

CREATE OR REPLACE FUNCTION public.aggregate_yesterday_telemetry()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_yesterday date;
  v_from timestamptz;
  v_to timestamptz;
  v_max_gap integer := 30;
  v_kseb_threshold double precision := 230.0;
BEGIN
  v_yesterday := (now() AT TIME ZONE 'Asia/Kolkata')::date - 1;
  v_from := (v_yesterday::timestamp AT TIME ZONE 'Asia/Kolkata');
  v_to := ((v_yesterday + 1)::timestamp AT TIME ZONE 'Asia/Kolkata');

  WITH dedup AS (
    SELECT DISTINCT ON (device_id, created_at)
      device_id,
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
        WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) >= v_kseb_threshold
        THEN GREATEST(COALESCE(ABS(grid_power), 0), 0)::double precision
        ELSE 0.0
      END AS kseb_w,
      CASE
        WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0 AND COALESCE(grid_voltage, 0) < v_kseb_threshold
        THEN GREATEST(COALESCE(ABS(grid_power), 0), 0)::double precision
        ELSE 0.0
      END AS inv_w,
      (grid_power IS NOT NULL AND grid_voltage IS NOT NULL) AS ac_valid
    FROM public.telemetry_data
    WHERE created_at >= v_from AND created_at < v_to
    ORDER BY device_id, created_at ASC, id DESC
  ),
  stepped AS (
    SELECT
      *,
      LAG(created_at) OVER (PARTITION BY device_id ORDER BY created_at) AS prev_at,
      EXTRACT(EPOCH FROM (created_at - LAG(created_at) OVER (PARTITION BY device_id ORDER BY created_at)))::double precision AS dt_s,
      LAG(s_w) OVER (PARTITION BY device_id ORDER BY created_at) AS prev_s_w,
      LAG(s_valid) OVER (PARTITION BY device_id ORDER BY created_at) AS prev_s_valid,
      LAG(ac_w) OVER (PARTITION BY device_id ORDER BY created_at) AS prev_ac_w,
      LAG(kseb_w) OVER (PARTITION BY device_id ORDER BY created_at) AS prev_kseb_w,
      LAG(inv_w) OVER (PARTITION BY device_id ORDER BY created_at) AS prev_inv_w,
      LAG(ac_valid) OVER (PARTITION BY device_id ORDER BY created_at) AS prev_ac_valid,
      LAG(boot_id) OVER (PARTITION BY device_id ORDER BY created_at) AS prev_boot_id,
      LAG(uptime_s) OVER (PARTITION BY device_id ORDER BY created_at) AS prev_uptime_s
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
      s.prev_at, s.created_at, s.prev_ac_w, s.ac_w, 'Asia/Kolkata'
    ) ac_t ON (s.prev_at IS NOT NULL AND s.dt_s > 0 AND s.dt_s <= v_max_gap AND s.ac_valid AND s.prev_ac_valid)
    LEFT JOIN LATERAL public._keravolt_split_tod_kwh(
      s.prev_at, s.created_at, s.prev_kseb_w, s.kseb_w, 'Asia/Kolkata'
    ) ks_t ON (s.prev_at IS NOT NULL AND s.dt_s > 0 AND s.dt_s <= v_max_gap AND s.ac_valid AND s.prev_ac_valid)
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
    solar_kwh, ac_total_kwh, kseb_grid_kwh, inverter_ac_kwh,
    ac_nl_kwh, ac_op_kwh, ac_pk_kwh, kseb_nl_kwh, kseb_op_kwh, kseb_pk_kwh,
    chip_temp_avg_c, chip_temp_peak_c, min_free_heap, gap_count, max_outage_seconds, reboot_count, source_kind
  )
  SELECT
    device_id,
    v_yesterday,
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
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= v_max_gap THEN dt_s ELSE 0 END), 0)::double precision,
    GREATEST(0, 86400.0 - COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= v_max_gap THEN dt_s ELSE 0 END), 0))::double precision,
    LEAST(100.0, GREATEST(0.0, COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= v_max_gap THEN dt_s ELSE 0 END), 0) / 86400.0 * 100.0))::double precision,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= v_max_gap AND s_valid AND prev_s_valid THEN ((prev_s_w + s_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= v_max_gap AND ac_valid AND prev_ac_valid THEN ((prev_ac_w + ac_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= v_max_gap AND ac_valid AND prev_ac_valid THEN ((prev_kseb_w + kseb_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= v_max_gap AND ac_valid AND prev_ac_valid THEN ((prev_inv_w + inv_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision,
    COALESCE(SUM(ac_nl_step), 0)::double precision,
    COALESCE(SUM(ac_op_step), 0)::double precision,
    COALESCE(SUM(ac_pk_step), 0)::double precision,
    COALESCE(SUM(kseb_nl_step), 0)::double precision,
    COALESCE(SUM(kseb_op_step), 0)::double precision,
    COALESCE(SUM(kseb_pk_step), 0)::double precision,
    AVG(chip_temp_c)::double precision,
    COALESCE(MAX(chip_temp_peak_c), MAX(chip_temp_c))::double precision,
    MIN(free_heap) FILTER (WHERE free_heap > 0),
    COUNT(*) FILTER (WHERE dt_s > v_max_gap)::integer,
    COALESCE(MAX(dt_s) FILTER (WHERE dt_s > v_max_gap), 0)::double precision,
    COUNT(*) FILTER (WHERE (boot_id IS NOT NULL AND prev_boot_id IS NOT NULL AND boot_id <> prev_boot_id) OR (uptime_s IS NOT NULL AND prev_uptime_s IS NOT NULL AND uptime_s < prev_uptime_s))::integer,
    'raw_rollup'
  FROM with_tod
  GROUP BY device_id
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
    solar_kwh = EXCLUDED.solar_kwh,
    ac_total_kwh = EXCLUDED.ac_total_kwh,
    kseb_grid_kwh = EXCLUDED.kseb_grid_kwh,
    inverter_ac_kwh = EXCLUDED.inverter_ac_kwh,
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
    source_kind = EXCLUDED.source_kind;

  -- Preserve historical raw telemetry rows in public.telemetry_data.
END;
$function$;

REVOKE ALL ON FUNCTION public.aggregate_yesterday_telemetry() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_energy_analytics(
  p_device_id text,
  p_from timestamp with time zone,
  p_to timestamp with time zone DEFAULT timezone('utc'::text, now()),
  p_kseb_threshold double precision DEFAULT 230.0,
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
    GREATEST(COALESCE(ABS(solar_power), 0), 0)::double precision AS s_w,
    CASE WHEN solar_voltage IS NOT NULL THEN GREATEST(solar_voltage, 0)::double precision ELSE NULL END AS s_v,
    CASE WHEN solar_current IS NOT NULL THEN ABS(solar_current)::double precision ELSE NULL END AS s_i,
    CASE WHEN battery_voltage IS NOT NULL AND battery_voltage > 0.5 THEN battery_voltage::double precision ELSE NULL END AS b_v,
    CASE
      WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0
      THEN GREATEST(COALESCE(ABS(grid_power), 0), 0)::double precision
      ELSE 0.0
    END AS ac_w,
    CASE
      WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) >= p_kseb_threshold
      THEN GREATEST(COALESCE(ABS(grid_power), 0), 0)::double precision
      ELSE 0.0
    END AS kseb_w,
    CASE
      WHEN COALESCE(grid_available, TRUE)
       AND COALESCE(grid_voltage, 0) > 5.0
       AND COALESCE(grid_voltage, 0) < p_kseb_threshold
      THEN GREATEST(COALESCE(ABS(grid_power), 0), 0)::double precision
      ELSE 0.0
    END AS inv_w,
    CASE
      WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0
      THEN grid_voltage::double precision
      ELSE NULL
    END AS ac_v,
    CASE
      WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0 AND grid_current IS NOT NULL
      THEN GREATEST(grid_current, 0)::double precision
      ELSE NULL
    END AS ac_i,
    CASE
      WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0 AND grid_frequency IS NOT NULL AND grid_frequency > 1.0
      THEN grid_frequency::double precision
      ELSE NULL
    END AS ac_hz,
    CASE
      WHEN COALESCE(grid_available, TRUE) AND COALESCE(grid_voltage, 0) > 5.0 AND grid_power_factor IS NOT NULL AND grid_power_factor >= 0 AND grid_power_factor <= 1.05
      THEN grid_power_factor::double precision
      ELSE NULL
    END AS ac_pf,
    wifi_rssi,
    CASE WHEN free_heap IS NOT NULL AND free_heap > 0 THEN free_heap ELSE NULL END AS f_heap,
    uptime_s,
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
    CASE
      WHEN (diagnostics->>'solar_session_kwh') ~ '^-?[0-9]+(\.[0-9]+)?$'
      THEN GREATEST((diagnostics->>'solar_session_kwh')::double precision, 0)
      ELSE NULL
    END AS fw_solar_sess_kwh,
    CASE
      WHEN (diagnostics->>'ac_session_kwh') ~ '^-?[0-9]+(\.[0-9]+)?$'
      THEN GREATEST((diagnostics->>'ac_session_kwh')::double precision, 0)
      ELSE NULL
    END AS fw_ac_sess_kwh,
    (solar_power IS NOT NULL) AS s_valid,
    (solar_voltage IS NOT NULL) AS sv_valid,
    (battery_voltage IS NOT NULL AND battery_voltage > 0.5) AS bv_valid,
    (grid_voltage IS NOT NULL AND grid_power IS NOT NULL) AS ac_valid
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
    LAG(s_w) OVER (ORDER BY created_at) AS prev_s_w,
    LAG(s_v) OVER (ORDER BY created_at) AS prev_s_v,
    LAG(s_i) OVER (ORDER BY created_at) AS prev_s_i,
    LAG(ac_w) OVER (ORDER BY created_at) AS prev_ac_w,
    LAG(kseb_w) OVER (ORDER BY created_at) AS prev_kseb_w,
    LAG(inv_w) OVER (ORDER BY created_at) AS prev_inv_w,
    LAG(s_valid) OVER (ORDER BY created_at) AS prev_s_valid,
    LAG(ac_valid) OVER (ORDER BY created_at) AS prev_ac_valid,
    LAG(boot_id) OVER (ORDER BY created_at) AS prev_boot_id,
    LAG(uptime_s) OVER (ORDER BY created_at) AS prev_uptime_s,
    LAG(fw_solar_sess_kwh) OVER (ORDER BY created_at) AS prev_fw_solar,
    LAG(fw_ac_sess_kwh) OVER (ORDER BY created_at) AS prev_fw_ac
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
    MIN(b_v)::double precision AS battery_min_v,
    MAX(b_v)::double precision AS battery_max_v,
    AVG(ac_v)::double precision AS avg_ac_v,
    MIN(ac_v)::double precision AS ac_min_v,
    MAX(ac_v)::double precision AS ac_max_v,
    AVG(ac_hz)::double precision AS ac_avg_hz,
    AVG(ac_pf)::double precision AS ac_avg_pf,
    AVG(ac_i)::double precision AS ac_avg_current_a,
    MAX(ac_i)::double precision AS ac_peak_current_a,
    AVG(wifi_rssi)::double precision AS wifi_rssi_avg,
    MIN(wifi_rssi)::integer AS wifi_rssi_min,
    AVG(chip_temp_c)::double precision AS chip_temp_avg_c,
    MIN(chip_temp_c)::double precision AS chip_temp_min_c,
    COALESCE(MAX(chip_temp_peak_c), MAX(chip_temp_c))::double precision AS chip_temp_peak_c,
    MIN(f_heap)::integer AS min_free_heap,
    CASE WHEN COUNT(*) > 0 THEN COUNT(*) FILTER (WHERE s_valid)::double precision / COUNT(*) * 100.0 ELSE 0.0 END AS solar_valid_pct,
    CASE WHEN COUNT(*) > 0 THEN COUNT(*) FILTER (WHERE sv_valid)::double precision / COUNT(*) * 100.0 ELSE 0.0 END AS solar_voltage_valid_pct,
    CASE WHEN COUNT(*) > 0 THEN COUNT(*) FILTER (WHERE bv_valid)::double precision / COUNT(*) * 100.0 ELSE 0.0 END AS battery_valid_pct,
    CASE WHEN COUNT(*) > 0 THEN COUNT(*) FILTER (WHERE ac_valid)::double precision / COUNT(*) * 100.0 ELSE 0.0 END AS pzem_valid_pct,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND s_valid AND prev_s_valid THEN ((prev_s_w + s_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS solar_kwh,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN ((prev_ac_w + ac_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS ac_total_kwh,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN ((prev_kseb_w + kseb_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS kseb_grid_kwh,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND ac_valid AND prev_ac_valid THEN ((prev_inv_w + inv_w) * 0.5) * dt_s / 3600000.0 ELSE 0 END), 0)::double precision AS inverter_ac_kwh,
    COALESCE(SUM(ac_nl_step), 0)::double precision AS ac_nl_kwh,
    COALESCE(SUM(ac_op_step), 0)::double precision AS ac_op_kwh,
    COALESCE(SUM(ac_pk_step), 0)::double precision AS ac_pk_kwh,
    COALESCE(SUM(kseb_nl_step), 0)::double precision AS kseb_nl_kwh,
    COALESCE(SUM(kseb_op_step), 0)::double precision AS kseb_op_kwh,
    COALESCE(SUM(kseb_pk_step), 0)::double precision AS kseb_pk_kwh,
    SUM(
      CASE
        WHEN dt_s > 0 AND dt_s <= (p_max_gap_seconds * 4)
         AND fw_solar_sess_kwh IS NOT NULL AND prev_fw_solar IS NOT NULL
         AND fw_solar_sess_kwh >= prev_fw_solar
         AND NOT ((boot_id IS NOT NULL AND prev_boot_id IS NOT NULL AND boot_id <> prev_boot_id) OR (uptime_s IS NOT NULL AND prev_uptime_s IS NOT NULL AND uptime_s < prev_uptime_s))
        THEN fw_solar_sess_kwh - prev_fw_solar
        ELSE NULL
      END
    )::double precision AS firmware_solar_kwh,
    SUM(
      CASE
        WHEN dt_s > 0 AND dt_s <= (p_max_gap_seconds * 4)
         AND fw_ac_sess_kwh IS NOT NULL AND prev_fw_ac IS NOT NULL
         AND fw_ac_sess_kwh >= prev_fw_ac
         AND NOT ((boot_id IS NOT NULL AND prev_boot_id IS NOT NULL AND boot_id <> prev_boot_id) OR (uptime_s IS NOT NULL AND prev_uptime_s IS NOT NULL AND uptime_s < prev_uptime_s))
        THEN fw_ac_sess_kwh - prev_fw_ac
        ELSE NULL
      END
    )::double precision AS firmware_ac_kwh,
    COALESCE(SUM(
      CASE
        WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND s_valid AND prev_s_valid
         AND (COALESCE(s_v, 0) > 5.0 OR COALESCE(s_i, 0) > 0.05) AND (COALESCE(prev_s_v, 0) > 5.0 OR COALESCE(prev_s_i, 0) > 0.05)
        THEN dt_s
        WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds AND s_valid AND prev_s_valid
         AND ((COALESCE(s_v, 0) > 5.0 OR COALESCE(s_i, 0) > 0.05) OR (COALESCE(prev_s_v, 0) > 5.0 OR COALESCE(prev_s_i, 0) > 0.05))
        THEN dt_s * 0.5
        ELSE 0
      END
    ), 0)::double precision / 3600.0 AS solar_uptime_hours,
    COALESCE(SUM(CASE WHEN dt_s > 0 AND dt_s <= p_max_gap_seconds THEN dt_s ELSE 0 END), 0)::double precision AS covered_seconds,
    COUNT(*) FILTER (WHERE dt_s > p_max_gap_seconds)::bigint AS gap_count,
    COALESCE(MAX(dt_s) FILTER (WHERE dt_s > p_max_gap_seconds), 0)::double precision AS longest_gap_seconds,
    COUNT(*) FILTER (WHERE (boot_id IS NOT NULL AND prev_boot_id IS NOT NULL AND boot_id <> prev_boot_id) OR (uptime_s IS NOT NULL AND prev_uptime_s IS NOT NULL AND uptime_s < prev_uptime_s))::integer AS reboot_count
  FROM with_tod
),
daily_fb AS (
  SELECT row_to_json(td) AS daily_row
  FROM public.telemetry_daily td
  WHERE td.device_id = p_device_id
    AND (p_to - p_from) <= interval '36 hours'
    AND td.telemetry_date = (p_from AT TIME ZONE p_tz)::date
  LIMIT 1
)
SELECT jsonb_build_object(
  'total_readings', agg.total_readings,
  'first_reading_at', agg.first_reading_at,
  'last_reading_at', agg.last_reading_at,
  'solar_kwh', agg.solar_kwh,
  'ac_total_kwh', agg.ac_total_kwh,
  'kseb_grid_kwh', agg.kseb_grid_kwh,
  'inverter_ac_kwh', agg.inverter_ac_kwh,
  'ac_nl_kwh', agg.ac_nl_kwh,
  'ac_op_kwh', agg.ac_op_kwh,
  'ac_pk_kwh', agg.ac_pk_kwh,
  'kseb_nl_kwh', agg.kseb_nl_kwh,
  'kseb_op_kwh', agg.kseb_op_kwh,
  'kseb_pk_kwh', agg.kseb_pk_kwh,
  'firmware_solar_kwh', agg.firmware_solar_kwh,
  'firmware_ac_kwh', agg.firmware_ac_kwh,
  'solar_uptime_hours', agg.solar_uptime_hours,
  'peak_solar_w', agg.peak_solar_w,
  'avg_solar_w', CASE WHEN agg.covered_seconds > 0 THEN (agg.solar_kwh * 3600000.0) / agg.covered_seconds ELSE 0 END,
  'peak_kseb_w', agg.peak_kseb_w,
  'peak_inverter_w', agg.peak_inverter_w,
  'peak_ac_w', agg.peak_ac_w,
  'avg_ac_w', CASE WHEN agg.covered_seconds > 0 THEN (agg.ac_total_kwh * 3600000.0) / agg.covered_seconds ELSE 0 END,
  'avg_battery_v', agg.avg_battery_v,
  'battery_min_v', agg.battery_min_v,
  'battery_max_v', agg.battery_max_v,
  'avg_ac_v', agg.avg_ac_v,
  'ac_min_v', agg.ac_min_v,
  'ac_max_v', agg.ac_max_v,
  'ac_avg_hz', agg.ac_avg_hz,
  'ac_avg_pf', agg.ac_avg_pf,
  'ac_avg_current_a', agg.ac_avg_current_a,
  'ac_peak_current_a', agg.ac_peak_current_a,
  'wifi_rssi_avg', agg.wifi_rssi_avg,
  'wifi_rssi_min', agg.wifi_rssi_min,
  'chip_temp_avg_c', agg.chip_temp_avg_c,
  'chip_temp_min_c', agg.chip_temp_min_c,
  'chip_temp_peak_c', agg.chip_temp_peak_c,
  'min_free_heap', agg.min_free_heap,
  'solar_valid_pct', agg.solar_valid_pct,
  'solar_voltage_valid_pct', agg.solar_voltage_valid_pct,
  'battery_valid_pct', agg.battery_valid_pct,
  'pzem_valid_pct', agg.pzem_valid_pct,
  'covered_seconds', agg.covered_seconds,
  'missing_seconds', GREATEST(0, EXTRACT(EPOCH FROM (p_to - p_from)) - agg.covered_seconds),
  'coverage_pct', CASE
    WHEN EXTRACT(EPOCH FROM (p_to - p_from)) > 0
    THEN LEAST(100.0, GREATEST(0.0, (agg.covered_seconds / EXTRACT(EPOCH FROM (p_to - p_from))) * 100.0))
    ELSE 0.0
  END,
  'gap_count', agg.gap_count,
  'longest_gap_seconds', agg.longest_gap_seconds,
  'reboot_count', agg.reboot_count,
  'daily_summary', (SELECT daily_row FROM daily_fb)
)
FROM agg;
$function$;

REVOKE ALL ON FUNCTION public.get_energy_analytics(text, timestamp with time zone, timestamp with time zone, double precision, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_energy_analytics(text, timestamp with time zone, timestamp with time zone, double precision, integer, text) TO authenticated;
