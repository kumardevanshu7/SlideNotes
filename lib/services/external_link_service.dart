import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Opens trusted HTTPS URLs (like SuperProfile checkout) in the Android browser / UPI handler.
class ExternalLinkService {
  ExternalLinkService._();

  static const MethodChannel _channel =
      MethodChannel('com.arigatolabs.slide_notes/branding');

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> openUrl(String url) async {
    final trimmed = url.trim();
    if (!_isAndroid || !trimmed.startsWith('https://')) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'openExternalUrl',
        {'url': trimmed},
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }
}
