import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/note_models.dart';
import '../state/notes_store.dart';
import 'cashfree_payment_service.dart';

class AuthUserProfile {
  final String uid;
  final String email;
  final String displayName;
  final String provider;
  final String username;
  final String gender;
  final String profession;

  const AuthUserProfile({
    required this.uid,
    required this.email,
    required this.displayName,
    this.provider = 'google',
    this.username = '',
    this.gender = '',
    this.profession = '',
  });

  bool get isProfileComplete =>
      displayName.trim().isNotEmpty &&
      username.trim().isNotEmpty &&
      gender.trim().isNotEmpty &&
      profession.trim().isNotEmpty;

  AuthUserProfile copyWith({
    String? uid,
    String? email,
    String? displayName,
    String? provider,
    String? username,
    String? gender,
    String? profession,
  }) {
    return AuthUserProfile(
      uid: uid ?? this.uid,
      email: email ?? this.email,
      displayName: displayName ?? this.displayName,
      provider: provider ?? this.provider,
      username: username ?? this.username,
      gender: gender ?? this.gender,
      profession: profession ?? this.profession,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'uid': uid,
      'email': email,
      'displayName': displayName,
      'provider': provider,
      'username': username,
      'gender': gender,
      'profession': profession,
    };
  }

  factory AuthUserProfile.fromJson(Map<String, dynamic> json) {
    final email = json['email']?.toString().trim() ?? '';
    final name = json['displayName']?.toString().trim() ?? '';
    return AuthUserProfile(
      uid: json['uid']?.toString().trim() ?? '',
      email: email,
      displayName: name.isNotEmpty
          ? name
          : (email.contains('@') ? email.split('@').first : 'Slide Notes User'),
      provider: json['provider']?.toString().trim().isNotEmpty == true
          ? json['provider'].toString().trim()
          : 'google',
      username: json['username']?.toString().trim() ?? '',
      gender: json['gender']?.toString().trim() ?? '',
      profession: json['profession']?.toString().trim() ?? '',
    );
  }

  String get initials {
    final source =
        displayName.trim().isNotEmpty ? displayName.trim() : email.trim();
    if (source.isEmpty) return 'U';
    final parts =
        source.split(RegExp(r'[\s@._-]+')).where((s) => s.isNotEmpty).toList();
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return source[0].toUpperCase();
  }
}

class ProEntitlement {
  final String email;
  final String plan;
  final String status;
  final DateTime? expiresAt;
  final String source;
  final int? amountInr;
  final String? lastOrderId;
  final DateTime? grantedAt;
  final String? productTitle;

  const ProEntitlement({
    required this.email,
    required this.plan,
    required this.status,
    this.expiresAt,
    this.source = 'cashfree',
    this.amountInr,
    this.lastOrderId,
    this.grantedAt,
    this.productTitle,
  });

  bool get isActive {
    if (status.toLowerCase() != 'active') return false;
    if (expiresAt == null) return true;
    return expiresAt!.isAfter(DateTime.now());
  }

  int get resolvedAmountInr {
    if (amountInr != null && amountInr! > 0) return amountInr!;
    switch (plan) {
      case 'annual':
        return 269;
      case 'quarterly':
        return 199;
      default:
        return 9;
    }
  }

  int? get daysRemaining {
    if (expiresAt == null) return null;
    final diff = expiresAt!.difference(DateTime.now());
    if (diff.isNegative) return 0;
    return diff.inDays + (diff.inHours % 24 > 0 ? 1 : 0);
  }

  String get planTitle {
    if (productTitle != null && productTitle!.trim().isNotEmpty) {
      return productTitle!.trim();
    }
    switch (plan) {
      case 'annual':
        return 'Annual Pro (1 Year)';
      case 'quarterly':
        return 'Quarterly Pro (3 Months)';
      default:
        return '30-Day Pro Pass';
    }
  }

  Map<String, dynamic> toJson() {
    return {
      'email': email,
      'plan': plan,
      'status': status,
      'expiresAt': expiresAt?.toIso8601String(),
      'source': source,
      if (amountInr != null) 'amountInr': amountInr,
      if (lastOrderId != null) 'lastOrderId': lastOrderId,
      if (grantedAt != null) 'grantedAt': grantedAt!.toIso8601String(),
      if (productTitle != null) 'productTitle': productTitle,
    };
  }

  factory ProEntitlement.fromMap(Map<String, dynamic> raw, {String? email}) {
    DateTime? parseDate(dynamic val) {
      if (val == null) return null;
      if (val is Timestamp) return val.toDate();
      if (val is DateTime) return val;
      return DateTime.tryParse(val.toString());
    }

    return ProEntitlement(
      email: (raw['email']?.toString().trim().isNotEmpty ?? false)
          ? raw['email'].toString().trim().toLowerCase()
          : (email ?? '').toLowerCase(),
      plan: raw['plan']?.toString().trim() ?? 'monthly_30d',
      status: raw['status']?.toString().trim() ?? 'inactive',
      expiresAt: parseDate(raw['expiresAt']),
      source: raw['source']?.toString().trim() ?? 'cashfree',
      amountInr: (raw['amountInr'] as num?)?.toInt(),
      lastOrderId: raw['lastOrderId']?.toString().trim(),
      grantedAt: parseDate(raw['grantedAt'] ?? raw['updatedAt']),
      productTitle: raw['productTitle']?.toString().trim(),
    );
  }
}

class AdminUserRecord {
  final String uid;
  final String email;
  final String displayName;
  final String username;
  final String profession;
  final DateTime? updatedAt;

  const AdminUserRecord({
    required this.uid,
    required this.email,
    required this.displayName,
    this.username = '',
    this.profession = '',
    this.updatedAt,
  });
}

class AdminPaymentRecord {
  final String orderId;
  final String email;
  final String plan;
  final String productTitle;
  final int amountInr;
  final String source;
  final String status;
  final DateTime? paidAt;
  final DateTime? expiresAt;

  const AdminPaymentRecord({
    required this.orderId,
    required this.email,
    required this.plan,
    required this.productTitle,
    required this.amountInr,
    required this.source,
    required this.status,
    this.paidAt,
    this.expiresAt,
  });
}

class RefundRequestRecord {
  final String orderId;
  final String email;
  final String plan;
  final String productTitle;
  final int amountInr;
  final String reason;
  final String status; // 'requested' | 'accepted' | 'refunded'
  final String adminMessage;
  final DateTime? requestedAt;
  final DateTime? acceptedAt;
  final DateTime? refundedAt;

  const RefundRequestRecord({
    required this.orderId,
    required this.email,
    required this.plan,
    required this.productTitle,
    required this.amountInr,
    this.reason = '',
    this.status = 'requested',
    this.adminMessage = '',
    this.requestedAt,
    this.acceptedAt,
    this.refundedAt,
  });

