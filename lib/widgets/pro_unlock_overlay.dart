import 'dart:async';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'ball_action_artwork.dart';
import 'skeleton_loaders.dart';

/// Celebratory floating confirmation toast shown right when a user purchases
/// and verifies Slide Notes Pro.
SnackBar buildProPurchasedSnackBar(BuildContext context) {
  final isDark = AppColors.isDark(context);
  final bg = isDark ? const Color(0xFF181C24) : Colors.white;
  final inkPrimary = AppColors.inkPrimaryOf(context);
  final inkSecondary = AppColors.inkSecondaryOf(context);

  return SnackBar(
    behavior: SnackBarBehavior.floating,
    duration: const Duration(seconds: 4),
    backgroundColor: bg,
    elevation: 8,
    margin: const EdgeInsets.fromLTRB(16, 0, 16, 18),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: BorderSide(
        color: AppColors.impGreen.withOpacity(0.5),
        width: 1.4,
      ),
    ),
    content: Row(
      children: [
        const BallActionArtwork(
          key: Key('purchased_successfully_popup_img'),
          assetPath: BallActionAssets.purchasedSuccessfully,
          size: 52,
          fallbackIcon: Icons.workspace_premium_rounded,
          fallbackColor: AppColors.vaultIndigo,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Pro Unlocked!',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: inkPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Payment verified! Slide Notes Unlimited Pro is now active 🎉',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.3,
                  color: inkSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Plays a 2.5-second celebration animation morphing the Blue Starter mascot
/// into the Crowned Purple Pro logo when opening Slide Notes after upgrading.
class ProUnlockCelebrationOverlay extends StatefulWidget {
  final VoidCallback onFinished;

  const ProUnlockCelebrationOverlay({
    super.key,
    required this.onFinished,
  });

  @override
  State<ProUnlockCelebrationOverlay> createState() =>
      _ProUnlockCelebrationOverlayState();
}

class _ProUnlockCelebrationOverlayState
    extends State<ProUnlockCelebrationOverlay> {
  bool _showPro = false;
  bool _fadingOut = false;
  Timer? _morphTimer;
  Timer? _fadeTimer;
  Timer? _doneTimer;

  @override
  void initState() {
    super.initState();
    _morphTimer = Timer(const Duration(milliseconds: 650), () {
      if (!mounted) return;
      setState(() => _showPro = true);
    });
    _fadeTimer = Timer(const Duration(milliseconds: 2200), () {
      if (!mounted) return;
      setState(() => _fadingOut = true);
    });
    _doneTimer = Timer(const Duration(milliseconds: 2500), () {
      if (!mounted) return;
      widget.onFinished();
    });
  }

  @override
  void dispose() {
    _morphTimer?.cancel();
    _fadeTimer?.cancel();
    _doneTimer?.cancel();
    super.dispose();
  }

  void _dismissNow() {
    _morphTimer?.cancel();
    _fadeTimer?.cancel();
    _doneTimer?.cancel();
    widget.onFinished();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);

    return GestureDetector(
      key: const Key('pro_unlock_celebration_overlay'),
      onTap: _dismissNow,
      child: AnimatedOpacity(
        opacity: _fadingOut ? 0.0 : 1.0,
        duration: const Duration(milliseconds: 280),
        child: Material(
          color: canvasBg.withOpacity(0.95),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 600),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: _showPro
                          ? [
                              AppColors.vaultIndigo
                                  .withOpacity(isDark ? 0.42 : 0.24),
                              AppColors.impGold.withOpacity(0.14),
                              Colors.transparent,
                            ]
                          : [
                              const Color(0xFF0A84FF).withOpacity(0.20),
                              Colors.transparent,
                            ],
                    ),
                  ),
                  child: AnimatedScale(
                    scale: _showPro ? 1.08 : 1.0,
                    duration: const Duration(milliseconds: 520),
                    curve: Curves.elasticOut,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 350),
                      child: _showPro
                          ? const BallActionArtwork(
                              key: Key('purchased_successfully_popup_img'),
                              assetPath:
                                  BallActionAssets.purchasedSuccessfully,
                              size: 124,
                              fallbackIcon: Icons.workspace_premium_rounded,
                              fallbackColor: AppColors.vaultIndigo,
                            )
                          : const SlideNotesLogoMark(
                              size: 92,
                              isPro: false,
                            ),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 360),
                  child: Text(
                    _showPro
                        ? 'Welcome to Slide Notes Pro'
                        : 'Upgrading to Pro...',
                    key: ValueKey(_showPro),
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                      color: inkPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _showPro
                      ? 'Unlimited features are now active'
                      : 'Activating your crowned Pro icon',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: inkSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
