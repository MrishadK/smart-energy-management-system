// Strongly typed parser for ESP32 V6.2 diagnostics JSONB and BLE health payloads.

double? _d(dynamic v) {
  if (v is num) {
    final d = v.toDouble();
    return d.isFinite ? d : null;
  }
  if (v is String) {
    final d = double.tryParse(v.trim());
    return (d != null && d.isFinite) ? d : null;
  }
  return null;
}

int? _i(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.isFinite ? v.toInt() : null;
  if (v is String) return int.tryParse(v.trim());
  return null;
}

bool? _b(dynamic v) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) {
    final s = v.trim().toLowerCase();
    if (s == 'true' || s == '1') return true;
    if (s == 'false' || s == '0') return false;
  }
  return null;
}

String? _s(dynamic v) {
  if (v == null) return null;
  final str = v.toString().trim();
  return str.isEmpty ? null : str;
}

class V6Diagnostics {
  // System & MCU
  final String? bootId;
  final int? bootCount;
  final int? resetReason;
  final int? cpuMhz;
  final int? sequence;
  final int? uptimeS;
  final int? freeHeap;
  final int? minFreeHeap;
  final int? largestFreeBlock;
  final String? firmwareVersion;
  final bool diagnosticsSchemaActive;

  // Sampling scheduler
  final double? sampleHz;
  final double? peakSampleHz;
  final double? sampleWorkMs;
  final double? samplePeakWorkMs;
  final double? sampleIntervalMs;
  final int? sampleAgeMs;
  final int? telemetryTargetMs;

  // Thermal (ESP32 internal uncalibrated estimate)
  final double? chipTemperatureC;
  final double? chipTemperaturePeakC;
  final bool chipTemperatureEstimated;

  // Wi-Fi & Cloud upload health
  final String? wifiSsid;
  final String? wifiProfile;
  final int? wifiChannel;
  final int? wifiRssi;
  final int? wifiGotIpCount;
  final int? wifiLostIpCount;
  final int? wifiDisconnectCount;
  final int? wifiDisconnectReason;
  final int? wifiRecoverySwitches;
  final int? httpFailures;
  final int? httpGetCode;
  final int? httpPostCode;
  final int? postDurationMs;
  final double? postPeakPayloadBytesPerS;
  final int? cloudMaxUploadGapMs;
  final int? cloudLastUploadAgeMs;

  // MQTT status (disabled by default in V6.2)
  final bool? mqttEnabled;
  final int? mqttFailures;
  final int? mqttLastError;
  final int? mqttReconnects;
  final bool? mqttNetworkPaused;
  final int? mqttPlannedPauses;
  final int? mqttPublishFailures;
  final int? mqttLastPublishAgeMs;

  // Software AC source classification evidence
  final String? acSource;
  final bool? acSourceConfirmed;
  final String? acSourceMethod;
  final String? acSourceReason;
  final double? acSourceReferenceV;
  final double? acSourceVoltageSdV;
  final double? acSourceVoltageMedianV;
  final double? acSourceFrequencySdHz;
  final double? acSourceAgreementPct;
  final int? acSourceStableSamples;
  final int? acSourceWindowSamples;
  final double? acSourceBatterySagEvidence;

  // Solar voltage divider sensor
  final double? solarAdcV;
  final double? solarAdcMedianMv;
  final double? solarAdcSpreadMv;
  final String? solarFault;
  final bool? solarSensorValid;
  final int? solarInvalidCount;
  final double? solarVoltageMultiplier;
  final double? solarPeakW;
  final double? solarSessionKwh;
  final double? solarLifetimeKwh;

  // Battery voltage divider sensor
  final double? batteryAdcV;
  final double? batteryAdcMedianMv;
  final double? batteryAdcSpreadMv;
  final bool? batteryAdcNoisy;
  final bool? batterySensorValid;
  final int? batteryInvalidCount;
  final double? batteryVoltageMultiplier;

  // ACS712 current sensor
  final double? currentAdcV;
  final double? currentAdcMedianMv;
  final double? currentAdcSpreadMv;
  final double? currentAdcIqrMv;
  final bool? currentAdcNoisy;
  final bool? currentSensorValid;
  final int? currentInvalidCount;
  final int? currentInvalidStreak;
  final int? currentLastGoodAgeMs;
  final String? currentFault;
  final double? currentUnfilteredA;
  final double? currentZeroV;
  final double? currentSensitivityVPerA;

  // PZEM-004T AC sensor
  final bool? pzemSensorValid;
  final int? acInvalidCount;
  final double? gridPeakW;
  final double? acSessionKwh;
  final double? acLifetimeKwh;

