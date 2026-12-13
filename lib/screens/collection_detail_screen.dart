import 'package:flutter/material.dart';
import '../models/note_models.dart';
import '../services/auth_sync_service.dart';
import '../services/pro_access.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';
import '../widgets/ball_action_artwork.dart';
import '../widgets/bunch_edit_sheet.dart';
import '../widgets/delete_confirm_dialog.dart';
import '../widgets/draggable_notes_grid.dart';
import '../widgets/note_editor_sheet.dart';
import '../widgets/notes_toolbar.dart';
import '../widgets/pro_plan_sheet.dart';
import '../widgets/sticky_note_card.dart';
import 'slide_notes_screen.dart';

class CollectionDetailScreen extends StatefulWidget {
  final NotesStore store;
  final NoteCollection collection;
  final VoidCallback? onJumpToImp;
  final bool hasPro;
  final VoidCallback? onOpenLogin;
  final bool isSignedIn;
  final AuthSyncService? authSync;
  final ValueChanged<NoteCollection>? onEditCollection;

  const CollectionDetailScreen({
    super.key,
    required this.store,
    required this.collection,
    this.onJumpToImp,
    this.hasPro = false,
    this.onOpenLogin,
    this.isSignedIn = false,
    this.authSync,
    this.onEditCollection,
  });

  @override
  State<CollectionDetailScreen> createState() => _CollectionDetailScreenState();
}

class _CollectionDetailScreenState extends State<CollectionDetailScreen> {
  NoteContentFilter _contentFilter = NoteContentFilter.all;
  bool _isReorderMode = false;
  final Set<String> _selectedNoteIds = {};

  bool get _isSignedIn => widget.authSync?.isSignedIn ?? widget.isSignedIn;

  bool get _hasPro =>
      widget.authSync != null
          ? ProAccess.hasPro(
              widget.authSync?.user,
              hasPaidPlan: widget.authSync?.hasPaidPlan ?? false,
              adminForceFree: widget.store.adminForceFree,
            )
          : widget.hasPro;

  void _triggerPro(ProFeature feature) {
    showProFeatureDialog(
      context: context,
      feature: feature,
      onOpenLogin: widget.onOpenLogin,
      onViewPlans: () => showProPlanSheet(
        context: context,
        hasPro: _hasPro,
        store: widget.store,
        user: widget.authSync?.user,
        authSync: widget.authSync,
        onOpenLogin: widget.onOpenLogin,
      ),
      isSignedIn: _isSignedIn,
    );
  }

  void _handleLongPressNote(StickyNote note) {
    if (!_hasPro) {
      _triggerPro(ProFeature.bunchSelect);
      return;
    }
    setState(() {
      _isReorderMode = false;
      if (!_selectedNoteIds.add(note.id)) {
        _selectedNoteIds.remove(note.id);
      }
    });
  }

  void _handleTapNote(StickyNote note) {
    if (_selectedNoteIds.isNotEmpty) {
      setState(() {
        if (!_selectedNoteIds.add(note.id)) {
          _selectedNoteIds.remove(note.id);
        }
      });
      return;
    }
    showNoteEditorSheet(
      context: context,
      store: widget.store,
      existingNote: note,
      hasPro: _hasPro,
      isSignedIn: _isSignedIn,
      onOpenLogin: widget.onOpenLogin,
      authSync: widget.authSync,
    );
  }

  Future<void> _openBunchEdit(Set<String> visibleIds) async {
    final activeIds = _selectedNoteIds.intersection(visibleIds);
    if (activeIds.isEmpty) return;
    final changed = await showBunchEditSheet(
      context: context,
      store: widget.store,
      selectedNoteIds: activeIds,
    );
    if (changed == true && mounted) {
      setState(() => _selectedNoteIds.clear());
    }
  }

