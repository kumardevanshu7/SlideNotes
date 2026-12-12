import 'dart:convert';
import 'dart:io';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app_branding_service.dart';
import 'auth_sync_service.dart';

class CashfreeOrderSession {
  final String orderId;
  final String? paymentSessionId;
  final String? checkoutUrl;
  final int amountInr;
  final String plan;
  final String? gpayUrl;
  final String? phonepeUrl;
  final String? paytmUrl;
  final String? bhimUrl;
  final String? defaultUpiUrl;
  final String? webUrl;

  const CashfreeOrderSession({
    required this.orderId,
    this.paymentSessionId,
    this.checkoutUrl,
    required this.amountInr,
    required this.plan,
    this.gpayUrl,
    this.phonepeUrl,
    this.paytmUrl,
    this.bhimUrl,
    this.defaultUpiUrl,
    this.webUrl,
  });

  bool get hasAnyUpiLink =>
      (gpayUrl?.isNotEmpty ?? false) ||
      (phonepeUrl?.isNotEmpty ?? false) ||
      (paytmUrl?.isNotEmpty ?? false) ||
      (defaultUpiUrl?.isNotEmpty ?? false);
}

class CashfreeVerifyResult {
  final bool paid;
  final bool refunded;
  final String status;
  final String? error;

  const CashfreeVerifyResult({
    required this.paid,
    this.refunded = false,
    required this.status,
    this.error,
  });
}

abstract class CashfreePaymentBackend {
  Future<CashfreeOrderSession> createOrder({
    required String email,
    required String name,
    required String uid,
    required String tierId,
  });

  Future<CashfreeVerifyResult> verifyOrder({required String orderId});
}

Map<String, dynamic> _safeDecodeJsonMap(String raw, int statusCode) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    throw Exception('Unexpected server response ($statusCode)');
  } on FormatException {
    throw Exception(
      'Payment server returned an unexpected response (HTTP $statusCode). Please retry.',
    );
  }
}

class VercelCashfreeBackend implements CashfreePaymentBackend {
  static const String baseApiUrl = 'https://slidenotes.vercel.app/api';

  const VercelCashfreeBackend();

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, dynamic> body,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final uri = Uri.parse('$baseApiUrl/$path');
      final req = await client.postUrl(uri);
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      try {
        final idToken = await FirebaseAuth.instance.currentUser?.getIdToken();
        if (idToken != null && idToken.trim().isNotEmpty) {
          req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
        }
      } catch (_) {
        // Ignore if FirebaseAuth is not initialized (e.g. unit tests)
      }
      req.add(utf8.encode(jsonEncode(body)));
      final res = await req.close().timeout(const Duration(seconds: 20));
      final raw = await utf8.decodeStream(res);
      final decoded = _safeDecodeJsonMap(raw, res.statusCode);
      if (res.statusCode >= 400 || decoded['ok'] == false) {
        throw Exception(
          decoded['error']?.toString() ?? 'Request failed (${res.statusCode})',
        );
      }
      return decoded;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<CashfreeOrderSession> createOrder({
    required String email,
    required String name,
    required String uid,
    required String tierId,
  }) async {
    final json = await _postJson('cashfree-create-order', {
      'email': email,
      'name': name,
      'uid': uid,
      'tierId': tierId,
    });
    final rawLinks = (json['links'] is Map)
        ? Map<String, dynamic>.from(json['links'] as Map)
        : <String, dynamic>{};

    String? strOrNull(String k) {
      final v = rawLinks[k]?.toString().trim();
      return (v != null && v.isNotEmpty) ? v : null;
    }

    return CashfreeOrderSession(
      orderId: json['orderId']?.toString() ?? '',
      paymentSessionId: json['paymentSessionId']?.toString(),
      checkoutUrl: json['checkoutUrl']?.toString(),
      amountInr: (json['amountInr'] as num?)?.toInt() ?? 9,
      plan: json['plan']?.toString() ?? tierId,
      gpayUrl: strOrNull('gpay'),
      phonepeUrl: strOrNull('phonepe'),
      paytmUrl: strOrNull('paytm'),
      bhimUrl: strOrNull('bhim'),
      defaultUpiUrl: strOrNull('default'),
      webUrl: strOrNull('web'),
    );
  }

  @override
  Future<CashfreeVerifyResult> verifyOrder({required String orderId}) async {
    try {
      final json = await _postJson('cashfree-verify', {'orderId': orderId});
      final statusStr = json['orderStatus']?.toString() ??
          (json['paid'] == true ? 'PAID' : 'PENDING');
      return CashfreeVerifyResult(
        paid: json['paid'] == true,
        refunded: json['refunded'] == true ||
            statusStr.toUpperCase() == 'REFUNDED',
        status: statusStr,
      );
    } catch (e) {
      return CashfreeVerifyResult(
        paid: false,
        status: 'ERROR',
        error: e.toString().replaceFirst('Exception: ', ''),
      );
    }
  }
}

class CashfreePaymentService {
  CashfreePaymentService._();

  static const MethodChannel _channel =
      MethodChannel('com.arigatolabs.slide_notes/branding');
  static const String _pendingOrderPrefKey = 'slide_notes_pending_cf_order_v1';
  static const int _pendingTtlMs = 24 * 60 * 60 * 1000;

  static CashfreePaymentBackend backend = const VercelCashfreeBackend();
  static String? _pendingOrderId;
  static String? _pendingOwnerUid;
  static int _pendingCreatedAtMs = 0;

  static String? get pendingOrderId => _pendingOrderId;

