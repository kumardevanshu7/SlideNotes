import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'auth_sync_service.dart';

enum ProFeature {
  bunchSelect,
  analyticsHeatmap,
  collectionAddNote,
  collectionCreate,
  cloudEncryptedBackup,
  extraViewLayouts,
  lockScreenChecklist,
  pinNotes,
}

extension ProFeatureInfo on ProFeature {
  String get title {
    switch (this) {
      case ProFeature.bunchSelect:
        return 'Bunch Select & Bulk Edit';
      case ProFeature.analyticsHeatmap:
        return 'Activity Heatmap Analytics';
      case ProFeature.collectionAddNote:
        return 'Add Notes in Collections';
      case ProFeature.collectionCreate:
        return 'Create Custom Collections';
      case ProFeature.cloudEncryptedBackup:
        return 'Cloud Encrypted Vault Backup';
      case ProFeature.extraViewLayouts:
        return 'Horizontal & 3-Column Views';
      case ProFeature.lockScreenChecklist:
        return 'Lock Screen Checklist Preview';
      case ProFeature.pinNotes:
        return 'Pin Notes (Home & Collections)';
    }
  }

  String get description {
    switch (this) {
      case ProFeature.bunchSelect:
        return 'Hold any card to select multiple notes at once for bulk editing or batch delete.';
      case ProFeature.analyticsHeatmap:
        return 'Unlock your multi-month GitHub-style daily productivity heatmap in Insights.';
      case ProFeature.collectionAddNote:
        return 'Create sticky notes directly inside specific collections.';
      case ProFeature.collectionCreate:
        return 'Organize unlimited custom collections with custom icons and colors.';
      case ProFeature.cloudEncryptedBackup:
        return 'Safely back up and restore your private Vault notes & passwords in the cloud.';
      case ProFeature.extraViewLayouts:
        return 'Browse notes in Horizontal swipe carousel or compact 3-Column overview.';
      case ProFeature.lockScreenChecklist:
        return 'Pin any checklist note directly onto your Android lock screen for instant daily tracking.';
      case ProFeature.pinNotes:
        return 'Free includes 2 Home pins. Upgrade to Pro to pin up to 5 notes on Home and 5 notes inside every Collection folder!';
    }
  }
}

class ProAccess {
  ProAccess._();

  static const String adminEmail = 'kumardevanshu3001@gmail.com';

  /// Unlocks all Pro features automatically when signed in as Admin (unless
  /// Admin toggled into Unpro preview mode) OR when the user holds an active
  /// paid Pro entitlement.
  static bool hasPro(
    AuthUserProfile? user, {
    bool hasPaidPlan = false,
    bool adminForceFree = false,
  }) {
    if (user == null) return false;
    if (user.email.trim().toLowerCase() == adminEmail) {
      return !adminForceFree;
    }
    return hasPaidPlan;
  }

  static bool isAdmin(AuthUserProfile? user) {
    if (user == null) return false;
    return user.email.trim().toLowerCase() == adminEmail;
  }
}

class ProBadgePill extends StatelessWidget {
  final bool compact;

  const ProBadgePill({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5.5 : 7,
        vertical: compact ? 2 : 2.5,
      ),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFF59E0B), Color(0xFFD97706)],
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.workspace_premium_rounded,
            size: compact ? 10 : 12,
            color: Colors.white,
          ),
          const SizedBox(width: 2.5),
          Text(
            'PRO',
            style: TextStyle(
              fontSize: compact ? 8.5 : 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showProFeatureDialog({
  required BuildContext context,
  required ProFeature feature,
  VoidCallback? onOpenLogin,
  VoidCallback? onViewPlans,
  bool isSignedIn = false,
}) {
  final canvasBg = AppColors.canvasOf(context);
  final softBg = AppColors.surfaceSoftOf(context);
  final inkPrimary = AppColors.inkPrimaryOf(context);
  final inkSecondary = AppColors.inkSecondaryOf(context);

  return showDialog<void>(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        key: const Key('pro_feature_dialog'),
        backgroundColor: canvasBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        contentPadding: const EdgeInsets.fromLTRB(22, 22, 22, 14),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFF59E0B), Color(0xFFD97706)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Icon(
                Icons.workspace_premium_rounded,
                size: 30,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 14),
            const ProBadgePill(),
            const SizedBox(height: 10),
            Text(
              feature.title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18.5,
                fontWeight: FontWeight.w800,
                color: inkPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              feature.description,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: inkSecondary,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: softBg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                'Upgrade to Slide Notes Unlimited Pro via instant UPI to unlock this feature.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: inkPrimary,
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (!isSignedIn && onOpenLogin != null)
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                onOpenLogin();
              },
              child: const Text('Google Sign-In'),
            ),
          if (onViewPlans != null)
            TextButton(
              key: const Key('pro_dialog_plans_btn'),
              onPressed: () {
                Navigator.pop(ctx);
                onViewPlans();
              },
              child: const Text('View Plans'),
            ),
          FilledButton(
            key: const Key('pro_dialog_ok_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: inkPrimary,
              foregroundColor: canvasBg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Got it'),
          ),
        ],
      );
    },
  );
}