  // BLE OTA stats
  final bool? bleOtaActive;
  final int? bleOtaBytes;
  final int? bleOtaTotal;
  final double? bleOtaBytesPerS;
  final double? bleOtaPeakBytesPerS;
  final int? lastBleOtaBytes;
  final double? lastBleOtaAvgBytesPerS;
  final double? lastBleOtaPeakBytesPerS;
  final int? otaFreeSpaceBytes;

  // V6.3 local hotspot Web OTA, BLE subscription & offline LittleFS buffer
  final bool? localApActive;
  final String? localApSsid;
  final int? localApClients;
  final bool? bleSubscribed;
  final bool? offlineFsReady;
  final int? offlinePendingCount;
  final int? offlinePendingBytes;
  final int? offlineFsTotalBytes;
  final int? offlineFsUsedBytes;
  final int? offlineLastFlushCode;

  const V6Diagnostics({
    this.bootId,
    this.bootCount,
    this.resetReason,
    this.cpuMhz,
    this.sequence,
    this.uptimeS,
    this.freeHeap,
    this.minFreeHeap,
    this.largestFreeBlock,
    this.firmwareVersion,
    this.diagnosticsSchemaActive = false,
    this.sampleHz,
    this.peakSampleHz,
    this.sampleWorkMs,
    this.samplePeakWorkMs,
    this.sampleIntervalMs,
    this.sampleAgeMs,
    this.telemetryTargetMs,
    this.chipTemperatureC,
    this.chipTemperaturePeakC,
    this.chipTemperatureEstimated = true,
    this.wifiSsid,
    this.wifiProfile,
    this.wifiChannel,
    this.wifiRssi,
    this.wifiGotIpCount,
    this.wifiLostIpCount,
    this.wifiDisconnectCount,
    this.wifiDisconnectReason,
    this.wifiRecoverySwitches,
    this.httpFailures,
    this.httpGetCode,
    this.httpPostCode,
    this.postDurationMs,
    this.postPeakPayloadBytesPerS,
    this.cloudMaxUploadGapMs,
    this.cloudLastUploadAgeMs,
    this.mqttEnabled,
    this.mqttFailures,
    this.mqttLastError,
    this.mqttReconnects,
    this.mqttNetworkPaused,
    this.mqttPlannedPauses,
    this.mqttPublishFailures,
    this.mqttLastPublishAgeMs,
    this.acSource,
    this.acSourceConfirmed,
    this.acSourceMethod,
    this.acSourceReason,
    this.acSourceReferenceV,
    this.acSourceVoltageSdV,
    this.acSourceVoltageMedianV,
    this.acSourceFrequencySdHz,
    this.acSourceAgreementPct,
    this.acSourceStableSamples,
    this.acSourceWindowSamples,
    this.acSourceBatterySagEvidence,
    this.solarAdcV,
    this.solarAdcMedianMv,
    this.solarAdcSpreadMv,
    this.solarFault,
    this.solarSensorValid,
    this.solarInvalidCount,
    this.solarVoltageMultiplier,
    this.solarPeakW,
    this.solarSessionKwh,
    this.solarLifetimeKwh,
    this.batteryAdcV,
    this.batteryAdcMedianMv,
    this.batteryAdcSpreadMv,
    this.batteryAdcNoisy,
    this.batterySensorValid,
    this.batteryInvalidCount,
    this.batteryVoltageMultiplier,
    this.currentAdcV,
    this.currentAdcMedianMv,
    this.currentAdcSpreadMv,
    this.currentAdcIqrMv,
    this.currentAdcNoisy,
    this.currentSensorValid,
    this.currentInvalidCount,
    this.currentInvalidStreak,
    this.currentLastGoodAgeMs,
    this.currentFault,
    this.currentUnfilteredA,
    this.currentZeroV,
    this.currentSensitivityVPerA,
    this.pzemSensorValid,
    this.acInvalidCount,
    this.gridPeakW,
    this.acSessionKwh,
    this.acLifetimeKwh,
    this.bleOtaActive,
    this.bleOtaBytes,
    this.bleOtaTotal,
    this.bleOtaBytesPerS,
    this.bleOtaPeakBytesPerS,
    this.lastBleOtaBytes,
    this.lastBleOtaAvgBytesPerS,
    this.lastBleOtaPeakBytesPerS,
    this.otaFreeSpaceBytes,
    this.localApActive,
    this.localApSsid,
    this.localApClients,
    this.bleSubscribed,
    this.offlineFsReady,
    this.offlinePendingCount,
    this.offlinePendingBytes,
    this.offlineFsTotalBytes,
    this.offlineFsUsedBytes,
    this.offlineLastFlushCode,
  });

