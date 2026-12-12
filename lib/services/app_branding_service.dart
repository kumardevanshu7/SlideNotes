import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Bridges Pro status to Android's launcher `<activity-alias>` so the installed
/// APK icon switches smoothly to the crowned Purple Pro logo when Pro is active,
/// deferred until the app enters background so it never interrupts active use.
class AppBrandingService {
  AppBrandingService._();

  static const MethodChannel _channel =
      MethodChannel('com.arigatolabs.slide_notes/branding');
  static const String _pendingCelebrationKey =
      'slide_notes_pending_pro_celebration';

  static bool? _pendingLauncherPro;
  static bool? _lastAppliedPro;

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Queues a launcher icon update to apply safely when the user leaves the app.
  static void scheduleLauncherIcon({required bool isPro}) {
    if (!_isAndroid) return;
    _pendingLauncherPro = isPro;
  }

  /// Applies any pending launcher icon change when the app goes to background.
  static Future<bool> flushPendingLauncherIcon() async {
    if (!_isAndroid) return false;
    final target = _pendingLauncherPro;
    if (target == null || _lastAppliedPro == target) return false;
    try {
      final currentlyPro = await _channel.invokeMethod<bool>('isLauncherIconPro');
      if (currentlyPro == target) {
        _lastAppliedPro = target;
        return false;
      }
      final changed = await _channel.invokeMethod<bool>(
        'setLauncherIconPro',
        {'isPro': target},
      );
      if (changed == true) {
        _lastAppliedPro = target;
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Marks that the next app launch with Pro active should show the 2.5s
  /// Starter -> Crowned Pro logo morph celebration.
  static Future<void> markPendingProCelebration() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_pendingCelebrationKey, true);
    } catch (_) {}
  }

  /// Returns true once if a Pro unlock celebration is pending, then clears it.
  static Future<bool> consumePendingProCelebration() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final pending = prefs.getBool(_pendingCelebrationKey) ?? false;
      if (pending) {
        await prefs.remove(_pendingCelebrationKey);
      }
      return pending;
    } catch (_) {
      return false;
    }
  }
}
