import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/note_models.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';
import 'sticky_note_card.dart';

/// Responsive sticky note collection view supporting 5 layouts:
/// - Listing (`NotesViewMode.list`)
/// - Horizontal Scroll (`NotesViewMode.horizontal`)
/// - 1 Column (`NotesViewMode.grid1`)
/// - 2 Columns (`NotesViewMode.grid2`)
/// - 3 Columns (`NotesViewMode.grid3`)
///
/// Supports holding cards for Bunch Selection (default mobile gesture) OR
/// drag-and-drop reordering when `isReorderMode` is active!
class DraggableNotesGrid extends StatefulWidget {
  final NotesStore store;
  final List<StickyNote> notes;
  final NotesViewMode viewMode;
  final bool showStackBackOnFirst;
  final bool isReorderMode;
  final bool isSelectionMode;
  final bool hasPro;
  final bool pinByCollection;
  final Set<String> selectedNoteIds;
  final ValueChanged<StickyNote> onTapNote;
  final ValueChanged<StickyNote>? onLongPressNote;
  final ValueChanged<StickyNote> onMenuNote;

  const DraggableNotesGrid({
    super.key,
    required this.store,
    required this.notes,
    this.viewMode = NotesViewMode.grid2,
    this.showStackBackOnFirst = false,
    this.isReorderMode = false,
    this.isSelectionMode = false,
    this.hasPro = false,
    this.pinByCollection = false,
    this.selectedNoteIds = const {},
    required this.onTapNote,
    this.onLongPressNote,
    required this.onMenuNote,
  });

  @override
  State<DraggableNotesGrid> createState() => _DraggableNotesGridState();
}

class _DraggableNotesGridState extends State<DraggableNotesGrid> {
  final ScrollController _scrollController = ScrollController();
  Timer? _autoScrollTimer;
  double _scrollVelocity = 0.0;
  Offset? _pointerDownPos;
  Offset? _dragStartPos;
  bool _dragMoved = false;

  @override
  void dispose() {
    _stopAutoScroll();
    _scrollController.dispose();
    super.dispose();
  }

