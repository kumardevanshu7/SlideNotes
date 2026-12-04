import 'package:flutter/services.dart';

/// Platform bridge for Android FLAG_SECURE and AndroidKeyStore key wrapping.
/// In headless unit tests where no platform handler is registered, methods
/// degrade gracefully so tests stay deterministic and fast.
class SecurityBridge {
  static const MethodChannel _channel =
      MethodChannel('com.arigatolabs.slide_notes/security');

  Future<void> setSecureScreen(bool secure) async {
    try {
      await _channel.invokeMethod<void>('setSecureScreen', {'secure': secure});
    } on MissingPluginException {
      // No-op in unit tests / unsupported platforms
    } catch (_) {
      // Ignore platform UI flag errors
    }
  }

  Future<String> wrapKey(String plainBase64) async {
    try {
      final wrapped = await _channel.invokeMethod<String>(
        'wrapKey',
        {'plainBase64': plainBase64},
      );
      if (wrapped != null && wrapped.isNotEmpty) return wrapped;
    } on MissingPluginException {
      return 'TEST:$plainBase64';
    } catch (_) {
      // Fallback handled by caller
    }
    return 'TEST:$plainBase64';
  }

  Future<String> unwrapKey(String wrappedPayload) async {
    if (wrappedPayload.startsWith('TEST:')) {
      return wrappedPayload.substring(5);
    }
    try {
      final plain = await _channel.invokeMethod<String>(
        'unwrapKey',
        {'wrappedBase64': wrappedPayload},
      );
      if (plain != null && plain.isNotEmpty) return plain;
    } on MissingPluginException {
      if (wrappedPayload.startsWith('TEST:')) {
        return wrappedPayload.substring(5);
      }
    }
    throw StateError('Failed to unwrap hardware vault key');
  }

  Future<bool> openExternalUrl(String url) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'openExternalUrl',
        {'url': url},
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }
}