  factory RefundRequestRecord.fromMap(Map<String, dynamic> raw, {String? id}) {
    DateTime? parseDt(dynamic v) {
      if (v == null) return null;
      if (v is Timestamp) return v.toDate();
      if (v is DateTime) return v;
      return DateTime.tryParse(v.toString());
    }

    return RefundRequestRecord(
      orderId: raw['orderId']?.toString() ?? id ?? '',
      email: raw['email']?.toString().trim().toLowerCase() ?? '',
      plan: raw['plan']?.toString() ?? 'monthly_30d',
      productTitle: raw['productTitle']?.toString() ?? 'Pro Pass',
      amountInr: (raw['amountInr'] as num?)?.toInt() ?? 9,
      reason: raw['reason']?.toString() ?? '',
      status: raw['status']?.toString() ?? 'requested',
      adminMessage: raw['adminMessage']?.toString() ?? '',
      requestedAt: parseDt(raw['requestedAt']),
      acceptedAt: parseDt(raw['acceptedAt']),
      refundedAt: parseDt(raw['refundedAt']),
    );
  }
}

class AdminDashboardSnapshot {
  final List<AdminUserRecord> users;
  final List<AdminPaymentRecord> payments;
  final List<RefundRequestRecord> refundRequests;

  const AdminDashboardSnapshot({
    required this.users,
    required this.payments,
    this.refundRequests = const [],
  });

  int get totalRevenueInr => payments
      .where((p) => p.status.toUpperCase() != 'REFUNDED')
      .fold<int>(0, (acc, p) => acc + p.amountInr);
}

class CachedAuthSession {
  final AuthUserProfile user;
  final ProEntitlement? proEntitlement;
  final ProEntitlement? latestEntitlement;
  final List<ProEntitlement> invoiceHistory;

  const CachedAuthSession({
    required this.user,
    this.proEntitlement,
    this.latestEntitlement,
    this.invoiceHistory = const [],
  });
}

abstract class AuthSyncBackend {
  Future<bool> initialize();
  Future<CachedAuthSession?> loadCachedSession();
  Stream<AuthUserProfile?> get authStateChanges;
  AuthUserProfile? get currentUser;
  Future<AuthUserProfile> signInWithGoogle();
  Future<void> signOut();
  Future<AuthUserProfile> saveProfileDetails(AuthUserProfile profile);
  Future<AuthUserProfile?> fetchProfileDetails(AuthUserProfile baseUser);
  Future<ProEntitlement?> fetchProEntitlement(AuthUserProfile user);
  Future<ProEntitlement?> fetchLatestEntitlement(AuthUserProfile user);
  Future<List<ProEntitlement>> fetchInvoiceHistory(AuthUserProfile user);
  Future<RefundRequestRecord?> fetchMyRefundRequest(String orderId);
  Future<RefundRequestRecord> submitRefundRequest({
    required AuthUserProfile user,
    required ProEntitlement entitlement,
    required String reason,
  });
  Future<void> adminAcceptRefundRequest({
    required String orderId,
    required String adminMessage,
  });
  Future<void> adminCompleteRefundRequest({
    required RefundRequestRecord req,
    required String adminMessage,
  });
  Future<int> syncNotesAndCollections({
    required AuthUserProfile user,
    required NotesStore store,
  });
  Future<void> clearCachedPro(AuthUserProfile user) async {}
  Future<void> uploadEncryptedCloudBackup({
    required AuthUserProfile user,
    required NotesStore store,
    required String passphrase,
  });
  Future<int> restoreEncryptedCloudBackup({
    required AuthUserProfile user,
    required NotesStore store,
    required String passphrase,
    required bool replaceExisting,
  });
  Future<AdminDashboardSnapshot> fetchAdminDashboard();
}

class AuthFriendlyException implements Exception {
  final String message;
  const AuthFriendlyException(this.message);

  @override
  String toString() => message;
}

class FirebaseAuthSyncBackend implements AuthSyncBackend {
  static const String _profileCachePrefix = 'slide_notes_user_profile_';
  static const String _proCachePrefix = 'slide_notes_pro_entitlement_';
  static const String _lastSignedInUserKey =
      'slide_notes_last_signed_in_user_v1';
  bool _initialized = false;

