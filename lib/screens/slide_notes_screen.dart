import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/note_models.dart';
import '../services/auth_sync_service.dart';
import '../services/pro_access.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';
import '../widgets/ball_action_artwork.dart';
import '../widgets/note_editor_sheet.dart';
import '../widgets/sticky_note_card.dart';

enum DeckScope {
  allInScope,
  smartDueOnly,
  unreviewedOnly,
  unimportantOnly,
}

class SlideNotesScreen extends StatefulWidget {
  final NotesStore store;
  final String? initialCollectionId;
  final DeckScope initialScope;
  final VoidCallback? onViewImpNotes;
  final AuthSyncService? authSync;
  final VoidCallback? onOpenLogin;
  final bool hasPro;
  final bool isSignedIn;

  const SlideNotesScreen({
    super.key,
    required this.store,
    this.initialCollectionId,
    this.initialScope = DeckScope.allInScope,
    this.onViewImpNotes,
    this.authSync,
    this.onOpenLogin,
    this.hasPro = false,
    this.isSignedIn = false,
  });

  @override
  State<SlideNotesScreen> createState() => _SlideNotesScreenState();
}

class _SlideNotesScreenState extends State<SlideNotesScreen>
    with SingleTickerProviderStateMixin {
  String? _selectedCollectionId;
  late DeckScope _scope;

  late List<StickyNote> _deck;
  int _initialTotal = 0;
  int _sessionImpCount = 0;
  int _sessionUnimpCount = 0;
  final List<SwipeRecord> _undoStack = [];
  String? _statusMessage;
  bool _statusIsPositive = true;

  Offset _dragOffset = Offset.zero;
  Offset _animStartOffset = Offset.zero;
  Offset _animEndOffset = Offset.zero;
  bool _isAnimating = false;
  bool? _pendingSwipeRight;

  late final AnimationController _animController;

  @override
  void initState() {
    super.initState();
    _selectedCollectionId = widget.initialCollectionId;
    _scope = widget.initialScope;

    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 270),
    )
      ..addListener(() {
        final t = Curves.easeOutCubic.transform(_animController.value);
        setState(() {
          _dragOffset = Offset.lerp(_animStartOffset, _animEndOffset, t)!;
        });
      })
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _onAnimationFinished();
        }
      });

    _rebuildDeck(resetCounters: true);
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  void _rebuildDeck({bool resetCounters = true}) {
    final List<StickyNote> notes;
    if (_scope == DeckScope.smartDueOnly) {
      notes = widget.store.smartDueDeckNotes(
        collectionId: _selectedCollectionId,
      );
    } else {
      notes = widget.store.deckNotes(
        collectionId: _selectedCollectionId,
        unreviewedOnly: _scope == DeckScope.unreviewedOnly,
        unimportantOnly: _scope == DeckScope.unimportantOnly,
      );
    }
    setState(() {
      _deck = List<StickyNote>.from(notes);
      if (resetCounters) {
        _initialTotal = _deck.length;
        _sessionImpCount = 0;
        _sessionUnimpCount = 0;
        _undoStack.clear();
        _statusMessage = null;
      }
      _dragOffset = Offset.zero;
      _isAnimating = false;
      _pendingSwipeRight = null;
    });
  }

  String get _headerTitle {
    if (_scope == DeckScope.smartDueOnly) {
      return _selectedCollectionId == null
          ? 'Smart Queue'
          : '${widget.store.collectionName(_selectedCollectionId!)} · Smart';
    }
    if (_scope == DeckScope.unimportantOnly) {
      return _selectedCollectionId == null
          ? 'Unimportant'
          : '${widget.store.collectionName(_selectedCollectionId!)} · Later';
    }
    if (_selectedCollectionId != null) {
      return widget.store.collectionName(_selectedCollectionId!);
    }
    if (_scope == DeckScope.unreviewedOnly) {
      return 'Unreviewed';
    }
    return 'All Notes';
  }

  String get _counterText {
    if (_deck.isEmpty) {
      return _initialTotal == 0 ? '0/0' : '$_initialTotal/$_initialTotal';
    }
    final completed = (_initialTotal - _deck.length).clamp(0, _initialTotal);
    final current = math.min(completed + 1, _initialTotal);
    return '$current/$_initialTotal';
  }

  void _onPanStart(DragStartDetails details) {
    if (_isAnimating || _deck.isEmpty) return;
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_isAnimating || _deck.isEmpty) return;
    setState(() {
      _dragOffset += details.delta;
    });
  }

  void _onPanEnd(DragEndDetails details) {
    if (_isAnimating || _deck.isEmpty) return;
    final velocityX = details.velocity.pixelsPerSecond.dx;
    final width = MediaQuery.of(context).size.width;
    final threshold = math.min(115.0, width * 0.28);

    if (_dragOffset.dx > threshold || velocityX > 650) {
      _launchSwipe(isRight: true);
    } else if (_dragOffset.dx < -threshold || velocityX < -650) {
      _launchSwipe(isRight: false);
    } else {
      _snapBack();
    }
  }

  void _snapBack() {
    _isAnimating = true;
    _pendingSwipeRight = null;
    _animStartOffset = _dragOffset;
    _animEndOffset = Offset.zero;
    _animController.duration = const Duration(milliseconds: 220);
    _animController.forward(from: 0);
  }

  void _launchSwipe({required bool isRight}) {
    if (_isAnimating || _deck.isEmpty) return;
    final screenWidth = MediaQuery.of(context).size.width;
    _isAnimating = true;
    _pendingSwipeRight = isRight;
    _animStartOffset = _dragOffset;
    _animEndOffset = Offset(
      isRight ? screenWidth * 1.35 : -screenWidth * 1.35,
      _dragOffset.dy + 45,
    );
    _animController.duration = const Duration(milliseconds: 260);
    _animController.forward(from: 0);
  }

  void _onAnimationFinished() {
    final swipeRight = _pendingSwipeRight;
    if (swipeRight == null || _deck.isEmpty) {
      setState(() {
        _dragOffset = Offset.zero;
        _isAnimating = false;
        _pendingSwipeRight = null;
      });
      return;
    }

    final swipedCard = _deck.first;
    final targetImportance = swipeRight
        ? NoteImportance.important
        : NoteImportance.unimportant;

    if (swipeRight) {
      HapticFeedback.mediumImpact();
    } else {
      HapticFeedback.lightImpact();
    }

    final record = widget.store.classifyNote(swipedCard.id, targetImportance);

    setState(() {
      _deck.removeAt(0);
      if (record != null) _undoStack.add(record);
      if (swipeRight) {
        _sessionImpCount++;
        final newLvl = record?.newImpLevel ?? 1;
        if (swipedCard.importance == NoteImportance.important) {
          final nextDays = newLvl == 2 ? 3 : 7;
          _statusMessage = 'Leveled Up! IMP $newLvl× (${nextDays}d review) ★';
        } else if (swipedCard.importance == NoteImportance.unimportant) {
          _statusMessage = 'Promoted to IMP 1× ★';
        } else {
          _statusMessage = 'Saved to IMP 1× ★';
        }
        _statusIsPositive = true;
      } else {
        _sessionUnimpCount++;
        _statusMessage = 'Moved to Later (resurfaces in 3d)';
        _statusIsPositive = false;
      }
      _dragOffset = Offset.zero;
      _isAnimating = false;
      _pendingSwipeRight = null;
    });
  }

  void _undoLastSwipe() {
    if (_isAnimating || _undoStack.isEmpty) return;
    final last = _undoStack.removeLast();
    widget.store.restoreSwipe(last);
    final restored = widget.store.allNotesRaw
        .where((n) => n.id == last.noteId)
        .toList();
    if (restored.isEmpty) return;

    HapticFeedback.selectionClick();
    setState(() {
      _deck.insert(0, restored.first);
      if (last.newImportance == NoteImportance.important &&
          _sessionImpCount > 0) {
        _sessionImpCount--;
      } else if (last.newImportance == NoteImportance.unimportant &&
          _sessionUnimpCount > 0) {
        _sessionUnimpCount--;
      }
      _statusMessage = 'Restored "${restored.first.title}"';
      _statusIsPositive = true;
    });
  }

  void _shuffleDeck() {
    if (_deck.length < 2) return;
    setState(() {
      _deck.shuffle();
      _statusMessage = 'Deck shuffled';
      _statusIsPositive = true;
    });
  }

  bool get _isSignedIn => widget.authSync?.isSignedIn ?? widget.isSignedIn;

  bool get _hasPro =>
      widget.authSync != null
          ? ProAccess.hasPro(
              widget.authSync?.user,
              hasPaidPlan: widget.authSync?.hasPaidPlan ?? false,
              adminForceFree: widget.store.adminForceFree,
            )
          : widget.hasPro;

  Future<void> _openTopCardEditor() async {
    if (_deck.isEmpty) return;
    final current = _deck.first;
    await showNoteEditorSheet(
      context: context,
      store: widget.store,
      existingNote: current,
      hasPro: _hasPro,
      isSignedIn: _isSignedIn,
      onOpenLogin: widget.onOpenLogin,
      authSync: widget.authSync,
    );
    if (!mounted) return;
    final updatedMatches =
        widget.store.allNotesRaw.where((n) => n.id == current.id).toList();
    setState(() {
      if (updatedMatches.isEmpty || updatedMatches.first.inVault) {
        _deck.removeAt(0);
        if (_initialTotal > 0) _initialTotal--;
      } else {
        _deck[0] = updatedMatches.first;
      }
    });
  }

  Future<void> _createNoteInScope() async {
    final result = await showNoteEditorSheet(
      context: context,
      store: widget.store,
      initialCollectionId:
          _selectedCollectionId ?? widget.store.defaultCollectionId,
      hasPro: _hasPro,
      isSignedIn: _isSignedIn,
      onOpenLogin: widget.onOpenLogin,
      authSync: widget.authSync,
    );
    final created = result?.note;
    if (result?.action == NoteEditorAction.saved &&
        created != null &&
        !created.inVault &&
        mounted) {
      setState(() {
        _deck.insert(0, created);
        _initialTotal++;
        _statusMessage = 'Added to deck';
        _statusIsPositive = true;
      });
    }
  }

  void _showCategoryPicker() {
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    showModalBottomSheet(
      context: context,
      backgroundColor: canvasBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: borderSubtle,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Choose Category to Slide',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: inkPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Swipe right -> IMP Notes • Swipe left -> Unimportant',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: inkMuted,
                  ),
                ),
                const SizedBox(height: 14),
                _CategoryPickerTile(
                  icon: Icons.layers_outlined,
                  title: 'All Notes (Smart Order)',
                  subtitle: '${widget.store.totalPublicCount} notes',
                  selected: _selectedCollectionId == null &&
                      _scope == DeckScope.allInScope,
                  onTap: () {
                    Navigator.pop(ctx);
                    _selectedCollectionId = null;
                    _scope = DeckScope.allInScope;
                    _rebuildDeck();
                  },
                ),
                _CategoryPickerTile(
                  icon: Icons.schedule_rounded,
                  title: 'Smart Resurface Queue',
                  subtitle:
                      '${widget.store.smartDueDeckNotes().length} due for review / level-up',
                  selected: _selectedCollectionId == null &&
                      _scope == DeckScope.smartDueOnly,
                  onTap: () {
                    Navigator.pop(ctx);
                    _selectedCollectionId = null;
                    _scope = DeckScope.smartDueOnly;
                    _rebuildDeck();
                  },
                ),
                _CategoryPickerTile(
                  icon: Icons.auto_awesome_outlined,
                  title: 'Unreviewed Only',
                  subtitle: '${widget.store.unreviewedCount} waiting to slide',
                  selected: _selectedCollectionId == null &&
                      _scope == DeckScope.unreviewedOnly,
                  onTap: () {
                    Navigator.pop(ctx);
                    _selectedCollectionId = null;
                    _scope = DeckScope.unreviewedOnly;
                    _rebuildDeck();
                  },
                ),
                _CategoryPickerTile(
                  icon: Icons.move_to_inbox_outlined,
                  title: 'Review Unimportant',
                  subtitle: '${widget.store.unimportantCount} marked later',
                  selected: _selectedCollectionId == null &&
                      _scope == DeckScope.unimportantOnly,
                  onTap: () {
                    Navigator.pop(ctx);
                    _selectedCollectionId = null;
                    _scope = DeckScope.unimportantOnly;
                    _rebuildDeck();
                  },
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Divider(
                    height: 1,
                    color: AppColors.borderSubtleOf(context),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: widget.store.collections.map((col) {
                        final count =
                            widget.store.notesForCollection(col.id).length;
                        return _CategoryPickerTile(
                          icon: col.iconData,
                          title: col.name,
                          subtitle: '$count notes',
                          selected: _selectedCollectionId == col.id &&
                              _scope != DeckScope.unimportantOnly,
                          onTap: () {
                            Navigator.pop(ctx);
                            _selectedCollectionId = col.id;
                            _scope = DeckScope.allInScope;
                            _rebuildDeck();
                          },
                        );
                      }).toList(),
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

  void _showDeckMenu() {
    final canvasBg = AppColors.canvasOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);
    showModalBottomSheet(
      context: context,
      backgroundColor: canvasBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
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
                ListTile(
                  leading: const Icon(Icons.undo_rounded),
                  title: const Text('Undo last swipe'),
                  enabled: _undoStack.isNotEmpty,
                  onTap: () {
                    Navigator.pop(ctx);
                    _undoLastSwipe();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.shuffle_rounded),
                  title: const Text('Shuffle remaining cards'),
                  enabled: _deck.length >= 2,
                  onTap: () {
                    Navigator.pop(ctx);
                    _shuffleDeck();
                  },
                ),
                ListTile(
                  leading: Icon(
                    _scope == DeckScope.unreviewedOnly
                        ? Icons.layers_rounded
                        : Icons.filter_list_rounded,
                  ),
                  title: Text(
                    _scope == DeckScope.unreviewedOnly
                        ? 'Show all cards in category'
                        : 'Show unreviewed cards only',
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _scope = _scope == DeckScope.unreviewedOnly
                        ? DeckScope.allInScope
                        : DeckScope.unreviewedOnly;
                    _rebuildDeck();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.refresh_rounded),
                  title: const Text('Restart deck'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _rebuildDeck();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.add_circle_outline_rounded),
                  title: const Text('Add new note to deck'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _createNoteInScope();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final dragProgress = (_dragOffset.dx / 120.0).clamp(-1.0, 1.0);
    final absProgress = dragProgress.abs();
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);

    return Scaffold(
      backgroundColor: canvasBg,
      body: SafeArea(
        child: Column(
          children: [
            // Top Bar (matching Left Screen in screenshot)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                children: [
                  IconButton(
                    key: const Key('slide_close_btn'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 26,
                      color: inkPrimary,
                    ),
                    tooltip: 'Close Slide Notes',
                  ),
                  Expanded(
                    child: GestureDetector(
                      onTap: _showCategoryPicker,
                      behavior: HitTestBehavior.opaque,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  _headerTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.3,
                                    color: inkPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 19,
                                color: inkSecondary,
                              ),
                            ],
                          ),
                          const SizedBox(height: 1),
                          Text(
                            _counterText,
                            key: const Key('slide_counter_text'),
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: _showDeckMenu,
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      size: 24,
                      color: inkPrimary,
                    ),
                    tooltip: 'Deck options',
                  ),
                ],
              ),
            ),

            // Center Stacked Tinder Card Area
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 26),
                  child: _deck.isEmpty
                      ? _buildEmptyOrCompletedCard()
                      : _buildCardStack(screenWidth, dragProgress, absProgress),
                ),
              ),
            ),

            // Bottom Action Controls (Undo, ✕ Unimportant, ✓ IMP, Edit)
            if (_deck.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _MiniRoundButton(
                      key: const Key('slide_undo_btn'),
                      icon: Icons.undo_rounded,
                      enabled: _undoStack.isNotEmpty && !_isAnimating,
                      tooltip: 'Undo',
                      onTap: _undoLastSwipe,
                    ),
                    const SizedBox(width: 16),
                    _SwipeActionCircle(
                      buttonKey: const Key('slide_left_btn'),
                      icon: Icons.close_rounded,
                      iconColor: dragProgress < -0.15
                          ? AppColors.unimpCoral
                          : inkPrimary,
                      highlightColor: AppColors.unimpCoral,
                      highlightIntensity:
                          dragProgress < 0 ? (-dragProgress) : 0.0,
                      onTap: () => _launchSwipe(isRight: false),
                    ),
                    const SizedBox(width: 22),
                    _SwipeActionCircle(
                      buttonKey: const Key('slide_right_btn'),
                      icon: Icons.check_rounded,
                      iconColor: dragProgress > 0.15
                          ? AppColors.impGreen
                          : inkPrimary,
                      highlightColor: AppColors.impGreen,
                      highlightIntensity:
                          dragProgress > 0 ? dragProgress : 0.0,
                      onTap: () => _launchSwipe(isRight: true),
                    ),
                    const SizedBox(width: 16),
                    _MiniRoundButton(
                      icon: Icons.edit_outlined,
                      enabled: !_isAnimating,
                      tooltip: 'Edit note',
                      onTap: _openTopCardEditor,
                    ),
                  ],
                ),
              ),

            // Subtle Footer Caption
            Padding(
              padding: const EdgeInsets.only(bottom: 18, left: 24, right: 24),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Text(
                  _statusMessage ??
                      'Swipe right for IMP  •  Swipe left for Unimportant',
                  key: ValueKey(_statusMessage ?? 'default_hint'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: _statusMessage == null
                        ? inkMuted
                        : (_statusIsPositive ? AppColors.impGreen : inkSecondary),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCardStack(
    double screenWidth,
    double dragProgress,
    double absProgress,
  ) {
    final visibleCount = math.min(3, _deck.length);
    final stackWidgets = <Widget>[];

    // Draw back cards first, front card last
    for (var i = visibleCount - 1; i >= 0; i--) {
      final note = _deck[i];
      if (i == 0) {
        final angle = (_dragOffset.dx / screenWidth) * 0.24;
        stackWidgets.add(
          GestureDetector(
            key: ValueKey('deck_top_${note.id}'),
            onPanStart: _onPanStart,
            onPanUpdate: _onPanUpdate,
            onPanEnd: _onPanEnd,
            onTap: _openTopCardEditor,
            child: Transform.translate(
              offset: _dragOffset,
              child: Transform.rotate(
                angle: angle,
                alignment: Alignment.bottomCenter,
                child: _DeckStickyCard(
                  note: note,
                  collectionName:
                      widget.store.collectionName(note.collectionId),
                  dragProgress: dragProgress,
                  isFront: true,
                ),
              ),
            ),
          ),
        );
      } else {
        // Interpolate back card #1 smoothly as front card drags out
        final factor = i == 1 ? (1.0 - absProgress) : 1.0;
        final baseScale = i == 1 ? 0.955 : 0.91;
        final scale = baseScale + (1.0 - baseScale) * (1.0 - factor) * 0.7;
        final dx = (i == 1 ? -10.0 : 11.0) * factor;
        final dy = (i == 1 ? 8.0 : 15.0) * factor;
        final tilt = (i == 1 ? -0.032 : 0.026) * factor;

        stackWidgets.add(
          IgnorePointer(
            key: ValueKey('deck_back_${note.id}_$i'),
            child: Transform.translate(
              offset: Offset(dx, dy),
              child: Transform.rotate(
                angle: tilt,
                child: Transform.scale(
                  scale: scale,
                  child: _DeckStickyCard(
                    note: note,
                    collectionName:
                        widget.store.collectionName(note.collectionId),
                    dragProgress: 0,
                    isFront: false,
                  ),
                ),
              ),
            ),
          ),
        );
      }
    }

    return SizedBox(
      width: double.infinity,
      height: 360,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: stackWidgets,
      ),
    );
  }

  Widget _buildEmptyOrCompletedCard() {
    final didSwipeAny = (_sessionImpCount + _sessionUnimpCount) > 0;
    final palette = AppColors.paletteOf(context, 'cloud');
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final canvasBg = AppColors.canvasOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    return SizedBox(
      width: double.infinity,
      height: 355,
      child: CustomPaint(
        painter: StickyNotePainter(
          backgroundColor: palette.background,
          foldColor: palette.foldColor,
          cornerRadius: 22,
          foldSize: 34,
          drawShadow: true,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 18),
          child: Center(
            child: SingleChildScrollView(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (didSwipeAny)
                    const BallActionArtwork(
                      key: Key('checklist_done_ball_img'),
                      assetPath: BallActionAssets.checklistDone,
                      size: 108,
                      fallbackIcon: Icons.done_all_rounded,
                      fallbackColor: AppColors.impGreen,
                    )
                  else
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: inkPrimary,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Icon(
                        Icons.layers_clear_outlined,
                        color: canvasBg,
                        size: 26,
                      ),
                    ),
                  const SizedBox(height: 10),
                  Text(
                    didSwipeAny ? 'All caught up!' : 'No cards in this deck',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                      color: palette.textColor,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    didSwipeAny
                        ? '$_sessionImpCount moved to IMP Notes  •  $_sessionUnimpCount unimportant'
                        : 'Switch category or add a new sticky note to start sliding.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      color: palette.mutedColor,
                    ),
                  ),
                  const SizedBox(height: 16),
              if (didSwipeAny && widget.onViewImpNotes != null)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: inkPrimary,
                      foregroundColor: canvasBg,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onViewImpNotes!();
                    },
                    child: const Text(
                      'View IMP Notes',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: palette.textColor,
                        side: BorderSide(color: borderSubtle),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: () {
                        _scope = DeckScope.allInScope;
                        _rebuildDeck();
                      },
                      child: const Text('Slide Again'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: palette.textColor,
                        side: BorderSide(color: borderSubtle),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: _showCategoryPicker,
                      child: const Text('Category'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
    ),
    );
  }
}

class _DeckStickyCard extends StatelessWidget {
  final StickyNote note;
  final String collectionName;
  final double dragProgress;
  final bool isFront;

  const _DeckStickyCard({
    required this.note,
    required this.collectionName,
    required this.dragProgress,
    required this.isFront,
  });

  @override
  Widget build(BuildContext context) {
    final palette = resolveNoteCardPalette(context, note);
    final impLevel = note.effectiveImpLevel;
    final isDue = NotesStore.isNoteDueForSlide(note);
    final rightAmount = dragProgress > 0 ? dragProgress.clamp(0.0, 1.0) : 0.0;
    final leftAmount = dragProgress < 0 ? (-dragProgress).clamp(0.0, 1.0) : 0.0;

    Color? borderColor;
    if (rightAmount > 0.12) {
      borderColor = AppColors.impGreen.withOpacity(0.55 * rightAmount);
    } else if (leftAmount > 0.12) {
      borderColor = AppColors.unimpCoral.withOpacity(0.55 * leftAmount);
    } else if (impLevel > 0) {
      borderColor = palette.foldColor.withOpacity(impLevel >= 2 ? 0.65 : 0.42);
    }

    return SizedBox(
      width: double.infinity,
      height: 335,
      child: CustomPaint(
        painter: StickyNotePainter(
          backgroundColor: palette.background,
          foldColor: palette.foldColor,
          cornerRadius: 22,
          foldSize: 36,
          drawShadow: true,
          borderColor: borderColor,
          borderWidth: 2.2,
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(26, 24, 26, 30),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.055),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          collectionName,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: palette.mutedColor,
                          ),
                        ),
                      ),
                      const Spacer(),
                      if (note.importance == NoteImportance.important)
                        Container(
                          key: Key('imp_level_badge_${note.id}'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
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
                                size: 13,
                                color: palette.textColor,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                'IMP $impLevel×${isDue ? ' · Due' : ''}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: palette.textColor,
                                ),
                              ),
                            ],
                          ),
                        )
                      else if (note.importance == NoteImportance.unimportant)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withOpacity(0.06),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            isDue ? 'Revisit Later' : 'Later',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: palette.mutedColor,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    note.title.isEmpty ? 'Untitled note' : note.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                      letterSpacing: -0.4,
                      color: palette.textColor,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: SingleChildScrollView(
                      physics: isFront
                          ? const BouncingScrollPhysics()
                          : const NeverScrollableScrollPhysics(),
                      child: Text(
                        note.content,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w400,
                          height: 1.46,
                          color: palette.mutedColor,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Tap card to edit',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: palette.mutedColor.withOpacity(0.65),
                    ),
                  ),
                ],
              ),
            ),

            // Dynamic RIGHT swipe stamp -> IMPORTANT
            if (rightAmount > 0.08)
              Positioned(
                top: 22,
                left: 22,
                child: Opacity(
                  opacity: rightAmount,
                  child: Transform.rotate(
                    angle: -0.20,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.92),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppColors.impGreen,
                          width: 2.2,
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.star_rounded,
                            size: 18,
                            color: AppColors.impGreen,
                          ),
                          SizedBox(width: 4),
                          Text(
                            'IMPORTANT',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                              color: AppColors.impGreen,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // Dynamic LEFT swipe stamp -> UNIMPORTANT
            if (leftAmount > 0.08)
              Positioned(
                top: 22,
                right: 22,
                child: Opacity(
                  opacity: leftAmount,
                  child: Transform.rotate(
                    angle: 0.20,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.92),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppColors.unimpCoral,
                          width: 2.2,
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: AppColors.unimpCoral,
                          ),
                          SizedBox(width: 4),
                          Text(
                            'UNIMPORTANT',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.7,
                              color: AppColors.unimpCoral,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SwipeActionCircle extends StatelessWidget {
  final Key? buttonKey;
  final IconData icon;
  final Color iconColor;
  final Color highlightColor;
  final double highlightIntensity;
  final VoidCallback onTap;

  const _SwipeActionCircle({
    this.buttonKey,
    required this.icon,
    required this.iconColor,
    required this.highlightColor,
    required this.highlightIntensity,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bgColor = Color.lerp(
      AppColors.surfaceSoftOf(context),
      highlightColor.withOpacity(0.20),
      highlightIntensity,
    )!;
    final scale = 1.0 + (highlightIntensity * 0.08);

    return Transform.scale(
      scale: scale,
      child: Material(
        color: bgColor,
        shape: const CircleBorder(),
        child: InkWell(
          key: buttonKey,
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 64,
            height: 64,
            child: Icon(
              icon,
              size: 27,
              color: iconColor,
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniRoundButton extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final String tooltip;
  final VoidCallback onTap;

  const _MiniRoundButton({
    super.key,
    required this.icon,
    required this.enabled,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);
    final softBg = AppColors.surfaceSoftOf(context);

    return Tooltip(
      message: tooltip,
      child: Material(
        color: softBg,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: enabled ? onTap : null,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Icon(
              icon,
              size: 19,
              color: enabled ? inkPrimary : inkMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryPickerTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  const _CategoryPickerTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final softBg = AppColors.surfaceSoftOf(context);
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      tileColor: selected ? softBg : Colors.transparent,
      leading: Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? canvasBg : softBg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, size: 20, color: inkPrimary),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
          color: inkPrimary,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(fontSize: 12, color: inkMuted),
      ),
      trailing: selected
          ? Icon(Icons.check_circle_rounded, color: inkPrimary)
          : Icon(Icons.chevron_right_rounded, color: inkMuted),
      onTap: onTap,
    );
  }
}
