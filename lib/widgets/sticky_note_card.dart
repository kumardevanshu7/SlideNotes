import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/note_models.dart';
import '../theme/app_theme.dart';
import 'pattern_lock_pad.dart';

class StickyNotePainter extends CustomPainter {
  final Color backgroundColor;
  final Color foldColor;
  final double cornerRadius;
  final double foldSize;
  final bool drawShadow;
  final Color? borderColor;
  final double borderWidth;

  const StickyNotePainter({
    required this.backgroundColor,
    required this.foldColor,
    this.cornerRadius = 16.0,
    this.foldSize = 22.0,
    this.drawShadow = true,
    this.borderColor,
    this.borderWidth = 1.5,
  });

  Path _buildBodyPath(Size size) {
    final w = size.width;
    final h = size.height;
    final r = cornerRadius;
    final f = foldSize;

    final path = Path()
      ..moveTo(r, 0)
      ..lineTo(w - r, 0)
      ..quadraticBezierTo(w, 0, w, r)
      ..lineTo(w, h - f)
      ..lineTo(w - f, h)
      ..lineTo(r, h)
      ..quadraticBezierTo(0, h, 0, h - r)
      ..lineTo(0, r)
      ..quadraticBezierTo(0, 0, r, 0)
      ..close();
    return path;
  }

  Path _buildFoldFlapPath(Size size) {
    final w = size.width;
    final h = size.height;
    final f = foldSize;
    final creaseRadius = f * 0.30;

    return Path()
      ..moveTo(w - f, h)
      ..lineTo(w - f, h - f + creaseRadius)
      ..quadraticBezierTo(w - f, h - f, w - f + creaseRadius, h - f)
      ..lineTo(w, h - f)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bodyPath = _buildBodyPath(size);
    final flapPath = _buildFoldFlapPath(size);

    if (drawShadow) {
      canvas.drawShadow(
        bodyPath.shift(const Offset(0, 2)),
        Colors.black.withOpacity(0.18),
        9.0,
        false,
      );
    }

    final bodyPaint = Paint()
      ..color = backgroundColor
      ..style = PaintingStyle.fill;
    canvas.drawPath(bodyPath, bodyPaint);

    final borderPaint = Paint()
      ..color = borderColor ?? Colors.white.withOpacity(0.06)
      ..style = PaintingStyle.stroke
      ..strokeWidth = borderColor != null ? borderWidth : 1.0;
    canvas.drawPath(bodyPath, borderPaint);

    final flapShadowPath = flapPath.shift(const Offset(-1.2, -1.2));
    canvas.drawShadow(
      flapShadowPath,
      Colors.black.withOpacity(0.24),
      3.0,
      false,
    );

    final flapPaint = Paint()
      ..color = foldColor
      ..style = PaintingStyle.fill;
    canvas.drawPath(flapPath, flapPaint);
  }

  @override
  bool shouldRepaint(covariant StickyNotePainter oldDelegate) {
    return oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.foldColor != foldColor ||
        oldDelegate.cornerRadius != cornerRadius ||
        oldDelegate.foldSize != foldSize ||
        oldDelegate.drawShadow != drawShadow ||
        oldDelegate.borderColor != borderColor ||
        oldDelegate.borderWidth != borderWidth;
  }
}

class StickyNoteCard extends StatelessWidget {
  final StickyNote note;
  final String? collectionLabel;
  final bool showStackBack;
  final bool isDragging;
  final VoidCallback? onTap;
  final VoidCallback? onMenuTap;
  final ValueChanged<int>? onToggleChecklistLine;

  const StickyNoteCard({
    super.key,
    required this.note,
    this.collectionLabel,
    this.showStackBack = false,
    this.isDragging = false,
    this.onTap,
    this.onMenuTap,
    this.onToggleChecklistLine,
  });

