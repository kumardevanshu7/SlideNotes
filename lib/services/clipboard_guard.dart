import 'dart:async';
import 'package:flutter/services.dart';

/// App-level clipboard guard that auto-clears copied Vault secrets after [ttl]
/// even if the originating modal/sheet has been closed.
class ClipboardGuard {
  ClipboardGuard._();

  static Timer? _timer;
  static String? _lastSecret;

  static Future<void> copySensitive(
    String secret, {
    Duration ttl = const Duration(seconds: 30),
  }) async {
    if (secret.isEmpty) return;
    _lastSecret = secret;
    await Clipboard.setData(ClipboardData(text: secret));
    _timer?.cancel();
    _timer = Timer(ttl, () async {
      try {
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        if (data?.text == _lastSecret) {
          await Clipboard.setData(const ClipboardData(text: ''));
        }
      } catch (_) {
        // Ignore platform clipboard errors on backgrounded devices
      } finally {
        _lastSecret = null;
      }
    });
  }
}
