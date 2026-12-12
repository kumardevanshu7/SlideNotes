import 'package:flutter/material.dart';
import '../models/note_models.dart';
import '../theme/app_theme.dart';

/// App logo mark with smooth animated transition between the Free cyan logo
/// and the Crowned Purple Pro logo.
class SlideNotesLogoMark extends StatelessWidget {
  final double size;
  final bool isPro;
  final Duration transitionDuration;

  const SlideNotesLogoMark({
    super.key,
    this.size = 30,
    this.isPro = false,
    this.transitionDuration = const Duration(milliseconds: 680),
  });

  @override
  Widget build(BuildContext context) {
    final assetPath = isPro
        ? 'assets/branding/logo_mark_pro.png'
        : 'assets/branding/logo_mark.png';

    return AnimatedContainer(
      duration: transitionDuration,
      curve: Curves.easeOutCubic,
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        boxShadow: isPro
            ? [
                BoxShadow(
                  color: AppColors.vaultIndigo.withOpacity(0.45),
                  blurRadius: 12,
                  spreadRadius: 1,
                ),
              ]
            : const [],
      ),
      child: AnimatedSwitcher(
        duration: transitionDuration,
        switchInCurve: Curves.easeOutBack,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, anim) {
          return FadeTransition(
            opacity: anim,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.72, end: 1.0).animate(anim),
              child: child,
            ),
          );
        },
        child: Image.asset(
          assetPath,
          key: ValueKey<String>(assetPath),
          width: size,
          height: size,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
          errorBuilder: (_, __, ___) => Icon(
            isPro
                ? Icons.workspace_premium_rounded
                : Icons.sticky_note_2_rounded,
            size: size * 0.85,
            color: isPro ? AppColors.vaultIndigo : AppColors.impGreen,
          ),
        ),
      ),
    );
  }
}

/// Provides a shared shimmer phase controller to all descendant [ShimmerBox]es.
class ShimmerScope extends StatefulWidget {
  final Widget child;
  final Duration period;

  const ShimmerScope({
    super.key,
    required this.child,
    this.period = const Duration(milliseconds: 1350),
  });

  @override
  State<ShimmerScope> createState() => _ShimmerScopeState();
}

class _ShimmerScopeState extends State<ShimmerScope>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.period)
      ..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _ShimmerScopeInherited(
      animation: _controller,
      child: widget.child,
    );
  }
}

class _ShimmerScopeInherited extends InheritedWidget {
  final Animation<double> animation;

  const _ShimmerScopeInherited({
    required this.animation,
    required super.child,
  });

  static Animation<double>? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<_ShimmerScopeInherited>()
        ?.animation;
  }

  @override
  bool updateShouldNotify(_ShimmerScopeInherited oldWidget) =>
      oldWidget.animation != animation;
}

class ShimmerBox extends StatelessWidget {
  final double? width;
  final double height;
  final double borderRadius;
  final Color? baseColor;
  final Color? highlightColor;

  const ShimmerBox({
    super.key,
    this.width,
    required this.height,
    this.borderRadius = 10,
    this.baseColor,
    this.highlightColor,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final base = baseColor ??
        (isDark ? const Color(0xFF1D1F2B) : const Color(0xFFE7E9F0));
    final highlight = highlightColor ??
        (isDark ? const Color(0xFF2C3042) : const Color(0xFFF6F7FB));

    final anim = _ShimmerScopeInherited.maybeOf(context);
    if (anim == null) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: base,
          borderRadius: BorderRadius.circular(borderRadius),
        ),
      );
    }

    return AnimatedBuilder(
      animation: anim,
      builder: (context, _) {
        final slide = (anim.value * 2.4) - 1.2;
        return Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(borderRadius),
            gradient: LinearGradient(
              begin: Alignment(slide - 1.0, -0.2),
              end: Alignment(slide + 1.0, 0.2),
              colors: [base, highlight, base],
              stops: const [0.1, 0.5, 0.9],
            ),
          ),
        );
      },
    );
  }
}

/// Sticky-note shaped skeleton placeholder with peeled corner fold.
class StickyNoteSkeletonCard extends StatelessWidget {
  final String colorId;
  final bool compact;

