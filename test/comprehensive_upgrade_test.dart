import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:supply/src/data/providers/historical_analytics_provider.dart';
import 'package:supply/src/data/providers/insights_provider.dart';
import 'package:supply/src/data/providers/ota_session_provider.dart';
import 'package:supply/src/data/providers/telemetry_provider.dart';
import 'package:supply/src/data/services/ble_firmware_updater.dart';
import 'package:supply/src/data/services/home_ble_service.dart';
import 'package:supply/src/data/services/notification_service.dart';
import 'package:supply/src/data/services/supabase_service.dart';
import 'package:supply/src/domain/models/solar_telemetry.dart';
import 'package:supply/src/domain/models/v6_diagnostics.dart';
import 'package:supply/src/domain/services/alert_engine.dart';
import 'package:supply/src/domain/services/battery_health_analyzer.dart';
import 'package:supply/src/domain/services/energy_integrator.dart';
import 'package:supply/src/domain/services/kseb_tariff_engine.dart';
import 'package:supply/src/domain/services/solar_analyzer.dart';
import 'package:supply/src/domain/services/solar_position.dart';
import 'package:supply/src/presentation/screens/analytics_screen.dart';
import 'package:supply/src/presentation/screens/solar_performance_screen.dart';
import 'package:supply/src/presentation/widgets/floating_glass_nav.dart';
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

  group('3. KSEB LT-I Tariff Calculator & ₹4,176 Reference Bill Regression Tests', () {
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
        DateTime istUtc(int h, int m) =>
            DateTime.utc(2026, 12, 17, h, m).subtract(KsebTodPeriod.istOffset);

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

    test(
      'Daily 6 kWh running cost does NOT dump full ₹112 bimonthly fixed charge (₹134 bug fixed) and insufficient history refuses fake cycle projection',
      () {
        final schedule = KsebTariffSchedule.ksercDec2024();
        final prevRef = KsebBillRecord.referenceNov2026(); // 503u -> 251.5 u/mo

        // Scenario matching live telemetry: ~6.08 kWh today, only 1 observed day out of 39 elapsed cycle days
        final evalInsufficient = KsebTariffEngine.evaluateCycleBilling(
          cycle: BillingCycleType.bimonthly,
          phase: ConnectionPhase.singlePhase,
          schedule: schedule,
          measuredCycleNlUnits: 4.49,
          measuredCycleOpUnits: 0.87,
          measuredCyclePkUnits: 0.72,
          todayNlUnits: 4.49,
          todayOpUnits: 0.87,
          todayPkUnits: 0.72,
          totalElapsedCycleDays: 39,
          validObservedDays: 1,
          observedDayEquivalents: 0.81,
          missingOrLegacyDays: 38,
          usingManualMeter: false,
          previousBill: prevRef,
        );

        // Today's variable running cost is ~₹43 (4.49*6.075 + 0.87*6.75 + 0.72*8.4375 + 10% duty), NEVER ₹134!
        expect(
          evalInsufficient.todayCost.variableTotalRs,
          inInclusiveRange(40.0, 46.0),
        );
        expect(
          evalInsufficient.projectionStatus,
          CycleProjectionStatus.insufficientData,
        );
        expect(evalInsufficient.projectedFinalBill, isNull);
        expect(evalInsufficient.insufficientDataReason, isNotNull);

        // Scenario with sufficient observed days (10 observed days out of 25 elapsed, missing 15 not treated as 0 kWh!)
        final evalReliable = KsebTariffEngine.evaluateCycleBilling(
          cycle: BillingCycleType.bimonthly,
          phase: ConnectionPhase.singlePhase,
          schedule: schedule,
          measuredCycleNlUnits: 50.0,
          measuredCycleOpUnits: 30.0,
          measuredCyclePkUnits: 15.0,
          todayNlUnits: 5.0,
          todayOpUnits: 3.0,
          todayPkUnits: 1.5,
          totalElapsedCycleDays: 25,
          validObservedDays: 10,
          observedDayEquivalents: 10.0,
          missingOrLegacyDays: 15,
          usingManualMeter: false,
          previousBill: prevRef,
        );

        expect(
          evalReliable.projectionStatus,
          CycleProjectionStatus.reliableTelemetry,
        );
        expect(evalReliable.projectedFinalBill, isNotNull);
        // Observed daily avg = 95 kWh / 10 observed days = 9.5 kWh/day (not 95 / 25!)
        expect(evalReliable.observedDailyAvgKwh, closeTo(9.5, 0.01));
        // Projected full 60d cycle = 570 kWh -> 285 u/mo -> Non-telescopic 251-300 band
        expect(
          evalReliable.projectedFinalBill!.totalUnits,
          closeTo(570.0, 0.1),
        );
        expect(evalReliable.projectedFinalBill!.rulingBaseRateRs, 6.75);
      },
    );
  });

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
                        CompactBatteryBankCard(
                          soc: 0.78,
                          voltage: 13.42,
                          trend: BatteryTrend.charging,
                          statusLabel: 'Charging',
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

        // Even with server clock skew where cloud timestamp looks newer than BLE,
        // active direct BLE stays prioritized as bluetoothLive while fresh.
        final skewedCloud = SolarTelemetry.fromJson({
          'battery_voltage': 12.8,
          'created_at': now.toIso8601String(),
        }, transport: 'supabase');
        final activeBle = SolarTelemetry.fromJson({
          'battery_voltage': 13.0,
          'created_at': now
              .subtract(const Duration(seconds: 4))
              .toIso8601String(),
        }, transport: 'ble');
        final blePriority = DeviceAvailabilityClassifier.selectFreshestSource(
          cloud: skewedCloud,
          ble: activeBle,
          freshThresholdSec: 20,
          nowUtc: now,
        );
        expect(blePriority.source, TelemetryLinkSource.bluetoothLive);
        expect(blePriority.effective.batteryVoltage, 13.0);
        expect(GraphTimeWindow.values.length, 10);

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

  group('7. V1.0.7 BLE Decoding, 1350 VA AC Source, Defaults & MPPT Hint', () {
    test(
      'HomeBleDecoder reassembles 1,300+ byte (~82 frame) ESP32 V6.2 packet across 4s',
      () {
        final decoder = HomeBleDecoder();
        final payload = <String, dynamic>{
          'device_id': 'ESP32_MAIN_GATEWAY',
          'solar_voltage': 33.4,
          'solar_current': 5.82,
          'solar_power': 194.39,
          'battery_voltage': 13.42,
          'grid_voltage': 239.2,
          'grid_current': 1.24,
          'grid_power': 265.0,
          'grid_frequency': 49.94,
          'grid_power_factor': 0.89,
          'grid_available': true,
          'wifi_rssi': -61,
          'firmware_version': '6.2.0',
          'uptime_s': 84512,
          'free_heap': 121400,
          'chip_temperature_c': 44.5,
          'ac_source': 'grid_likely',
          'ac_source_confirmed': false,
          'ac_source_method': 'software_voltage_window_v1',
          'ac_source_reason': 'voltage_above_guard_and_frequency_drift',
          'ac_source_agreement_pct': 92,
          'solar_session_kwh': 0.42,
          'grid_session_kwh': 1.88,
          'solar_lifetime_kwh': 12.6,
          'grid_lifetime_kwh': 65.2,
          'padding_note': List.filled(45, 'v62_telemetry_field').join('_'),
        };
        final bytes = utf8.encode(jsonEncode(payload));
        final count = (bytes.length + 15) ~/ 16;
        expect(count, greaterThan(40));
        expect(count, lessThanOrEqualTo(255));

        final start = DateTime.utc(2026, 12, 20, 6, 0, 0);
        Map<String, dynamic>? decoded;
        for (var i = 0; i < count; i++) {
          final sliceEnd = (i * 16 + 16).clamp(0, bytes.length);
          final frame = <int>[
            0xa1,
            7,
            i,
            count,
            ...bytes.sublist(i * 16, sliceEnd),
          ];
          // Simulate >2s burst (spread across ~3.5s) to verify 6s timeout
          final ts = start.add(Duration(milliseconds: i * 40));
          decoded = decoder.add(frame, now: ts);
        }

        expect(decoded, isNotNull);
        expect(decoded!['device_id'], 'ESP32_MAIN_GATEWAY');
        expect(decoded['firmware_version'], '6.2.0');
        expect(decoder.decodedPackets, 1);
        expect(decoder.droppedPackets, 0);
      },
    );

    test(
      '1350 VA multi-evidence AC source classifier separates KSEB sag bypass from crystal-locked inverter',
      () {
        // Real Supabase signature: 4452.5 W @ 226 V (>1350 VA rating) => KSEB likely, NOT inverter!
        final heavySag = SolarTelemetry.fromJson({
          'grid_voltage': 226.4,
          'grid_current': 19.7,
          'grid_power': 4452.5,
          'grid_frequency': 49.94,
          'grid_available': true,
          'battery_voltage': 12.6,
          'diagnostics': {
            'ac_source': 'inverter_likely',
            'ac_source_confirmed': false,
            'ac_source_frequency_sd_hz': 0.08,
          },
        });
        final heavyEval = heavySag.evaluateAcSource(230.0);
        expect(heavyEval.assessment, AcSourceAssessment.ksebLikely);
        expect(heavyEval.evidenceTags, contains('>1350 VA'));

        // Crystal-locked 50.00 Hz @ 224.6 V, 250 W load, battery sagged at night => Inverter likely
        final realInverter = SolarTelemetry.fromJson({
          'grid_voltage': 224.6,
          'grid_current': 1.15,
          'grid_power': 250.0,
          'grid_frequency': 50.00,
          'grid_available': true,
          'solar_power': 0.0,
          'battery_voltage': 11.92,
          'diagnostics': {
            'ac_source_frequency_sd_hz': 0.005,
            'ac_source_voltage_sd_v': 0.34,
          },
        });
        final invEval = realInverter.evaluateAcSource(230.0);
        expect(invEval.assessment, AcSourceAssessment.inverterLikely);
        expect(invEval.evidenceTags, contains('50 Hz lock'));

        // Drifting grid frequency @ 241 V => KSEB likely
        final gridNormal = SolarTelemetry.fromJson({
          'grid_voltage': 241.2,
          'grid_current': 1.4,
          'grid_power': 310.0,
          'grid_frequency': 49.91,
          'grid_available': true,
          'diagnostics': {'ac_source_frequency_sd_hz': 0.102},
        });
        expect(
          gridNormal.evaluateAcSource(230.0).assessment,
          AcSourceAssessment.ksebLikely,
        );

        // Battery elevated to 13.4 V under 180 W AC load with zero solar => KSEB mains charger likely
        final mainsCharge = SolarTelemetry.fromJson({
          'grid_voltage': 227.5,
          'grid_current': 0.85,
          'grid_power': 180.0,
          'grid_frequency': 49.95,
          'grid_available': true,
          'solar_power': 0.0,
          'battery_voltage': 13.4,
        });
        expect(
          mainsCharge.evaluateAcSource(230.0).assessment,
          AcSourceAssessment.ksebLikely,
        );

        // Legacy packet with only 220 V still resolves inverterLikely
        final legacyInv = SolarTelemetry.fromJson({
          'grid_voltage': 220.0,
          'grid_available': true,
        });
        expect(
          legacyInv.evaluateAcSource(230.0).assessment,
          AcSourceAssessment.inverterLikely,
        );

        // Live 2026-12-20 05:44:45 regression: KSEB at 237.3 V, 50.00 Hz, hz_sd=0, solar=22.38 W!
        // Previously flipped to Unknown + AcSourceMode.off (showing 0 W on AC Load & Grid)!
        final liveKsebFlatHz = SolarTelemetry.fromJson({
          'grid_voltage': 237.3,
          'grid_current': 1.39,
          'grid_power': 305.3,
          'grid_frequency': 50.00,
          'grid_power_factor': 0.93,
          'grid_available': true,
          'battery_voltage': 13.64,
          'solar_power': 22.38,
          'diagnostics': {
            'ac_source': 'grid_likely',
            'ac_source_confirmed': false,
            'ac_source_frequency_sd_hz': 0.0,
            'ac_source_voltage_sd_v': 0.25,
          },
        });
        final liveEval = liveKsebFlatHz.evaluateAcSource(230.0);
        expect(liveEval.assessment, AcSourceAssessment.ksebLikely);
        expect(liveEval.mode, AcSourceMode.ksebGrid);

        // Invariant: while AC is present (>5 V), evaluateAcSource MUST NEVER return AcSourceMode.off!
        final ambiguous = SolarTelemetry.fromJson({
          'grid_voltage': 228.0,
          'grid_current': 1.0,
          'grid_power': 210.0,
          'grid_frequency': 50.0,
          'grid_available': true,
          'battery_voltage': 12.6,
          'solar_power': 30.0,
          'diagnostics': {'ac_source_frequency_sd_hz': 0.07},
        });
        expect(ambiguous.evaluateAcSource(230.0).mode, isNot(AcSourceMode.off));
      },
    );

    test(
      'AlertSettings turns Device offline alert OFF by default and live status ON',
      () {
        const defaults = AlertSettings();
        expect(defaults.offline, isFalse);
        expect(defaults.liveNotification, isTrue);
        expect(defaults.battery, isTrue);
      },
    );

    test(
      'MPPT comparison helper computes est. NOVA-40 output and suggested ACS712 divisor',
      () {
        final hint = calculateMpptCalibrationHint(
          measuredPvKwh: 0.67,
          mpptDisplayedKwh: 0.45,
          currentDivisor: 0.033,
          mpptEfficiency: 0.92,
        );
        expect(hint.estMpptOutputKwh, closeTo(0.6164, 0.001));
        expect(hint.ratioVsPvInput, closeTo(0.6716, 0.005));
        expect(hint.suggestedDivisor, closeTo(0.045, 0.001));
        expect(hint.withinFirmwareRange, isFalse);
      },
    );

    test(
      'InsightsSettings defaults to ₹6.75/kWh instead of legacy USD \$0.20',
      () {
        const defaults = InsightsSettings();
        expect(defaults.currencySymbol, '₹');
        expect(defaults.tariffPerKwh, 6.75);
        expect(defaults.solarSavings(2.0), closeTo(13.5, 0.001));
      },
    );

    testWidgets('FloatingGlassNav switches active destination on tap', (
      tester,
    ) async {
      var selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              bottomNavigationBar: FloatingGlassNav(
                selectedIndex: selected,
                onSelected: (i) => setState(() => selected = i),
                items: const [
                  FloatingNavItem(
                    icon: Icons.dashboard_outlined,
                    selectedIcon: Icons.dashboard_rounded,
                    label: 'Overview',
                  ),
                  FloatingNavItem(
                    icon: Icons.show_chart_rounded,
                    selectedIcon: Icons.area_chart_rounded,
                    label: 'Graphs',
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Graphs'));
      await tester.pumpAndSettle();
      expect(selected, 1);
    });

    test(
      'Small ACS712 zero-offset drift with valid PV voltage reports 0.0 A / 0.0 W instead of Unavailable, while genuine reverse current stays Unavailable',
      () {
        // Real 2026-12-20 06:26:44 row: 41.62 V Voc, -0.81 A offset drift vs 1.250 V stale midpoint
        final driftReading = SolarTelemetry.fromJson({
          'solar_voltage': 41.62,
          'solar_current': null,
          'solar_power': null,
          'battery_voltage': 13.05,
          'diagnostics': {
            'solar_sensor_valid': true,
            'current_sensor_valid': false,
            'current_fault': 'reverse_or_offset_error',
            'current_adc_v': 1.2232,
            'current_zero_v': 1.25,
            'current_sensitivity_v_per_a': 0.033,
            'current_unfiltered_a': -0.812,
          },
        });
        expect(driftReading.hasSolarVoltage, isTrue);
        expect(driftReading.hasSolarCurrent, isTrue);
        expect(driftReading.solarCurrent, 0.0);
        expect(driftReading.solarPower, 0.0);
        expect(
          driftReading.v6Diagnostics?.currentFault,
          'reverse_or_offset_error',
        );

        // Genuine reverse wiring (-4.5 A) MUST still report Unavailable!
        final reversedWiring = SolarTelemetry.fromJson({
          'solar_voltage': 41.62,
          'solar_current': null,
          'solar_power': null,
          'diagnostics': {
            'solar_sensor_valid': true,
            'current_sensor_valid': false,
            'current_fault': 'reverse_or_offset_error',
            'current_unfiltered_a': -4.5,
          },
        });
        expect(reversedWiring.hasSolarCurrent, isFalse);
      },
    );

    test(
      'Parses V6.3 local hotspot, offline LittleFS queue & MTU-sized BLE chunks',
      () {
        final v63 = SolarTelemetry.fromJson({
          'firmware_version': '6.3.0',
          'solar_voltage': 36.5,
          'solar_current': 4.2,
          'solar_power': 153.3,
          'diagnostics': {
            'local_ap_active': true,
            'local_ap_ssid': 'Keravolt-Gateway',
            'local_ap_clients': 1,
            'ble_subscribed': true,
            'ota_free_space_bytes': 1966080,
            'offline_fs_ready': true,
            'offline_pending_count': 42,
            'offline_pending_bytes': 2184,
            'offline_fs_total_bytes': 196608,
            'offline_fs_used_bytes': 8192,
            'offline_last_flush_code': 201,
          },
        });
        final d = v63.v6Diagnostics!;
        expect(d.localApActive, isTrue);
        expect(d.localApSsid, 'Keravolt-Gateway');
        expect(d.localApClients, 1);
        expect(d.bleSubscribed, isTrue);
        expect(d.otaFreeSpaceBytes, 1966080);
        expect(d.offlineFsReady, isTrue);
        expect(d.offlinePendingCount, 42);
        expect(d.offlinePendingBytes, 2184);
        expect(d.offlineFsTotalBytes, 196608);
        expect(d.offlineFsUsedBytes, 8192);
        expect(d.offlineLastFlushCode, 201);

        // Verify HomeBleDecoder accepts V6.3 180-byte MTU-sized 0xA1 chunks
        final payload = jsonEncode({
          'device_id': 'ESP32_MAIN_GATEWAY',
          'firmware_version': '6.3.0',
          'solar_voltage': 36.5,
          'solar_power': 153.3,
          'local_ap_active': true,
          'offline_pending_count': 42,
          'note': List.filled(260, 'x').join(),
        });
        final bytes = utf8.encode(payload);
        final decoder = HomeBleDecoder();
        const chunk = 180;
        final count = (bytes.length + chunk - 1) ~/ chunk;
        Map<String, dynamic>? decoded;
        for (var i = 0; i < count; i++) {
          final end = (i + 1) * chunk < bytes.length
              ? (i + 1) * chunk
              : bytes.length;
          decoded = decoder.add([
            0xa1,
            7,
            i,
            count,
            ...bytes.sublist(i * chunk, end),
          ]);
        }
        expect(decoded, isNotNull);
        expect(decoded!['firmware_version'], '6.3.0');
        expect(decoded['offline_pending_count'], 42);
      },
    );

    test(
      'Smart alerts trigger grid surge (>250V), PK heavy load (>900W), and clear-sky loose panel fault',
      () {
        final engine = AlertEngine();
        // 19:30 IST = 14:00 UTC (PK 125% period)
        final pkUtc = DateTime.utc(2026, 12, 23, 14, 0);
        final surgeAndPk = SolarTelemetry.fromJson({
          'grid_voltage': 250.7,
          'grid_current': 4.1,
          'grid_power': 960.0,
          'grid_frequency': 50.0,
          'grid_available': true,
          'solar_voltage': 38.0,
          'solar_current': 0.0,
          'solar_power': 0.0,
          'battery_voltage': 12.6,
          'created_at': pkUtc.toIso8601String(),
        });
        final inputPk = AlertEvaluationInput(
          telemetry: surgeAndPk,
          rollingWindow: [surgeAndPk, surgeAndPk, surgeAndPk],
          cloudCoverPct: 10.0,
          solarElevationDeg: 35.0,
          zeroSolarDaylightMinutes: 35,
          lastEsp32SeenUtc: pkUtc,
          lastSupabaseSyncUtc: pkUtc,
          nowUtc: pkUtc,
        );
        for (var i = 0; i < 3; i++) {
          engine.evaluate(inputPk);
        }
        final ids = engine.activeAlerts.map((a) => a.id).toSet();
        expect(ids, contains(AlertRuleId.gridVoltageSurge));
        expect(ids, contains(AlertRuleId.peakTariffHeavyLoad));
        expect(ids, contains(AlertRuleId.possibleLoosePanelOrMc4));

        // Outside PK (10:00 UTC = 15:30 IST) and normal voltage clears surge & PK alerts
        final nlUtc = DateTime.utc(2026, 12, 23, 10, 0);
        final normal = SolarTelemetry.fromJson({
          'grid_voltage': 236.0,
          'grid_current': 1.2,
          'grid_power': 260.0,
          'grid_frequency': 50.0,
          'grid_available': true,
          'solar_voltage': 34.0,
          'solar_current': 4.0,
          'solar_power': 136.0,
          'battery_voltage': 13.2,
          'created_at': nlUtc.toIso8601String(),
        });
        engine.evaluate(
          AlertEvaluationInput(
            telemetry: normal,
            rollingWindow: [normal],
            cloudCoverPct: 80.0,
            solarElevationDeg: 20.0,
            zeroSolarDaylightMinutes: 0,
            lastEsp32SeenUtc: nlUtc,
            lastSupabaseSyncUtc: nlUtc,
            nowUtc: nlUtc,
          ),
        );
        expect(engine.activeAlerts, isEmpty);
      },
    );

    test(
      'BatteryHealthAnalyzer flags deep discharges & undercharge without inventing score for <2 days',
      () {
        final empty = BatteryHealthAnalyzer.evaluate(dailyRows: const []);
        expect(empty.hasScore, isFalse);
        expect(empty.grade, BatteryHealthGrade.insufficientData);

        final sample = BatteryHealthAnalyzer.evaluate(
          dailyRows: [
            DailyBatterySnapshot(
              date: DateTime(2026, 12, 13),
              minV: 12.05,
              maxV: 13.97,
            ),
            DailyBatterySnapshot(
              date: DateTime(2026, 12, 20),
              minV: 10.70,
              maxV: 14.49,
            ),
            DailyBatterySnapshot(
              date: DateTime(2026, 12, 21),
              minV: 9.50,
              maxV: 15.31,
            ),
            DailyBatterySnapshot(
              date: DateTime(2026, 12, 22),
              minV: 10.59,
              maxV: 15.11,
            ),
          ],
        );
        expect(sample.hasScore, isTrue);
        expect(sample.deepDischargeDays, 3);
        expect(sample.severeDischargeDays, 1);
        expect(sample.underchargedDays, 1);
        expect(sample.overVoltageDays, 2);
        expect(sample.sulfationRisk, 'Moderate');
        expect(sample.score!, lessThan(80));
      },
    );
  });
}
