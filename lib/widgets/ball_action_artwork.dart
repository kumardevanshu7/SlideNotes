import 'package:flutter/material.dart';

/// Asset paths for the Slide Notes mascot ball reaction illustrations.
class BallActionAssets {
  BallActionAssets._();

  static const String notFoundNotes =
      'public/ball-actions/not-found-notes-ball.png';
  static const String checklistDone =
      'public/ball-actions/checklist-done-ball.png';
  static const String deleteNote = 'public/ball-actions/delete-ball.png';
  static const String logout = 'public/ball-actions/logout-ball.png';
  static const String decksSlidesNav =
      'public/ball-actions/decks-slides-navigation.png';
  static const String beforePurchaseProHint =
      'public/ball-actions/before-purchase-pro-hint.png';
  static const String purchasedSuccessfully =
      'public/ball-actions/purchased-successfully-popup-icon.png';
  static const String triageBoardEmpty =
      'public/ball-actions/triage-board-empty status.png';
}

/// Renders a mascot ball illustration with gentle scale/fade entrance and a
/// crisp icon fallback if an asset fails to decode in tests or offline bundles.
class BallActionArtwork extends StatelessWidget {
  final String assetPath;
  final double size;
  final IconData fallbackIcon;
  final Color? fallbackColor;

  const BallActionArtwork({
    super.key,
    required this.assetPath,
    this.size = 112,
    this.fallbackIcon = Icons.sentiment_satisfied_alt_rounded,
    this.fallbackColor,
  });

  @override
  Widget build(BuildContext context) {
    final fallbackTint = fallbackColor ?? Theme.of(context).colorScheme.primary;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.9, end: 1.0),
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutBack,
      builder: (context, scale, child) => Transform.scale(
        scale: scale,
        child: child,
      ),
      child: Image.asset(
        assetPath,
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => Container(
          width: size * 0.65,
          height: size * 0.65,
          decoration: BoxDecoration(
            color: fallbackTint.withOpacity(0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(
            fallbackIcon,
            size: size * 0.34,
            color: fallbackTint,
          ),
        ),
      ),
    );
  }
}