  const StickyNoteSkeletonCard({
    super.key,
    this.colorId = 'cloud',
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = AppColors.paletteOf(context, colorId);
    final isDark = AppColors.isDark(context);
    final cardTint = Color.lerp(
      AppColors.surfaceCardOf(context),
      palette.background,
      isDark ? 0.35 : 0.45,
    )!;
    final foldTint = Color.lerp(
      AppColors.borderSubtleOf(context),
      palette.foldColor,
      0.45,
    )!;
    final barBase = isDark
        ? Colors.white.withOpacity(0.08)
        : Colors.black.withOpacity(0.07);
    final barHi = isDark
        ? Colors.white.withOpacity(0.16)
        : Colors.black.withOpacity(0.13);

    return CustomPaint(
      painter: _SkeletonStickyPainter(
        backgroundColor: cardTint,
        foldColor: foldTint,
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          13,
          13,
          13,
          compact ? 12 : 16,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ShimmerBox(
                  width: 58,
                  height: 10,
                  borderRadius: 5,
                  baseColor: barBase,
                  highlightColor: barHi,
                ),
                const Spacer(),
                ShimmerBox(
                  width: 34,
                  height: 14,
                  borderRadius: 7,
                  baseColor: barBase,
                  highlightColor: barHi,
                ),
              ],
            ),
            const SizedBox(height: 12),
            ShimmerBox(
              width: 112,
              height: 15,
              borderRadius: 6,
              baseColor: barBase,
              highlightColor: barHi,
            ),
            const SizedBox(height: 10),
            ShimmerBox(
              height: 10,
              borderRadius: 5,
              baseColor: barBase,
              highlightColor: barHi,
            ),
            const SizedBox(height: 6),
            ShimmerBox(
              width: 96,
              height: 10,
              borderRadius: 5,
              baseColor: barBase,
              highlightColor: barHi,
            ),
            if (!compact) ...[
              const SizedBox(height: 6),
              ShimmerBox(
                width: 74,
                height: 10,
                borderRadius: 5,
                baseColor: barBase,
                highlightColor: barHi,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SkeletonStickyPainter extends CustomPainter {
  final Color backgroundColor;
  final Color foldColor;

  const _SkeletonStickyPainter({
    required this.backgroundColor,
    required this.foldColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const r = 16.0;
    const f = 20.0;
    final path = Path()
      ..moveTo(r, 0)
      ..lineTo(size.width - r, 0)
      ..quadraticBezierTo(size.width, 0, size.width, r)
      ..lineTo(size.width, size.height - f)
      ..lineTo(size.width - f, size.height)
      ..lineTo(r, size.height)
      ..quadraticBezierTo(0, size.height, 0, size.height - r)
      ..lineTo(0, r)
      ..quadraticBezierTo(0, 0, r, 0)
      ..close();

    canvas.drawPath(path, Paint()..color = backgroundColor);

    final foldPath = Path()
      ..moveTo(size.width - f, size.height)
      ..lineTo(size.width - f, size.height - f + 4)
      ..quadraticBezierTo(
        size.width - f,
        size.height - f,
        size.width - f + 4,
        size.height - f,
      )
      ..lineTo(size.width, size.height - f)
      ..close();
    canvas.drawPath(foldPath, Paint()..color = foldColor);
  }

  @override
  bool shouldRepaint(_SkeletonStickyPainter oldDelegate) =>
      oldDelegate.backgroundColor != backgroundColor ||
      oldDelegate.foldColor != foldColor;
}

/// Layout-aware skeleton grid used while loading/syncing notes.
class NotesGridSkeleton extends StatelessWidget {
  final NotesViewMode viewMode;
  final int count;

  const NotesGridSkeleton({
    super.key,
    this.viewMode = NotesViewMode.grid2,
    this.count = 6,
  });

  static const List<String> _tintCycle = [
    'mint',
    'butter',
    'pink',
    'sky',
    'violet',
    'peach',
  ];

  @override
  Widget build(BuildContext context) {
    if (viewMode == NotesViewMode.list) {
      return ShimmerScope(
        key: const Key('notes_grid_skeleton'),
        child: ListView.separated(
          padding: const EdgeInsets.only(bottom: 96),
          itemCount: count,
          separatorBuilder: (_, __) => const SizedBox(height: 12),
          itemBuilder: (context, i) => Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surfaceSoftOf(context),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ShimmerBox(width: 72, height: 10, borderRadius: 5),
                    Spacer(),
                    ShimmerBox(width: 42, height: 16, borderRadius: 8),
                  ],
                ),
                SizedBox(height: 10),
                ShimmerBox(width: 170, height: 16, borderRadius: 6),
                SizedBox(height: 8),
                ShimmerBox(height: 11, borderRadius: 5),
              ],
            ),
          ),
        ),
      );
    }

    if (viewMode == NotesViewMode.horizontal) {
      return ShimmerScope(
        key: const Key('notes_grid_skeleton'),
        child: SizedBox(
          height: 240,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: 4,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (context, i) => SizedBox(
              width: 220,
              child: StickyNoteSkeletonCard(
                colorId: _tintCycle[i % _tintCycle.length],
              ),
            ),
          ),
        ),
      );
    }

    final cols = viewMode == NotesViewMode.grid1
        ? 1
        : (viewMode == NotesViewMode.grid3 ? 3 : 2);
    final aspect = cols == 1 ? 1.8 : (cols == 3 ? 0.72 : 0.90);

    final grid = GridView.builder(
      padding: const EdgeInsets.only(top: 2, bottom: 96),
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        crossAxisSpacing: cols == 3 ? 10 : 14,
        mainAxisSpacing: cols == 3 ? 12 : 16,
        childAspectRatio: aspect,
      ),
      itemCount: count,
      itemBuilder: (context, i) => StickyNoteSkeletonCard(
        colorId: _tintCycle[i % _tintCycle.length],
        compact: cols == 3,
      ),
    );

