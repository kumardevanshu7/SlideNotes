import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Opens trusted HTTPS URLs or Cashfree-signed UPI Intent links (GPay, PhonePe, Paytm, BHIM).
class ExternalLinkService {
  ExternalLinkService._();

  static const MethodChannel _channel =
      MethodChannel('com.arigatolabs.slide_notes/branding');

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> openUrl(String url) async {
    final trimmed = url.trim();
    if (!_isAndroid || trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    const allowedSchemes = {
      'https',
      'upi',
      'phonepe',
      'paytmmp',
      'tez',
      'gpay',
    };
    if (!allowedSchemes.contains(uri.scheme.toLowerCase())) return false;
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
