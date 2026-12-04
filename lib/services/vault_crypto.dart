import 'dart:convert';
import 'dart:math';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

class _Pbkdf2Params {
  final String secret;
  final List<int> salt;
  final int iterations;

  const _Pbkdf2Params(this.secret, this.salt, this.iterations);
}

Future<List<int>> _pbkdf2Worker(_Pbkdf2Params params) async {
  final pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: params.iterations,
    bits: 256,
  );
  final key = await pbkdf2.deriveKeyFromPassword(
    password: params.secret,
    nonce: params.salt,
  );
  return key.extractBytes();
}

/// Pure-Dart cryptographic helpers using AES-256-GCM and isolate-backed
/// PBKDF2-HMAC-SHA256 so the UI thread never stutters.
class VaultCrypto {
  static final AesGcm _aesGcm = AesGcm.with256bits();
  static final Random _secureRandom = Random.secure();

  static const int pinPbkdf2Iterations = 60000;
  static const int backupPbkdf2Iterations = 80000;
  static const String backupMagicPrefix = 'SLIDENOTES_ENC_V1:';

  static Uint8List randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _secureRandom.nextInt(256);
    }
    return out;
  }

  static Future<List<int>> derivePinHash(
    String pin,
    List<int> salt, {
    bool useIsolate = true,
  }) {
    final params = _Pbkdf2Params(pin, salt, pinPbkdf2Iterations);
    if (useIsolate) {
      return compute(_pbkdf2Worker, params);
    }
    return _pbkdf2Worker(params);
  }

  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static Future<String> encryptString(String plaintext, List<int> keyBytes) async {
    final nonce = randomBytes(12);
    final secretKey = SecretKey(keyBytes);
    final box = await _aesGcm.encrypt(
      utf8.encode(plaintext),
      secretKey: secretKey,
      nonce: nonce,
    );
    // Format: base64(nonce[12] + mac[16] + ciphertext)
    final packed = <int>[
      ...box.nonce,
      ...box.mac.bytes,
      ...box.cipherText,
    ];
    return base64Encode(packed);
  }

  static Future<String> decryptString(String encoded, List<int> keyBytes) async {
    final raw = base64Decode(encoded);
    if (raw.length < 28) {
      throw const FormatException('Encrypted payload too short');
    }
    final nonce = raw.sublist(0, 12);
    final mac = Mac(raw.sublist(12, 28));
    final cipherText = raw.sublist(28);
    final box = SecretBox(cipherText, nonce: nonce, mac: mac);
    final clearBytes = await _aesGcm.decrypt(
      box,
      secretKey: SecretKey(keyBytes),
    );
    return utf8.decode(clearBytes);
  }

  static Future<String> encryptBackupWithPassphrase(
    String jsonPayload,
    String passphrase, {
    bool useIsolate = true,
  }) async {
    final salt = randomBytes(16);
    final params = _Pbkdf2Params(passphrase, salt, backupPbkdf2Iterations);
    final key = useIsolate
        ? await compute(_pbkdf2Worker, params)
        : await _pbkdf2Worker(params);
    final encrypted = await encryptString(jsonPayload, key);
    final envelope = jsonEncode({
      'v': 1,
      'salt': base64Encode(salt),
      'data': encrypted,
    });
    return '$backupMagicPrefix${base64Encode(utf8.encode(envelope))}';
  }

  static Future<String> decryptBackupWithPassphrase(
    String backupText,
    String passphrase, {
    bool useIsolate = true,
  }) async {
    final trimmed = backupText.trim();
    if (!trimmed.startsWith(backupMagicPrefix)) {
      throw const FormatException('Not a valid encrypted Slide Notes backup.');
    }
    final payloadB64 = trimmed.substring(backupMagicPrefix.length);
    final envelopeJson = utf8.decode(base64Decode(payloadB64));
    final envelope = jsonDecode(envelopeJson) as Map<String, dynamic>;
    final salt = base64Decode(envelope['salt'] as String);
    final encrypted = envelope['data'] as String;
    final params = _Pbkdf2Params(passphrase, salt, backupPbkdf2Iterations);
    final key = useIsolate
        ? await compute(_pbkdf2Worker, params)
        : await _pbkdf2Worker(params);
    return decryptString(encrypted, key);
  }
}
