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
        return 'Back up and restore your encrypted Vault notes & passwords via Firebase Cloud.';
      case ProFeature.extraViewLayouts:
        return 'Browse notes in Horizontal swipe carousel or compact 3-Column overview.';
    }
  }
}

class ProAccess {
  ProAccess._();

  static const String adminEmail = 'kumardevanshu3001@gmail.com';

  /// Unlocks all Pro features automatically when signed in as Admin.
  /// Payment/subscription verification can be plugged in right here later.
  static bool hasPro(AuthUserProfile? user, {bool hasPaidPlan = false}) {
    if (hasPaidPlan) return true;
    if (user == null) return false;
    return user.email.trim().toLowerCase() == adminEmail;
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
                'This is a Paid Pro feature. Payment integration is coming soon!',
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