  @override
  Widget build(BuildContext context) {
    final palette = AppColors.paletteOf(context, note.colorId);
    final isPoints = note.isPointsNote;
    final inkPrimary = AppColors.inkPrimaryOf(context);

    Widget cardBody = CustomPaint(
      painter: StickyNotePainter(
        backgroundColor: palette.background,
        foldColor: palette.foldColor,
        cornerRadius: 15,
        foldSize: 22,
        drawShadow: !isDragging,
        borderColor: isPoints
            ? palette.foldColor.withOpacity(0.32)
            : null,
        borderWidth: 1.2,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (collectionLabel != null)
                  Expanded(
                    child: Text(
                      collectionLabel!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w500,
                        color: palette.mutedColor.withOpacity(0.85),
                        letterSpacing: 0.1,
                      ),
                    ),
                  )
                else
                  const Spacer(),
                if (isPoints)
                  Container(
                    margin: const EdgeInsets.only(right: 4),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: palette.foldColor.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.format_list_bulleted_rounded,
                          size: 10,
                          color: palette.textColor,
                        ),
                        const SizedBox(width: 2),
                        Text(
                          'LIST',
                          style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
                            color: palette.textColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (note.inVault)
                  const Padding(
                    padding: EdgeInsets.only(right: 2),
                    child: Icon(
                      Icons.lock_rounded,
                      size: 13,
                      color: AppColors.vaultIndigo,
                    ),
                  )
                else if (note.importance == NoteImportance.important)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
                    decoration: BoxDecoration(
                      color: inkPrimary.withOpacity(0.10),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.star_rounded,
                          size: 10.5,
                          color: palette.textColor,
                        ),
                        const SizedBox(width: 2),
                        Text(
                          'IMP',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            color: palette.textColor,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (note.importance == NoteImportance.unimportant)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: inkPrimary.withOpacity(0.06),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      'Later',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                        color: palette.mutedColor,
                      ),
                    ),
                  ),
                if (onMenuTap != null)
                  Semantics(
                    label: 'Note options',
                    button: true,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onMenuTap,
                      child: Padding(
                        padding:
                            const EdgeInsets.only(left: 4, top: 2, bottom: 2),
                        child: Icon(
                          Icons.more_vert_rounded,
                          size: 16,
                          color: palette.mutedColor.withOpacity(0.85),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              note.title.isEmpty ? 'Untitled note' : note.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                height: 1.18,
                letterSpacing: -0.2,
                color: palette.textColor,
              ),
            ),
            if (isPoints) ...[
              Container(
                margin: const EdgeInsets.symmetric(vertical: 6),
                height: 1,
                width: 36,
                color: palette.foldColor.withOpacity(0.45),
              ),
              Expanded(
                child: _PointsPreviewList(
                  points: note.parsedPoints,
                  palette: palette,
                  onToggleChecklistLine: onToggleChecklistLine,
                ),
              ),
            ] else ...[
              const SizedBox(height: 6),
              Expanded(
                child: Text(
                  note.content,
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                    height: 1.38,
                    color: palette.mutedColor,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );

    if (showStackBack) {
      cardBody = Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            left: -4,
            top: 2,
            right: 4,
            bottom: -2,
            child: Transform.rotate(
              angle: -0.025,
              child: CustomPaint(
                painter: StickyNotePainter(
                  backgroundColor: palette.stackBack,
                  foldColor: palette.foldColor.withOpacity(0.55),
                  cornerRadius: 15,
                  foldSize: 20,
                  drawShadow: false,
                ),
              ),
            ),
          ),
          Positioned.fill(child: cardBody),
        ],
      );
    }

    return GestureDetector(
      onTap: onTap,
      child: cardBody,
    );
  }
}

class _PointsPreviewList extends StatelessWidget {
  final List<NotePointLine> points;
  final StickyPalette palette;
  final ValueChanged<int>? onToggleChecklistLine;

  const _PointsPreviewList({
    required this.points,
    required this.palette,
    this.onToggleChecklistLine,
  });

  @override
  Widget build(BuildContext context) {
    final visible = points.take(4).toList();
    final remaining = points.length - visible.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final pt in visible)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: pt.isChecklist && onToggleChecklistLine != null
                  ? () {
                      HapticFeedback.selectionClick();
                      onToggleChecklistLine!(pt.sourceLineIndex);
                    }
                  : null,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (pt.isChecklist)
                    Container(
                      margin: const EdgeInsets.only(top: 1.5, right: 6),
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(
                        color: pt.isChecked
                            ? palette.foldColor
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(3.5),
                        border: Border.all(
                          color: palette.foldColor,
                          width: 1.4,
                        ),
                      ),
                      child: pt.isChecked
                          ? const Icon(
                              Icons.check_rounded,
                              size: 9.5,
                              color: Colors.white,
                            )
                          : null,
                    )
                  else if (pt.marker != '•')
                    Padding(
                      padding: const EdgeInsets.only(right: 5),
                      child: Text(
                        pt.marker,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: palette.foldColor,
                        ),
                      ),
                    )
                  else
                    Container(
                      margin: const EdgeInsets.only(top: 5, right: 6),
                      width: 5.5,
                      height: 5.5,
                      decoration: BoxDecoration(
                        color: palette.foldColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                  Expanded(
                    child: Text(
                      pt.text.isEmpty ? 'Item' : pt.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        height: 1.25,
                        decoration:
                            pt.isChecked ? TextDecoration.lineThrough : null,
                        color: pt.isChecked
                            ? palette.mutedColor.withOpacity(0.6)
                            : palette.textColor.withOpacity(0.88),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (remaining > 0)
          Text(
            '+$remaining more',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: palette.foldColor,
            ),
          ),
      ],
    );
  }
}