    if (_ShimmerScopeInherited.maybeOf(context) != null) {
      return KeyedSubtree(
        key: const Key('notes_grid_skeleton'),
        child: grid,
      );
    }

    return ShimmerScope(
      key: const Key('notes_grid_skeleton'),
      child: grid,
    );
  }
}

/// Full-screen shimmer skeleton displayed smoothly while Slide Notes boots up.
class AppStartupSkeletonScreen extends StatelessWidget {
  const AppStartupSkeletonScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final softBg = AppColors.surfaceSoftOf(context);

    return ShimmerScope(
      child: Scaffold(
      key: const Key('startup_skeleton_screen'),
      backgroundColor: canvasBg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 14),
                Row(
                  children: [
                    const SlideNotesLogoMark(size: 32),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Slide Notes',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.7,
                          color: inkPrimary,
                        ),
                      ),
                    ),
                    const ShimmerBox(width: 32, height: 32, borderRadius: 16),
                    const SizedBox(width: 8),
                    const ShimmerBox(width: 32, height: 32, borderRadius: 16),
                    const SizedBox(width: 8),
                    const ShimmerBox(width: 68, height: 32, borderRadius: 16),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: List.generate(4, (i) {
                    return Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: i == 3 ? 0 : 10),
                        child: Container(
                          height: 62,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: softBg,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              ShimmerBox(width: 22, height: 22, borderRadius: 7),
                              SizedBox(height: 6),
                              ShimmerBox(width: 44, height: 8, borderRadius: 4),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                ),
                const SizedBox(height: 16),
                const Row(
                  children: [
                    ShimmerBox(width: 86, height: 32, borderRadius: 16),
                    SizedBox(width: 8),
                    ShimmerBox(width: 96, height: 32, borderRadius: 16),
                    Spacer(),
                    ShimmerBox(width: 78, height: 32, borderRadius: 16),
                  ],
                ),
                const SizedBox(height: 16),
                const Expanded(
                  child: NotesGridSkeleton(viewMode: NotesViewMode.grid2, count: 6),
                ),
              ],
            ),
          ),
      ),
      bottomNavigationBar: Container(
        height: 58,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        decoration: BoxDecoration(
          color: canvasBg,
          border: Border(
            top: BorderSide(
              color: AppColors.borderSubtleOf(context),
              width: 0.8,
            ),
          ),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            ShimmerBox(width: 26, height: 26, borderRadius: 8),
            ShimmerBox(width: 26, height: 26, borderRadius: 8),
            ShimmerBox(width: 26, height: 26, borderRadius: 8),
            ShimmerBox(width: 26, height: 26, borderRadius: 8),
            ShimmerBox(width: 26, height: 26, borderRadius: 8),
          ],
        ),
      ),
    ),
    );
  }
}

/// Shimmer skeleton used while checking OTA updates or verifying Vault PIN.
class CardListSkeleton extends StatelessWidget {
  final int rows;

  const CardListSkeleton({super.key, this.rows = 3});

  @override
  Widget build(BuildContext context) {
    final softBg = AppColors.surfaceSoftOf(context);
    return ShimmerScope(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(rows, (i) {
          return Container(
            margin: EdgeInsets.only(bottom: i == rows - 1 ? 0 : 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: softBg,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ShimmerBox(
                  width: i == 0 ? 150 : 120,
                  height: 13,
                  borderRadius: 6,
                ),
                const SizedBox(height: 8),
                const ShimmerBox(height: 10, borderRadius: 5),
                const SizedBox(height: 5),
                ShimmerBox(
                  width: i == 1 ? 180 : 140,
                  height: 10,
                  borderRadius: 5,
                ),
              ],
            ),
          );
        }),
      ),
    );
  }
}
