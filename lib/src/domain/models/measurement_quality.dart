// Shared measurement quality & sensor fault explanation model.

enum MeasurementQuality {
  valid('Valid', 'Live'),
  genuineZero('Genuine zero', '0 (Normal)'),
  unavailable('Unavailable', 'Unavailable'),
  stale('Stale', 'Stale'),
  noisy('Noisy', 'Noisy'),
  estimated('Estimated', 'Est.'),
  incomplete('Incomplete', 'Partial');

  final String label;
  final String shortLabel;

  const MeasurementQuality(this.label, this.shortLabel);

  bool get isUsable =>
      this == valid || this == genuineZero || this == estimated;

  bool get isFault => this == unavailable || this == noisy;
}

class MeasuredValue<T> {
  final T? value;
  final MeasurementQuality quality;
  final String reason;
  final String? technicalDetail;

  const MeasuredValue({
    required this.value,
    required this.quality,
    required this.reason,
    this.technicalDetail,
  });

  bool get hasValue => value != null;
  bool get isAvailable =>
      quality != MeasurementQuality.unavailable && value != null;
}

class SensorFaultTranslator {
  const SensorFaultTranslator._();

  static String explainFaultCode(
    String? faultCode, {
    required String sensorName,
    bool isNoisy = false,
    bool isDaylight = true,
  }) {
    if (isNoisy && (faultCode == null || faultCode.isEmpty)) {
      return '$sensorName signal shows excessive electrical/ADC noise.';
    }
    if (faultCode == null || faultCode.trim().isEmpty || faultCode == 'none') {
      return '$sensorName operating normally.';
    }
    final normalized = faultCode.trim().toLowerCase();
    if (normalized.contains('below_adc_range') ||
        normalized.contains('disconnected')) {
      if (!isDaylight && sensorName.toLowerCase().contains('solar')) {
        return 'Panel voltage below divider sensing threshold (normal at night / low irradiance).';
      }
      return '$sensorName input below valid ADC range or wire disconnected.';
    }
    if (normalized.contains('clipping') || normalized.contains('over_range')) {
      return '$sensorName ADC reading is clipping near full-scale limit.';
    }
    if (normalized.contains('noisy') || normalized.contains('noise')) {
      return '$sensorName has excessive ADC noise / high sample spread.';
    }
    if (normalized.contains('reverse_or_offset') ||
        normalized.contains('reverse_current')) {
      return 'ACS712 reads slightly negative against midpoint (zero-offset drift or no sun / reverse micro-current).';
    }
    if (normalized.contains('offset')) {
      return '$sensorName zero-point offset calibration error detected.';
    }
    if (normalized.contains('calib')) {
      return '$sensorName calibration multiplier or divisor is invalid.';
    }
    if (normalized.contains('unexpected_adc')) {
      return '$sensorName raw ADC voltage is outside expected physical range.';
    }
    if (normalized.contains('inconsistent')) {
      return '$sensorName current and voltage readings are physically inconsistent.';
    }
    if (normalized.contains('unavailable') || normalized.contains('timeout')) {
      return '$sensorName did not respond with valid frames.';
    }
    return '$sensorName reported fault: $faultCode';
  }

  static List<String> detectFaultTags({
    String? faultCode,
    bool isNoisy = false,
    double? adcVoltage,
    double? calibrationMultiplier,
    bool isValid = true,
  }) {
    final tags = <String>[];
    final f = (faultCode ?? '').toLowerCase();
    if (f.contains('clipping')) tags.add('ADC clipping');
    if (isNoisy || f.contains('noise') || f.contains('noisy')) {
      tags.add('Excessive noise');
    }
    if (f.contains('calib') ||
        (calibrationMultiplier != null &&
            (!calibrationMultiplier.isFinite || calibrationMultiplier <= 0))) {
      tags.add('Invalid calibration');
    }
    if (f.contains('reverse')) tags.add('Reverse current / zero drift');
    if (f.contains('offset')) tags.add('Offset error');
    if (f.contains('unexpected_adc') ||
        (adcVoltage != null && (adcVoltage < 0 || adcVoltage > 3.35))) {
      tags.add('Unexpected ADC voltage');
    }
    if (f.contains('inconsistent')) tags.add('Voltage/current inconsistent');
    if (!isValid && tags.isEmpty) tags.add('Sensor unavailable');
    return tags;
  }
}