  void _ensureAutoScrollTimer() {
    if (_autoScrollTimer != null) return;
    _autoScrollTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!_scrollController.hasClients) return;
      final maxScroll = _scrollController.position.maxScrollExtent;
      final next =
          (_scrollController.offset + _scrollVelocity).clamp(0.0, maxScroll);
      if (next != _scrollController.offset) {
        _scrollController.jumpTo(next);
      }
    });
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _scrollVelocity = 0.0;
  }

  void _toggleChecklist(StickyNote note, int lineIdx) {
    final updatedContent = NotePointParser.toggleChecklistLine(
      note.content,
      lineIdx,
    );
    widget.store.updateNote(note.copyWith(content: updatedContent));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        switch (widget.viewMode) {
          case NotesViewMode.list:
            return _buildListView(constraints);
          case NotesViewMode.horizontal:
            return _buildHorizontalView(context, constraints);
          case NotesViewMode.grid1:
          case NotesViewMode.grid2:
          case NotesViewMode.grid3:
            return _buildGridView(constraints);
        }
      },
    );
  }

  Widget _buildGridView(BoxConstraints constraints) {
    final int crossAxisCount;
    final double spacing;
    final double aspectRatio;
    final bool compact;
    final int maxPoints;

    switch (widget.viewMode) {
      case NotesViewMode.grid1:
        crossAxisCount = 1;
        spacing = 16;
        aspectRatio = 1.48;
        compact = false;
        maxPoints = 6;
        break;
      case NotesViewMode.grid3:
        crossAxisCount = 3;
        spacing = 10;
        aspectRatio = 0.72;
        compact = true;
        maxPoints = 3;
        break;
      case NotesViewMode.grid2:
      case NotesViewMode.list:
      case NotesViewMode.horizontal:
        crossAxisCount = constraints.maxWidth >= 640 ? 3 : 2;
        spacing = 14;
        aspectRatio = 0.80;
        compact = false;
        maxPoints = 4;
        break;
    }

    final totalSpacing = spacing * (crossAxisCount - 1);
    final cardWidth =
        ((constraints.maxWidth - totalSpacing) / crossAxisCount)
            .clamp(95.0, 420.0);
    final cardHeight = cardWidth / aspectRatio;

    return Listener(
      onPointerDown: (e) {
        _pointerDownPos = e.position;
        _dragMoved = false;
      },
      onPointerMove: (e) {
        if (_dragStartPos != null &&
            (e.position - _dragStartPos!).distance > 18.0) {
          _dragMoved = true;
        }
      },
      onPointerUp: (_) => _stopAutoScroll(),
      onPointerCancel: (_) => _stopAutoScroll(),
      child: GridView.builder(
        key: Key('notes_grid_${widget.viewMode.name}'),
        controller: _scrollController,
        padding: const EdgeInsets.only(top: 6, bottom: 96),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          crossAxisSpacing: spacing,
          mainAxisSpacing: spacing + 2,
          childAspectRatio: aspectRatio,
        ),
        itemCount: widget.notes.length,
        itemBuilder: (context, index) {
          final note = widget.notes[index];
          final colLabel = widget.store.collectionName(note.collectionId);
          final isSelected = widget.selectedNoteIds.contains(note.id);
          final dragEnabled = !widget.isSelectionMode;

          final card = StickyNoteCard(
            key: Key('note_card_${note.id}'),
            note: note,
            collectionLabel: colLabel,
            showStackBack: widget.showStackBackOnFirst &&
                widget.notes.length > 1 &&
                index == 0 &&
                !compact &&
                !widget.isSelectionMode,
            compact: compact,
            maxVisiblePoints: maxPoints,
            isSelectionMode: widget.isSelectionMode,
            isSelected: isSelected,
            showLockScreenIcon: widget.hasPro && note.pinnedToLockScreen,
            showPinnedBadge: !note.inVault &&
                (widget.pinByCollection
                    ? note.pinnedInCollection
                    : note.pinnedHome),
            onTap: () => widget.onTapNote(note),
            onLongPress: dragEnabled
                ? null
                : () {
                    HapticFeedback.mediumImpact();
                    widget.onLongPressNote?.call(note);
                  },
            onMenuTap: () => widget.onMenuNote(note),
            onToggleChecklistLine: (idx) => _toggleChecklist(note, idx),
          );

          if (!dragEnabled) return card;

          return _wrapWithDragTarget(
            note: note,
            constraints: constraints,
            child: card,
            feedbackWidget: SizedBox(
              width: cardWidth,
              height: cardHeight,
              child: StickyNoteCard(
                note: note,
                collectionLabel: colLabel,
                compact: compact,
                maxVisiblePoints: maxPoints,
                isDragging: false,
              ),
            ),
            childWhenDraggingWidget: Opacity(
              opacity: 0.28,
              child: StickyNoteCard(
                note: note,
                collectionLabel: colLabel,
                compact: compact,
                maxVisiblePoints: maxPoints,
                isDragging: true,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildListView(BoxConstraints constraints) {
    return Listener(
      onPointerDown: (e) {
        _pointerDownPos = e.position;
        _dragMoved = false;
      },
      onPointerMove: (e) {
        if (_dragStartPos != null &&
            (e.position - _dragStartPos!).distance > 18.0) {
          _dragMoved = true;
        }
      },
      onPointerUp: (_) => _stopAutoScroll(),
      onPointerCancel: (_) => _stopAutoScroll(),
      child: ListView.separated(
        key: const Key('notes_list_view'),
        controller: _scrollController,
        padding: const EdgeInsets.only(top: 6, bottom: 96),
        itemCount: widget.notes.length,
        separatorBuilder: (_, __) => const SizedBox(height: 14),
        itemBuilder: (context, index) {
          final note = widget.notes[index];
          final colLabel = widget.store.collectionName(note.collectionId);
          final isSelected = widget.selectedNoteIds.contains(note.id);
          final dragEnabled = !widget.isSelectionMode;

          final tile = StickyNoteListTile(
            key: Key('note_list_${note.id}'),
            note: note,
            collectionLabel: colLabel,
            isSelectionMode: widget.isSelectionMode,
            isSelected: isSelected,
            showLockScreenIcon: widget.hasPro && note.pinnedToLockScreen,
            showPinnedBadge: !note.inVault &&
                (widget.pinByCollection
                    ? note.pinnedInCollection
                    : note.pinnedHome),
            onTap: () => widget.onTapNote(note),
            onLongPress: dragEnabled
                ? null
                : () {
                    HapticFeedback.mediumImpact();
                    widget.onLongPressNote?.call(note);
                  },
            onMenuTap: () => widget.onMenuNote(note),
            onToggleChecklistLine: (idx) => _toggleChecklist(note, idx),
          );

          if (!dragEnabled) return tile;

          return _wrapWithDragTarget(
            note: note,
            constraints: constraints,
            child: tile,
            feedbackWidget: SizedBox(
              width: constraints.maxWidth,
              child: StickyNoteListTile(
                note: note,
                collectionLabel: colLabel,
                isDragging: false,
              ),
            ),
            childWhenDraggingWidget: Opacity(
              opacity: 0.28,
              child: StickyNoteListTile(
                note: note,
                collectionLabel: colLabel,
                isDragging: true,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildHorizontalView(
    BuildContext context,
    BoxConstraints constraints,
  ) {
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final cardWidth = (constraints.maxWidth * 0.72).clamp(230.0, 310.0);
    final deckHeight = (constraints.maxHeight - 104).clamp(120.0, 340.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Icon(
                Icons.swipe_outlined,
                size: 15,
                color: inkSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                'Swipe sideways • ${widget.notes.length} notes',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: inkSecondary,
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: deckHeight,
          child: Listener(
            onPointerDown: (e) {
              _pointerDownPos = e.position;
              _dragMoved = false;
            },
            onPointerMove: (e) {
              if (_dragStartPos != null &&
                  (e.position - _dragStartPos!).distance > 18.0) {
                _dragMoved = true;
              }
            },
            onPointerUp: (_) => _stopAutoScroll(),
            onPointerCancel: (_) => _stopAutoScroll(),
            child: ListView.separated(
              key: const Key('notes_horizontal_view'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(left: 4, top: 6, right: 24, bottom: 10),
            itemCount: widget.notes.length,
            separatorBuilder: (_, __) => const SizedBox(width: 16),
            itemBuilder: (context, index) {
              final note = widget.notes[index];
              final colLabel = widget.store.collectionName(note.collectionId);
              final isSelected = widget.selectedNoteIds.contains(note.id);
              final dragEnabled = !widget.isSelectionMode;

              final card = SizedBox(
                width: cardWidth,
                child: StickyNoteCard(
                  key: Key('note_horiz_${note.id}'),
                  note: note,
                  collectionLabel: colLabel,
                  showStackBack: widget.showStackBackOnFirst &&
                      widget.notes.length > 1 &&
                      index == 0 &&
                      !widget.isSelectionMode,
                  maxVisiblePoints: 6,
                  isSelectionMode: widget.isSelectionMode,
                  isSelected: isSelected,
                  showLockScreenIcon: widget.hasPro && note.pinnedToLockScreen,
            showPinnedBadge: !note.inVault &&
                (widget.pinByCollection
                    ? note.pinnedInCollection
                    : note.pinnedHome),
                  onTap: () => widget.onTapNote(note),
                  onLongPress: dragEnabled
                      ? null
                      : () {
                          HapticFeedback.mediumImpact();
                          widget.onLongPressNote?.call(note);
                        },
                  onMenuTap: () => widget.onMenuNote(note),
                  onToggleChecklistLine: (idx) => _toggleChecklist(note, idx),
                ),
              );

              if (!dragEnabled) return card;

              return _wrapWithDragTarget(
                note: note,
                constraints: constraints,
                enableEdgeAutoScroll: false,
                child: card,
                feedbackWidget: SizedBox(
                  width: cardWidth,
                  height: deckHeight,
                  child: StickyNoteCard(
                    note: note,
                    collectionLabel: colLabel,
                    maxVisiblePoints: 6,
                  ),
                ),
                childWhenDraggingWidget: Opacity(
                  opacity: 0.28,
                  child: SizedBox(
                    width: cardWidth,
                    child: StickyNoteCard(
                      note: note,
                      collectionLabel: colLabel,
                      maxVisiblePoints: 6,
                      isDragging: true,
                    ),
                  ),
                ),
              );
            },
            ),
          ),
        ),
      ],
    );
  }

  Widget _wrapWithDragTarget({
    required StickyNote note,
    required BoxConstraints constraints,
    required Widget child,
    required Widget feedbackWidget,
    required Widget childWhenDraggingWidget,
    bool enableEdgeAutoScroll = true,
  }) {
    return DragTarget<String>(
      key: Key('drag_target_${note.id}'),
      onWillAccept: (draggedId) {
        if (draggedId == null || draggedId == note.id) return false;
        final idx = widget.notes.indexWhere((n) => n.id == draggedId);
        if (idx == -1) return false;
        final draggedNote = widget.notes[idx];
        return widget.pinByCollection
            ? draggedNote.pinnedInCollection == note.pinnedInCollection
            : draggedNote.pinnedHome == note.pinnedHome;
      },
      onAccept: (draggedId) {
        _stopAutoScroll();
        HapticFeedback.selectionClick();
        widget.store.reorderNotesInView(
          widget.notes,
          draggedId,
          note.id,
        );
      },
      builder: (context, candidateData, rejectedData) {
        final isHovered = candidateData.isNotEmpty;
        return AnimatedScale(
          duration: const Duration(milliseconds: 140),
          scale: isHovered ? 0.94 : 1.0,
          child: LongPressDraggable<String>(
            key: Key('draggable_${note.id}'),
            data: note.id,
            delay: Duration(milliseconds: widget.isReorderMode ? 90 : 200),
            onDragStarted: () {
              _dragStartPos = _pointerDownPos;
              _dragMoved = false;
              HapticFeedback.mediumImpact();
            },
            onDragEnd: (details) {
              _stopAutoScroll();
              final moved = _dragMoved;
              _dragStartPos = null;
              _dragMoved = false;
              // Hold in place without dragging triggers Bunch Select naturally!
              if (!details.wasAccepted &&
                  !moved &&
                  !widget.isReorderMode &&
                  widget.onLongPressNote != null) {
                widget.onLongPressNote!(note);
              }
            },
            onDragUpdate: (details) {
              if (_dragStartPos != null &&
                  (details.globalPosition - _dragStartPos!).distance > 18.0) {
                _dragMoved = true;
              }
              if (!enableEdgeAutoScroll || !_scrollController.hasClients) {
                return;
              }
              final renderBox = this.context.findRenderObject() as RenderBox?;
              if (renderBox == null) return;
              final localY =
                  renderBox.globalToLocal(details.globalPosition).dy;
              const edgeZone = 64.0;
              if (localY < edgeZone) {
                _scrollVelocity = -8.0;
                _ensureAutoScrollTimer();
              } else if (localY > constraints.maxHeight - edgeZone) {
                _scrollVelocity = 8.0;
                _ensureAutoScrollTimer();
              } else {
                _stopAutoScroll();
              }
            },
            feedback: Material(
              color: Colors.transparent,
              child: Transform.rotate(
                angle: 0.03,
                child: feedbackWidget,
              ),
            ),
            childWhenDragging: childWhenDraggingWidget,
            child: child,
          ),
        );
      },
    );
  }
}