  Future<void> _deleteSelectedBunch(Set<String> visibleIds) async {
    final activeIds = _selectedNoteIds.intersection(visibleIds);
    if (activeIds.isEmpty) return;
    final ids = activeIds.toList(growable: false);
    final confirmed = await showDeleteNoteConfirmDialog(
      context: context,
      count: ids.length,
    );
    if (!confirmed || !mounted) return;
    final count = widget.store.batchDeleteNotes(ids);
    setState(() => _selectedNoteIds.clear());
    if (count > 0 && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 5),
            content: Text('Moved $count notes to Trash'),
            action: SnackBarAction(
              label: 'UNDO',
              onPressed: () {
                for (final id in ids) {
                  widget.store.restoreFromTrash(id);
                }
              },
            ),
          ),
        );
    }
  }

  void _handleCollectionPinStatus(
    PinToggleStatus status,
    String colName,
  ) {
    if (!mounted) return;
    switch (status) {
      case PinToggleStatus.pinned:
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text('Pinned to top of $colName')),
          );
        break;
      case PinToggleStatus.unpinned:
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text('Unpinned from $colName')),
          );
        break;
      case PinToggleStatus.proRequired:
        _triggerPro(ProFeature.pinNotes);
        break;
      case PinToggleStatus.limitReached:
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'You can pin up to 5 notes per collection. Unpin one first.',
              ),
            ),
          );
        break;
      case PinToggleStatus.notFound:
        break;
    }
  }

  void _pinSelectedBunch(List<StickyNote> visibleNotes, String colName) {
    if (_selectedNoteIds.isEmpty) return;
    if (!_hasPro) {
      _triggerPro(ProFeature.pinNotes);
      return;
    }
    final selected = visibleNotes
        .where((n) => _selectedNoteIds.contains(n.id) && !n.inVault)
        .toList();
    if (selected.isEmpty) return;
    final allPinned = selected.every((n) => n.pinnedInCollection);
    var changed = 0;
    PinToggleStatus? stopStatus;
    for (final n in selected) {
      if (allPinned) {
        if (n.pinnedInCollection) {
          widget.store.toggleCollectionPin(n.id, hasPro: _hasPro);
          changed++;
        }
      } else if (!n.pinnedInCollection) {
        final st = widget.store.toggleCollectionPin(n.id, hasPro: _hasPro);
        if (st == PinToggleStatus.pinned) {
          changed++;
        } else {
          stopStatus = st;
          break;
        }
      }
    }
    setState(() => _selectedNoteIds.clear());
    if (stopStatus != null) {
      _handleCollectionPinStatus(stopStatus, colName);
    } else if (changed > 0 && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              allPinned
                  ? 'Unpinned $changed note(s) from $colName'
                  : 'Pinned $changed note(s) in $colName',
            ),
          ),
        );
    }
  }

  void _showCollectionNoteActions(StickyNote note, NoteCollection activeCol) {
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);
    final colPinCount = widget.store.pinnedCollectionCount(activeCol.id);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: canvasBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: borderSubtle,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                note.title.isEmpty ? 'Untitled Note' : note.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: inkPrimary,
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                key: const Key('quick_pin_col_tile'),
                leading: Icon(
                  note.pinnedInCollection
                      ? Icons.push_pin_rounded
                      : Icons.push_pin_outlined,
                  color: note.pinnedInCollection ? AppColors.vaultIndigo : null,
                ),
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        note.pinnedInCollection
                            ? 'Unpin from ${activeCol.name}'
                            : 'Pin in Collection ($colPinCount/${NotesStore.maxProCollectionPins})',
                      ),
                    ),
                    if (!_hasPro) ...[
                      const SizedBox(width: 6),
                      const ProBadgePill(compact: true),
                    ],
                  ],
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  final st = widget.store.toggleCollectionPin(
                    note.id,
                    hasPro: _hasPro,
                  );
                  _handleCollectionPinStatus(st, activeCol.name);
                },
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit Note'),
                onTap: () {
                  Navigator.pop(ctx);
                  showNoteEditorSheet(
                    context: context,
                    store: widget.store,
                    existingNote: note,
                    hasPro: _hasPro,
                    isSignedIn: _isSignedIn,
                    onOpenLogin: widget.onOpenLogin,
                    authSync: widget.authSync,
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.checklist_rtl_rounded),
                title: const Text('Select Multiple Notes'),
                onTap: () {
                  Navigator.pop(ctx);
                  _handleLongPressNote(note);
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.delete_outline_rounded,
                  color: AppColors.unimpCoral,
                ),
                title: const Text(
                  'Move to Trash',
                  style: TextStyle(color: AppColors.unimpCoral),
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  final confirmed = await showDeleteNoteConfirmDialog(
                    context: context,
                    noteTitle: note.title,
                    count: 1,
                    inVault: note.inVault,
                  );
                  if (!confirmed || !mounted) return;
                  widget.store.deleteNote(note.id);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showCollectionMenu(NoteCollection activeCol) {
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);
    final canDelete = widget.store.collections.length > 1;
    final palette = AppColors.paletteOf(context, activeCol.colorId);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: canvasBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: borderSubtle,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(activeCol.iconData, size: 20, color: palette.foldColor),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        activeCol.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: inkPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ListTile(
                  leading: const Icon(Icons.style_rounded),
                  title: const Text('Slide Notes in this collection'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openSlideDeck(context, activeCol.id);
                  },
                ),
                if (widget.onEditCollection != null)
                  ListTile(
                    leading: const Icon(Icons.edit_outlined),
                    title: const Text('Rename / Edit icon & color'),
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.onEditCollection!(activeCol);
                    },
                  ),
                ListTile(
                  key: const Key('collection_detail_delete_action'),
                  enabled: canDelete,
                  leading: Icon(
                    Icons.delete_outline_rounded,
                    color: canDelete ? AppColors.unimpCoral : borderSubtle,
                  ),
                  title: Text(
                    'Delete Collection',
                    style: TextStyle(
                      color: canDelete ? AppColors.unimpCoral : borderSubtle,
                    ),
                  ),
                  subtitle: Text(
                    canDelete
                        ? 'Notes will safely move to your first remaining collection'
                        : 'Keep at least 1 collection in your workspace',
                  ),
                  onTap: !canDelete
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          final deleted =
                              widget.store.deleteCollection(activeCol.id);
                          if (deleted && mounted) {
                            Navigator.of(context).pop();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Deleted collection "${activeCol.name}"',
                                ),
                              ),
                            );
                          }
                        },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openSlideDeck(BuildContext context, String collectionId) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SlideNotesScreen(
          store: widget.store,
          initialCollectionId: collectionId,
          authSync: widget.authSync,
          hasPro: _hasPro,
          isSignedIn: _isSignedIn,
          onOpenLogin: widget.onOpenLogin,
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
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);

    final listenable = widget.authSync != null
        ? Listenable.merge([widget.store, widget.authSync!])
        : widget.store;

    return AnimatedBuilder(
      animation: listenable,
      builder: (context, _) {
        final hasPro = _hasPro;
        final isSignedIn = _isSignedIn;
        final activeCol =
            widget.store.collectionById(widget.collection.id) ??
                widget.collection;
        final palette = AppColors.paletteOf(context, activeCol.colorId);
        final allNotes = widget.store.notesForCollection(activeCol.id);
        final pointsCount = allNotes.where((n) => n.hasBullets).length;
        final checklistCount = allNotes.where((n) => n.hasChecklist).length;
        final plainCount = allNotes
            .where((n) => !n.isPointsNote && !n.hasChecklist && !n.hasBullets)
            .length;
        final notes = allNotes
            .where((n) => NotePointParser.matchesContentFilter(n, _contentFilter))
            .toList();

        final visibleIds = notes.map((n) => n.id).toSet();
        final activeSelectedCount = _selectedNoteIds.intersection(visibleIds).length;

        final unreviewedInCol = allNotes
            .where((n) => n.importance == NoteImportance.unreviewed)
            .length;

        return Scaffold(
          backgroundColor: canvasBg,
          floatingActionButton: Stack(
            clipBehavior: Clip.none,
            children: [
              StickyFabButton(
                key: const Key('collection_add_note_fab'),
                tooltip: 'Add note to ${activeCol.name}',
                onPressed: () {
                  if (!hasPro) {
                    _triggerPro(ProFeature.collectionAddNote);
                    return;
                  }
                  showNoteEditorSheet(
                    context: context,
                    store: widget.store,
                    initialCollectionId: activeCol.id,
                    hasPro: hasPro,
                    isSignedIn: isSignedIn,
                    onOpenLogin: widget.onOpenLogin,
                    authSync: widget.authSync,
                  );
                },
              ),
              if (!hasPro)
                const Positioned(
                  top: -6,
                  right: -4,
                  child: ProBadgePill(compact: true),
                ),
            ],
          ),
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 12, 14, 8),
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
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: palette.background,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: palette.foldColor.withOpacity(0.4),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          activeCol.iconData,
                          size: 20,
                          color: palette.foldColor,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              activeCol.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 20,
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
                            horizontal: 12,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: () => _openSlideDeck(context, activeCol.id),
                        icon: const Icon(Icons.style_rounded, size: 16),
                        label: const Text(
                          'Slide',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        key: const Key('collection_detail_menu_btn'),
                        tooltip: 'Collection options',
                        onPressed: () => _showCollectionMenu(activeCol),
                        icon: Icon(Icons.more_vert_rounded, color: inkPrimary),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: NotesFilterAndViewBar(
                    contentFilter: _contentFilter,
                    onContentChanged: (f) => setState(() {
                      _contentFilter = f;
                      _selectedNoteIds.clear();
                    }),
                    allTypesCount: allNotes.length,
                    pointsCount: pointsCount,
                    checklistCount: checklistCount,
                    plainCount: plainCount,
                    viewMode: widget.store.viewMode,
                    onViewModeChanged: (m) => widget.store.setViewMode(m),
                    hasPro: hasPro,
                    onProFeatureRequested: _triggerPro,
                    isReorderMode: _isReorderMode,
                    onToggleReorder: (v) => setState(() {
                      _isReorderMode = v;
                      if (v) _selectedNoteIds.clear();
                    }),
                  ),
                ),
                if (activeSelectedCount > 0)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                    child: Container(
                      key: const Key('collection_bunch_bar'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: softBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: AppColors.impGreen.withOpacity(0.45),
                        ),
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                            onPressed: () =>
                                setState(() => _selectedNoteIds.clear()),
                            icon: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: inkPrimary,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              '$activeSelectedCount selected',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: inkPrimary,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              setState(() {
                                if (activeSelectedCount == notes.length) {
                                  _selectedNoteIds.clear();
                                } else {
                                  _selectedNoteIds.addAll(visibleIds);
                                }
                              });
                            },
                            child: Text(
                              activeSelectedCount == notes.length
                                  ? 'Clear'
                                  : 'Select All',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          IconButton(
                            key: const Key('col_bunch_pin_btn'),
                            tooltip: 'Pin / Unpin in Collection',
                            onPressed: () =>
                                _pinSelectedBunch(notes, activeCol.name),
                            icon: const Icon(
                              Icons.push_pin_rounded,
                              size: 19,
                              color: AppColors.vaultIndigo,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Bunch Edit',
                            onPressed: () => _openBunchEdit(visibleIds),
                            icon: const Icon(
                              Icons.edit_note_rounded,
                              size: 20,
                              color: AppColors.vaultIndigo,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Bunch Delete',
                            onPressed: () => _deleteSelectedBunch(visibleIds),
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 20,
                              color: AppColors.unimpCoral,
                            ),
                          ),
                        ],
                      ),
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
                                if (_contentFilter != NoteContentFilter.all)
                                  const BallActionArtwork(
                                    key: Key('not_found_notes_ball_img'),
                                    assetPath: BallActionAssets.notFoundNotes,
                                    size: 118,
                                    fallbackIcon: Icons.search_off_rounded,
                                    fallbackColor: AppColors.vaultIndigo,
                                  )
                                else
                                  Container(
                                    width: 68,
                                    height: 68,
                                    decoration: BoxDecoration(
                                      color: palette.background,
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color: palette.foldColor.withOpacity(0.4),
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: Icon(
                                      activeCol.iconData,
                                      size: 34,
                                      color: palette.foldColor,
                                    ),
                                  ),
                                const SizedBox(height: 14),
                                Text(
                                  _contentFilter != NoteContentFilter.all
                                      ? 'No matching notes in ${activeCol.name}'
                                      : 'No notes in ${activeCol.name} yet',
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
                                      : hasPro
                                          ? 'Tap the + button below to create a sticky note in this collection.'
                                          : 'Pro members can create notes directly inside a collection.',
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
                            isReorderMode: _isReorderMode,
                            isSelectionMode: activeSelectedCount > 0,
                            hasPro: hasPro,
                            pinByCollection: true,
                            selectedNoteIds: _selectedNoteIds,
                            onTapNote: _handleTapNote,
                            onLongPressNote: _handleLongPressNote,
                            onMenuNote: (note) =>
                                _showCollectionNoteActions(note, activeCol),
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
