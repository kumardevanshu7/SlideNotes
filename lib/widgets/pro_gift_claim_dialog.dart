import 'dart:async';
import 'package:flutter/material.dart';
import '../services/app_branding_service.dart';
import '../services/auth_sync_service.dart';
import '../services/pro_gift_service.dart';
import '../theme/app_theme.dart';
import 'ball_action_artwork.dart';
import 'pro_unlock_overlay.dart';

/// Shows the Claim Pro Access popup when the admin activates a gift ticket
/// for the signed-in user's email.
Future<ProGiftClaimResult?> showProGiftClaimDialog({
  required BuildContext context,
  required ProGiftTicket ticket,
  required AuthSyncService authSync,
}) {
  return showDialog<ProGiftClaimResult?>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => _ProGiftClaimDialog(
      ticket: ticket,
      authSync: authSync,
    ),
  );
}

class _ProGiftClaimDialog extends StatefulWidget {
  final ProGiftTicket ticket;
  final AuthSyncService authSync;

  const _ProGiftClaimDialog({
    required this.ticket,
    required this.authSync,
  });

  @override
  State<_ProGiftClaimDialog> createState() => _ProGiftClaimDialogState();
}

class _ProGiftClaimDialogState extends State<_ProGiftClaimDialog> {
  bool _claiming = false;
  String? _error;

  Future<void> _handleClaim() async {
    setState(() {
      _claiming = true;
      _error = null;
    });
    final res = await ProGiftService.claimMyGiftTicket();
    if (!mounted) return;

    if (res.isSuccess) {
      unawaited(AppBrandingService.markPendingProCelebration());
      await widget.authSync.refreshProEntitlement(silent: false);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      final snack = buildProPurchasedSnackBar(context);
      Navigator.of(context).pop(res);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(snack);
      return;
    }

    if (res.deactivated) {
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop(res);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              res.error ?? 'This Pro gift ticket has been deactivated.',
            ),
          ),
        );
      return;
    }

    setState(() {
      _claiming = false;
      _error = res.error ?? 'Could not claim Pro access. Please try again.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);

    return AlertDialog(
      key: const Key('pro_gift_claim_dialog'),
      backgroundColor: canvasBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      contentPadding: const EdgeInsets.fromLTRB(22, 22, 22, 12),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const BallActionArtwork(
            key: Key('pro_gift_dialog_ball_img'),
            assetPath: BallActionAssets.beforePurchaseProHint,
            size: 112,
            fallbackIcon: Icons.card_giftcard_rounded,
            fallbackColor: AppColors.vaultIndigo,
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.impGreen.withOpacity(0.14),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Text(
              'PRO GIFT TICKET',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4,
                color: AppColors.impGreen,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Claim Your Pro Access!',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: inkPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${widget.ticket.planTitle} (${widget.ticket.durationDays} days) has been unlocked for your account.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.2,
              height: 1.4,
              color: inkSecondary,
            ),
          ),
          if (widget.ticket.note.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: softBg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                widget.ticket.note,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: inkPrimary,
                ),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.unimpCoral,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          key: const Key('pro_gift_later_btn'),
          onPressed: _claiming ? null : () => Navigator.of(context).pop(null),
          child: const Text('Later'),
        ),
        FilledButton(
          key: const Key('pro_gift_claim_btn'),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.impGreen,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: _claiming ? null : _handleClaim,
          child: _claiming
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text(
                  'Claim Pro Access',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
        ),
      ],
    );
  }
}
