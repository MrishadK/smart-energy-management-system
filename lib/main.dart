import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'src/presentation/themes/app_theme.dart';
import 'src/presentation/screens/splash_screen.dart';
import 'src/data/services/native_live_notification_bridge.dart';
import 'src/data/services/notification_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  GestureBinding.instance.resamplingEnabled = true;

  await Supabase.initialize(
    url: kSupabaseProjectUrl,
    publishableKey: kSupabasePublishableKey,
  );
  await NativeLiveNotificationBridge.recoverRotatedSessionIfNeeded();

  // Wire up on-device alerts (battery / offline / sharing).
  await NotificationService.instance.init();

  runApp(const ProviderScope(child: KeravoltApp()));
}

class KeravoltApp extends ConsumerWidget {
  const KeravoltApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeProvider);
    final isSystemDark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    AppColors.isDark =
        themeMode == ThemeMode.dark ||
        (themeMode == ThemeMode.system && isSystemDark);

    // System UI style matches theme
    SystemChrome.setSystemUIOverlayStyle(
      AppColors.isDark
          ? const SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.light,
              systemNavigationBarColor: Color(0xFF131316),
              systemNavigationBarIconBrightness: Brightness.light,
            )
          : const SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.dark,
              systemNavigationBarColor: Color(0xFFFFFFFF),
              systemNavigationBarIconBrightness: Brightness.dark,
            ),
    );

    return MaterialApp(
      title: 'Keravolt Link',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      home: const SplashScreen(),
    );
  }
}
