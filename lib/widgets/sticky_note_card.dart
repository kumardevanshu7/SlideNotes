import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/note_models.dart';
import '../services/clipboard_guard.dart';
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

StickyPalette resolveNoteCardPalette(BuildContext context, StickyNote note) {
  return AppColors.paletteOf(context, note.colorId);
}

class StickyNoteCard extends StatelessWidget {
  final StickyNote note;
  final String? collectionLabel;
  final bool showStackBack;
  final bool isDragging;
  final bool compact;
  final int maxVisiblePoints;
  final bool isSelectionMode;
  final bool isSelected;
  final bool showLockScreenIcon;
  final bool showPinnedBadge;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMenuTap;
  final ValueChanged<int>? onToggleChecklistLine;

  const StickyNoteCard({
    super.key,
    required this.note,
    this.collectionLabel,
    this.showStackBack = false,
    this.isDragging = false,
    this.compact = false,
    this.maxVisiblePoints = 4,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.showLockScreenIcon = false,
    this.showPinnedBadge = false,
    this.onTap,
    this.onLongPress,
    this.onMenuTap,
    this.onToggleChecklistLine,
  });

  @override
  Widget build(BuildContext context) {
    final palette = resolveNoteCardPalette(context, note);
    final isPoints = note.isPointsNote;
    final hasChecklist = note.hasChecklist;
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final impLevel = note.effectiveImpLevel;

    Color? borderColor;
    var borderWidth = 1.2;
    if (isSelected) {
      borderColor = AppColors.vaultIndigo;
      borderWidth = 2.4;
    } else if (impLevel > 0) {
      borderColor = palette.foldColor.withOpacity(impLevel >= 2 ? 0.65 : 0.42);
      borderWidth = impLevel >= 2 ? 1.8 : 1.4;
    } else if (isPoints) {
      borderColor = palette.foldColor.withOpacity(0.32);
    }

    Widget cardBody = Stack(
      clipBehavior: Clip.none,
      children: [
        CustomPaint(
          painter: StickyNotePainter(
            backgroundColor: palette.background,
            foldColor: palette.foldColor,
            cornerRadius: compact ? 13 : 16,
            foldSize: compact ? 18 : 22,
            drawShadow: !isDragging,
            borderColor: borderColor,
            borderWidth: borderWidth,
          ),
          child: Padding(
            padding: compact
                ? const EdgeInsets.fromLTRB(11, 10, 10, 12)
                : const EdgeInsets.fromLTRB(16, 14, 14, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (!compact && collectionLabel != null)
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
                    const SizedBox(width: 4),
                    if (isSelectionMode)
                      Container(
                        key: Key('select_badge_${note.id}'),
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: isSelected
                              ? AppColors.vaultIndigo
                              : Colors.black.withOpacity(0.18),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSelected
                                ? AppColors.vaultIndigo
                                : Colors.white.withOpacity(0.75),
                            width: 1.6,
                          ),
                        ),
                        child: isSelected
                            ? const Icon(
                                Icons.check_rounded,
                                size: 13,
                                color: Colors.white,
                              )
                            : null,
                      )
                    else ...[
                      if (note.inVault)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Icon(
                            Icons.lock_rounded,
                            size: compact ? 11.5 : 13,
                            color: AppColors.vaultIndigo,
                          ),
                        )
                      else ...[
                        if (showPinnedBadge)
                          Padding(
                            key: Key('note_pin_icon_${note.id}'),
                            padding: const EdgeInsets.only(right: 4),
                            child: Transform.rotate(
                              angle: 0.45,
                              child: Icon(
                                Icons.push_pin_rounded,
                                size: compact ? 11.5 : 13,
                                color: AppColors.vaultIndigo,
                              ),
                            ),
                          ),
                        if (showLockScreenIcon)
                          Container(
                            key: Key('lockscreen_pin_icon_${note.id}'),
                            margin: const EdgeInsets.only(right: 4),
                            padding: EdgeInsets.all(compact ? 3 : 3.5),
                            decoration: BoxDecoration(
                              color: palette.foldColor.withOpacity(0.24),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.lock_rounded,
                              size: compact ? 10 : 11.5,
                              color: palette.textColor,
                            ),
                          ),
                        if (note.importance == NoteImportance.important)
                          Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: compact ? 4.5 : 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: palette.foldColor.withOpacity(0.22),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.star_rounded,
                                  size: compact ? 9.5 : 10.5,
                                  color: palette.textColor,
                                ),
                                if (!compact) ...[
                                  const SizedBox(width: 2),
                                  Text(
                                    impLevel > 1 ? 'IMP $impLevel×' : 'IMP',
                                    style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w800,
                                      color: palette.textColor,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          )
                        else if (!compact &&
                            note.importance == NoteImportance.unimportant)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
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
                      ],
                      if (onMenuTap != null)
                        Semantics(
                          label: 'Note options',
                          button: true,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: onMenuTap,
                            child: Padding(
                              padding: const EdgeInsets.only(
                                  left: 4, top: 2, bottom: 2),
                              child: Icon(
                                Icons.more_vert_rounded,
                                size: compact ? 14 : 16,
                                color: palette.mutedColor.withOpacity(0.85),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
                SizedBox(height: compact ? 5 : 8),
                Text(
                  note.title.isEmpty ? 'Untitled note' : note.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 13.2 : 15.5,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    letterSpacing: -0.2,
                    color: palette.textColor,
                  ),
                ),
                if (isPoints) ...[
                  Container(
                    margin: EdgeInsets.symmetric(vertical: compact ? 5 : 8),
                    height: 1,
                    width: compact ? 28 : 40,
                    color: palette.foldColor.withOpacity(0.45),
                  ),
                  Expanded(
                    child: _PointsPreviewList(
                      noteId: note.id,
                      points: note.parsedPoints,
                      palette: palette,
                      maxItems: maxVisiblePoints,
                      compact: compact,
                      onToggleChecklistLine:
                          isSelectionMode ? null : onToggleChecklistLine,
                    ),
                  ),
                ] else ...[
                  SizedBox(height: compact ? 4 : 8),
                  Expanded(
                    child: Text(
                      note.content,
                      maxLines: compact ? 4 : 6,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 11 : 12.5,
                        fontWeight: FontWeight.w400,
                        height: 1.42,
                        color: palette.mutedColor,
                      ),
                    ),
                  ),
                ],
                if (isPoints && !compact) ...[
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.only(right: 22),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: palette.foldColor.withOpacity(0.16),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            hasChecklist
                                ? Icons.check_box_outlined
                                : Icons.format_list_bulleted_rounded,
                            size: 10.5,
                            color: palette.textColor,
                          ),
                          const SizedBox(width: 3),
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
                  ),
                ],
              ],
            ),
          ),
        ),
        if (!isSelectionMode && impLevel >= 1 && !note.inVault)
          Positioned(
            top: -5,
            right: -5,
            child: Container(
              key: Key('imp_level_badge_${note.id}'),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: palette.foldColor,
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: palette.foldColor.withOpacity(0.35),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Text(
                '$impLevel×',
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
          ),
      ],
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
                  cornerRadius: compact ? 13 : 16,
                  foldSize: compact ? 16 : 20,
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
      onLongPress: onLongPress,
      child: cardBody,
    );
  }
}

