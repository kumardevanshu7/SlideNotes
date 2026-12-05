import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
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
      req.add(utf8.encode(jsonEncode(body)));
      final res = await req.close().timeout(const Duration(seconds: 20));
      final raw = await utf8.decodeStream(res);
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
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

  static CashfreePaymentBackend backend = const VercelCashfreeBackend();
  static String? _pendingOrderId;

  static String? get pendingOrderId => _pendingOrderId;

  static void setPendingOrder(String? orderId) {
    _pendingOrderId = orderId;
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
    _pendingOrderId = session.orderId;
    return session;
  }

  static Future<CashfreeVerifyResult> verifyOrderAndSync({
    required String orderId,
    AuthSyncService? authSync,
  }) async {
    final result = await backend.verifyOrder(orderId: orderId);
    if (result.paid) {
      _pendingOrderId = null;
      await authSync?.refreshProEntitlement(silent: false);
    }
    return result;
  }

  static Future<bool> verifyPendingOrderOnResume(
      AuthSyncService authSync) async {
    final id = _pendingOrderId;
    if (id == null || id.isEmpty) return false;
    final res = await verifyOrderAndSync(orderId: id, authSync: authSync);
    return res.paid;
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
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return res.statusCode < 400 && decoded['refunded'] == true;
    } finally {
      client.close(force: true);
    }
  }
}
