import 'package:flutter_riverpod/flutter_riverpod.dart';

class OtaSessionState {
  final bool isBusy;
  final String? method; // 'ble' or 'wifi'
  final String? stageLabel;
  final String? targetVersion;
  final String? verifiedInstalledVersion;
  final DateTime? lastSuccessAt;
  final int? lastBytesTransferred;
  final double? lastAvgBytesPerSec;
  final double? lastPeakBytesPerSec;
  final String? lastError;

  const OtaSessionState({
    this.isBusy = false,
    this.method,
    this.stageLabel,
    this.targetVersion,
    this.verifiedInstalledVersion,
    this.lastSuccessAt,
    this.lastBytesTransferred,
    this.lastAvgBytesPerSec,
    this.lastPeakBytesPerSec,
    this.lastError,
  });

  OtaSessionState copyWith({
    bool? isBusy,
    String? method,
    String? stageLabel,
    String? targetVersion,
    String? verifiedInstalledVersion,
    DateTime? lastSuccessAt,
    int? lastBytesTransferred,
    double? lastAvgBytesPerSec,
    double? lastPeakBytesPerSec,
    String? lastError,
    bool clearError = false,
  }) {
    return OtaSessionState(
      isBusy: isBusy ?? this.isBusy,
      method: method ?? this.method,
      stageLabel: stageLabel ?? this.stageLabel,
      targetVersion: targetVersion ?? this.targetVersion,
      verifiedInstalledVersion:
          verifiedInstalledVersion ?? this.verifiedInstalledVersion,
      lastSuccessAt: lastSuccessAt ?? this.lastSuccessAt,
      lastBytesTransferred: lastBytesTransferred ?? this.lastBytesTransferred,
      lastAvgBytesPerSec: lastAvgBytesPerSec ?? this.lastAvgBytesPerSec,
      lastPeakBytesPerSec: lastPeakBytesPerSec ?? this.lastPeakBytesPerSec,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

class OtaSessionNotifier extends Notifier<OtaSessionState> {
  @override
  OtaSessionState build() => const OtaSessionState();

  bool tryStart({
    required String method,
    String? targetVersion,
    String stageLabel = 'Starting OTA update...',
  }) {
    if (state.isBusy) return false;
    state = state.copyWith(
      isBusy: true,
      method: method,
      targetVersion: targetVersion,
      stageLabel: stageLabel,
      clearError: true,
    );
    return true;
  }

  void updateStage(String label) {
    if (!state.isBusy) return;
    state = state.copyWith(stageLabel: label);
  }

  void finishSuccess({
    String? verifiedVersion,
    int? bytesTransferred,
    double? avgBytesPerSec,
    double? peakBytesPerSec,
  }) {
    state = state.copyWith(
      isBusy: false,
      stageLabel: verifiedVersion != null
          ? 'Verified v$verifiedVersion after reboot'
          : 'Transfer complete — awaiting reconnection verification',
      verifiedInstalledVersion: verifiedVersion,
      lastSuccessAt: DateTime.now(),
      lastBytesTransferred: bytesTransferred,
      lastAvgBytesPerSec: avgBytesPerSec,
      lastPeakBytesPerSec: peakBytesPerSec,
      clearError: true,
    );
  }

  void finishFailure(String error) {
    state = state.copyWith(
      isBusy: false,
      stageLabel: 'Update aborted',
      lastError: error,
    );
  }
}

final otaSessionProvider =
    NotifierProvider<OtaSessionNotifier, OtaSessionState>(
      OtaSessionNotifier.new,
    );
