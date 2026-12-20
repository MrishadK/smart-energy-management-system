import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'native_live_notification_bridge.dart';

/// Keys
const _kOnboarded = 'onboarding_complete';
const _kDeviceId = 'provisioned_device_id';

/// Auth state stream — fires on every login / logout / token refresh
final authStateProvider = StreamProvider<AuthState>((ref) {
  final ctrl = StreamController<AuthState>();
  final sub = Supabase.instance.client.auth.onAuthStateChange.listen((data) {
    ctrl.add(data);
  });
  ref.onDispose(() {
    sub.cancel();
    ctrl.close();
  });
  // Seed with current state
  final session = Supabase.instance.client.auth.currentSession;
  ctrl.add(
    AuthState(
      session != null ? AuthChangeEvent.signedIn : AuthChangeEvent.signedOut,
      session,
    ),
  );
  return ctrl.stream;
});

/// Current user (null when logged out)
final currentUserProvider = Provider<User?>((ref) {
  ref.watch(authStateProvider);
  return Supabase.instance.client.auth.currentUser;
});

/// Whether user is authenticated right now
final isAuthenticatedProvider = Provider<bool>((ref) {
  ref.watch(authStateProvider); // rebuild on auth changes
  return Supabase.instance.client.auth.currentSession != null;
});

/// Whether onboarding + provisioning is complete
final isOnboardedProvider = FutureProvider<bool>((ref) async {
  ref.watch(authStateProvider);
  final prefs = await SharedPreferences.getInstance();
  return prefs.getBool(_kOnboarded) ?? false;
});

/// Provisioned device ID (set after BLE provisioning)
final provisionedDeviceIdProvider = FutureProvider<String?>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getString(_kDeviceId);
});

/// Auth actions
class AuthService {
  static SupabaseClient get _client => Supabase.instance.client;

  /// Email + password sign in
  static Future<AuthResponse> signIn({
    required String email,
    required String password,
  }) async {
    return await _client.auth.signInWithPassword(
      email: email,
      password: password,
    );
  }

  /// Email + password sign up
  static Future<AuthResponse> signUp({
    required String email,
    required String password,
  }) async {
    return await _client.auth.signUp(email: email, password: password);
  }

  /// Sign out
  static Future<void> signOut() async {
    await NativeLiveNotificationBridge.stop();
    await _client.auth.signOut();
  }

  /// Send password reset email
  static Future<void> resetPassword(String email) async {
    await _client.auth.resetPasswordForEmail(email);
  }

  /// Mark onboarding as complete
  static Future<void> completeOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kOnboarded, true);
  }

  /// Save the provisioned device ID
  static Future<void> saveDeviceId(String deviceId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDeviceId, deviceId);
  }

  /// Clear onboarding (for re-provisioning)
  static Future<void> resetOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kOnboarded);
    await prefs.remove(_kDeviceId);
  }
}
