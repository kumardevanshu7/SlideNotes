import 'package:flutter/material.dart';
import '../models/note_models.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';
import '../widgets/draggable_notes_grid.dart';
import '../widgets/note_editor_sheet.dart';
import '../widgets/notes_toolbar.dart';
import '../widgets/sticky_note_card.dart';
import 'slide_notes_screen.dart';

class CollectionDetailScreen extends StatefulWidget {
  final NotesStore store;
  final NoteCollection collection;
  final VoidCallback? onJumpToImp;

  const CollectionDetailScreen({
    super.key,
    required this.store,
    required this.collection,
    this.onJumpToImp,
  });

  @override
  State<CollectionDetailScreen> createState() => _CollectionDetailScreenState();
}

class _CollectionDetailScreenState extends State<CollectionDetailScreen> {
  NoteContentFilter _contentFilter = NoteContentFilter.all;

  void _openSlideDeck(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SlideNotesScreen(
          store: widget.store,
          initialCollectionId: widget.collection.id,
          onViewImpNotes: () {
            Navigator.of(context).pop();
            widget.onJumpToImp?.call();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);

    return AnimatedBuilder(
      animation: widget.store,
      builder: (context, _) {
        final allNotes = widget.store.notesForCollection(widget.collection.id);
        final pointsCount = allNotes.where((n) => n.hasBullets).length;
        final checklistCount = allNotes.where((n) => n.hasChecklist).length;
        final plainCount = allNotes
            .where((n) => !n.isPointsNote && !n.hasChecklist && !n.hasBullets)
            .length;
        final notes = allNotes
            .where((n) => NotePointParser.matchesContentFilter(n, _contentFilter))
            .toList();

        final unreviewedInCol = allNotes
            .where((n) => n.importance == NoteImportance.unreviewed)
            .length;

        return Scaffold(
          backgroundColor: canvasBg,
          floatingActionButton: StickyFabButton(
            tooltip: 'Add note to ${widget.collection.name}',
            onPressed: () {
              showNoteEditorSheet(
                context: context,
                store: widget.store,
                initialCollectionId: widget.collection.id,
              );
            },
          ),
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 12, 20, 8),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(
                          Icons.arrow_back_ios_new_rounded,
                          size: 20,
                          color: inkPrimary,
                        ),
                      ),
                      Text(
                        widget.collection.emoji,
                        style: const TextStyle(fontSize: 22),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.collection.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                                color: inkPrimary,
                              ),
                            ),
                            Text(
                              '${allNotes.length} notes${unreviewedInCol > 0 ? ' • $unreviewedInCol unreviewed' : ''}',
                              style: TextStyle(
                                fontSize: 12,
                                color: inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      FilledButton.icon(
                        key: const Key('collection_slide_btn'),
                        style: FilledButton.styleFrom(
                          backgroundColor: inkPrimary,
                          foregroundColor: canvasBg,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: () => _openSlideDeck(context),
                        icon: const Icon(Icons.style_rounded, size: 17),
                        label: const Text(
                          'Slide Notes',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                  child: NotesFilterAndViewBar(
                    contentFilter: _contentFilter,
                    onContentChanged: (f) => setState(() => _contentFilter = f),
                    pointsCount: pointsCount,
                    checklistCount: checklistCount,
                    plainCount: plainCount,
                    viewMode: widget.store.viewMode,
                    onViewModeChanged: (m) => widget.store.setViewMode(m),
                  ),
                ),
                Expanded(
                  child: notes.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(28),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  widget.collection.emoji,
                                  style: const TextStyle(fontSize: 40),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  _contentFilter != NoteContentFilter.all
                                      ? 'No matching notes in ${widget.collection.name}'
                                      : 'No notes in ${widget.collection.name} yet',
                                  style: TextStyle(
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.w700,
                                    color: inkPrimary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  _contentFilter != NoteContentFilter.all
                                      ? 'Switch Type filter back to All Types.'
                                      : 'Tap the + button below to create a sticky note in this collection.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: inkSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: DraggableNotesGrid(
                            store: widget.store,
                            notes: notes,
                            viewMode: widget.store.viewMode,
                            showStackBackOnFirst: true,
                            onTapNote: (note) => showNoteEditorSheet(
                              context: context,
                              store: widget.store,
                              existingNote: note,
                            ),
                            onMenuNote: (note) => showNoteEditorSheet(
                              context: context,
                              store: widget.store,
                              existingNote: note,
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
