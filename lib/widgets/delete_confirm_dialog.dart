import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'ball_action_artwork.dart';

/// Shows a clean confirmation popup before moving notes to Trash or deleting
/// permanently from Vault.
Future<bool> showDeleteNoteConfirmDialog({
  required BuildContext context,
  String? noteTitle,
  int count = 1,
  bool inVault = false,
}) async {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final inkPrimary = AppColors.inkPrimaryOf(context);
  final inkSecondary = AppColors.inkSecondaryOf(context);

  final cleanTitle = (noteTitle ?? '').trim();
  final String heading;
  final String message;
  final String actionLabel;

  if (inVault) {
    heading = count > 1 ? 'Delete $count Vault Notes?' : 'Delete Vault Note?';
    message = count > 1
        ? 'These $count locked Vault notes will be permanently removed and cannot be recovered.'
        : 'This locked Vault note${cleanTitle.isNotEmpty ? ' ("$cleanTitle")' : ''} will be permanently removed.';
    actionLabel = 'Delete Forever';
  } else {
    heading = count > 1 ? 'Move $count Notes to Trash?' : 'Move Note to Trash?';
    message = count > 1
        ? 'You can restore these $count notes anytime from Insights → Trash within 30 days.'
        : '${cleanTitle.isNotEmpty ? '"$cleanTitle" will be moved' : 'This note will be moved'} to Trash. You can restore it within 30 days.';
    actionLabel = 'Move to Trash';
  }

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('confirm_delete_dialog'),
      backgroundColor: isDark ? const Color(0xFF1A1B20) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      contentPadding: const EdgeInsets.fromLTRB(22, 18, 22, 8),
      titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 0),
      title: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const BallActionArtwork(
            key: Key('delete_ball_img'),
            assetPath: BallActionAssets.deleteNote,
            size: 112,
            fallbackIcon: Icons.delete_outline_rounded,
            fallbackColor: AppColors.unimpCoral,
          ),
          const SizedBox(height: 10),
          Text(
            heading,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: inkPrimary,
            ),
          ),
        ],
      ),
      content: Text(
        message,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 13.5,
          height: 1.45,
          color: inkSecondary,
        ),
      ),
      actions: [
        TextButton(
          key: const Key('cancel_delete_btn'),
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirm_delete_btn'),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.unimpCoral,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(actionLabel),
        ),
      ],
    ),
  );
  return confirmed == true;
}
