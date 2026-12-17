import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supply/src/domain/models/solar_telemetry.dart';
import 'package:supply/src/presentation/themes/app_theme.dart';
import 'package:supply/src/presentation/widgets/liquid_battery_box.dart';
import 'package:supply/src/presentation/widgets/power_history_chart.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('SolarTelemetry parsing & resilience', () {
    test('treats grid_available=false or 0V grid as valid AC Off reading', () {
      final t = SolarTelemetry.fromJson({
        'solar_voltage': 18.5,
        'solar_current': 4.0,
        'battery_voltage': 12.85,
        'grid_voltage': 0.0,
        'grid_available': false,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });

      expect(t.solarValid, isTrue);
      expect(t.solarPower, closeTo(74.0, 0.01));
      expect(t.gridValid, isTrue);
      expect(t.gridAvailable, isFalse);
      expect(t.gridPower, 0.0);
      expect(t.hasAnyReading, isTrue);
      expect(t.isFresh, isTrue);
    });

    test('copyWith preserves autoMode, autoReady, and gridAvailable', () {
      final t = SolarTelemetry.fromJson({
        'battery_voltage': 13.1,
        'grid_voltage': 230.0,
        'grid_current': 1.5,
        'grid_power': 345.0,
        'auto_mode': true,
        'auto_ready': true,
        'relay_status': true,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });

      final updated = t.copyWith(wifiRssi: -55);
      expect(updated.autoMode, isTrue);
      expect(updated.autoReady, isTrue);
      expect(updated.relayStatus, isTrue);
      expect(updated.gridAvailable, isTrue);
      expect(updated.wifiRssi, -55);
    });

    test('classifies <230V as Inverter and >=230V as KSEB Grid', () {
      final inverterReading = SolarTelemetry.fromJson({
        'grid_voltage': 221.5,
        'grid_current': 0.81,
        'grid_power': 180.0,
        'grid_frequency': 50.0,
      });
      expect(inverterReading.acSourceMode(230.0), AcSourceMode.inverter);
      expect(inverterReading.isInverterAc(230.0), isTrue);
      expect(inverterReading.isKsebGrid(230.0), isFalse);
      expect(inverterReading.ksebGridPower(230.0), 0.0);
      expect(inverterReading.inverterAcPower(230.0), 180.0);

      final ksebReading = SolarTelemetry.fromJson({
        'grid_voltage': 234.0,
        'grid_current': 1.92,
        'grid_power': 450.0,
        'grid_frequency': 50.1,
      });
      expect(ksebReading.acSourceMode(230.0), AcSourceMode.ksebGrid);
      expect(ksebReading.isKsebGrid(230.0), isTrue);
      expect(ksebReading.ksebGridPower(230.0), 450.0);
      expect(ksebReading.inverterAcPower(230.0), 0.0);
      expect(inverterReading.acSourceMode(220.0), AcSourceMode.ksebGrid);
    });
  });

  group('Redesigned widgets', () {
    testWidgets('LiquidBatteryBox shows percentage, voltage and trend', (
      tester,
    ) async {
      AppColors.isDark = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(
            body: Center(
              child: LiquidBatteryBox(
                soc: 0.76,
                voltage: 13.46,
                current: 4.2,
                power: 56.5,
                trend: BatteryTrend.charging,
                hasData: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 800));

      expect(find.text('76%'), findsOneWidget);
      expect(find.text('13.46 V'), findsOneWidget);
      expect(find.text('Charging'), findsOneWidget);
    });

    testWidgets('PowerHistoryChart supports horizontal finger scrubbing', (
      tester,
    ) async {
      AppColors.isDark = true;
      final base = DateTime(2026, 12, 14, 14, 0, 0);
      final pts = [
        TelemetryChartPoint(value: 100.0, timestamp: base, detail: '18.0 V'),
        TelemetryChartPoint(
          value: 220.0,
          timestamp: base.add(const Duration(minutes: 10)),
          detail: '19.2 V',
        ),
        TelemetryChartPoint(
          value: 310.0,
          timestamp: base.add(const Duration(minutes: 20)),
          detail: '20.1 V',
        ),
      ];

      TelemetryChartPoint? picked;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: PowerHistoryChart(
                points: pts,
                unit: 'W',
                onSelectionChanged: (p) => picked = p,
              ),
            ),
          ),
        ),
      );

      expect(
        find.text('Slide or tap graph to inspect reading & time'),
        findsOneWidget,
      );

      // Tap and drag horizontally across the interactive chart canvas
      final canvasFinder = find.byKey(const ValueKey('chart_plot_gesture'));
      await tester.tap(canvasFinder);
      await tester.pumpAndSettle();

      expect(picked, isNotNull);
      expect(find.text('Live'), findsOneWidget);

      await tester.drag(canvasFinder, const Offset(320, 0));
      await tester.pumpAndSettle();
      expect(picked?.value, 310.0);

      await tester.drag(canvasFinder, const Offset(-320, 0));
      await tester.pumpAndSettle();
      expect(picked?.value, 100.0);

      // Tap Live button to reset inspection
      await tester.tap(find.text('Live'));
      await tester.pumpAndSettle();
      expect(picked, isNull);
    });
  });
}