/// Sticky-note styled Vault card for saved Pattern / Number / Text passwords.
/// Auto-hides revealed secret values after 15 seconds or app backgrounding.
class VaultPasswordCard extends StatefulWidget {
  final VaultPasswordEntry entry;
  final VoidCallback onTap;

  const VaultPasswordCard({
    super.key,
    required this.entry,
    required this.onTap,
  });

  @override
  State<VaultPasswordCard> createState() => _VaultPasswordCardState();
}

class _VaultPasswordCardState extends State<VaultPasswordCard>
    with WidgetsBindingObserver {
  bool _revealed = false;
  Timer? _autoHideTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoHideTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _hideSecret();
    }
  }

  void _toggleReveal() {
    _autoHideTimer?.cancel();
    setState(() => _revealed = !_revealed);
    if (_revealed) {
      _autoHideTimer = Timer(const Duration(seconds: 15), _hideSecret);
    }
  }

  void _hideSecret() {
    _autoHideTimer?.cancel();
    if (_revealed && mounted) {
      setState(() => _revealed = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppColors.paletteOf(context, widget.entry.colorId);
    final e = widget.entry;

    return GestureDetector(
      onTap: widget.onTap,
      child: CustomPaint(
        painter: StickyNotePainter(
          backgroundColor: palette.background,
          foldColor: palette.foldColor,
          cornerRadius: 15,
          foldSize: 22,
          drawShadow: true,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 12, 13, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: palette.foldColor.withOpacity(0.20),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      e.type == VaultSecretType.pattern
                          ? 'PATTERN'
                          : (e.type == VaultSecretType.number
                              ? 'PIN'
                              : 'PASS'),
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                        color: palette.textColor,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (e.type != VaultSecretType.pattern)
                    GestureDetector(
                      onTap: _toggleReveal,
                      child: Icon(
                        _revealed
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        size: 17,
                        color: palette.mutedColor,
                      ),
                    )
                  else
                    const Icon(
                      Icons.pattern_rounded,
                      size: 16,
                      color: AppColors.vaultIndigo,
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                e.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: palette.textColor,
                ),
              ),
              if (e.subtitle.isNotEmpty)
                Text(
                  e.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: palette.mutedColor,
                  ),
                ),
              const Spacer(),
              if (e.type == VaultSecretType.pattern)
                Center(
                  child: PatternLockPad(
                    pattern: e.patternPoints,
                    interactive: false,
                    compact: true,
                    size: 86,
                  ),
                )
              else
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(
                      AppColors.isDark(context) ? 0.25 : 0.06,
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _revealed
                        ? e.secretValue
                        : '•' * e.secretValue.length.clamp(4, 10),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      letterSpacing: _revealed ? 0.8 : 2.2,
                      color: palette.textColor,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Iconic sticky-note floating action button with peeled bottom-right corner
class StickyFabButton extends StatelessWidget {
  final VoidCallback onPressed;
  final String tooltip;

  const StickyFabButton({
    super.key,
    required this.onPressed,
    this.tooltip = 'New Note',
  });

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final bg = isDark ? const Color(0xFFF4F5F8) : AppColors.lightInkPrimary;
    final fg = isDark ? const Color(0xFF111216) : Colors.white;
    final fold = isDark ? const Color(0xFFA7ABB8) : const Color(0xFF7B7D88);

    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onPressed,
        child: Transform.rotate(
          angle: 0.05,
          child: SizedBox(
            width: 54,
            height: 54,
            child: CustomPaint(
              painter: StickyNotePainter(
                backgroundColor: bg,
                foldColor: fold,
                cornerRadius: 14,
                foldSize: 14,
                drawShadow: true,
              ),
              child: Center(
                child: Icon(
                  Icons.add_rounded,
                  color: fg,
                  size: 28,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
