import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'cashfree_payment_service.dart';

class ProGiftTicket {
  final String email;
  final String status;
  final String plan;
  final String planTitle;
  final int durationDays;
  final String note;
  final String orderId;
  final DateTime? activatedAt;

  const ProGiftTicket({
    required this.email,
    required this.status,
    required this.plan,
    required this.planTitle,
    required this.durationDays,
    this.note = '',
    this.orderId = '',
    this.activatedAt,
  });

  bool get isPending => status.trim().toLowerCase() == 'pending';

  factory ProGiftTicket.fromMap(Map<String, dynamic> map) {
    final activatedRaw = map['activatedAt']?.toString();
    return ProGiftTicket(
      email: map['email']?.toString().trim().toLowerCase() ?? '',
      status: map['status']?.toString().trim().toLowerCase() ?? 'pending',
      plan: map['plan']?.toString().trim() ?? 'monthly_30d',
      planTitle: map['planTitle']?.toString().trim().isNotEmpty == true
          ? map['planTitle'].toString().trim()
          : 'Slide Notes Pro Gift',
      durationDays: (map['durationDays'] as num?)?.round() ?? 30,
      note: map['note']?.toString().trim() ?? '',
      orderId: map['orderId']?.toString().trim() ?? '',
      activatedAt:
          activatedRaw != null ? DateTime.tryParse(activatedRaw) : null,
    );
  }
}

class ProGiftClaimResult {
  final bool claimed;
  final bool alreadyClaimed;
  final bool deactivated;
  final String? expiresAt;
  final String? error;

  const ProGiftClaimResult({
    this.claimed = false,
    this.alreadyClaimed = false,
    this.deactivated = false,
    this.expiresAt,
    this.error,
  });

  bool get isSuccess => claimed || alreadyClaimed;
}

class ProGiftService {
  ProGiftService._();

  static Future<ProGiftTicket?> Function()? fetcherOverride;
  static Future<ProGiftClaimResult> Function()? claimerOverride;

  static Future<String?> _tryGetIdToken() async {
    try {
      final token = await FirebaseAuth.instance.currentUser?.getIdToken();
      if (token != null && token.trim().isNotEmpty) return token.trim();
    } catch (_) {
      // Ignore if Firebase is not initialized (e.g. unit tests)
    }
    return null;
  }

  static Future<ProGiftTicket?> fetchMyGiftTicket() async {
    if (fetcherOverride != null) {
      return fetcherOverride!();
    }
    final idToken = await _tryGetIdToken();
    if (idToken == null) return null;

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final uri = Uri.parse('${VercelCashfreeBackend.baseApiUrl}/claim-pro-gift');
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
      final res = await req.close().timeout(const Duration(seconds: 8));
      final raw = await utf8.decodeStream(res);
      if (res.statusCode >= 400) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['ticket'] is Map) {
        final ticket = ProGiftTicket.fromMap(
          Map<String, dynamic>.from(decoded['ticket'] as Map),
        );
        return ticket.isPending ? ticket : null;
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<ProGiftClaimResult> claimMyGiftTicket() async {
    if (claimerOverride != null) {
      return claimerOverride!();
    }
    final idToken = await _tryGetIdToken();
    if (idToken == null) {
      return const ProGiftClaimResult(
        error: 'Please sign in with Google first to claim Pro access.',
      );
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final uri = Uri.parse('${VercelCashfreeBackend.baseApiUrl}/claim-pro-gift');
      final req = await client.postUrl(uri);
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
      final res = await req.close().timeout(const Duration(seconds: 15));
      final raw = await utf8.decodeStream(res);
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final map = Map<String, dynamic>.from(decoded);
        if (res.statusCode < 400 && map['ok'] == true) {
          return ProGiftClaimResult(
            claimed: map['claimed'] == true,
            alreadyClaimed: map['alreadyClaimed'] == true,
            expiresAt: map['expiresAt']?.toString(),
          );
        }
        return ProGiftClaimResult(
          deactivated: map['deactivated'] == true || res.statusCode == 409,
          error: map['error']?.toString() ??
              'Could not claim Pro ticket (${res.statusCode}).',
        );
      }
      return ProGiftClaimResult(error: 'Unexpected response (${res.statusCode}).');
    } catch (e) {
      return const ProGiftClaimResult(
        error: 'Network error while claiming ticket. Please retry.',
      );
    } finally {
      client.close(force: true);
    }
  }
}