  factory V6Diagnostics.fromMap(Map<String, dynamic> m) {
    return V6Diagnostics(
      bootId: _s(m['boot_id']),
      bootCount: _i(m['boot_count']),
      resetReason: _i(m['reset_reason']),
      cpuMhz: _i(m['cpu_mhz']),
      sequence: _i(m['sequence']),
      uptimeS: _i(m['uptime_s']),
      freeHeap: _i(m['free_heap']),
      minFreeHeap: _i(m['min_free_heap']),
      largestFreeBlock: _i(m['largest_free_block']),
      firmwareVersion: _s(m['firmware_version']),
      diagnosticsSchemaActive: _b(m['diagnostics_schema_active']) ?? false,
      sampleHz: _d(m['sample_hz']),
      peakSampleHz: _d(m['peak_sample_hz']),
      sampleWorkMs: _d(m['sample_work_ms']),
      samplePeakWorkMs: _d(m['sample_peak_work_ms']),
      sampleIntervalMs: _d(m['sample_interval_ms']),
      sampleAgeMs: _i(m['sample_age_ms']),
      telemetryTargetMs: _i(m['telemetry_target_ms']),
      chipTemperatureC: _d(m['chip_temperature_c']),
      chipTemperaturePeakC: _d(m['chip_temperature_peak_c']),
      chipTemperatureEstimated: _b(m['chip_temperature_estimated']) ?? true,
      wifiSsid: _s(m['wifi_ssid']),
      wifiProfile: _s(m['wifi_profile']),
      wifiChannel: _i(m['wifi_channel']),
      wifiRssi: _i(m['wifi_rssi']),
      wifiGotIpCount: _i(m['wifi_got_ip_count']),
      wifiLostIpCount: _i(m['wifi_lost_ip_count']),
      wifiDisconnectCount: _i(m['wifi_disconnect_count']),
      wifiDisconnectReason: _i(m['wifi_disconnect_reason']),
      wifiRecoverySwitches: _i(m['wifi_recovery_switches']),
      httpFailures: _i(m['http_failures']),
      httpGetCode: _i(m['http_get_code']),
      httpPostCode: _i(m['http_post_code']),
      postDurationMs: _i(m['post_duration_ms']),
      postPeakPayloadBytesPerS: _d(m['post_peak_payload_bytes_per_s']),
      cloudMaxUploadGapMs: _i(m['cloud_max_upload_gap_ms']),
      cloudLastUploadAgeMs: _i(m['cloud_last_upload_age_ms']),
      mqttEnabled: _b(m['mqtt_enabled']),
      mqttFailures: _i(m['mqtt_failures']),
      mqttLastError: _i(m['mqtt_last_error']),
      mqttReconnects: _i(m['mqtt_reconnects']),
      mqttNetworkPaused: _b(m['mqtt_network_paused']),
      mqttPlannedPauses: _i(m['mqtt_planned_pauses']),
      mqttPublishFailures: _i(m['mqtt_publish_failures']),
      mqttLastPublishAgeMs: _i(m['mqtt_last_publish_age_ms']),
      acSource: _s(m['ac_source']),
      acSourceConfirmed: _b(m['ac_source_confirmed']),
      acSourceMethod: _s(m['ac_source_method']),
      acSourceReason: _s(m['ac_source_reason']),
      acSourceReferenceV: _d(m['ac_source_reference_v']),
      acSourceVoltageSdV: _d(m['ac_source_voltage_sd_v']),
      acSourceVoltageMedianV: _d(m['ac_source_voltage_median_v']),
      acSourceFrequencySdHz: _d(m['ac_source_frequency_sd_hz']),
      acSourceAgreementPct: _d(m['ac_source_agreement_pct']),
      acSourceStableSamples: _i(m['ac_source_stable_samples']),
      acSourceWindowSamples: _i(m['ac_source_window_samples']),
      acSourceBatterySagEvidence: _d(m['ac_source_battery_sag_evidence']),
      solarAdcV: _d(m['solar_adc_v']),
      solarAdcMedianMv: _d(m['solar_adc_median_mv']),
      solarAdcSpreadMv: _d(m['solar_adc_spread_mv']),
      solarFault: _s(m['solar_fault']),
      solarSensorValid: _b(m['solar_sensor_valid']),
      solarInvalidCount: _i(m['solar_invalid_count']),
      solarVoltageMultiplier: _d(m['solar_voltage_multiplier']),
      solarPeakW: _d(m['solar_peak_w']),
      solarSessionKwh: _d(m['solar_session_kwh']),
      solarLifetimeKwh: _d(m['solar_lifetime_kwh']),
      batteryAdcV: _d(m['battery_adc_v']),
      batteryAdcMedianMv: _d(m['battery_adc_median_mv']),
      batteryAdcSpreadMv: _d(m['battery_adc_spread_mv']),
      batteryAdcNoisy: _b(m['battery_adc_noisy']),
      batterySensorValid: _b(m['battery_sensor_valid']),
      batteryInvalidCount: _i(m['battery_invalid_count']),
      batteryVoltageMultiplier: _d(m['battery_voltage_multiplier']),
      currentAdcV: _d(m['current_adc_v']),
      currentAdcMedianMv: _d(m['current_adc_median_mv']),
      currentAdcSpreadMv: _d(m['current_adc_spread_mv']),
      currentAdcIqrMv: _d(m['current_adc_iqr_mv']),
      currentAdcNoisy: _b(m['current_adc_noisy']),
      currentSensorValid: _b(m['current_sensor_valid']),
      currentInvalidCount: _i(m['current_invalid_count']),
      currentInvalidStreak: _i(m['current_invalid_streak']),
      currentLastGoodAgeMs: _i(m['current_last_good_age_ms']),
      currentFault: _s(m['current_fault']),
      currentUnfilteredA: _d(m['current_unfiltered_a']),
      currentZeroV: _d(m['current_zero_v']),
      currentSensitivityVPerA: _d(m['current_sensitivity_v_per_a']),
      pzemSensorValid: _b(m['pzem_sensor_valid']),
      acInvalidCount: _i(m['ac_invalid_count']),
      gridPeakW: _d(m['grid_peak_w']),
      acSessionKwh: _d(m['ac_session_kwh']),
      acLifetimeKwh: _d(m['ac_lifetime_kwh']),
      bleOtaActive: _b(m['ble_ota_active']),
      bleOtaBytes: _i(m['ble_ota_bytes']),
      bleOtaTotal: _i(m['ble_ota_total']),
      bleOtaBytesPerS: _d(m['ble_ota_bytes_per_s']),
      bleOtaPeakBytesPerS: _d(m['ble_ota_peak_bytes_per_s']),
      lastBleOtaBytes: _i(m['last_ble_ota_bytes']),
      lastBleOtaAvgBytesPerS: _d(m['last_ble_ota_avg_bytes_per_s']),
      lastBleOtaPeakBytesPerS: _d(m['last_ble_ota_peak_bytes_per_s']),
      otaFreeSpaceBytes: _i(m['ota_free_space_bytes']),
      localApActive: _b(m['local_ap_active']),
      localApSsid: _s(m['local_ap_ssid']),
      localApClients: _i(m['local_ap_clients']),
      bleSubscribed: _b(m['ble_subscribed']),
      offlineFsReady: _b(m['offline_fs_ready']),
      offlinePendingCount: _i(m['offline_pending_count']),
      offlinePendingBytes: _i(m['offline_pending_bytes']),
      offlineFsTotalBytes: _i(m['offline_fs_total_bytes']),
      offlineFsUsedBytes: _i(m['offline_fs_used_bytes']),
      offlineLastFlushCode: _i(m['offline_last_flush_code']),
    );
  }