/// User avatar circle with colorful rainbow ring + floating golden King Crown
/// badge when the user has Pro access.
class ProAvatarBadge extends StatelessWidget {
  final String initials;
  final bool hasPro;
  final double radius;

  const ProAvatarBadge({
    super.key,
    required this.initials,
    required this.hasPro,
    this.radius = 16,
  });

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final isDark = AppColors.isDark(context);

    if (!hasPro) {
      return Stack(
        clipBehavior: Clip.none,
        children: [
          CircleAvatar(
            radius: radius,
            backgroundColor: AppColors.impGreen.withOpacity(0.18),
            child: Text(
              initials,
              style: TextStyle(
                fontSize: radius * 0.72,
                fontWeight: FontWeight.w800,
                color: AppColors.impGreen,
              ),
            ),
          ),
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: radius * 0.56,
              height: radius * 0.56,
              decoration: BoxDecoration(
                color: AppColors.impGreen,
                shape: BoxShape.circle,
                border: Border.all(color: canvasBg, width: 1.5),
              ),
            ),
          ),
        ],
      );
    }

    final outerDiameter = radius * 2 + 6;
    final crownW = radius * 0.96;
    final crownH = radius * 0.72;

    return SizedBox(
      width: outerDiameter + 4,
      height: outerDiameter + 4,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Container(
            key: const Key('pro_rainbow_ring'),
            width: outerDiameter,
            height: outerDiameter,
            padding: const EdgeInsets.all(2.5),
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: SweepGradient(
                colors: [
                  Color(0xFFFF3B30),
                  Color(0xFFFF9500),
                  Color(0xFFFFD60A),
                  Color(0xFF22C55E),
                  Color(0xFF06B6D4),
                  Color(0xFF6366F1),
                  Color(0xFFEC4899),
                  Color(0xFFFF3B30),
                ],
              ),
            ),
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDark ? const Color(0xFF14151C) : Colors.white,
              ),
              alignment: Alignment.center,
              child: Text(
                initials,
                style: TextStyle(
                  fontSize: radius * 0.72,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : AppColors.lightInkPrimary,
                ),
              ),
            ),
          ),
          Positioned(
            top: -crownH * 0.48,
            child: CustomPaint(
              key: const Key('pro_king_crown'),
              size: Size(crownW, crownH),
              painter: const _KingCrownPainter(),
            ),
          ),
        ],
      ),
    );
  }
}

class _KingCrownPainter extends CustomPainter {
  const _KingCrownPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final path = Path()
      ..moveTo(w * 0.12, h * 0.88)
      ..lineTo(w * 0.04, h * 0.28)
      ..lineTo(w * 0.30, h * 0.56)
      ..lineTo(w * 0.50, h * 0.08)
      ..lineTo(w * 0.70, h * 0.56)
      ..lineTo(w * 0.96, h * 0.28)
      ..lineTo(w * 0.88, h * 0.88)
      ..close();

    final fillPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFFFE45E), Color(0xFFF59E0B)],
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    final strokePaint = Paint()
      ..color = const Color(0xFF92400E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(path, fillPaint);
    canvas.drawPath(path, strokePaint);

    // Subtle ruby & emerald crown tip dots
    final tipDot = Paint()..color = const Color(0xFFEF4444);
    canvas.drawCircle(Offset(w * 0.50, h * 0.56), w * 0.075, tipDot);
  }

  @override
  bool shouldRepaint(_KingCrownPainter oldDelegate) => false;
}
