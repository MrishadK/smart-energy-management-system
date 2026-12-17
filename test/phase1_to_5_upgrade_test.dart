import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supply/src/data/services/home_ble_service.dart';
import 'package:supply/src/data/services/mqtt_service.dart';
import 'package:supply/src/data/services/supabase_service.dart';
import 'package:supply/src/domain/models/solar_telemetry.dart';
import 'package:supply/src/domain/services/alert_engine.dart';
import 'package:supply/src/domain/services/battery_estimator.dart';
import 'package:supply/src/domain/services/energy_integrator.dart';
import 'package:supply/src/domain/services/solar_analyzer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 1.1: Timestamp-based Trapezoidal Energy Integration', () {
    test(
      'constant 100W for 1 hour produces ~0.100 kWh at 5s, 10s, and 12s intervals',
      () {
        for (final intervalSec in [5, 10, 12]) {
          final start = DateTime.utc(2026, 12, 15, 10, 0, 0);
          final samples = <SolarTelemetry>[];
          for (var sec = 0; sec <= 3600; sec += intervalSec) {
            samples.add(
              SolarTelemetry(
                solarVoltage: 40.0,
                solarCurrent: 2.5,
                solarPower: 100.0,
                gridVoltage: 235.0,
                gridCurrent: 0.45,
                gridPower: 100.0,
                gridAvailable: true,
                gridValid: true,
                gridActivePowerMeasured: true,
                solarValid: true,
                createdAt: start.add(Duration(seconds: sec)),
              ),
            );
          }
          final res = EnergyIntegrator.integrate(samples);
          expect(res.solarKwh, closeTo(0.100, 0.002));
          expect(res.acTotalKwh, closeTo(0.100, 0.002));
          expect(res.ksebGridKwh, closeTo(0.100, 0.002));
          expect(res.inverterAcKwh, closeTo(0.0, 0.0001));
        }
      },
    );

    test(
      'handles irregular intervals, out-of-order rows, and duplicate timestamps',
      () {
        final t0 = DateTime.utc(2026, 12, 15, 8, 0, 0);
        final raw = [
          SolarTelemetry(
            solarPower: 200,
            solarValid: true,
            createdAt: t0.add(const Duration(seconds: 25)),
          ),
          SolarTelemetry(solarPower: 100, solarValid: true, createdAt: t0),
          SolarTelemetry(
            solarPower: 100,
            solarValid: false,
            createdAt: t0,
          ), // duplicate
          SolarTelemetry(
            solarPower: 150,
            solarValid: true,
            createdAt: t0.add(const Duration(seconds: 11)),
          ),
        ];

        final res = EnergyIntegrator.integrate(raw);
        // 0->11s avg(100,150)=125W*11s; 11->25s avg(150,200)=175W*14s
        final expectedKwh = (125.0 * 11.0 + 175.0 * 14.0) / 3600000.0;
        expect(res.duplicateTimestamps, 1);
        expect(res.validRecords, 3);
        expect(res.solarKwh, closeTo(expectedKwh, 1e-9));
      },
    );

    test(
      'skips missing sensor channels independently without inserting zero',
      () {
        final t0 = DateTime.utc(2026, 12, 15, 9, 0, 0);
        final raw = [
          SolarTelemetry(
            solarPower: 180,
            solarValid: true,
            gridVoltage: 235,
            gridPower: 360,
            gridAvailable: true,
            gridValid: true,
            gridActivePowerMeasured: true,
            createdAt: t0,
          ),
          // Solar missing here, AC still valid
          SolarTelemetry(
            solarPower: 0,
            solarValid: false,
            gridVoltage: 235,
            gridPower: 360,
            gridAvailable: true,
            gridValid: true,
            gridActivePowerMeasured: true,
            createdAt: t0.add(const Duration(seconds: 12)),
          ),
          SolarTelemetry(
            solarPower: 180,
            solarValid: true,
            gridVoltage: 235,
            gridPower: 360,
            gridAvailable: true,
            gridValid: true,
            gridActivePowerMeasured: true,
            createdAt: t0.add(const Duration(seconds: 24)),
          ),
        ];

        final res = EnergyIntegrator.integrate(raw);
        expect(
          res.solarKwh,
          0.0,
        ); // never integrated across invalid solar sample
        expect(res.acTotalKwh, closeTo(360.0 * 24.0 / 3600000.0, 1e-9));
      },
    );

    test(
      'does not integrate across gaps exceeding maxGap and tracks missing duration',
      () {
        final t0 = DateTime.utc(2026, 12, 15, 12, 0, 0);
        final raw = [
          SolarTelemetry(solarPower: 300, solarValid: true, createdAt: t0),
          SolarTelemetry(
            solarPower: 300,
            solarValid: true,
            createdAt: t0.add(const Duration(seconds: 10)),
          ),
          // 5-minute outage (>30s maxGap)
          SolarTelemetry(
            solarPower: 300,
            solarValid: true,
            createdAt: t0.add(const Duration(seconds: 310)),
          ),
          SolarTelemetry(
            solarPower: 300,
            solarValid: true,
            createdAt: t0.add(const Duration(seconds: 320)),
          ),
        ];

        final res = EnergyIntegrator.integrate(
          raw,
          maxGap: const Duration(seconds: 30),
        );
        expect(res.gapCount, 1);
        expect(res.coveredDuration.inSeconds, 20);
        expect(res.missingDuration.inSeconds, 300);
        expect(res.solarKwh, closeTo(300.0 * 20.0 / 3600000.0, 1e-9));
      },
    );

    test('splits energy accurately across local midnight boundaries', () {
      final day1Late = DateTime(2026, 12, 14, 23, 59, 50).toUtc();
      final day2Early = DateTime(2026, 12, 15, 0, 0, 10).toUtc();
      final raw = [
        SolarTelemetry(
          gridVoltage: 235,
          gridPower: 360,
          gridAvailable: true,
          gridValid: true,
          gridActivePowerMeasured: true,
          createdAt: day1Late,
        ),
        SolarTelemetry(
          gridVoltage: 235,
          gridPower: 360,
          gridAvailable: true,
          gridValid: true,
          gridActivePowerMeasured: true,
          createdAt: day2Early,
        ),
      ];

      final byDay = EnergyIntegrator.integrateByLocalDay(raw);
      final d1 = byDay[DateTime(2026, 12, 14)]!;
      final d2 = byDay[DateTime(2026, 12, 15)]!;
      // 10s on day 1 + 10s on day 2 at 360W = 0.001 kWh each
      expect(d1.acTotalKwh, closeTo(0.001, 1e-6));
      expect(d2.acTotalKwh, closeTo(0.001, 1e-6));
    });

    test('handles cumulative firmware energy counter reboots & resets', () {
      final t0 = DateTime.utc(2026, 12, 15, 10, 0, 0);
      final samples = [
        SolarTelemetry(gridEnergy: 10.0, createdAt: t0),
        SolarTelemetry(
          gridEnergy: 10.4,
          createdAt: t0.add(const Duration(minutes: 10)),
        ),
        // Reboot resets counter to 0.05
        SolarTelemetry(
          gridEnergy: 0.05,
          createdAt: t0.add(const Duration(minutes: 11)),
        ),
        SolarTelemetry(
          gridEnergy: 0.25,
          createdAt: t0.add(const Duration(minutes: 20)),
        ),
      ];

      final delta = EnergyIntegrator.integrateCumulativeCounter(samples);
      expect(delta, closeTo(0.4 + 0.05 + 0.20, 1e-6));
    });
  });

  group('Phase 1.2 & 4.12: Battery SoC, Flow States & Peukert Runtime', () {
    test(
      'uses resting lookup table, compensates charging surface voltage & retains stale on missing sensor',
      () {
        final estimator = BatteryEstimator();
        const config = BatteryConfig();
        final now = DateTime.now().toUtc();

        // Resting 12.20V -> ~60% SoC on flooded lead-acid table
        final resting = SolarTelemetry(
          batteryVoltage: 12.20,
          batteryVoltageValid: true,
          solarVoltage: 0.0,
          solarPower: 0.0,
          solarValid: true,
          createdAt: now,
          sourceTransport: 'mqtt',
        );
        final est1 = estimator.estimateSoc(resting, config);
        expect(est1.isAvailable, isTrue);
        expect(est1.soc!, closeTo(0.60, 0.02));
        expect(est1.confidence, SocConfidence.high);

        // Active bulk charging at 13.8V with 200W solar must NOT report 100% resting immediately
        final charging = SolarTelemetry(
          batteryVoltage: 13.80,
          batteryVoltageValid: true,
          solarVoltage: 40.0,
          solarCurrent: 5.0,
          solarPower: 200.0,
          solarValid: true,
          createdAt: now.add(const Duration(seconds: 5)),
          sourceTransport: 'mqtt',
        );
        final est2 = estimator.estimateSoc(charging, config);
        expect(est2.isChargingCompensated, isTrue);
        expect(est2.confidence, isNot(SocConfidence.high));
        expect(est2.soc!, lessThan(0.95));

        // Missing battery sensor retains last valid estimate as stale, NEVER 0%
        final missingBatt = SolarTelemetry(
          batteryVoltage: 0.0,
          batteryVoltageValid: false,
          createdAt: now.add(const Duration(seconds: 10)),
        );
        final est3 = estimator.estimateSoc(missingBatt, config);
        expect(est3.isAvailable, isTrue);
        expect(est3.isStale, isTrue);
        expect(est3.soc, est2.soc);

        // Fresh estimator with no prior reading returns unavailable (null), NOT 0%
        final freshEstimator = BatteryEstimator();
        final estUnavailable = freshEstimator.estimateSoc(missingBatt, config);
        expect(estUnavailable.isAvailable, isFalse);
        expect(estUnavailable.soc, isNull);
      },
    );

    test('does not treat legacy mirrored solar current as battery current', () {
      final legacy = SolarTelemetry.fromJson({
        'solar_voltage': 40.0,
        'solar_current': 6.0,
        'solar_power': 240.0,
        'battery_voltage': 12.5,
        'battery_current': 6.0, // firmware_v2 mirrors solar_current
        'battery_power': 75.0,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      expect(legacy.hasBatteryCurrentSensor, isFalse);
      expect(legacy.batteryCurrentValid, isFalse);
    });

    test(
      'Peukert runtime prediction computes expected, best, and worst bounds',
      () {
        const config = BatteryConfig(
          capacityAh: 100.0,
          peukertExponent: 1.18,
          safeReserveSoc: 0.50,
        );
        final pred = BatteryEstimator.predictRuntime(
          socEstimate: const BatterySocEstimate(
            soc: 0.80,
            restingEquivalentVoltage: 12.42,
            rawVoltage: 12.42,
            confidence: SocConfidence.high,
            summaryLabel: 'Estimated',
          ),
          config: config,
          acLoadWatts: 300.0,
        );

        expect(pred.isCalculable, isTrue);
        expect(pred.expectedHours!, greaterThan(0.5));
        expect(pred.bestCaseHours!, greaterThan(pred.expectedHours!));
        expect(pred.worstCaseHours!, lessThan(pred.expectedHours!));
      },
    );
  });

  group('Phase 3: AC Power, Freshness, BLE Framing & Relay Lifecycle', () {
    test(
      'separates Active Power W from Apparent Power VA and rejects missing PF fallback',
      () {
        // Measured W + VA both tracked separately
        final measured = SolarTelemetry.fromJson({
          'grid_voltage': 230.0,
          'grid_current': 2.0,
          'grid_power': 400.0,
          'grid_power_factor': 0.87,
        });
        expect(measured.gridPower, 400.0);
        expect(measured.gridApparentPowerVa, closeTo(460.0, 0.01));
        expect(measured.hasValidAcActivePower, isTrue);

        // Missing W and missing PF must NOT assume PF = 1.0
        final missingPf = SolarTelemetry.fromJson({
          'grid_voltage': 230.0,
          'grid_current': 2.0,
        });
        expect(missingPf.gridApparentPowerVa, closeTo(460.0, 0.01));
        expect(missingPf.hasValidAcActivePower, isFalse);

        // Missing W with valid PF computes W = V * I * PF
        final calcWithPf = SolarTelemetry.fromJson({
          'grid_voltage': 230.0,
          'grid_current': 2.0,
          'grid_power_factor': 0.80,
        });
        expect(calcWithPf.hasValidAcActivePower, isTrue);
        expect(calcWithPf.gridActivePowerCalculated, isTrue);
        expect(calcWithPf.gridPower, closeTo(368.0, 0.01));
      },
    );

    test('freshness never marks cached telemetry as live', () {
      final now = DateTime.now().toUtc();
      final cached = SolarTelemetry(
        batteryVoltage: 12.6,
        batteryVoltageValid: true,
        createdAt: now.subtract(const Duration(seconds: 3)),
        sourceTransport: 'cache',
      );
      expect(cached.isFresh, isFalse);
      expect(cached.freshnessFor(now: now), FreshnessStatus.stale);

      final mqttLive = cached.copyWith(sourceTransport: 'mqtt');
      expect(mqttLive.isFresh, isTrue);
      expect(mqttLive.freshnessFor(now: now), FreshnessStatus.live);
    });

    test(
      'HomeBleDecoder reassembles packets and drops corrupt/incomplete frames',
      () {
        final decoder = HomeBleDecoder();
        final jsonBytes = utf8.encode(
          jsonEncode({'battery_voltage': 12.6, 'sample_age_ms': 10}),
        );
        final mid = jsonBytes.length ~/ 2;
        final frame0 = [0xa1, 1, 0, 2, ...jsonBytes.sublist(0, mid)];
        final frame1 = [0xa1, 1, 1, 2, ...jsonBytes.sublist(mid)];

        expect(decoder.add(frame0), isNull);
        final out = decoder.add(frame1);
        expect(out, isNotNull);
        expect(out!['battery_voltage'], 12.6);
        expect(decoder.decodedPackets, 1);

        // Sequence mismatch drops partial frame
        decoder.add([0xa1, 2, 0, 2, ...jsonBytes.sublist(0, 5)]);
        expect(
          decoder.add([0xa1, 3, 0, 2, ...jsonBytes.sublist(0, 5)]),
          isNull,
        );
        expect(decoder.droppedPackets, 1);
      },
    );

    test(
      'RelayCommandNotifier tracks Requested -> Pending -> Acknowledged -> Applied',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final notifier = container.read(relayCommandProvider.notifier);
        const rev = '2026-12-15T10:00:00Z';

        notifier.startRequested(
          commandId: rev,
          targetCmd: 1,
          transport: 'cloud',
        );
        expect(
          container.read(relayCommandProvider).phase,
          RelayCommandPhase.requested,
        );

        notifier.markPending();
        expect(
          container.read(relayCommandProvider).phase,
          RelayCommandPhase.pending,
        );

        // Intermediate firmware ack before relay physically flips
        notifier.observeTelemetry(
          SolarTelemetry(
            relayStatus: false,
            autoMode: false,
            ackRevision: rev,
            createdAt: DateTime.now().toUtc(),
            sourceTransport: 'mqtt',
          ),
        );
        expect(
          container.read(relayCommandProvider).phase,
          RelayCommandPhase.acknowledged,
        );

        // Physical telemetry confirms relayStatus == true
        notifier.observeTelemetry(
          SolarTelemetry(
            relayStatus: true,
            autoMode: false,
            ackRevision: rev,
            createdAt: DateTime.now().toUtc(),
            sourceTransport: 'mqtt',
          ),
        );
        expect(
          container.read(relayCommandProvider).phase,
          RelayCommandPhase.applied,
        );
      },
    );

    test(
      'RelayCommandNotifier unlocks controls on pending and does not falsely time out without relay_status',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final notifier = container.read(relayCommandProvider.notifier);
        notifier.startRequested(
          commandId: 'rev-1',
          targetCmd: 1,
          transport: 'cloud',
        );
        expect(container.read(relayCommandProvider).isInFlight, isTrue);

        notifier.markPending();
        final pending = container.read(relayCommandProvider);
        expect(pending.phase, RelayCommandPhase.pending);
        expect(pending.isInFlight, isFalse);

        // Supabase telemetry without relay_status keeps pending without failing
        notifier.observeTelemetry(
          SolarTelemetry(
            batteryVoltage: 12.6,
            batteryVoltageValid: true,
            createdAt: DateTime.now().toUtc(),
            sourceTransport: 'supabase',
          ),
        );
        expect(
          container.read(relayCommandProvider).phase,
          RelayCommandPhase.pending,
        );
      },
    );

    test(
      'SolarTelemetry preserves solarVoltageValid even when current/power are null',
      () {
        final t = SolarTelemetry.fromJson({
          'solar_voltage': 19.4,
          'solar_current': null,
          'solar_power': null,
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
        expect(t.hasSolarVoltage, isTrue);
        expect(t.hasSolarCurrent, isFalse);
        expect(t.solarValid, isTrue);
        expect(t.solarVoltage, closeTo(19.4, 0.01));
      },
    );

    test(
      'MQTT credential repository resolves unconfigured cleanly without hardcoded secrets',
      () async {
        SharedPreferences.setMockInitialValues({});
        final repo = MqttCredentialRepository();
        final creds = await repo.resolve(deviceId: 'ESP32_MAIN_GATEWAY');
        expect(creds, isNull);

        await MqttCredentialRepository.saveLocalCredentials(
          host: 'example.broker',
          port: 8883,
          username: 'dev1',
          password: 'secret-user-input',
        );
        final saved = await repo.resolve(deviceId: 'ESP32_MAIN_GATEWAY');
        expect(saved?.host, 'example.broker');
        expect(saved?.origin, 'device_local');
      },
    );
  });

  group('Phase 2 & 4: Bucket Aggregation, Solar Analysis & Alert Engine', () {
    test(
      'buildTelemetryBuckets preserves min/max spikes while computing bucket averages and kWh',
      () {
        final t0 = DateTime.utc(2026, 12, 15, 11, 0, 0);
        final samples = [
          SolarTelemetry(
            solarVoltage: 40,
            solarPower: 100,
            solarValid: true,
            createdAt: t0,
          ),
          SolarTelemetry(
            solarVoltage: 40,
            solarPower: 350,
            solarValid: true,
            createdAt: t0.add(const Duration(seconds: 10)),
          ), // spike
          SolarTelemetry(
            solarVoltage: 40,
            solarPower: 100,
            solarValid: true,
            createdAt: t0.add(const Duration(seconds: 20)),
          ),
        ];

        final buckets = buildTelemetryBuckets(
          samples,
          bucketSeconds: 60,
          ksebThreshold: 230.0,
          maxGapSeconds: 30,
        );
        expect(buckets.length, 1);
        expect(buckets.first.solarMinW, 100.0);
        expect(buckets.first.solarMaxW, 350.0);
        expect(buckets.first.solarAvgW, closeTo(183.33, 0.1));
      },
    );

    test(
      'AlertEngine debounces noisy spikes and auto-resolves with hysteresis',
      () {
        final engine = AlertEngine();
        final now = DateTime.now().toUtc();
        const thresholds = AlertThresholds(
          lowBatteryVolts: 11.6,
          debounceSamples: 3,
        );

        SolarTelemetry pkt(double v, int sec) => SolarTelemetry(
          batteryVoltage: v,
          batteryVoltageValid: true,
          solarValid: true,
          gridValid: true,
          createdAt: now.add(Duration(seconds: sec)),
          sourceTransport: 'mqtt',
        );

        // Single noisy dip must NOT trigger alert
        engine.evaluate(
          AlertEvaluationInput(
            telemetry: pkt(11.4, 0),
            rollingWindow: [pkt(11.4, 0)],
            nowUtc: now,
          ),
          thresholds: thresholds,
        );
        expect(engine.activeAlerts, isEmpty);

        // 3 consecutive low samples trigger sustainedLowBattery
        engine.evaluate(
          AlertEvaluationInput(
            telemetry: pkt(11.4, 1),
            rollingWindow: [pkt(11.4, 0), pkt(11.4, 1)],
            nowUtc: now.add(const Duration(seconds: 1)),
          ),
          thresholds: thresholds,
        );
        final triggered = engine.evaluate(
          AlertEvaluationInput(
            telemetry: pkt(11.4, 2),
            rollingWindow: [pkt(11.4, 0), pkt(11.4, 1), pkt(11.4, 2)],
            nowUtc: now.add(const Duration(seconds: 2)),
          ),
          thresholds: thresholds,
        );
        expect(
          triggered.any((a) => a.id == AlertRuleId.sustainedLowBattery),
          isTrue,
        );

        // Hysteresis: 11.7V is above 11.6V but < 11.9V (11.6 + 0.3), so stays active
        engine.evaluate(
          AlertEvaluationInput(
            telemetry: pkt(11.7, 3),
            rollingWindow: [pkt(11.7, 3)],
            nowUtc: now.add(const Duration(seconds: 3)),
          ),
          thresholds: thresholds,
        );
        expect(
          engine.activeAlerts.any(
            (a) => a.id == AlertRuleId.sustainedLowBattery,
          ),
          isTrue,
        );

        // Recovery >= 11.95V resolves automatically
        engine.evaluate(
          AlertEvaluationInput(
            telemetry: pkt(12.0, 4),
            rollingWindow: [pkt(12.0, 4)],
            nowUtc: now.add(const Duration(seconds: 4)),
          ),
          thresholds: thresholds,
        );
        expect(
          engine.activeAlerts.any(
            (a) => a.id == AlertRuleId.sustainedLowBattery,
          ),
          isFalse,
        );
        expect(engine.history.first.resolvedAt, isNotNull);
      },
    );

    test(
      'SolarAnalyzer distinguishes MPPT absorption limit from shading fault',
      () {
        // Midday in Nooradi: 12:30 PM IST = 07:00 UTC
        final middayUtc = DateTime.utc(2026, 12, 17, 7, 0);
        final report = SolarAnalyzer.analyze(
          current: SolarTelemetry(
            solarVoltage: 42.0,
            solarCurrent: 0.6,
            solarPower: 25.0,
            batteryVoltage: 13.85,
            batteryVoltageValid: true,
            solarValid: true,
            createdAt: middayUtc,
          ),
          config: const BatteryConfig(),
          sunProgress: 0.5,
          isNight: false,
          dailySolarKwh: 1.2,
          dailyPeakWatts: 290,
          atInstant: middayUtc,
        );
        expect(report.condition, SolarCondition.mpptThrottledBatteryFull);
        expect(report.isWarning, isFalse);
      },
    );

    test(
      'SolarAnalyzer handles Nooradi nighttime and rainy daytime cleanly',
      () {
        // 8:49 PM IST = 15:19 UTC
        final nightUtc = DateTime.utc(2026, 12, 17, 15, 19);
        final night = SolarAnalyzer.analyze(
          current: SolarTelemetry(
            solarVoltage: 0.0,
            solarCurrent: 0.0,
            solarPower: 0.0,
            solarValid: true,
            createdAt: nightUtc,
          ),
          config: const BatteryConfig(),
          sunProgress: 0.3,
          isNight: true,
          dailySolarKwh: 1.5,
          dailyPeakWatts: 300,
          atInstant: nightUtc,
        );
        expect(night.condition, SolarCondition.nightStandby);
        expect(night.expectedClearSkyWatts, 0.0);
        expect(night.headline, 'Nighttime — No solar production expected');
        expect(night.isWarning, isFalse);

        // 11:30 AM IST rainy daytime = 06:00 UTC
        final dayUtc = DateTime.utc(2026, 12, 17, 6, 0);
        final rainyDay = SolarAnalyzer.analyze(
          current: SolarTelemetry(
            solarVoltage: 4.5,
            solarCurrent: 0.0,
            solarPower: 0.0,
            solarValid: true,
            createdAt: dayUtc,
          ),
          config: const BatteryConfig(),
          sunProgress: 0.4,
          isNight: false,
          dailySolarKwh: 0.4,
          dailyPeakWatts: 90,
          cloudCoverPct: 95,
          weatherLabel: 'Rain',
          isHeavyCloudOrRain: true,
          cloudTransmittance: 0.3,
          atInstant: dayUtc,
        );
        expect(rainyDay.condition, SolarCondition.noSunlight);
        expect(rainyDay.detail, contains('Nooradi'));
      },
    );
  });
}