/// Full-width horizontal sticky list tile for `NotesViewMode.list`.
class StickyNoteListTile extends StatelessWidget {
  final StickyNote note;
  final String? collectionLabel;
  final bool isDragging;
  final bool isSelectionMode;
  final bool isSelected;
  final bool showLockScreenIcon;
  final bool showPinnedBadge;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMenuTap;
  final ValueChanged<int>? onToggleChecklistLine;

  const StickyNoteListTile({
    super.key,
    required this.note,
    this.collectionLabel,
    this.isDragging = false,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.showLockScreenIcon = false,
    this.showPinnedBadge = false,
    this.onTap,
    this.onLongPress,
    this.onMenuTap,
    this.onToggleChecklistLine,
  });

  @override
  Widget build(BuildContext context) {
    final palette = resolveNoteCardPalette(context, note);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final isPoints = note.isPointsNote;
    final hasChecklist = note.hasChecklist;
    final pts = note.parsedPoints;
    final visiblePts = pts.take(3).toList();
    final remaining = pts.length - visiblePts.length;
    final impLevel = note.effectiveImpLevel;

    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        decoration: BoxDecoration(
          color: palette.background,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSelected
                ? AppColors.vaultIndigo
                : palette.foldColor.withOpacity(impLevel >= 2 ? 0.65 : 0.28),
            width: isSelected ? 2.2 : 1.1,
          ),
          boxShadow: isDragging
              ? null
              : [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.08),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(17),
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 6,
                child: ColoredBox(color: palette.foldColor),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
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
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: palette.mutedColor.withOpacity(0.85),
                                ),
                              ),
                            )
                          else
                            const Spacer(),
                          const SizedBox(width: 8),
                          if (isSelectionMode)
                            Container(
                              width: 20,
                              height: 20,
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? AppColors.vaultIndigo
                                    : Colors.black.withOpacity(0.18),
                                shape: BoxShape.circle,
                              ),
                              child: isSelected
                                  ? const Icon(
                                      Icons.check_rounded,
                                      size: 13,
                                      color: Colors.white,
                                    )
                                  : null,
                            )
                          else ...[
                            if (!note.inVault && showPinnedBadge)
                              Padding(
                                key: Key('note_pin_icon_${note.id}'),
                                padding: const EdgeInsets.only(right: 6),
                                child: Transform.rotate(
                                  angle: 0.45,
                                  child: const Icon(
                                    Icons.push_pin_rounded,
                                    size: 14,
                                    color: AppColors.vaultIndigo,
                                  ),
                                ),
                              ),
                            if (!note.inVault && showLockScreenIcon)
                              Container(
                                key: Key('lockscreen_pin_icon_${note.id}'),
                                margin: const EdgeInsets.only(right: 6),
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  color: palette.foldColor.withOpacity(0.24),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.lock_rounded,
                                  size: 12,
                                  color: palette.textColor,
                                ),
                              ),
                            if (isPoints)
                              Container(
                                margin: const EdgeInsets.only(right: 6),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: palette.foldColor.withOpacity(0.18),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      hasChecklist
                                          ? Icons.check_box_outlined
                                          : Icons.format_list_bulleted_rounded,
                                      size: 11,
                                      color: palette.textColor,
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      'LIST',
                                      style: TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.w800,
                                        color: palette.textColor,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (note.importance == NoteImportance.important)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: palette.foldColor.withOpacity(0.22),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.star_rounded,
                                      size: 11,
                                      color: palette.textColor,
                                    ),
                                    const SizedBox(width: 2),
                                    Text(
                                      'IMP $impLevel×',
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w800,
                                        color: palette.textColor,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else if (note.importance ==
                                NoteImportance.unimportant)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: inkPrimary.withOpacity(0.06),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  'Later',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w600,
                                    color: palette.mutedColor,
                                  ),
                                ),
                              ),
                            if (onMenuTap != null)
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: onMenuTap,
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 8),
                                  child: Icon(
                                    Icons.more_vert_rounded,
                                    size: 18,
                                    color: palette.mutedColor,
                                  ),
                                ),
                              ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        note.title.isEmpty ? 'Untitled note' : note.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: palette.textColor,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (isPoints)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final pt in visiblePts)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Row(
                                  children: [
                                    if (pt.isChecklist)
                                      GestureDetector(
                                        key: Key(
                                            'list_check_${note.id}_${pt.sourceLineIndex}'),
                                        behavior: HitTestBehavior.opaque,
                                        onTap: !isSelectionMode &&
                                                onToggleChecklistLine != null
                                            ? () {
                                                HapticFeedback.selectionClick();
                                                onToggleChecklistLine!(
                                                    pt.sourceLineIndex);
                                              }
                                            : null,
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                              2, 4, 10, 4),
                                          child: Container(
                                            width: 17,
                                            height: 17,
                                            decoration: BoxDecoration(
                                              color: pt.isChecked
                                                  ? palette.foldColor
                                                  : Colors.transparent,
                                              borderRadius:
                                                  BorderRadius.circular(4.5),
                                              border: Border.all(
                                                color: palette.foldColor,
                                                width: 1.6,
                                              ),
                                            ),
                                            child: pt.isChecked
                                                ? const Icon(
                                                    Icons.check_rounded,
                                                    size: 12,
                                                    color: Colors.white,
                                                  )
                                                : null,
                                          ),
                                        ),
                                      )
                                    else
                                      Container(
                                        margin: const EdgeInsets.only(right: 8),
                                        width: 6,
                                        height: 6,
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
                                          fontSize: 13,
                                          decoration: pt.isChecked
                                              ? TextDecoration.lineThrough
                                              : null,
                                          color: pt.isChecked
                                              ? palette.mutedColor
                                                  .withOpacity(0.6)
                                              : palette.textColor
                                                  .withOpacity(0.9),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (remaining > 0)
                              Text(
                                '+$remaining more items',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: palette.foldColor,
                                ),
                              ),
                          ],
                        )
                      else
                        Text(
                          note.content,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.4,
                            color: palette.mutedColor,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PointsPreviewList extends StatelessWidget {
  final String noteId;
  final List<NotePointLine> points;
  final StickyPalette palette;
  final int maxItems;
  final bool compact;
  final ValueChanged<int>? onToggleChecklistLine;

  const _PointsPreviewList({
    required this.noteId,
    required this.points,
    required this.palette,
    this.maxItems = 4,
    this.compact = false,
    this.onToggleChecklistLine,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final itemHeight = compact ? 18.0 : 25.0;
        const footerReserve = 16.0;
        final availableH = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : (maxItems * itemHeight + footerReserve);

        var fitCount = ((availableH - footerReserve) / itemHeight)
            .floor()
            .clamp(1, maxItems);
        if (fitCount >= points.length &&
            points.length * itemHeight <= availableH) {
          fitCount = points.length;
        }
        final visible = points.take(fitCount).toList();
        final remaining = points.length - visible.length;

        return ClipRect(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final pt in visible)
                Padding(
                  padding: EdgeInsets.only(bottom: compact ? 2.5 : 2.5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (pt.isChecklist)
                        GestureDetector(
                          key: Key('card_check_${noteId}_${pt.sourceLineIndex}'),
                          behavior: HitTestBehavior.opaque,
                          onTap: onToggleChecklistLine != null
                              ? () {
                                  HapticFeedback.selectionClick();
                                  onToggleChecklistLine!(pt.sourceLineIndex);
                                }
                              : null,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              1,
                              compact ? 2 : 3,
                              compact ? 5 : 8,
                              compact ? 2 : 3,
                            ),
                            child: Container(
                              width: compact ? 12.5 : 16.5,
                              height: compact ? 12.5 : 16.5,
                              decoration: BoxDecoration(
                                color: pt.isChecked
                                    ? palette.foldColor
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: palette.foldColor,
                                  width: 1.5,
                                ),
                              ),
                              child: pt.isChecked
                                  ? Icon(
                                      Icons.check_rounded,
                                      size: compact ? 8.5 : 11.5,
                                      color: Colors.white,
                                    )
                                  : null,
                            ),
                          ),
                        )
                      else if (pt.marker != '•')
                        Padding(
                          padding: const EdgeInsets.only(right: 5),
                          child: Text(
                            pt.marker,
                            style: TextStyle(
                              fontSize: compact ? 10 : 11,
                              fontWeight: FontWeight.w700,
                              color: palette.foldColor,
                            ),
                          ),
                        )
                      else
                        Container(
                          margin: EdgeInsets.only(
                            top: 1,
                            right: compact ? 5 : 7,
                          ),
                          width: compact ? 4.5 : 5.5,
                          height: compact ? 4.5 : 5.5,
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
                            fontSize: compact ? 10.8 : 12.2,
                            fontWeight: FontWeight.w500,
                            height: 1.22,
                            decoration: pt.isChecked
                                ? TextDecoration.lineThrough
                                : null,
                            color: pt.isChecked
                                ? palette.mutedColor.withOpacity(0.6)
                                : palette.textColor.withOpacity(0.88),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (remaining > 0)
                Text(
                  '+$remaining more',
                  style: TextStyle(
                    fontSize: compact ? 9.5 : 10.5,
                    fontWeight: FontWeight.w600,
                    color: palette.foldColor,
                  ),
                ),
            ],
          ),
        );
      },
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
    if (_revealed) {
      _hideSecret();
    } else {
      setState(() => _revealed = true);
      _autoHideTimer?.cancel();
      _autoHideTimer = Timer(const Duration(seconds: 15), _hideSecret);
    }
  }

  void _hideSecret() {
    _autoHideTimer?.cancel();
    _autoHideTimer = null;
    if (mounted && _revealed) {
      setState(() => _revealed = false);
    }
  }

  Future<void> _copySecret() async {
    final e = widget.entry;
    final raw = e.type == VaultSecretType.pattern
        ? e.patternPoints.map((d) => d + 1).join('-')
        : e.secretValue;
    if (raw.isEmpty) return;
    await ClipboardGuard.copySensitive(raw);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
            'Copied ${e.type == VaultSecretType.pattern ? 'pattern' : (e.type == VaultSecretType.number ? 'PIN' : 'password')} (auto-clears in 30s)',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final palette = AppColors.paletteOf(context, widget.entry.colorId);
    final e = widget.entry;
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);

    final typeLabel = e.type == VaultSecretType.pattern
        ? 'PATTERN'
        : (e.type == VaultSecretType.number ? 'PIN CODE' : 'PASSWORD');
    final typeIcon = e.type == VaultSecretType.pattern
        ? Icons.pattern_rounded
        : (e.type == VaultSecretType.number
            ? Icons.dialpad_rounded
            : Icons.key_rounded);

    final cardBg = isDark
        ? Color.alphaBlend(
            palette.foldColor.withOpacity(0.08),
            const Color(0xFF17181E),
          )
        : Color.alphaBlend(
            palette.background.withOpacity(0.45),
            Colors.white,
          );
    final accent = e.type == VaultSecretType.pattern
        ? AppColors.vaultIndigo
        : palette.foldColor;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: widget.onTap,
        child: Ink(
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isDark
                  ? accent.withOpacity(0.32)
                  : accent.withOpacity(0.28),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(isDark ? 0.24 : 0.05),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(17),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 3.5,
                  width: double.infinity,
                  color: accent.withOpacity(0.85),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: accent.withOpacity(isDark ? 0.22 : 0.14),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Icon(
                                typeIcon,
                                size: 15,
                                color: accent,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                typeLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.5,
                                  color: accent,
                                ),
                              ),
                            ),
                            GestureDetector(
                              key: Key('vault_pwd_reveal_${e.id}'),
                              behavior: HitTestBehavior.opaque,
                              onTap: _toggleReveal,
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(
                                  _revealed
                                      ? Icons.visibility_off_rounded
                                      : Icons.visibility_rounded,
                                  size: 16,
                                  color: inkSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          e.title.isEmpty ? 'Saved Secret' : e.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                            color: inkPrimary,
                          ),
                        ),
                        if (e.subtitle.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            e.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: inkSecondary,
                            ),
                          ),
                        ],
                        const Spacer(),
                        if (e.type == VaultSecretType.pattern)
                          Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                PatternLockPad(
                                  pattern:
                                      _revealed ? e.patternPoints : const [],
                                  interactive: false,
                                  compact: true,
                                  size: 52,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _revealed
                                      ? e.patternPoints
                                          .map((d) => d + 1)
                                          .join(' → ')
                                      : 'Tap eye to reveal',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: _revealed
                                        ? inkPrimary
                                        : inkSecondary,
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.black.withOpacity(0.28)
                                  : Colors.black.withOpacity(0.045),
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white.withOpacity(0.06)
                                    : Colors.black.withOpacity(0.06),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _revealed
                                        ? (e.secretValue.isEmpty
                                            ? '(empty)'
                                            : e.secretValue)
                                        : '••••••••',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: _revealed ? 12.5 : 13,
                                      fontFamily: 'monospace',
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: _revealed ? 0.3 : 1.8,
                                      color: inkPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                GestureDetector(
                                  key: Key('vault_pwd_copy_${e.id}'),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _copySecret,
                                  child: Padding(
                                    padding: const EdgeInsets.all(2),
                                    child: Icon(
                                      Icons.copy_rounded,
                                      size: 14,
                                      color: accent,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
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