  static Future<void> setPendingOrder(
    String? orderId, {
    String? ownerUid,
  }) async {
    final trimmed = orderId?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      _pendingOrderId = null;
      _pendingOwnerUid = null;
      _pendingCreatedAtMs = 0;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_pendingOrderPrefKey);
      } catch (_) {}
      return;
    }
    _pendingOrderId = trimmed;
    _pendingOwnerUid = ownerUid?.trim();
    _pendingCreatedAtMs = DateTime.now().millisecondsSinceEpoch;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _pendingOrderPrefKey,
        jsonEncode({
          'orderId': _pendingOrderId,
          'ownerUid': _pendingOwnerUid,
          'createdAtMs': _pendingCreatedAtMs,
        }),
      );
    } catch (_) {}
  }

  static Future<void> _hydratePendingIfNeeded() async {
    if (_pendingOrderId != null && _pendingOrderId!.isNotEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_pendingOrderPrefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      final oid = decoded['orderId']?.toString().trim() ?? '';
      final uid = decoded['ownerUid']?.toString().trim();
      final createdAtMs = (decoded['createdAtMs'] as num?)?.toInt() ?? 0;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (oid.isEmpty ||
          createdAtMs <= 0 ||
          (nowMs - createdAtMs) > _pendingTtlMs) {
        await prefs.remove(_pendingOrderPrefKey);
        return;
      }
      _pendingOrderId = oid;
      _pendingOwnerUid = uid;
      _pendingCreatedAtMs = createdAtMs;
    } catch (_) {}
  }

  static Future<bool> openInAppCheckout(String checkoutUrl) async {
    try {
      final ok = await _channel.invokeMethod<bool>('openCashfreeCheckout', {
        'url': checkoutUrl,
      });
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  static Future<CashfreeOrderSession> createOrder({
    required AuthUserProfile user,
    required String tierId,
  }) async {
    final session = await backend.createOrder(
      email: user.email,
      name: user.displayName,
      uid: user.uid,
      tierId: tierId,
    );
    await setPendingOrder(session.orderId, ownerUid: user.uid);
    return session;
  }

  static Future<CashfreeVerifyResult> verifyOrderAndSync({
    required String orderId,
    AuthSyncService? authSync,
  }) async {
    final result = await backend.verifyOrder(orderId: orderId);
    if (result.paid ||
        result.refunded ||
        const {
          'FAILED',
          'CANCELLED',
          'EXPIRED',
          'USER_DROPPED',
          'TERMINATED',
          'VOID',
        }.contains(result.status.toUpperCase())) {
      await setPendingOrder(null);
    }
    if (result.paid) {
      await AppBrandingService.markPendingProCelebration();
      await authSync?.refreshProEntitlement(silent: false);
    }
    return result;
  }

  static Future<bool> verifyPendingOrderOnResume(
      AuthSyncService authSync) async {
    await _hydratePendingIfNeeded();
    final id = _pendingOrderId;
    if (id == null || id.isEmpty) return false;
    final currentUid = authSync.user?.uid;
    if (currentUid == null ||
        (_pendingOwnerUid != null &&
            _pendingOwnerUid!.isNotEmpty &&
            _pendingOwnerUid != currentUid)) {
      await setPendingOrder(null);
      return false;
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (_pendingCreatedAtMs > 0 && (nowMs - _pendingCreatedAtMs) > _pendingTtlMs) {
      await setPendingOrder(null);
      return false;
    }
    final res = await verifyOrderAndSync(orderId: id, authSync: authSync);
    return res.paid;
  }

  static Future<Map<String, dynamic>> fetchAdminDashboardJson({
    required String idToken,
    int limit = 500,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final uri = Uri.parse(
        '${VercelCashfreeBackend.baseApiUrl}/admin-payments?limit=$limit',
      );
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
      final res = await req.close().timeout(const Duration(seconds: 20));
      final raw = await utf8.decodeStream(res);
      final decoded = _safeDecodeJsonMap(raw, res.statusCode);
      if (res.statusCode >= 400 || decoded['ok'] == false) {
        throw Exception(
          decoded['error']?.toString() ??
              'Admin API failed (${res.statusCode})',
        );
      }
      return decoded;
    } finally {
      client.close(force: true);
    }
  }

  static Future<Map<String, dynamic>> postAdminAction({
    required String idToken,
    required Map<String, dynamic> body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final uri =
          Uri.parse('${VercelCashfreeBackend.baseApiUrl}/admin-payments');
      final req = await client.postUrl(uri);
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
      req.add(utf8.encode(jsonEncode(body)));
      final res = await req.close().timeout(const Duration(seconds: 20));
      final raw = await utf8.decodeStream(res);
      final decoded = _safeDecodeJsonMap(raw, res.statusCode);
      if (res.statusCode >= 400 || decoded['ok'] == false) {
        throw Exception(
          decoded['error']?.toString() ??
              'Admin action failed (${res.statusCode})',
        );
      }
      return decoded;
    } finally {
      client.close(force: true);
    }
  }

  static Future<bool> adminCompleteRefund({
    required String orderId,
    required String email,
    required int amountInr,
    required String idToken,
    String? adminMessage,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final uri =
          Uri.parse('${VercelCashfreeBackend.baseApiUrl}/cashfree-verify');
      final req = await client.postUrl(uri);
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
      req.add(
        utf8.encode(
          jsonEncode({
            'adminAction': 'mark_refunded',
            'orderId': orderId,
            'email': email,
            'amountInr': amountInr,
            if (adminMessage != null && adminMessage.trim().isNotEmpty)
              'adminMessage': adminMessage.trim(),
          }),
        ),
      );
      final res = await req.close().timeout(const Duration(seconds: 20));
      final raw = await utf8.decodeStream(res);
      final decoded = _safeDecodeJsonMap(raw, res.statusCode);
      return res.statusCode < 400 && decoded['refunded'] == true;
    } finally {
      client.close(force: true);
    }
  }
}
