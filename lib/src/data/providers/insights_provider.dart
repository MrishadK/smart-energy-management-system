import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User-configurable assumptions used to turn raw kWh figures into money and
/// CO₂ estimates on the Analytics screen.
class InsightsSettings {
  /// Currency symbol shown next to cost figures (e.g. `$`, `₹`, `€`).
  final String currencySymbol;

  /// Electricity tariff charged per kWh of grid consumption.
  final double tariffPerKwh;

  /// Grid emission factor (kg CO₂ per kWh) — used to estimate CO₂ avoided by
  /// self-generated solar energy.
  final double co2FactorKgPerKwh;

  const InsightsSettings({
    this.currencySymbol = '\$',
    this.tariffPerKwh = 0.20,
    this.co2FactorKgPerKwh = 0.42,
  });

  /// Estimated cost of the given grid consumption.
  double gridCost(double kwh) => kwh * tariffPerKwh;

  /// Estimated value (money not spent on the grid) of self-generated solar.
  double solarSavings(double kwh) => kwh * tariffPerKwh;

  /// Estimated CO₂ (kg) avoided by generating [kwh] of solar instead of grid.
  double co2Avoided(double kwh) => kwh * co2FactorKgPerKwh;

  InsightsSettings copyWith({
    String? currencySymbol,
    double? tariffPerKwh,
    double? co2FactorKgPerKwh,
  }) {
    return InsightsSettings(
      currencySymbol: currencySymbol ?? this.currencySymbol,
      tariffPerKwh: tariffPerKwh ?? this.tariffPerKwh,
      co2FactorKgPerKwh: co2FactorKgPerKwh ?? this.co2FactorKgPerKwh,
    );
  }
}

class InsightsSettingsNotifier extends Notifier<InsightsSettings> {
  static const _kCurrency = 'insights_currency';
  static const _kTariff = 'insights_tariff';
  static const _kCo2 = 'insights_co2';

  @override
  InsightsSettings build() {
    _load();
    return const InsightsSettings();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    state = InsightsSettings(
      currencySymbol: prefs.getString(_kCurrency) ?? '\$',
      tariffPerKwh: prefs.getDouble(_kTariff) ?? 0.20,
      co2FactorKgPerKwh: prefs.getDouble(_kCo2) ?? 0.42,
    );
  }

  Future<void> update({
    String? currencySymbol,
    double? tariffPerKwh,
    double? co2FactorKgPerKwh,
  }) async {
    state = state.copyWith(
      currencySymbol: currencySymbol,
      tariffPerKwh: tariffPerKwh,
      co2FactorKgPerKwh: co2FactorKgPerKwh,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCurrency, state.currencySymbol);
    await prefs.setDouble(_kTariff, state.tariffPerKwh);
    await prefs.setDouble(_kCo2, state.co2FactorKgPerKwh);
  }
}

final insightsSettingsProvider =
    NotifierProvider<InsightsSettingsNotifier, InsightsSettings>(
      InsightsSettingsNotifier.new,
    );
