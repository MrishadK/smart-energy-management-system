import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/models/solar_telemetry.dart';

/// SharedPreferences-backed provider for battery, PV array, and integration parameters.
class BatteryConfigNotifier extends AsyncNotifier<BatteryConfig> {
  static const _solarMaxKey = 'solar_max_voltage';
  static const _ratedWpKey = 'rated_solar_wp';
  static const _capacityAhKey = 'battery_capacity_ah';
  static const _chemistryKey = 'battery_chemistry';
  static const _peukertKey = 'battery_peukert';
  static const _inverterEffKey = 'inverter_efficiency';
  static const _reserveSocKey = 'battery_safe_reserve_soc';
  static const _maxGapKey = 'max_integration_gap_sec';
  static const _tiltEffKey = 'panel_tilt_efficiency';

  @override
  Future<BatteryConfig> build() async {
    final prefs = await SharedPreferences.getInstance();
    final chemName = prefs.getString(_chemistryKey);
    final chem = BatteryChemistry.values.firstWhere(
      (c) => c.name == chemName,
      orElse: () => BatteryChemistry.leadAcidFlooded,
    );

    return BatteryConfig(
      solarMaxVoltage: prefs.getDouble(_solarMaxKey) ?? 45.0,
      ratedSolarWp: prefs.getDouble(_ratedWpKey) ?? 360.0,
      capacityAh: prefs.getDouble(_capacityAhKey) ?? 100.0,
      chemistry: chem,
      peukertExponent: prefs.getDouble(_peukertKey) ?? chem.defaultPeukert,
      inverterEfficiency: prefs.getDouble(_inverterEffKey) ?? 0.85,
      safeReserveSoc: prefs.getDouble(_reserveSocKey) ?? 0.50,
      maxIntegrationGapSeconds: prefs.getInt(_maxGapKey) ?? 30,
      panelTiltEfficiency: prefs.getDouble(_tiltEffKey) ?? 0.90,
    );
  }

  Future<void> updateConfig(BatteryConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_solarMaxKey, config.solarMaxVoltage);
    await prefs.setDouble(_ratedWpKey, config.ratedSolarWp);
    await prefs.setDouble(_capacityAhKey, config.capacityAh);
    await prefs.setString(_chemistryKey, config.chemistry.name);
    await prefs.setDouble(_peukertKey, config.peukertExponent);
    await prefs.setDouble(_inverterEffKey, config.inverterEfficiency);
    await prefs.setDouble(_reserveSocKey, config.safeReserveSoc);
    await prefs.setInt(_maxGapKey, config.maxIntegrationGapSeconds);
    await prefs.setDouble(_tiltEffKey, config.panelTiltEfficiency);
    state = AsyncData(config);
  }

  Future<void> setSolarMaxVoltage(double voltage) async {
    final curr = state.value ?? const BatteryConfig();
    await updateConfig(curr.copyWith(solarMaxVoltage: voltage));
  }

  Future<void> setCapacityAh(double ah) async {
    final curr = state.value ?? const BatteryConfig();
    await updateConfig(curr.copyWith(capacityAh: ah.clamp(20.0, 1000.0)));
  }

  Future<void> setChemistry(BatteryChemistry chem) async {
    final curr = state.value ?? const BatteryConfig();
    await updateConfig(
      curr.copyWith(
        chemistry: chem,
        peukertExponent: chem.defaultPeukert,
      ),
    );
  }

  Future<void> setRatedSolarWp(double wp) async {
    final curr = state.value ?? const BatteryConfig();
    await updateConfig(curr.copyWith(ratedSolarWp: wp.clamp(50.0, 10000.0)));
  }

  Future<void> setMaxIntegrationGapSeconds(int seconds) async {
    final curr = state.value ?? const BatteryConfig();
    await updateConfig(
      curr.copyWith(maxIntegrationGapSeconds: seconds.clamp(15, 300)),
    );
  }

  Future<void> setPanelTiltEfficiency(double eff) async {
    final curr = state.value ?? const BatteryConfig();
    await updateConfig(curr.copyWith(panelTiltEfficiency: eff.clamp(0.4, 1.05)));
  }
}

final batteryConfigProvider =
    AsyncNotifierProvider<BatteryConfigNotifier, BatteryConfig>(() {
  return BatteryConfigNotifier();
});
