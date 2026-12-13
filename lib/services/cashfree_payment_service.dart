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

class PricingTierConfig {
  final String plan;
  final String title;
  final String durationLabel;
  final String footerLabel;
  final String badgeText;
  final int amountInr;
  final int originalAmountInr;
  final int durationDays;

  const PricingTierConfig({
    required this.plan,
    required this.title,
    required this.durationLabel,
    required this.footerLabel,
    required this.badgeText,
    required this.amountInr,
    required this.originalAmountInr,
    required this.durationDays,
  });

  bool get hasDiscount =>
      originalAmountInr > amountInr && originalAmountInr > 0;

  int get discountPercent => hasDiscount
      ? (((originalAmountInr - amountInr) / originalAmountInr) * 100).round()
      : 0;

  String get effectiveBadge {
    final clean = badgeText.trim();
    if (clean.isNotEmpty) return clean;
    if (discountPercent > 0) return '$discountPercent% OFF';
    return '';
  }

  factory PricingTierConfig.fromMap(
    Map<String, dynamic> map, {
    required PricingTierConfig fallback,
  }) {
    final amt = (map['amountInr'] as num?)?.round();
    final orig = (map['originalAmountInr'] as num?)?.round();
    final days = (map['durationDays'] as num?)?.round();
    final dur = map['durationLabel']?.toString().trim();
    final foot = map['footerLabel']?.toString().trim();
    final titleVal = map['title']?.toString().trim();
    final badgeVal = map['badgeText']?.toString().trim();
    return PricingTierConfig(
      plan: fallback.plan,
      title: (titleVal != null && titleVal.isNotEmpty)
          ? titleVal
          : fallback.title,
      durationLabel:
          (dur != null && dur.isNotEmpty) ? dur : fallback.durationLabel,
      footerLabel:
          (foot != null && foot.isNotEmpty) ? foot : fallback.footerLabel,
      badgeText: badgeVal ?? fallback.badgeText,
      amountInr: (amt != null && amt > 0) ? amt : fallback.amountInr,
      originalAmountInr:
          (orig != null && orig >= 0) ? orig : fallback.originalAmountInr,
      durationDays: (days != null && days > 0) ? days : fallback.durationDays,
    );
  }
}

class AppPricingConfig {
  final bool offerBannerEnabled;
  final String offerBannerText;
  final String highlightPlanId;
  final PricingTierConfig monthly30d;
  final PricingTierConfig quarterly;
  final PricingTierConfig annual;

  const AppPricingConfig({
    required this.offerBannerEnabled,
    required this.offerBannerText,
    required this.highlightPlanId,
    required this.monthly30d,
    required this.quarterly,
    required this.annual,
  });

  factory AppPricingConfig.defaults() => const AppPricingConfig(
        offerBannerEnabled: false,
        offerBannerText: '',
        highlightPlanId: 'annual',
        monthly30d: PricingTierConfig(
          plan: 'monthly_30d',
          title: '30-Day Pro Pass',
          durationLabel: '30 Days',
          footerLabel: 'Intro 30d',
          badgeText: '',
          amountInr: 9,
          originalAmountInr: 0,
          durationDays: 30,
        ),
        quarterly: PricingTierConfig(
          plan: 'quarterly',
          title: 'Quarterly Pro (3 Months)',
          durationLabel: 'Quarterly',
          footerLabel: '3 Months',
          badgeText: '',
          amountInr: 199,
          originalAmountInr: 0,
          durationDays: 90,
        ),
        annual: PricingTierConfig(
          plan: 'annual',
          title: 'Annual Pro (1 Year)',
          durationLabel: 'Annual',
          footerLabel: '12 Months',
          badgeText: 'Best Value',
          amountInr: 269,
          originalAmountInr: 0,
          durationDays: 365,
        ),
      );

  factory AppPricingConfig.fromMap(Map<String, dynamic> map) {
    final def = AppPricingConfig.defaults();
    final plansRaw = map['plans'];
    final plans = plansRaw is Map
        ? Map<String, dynamic>.from(plansRaw)
        : const <String, dynamic>{};
    Map<String, dynamic> subMap(String key) {
      final raw = plans[key];
      return raw is Map ? Map<String, dynamic>.from(raw) : const {};
    }

    final hi = map['highlightPlanId']?.toString().trim() ?? 'annual';
    return AppPricingConfig(
      offerBannerEnabled: map['offerBannerEnabled'] == true,
      offerBannerText: map['offerBannerText']?.toString().trim() ?? '',
      highlightPlanId: const {'monthly_30d', 'quarterly', 'annual'}.contains(hi)
          ? hi
          : 'annual',
      monthly30d:
          PricingTierConfig.fromMap(subMap('monthly_30d'), fallback: def.monthly30d),
      quarterly:
          PricingTierConfig.fromMap(subMap('quarterly'), fallback: def.quarterly),
      annual: PricingTierConfig.fromMap(subMap('annual'), fallback: def.annual),
    );
  }
}

class CashfreePaymentService {
  CashfreePaymentService._();

  static const MethodChannel _channel =
      MethodChannel('com.arigatolabs.slide_notes/branding');
  static const String _pendingOrderPrefKey = 'slide_notes_pending_cf_order_v1';
  static const int _pendingTtlMs = 24 * 60 * 60 * 1000;

  static CashfreePaymentBackend backend = const VercelCashfreeBackend();
  static Future<AppPricingConfig> Function()? pricingFetcherOverride;
  static AppPricingConfig? _cachedPricing;
  static DateTime? _cachedPricingAt;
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

  static Future<AppPricingConfig> fetchPricingConfig({
    bool forceRefresh = false,
  }) async {
    if (pricingFetcherOverride != null) {
      return pricingFetcherOverride!();
    }
    if (backend is! VercelCashfreeBackend) {
      return AppPricingConfig.defaults();
    }
    final now = DateTime.now();
    if (!forceRefresh &&
        _cachedPricing != null &&
        _cachedPricingAt != null &&
        now.difference(_cachedPricingAt!).inSeconds < 30) {
      return _cachedPricing!;
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    try {
      final uri = Uri.parse('${VercelCashfreeBackend.baseApiUrl}/pricing');
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 6));
      final raw = await utf8.decodeStream(res);
      final decoded = _safeDecodeJsonMap(raw, res.statusCode);
      if (res.statusCode < 400 && decoded['plans'] is Map) {
        final cfg = AppPricingConfig.fromMap(decoded);
        _cachedPricing = cfg;
        _cachedPricingAt = now;
        return cfg;
      }
    } catch (_) {
      // Offline or test environment: gracefully keep default pricing
    } finally {
      client.close(force: true);
    }
    return _cachedPricing ?? AppPricingConfig.defaults();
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
