import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridges Pro status to Android's launcher `<activity-alias>` so the installed
/// APK icon switches smoothly to the crowned Purple Pro logo when Pro is active.
class AppBrandingService {
  AppBrandingService._();

  static const MethodChannel _channel =
      MethodChannel('com.arigatolabs.slide_notes/branding');

  static bool? _lastAppliedPro;

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> syncLauncherIcon({required bool isPro}) async {
    if (!_isAndroid) return false;
    if (_lastAppliedPro == isPro) return false;
    _lastAppliedPro = isPro;
    try {
      final changed = await _channel.invokeMethod<bool>(
        'setLauncherIconPro',
        {'isPro': isPro},
      );
      return changed == true;
    } catch (_) {
      return false;
    }
  }
}
