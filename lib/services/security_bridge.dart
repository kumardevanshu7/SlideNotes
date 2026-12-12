import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Platform bridge for Android FLAG_SECURE and AndroidKeyStore key wrapping.
/// In debug/headless unit tests where no platform handler is registered, methods
/// degrade gracefully so tests stay deterministic and fast.
/// In release builds, hardware KeyStore wrapping is strictly enforced.
class SecurityBridge {
  static const MethodChannel _channel =
      MethodChannel('com.arigatolabs.slide_notes/security');
  static bool _baseSecure = false;
  static int _secureOverlayCount = 0;

  Future<void> _applySecureFlag() async {
    final shouldSecure = _baseSecure || _secureOverlayCount > 0;
    try {
      await _channel.invokeMethod<void>('setSecureScreen', {'secure': shouldSecure});
    } on MissingPluginException {
      // No-op in unit tests / unsupported platforms
    } catch (_) {
      // Ignore platform UI flag errors
    }
  }

  Future<void> setSecureScreen(bool secure) async {
    _baseSecure = secure;
    await _applySecureFlag();
  }

  Future<void> pushSecureScreen() async {
    _secureOverlayCount++;
    await _applySecureFlag();
  }

  Future<void> popSecureScreen() async {
    if (_secureOverlayCount > 0) _secureOverlayCount--;
    await _applySecureFlag();
  }

  Future<String> wrapKey(String plainBase64) async {
    try {
      final wrapped = await _channel.invokeMethod<String>(
        'wrapKey',
        {'plainBase64': plainBase64},
      );
      if (wrapped != null && wrapped.isNotEmpty) return wrapped;
      throw StateError('Native KeyStore wrapKey returned an empty payload');
    } on MissingPluginException {
      if (kDebugMode) return 'TEST:$plainBase64';
      rethrow;
    }
  }

  Future<String> unwrapKey(String wrappedPayload) async {
    if (wrappedPayload.startsWith('TEST:')) {
      if (!kDebugMode) {
        throw StateError('Plaintext TEST key is forbidden in release builds');
      }
      return wrappedPayload.substring(5);
    }
    try {
      final plain = await _channel.invokeMethod<String>(
        'unwrapKey',
        {'wrappedBase64': wrappedPayload},
      );
      if (plain != null && plain.isNotEmpty) return plain;
    } on MissingPluginException {
      if (kDebugMode && wrappedPayload.startsWith('TEST:')) {
        return wrappedPayload.substring(5);
      }
    }
    throw StateError('Failed to unwrap hardware vault key');
  }
}
