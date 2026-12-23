import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/providers/ota_session_provider.dart';
import '../../data/services/home_ble_service.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/models/solar_telemetry.dart';
import '../themes/app_theme.dart';
import '../widgets/glass_card.dart';

class HomeControlScreen extends ConsumerStatefulWidget {
  const HomeControlScreen({
    super.key,
    required this.reading,
    required this.localReading,
    required this.cloudLive,
  });

  final SolarTelemetry? reading, localReading;
  final bool cloudLive;

  @override
  ConsumerState<HomeControlScreen> createState() => _HomeControlScreenState();
}

class _HomeControlScreenState extends ConsumerState<HomeControlScreen> {
  bool preferBluetooth = false;
  String? key;

  Future<void> request(int cmd, bool viaBle) async {
    final otaBusy =
        ref.read(otaSessionProvider).isBusy ||
        (widget.reading?.v6Diagnostics?.bleOtaActive == true) ||
        (widget.localReading?.v6Diagnostics?.bleOtaActive == true);
    if (otaBusy) {
      ref
          .read(relayCommandProvider.notifier)
          .markFailed(
            'Relay commands are locked while firmware OTA update is running.',
          );
      return;
    }
    final cmdController = ref.read(relayCommandProvider.notifier);
    if (ref.read(relayCommandProvider).isInFlight) return;

    HapticFeedback.selectionClick();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          cmd == 2
              ? 'Enable Auto Mode?'
              : cmd == 1
              ? 'Turn Grid Relay On?'
              : 'Turn Grid Relay Off?',
          style: GoogleFonts.inter(fontWeight: FontWeight.w800),
        ),
        content: Text(
          'Only switch the grid relay on verified electrical wiring.',
          style: GoogleFonts.inter(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(
              'Cancel',
              style: TextStyle(color: AppColors.textSecondary),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final revisionId = DateTime.now().toUtc().toIso8601String();
    cmdController.startRequested(
      commandId: revisionId,
      targetCmd: cmd,
      transport: viaBle ? 'ble' : 'cloud',
    );

    try {
      if (viaBle) {
        if (key == null) {
          var entered = '';
          key = await showDialog<String>(
            context: context,
            builder: (c) => AlertDialog(
              title: Text(
                'Bluetooth Control Key',
                style: GoogleFonts.inter(fontWeight: FontWeight.w800),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Enter the 16-character firmware security key.',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    obscureText: true,
                    autocorrect: false,
                    maxLength: 16,
                    onChanged: (v) => entered = v.trim(),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(c),
                  child: Text(
                    'Cancel',
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(c, entered),
                  child: const Text('Unlock'),
                ),
              ],
            ),
          );
        }
        if (key == null || key!.length != 16) {
          key = null;
          throw StateError('Enter the 16-character firmware key.');
        }
        if (!mounted) return;
        final ch = ref.read(homeBleCommandProvider);
        if (ch == null || widget.localReading?.isFresh != true) {
          throw StateError('Bluetooth control link is not ready.');
        }
        await ch.write(utf8.encode('$key$cmd'), withoutResponse: false);
        cmdController.markPending(
          message:
              'Command sent via Bluetooth · awaiting reported hardware state',
        );
      } else {
        final payload = <String, dynamic>{
          'control_mode': cmd == 2 ? 'auto' : 'manual',
          'control_revision': revisionId,
        };
        if (cmd != 2) payload['grid_relay_active'] = cmd == 1;
        final rows = await Supabase.instance.client
            .from('device_config')
            .update(payload)
            .eq('device_id', homeGatewayId)
            .select('device_id')
            .timeout(const Duration(seconds: 10));
        if (rows.isEmpty) {
          throw StateError('Gateway configuration not found.');
        }
        if (mounted) ref.invalidate(deviceConfigProvider);
        cmdController.markPending(
          message: 'Command sent · awaiting reported hardware state',
        );
      }
      HapticFeedback.mediumImpact();
    } catch (e) {
      if (viaBle) key = null;
      final clean = e.toString().replaceFirst('Bad state: ', '');
      cmdController.markFailed(clean);
    }
  }

  String _phaseLabel(RelayCommandPhase phase) {
    switch (phase) {
      case RelayCommandPhase.idle:
        return 'Idle';
      case RelayCommandPhase.requested:
        return 'Requested';
      case RelayCommandPhase.pending:
        return 'Sent';
      case RelayCommandPhase.acknowledged:
        return 'Acknowledged';
      case RelayCommandPhase.applied:
        return 'Reported by ESP32';
      case RelayCommandPhase.failed:
        return 'Failed';
      case RelayCommandPhase.timedOut:
        return 'Timed Out';
    }
  }

  @override
  Widget build(BuildContext context) {
    final local = widget.localReading;
    final bleReady =
        local?.isFresh == true && ref.watch(homeBleCommandProvider) != null;
    final viaBle = bleReady && (preferBluetooth || !widget.cloudLive);
    final r = viaBle ? local : widget.reading;
    final hasAny = r?.hasAnyReading == true;
    final cmdState = ref.watch(relayCommandProvider);
    final otaSession = ref.watch(otaSessionProvider);
    final otaActive =
        otaSession.isBusy || (r?.v6Diagnostics?.bleOtaActive == true);
    final enabled =
        !otaActive && !cmdState.isInFlight && (viaBle || widget.cloudLive);
    final mode = hasAny ? r?.autoMode : null;
    final relay = hasAny ? r?.relayStatus : null;
    final ksebThreshold = ref.watch(gridVoltageThresholdProvider);
    final acMode = r?.acSourceMode(ksebThreshold) ?? AcSourceMode.off;

    final Color stateColor;
    if (relay == true) {
      stateColor = AppColors.primary;
    } else if (relay == false) {
      stateColor = AppColors.textMuted;
    } else {
      stateColor = AppColors.warning;
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.of(context).padding.bottom + 104,
      ),
      children: [
        Text(
          'Grid Control',
          style: Theme.of(context).textTheme.displaySmall?.copyWith(
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Confirmed hardware state vs command lifecycle (Requested → Applied)',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: AppColors.textMuted,
            fontSize: 12.5,
          ),
        ),
        const SizedBox(height: 14),

        // ─── Live AC Source Banner (1350 VA Inverter vs KSEB) ────
        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Container(
            height: 92,
            decoration: BoxDecoration(
              color: const Color(0xFF0E0E12),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color:
                    (acMode == AcSourceMode.ksebGrid
                            ? AppColors.grid
                            : acMode == AcSourceMode.inverter
                            ? AppColors.teal
                            : AppColors.border)
                        .withValues(alpha: 0.35),
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.asset(
                  acMode == AcSourceMode.inverter
                      ? 'assets/images/battery_hero.jpg'
                      : 'assets/images/grid_hero.jpg',
                  fit: BoxFit.cover,
                  alignment: Alignment.centerRight,
                  cacheWidth: 960,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        const Color(0xFF0C0C0E).withValues(alpha: 0.94),
                        const Color(0xFF0C0C0E).withValues(alpha: 0.72),
                        const Color(0xFF0C0C0E).withValues(alpha: 0.25),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        acMode == AcSourceMode.ksebGrid
                            ? 'KSEB MAINS LIKELY'
                            : acMode == AcSourceMode.inverter
                            ? '1350 VA INVERTER BACKUP'
                            : 'AC OUTPUT STANDBY',
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                          color: acMode == AcSourceMode.ksebGrid
                              ? AppColors.grid
                              : acMode == AcSourceMode.inverter
                              ? AppColors.teal
                              : Colors.white54,
                        ),
                      ),
                      Text(
                        r != null && r.gridAvailable
                            ? '${r.gridPower.toStringAsFixed(0)} W · ${r.gridVoltage.toStringAsFixed(0)} V · ${r.gridApparentPowerVa.toStringAsFixed(0)} VA'
                            : '0 W · Standby',
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: r != null && r.gridAvailable
                              ? (r.gridApparentPowerVa / 1350.0).clamp(0.0, 1.0)
                              : 0.0,
                          minHeight: 4,
                          backgroundColor: Colors.white.withValues(alpha: 0.14),
                          valueColor: AlwaysStoppedAnimation<Color>(
                            acMode == AcSourceMode.ksebGrid
                                ? AppColors.grid
                                : AppColors.teal,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // ─── Relay Hardware Console Hero ──────────────────────
        GlowCard(
          glowColor: stateColor,
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.secondarySurface,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          viaBle
                              ? Icons.bluetooth_connected_rounded
                              : widget.cloudLive
                              ? Icons.cloud_done_rounded
                              : Icons.sync_rounded,
                          size: 13,
                          color: (viaBle || widget.cloudLive)
                              ? AppColors.primary
                              : AppColors.warning,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          viaBle
                              ? 'Bluetooth Direct'
                              : widget.cloudLive
                              ? 'Cloud Connected'
                              : 'Standby Link',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color:
                          (mode == true ? AppColors.teal : AppColors.textMuted)
                              .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      mode == null
                          ? 'Mode Unknown'
                          : mode
                          ? (r?.autoReady == true
                                ? 'Auto Active'
                                : 'Auto · Learning')
                          : 'Manual Mode',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: mode == true
                            ? AppColors.teal
                            : AppColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 22),

              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: stateColor.withValues(alpha: 0.12),
                  border: Border.all(
                    color: stateColor.withValues(alpha: 0.45),
                    width: 2,
                  ),
                  boxShadow: relay == true
                      ? [
                          BoxShadow(
                            color: stateColor.withValues(alpha: 0.25),
                            blurRadius: 24,
                            spreadRadius: 2,
                          ),
                        ]
                      : null,
                ),
                child: Icon(
                  relay == true ? Icons.power_rounded : Icons.power_off_rounded,
                  size: 42,
                  color: stateColor,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                relay == null
                    ? 'Reported State: Unknown'
                    : relay
                    ? 'Reported: Grid Relay ON'
                    : 'Reported: Grid Relay OFF',
                style: GoogleFonts.inter(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                acMode == AcSourceMode.ksebGrid
                    ? 'KSEB Grid · ${r!.gridVoltage.toStringAsFixed(0)} V · ${r.gridCurrent.toStringAsFixed(2)} A · ${r.gridPower.toStringAsFixed(0)} W'
                    : acMode == AcSourceMode.inverter
                    ? 'Inverter Output · ${r!.gridVoltage.toStringAsFixed(0)} V · ${r.gridCurrent.toStringAsFixed(2)} A · ${r.gridPower.toStringAsFixed(0)} W (Solar/Batt)'
                    : 'AC Output Off · Standby',
                textAlign: TextAlign.center,
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),

              if (bleReady && widget.cloudLive) ...[
                const SizedBox(height: 16),
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.secondarySurface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: SwitchListTile(
                    dense: true,
                    title: Text(
                      'Prefer Bluetooth Control',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    value: preferBluetooth,
                    onChanged: (v) => setState(() => preferBluetooth = v),
                  ),
                ),
              ],

              const SizedBox(height: 22),

              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: enabled ? () => request(0, viaBle) : null,
                      icon: const Icon(Icons.power_off_rounded, size: 18),
                      label: const Text('Turn Off'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: relay == false && mode == false
                            ? AppColors.error
                            : AppColors.textPrimary,
                        side: BorderSide(
                          color: relay == false && mode == false
                              ? AppColors.error.withValues(alpha: 0.6)
                              : AppColors.border,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: enabled ? () => request(1, viaBle) : null,
                      icon: const Icon(Icons.power_rounded, size: 18),
                      label: const Text('Turn On'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: enabled ? () => request(2, viaBle) : null,
                  icon: Icon(
                    Icons.auto_awesome_rounded,
                    size: 18,
                    color: mode == true
                        ? AppColors.teal
                        : AppColors.textPrimary,
                  ),
                  label: Text(
                    'Auto Mode',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w700,
                      color: mode == true
                          ? AppColors.teal
                          : AppColors.textPrimary,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: mode == true
                        ? AppColors.teal.withValues(alpha: 0.12)
                        : AppColors.secondarySurface,
                    side: BorderSide(
                      color: mode == true
                          ? AppColors.teal.withValues(alpha: 0.5)
                          : AppColors.border,
                    ),
                  ),
                ),
              ),

              if (cmdState.isInFlight) ...[
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(color: AppColors.primary),
                ),
              ],

              if (cmdState.phase != RelayCommandPhase.idle) ...[
                const SizedBox(height: 14),
                _CommandLifecycleCard(
                  state: cmdState,
                  phaseLabel: _phaseLabel(cmdState.phase),
                  onDismiss: cmdState.isInFlight
                      ? null
                      : () => ref.read(relayCommandProvider.notifier).reset(),
                ),
              ],

              const SizedBox(height: 12),
              Text(
                'Note: ESP32 reports software state only (no relay-coil feedback sensor). If the physical relay does not click or light up, verify GPIO 4 / BC547 wiring, 5 V coil supply, and RELAY_ACTIVE_LOW polarity (flip live in V6.3 at http://192.168.4.1).',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: AppColors.textMuted,
                  height: 1.35,
                ),
              ),

              if (viaBle) ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => setState(() => key = null),
                  child: const Text('Change Bluetooth control key'),
                ),
              ],
            ],
          ),
        ),

        if (!viaBle && !widget.cloudLive) ...[
          const SizedBox(height: 14),
          FlatCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  color: AppColors.warning,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Waiting for live Cloud or Bluetooth telemetry before allowing switching commands.',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _CommandLifecycleCard extends StatelessWidget {
  final RelayCommandState state;
  final String phaseLabel;
  final VoidCallback? onDismiss;

  const _CommandLifecycleCard({
    required this.state,
    required this.phaseLabel,
    this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final Color color;
    switch (state.phase) {
      case RelayCommandPhase.pending:
      case RelayCommandPhase.applied:
        color = AppColors.success;
        break;
      case RelayCommandPhase.failed:
      case RelayCommandPhase.timedOut:
        color = AppColors.error;
        break;
      case RelayCommandPhase.idle:
      case RelayCommandPhase.requested:
      case RelayCommandPhase.acknowledged:
        color = AppColors.warning;
        break;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Command: $phaseLabel',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
              const Spacer(),
              if (onDismiss != null)
                GestureDetector(
                  onTap: onDismiss,
                  child: Icon(Icons.close_rounded, size: 16, color: color),
                ),
            ],
          ),
          if (state.message != null) ...[
            const SizedBox(height: 4),
            Text(
              state.message!,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
