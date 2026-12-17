import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:supply/src/data/providers/historical_analytics_provider.dart';
import 'package:supply/src/data/providers/ota_session_provider.dart';
import 'package:supply/src/data/providers/telemetry_provider.dart';
import 'package:supply/src/data/services/ble_firmware_updater.dart';
import 'package:supply/src/data/services/supabase_service.dart';
import 'package:supply/src/domain/models/solar_telemetry.dart';
import 'package:supply/src/domain/models/v6_diagnostics.dart';
import 'package:supply/src/domain/services/alert_engine.dart';
import 'package:supply/src/domain/services/energy_integrator.dart';
import 'package:supply/src/domain/services/kseb_tariff_engine.dart';
import 'package:supply/src/domain/services/solar_analyzer.dart';
import 'package:supply/src/domain/services/solar_position.dart';
import 'package:supply/src/presentation/screens/analytics_screen.dart';
import 'package:supply/src/presentation/widgets/liquid_battery_box.dart';
import 'package:supply/src/presentation/widgets/power_gauge.dart';
import 'package:supply/src/presentation/widgets/power_history_chart.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
  });

  group('1. Astronomical & Irradiance Solar Estimation Tests', () {
    const nooradi = SolarSiteConfig();

    test(
      'Midday in Nooradi produces high solar elevation and realistic power',
      () {
        // 12:30 PM IST = 07:00 UTC on Dec 17
        final midday = DateTime.utc(2026, 12, 17, 7, 0);
        final astro = SolarPositionCalculator.calculate(midday, site: nooradi);
        expect(astro.isNighttime, isFalse);
        expect(astro.elevationDeg, greaterThan(45.0));

        final w = SolarAnalyzer.expectedSolarWattsAt(
          instant: midday,
          site: nooradi,
          ghiWm2: 750.0,
          ambientTempC: 31.0,
        );
        expect(w, inInclusiveRange(180.0, 290.0));
      },
    );

    test(
      '8:49 PM IST returns EXACTLY 0 W expected and Nighttime message with zero warnings',
      () {
        // 8:49 PM IST (20:49 IST) = 15:19 UTC
        final at2049Ist = DateTime.utc(2026, 12, 17, 15, 19);
        final astro = SolarPositionCalculator.calculate(
          at2049Ist,
          site: nooradi,
        );
        expect(astro.isNighttime, isTrue);
        expect(astro.elevationDeg, lessThan(-20.0));

        final expectedW = SolarAnalyzer.expectedSolarWattsAt(
          instant: at2049Ist,
          site: nooradi,
          // Even if caller passes stale daytime radiation number, night elevation <= 0 clamps to 0!
          ghiWm2: 300.0,
        );
        expect(expectedW, 0.0);

        final report = SolarAnalyzer.analyze(
          current: SolarTelemetry(
            solarVoltage: 0.0,
            solarCurrent: 0.0,
            solarPower: 0.0,
            solarValid: true,
            createdAt: at2049Ist,
          ),
          config: const BatteryConfig(),
          sunProgress: 0.25,
          isNight: true,
          dailySolarKwh: 1.4,
          dailyPeakWatts: 280.0,
          shortwaveRadiationWm2: 0.0,
          astroState: astro,
          atInstant: at2049Ist,
        );
        expect(report.expectedClearSkyWatts, 0.0);
        expect(report.headline, 'Nighttime — No solar production expected');
        expect(report.isWarning, isFalse);
        expect(report.performanceRatioPct, isNull);
      },
    );

    test('Sunrise, sunset, and midnight IST geometry and zero guard hold', () {
      // Midnight IST = 18:30 UTC previous day
      final midnightIst = DateTime.utc(2026, 12, 16, 18, 30);
      final midAstro = SolarPositionCalculator.calculate(
        midnightIst,
        site: nooradi,
      );
      expect(midAstro.isNighttime, isTrue);
      expect(
        SolarAnalyzer.expectedSolarWattsAt(instant: midnightIst, site: nooradi),
        0.0,
      );

      // Right at sunrise vs 5 minutes after sunrise vs 5 minutes after sunset
      final sunrise = midAstro.sunriseUtc;
      final sunset = midAstro.sunsetUtc;
      final shortlyAfterSunrise = sunrise.add(const Duration(minutes: 15));
      final shortlyAfterSunset = sunset.add(const Duration(minutes: 15));

      expect(
        SolarPositionCalculator.calculate(
          shortlyAfterSunrise,
          site: nooradi,
        ).elevationDeg,
        greaterThan(0.0),
      );
      expect(
        SolarAnalyzer.expectedSolarWattsAt(
          instant: shortlyAfterSunset,
          site: nooradi,
        ),
        0.0,
      );
    });

    test(
      'Incorrect device timezone still evaluates explicit Asia/Kolkata IST instant',
      () {
        // Create a DateTime representing 20:49 IST (15:19 UTC) with wrong non-UTC offset constructor check
        final wrongLocalSim = DateTime.parse('2026-12-17T10:19:00-05:00');
        // 10:19 EST == 15:19 UTC == 20:49 IST -> must still evaluate night in Nooradi!
        final astro = SolarPositionCalculator.calculate(
          wrongLocalSim,
          site: nooradi,
        );
        expect(astro.isNighttime, isTrue);
        expect(astro.siteLocalWallClock.hour, 20);
        expect(astro.siteLocalWallClock.minute, 49);
        expect(
          SolarAnalyzer.expectedSolarWattsAt(
            instant: wrongLocalSim,
            site: nooradi,
          ),
          0.0,
        );
      },
    );

    test('Cloudy daytime uses forecast GHI without double cloud correction', () {
      final noon = DateTime.utc(2026, 12, 17, 7, 0);
      final astro = SolarPositionCalculator.calculate(noon, site: nooradi);
      final cloudy = SolarPositionCalculator.estimatePlaneIrradiance(
        astro: astro,
        site: nooradi,
        ghiWm2: 200.0,
        cloudCoverPct: 90,
      );
      // Horizontal GHI passed -> POA without verified tilt equals 200 W/m², NOT 200 * cloudFactor!
      expect(cloudy.poaWm2, closeTo(200.0, 1e-6));
      expect(cloudy.usedForecastIrradiance, isTrue);
    });

    test(
      'Missing weather fallback works and unavailable daytime sensor stays null',
      () {
        final midday = DateTime.utc(2026, 12, 17, 7, 0);
        final expectedNoWeather = SolarAnalyzer.expectedSolarWattsAt(
          instant: midday,
          site: nooradi,
        );
        expect(expectedNoWeather, greaterThan(150.0));

        final missingSensorPkt = SolarTelemetry.fromJson({
          'solar_voltage': null,
          'solar_current': null,
          'solar_power': null,
          'battery_voltage': 12.6,
          'created_at': midday.toIso8601String(),
          'diagnostics': {
            'solar_sensor_valid': false,
            'current_sensor_valid': false,
          },
        });
        final report = SolarAnalyzer.analyze(
          current: missingSensorPkt,
          config: const BatteryConfig(),
          sunProgress: 0.5,
          isNight: false,
          dailySolarKwh: 0.5,
          dailyPeakWatts: 120.0,
          atInstant: midday,
        );
        expect(report.currentWatts, isNull);
        expect(report.condition, SolarCondition.sensorUnavailable);
      },
    );
  });

  group('2. Energy Integration, ToD Splitting & Outage Tests', () {
    test(
      'Splits AC energy cleanly across ToD boundaries (06:00, 18:00, 22:00 IST)',
      () {
        // Sample 1: 17:59:50 IST = 12:29:50 UTC at 360W
        // Sample 2: 18:00:10 IST = 12:30:10 UTC at 360W (20s spanning 18:00 NL->PK boundary)
        final t1 = DateTime.utc(2026, 12, 17, 12, 29, 50);
        final t2 = DateTime.utc(2026, 12, 17, 12, 30, 10);
        final rows = [
          SolarTelemetry(
            gridVoltage: 235,
            gridPower: 360,
            gridAvailable: true,
            gridValid: true,
            gridActivePowerMeasured: true,
            createdAt: t1,
          ),
          SolarTelemetry(
            gridVoltage: 235,
            gridPower: 360,
            gridAvailable: true,
            gridValid: true,
            gridActivePowerMeasured: true,
            createdAt: t2,
          ),
        ];
        final res = EnergyIntegrator.integrate(
          rows,
          maxGap: const Duration(seconds: 30),
        );
        // 10s in NL + 10s in PK at 360W = 0.001 kWh each, total 0.002 kWh!
        expect(res.acTotalKwh, closeTo(0.002, 1e-7));
        expect(res.acNlKwh, closeTo(0.001, 1e-7));
        expect(res.acPkKwh, closeTo(0.001, 1e-7));
        expect(res.acOpKwh, closeTo(0.0, 1e-7));
      },
    );

    test(
      'Preserves genuine zero night readings while skipping missing/unavailable channels',
      () {
        final t0 = DateTime.utc(2026, 12, 17, 15, 0, 0);
        final rows = [
          SolarTelemetry(
            solarVoltage: 0.0,
            solarCurrent: 0.0,
            solarPower: 0.0,
            solarValid: true,
            solarCurrentValid: true,
            createdAt: t0,
          ),
          SolarTelemetry(
            solarVoltage: 0.0,
            solarCurrent: 0.0,
            solarPower: 0.0,
            solarValid: true,
            solarCurrentValid: true,
            createdAt: t0.add(const Duration(seconds: 10)),
          ),
        ];
        final res = EnergyIntegrator.integrate(rows);
        expect(res.solarKwh, 0.0);
        expect(res.coveredDuration.inSeconds, 10);
        expect(res.solarValidSamples, 2);
      },
    );

    test(
      'Refuses attributing large outage counter jump & ignores out-of-order retry as false reboot',
      () {
        final t0 = DateTime.utc(2026, 12, 17, 10, 0, 0);
        final rows = [
          SolarTelemetry.fromJson({
            'grid_energy': 1.0,
            'uptime_s': 100,
            'created_at': t0.toIso8601String(),
            'diagnostics': {'boot_id': '111', 'boot_count': 1},
          }),
          // Out-of-order queued retry with SAME boot_id and slightly lower uptime_s
          SolarTelemetry.fromJson({
            'grid_energy': 1.01,
            'uptime_s': 95,
            'created_at': t0.add(const Duration(seconds: 5)).toIso8601String(),
            'diagnostics': {'boot_id': '111', 'boot_count': 1},
          }),
          // Genuine 2-hour outage gap where counter jumped +5 kWh: must NOT attribute across outage!
          SolarTelemetry.fromJson({
            'grid_energy': 6.01,
            'uptime_s': 7300,
            'created_at': t0.add(const Duration(hours: 2)).toIso8601String(),
            'diagnostics': {'boot_id': '111', 'boot_count': 1},
          }),
        ];
        final res = EnergyIntegrator.integrate(rows);
        expect(res.rebootCount, 0);
        expect(res.gapCount, 1);
        expect(res.cumulativeCounterAcKwh, closeTo(0.01, 1e-6));
        expect(res.cumulativeCounterUnattributedOutageKwh, closeTo(5.0, 1e-6));
      },
    );
  });

  group(
    '3. KSEB LT-I Tariff Calculator & ₹4,176 Reference Bill Regression Tests',
    () {
      test(
        'Reproduces exact 503-unit ₹4,176 / ₹4,188 household reference bill',
        () {
          final refBill = KsebBillRecord.referenceNov2026();
          final nl = MeterZoneReading(
            previousReading: refBill.nlPrev!,
            currentReading: refBill.nlCurr!,
          ).compute();
          final op = MeterZoneReading(
            previousReading: refBill.opPrev!,
            currentReading: refBill.opCurr!,
          ).compute();
          final pk = MeterZoneReading(
            previousReading: refBill.pkPrev!,
            currentReading: refBill.pkCurr!,
          ).compute();

          expect(nl.consumptionKwh, 254.0);
          expect(op.consumptionKwh, 164.0);
          expect(pk.consumptionKwh, 85.0);

          final schedule = KsebTariffSchedule.ksercDec2024(
            fuelSurchargePerKwhRs: 0.04,
            meterRentMonthlyRs: 6.0,
          );

          final calc = KsebTariffEngine.calculate(
            nlUnits: nl.consumptionKwh,
            opUnits: op.consumptionKwh,
            pkUnits: pk.consumptionKwh,
            schedule: schedule,
            cycle: BillingCycleType.bimonthly,
            phase: ConnectionPhase.singlePhase,
            billingDate: DateTime.utc(2026, 11, 9),
            latePaymentInterestRs: 12.0,
          );

          expect(calc.totalUnits, 503.0);
          expect(calc.monthlyAverageUnits, 251.5);
          expect(calc.isTelescopic, isFalse);
          expect(calc.isTodApplied, isTrue);
          expect(calc.rulingBaseRateRs, 6.75);
          expect(calc.nlEffectiveRateRs, closeTo(6.075, 1e-6));
          expect(calc.opEffectiveRateRs, closeTo(6.75, 1e-6));
          expect(calc.pkEffectiveRateRs, closeTo(8.4375, 1e-6));
          expect(calc.nlEnergyChargeRs, 1543.05);
          expect(calc.opEnergyChargeRs, 1107.00);
          expect(calc.pkEnergyChargeRs, 717.19);
          expect(calc.energyChargeRs, 3367.24);
          expect(calc.electricityDutyRs, 336.72);
          expect(calc.fuelSurchargeRs, 20.12);
          expect(calc.fixedChargeRs, 440.00);
          expect(calc.meterRentRs, 12.00);
          expect(calc.roundOffRs, -0.08);
          expect(calc.finalBillAmountRs, 4176.00);
          expect(calc.latePaymentInterestRs, 12.00);
          expect(calc.totalPayableIncludingInterestRs, 4188.00);
        },
      );

      test(
        'Verifies ToD period IST boundaries (05:59, 06:00, 17:59, 18:00, 21:59, 22:00)',
        () {
          DateTime istUtc(int h, int m) => DateTime.utc(
            2026,
            12,
            17,
            h,
            m,
          ).subtract(KsebTodPeriod.istOffset);

          expect(KsebTodPeriod.atInstant(istUtc(5, 59)), KsebTodPeriod.offPeak);
          expect(KsebTodPeriod.atInstant(istUtc(6, 0)), KsebTodPeriod.normal);
          expect(KsebTodPeriod.atInstant(istUtc(17, 59)), KsebTodPeriod.normal);
          expect(KsebTodPeriod.atInstant(istUtc(18, 0)), KsebTodPeriod.peak);
          expect(KsebTodPeriod.atInstant(istUtc(21, 59)), KsebTodPeriod.peak);
          expect(KsebTodPeriod.atInstant(istUtc(22, 0)), KsebTodPeriod.offPeak);
        },
      );

      test(
        'Telescopic vs Non-telescopic transition & default fuel surcharge not extrapolated',
        () {
          final defSchedule = KsebTariffSchedule.ksercDec2024();
          expect(defSchedule.fuelSurchargePerKwhRs, 0.0);

          // 500 bimonthly (250/mo) stays telescopic
          final tele = KsebTariffEngine.calculate(
            nlUnits: 250,
            opUnits: 160,
            pkUnits: 90,
            schedule: defSchedule,
            cycle: BillingCycleType.bimonthly,
          );
          expect(tele.isTelescopic, isTrue);
          expect(tele.fixedChargeRs, 320.0); // 160 * 2

          // 650 bimonthly (325/mo) enters 301-350 band (₹7.60 ruling, ₹240*2 fixed)
          final high = KsebTariffEngine.calculate(
            nlUnits: 350,
            opUnits: 200,
            pkUnits: 100,
            schedule: defSchedule,
            cycle: BillingCycleType.bimonthly,
          );
          expect(high.isTelescopic, isFalse);
          expect(high.rulingBaseRateRs, 7.60);
          expect(high.fixedChargeRs, 480.0);
        },
      );

      test('Manual meter rejects negative & validates rollover cleanly', () {
        final neg = const MeterZoneReading(
          previousReading: -5,
          currentReading: 10,
        ).compute();
        expect(neg.valid, isFalse);

        final reverseBlocked = const MeterZoneReading(
          previousReading: 99980,
          currentReading: 120,
        ).compute();
        expect(reverseBlocked.valid, isFalse);

        final rolloverOk = const MeterZoneReading(
          previousReading: 99980,
          currentReading: 120,
          meterReplacedOrRollover: true,
          rolloverModulus: 100000,
        ).compute();
        expect(rolloverOk.valid, isTrue);
        expect(rolloverOk.consumptionKwh, 140.0);
      });

      test('Load shift savings come directly from tariff engine', () {
        final s = KsebTariffEngine.calculateShiftSavings(
          nlUnits: 254,
          opUnits: 164,
          pkUnits: 85,
          shiftKwh: 10,
          schedule: KsebTariffSchedule.ksercDec2024(),
        );
        // 10 * 6.75 * (1.25 - 0.90) = 23.625 * 1.10 (duty) ≈ ₹25.99
        expect(s.toNormalRs, greaterThan(25.0));
        // 10 * 6.75 * (1.25 - 1.00) = 16.875 * 1.10 ≈ ₹18.56
        expect(s.toOffPeakRs, greaterThan(18.0));
      });
    },
  );

  group('4. Historical Calendar Provider, Realtime Isolation & UI Tests', () {
    test(
      'SelectedHistoryDateNotifier enforces 60-day window & blocks future dates',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final ctrl = container.read(selectedHistoryDateProvider.notifier);
        final today = currentIstCalendarDate();
        expect(container.read(selectedHistoryDateProvider), today);

        // Future rejected
        ctrl.selectDate(today.add(const Duration(days: 1)));
        expect(container.read(selectedHistoryDateProvider), today);

        // Oldest allowed day (today - 59 days) accepted; today - 60 days rejected
        final oldest = oldestPermittedHistoryDate();
        ctrl.selectDate(oldest);
        expect(container.read(selectedHistoryDateProvider), oldest);

        ctrl.selectDate(oldest.subtract(const Duration(days: 1)));
        expect(container.read(selectedHistoryDateProvider), oldest);
      },
    );

    testWidgets(
      'AnalyticsScreen renders past day without being overwritten by Realtime updates',
      (tester) async {
        final pastDay = currentIstCalendarDate().subtract(
          const Duration(days: 3),
        );
        final fakeDay = HistoricalDayDetail(
          dayDate: pastDay,
          isToday: false,
          totalReadings: 12000,
          solarKwh: 1.45,
          acTotalKwh: 4.80,
          ksebGridKwh: 4.10,
          inverterAcKwh: 0.70,
          acNlKwh: 2.50,
          acOpKwh: 1.30,
          acPkKwh: 1.00,
          peakSolarW: 260,
          avgSolarW: 90,
          peakAcW: 1100,
          avgAcW: 200,
          batteryMinV: 12.15,
          batteryMaxV: 14.35,
          chipTempPeakC: 51.2,
          coveredSeconds: 80000,
          missingSeconds: 6400,
          coveragePercent: 92.6,
          gapCount: 2,
          longestGapSeconds: 45,
          rebootCount: 0,
          dataStatus: CalendarDataStatus.complete,
        );

        final container = ProviderContainer(
          overrides: [
            historicalCalendarDaysProvider.overrideWith(
              (ref) async => const {},
            ),
            selectedDayAnalyticsProvider.overrideWith((ref) async => fakeDay),
            historicalBucketsV2Provider.overrideWith(
              (ref) async => [
                TelemetryBucketV2(
                  timestampUtc: pastDay.toUtc(),
                  sampleCount: 50,
                  solarAvgW: 120,
                  solarMinW: 80,
                  solarMaxW: 190,
                ),
                TelemetryBucketV2(
                  timestampUtc: pastDay.toUtc().add(const Duration(minutes: 5)),
                  sampleCount: 50,
                  solarAvgW: 150,
                  solarMinW: 110,
                  solarMaxW: 220,
                ),
              ],
            ),
            gridVoltageThresholdProvider.overrideWith(
              () => GridVoltageThresholdNotifier(),
            ),
          ],
        );
        addTearDown(container.dispose);

        container
            .read(selectedHistoryDateProvider.notifier)
            .selectDate(pastDay);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: ThemeData.dark(),
              home: const Scaffold(body: AnalyticsScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('1.450'), findsOneWidget);
        expect(find.text('Complete (93%)'), findsOneWidget);
        // Historical view remains isolated even if Today button appears
        expect(find.text('Today'), findsOneWidget);
        expect(container.read(selectedHistoryDateProvider), pastDay);
      },
    );

    testWidgets(
      'Historical empty day shows unavailable state and summaryOnly shows Daily summary badge without Realtime overwrite',
      (tester) async {
        final pastDay = currentIstCalendarDate().subtract(
          const Duration(days: 5),
        );
        final summaryOnlyDay = HistoricalDayDetail(
          dayDate: pastDay,
          isToday: false,
          totalReadings: 0,
          solarKwh: 1.82,
          acTotalKwh: 4.91,
          ksebGridKwh: 4.10,
          inverterAcKwh: 0.81,
          peakSolarW: 310,
          avgSolarW: 110,
          peakAcW: 1200,
          avgAcW: 210,
          coveredSeconds: 82000,
          missingSeconds: 4400,
          coveragePercent: 94.9,
          gapCount: 0,
          longestGapSeconds: 0,
          rebootCount: 0,
          dataStatus: CalendarDataStatus.summaryOnly,
        );

        final container = ProviderContainer(
          overrides: [
            historicalCalendarDaysProvider.overrideWith(
              (ref) async => const {},
            ),
            selectedDayAnalyticsProvider.overrideWith(
              (ref) async => summaryOnlyDay,
            ),
            historicalBucketsV2Provider.overrideWith((ref) async => const []),
            gridVoltageThresholdProvider.overrideWith(
              () => GridVoltageThresholdNotifier(),
            ),
          ],
        );
        addTearDown(container.dispose);

        container
            .read(selectedHistoryDateProvider.notifier)
            .selectDate(pastDay);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: ThemeData.dark(),
              home: const Scaffold(body: AnalyticsScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Daily summary only (95%)'), findsOneWidget);
        expect(find.text('1.820'), findsOneWidget);
        expect(container.read(selectedHistoryDateProvider), pastDay);

        // Now verify an empty / unavailable day does not fabricate totals
        final emptyDay = currentIstCalendarDate().subtract(
          const Duration(days: 10),
        );
        final unavailableDetail = HistoricalDayDetail(
          dayDate: emptyDay,
          isToday: false,
          totalReadings: 0,
          solarKwh: 0,
          acTotalKwh: 0,
          ksebGridKwh: 0,
          inverterAcKwh: 0,
          peakSolarW: 0,
          avgSolarW: 0,
          peakAcW: 0,
          avgAcW: 0,
          coveredSeconds: 0,
          missingSeconds: 86400,
          coveragePercent: 0,
          gapCount: 0,
          longestGapSeconds: 0,
          rebootCount: 0,
          dataStatus: CalendarDataStatus.unavailable,
        );
        final emptyContainer = ProviderContainer(
          overrides: [
            historicalCalendarDaysProvider.overrideWith(
              (ref) async => const {},
            ),
            selectedDayAnalyticsProvider.overrideWith(
              (ref) async => unavailableDetail,
            ),
            historicalBucketsV2Provider.overrideWith((ref) async => const []),
            gridVoltageThresholdProvider.overrideWith(
              () => GridVoltageThresholdNotifier(),
            ),
          ],
        );
        addTearDown(emptyContainer.dispose);
        emptyContainer
            .read(selectedHistoryDateProvider.notifier)
            .selectDate(emptyDay);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: emptyContainer,
            child: MaterialApp(
              theme: ThemeData.dark(),
              home: const Scaffold(body: AnalyticsScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('No telemetry recorded'), findsOneWidget);
        expect(emptyContainer.read(selectedHistoryDateProvider), emptyDay);
      },
    );

    testWidgets(
      'CompactBatteryBankCard & PowerGauge handle unavailable data safely on narrow screen',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SizedBox(
                    width: 310,
                    child: Column(
                      children: const [
                        CompactBatteryBankCard(
                          soc: null,
                          voltage: null,
                          statusLabel: 'Unknown',
                          bankLabel: '12V 100Ah Flooded',
                        ),
                        SizedBox(height: 12),
                        PowerGauge(watts: null, maxWatts: 360),
                        SizedBox(height: 12),
                        PowerHistoryChart(
                          points: [
                            TelemetryChartPoint(value: 100),
                            TelemetryChartPoint(
                              value: double.nan,
                              isMissingGap: true,
                            ),
                            TelemetryChartPoint(value: 150),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Unavailable'), findsOneWidget);
        expect(find.text('--%'), findsOneWidget);
      },
    );
  });

  group('5. Firmware OTA, BLE Diagnostics & System Health Classifier Tests', () {
    test(
      'BleOtaStatus parses 32-byte protocol frame and rejects invalid frames',
      () {
        final raw = List<int>.filled(32, 0);
        raw[0] = 1; // protocol version
        raw[1] = 1; // state=1 receiving
        raw[2] = 0; // no error
        // capacity little-endian = 1966080
        raw[12] = 0x00;
        raw[13] = 0x00;
        raw[14] = 0x1e;
        raw[15] = 0x00;
        final st = BleOtaStatus.parse(raw);
        expect(st.state, 1);
        expect(st.capacity, 1966080);

        expect(() => BleOtaStatus.parse([0, 1, 2]), throwsStateError);
      },
    );

    test('OtaSessionNotifier prevents concurrent duplicate OTA updates', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final n = c.read(otaSessionProvider.notifier);

      expect(n.tryStart(method: 'ble', targetVersion: '6.2.1'), isTrue);
      expect(n.tryStart(method: 'ble', targetVersion: '6.2.1'), isFalse);
      n.finishFailure('Interrupted');
      expect(c.read(otaSessionProvider).isBusy, isFalse);
    });

    test(
      'Legacy firmware & BLE top-level chip_temperature_c parse cleanly',
      () {
        final legacy = SolarTelemetry.fromJson({
          'solar_voltage': 36.2,
          'solar_current': 4.1,
          'battery_voltage': 13.2,
          'grid_voltage': 234.0,
          'grid_power': 200.0,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        expect(legacy.v6Diagnostics, isNull);
        expect(legacy.assessAcSource(), AcSourceAssessment.ksebLikely);
        expect(legacy.isAcSourcePhysicallyConfirmed, isFalse);

        final bleTemp = SolarTelemetry.fromJson({
          'battery_voltage': 12.6,
          'chip_temperature_c': 47.2,
          'chip_temperature_estimated': true,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        }, transport: 'ble');
        expect(bleTemp.v6Diagnostics?.chipTemperatureC, 47.2);
        expect(bleTemp.v6Diagnostics?.chipTemperatureEstimated, isTrue);
      },
    );

    test(
      'MQTT disabled in V6.2 does NOT mark ESP32 offline and newer BLE wins over stale cloud',
      () {
        final now = DateTime.now().toUtc();
        final freshCloud = SolarTelemetry.fromJson({
          'battery_voltage': 12.8,
          'grid_voltage': 231.0,
          'grid_power': 120.0,
          'created_at': now
              .subtract(const Duration(seconds: 6))
              .toIso8601String(),
          'diagnostics': {'mqtt_enabled': false},
        }, transport: 'supabase');

        final newerBle = SolarTelemetry.fromJson({
          'battery_voltage': 12.9,
          'created_at': now
              .subtract(const Duration(seconds: 1))
              .toIso8601String(),
        }, transport: 'ble');

        final picked = DeviceAvailabilityClassifier.selectFreshestSource(
          cloud: freshCloud,
          ble: newerBle,
          freshThresholdSec: 20,
          nowUtc: now,
        );
        expect(picked.source, TelemetryLinkSource.bluetoothLive);
        expect(picked.effective.batteryVoltage, 12.9);

        final cls = DeviceAvailabilityClassifier.classify(
          reading: freshCloud,
          freshness: FreshnessStatus.live,
          cloudLive: true,
          bleLive: false,
          supabase: const SupabaseSyncHealth(),
          ota: const OtaSessionState(),
          sensors: const [],
          isDaylight: false,
        );
        expect(cls.state, DeviceAvailabilityState.online);
        expect(cls.reason, contains('MQTT'));

        // Reset reason description check
        expect(V6Diagnostics.describeResetReason(9), contains('Brownout'));
      },
    );

    test(
      'Invalid chip temperature, low heap, stale cloud classification, and AlertEngine night/MQTT suppression work accurately',
      () {
        final now = DateTime.utc(2026, 12, 17, 15, 19); // 8:49 PM IST

        // Out-of-range temperature (-55C / 160C) rejected as invalid
        final badTempLow = V6Diagnostics.fromMap({
          'chip_temperature_c': -55.0,
          'free_heap': 10240,
          'largest_free_block': 4096,
        });
        final badTempHigh = V6Diagnostics.fromMap({'chip_temperature_c': 160});
        expect(badTempLow.hasValidChipTemperature, isFalse);
        expect(badTempHigh.hasValidChipTemperature, isFalse);
        expect(badTempLow.freeHeap, 10240);

        // Stale cloud telemetry classified as cloudDelayed (not offline if within offline cutoff)
        final staleReading = SolarTelemetry.fromJson({
          'battery_voltage': 12.6,
          'created_at': now
              .subtract(const Duration(seconds: 60))
              .toIso8601String(),
          'diagnostics': {'mqtt_enabled': false},
        });
        final staleCls = DeviceAvailabilityClassifier.classify(
          reading: staleReading,
          freshness: FreshnessStatus.delayed,
          cloudLive: true,
          bleLive: false,
          supabase: const SupabaseSyncHealth(),
          ota: const OtaSessionState(),
          sensors: const [],
          isDaylight: false,
        );
        expect(staleCls.state, DeviceAvailabilityState.cloudDelayed);

        // AlertEngine: night solar_valid=false & mqtt_enabled=false produce NO solar/MQTT alerts
        final engine = AlertEngine();
        final nightReport = SolarAnalyzer.analyze(
          current: SolarTelemetry(
            solarVoltage: 0.0,
            solarCurrent: 0.0,
            solarPower: 0.0,
            solarValid: false,
            batteryVoltage: 12.6,
            createdAt: now,
          ),
          config: const BatteryConfig(),
          sunProgress: 0.0,
          isNight: true,
          dailySolarKwh: 1.2,
          dailyPeakWatts: 250.0,
          astroState: SolarPositionCalculator.calculate(
            now,
            site: const SolarSiteConfig(),
          ),
          atInstant: now,
        );
        final window = List.generate(
          5,
          (i) => SolarTelemetry.fromJson({
            'solar_voltage': 0.0,
            'solar_current': 0.0,
            'solar_power': 0.0,
            'battery_voltage': 12.6,
            'created_at': now
                .subtract(Duration(seconds: 25 - i * 5))
                .toIso8601String(),
            'diagnostics': {'mqtt_enabled': false, 'solar_sensor_valid': false},
          }),
        );
        final alerts = engine.evaluate(
          AlertEvaluationInput(
            telemetry: window.last,
            rollingWindow: window,
            solarReport: nightReport,
            mqttReconnectsInWindow: 12,
            lastEsp32SeenUtc: now.subtract(const Duration(seconds: 5)),
            lastSupabaseSyncUtc: now.subtract(const Duration(seconds: 5)),
            nowUtc: now,
          ),
        );
        expect(alerts, isEmpty);
        expect(engine.activeAlerts, isEmpty);
      },
    );
  });
}
