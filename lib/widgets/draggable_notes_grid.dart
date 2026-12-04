import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/note_models.dart';
import '../state/notes_store.dart';
import 'sticky_note_card.dart';

/// Responsive sticky note grid supporting:
/// - Drag-and-drop reordering within the visible (filtered) slice
/// - Edge auto-scrolling during drag
/// - Adaptive column counts (2 on phones, 3 on wider tablets)
/// - Live checklist toggling right from cards
class DraggableNotesGrid extends StatefulWidget {
  final NotesStore store;
  final List<StickyNote> notes;
  final bool showStackBackOnFirst;
  final ValueChanged<StickyNote> onTapNote;
  final ValueChanged<StickyNote> onMenuNote;

  const DraggableNotesGrid({
    super.key,
    required this.store,
    required this.notes,
    this.showStackBackOnFirst = false,
    required this.onTapNote,
    required this.onMenuNote,
  });

  @override
  State<DraggableNotesGrid> createState() => _DraggableNotesGridState();
}

class _DraggableNotesGridState extends State<DraggableNotesGrid> {
  final ScrollController _scrollController = ScrollController();
  Timer? _autoScrollTimer;
  double _scrollVelocity = 0.0;

  @override
  void dispose() {
    _stopAutoScroll();
    _scrollController.dispose();
    super.dispose();
  }

  void _ensureAutoScrollTimer() {
    if (_autoScrollTimer != null) return;
    _autoScrollTimer =
        Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!_scrollController.hasClients) return;
      final maxScroll = _scrollController.position.maxScrollExtent;
      final next = (_scrollController.offset + _scrollVelocity)
          .clamp(0.0, maxScroll);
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

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = constraints.maxWidth >= 640 ? 3 : 2;
        final totalSpacing = 12.0 * (crossAxisCount - 1);
        final cardWidth =
            ((constraints.maxWidth - totalSpacing) / crossAxisCount)
                .clamp(120.0, 280.0);
        final cardHeight = cardWidth / 0.94;

        return Listener(
          onPointerUp: (_) => _stopAutoScroll(),
          onPointerCancel: (_) => _stopAutoScroll(),
          child: GridView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.only(bottom: 92),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 0.94,
            ),
            itemCount: widget.notes.length,
            itemBuilder: (context, index) {
              final note = widget.notes[index];
              final colLabel = widget.store.collectionName(note.collectionId);

              final card = StickyNoteCard(
                note: note,
                collectionLabel: colLabel,
                showStackBack: widget.showStackBackOnFirst && index == 0,
                onTap: () => widget.onTapNote(note),
                onMenuTap: () => widget.onMenuNote(note),
                onToggleChecklistLine: (lineIdx) {
                  final updatedContent = NotePointParser.toggleChecklistLine(
                    note.content,
                    lineIdx,
                  );
                  widget.store.updateNote(
                    note.copyWith(content: updatedContent),
                  );
                },
              );

              return DragTarget<String>(
                key: Key('drag_target_${note.id}'),
                onWillAccept: (draggedId) =>
                    draggedId != null && draggedId != note.id,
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
                    scale: isHovered ? 0.93 : 1.0,
                    child: LongPressDraggable<String>(
                      key: Key('draggable_${note.id}'),
                      data: note.id,
                      delay: const Duration(milliseconds: 200),
                      onDragStarted: () => HapticFeedback.mediumImpact(),
                      onDragEnd: (_) => _stopAutoScroll(),
                      onDragUpdate: (details) {
                        if (!_scrollController.hasClients) return;
                        final renderBox =
                            context.findRenderObject() as RenderBox?;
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
                          child: SizedBox(
                            width: cardWidth,
                            height: cardHeight,
                            child: StickyNoteCard(
                              note: note,
                              collectionLabel: colLabel,
                              isDragging: false,
                            ),
                          ),
                        ),
                      ),
                      childWhenDragging: Opacity(
                        opacity: 0.28,
                        child: StickyNoteCard(
                          note: note,
                          collectionLabel: colLabel,
                          isDragging: true,
                        ),
                      ),
                      child: card,
                    ),
                  );
                },
              );
            },
          ),
        );
      },
    );
  }
}