  /// Plausible classic ESP32 internal sensor range (-20..125°C; 53.3°C default
  /// placeholder only happens when sensor init fails cleanly vs genuine warmup;
  /// note classic ESP32 returns quantized Fahrenheit->Celsius steps).
  bool get hasValidChipTemperature =>
      chipTemperatureC != null &&
      chipTemperatureC! > -20.0 &&
      chipTemperatureC! < 125.0;

  String get resetReasonLabel => describeResetReason(resetReason);

  String get wifiDisconnectReasonLabel =>
      describeWifiDisconnectReason(wifiDisconnectReason);

  static String describeResetReason(int? code) {
    switch (code) {
      case null:
        return 'Unavailable';
      case 0:
        return 'Cannot be determined (0)';
      case 1:
        return 'Power-on reset (1)';
      case 2:
        return 'External pin reset (2)';
      case 3:
        return 'Software restart / OTA reboot (3)';
      case 4:
        return 'Exception / panic crash reset (4)';
      case 5:
        return 'Interrupt watchdog reset (5)';
      case 6:
        return 'Task watchdog reset (6)';
      case 7:
        return 'Watchdog reset (7)';
      case 8:
        return 'Deep sleep wakeup (8)';
      case 9:
        return 'Brownout voltage reset (9)';
      case 10:
        return 'SDIO reset (10)';
      case 11:
        return 'USB peripheral reset (11)';
      default:
        return 'Reset code $code';
    }
  }

  static String describeWifiDisconnectReason(int? code) {
    if (code == null || code == 0) return 'None recorded (0)';
    switch (code) {
      case 2:
        return 'Authentication expired (2)';
      case 4:
        return 'Associated timeout (4)';
      case 8:
        return 'Disassociated due to leaving (8)';
      case 15:
        return '4-way handshake timeout / wrong password (15)';
      case 200:
        return 'Beacon timeout / AP unreachable (200)';
      case 201:
        return 'No AP found matching SSID (201)';
      case 202:
        return 'Authentication failed (202)';
      case 203:
        return 'Association failed (203)';
      case 204:
        return 'Handshake timeout (204)';
      default:
        return 'Wi-Fi reason $code';
    }
  }
}
