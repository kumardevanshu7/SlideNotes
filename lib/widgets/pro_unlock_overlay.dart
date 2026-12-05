import 'dart:async';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'skeleton_loaders.dart';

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
                    scale: _showPro ? 1.12 : 1.0,
                    duration: const Duration(milliseconds: 520),
                    curve: Curves.elasticOut,
                    child: SlideNotesLogoMark(
                      size: 92,
                      isPro: _showPro,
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