  @override
  Future<bool> initialize() async {
    if (_initialized) return true;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      _initialized = true;
      return true;
    } catch (_) {
      _initialized = false;
      return false;
    }
  }

  AuthUserProfile? _fromFirebaseUser(User? user) {
    if (user == null || user.isAnonymous) return null;
    final rawProvider = user.providerData.isNotEmpty
        ? user.providerData.first.providerId
        : 'google.com';
    final provider = rawProvider == 'google.com' ? 'google' : rawProvider;
    final email = (user.email ?? '').trim();
    final name = (user.displayName ?? '').trim();
    return AuthUserProfile(
      uid: user.uid,
      email: email,
      displayName: name.isNotEmpty
          ? name
          : (email.contains('@') ? email.split('@').first : 'Slide Notes User'),
      provider: provider,
    );
  }

  @override
  Stream<AuthUserProfile?> get authStateChanges {
    if (!_initialized) return const Stream<AuthUserProfile?>.empty();
    return FirebaseAuth.instance.authStateChanges().map((u) {
      final profile = _fromFirebaseUser(u);
      if (profile == null) {
        unawaited(_persistLastSignedInUser(null));
      } else {
        unawaited(_persistLastSignedInUser(profile));
      }
      return profile;
    });
  }

  @override
  AuthUserProfile? get currentUser {
    if (!_initialized) return null;
    return _fromFirebaseUser(FirebaseAuth.instance.currentUser);
  }

  Future<void> _ensureInitialized() async {
    final ok = await initialize();
    if (!ok) {
      throw const AuthFriendlyException(
        'Google login is unavailable on this build (missing Firebase config).',
      );
    }
  }

  Future<void> _persistLastSignedInUser(AuthUserProfile? profile) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (profile == null || profile.uid.trim().isEmpty) {
        await prefs.remove(_lastSignedInUserKey);
      } else {
        await prefs.setString(
          _lastSignedInUserKey,
          jsonEncode(profile.toJson()),
        );
      }
    } catch (_) {}
  }

  @override
  Future<CachedAuthSession?> loadCachedSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawUser = prefs.getString(_lastSignedInUserKey);
      if (rawUser == null || rawUser.isEmpty) return null;
      final decoded = jsonDecode(rawUser);
      if (decoded is! Map<String, dynamic>) return null;
      final base = AuthUserProfile.fromJson(decoded);
      if (base.uid.isEmpty) return null;
      final hydrated = await _hydrateLocalProfile(base);
      final emailLower = hydrated.email.trim().toLowerCase();
      final pro = await _hydrateLocalPro(emailLower);
      final logs = await _hydrateLocalInvoiceLogs(emailLower);
      final latest = pro ?? (logs.isNotEmpty ? logs.first : null);
      return CachedAuthSession(
        user: hydrated,
        proEntitlement: pro,
        latestEntitlement: latest,
        invoiceHistory: logs,
      );
    } catch (_) {
      return null;
    }
  }

  Future<AuthUserProfile> _hydrateLocalProfile(AuthUserProfile base) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_profileCachePrefix${base.uid}');
      if (raw != null && raw.isNotEmpty) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        return base.copyWith(
          displayName: (m['displayName']?.toString().trim().isNotEmpty ?? false)
              ? m['displayName'].toString().trim()
              : base.displayName,
          username: m['username']?.toString().trim() ?? '',
          gender: m['gender']?.toString().trim() ?? '',
          profession: m['profession']?.toString().trim() ?? '',
        );
      }
    } catch (_) {}
    return base;
  }

  Future<void> _persistLocalProfile(AuthUserProfile profile) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '$_profileCachePrefix${profile.uid}',
        jsonEncode(profile.toJson()),
      );
    } catch (_) {}
  }

  @override
  Future<AuthUserProfile?> fetchProfileDetails(AuthUserProfile baseUser) async {
    final local = await _hydrateLocalProfile(baseUser);
    try {
      await _ensureInitialized();
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .doc(baseUser.uid)
          .get();
      if (snap.exists && snap.data() != null) {
        final d = snap.data()!;
        final merged = local.copyWith(
          displayName: (d['displayName']?.toString().trim().isNotEmpty ?? false)
              ? d['displayName'].toString().trim()
              : local.displayName,
          username: (d['username']?.toString().trim().isNotEmpty ?? false)
              ? d['username'].toString().trim()
              : local.username,
          gender: (d['gender']?.toString().trim().isNotEmpty ?? false)
              ? d['gender'].toString().trim()
              : local.gender,
          profession: (d['profession']?.toString().trim().isNotEmpty ?? false)
              ? d['profession'].toString().trim()
              : local.profession,
        );
        await _persistLocalProfile(merged);
        await _persistLastSignedInUser(merged);
        return merged;
      }
    } catch (_) {}
    await _persistLastSignedInUser(local);
    return local;
  }

  Future<ProEntitlement?> _hydrateLocalPro(String emailLower) async {
    if (emailLower.isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_proCachePrefix$emailLower');
      if (raw == null || raw.isEmpty) return null;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final ent = ProEntitlement.fromMap(m, email: emailLower);
      return ent.isActive ? ent : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _persistLocalPro(
      String emailLower, ProEntitlement? entitlement) async {
    if (emailLower.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_proCachePrefix$emailLower';
      if (entitlement == null || !entitlement.isActive) {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, jsonEncode(entitlement.toJson()));
      }
    } catch (_) {}
  }

  @override
  Future<ProEntitlement?> fetchProEntitlement(AuthUserProfile user) async {
    final emailLower = user.email.trim().toLowerCase();
    if (emailLower.isEmpty) return null;
    final cached = await _hydrateLocalPro(emailLower);
    try {
      await _ensureInitialized();
      final snap = await FirebaseFirestore.instance
          .collection('pro_entitlements')
          .doc(emailLower)
          .get();
      if (snap.exists && snap.data() != null) {
        final ent = ProEntitlement.fromMap(snap.data()!, email: emailLower);
        if (ent.isActive) {
          await _persistLocalPro(emailLower, ent);
          return ent;
        }
        await _persistLocalPro(emailLower, null);
        return null;
      }
      await _persistLocalPro(emailLower, null);
      return null;
    } catch (_) {
      // Offline/transient network failure -> keep valid unexpired cached Pro
      return cached;
    }
  }

  @override
  Future<ProEntitlement?> fetchLatestEntitlement(AuthUserProfile user) async {
    final emailLower = user.email.trim().toLowerCase();
    if (emailLower.isEmpty) return null;
    try {
      await _ensureInitialized();
      final snap = await FirebaseFirestore.instance
          .collection('pro_entitlements')
          .doc(emailLower)
          .get();
      if (snap.exists && snap.data() != null) {
        return ProEntitlement.fromMap(snap.data()!, email: emailLower);
      }
    } catch (_) {}
    return _hydrateLocalPro(emailLower);
  }

  static const _invoiceLogsPrefix = 'slide_notes_invoice_logs_v1_';

  Future<List<ProEntitlement>> _hydrateLocalInvoiceLogs(
      String emailLower) async {
    if (emailLower.isEmpty) return const [];
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_invoiceLogsPrefix$emailLower');
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((m) => ProEntitlement.fromMap(
                Map<String, dynamic>.from(m),
                email: emailLower,
              ))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _persistLocalInvoiceLogs(
    String emailLower,
    List<ProEntitlement> logs,
  ) async {
    if (emailLower.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '$_invoiceLogsPrefix$emailLower',
        jsonEncode(logs.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  @override
  Future<List<ProEntitlement>> fetchInvoiceHistory(AuthUserProfile user) async {
    final emailLower = user.email.trim().toLowerCase();
    if (emailLower.isEmpty) return const [];
    final cached = await _hydrateLocalInvoiceLogs(emailLower);
    try {
      await _ensureInitialized();
      final byKey = <String, ProEntitlement>{};

      void putLog(ProEntitlement ent) {
        final key = (ent.lastOrderId?.trim().isNotEmpty ?? false)
            ? ent.lastOrderId!.trim()
            : '${ent.plan}_${ent.grantedAt?.toIso8601String() ?? ent.email}';
        byKey[key] = ent;
      }

      for (final c in cached) {
        putLog(c);
      }

      final txSnap = await FirebaseFirestore.instance
          .collection('payment_transactions')
          .where('email', isEqualTo: emailLower)
          .get();
      for (final d in txSnap.docs) {
        final m = d.data();
        final rawStatus =
            (m['status']?.toString().trim().toLowerCase() ?? '');
        if (rawStatus != 'paid' &&
            rawStatus != 'active' &&
            rawStatus != 'refunded') {
          continue;
        }
        final normalizedStatus =
            rawStatus == 'paid' ? 'active' : rawStatus;
        final ent = ProEntitlement.fromMap(
          {
            ...m,
            'status': normalizedStatus,
            'lastOrderId': m['orderId'] ?? d.id,
            'grantedAt': m['paidAt'] ?? m['updatedAt'],
          },
          email: emailLower,
        );
        putLog(ent);
      }

      final latestSnap = await FirebaseFirestore.instance
          .collection('pro_entitlements')
          .doc(emailLower)
          .get();
      if (latestSnap.exists && latestSnap.data() != null) {
        putLog(ProEntitlement.fromMap(latestSnap.data()!, email: emailLower));
      }

      final result = byKey.values.toList()
        ..sort((a, b) {
          final da = a.grantedAt ?? a.expiresAt ?? DateTime(2000);
          final db = b.grantedAt ?? b.expiresAt ?? DateTime(2000);
          return db.compareTo(da);
        });
      await _persistLocalInvoiceLogs(emailLower, result);
      return result;
    } catch (_) {
      return cached;
    }
  }

  @override
  Future<RefundRequestRecord?> fetchMyRefundRequest(String orderId) async {
    if (orderId.trim().isEmpty) return null;
    try {
      await _ensureInitialized();
      final cleanId = orderId.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final snap = await FirebaseFirestore.instance
          .collection('refund_requests')
          .doc(cleanId)
          .get();
      if (snap.exists && snap.data() != null) {
        return RefundRequestRecord.fromMap(snap.data()!, id: snap.id);
      }
    } catch (_) {}
    return null;
  }

  static String deterministicFallbackOrderId(String email) {
    final clean = email.trim().toLowerCase();
    var hash = 0x811c9dc5;
    for (final unit in clean.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return 'SN-PRO-${hash.toRadixString(16).toUpperCase().padLeft(8, '0')}';
  }

  @override
  Future<void> clearCachedPro(AuthUserProfile user) async {
    await _persistLocalPro(user.email.trim().toLowerCase(), null);
  }

  @override
  Future<RefundRequestRecord> submitRefundRequest({
    required AuthUserProfile user,
    required ProEntitlement entitlement,
    required String reason,
  }) async {
    await _ensureInitialized();
    final orderId = (entitlement.lastOrderId?.trim().isNotEmpty ?? false)
        ? entitlement.lastOrderId!.trim()
        : deterministicFallbackOrderId(entitlement.email);
    final cleanId = orderId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final now = DateTime.now();
    final payload = {
      'orderId': orderId,
      'email': user.email.trim().toLowerCase(),
      'plan': entitlement.plan,
      'productTitle': entitlement.planTitle,
      'amountInr': entitlement.resolvedAmountInr,
      'reason': reason.trim().isEmpty ? 'Requested within 7 days' : reason.trim(),
      'status': 'requested',
      'adminMessage': '',
      'requestedAt': now.toIso8601String(),
    };
    await FirebaseFirestore.instance
        .collection('refund_requests')
        .doc(cleanId)
        .set(payload);
    return RefundRequestRecord.fromMap(payload, id: cleanId);
  }

  @override
  Future<void> adminAcceptRefundRequest({
    required String orderId,
    required String adminMessage,
  }) async {
    await _ensureInitialized();
    final fbUser = FirebaseAuth.instance.currentUser;
    final token = await fbUser?.getIdToken();
    if (token != null && token.isNotEmpty) {
      final res = await CashfreePaymentService.postAdminAction(
        idToken: token,
        body: {
          'action': 'accept_refund',
          'orderId': orderId,
          'adminMessage': adminMessage.trim(),
        },
      );
      if (res['ok'] == true) return;
    }
    final cleanId = orderId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final nowIso = DateTime.now().toIso8601String();
    await FirebaseFirestore.instance
        .collection('refund_requests')
        .doc(cleanId)
        .set(
      {
        'orderId': orderId,
        'status': 'accepted',
        'adminMessage': adminMessage.trim().isEmpty
            ? 'Request accepted. Please wait up to 24 hours while we process your refund.'
            : adminMessage.trim(),
        'acceptedAt': nowIso,
      },
      SetOptions(merge: true),
    );
  }

  @override
  Future<void> adminCompleteRefundRequest({
    required RefundRequestRecord req,
    required String adminMessage,
  }) async {
    await _ensureInitialized();
    final fbUser = FirebaseAuth.instance.currentUser;
    final token = await fbUser?.getIdToken();
    if (token == null || token.isEmpty) {
      throw const AuthFriendlyException('Admin sign-in session expired.');
    }
    final ok = await CashfreePaymentService.adminCompleteRefund(
      orderId: req.orderId,
      email: req.email,
      amountInr: req.amountInr,
      idToken: token,
      adminMessage: adminMessage,
    );
    if (!ok) {
      throw const AuthFriendlyException(
        'Could not complete refund revocation right now.',
      );
    }
  }

  @override
  Future<AuthUserProfile> saveProfileDetails(AuthUserProfile profile) async {
    await _persistLocalProfile(profile);
    await _persistLastSignedInUser(profile);
    await _ensureInitialized();
    final nowIso = DateTime.now().toIso8601String();
    final userDoc =
        FirebaseFirestore.instance.collection('users').doc(profile.uid);
    try {
      await userDoc.set({
        'email': _cap(profile.email, 254),
        'displayName': _cap(profile.displayName, 120),
        'username': _cap(profile.username, 60),
        'gender': _cap(profile.gender, 32),
        'profession': _cap(profile.profession, 64),
        'updatedAt': nowIso,
        'lastSyncAt': nowIso,
      }, SetOptions(merge: true));
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') {
        await userDoc.set({
          'email': _cap(profile.email, 254),
          'displayName': _cap(profile.displayName, 120),
          'updatedAt': nowIso,
          'lastSyncAt': nowIso,
        }, SetOptions(merge: true));
      } else {
        throw AuthFriendlyException(
          e.message ?? 'Could not save profile details to cloud.',
        );
      }
    }
    if (FirebaseAuth.instance.currentUser != null &&
        profile.displayName.trim().isNotEmpty) {
      try {
        await FirebaseAuth.instance.currentUser!
            .updateDisplayName(profile.displayName.trim());
      } catch (_) {}
    }
    return profile;
  }

  @override
  Future<AuthUserProfile> signInWithGoogle() async {
    await _ensureInitialized();
    try {
      final googleUser = await GoogleSignIn().signIn();
      if (googleUser == null) {
        throw const AuthFriendlyException('Google Sign-In was cancelled.');
      }
      final googleAuth = await googleUser.authentication;
      final credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );
      final userCred =
          await FirebaseAuth.instance.signInWithCredential(credential);
      final base = _fromFirebaseUser(userCred.user);
      if (base == null) {
        throw const AuthFriendlyException(
            'Google Sign-In returned an empty user.');
      }
      final resolved = (await fetchProfileDetails(base)) ?? base;
      await _persistLastSignedInUser(resolved);
      return resolved;
    } on PlatformException catch (e) {
      final details = '${e.code} ${e.message ?? ''}'.toLowerCase();
      if (details.contains('10') ||
          details.contains('developer') ||
          details.contains('sign_in_failed')) {
        throw const AuthFriendlyException(
          'Google Sign-In failed verification. Ensure your app SHA-1 & updated google-services.json match Firebase Console.',
        );
      }
      throw AuthFriendlyException(
        e.message ?? 'Google Sign-In failed on this device.',
      );
    } on FirebaseAuthException catch (e) {
      throw AuthFriendlyException(
        e.message ?? 'Google authentication failed (${e.code}).',
      );
    }
  }

  @override
  Future<void> signOut() async {
    await _persistLastSignedInUser(null);
    if (!_initialized) return;
    try {
      await GoogleSignIn().signOut();
    } catch (_) {}
    await FirebaseAuth.instance.signOut();
  }

  static String _cap(String value, int maxLen) {
    if (value.length <= maxLen) return value;
    return value.substring(0, maxLen);
  }

  @override
  Future<int> syncNotesAndCollections({
    required AuthUserProfile user,
    required NotesStore store,
  }) async {
    await _ensureInitialized();
    if (store.activeAccountUid != null && store.activeAccountUid != user.uid) {
      return 0;
    }
    final db = FirebaseFirestore.instance;
    final userDoc = db.collection('users').doc(user.uid);
    final nowIso = DateTime.now().toIso8601String();

    await userDoc.set({
      'email': _cap(user.email, 254),
      'displayName': _cap(user.displayName, 120),
      'updatedAt': nowIso,
      'lastSyncAt': nowIso,
    }, SetOptions(merge: true));

    final remoteColsSnap = await userDoc.collection('collections').get();
    final remoteCols = <NoteCollection>[];
    for (final doc in remoteColsSnap.docs) {
      if (store.deletedCollectionIds.contains(doc.id)) continue;
      try {
        remoteCols.add(NoteCollection.fromJson(doc.data()));
      } catch (_) {}
    }

    final remoteNotesSnap = await userDoc.collection('notes').get();
    final remoteNotes = <StickyNote>[];
    for (final doc in remoteNotesSnap.docs) {
      if (store.deletedNoteIds.contains(doc.id)) continue;
      try {
        final parsed = StickyNote.fromJson(doc.data());
        if (!parsed.inVault) {
          remoteNotes.add(parsed);
        }
      } catch (_) {}
    }

    await store.mergeFromCloud(
      remoteCollections: remoteCols,
      remoteNotes: remoteNotes,
      expectedAccountUid: user.uid,
    );

    if (store.activeAccountUid != null && store.activeAccountUid != user.uid) {
      return 0;
    }

    final remoteColById = {for (final c in remoteCols) c.id: c};
    final remoteNoteById = {for (final n in remoteNotes) n.id: n};

    final delColsToSync = store.deletedCollectionIds.toList();
    final delNotesToSync = store.deletedNoteIds.toList();

    Future<int> commitSync({
      required bool includePinFields,
      required bool includeColUpdatedAt,
    }) async {
      final ops = <void Function(WriteBatch batch)>[];

      for (final delColId in delColsToSync) {
        final ref = userDoc.collection('collections').doc(delColId);
        ops.add((b) => b.delete(ref));
      }
      for (final delNoteId in delNotesToSync) {
        final ref = userDoc.collection('notes').doc(delNoteId);
        ops.add((b) => b.delete(ref));
      }

      for (final c in store.collections) {
        final remoteCol = remoteColById[c.id];
        final colDiffers = remoteCol == null ||
            c.updatedAt.isAfter(remoteCol.updatedAt) ||
            remoteCol.name != c.name ||
            remoteCol.emoji != c.emoji ||
            remoteCol.colorId != c.colorId;
        if (!colDiffers) continue;
        final safeName = c.name.trim().isEmpty ? 'Notes' : c.name.trim();
        final ref = userDoc.collection('collections').doc(c.id);
        ops.add((b) => b.set(ref, {
              'id': _cap(c.id, 128),
              'name': _cap(safeName, 80),
              'emoji': _cap(c.emoji, 16),
              'colorId': _cap(c.colorId, 32),
              'createdAt': _cap(c.createdAt.toIso8601String(), 64),
              if (includeColUpdatedAt)
                'updatedAt': _cap(c.updatedAt.toIso8601String(), 64),
            }));
      }

      var pushedNotes = 0;
      for (final n in store.allPublicNotesIncludingDeleted) {
        if (n.inVault || delNotesToSync.contains(n.id)) continue;
        final remoteNote = remoteNoteById[n.id];
        final noteNeedsPush = remoteNote == null ||
            n.updatedAt.isAfter(remoteNote.updatedAt) ||
            (includePinFields &&
                (n.pinnedHome != remoteNote.pinnedHome ||
                    n.pinnedInCollection != remoteNote.pinnedInCollection));
        if (!noteNeedsPush) continue;
        final ref = userDoc.collection('notes').doc(n.id);
        ops.add((b) => b.set(ref, {
              'id': _cap(n.id, 128),
              'title': _cap(n.title, 300),
              'content': _cap(n.content, 50000),
              'collectionId': _cap(n.collectionId, 128),
              'colorId': _cap(n.colorId, 32),
              'importance': n.importance.name,
              'impLevel': n.effectiveImpLevel,
              'inVault': false,
              if (includePinFields) 'pinnedHome': n.pinnedHome,
              if (includePinFields) 'pinnedInCollection': n.pinnedInCollection,
              'sortOrder': n.sortOrder,
              'createdAt': _cap(n.createdAt.toIso8601String(), 64),
              'updatedAt': _cap(n.updatedAt.toIso8601String(), 64),
              'swipedAt': n.swipedAt != null
                  ? _cap(n.swipedAt!.toIso8601String(), 64)
                  : null,
              'deletedAt': n.deletedAt != null
                  ? _cap(n.deletedAt!.toIso8601String(), 64)
                  : null,
            }));
        pushedNotes++;
      }

      // Commit in chunks <= 400 to stay well below Firestore's 500-op WriteBatch limit
      const chunkSize = 400;
      for (var i = 0; i < ops.length; i += chunkSize) {
        final batch = db.batch();
        final end = math.min(i + chunkSize, ops.length);
        for (var j = i; j < end; j++) {
          ops[j](batch);
        }
        await batch.commit();
      }
      return pushedNotes;
    }

    int pushedNotes;
    try {
      pushedNotes = await commitSync(
        includePinFields: true,
        includeColUpdatedAt: true,
      );
    } catch (_) {
      pushedNotes = await commitSync(
        includePinFields: false,
        includeColUpdatedAt: false,
      );
    }
    store.clearSyncedDeletionTombstones(
      collections: delColsToSync,
      notes: delNotesToSync,
    );
    return math.max(pushedNotes, remoteNotes.length);
  }

  @override
  Future<void> uploadEncryptedCloudBackup({
    required AuthUserProfile user,
    required NotesStore store,
    required String passphrase,
  }) async {
    await _ensureInitialized();
    final ciphertext = await store.exportEncryptedBackup(passphrase);
    if (ciphertext.length > 500000) {
      throw const AuthFriendlyException(
        'Backup exceeds cloud single-document limit. Export locally instead.',
      );
    }
    final nowIso = DateTime.now().toIso8601String();
    final userDoc = FirebaseFirestore.instance.collection('users').doc(user.uid);
    await userDoc.collection('backups').doc('latest').set({
      'v': 1,
      'ciphertext': ciphertext,
      'updatedAt': nowIso,
      'salt': 'aes256gcm',
    });
  }

  @override
  Future<int> restoreEncryptedCloudBackup({
    required AuthUserProfile user,
    required NotesStore store,
    required String passphrase,
    required bool replaceExisting,
  }) async {
    final detail = await restoreEncryptedCloudBackupDetailed(
      user: user,
      store: store,
      passphrase: passphrase,
      replaceExisting: replaceExisting,
    );
    return detail.importedCount;
  }

  Future<BackupImportResult> restoreEncryptedCloudBackupDetailed({
    required AuthUserProfile user,
    required NotesStore store,
    required String passphrase,
    required bool replaceExisting,
  }) async {
    await _ensureInitialized();
    final snap = await FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('backups')
        .doc('latest')
        .get();
    final data = snap.data();
    final cipher = data?['ciphertext']?.toString();
    if (!snap.exists || cipher == null || cipher.isEmpty) {
      throw const AuthFriendlyException(
        'No encrypted cloud backup found on this account yet.',
      );
    }
    return store.importEncryptedBackupDetailed(
      cipher,
      passphrase,
      replaceExisting: replaceExisting,
    );
  }

  @override
  Future<AdminDashboardSnapshot> fetchAdminDashboard() async {
    await _ensureInitialized();
    final fbUser = FirebaseAuth.instance.currentUser;
    final token = await fbUser?.getIdToken();
    if (token == null || token.isEmpty) {
      throw const AuthFriendlyException('Admin sign-in session expired.');
    }

    DateTime? parseDt(dynamic v) {
      if (v == null) return null;
      return DateTime.tryParse(v.toString());
    }

    final json = await CashfreePaymentService.fetchAdminDashboardJson(
      idToken: token,
      limit: 500,
    );

    final rawUsers = (json['users'] is List) ? json['users'] as List : const [];
    final users = rawUsers
        .whereType<Map>()
        .map((m) => AdminUserRecord(
              uid: m['uid']?.toString() ?? '',
              email: m['email']?.toString() ?? '',
              displayName: m['displayName']?.toString().isNotEmpty == true
                  ? m['displayName'].toString()
                  : 'Slide Notes User',
              username: m['username']?.toString() ?? '',
              profession: m['profession']?.toString() ?? '',
              updatedAt: parseDt(m['lastSyncAt'] ?? m['updatedAt']),
            ))
        .toList();

    final rawTxs =
        (json['transactions'] is List) ? json['transactions'] as List : const [];
    final payments = rawTxs
        .whereType<Map>()
        .map((m) => AdminPaymentRecord(
              orderId: m['orderId']?.toString() ?? '',
              email: m['email']?.toString() ?? '',
              plan: m['plan']?.toString() ?? 'monthly_30d',
              productTitle: m['productTitle']?.toString() ?? 'Pro Pass',
              amountInr: (m['amountInr'] as num?)?.toInt() ?? 9,
              source: m['source']?.toString() ?? 'cashfree',
              status: m['status']?.toString() ?? 'PAID',
              paidAt: parseDt(m['paidAt'] ?? m['createdAt']),
              expiresAt: parseDt(m['expiresAt']),
            ))
        .toList();

    final rawRefs = (json['refundRequests'] is List)
        ? json['refundRequests'] as List
        : const [];
    final refundRequests = rawRefs
        .whereType<Map>()
        .map((m) => RefundRequestRecord.fromMap(
              Map<String, dynamic>.from(m),
              id: m['id']?.toString(),
            ))
        .toList();

    return AdminDashboardSnapshot(
      users: users,
      payments: payments,
      refundRequests: refundRequests,
    );
  }
}

class AuthSyncService extends ChangeNotifier {
  final AuthSyncBackend _backend;
  final NotesStore _store;

  StreamSubscription<AuthUserProfile?>? _authSub;
  Timer? _syncDebounce;
  bool _initialized = false;
  bool _hydratedCache = false;
  bool _disposed = false;
  bool _firebaseReady = false;
  bool _hasResolvedInitialPro = false;
  bool _isBusy = false;
  bool _isSyncing = false;
  bool _syncPendingAfterCurrent = false;
  bool _signingInWithGoogle = false;
  int _authEpoch = 0;
  AuthUserProfile? _user;
  ProEntitlement? _proEntitlement;
  ProEntitlement? _latestEntitlement;
  List<ProEntitlement> _invoiceHistory = const [];
  DateTime? _lastSyncAt;
  String? _lastError;

  AuthSyncService({
    required NotesStore store,
    AuthSyncBackend? backend,
  })  : _store = store,
        _backend = backend ?? FirebaseAuthSyncBackend() {
    _store.onPublicDataChanged = _handleLocalPublicChange;
  }

  bool get isInitialized => _initialized;
  bool get isFirebaseReady => _firebaseReady;
  bool get hasResolvedInitialPro => _hasResolvedInitialPro;
  bool get isBusy => _isBusy;
  bool get isSyncing => _isSyncing;
  bool get isSignedIn => _user != null;
  final Set<String> _completedOnboardingUids = <String>{};
  bool get needsOnboarding =>
      _user != null &&
      !_user!.isProfileComplete &&
      !_completedOnboardingUids.contains(_user!.uid);
  AuthUserProfile? get user => _user;
  ProEntitlement? get proEntitlement => _proEntitlement;
  ProEntitlement? get latestEntitlement => _latestEntitlement ?? _proEntitlement;
  List<ProEntitlement> get invoiceHistory {
    if (_invoiceHistory.isNotEmpty) return _invoiceHistory;
    final latest = latestEntitlement;
    return latest != null ? [latest] : const [];
  }
  bool get hasPaidPlan => _proEntitlement?.isActive ?? false;
  DateTime? get lastSyncAt => _lastSyncAt;
  String? get lastError => _lastError;

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Hydrates locally cached signed-in user + Pro entitlement in ~2-5ms
  /// (pure SharedPreferences, zero network) so cold startup shows Pro on Frame 1.
  Future<void> hydrateCachedSession() async {
    if (_hydratedCache || _disposed) return;
    _hydratedCache = true;
    final cached = await _backend.loadCachedSession();
    if (cached == null || _disposed || _user != null) return;
    await _store.switchAccountWorkspace(cached.user.uid);
    if (_disposed || _user != null) return;
    _user = cached.user;
    _proEntitlement = cached.proEntitlement;
    _latestEntitlement = cached.latestEntitlement ?? cached.proEntitlement;
    _invoiceHistory = cached.invoiceHistory;
    _safeNotify();
  }

  Future<void> initializeInBackground() async {
    if (_initialized) return;
    _initialized = true;
    await hydrateCachedSession();
    if (_disposed) return;

    _firebaseReady = await _backend.initialize();
    if (_disposed) return;

    if (_firebaseReady) {
      final base = _backend.currentUser;
      if (base != null) {
        final initEpoch = ++_authEpoch;
        await _store.switchAccountWorkspace(base.uid);
        if (_disposed || initEpoch != _authEpoch) return;
        if (_user == null || _user!.uid != base.uid) {
          _user = base;
          _safeNotify();
        }
        final results = await Future.wait<dynamic>([
          _backend.fetchProfileDetails(base),
          _backend.fetchProEntitlement(base),
          _backend.fetchLatestEntitlement(base),
          _backend.fetchInvoiceHistory(base),
        ]);
        if (_disposed || initEpoch != _authEpoch) return;
        final fetched = (results[0] as AuthUserProfile?) ?? base;
        final ent = results[1] as ProEntitlement?;
        final latest = (results[2] as ProEntitlement?) ?? ent;
        final logs = results[3] as List<ProEntitlement>;
        _user = fetched;
        _proEntitlement = ent;
        _latestEntitlement = latest;
        _invoiceHistory = logs;
        if (ent != null) {
          unawaited(_verifyCashfreeRefundInBackground(fetched, ent));
        }
      } else {
        _user = null;
        _proEntitlement = null;
        _latestEntitlement = null;
        _invoiceHistory = const [];
        await _store.switchAccountWorkspace(null);
      }
      if (_disposed) return;
      _authSub = _backend.authStateChanges.listen((u) async {
        if (_signingInWithGoogle) return;
        _syncDebounce?.cancel();
        final epoch = ++_authEpoch;
        if (u == null) {
          _user = null;
          _proEntitlement = null;
          _latestEntitlement = null;
          _invoiceHistory = const [];
          await _store.switchAccountWorkspace(null);
          if (_disposed || epoch != _authEpoch) return;
          _safeNotify();
          return;
        }
        final becameSignedIn = _user?.uid != u.uid;
        if (becameSignedIn) {
          await _store.switchAccountWorkspace(u.uid);
          if (_disposed || epoch != _authEpoch) return;
        }
        final results = await Future.wait<dynamic>([
          _backend.fetchProfileDetails(u),
          _backend.fetchProEntitlement(u),
          _backend.fetchLatestEntitlement(u),
          _backend.fetchInvoiceHistory(u),
        ]);
        if (_disposed || epoch != _authEpoch) return;
        var fetched = (results[0] as AuthUserProfile?) ?? u;
        if (_user != null &&
            _user!.uid == u.uid &&
            _user!.isProfileComplete &&
            !fetched.isProfileComplete) {
          fetched = fetched.copyWith(
            displayName: _user!.displayName,
            username: _user!.username,
            gender: _user!.gender,
            profession: _user!.profession,
          );
        }
        final ent = results[1] as ProEntitlement?;
        final latest = (results[2] as ProEntitlement?) ?? ent;
        final logs = results[3] as List<ProEntitlement>;
        _user = fetched;
        _proEntitlement = ent;
        _latestEntitlement = latest;
        _invoiceHistory = logs;
        _safeNotify();
        if (ent != null) {
          unawaited(_verifyCashfreeRefundInBackground(fetched, ent));
        }
        if (becameSignedIn) {
          unawaited(syncNow(silent: true));
        }
      });
      if (_user != null) {
        unawaited(syncNow(silent: true));
      }
    }
    _hasResolvedInitialPro = true;
    _safeNotify();
  }

  Future<void> _verifyCashfreeRefundInBackground(
    AuthUserProfile user,
    ProEntitlement ent,
  ) async {
    if (ent.source.toLowerCase() != 'cashfree' ||
        (ent.lastOrderId?.isEmpty ?? true)) {
      return;
    }
    try {
      final res = await CashfreePaymentService.backend
          .verifyOrder(orderId: ent.lastOrderId!);
      if (_disposed || _user?.uid != user.uid) return;
      if (res.refunded) {
        await refreshProEntitlement(silent: true);
      }
    } catch (_) {}
  }

  Future<bool> refreshProEntitlement({bool silent = false}) async {
    final current = _user;
    if (current == null) {
      _proEntitlement = null;
      _latestEntitlement = null;
      _safeNotify();
      return false;
    }
    try {
      final results = await Future.wait<dynamic>([
        _backend.fetchProEntitlement(current),
        _backend.fetchLatestEntitlement(current),
        _backend.fetchInvoiceHistory(current),
      ]);
      if (_disposed || _user?.uid != current.uid) {
        return _proEntitlement?.isActive ?? false;
      }
      var ent = results[0] as ProEntitlement?;
      var latest = (results[1] as ProEntitlement?) ?? ent;
      final logs = results[2] as List<ProEntitlement>;

      if (ent != null &&
          ent.source.toLowerCase() == 'cashfree' &&
          (ent.lastOrderId?.isNotEmpty ?? false)) {
        if (!silent) {
          try {
            final res = await CashfreePaymentService.backend
                .verifyOrder(orderId: ent.lastOrderId!);
            if (res.refunded) {
              final prevEnt = ent;
              ent = null;
              await _backend.clearCachedPro(current);
              latest = ProEntitlement(
                email: current.email,
                plan: latest?.plan ?? prevEnt.plan,
                status: 'refunded',
                source: 'cashfree',
                amountInr: prevEnt.resolvedAmountInr,
                lastOrderId: prevEnt.lastOrderId,
                grantedAt: prevEnt.grantedAt,
                productTitle: prevEnt.planTitle,
              );
            }
          } catch (_) {}
        } else {
          unawaited(_verifyCashfreeRefundInBackground(current, ent));
        }
      }

      final changed = ent?.isActive != _proEntitlement?.isActive ||
          ent?.plan != _proEntitlement?.plan ||
          ent?.expiresAt != _proEntitlement?.expiresAt ||
          latest?.status != _latestEntitlement?.status ||
          logs.length != _invoiceHistory.length;
      _proEntitlement = ent;
      _latestEntitlement = latest;
      _invoiceHistory = logs;
      if (changed || !silent) {
        _safeNotify();
      }
      return _proEntitlement?.isActive ?? false;
    } catch (_) {
      return _proEntitlement?.isActive ?? false;
    }
  }

  void _handleLocalPublicChange() {
    if (!isSignedIn || !_firebaseReady) return;
    _syncDebounce?.cancel();
    _syncDebounce = Timer(const Duration(seconds: 2), () {
      unawaited(syncNow(silent: true));
    });
  }

  Future<bool> signInWithGoogle() async {
    return _runAuthAction(() async {
      _signingInWithGoogle = true;
      try {
        _syncDebounce?.cancel();
        final signedIn = await _backend.signInWithGoogle();
        await _store.switchAccountWorkspace(signedIn.uid);
        _user = signedIn;
        final results = await Future.wait<dynamic>([
          _backend.fetchProfileDetails(signedIn),
          _backend.fetchProEntitlement(signedIn),
          _backend.fetchLatestEntitlement(signedIn),
          _backend.fetchInvoiceHistory(signedIn),
        ]);
        if (_user?.uid != signedIn.uid) return;
        final fetchedProfile = results[0] as AuthUserProfile?;
        if (fetchedProfile != null) {
          _user = fetchedProfile;
        }
        _proEntitlement = results[1] as ProEntitlement?;
        _latestEntitlement =
            (results[2] as ProEntitlement?) ?? _proEntitlement;
        _invoiceHistory = results[3] as List<ProEntitlement>;
        await syncNow(silent: true);
      } finally {
        _signingInWithGoogle = false;
      }
    });
  }

  Future<bool> saveProfileOnboarding({
    required String displayName,
    required String username,
    required String gender,
    required String profession,
  }) async {
    final current = _user;
    if (current == null) return false;
    return _runAuthAction(() async {
      final updated = current.copyWith(
        displayName: displayName.trim(),
        username: username.trim().replaceFirst('@', ''),
        gender: gender.trim(),
        profession: profession.trim(),
      );
      _completedOnboardingUids.add(updated.uid);
      _user = updated;
      _user = await _backend.saveProfileDetails(updated);
    });
  }

  Future<void> signOut() async {
    _syncDebounce?.cancel();
    _syncPendingAfterCurrent = false;
    _authEpoch++;
    _user = null;
    _proEntitlement = null;
    _latestEntitlement = null;
    _invoiceHistory = const [];
    _lastSyncAt = null;
    _lastError = null;
    await CashfreePaymentService.setPendingOrder(null);
    await _store.switchAccountWorkspace(null);
    await _backend.signOut();
    _safeNotify();
  }

  Future<bool> syncNow({bool silent = false}) async {
    final current = _user;
    if (current == null) return false;
    if (_isSyncing) {
      _syncPendingAfterCurrent = true;
      return false;
    }
    _isSyncing = true;
    if (!silent) _lastError = null;
    _safeNotify();
    try {
      if (_store.activeAccountUid != current.uid) {
        await _store.switchAccountWorkspace(current.uid);
      }
      if (_user?.uid != current.uid ||
          _store.activeAccountUid != current.uid) {
        return false;
      }
      await _backend.syncNotesAndCollections(user: current, store: _store);
      if (_user?.uid == current.uid) {
        _lastSyncAt = DateTime.now();
      }
      return true;
    } catch (e) {
      if (!silent) {
        _lastError = _readableError(e);
      }
      return false;
    } finally {
      _isSyncing = false;
      _safeNotify();
      if (_syncPendingAfterCurrent && !_disposed && _user != null) {
        _syncPendingAfterCurrent = false;
        unawaited(syncNow(silent: true));
      }
    }
  }

  Future<bool> uploadEncryptedBackup(String passphrase) async {
    final current = _user;
    if (current == null) return false;
    return _runAuthAction(
      () => _backend.uploadEncryptedCloudBackup(
        user: current,
        store: _store,
        passphrase: passphrase,
      ),
    );
  }

  Future<int?> restoreEncryptedBackup(
    String passphrase, {
    bool replaceExisting = false,
  }) async {
    final detail = await restoreEncryptedBackupDetailed(
      passphrase,
      replaceExisting: replaceExisting,
    );
    return detail?.importedCount;
  }

  Future<BackupImportResult?> restoreEncryptedBackupDetailed(
    String passphrase, {
    bool replaceExisting = false,
  }) async {
    final current = _user;
    if (current == null) return null;
    _isBusy = true;
    _lastError = null;
    _safeNotify();
    try {
      if (_backend is FirebaseAuthSyncBackend) {
        return await (_backend as FirebaseAuthSyncBackend)
            .restoreEncryptedCloudBackupDetailed(
          user: current,
          store: _store,
          passphrase: passphrase,
          replaceExisting: replaceExisting,
        );
      }
      final count = await _backend.restoreEncryptedCloudBackup(
        user: current,
        store: _store,
        passphrase: passphrase,
        replaceExisting: replaceExisting,
      );
      return BackupImportResult(
        importedCount: count,
        vaultIncludedInBackup: false,
        vaultSkippedLocked: false,
      );
    } catch (e) {
      _lastError = _readableError(e);
      return null;
    } finally {
      _isBusy = false;
      _safeNotify();
    }
  }

  Future<AdminDashboardSnapshot> fetchAdminDashboard() async {
    return _backend.fetchAdminDashboard();
  }

  Future<RefundRequestRecord?> fetchMyRefundRequest(String orderId) async {
    return _backend.fetchMyRefundRequest(orderId);
  }

  Future<RefundRequestRecord?> submitRefundRequest({
    required ProEntitlement entitlement,
    required String reason,
  }) async {
    final current = _user;
    if (current == null) return null;
    return _backend.submitRefundRequest(
      user: current,
      entitlement: entitlement,
      reason: reason,
    );
  }

  Future<void> adminAcceptRefundRequest({
    required String orderId,
    required String adminMessage,
  }) async {
    await _backend.adminAcceptRefundRequest(
      orderId: orderId,
      adminMessage: adminMessage,
    );
  }

  Future<void> adminCompleteRefundRequest({
    required RefundRequestRecord req,
    required String adminMessage,
  }) async {
    await _backend.adminCompleteRefundRequest(
      req: req,
      adminMessage: adminMessage,
    );
  }

  void clearError({bool notify = true}) {
    _lastError = null;
    if (notify) {
      _safeNotify();
    }
  }

  Future<bool> _runAuthAction(Future<void> Function() action) async {
    _isBusy = true;
    _lastError = null;
    _safeNotify();
    try {
      await action();
      return true;
    } catch (e) {
      _lastError = _readableError(e);
      return false;
    } finally {
      _isBusy = false;
      _safeNotify();
    }
  }

  String _readableError(Object e) {
    if (e is AuthFriendlyException) return e.message;
    return e.toString().replaceFirst('Exception: ', '');
  }

  @override
  void dispose() {
    _disposed = true;
    _syncDebounce?.cancel();
    _authSub?.cancel();
    if (_store.onPublicDataChanged == _handleLocalPublicChange) {
      _store.onPublicDataChanged = null;
    }
    super.dispose();
  }
}
