import 'package:flutter/material.dart';
import '../models/note_models.dart';
import '../screens/full_page_note_screen.dart';
import '../services/auth_sync_service.dart';
import '../services/lock_screen_service.dart';
import '../services/pro_access.dart';
import '../services/security_bridge.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';
import 'checklist_items_editor.dart';
import 'delete_confirm_dialog.dart';
import 'pro_plan_sheet.dart';
import 'sticky_note_card.dart';
import 'vault_pin_dialog.dart';

Future<NoteEditorResult?> showNoteEditorSheet({
  required BuildContext context,
  required NotesStore store,
  StickyNote? existingNote,
  String? initialCollectionId,
  bool initialInVault = false,
  NoteImportance initialImportance = NoteImportance.unreviewed,
  bool hasPro = false,
  bool isSignedIn = false,
  VoidCallback? onOpenLogin,
  AuthSyncService? authSync,
}) async {
  final res = await showModalBottomSheet<NoteEditorResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _NoteEditorSheet(
      store: store,
      existingNote: existingNote,
      initialCollectionId: initialCollectionId,
      initialInVault: initialInVault,
      initialImportance: initialImportance,
      hasPro: hasPro,
      isSignedIn: isSignedIn,
      onOpenLogin: onOpenLogin,
      authSync: authSync,
    ),
  );

  // P1-3: Offer Undo SnackBar whenever a public note is moved to Trash
  if (res != null &&
      res.action == NoteEditorAction.deleted &&
      res.note != null &&
      !res.note!.inVault &&
      context.mounted) {
    final deletedId = res.note!.id;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          content: const Text('Note moved to Trash'),
          action: SnackBarAction(
            label: 'UNDO',
            onPressed: () => store.restoreFromTrash(deletedId),
          ),
        ),
      );
  }
  return res;
}

class _NoteEditorSheet extends StatefulWidget {
  final NotesStore store;
  final StickyNote? existingNote;
  final String? initialCollectionId;
  final bool initialInVault;
  final NoteImportance initialImportance;
  final bool hasPro;
  final bool isSignedIn;
  final VoidCallback? onOpenLogin;
  final AuthSyncService? authSync;

  const _NoteEditorSheet({
    required this.store,
    this.existingNote,
    this.initialCollectionId,
    required this.initialInVault,
    required this.initialImportance,
    this.hasPro = false,
    this.isSignedIn = false,
    this.onOpenLogin,
    this.authSync,
  });

  @override
  State<_NoteEditorSheet> createState() => _NoteEditorSheetState();
}

class _NoteEditorSheetState extends State<_NoteEditorSheet> {
  late final TextEditingController _titleController;
  late final TextEditingController _contentController;
  late String _colorId;
  late String _collectionId;
  late NoteImportance _importance;
  late bool _inVault;
  late bool _isChecklistMode;
  late bool _pinnedToLockScreen;
  late final String _initialTitle;
  late final String _initialContent;
  late final String _initialColorId;
  late final String _initialCollectionId;
  late final NoteImportance _initialImportance;
  late final bool _initialInVault;
  late final bool _initialPinnedToLockScreen;
  bool _autoFocusChecklist = false;
  bool _hasChecklistInPlain = false;
  bool _allowPop = false;
  bool _heldSecure = false;
  String _prevContent = '';

  bool get _isEditing => widget.existingNote != null;

  bool get _hasUnsavedChanges {
    return _titleController.text != _initialTitle ||
        _contentController.text != _initialContent ||
        _colorId != _initialColorId ||
        _collectionId != _initialCollectionId ||
        _importance != _initialImportance ||
        _inVault != _initialInVault ||
        _pinnedToLockScreen != _initialPinnedToLockScreen;
  }

  void _syncVaultScreenHold() {
    if (_inVault && !_heldSecure) {
      _heldSecure = true;
      SecurityBridge().pushSecureScreen();
    } else if (!_inVault && _heldSecure) {
      _heldSecure = false;
      SecurityBridge().popSecureScreen();
    }
  }

  @override
  void initState() {
    super.initState();
    final n = widget.existingNote;
    _initialTitle = n?.title ?? '';
    _initialContent = n?.content ?? '';
    _initialColorId = n?.colorId ?? 'butter';
    _initialCollectionId = widget.store.ensureValidCollection(
      n?.collectionId ??
          widget.initialCollectionId ??
          widget.store.defaultCollectionId,
    );
    _initialImportance = n?.importance ?? widget.initialImportance;
    _initialInVault = n?.inVault ?? widget.initialInVault;
    _initialPinnedToLockScreen = !_initialInVault && (n?.pinnedToLockScreen ?? false);

    _titleController = TextEditingController(text: _initialTitle);
    _contentController = TextEditingController(text: _initialContent);
    _prevContent = _initialContent;
    _colorId = _initialColorId;
    _collectionId = _initialCollectionId;
    _importance = _initialImportance;
    _inVault = _initialInVault;
    _isChecklistMode = NotePointParser.hasChecklistContent(_prevContent);
    _hasChecklistInPlain = _isChecklistMode;
    _pinnedToLockScreen = _initialPinnedToLockScreen;
    _contentController.addListener(_onContentChanged);
    _syncVaultScreenHold();
  }

  @override
  void dispose() {
    _contentController.removeListener(_onContentChanged);
    _titleController.dispose();
    _contentController.dispose();
    if (_heldSecure) {
      _heldSecure = false;
      SecurityBridge().popSecureScreen();
    }
    super.dispose();
  }

  void _onContentChanged() {
    if (_isChecklistMode) {
      _prevContent = _contentController.text;
      return;
    }
    final next = _contentController.text;
    final hasChk = NotePointParser.hasChecklistContent(next);
    if (hasChk != _hasChecklistInPlain) {
      _hasChecklistInPlain = hasChk;
      if (mounted) setState(() {});
    }
    if (next.length == _prevContent.length + 1) {
      final cursor = _contentController.selection.baseOffset;
      if (cursor > 0 && cursor <= next.length && next[cursor - 1] == '\n') {
        final beforeNewline = next.substring(0, cursor - 1);
        final lastNl = beforeNewline.lastIndexOf('\n');
        final prevLine = beforeNewline.substring(lastNl + 1);
        String? nextPrefix;
        if (RegExp(r'^\[[ xX]\]\s+(.+)$').hasMatch(prevLine.trim())) {
          nextPrefix = '[ ] ';
        } else if (RegExp(r'^[-*•]\s+(.+)$').hasMatch(prevLine.trim())) {
          nextPrefix = '• ';
        }
        if (nextPrefix != null) {
          final updated =
              '${next.substring(0, cursor)}$nextPrefix${next.substring(cursor)}';
          _prevContent = updated;
          _contentController.value = TextEditingValue(
            text: updated,
            selection: TextSelection.collapsed(
              offset: cursor + nextPrefix.length,
            ),
          );
          return;
        }
      }
    }
    _prevContent = next;
  }

  void _insertBulletPrefix(String prefix) {
    if (_isChecklistMode) {
      setState(() => _isChecklistMode = false);
    }
    final text = _contentController.text;
    final sel = _contentController.selection;
    final cursor = sel.isValid ? sel.baseOffset : text.length;
    final safeCursor = cursor.clamp(0, text.length);
    final before = text.substring(0, safeCursor);
    final after = text.substring(safeCursor);
    final needsNewline = before.isNotEmpty && !before.endsWith('\n');
    final inserted = '${needsNewline ? '\n' : ''}$prefix';
    final next = '$before$inserted$after';
    _prevContent = next;
    _contentController.value = TextEditingValue(
      text: next,
      selection:
          TextSelection.collapsed(offset: before.length + inserted.length),
    );
  }

  void _toggleChecklistMode() {
    if (_isChecklistMode) {
      final plain =
          ChecklistItemsEditor.convertBackToPlainText(_contentController.text);
      _prevContent = plain;
      _contentController.value = TextEditingValue(
        text: plain,
        selection: TextSelection.collapsed(offset: plain.length),
      );
      setState(() {
        _isChecklistMode = false;
        _autoFocusChecklist = false;
      });
    } else {
      final normalized =
          ChecklistItemsEditor.normalizeAsChecklist(_contentController.text);
      _prevContent = normalized;
      _contentController.value = TextEditingValue(
        text: normalized,
        selection: TextSelection.collapsed(offset: normalized.length),
      );
      setState(() {
        _isChecklistMode = true;
        _autoFocusChecklist = true;
      });
    }
  }

  Future<void> _expandToFullPage() async {
    final navigator = Navigator.of(context);
    final result = await navigator.push<NoteEditorResult>(
      MaterialPageRoute(
        builder: (_) => FullPageNoteScreen(
          store: widget.store,
          existingNote: widget.existingNote,
          initialTitle: _titleController.text,
          initialContent: _contentController.text,
          initialColorId: _colorId,
          initialCollectionId: _collectionId,
          initialImportance: _importance,
          initialInVault: _inVault,
          hasPro: widget.hasPro,
          isSignedIn: widget.isSignedIn,
          onOpenLogin: widget.onOpenLogin,
          authSync: widget.authSync,
          initialPinnedToLockScreen: _pinnedToLockScreen,
        ),
      ),
    );
    if (!mounted) return;
    // P1-5: Close bottom sheet both on Save and Delete from full-page editor!
    if (result != null && result.action != NoteEditorAction.cancelled) {
      _allowPop = true;
      navigator.pop(result);
    }
  }

  Future<bool> _handleWillPop() async {
    if (_allowPop || !_hasUnsavedChanges) return true;
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: canvasBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Unsaved Changes',
          style: TextStyle(fontWeight: FontWeight.w700, color: inkPrimary),
        ),
        content: const Text('Save your changes before closing this note?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'discard'),
            child: const Text(
              'Discard',
              style: TextStyle(color: AppColors.unimpCoral),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'stay'),
            child: const Text('Keep Editing'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: inkPrimary,
              foregroundColor: canvasBg,
            ),
            onPressed: () => Navigator.pop(ctx, 'save'),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (choice == 'save') {
      await _saveAndClose();
      return false;
    }
    return choice == 'discard';
  }

  Future<void> _handleVaultToggle(bool value) async {
    if (value) {
      final unlocked = await ensureVaultUnlockedWithPrompt(
        context: context,
        store: widget.store,
      );
      if (!mounted || !unlocked) return;
    }
    setState(() {
      _inVault = value;
      if (value) _pinnedToLockScreen = false;
    });
    _syncVaultScreenHold();
  }

  Future<void> _toggleLockScreenPin(bool value) async {
    if (!widget.hasPro) {
      await showProFeatureDialog(
        context: context,
        feature: ProFeature.lockScreenChecklist,
        isSignedIn: widget.isSignedIn,
        onOpenLogin: widget.onOpenLogin,
        onViewPlans: () => showProPlanSheet(
          context: context,
          hasPro: widget.hasPro,
          store: widget.store,
          user: widget.authSync?.user,
          authSync: widget.authSync,
          onOpenLogin: widget.onOpenLogin,
        ),
      );
      return;
    }
    setState(() => _pinnedToLockScreen = value);
    if (value) {
      await LockScreenService.requestNotificationPermission();
    }
  }

  Future<void> _saveAndClose() async {
    final title = _titleController.text.trim();
    var content = _contentController.text.trim();
    if (_isChecklistMode) {
      content = content
          .split('\n')
          .where((l) => l.trim() != '[ ]' && l.trim() != '[x]')
          .join('\n')
          .trim();
    }
    if (title.isEmpty && content.isEmpty) {
      _allowPop = true;
      Navigator.of(context).pop(
        const NoteEditorResult(action: NoteEditorAction.cancelled),
      );
      return;
    }

    if (_inVault && !widget.store.isVaultUnlocked) {
      final unlocked = await ensureVaultUnlockedWithPrompt(
        context: context,
        store: widget.store,
      );
      if (!mounted || !unlocked) return;
    }

    final allowLockPin = widget.hasPro &&
        !_inVault &&
        _pinnedToLockScreen &&
        NotePointParser.hasChecklistContent(content);

    if (_isEditing) {
      final updated = widget.existingNote!.copyWith(
        title: title.isEmpty ? 'Untitled Note' : title,
        content: content,
        colorId: _colorId,
        collectionId: _collectionId,
        importance: _importance,
        inVault: _inVault,
        pinnedToLockScreen: allowLockPin,
      );
      final ok = widget.store.updateNote(updated);
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not update note — it may have been deleted.'),
          ),
        );
        _allowPop = true;
        Navigator.of(context).pop(
          const NoteEditorResult(action: NoteEditorAction.cancelled),
        );
        return;
      }
      _allowPop = true;
      Navigator.of(context).pop(
        NoteEditorResult(action: NoteEditorAction.saved, note: updated),
      );
    } else {
      final created = widget.store.addNote(
        title: title.isEmpty ? 'Untitled Note' : title,
        content: content,
        collectionId: _collectionId,
        colorId: _colorId,
        importance: _importance,
        inVault: _inVault,
        pinnedToLockScreen: allowLockPin,
      );
      if (!mounted) return;
      _allowPop = true;
      Navigator.of(context).pop(
        NoteEditorResult(action: NoteEditorAction.saved, note: created),
      );
    }
  }

  Future<void> _deleteNote() async {
    if (!_isEditing) return;
    final target = widget.existingNote!;
    final confirmed = await showDeleteNoteConfirmDialog(
      context: context,
      noteTitle: target.title,
      count: 1,
      inVault: target.inVault,
    );
    if (!confirmed || !mounted) return;
    if (target.inVault && !widget.store.isVaultUnlocked) {
      final unlocked = await ensureVaultUnlockedWithPrompt(
        context: context,
        store: widget.store,
      );
      if (!mounted || !unlocked) return;
    }
    widget.store.deleteNote(target.id);
    if (!mounted) return;
    _allowPop = true;
    Navigator.of(context).pop(
      NoteEditorResult(action: NoteEditorAction.deleted, note: target),
    );
  }

  @override
  Widget build(BuildContext context) {
    final basePalette = AppColors.paletteOf(context, _colorId);
    final palette = (_importance == NoteImportance.important && !_inVault)
        ? AppColors.impLevelPalette(
            context,
            widget.existingNote?.effectiveImpLevel ?? 1,
          )
        : basePalette;
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return WillPopScope(
      onWillPop: _handleWillPop,
      child: Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: BoxDecoration(
          color: canvasBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: borderSubtle,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _isEditing ? 'Edit Sticky Note' : 'New Sticky Note',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                          color: inkPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const Key('editor_fullpage_btn'),
                      constraints:
                          const BoxConstraints(minWidth: 38, minHeight: 38),
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      onPressed: _expandToFullPage,
                      icon: Icon(
                        Icons.open_in_full_rounded,
                        size: 20,
                        color: inkPrimary,
                      ),
                      tooltip: 'Expand to Full Page',
                    ),
                    if (_isEditing) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        key: const Key('editor_delete_btn'),
                        constraints:
                            const BoxConstraints(minWidth: 38, minHeight: 38),
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        onPressed: _deleteNote,
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 20,
                          color: AppColors.unimpCoral,
                        ),
                        tooltip: 'Move to Trash',
                      ),
                    ],
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const Key('editor_save_btn'),
                      style: FilledButton.styleFrom(
                        backgroundColor: inkPrimary,
                        foregroundColor: canvasBg,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 11,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _saveAndClose,
                      child: const Text(
                        'Save',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                CustomPaint(
                  painter: StickyNotePainter(
                    backgroundColor: palette.background,
                    foldColor: palette.foldColor,
                    cornerRadius: 20,
                    foldSize: 28,
                    drawShadow: true,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          key: const Key('editor_title_field'),
                          controller: _titleController,
                          textCapitalization: TextCapitalization.sentences,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                            color: palette.textColor,
                            letterSpacing: -0.2,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Note title...',
                            hintStyle: TextStyle(
                              color: palette.mutedColor.withOpacity(0.55),
                              fontWeight: FontWeight.w600,
                            ),
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding:
                                const EdgeInsets.symmetric(vertical: 4),
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (_isChecklistMode)
                          ChecklistItemsEditor(
                            key: const Key('editor_checklist_widget'),
                            contentController: _contentController,
                            palette: palette,
                            autoFocusFirstEmpty: _autoFocusChecklist,
                          )
                        else
                          TextField(
                            key: const Key('editor_content_field'),
                            controller: _contentController,
                            textCapitalization: TextCapitalization.sentences,
                            maxLines: 6,
                            minLines: 4,
                            style: TextStyle(
                              fontSize: 15,
                              height: 1.48,
                              color: palette.mutedColor,
                            ),
                            decoration: InputDecoration(
                              hintText:
                                  'Write your idea, or add bullet/check items below...',
                              hintStyle: TextStyle(
                                color: palette.mutedColor.withOpacity(0.55),
                              ),
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding:
                                  const EdgeInsets.symmetric(vertical: 4),
                            ),
                          ),
                        if (_isEditing) ...[
                          const SizedBox(height: 10),
                          Row(
                            key: const Key('editor_last_edited_label'),
                            children: [
                              Icon(
                                Icons.schedule_rounded,
                                size: 12,
                                color: palette.mutedColor.withOpacity(0.65),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Edited ${formatNoteEditedTime(widget.existingNote!.updatedAt)}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: palette.mutedColor.withOpacity(0.72),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 14),
                        Padding(
                          padding: const EdgeInsets.only(right: 22),
                          child: Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              _QuickPointPill(
                                key: const Key('editor_point_pill'),
                                icon: Icons.format_list_bulleted_rounded,
                                label: '+ Point',
                                textColor: palette.textColor,
                                bgColor: palette.foldColor.withOpacity(0.18),
                                onTap: () => _insertBulletPrefix('• '),
                              ),
                              _QuickPointPill(
                                key: const Key('editor_check_pill'),
                                icon: _isChecklistMode
                                    ? Icons.check_box_rounded
                                    : Icons.check_box_outlined,
                                label: _isChecklistMode
                                    ? 'Checkboxes ✓'
                                    : '+ Check',
                                textColor: _isChecklistMode
                                    ? Colors.white
                                    : palette.textColor,
                                bgColor: _isChecklistMode
                                    ? palette.foldColor
                                    : palette.foldColor.withOpacity(0.18),
                                onTap: _toggleChecklistMode,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                if (_importance == NoteImportance.important && !_inVault)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      'IMP ★ notes display in green on home (selected base color is saved)',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: AppColors.impGreen,
                      ),
                    ),
                  ),
                Row(
                  children: [
                    Text(
                      'Color',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: inkSecondary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: AppColors.palettesFor(context).map((p) {
                            final selected = p.id == _colorId;
                            return GestureDetector(
                              onTap: () => setState(() => _colorId = p.id),
                              child: Container(
                                margin: const EdgeInsets.only(right: 10),
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: p.background,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: selected
                                        ? inkPrimary
                                        : p.foldColor.withOpacity(0.6),
                                    width: selected ? 2.2 : 1,
                                  ),
                                ),
                                child: selected
                                    ? Icon(
                                        Icons.check_rounded,
                                        size: 16,
                                        color: inkPrimary,
                                      )
                                    : null,
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  'Collection',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: inkSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: widget.store.collections.map((col) {
                      final selected = col.id == _collectionId;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: FilterChip(
                          showCheckmark: false,
                          label: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                col.iconData,
                                size: 15,
                                color: selected ? canvasBg : inkPrimary,
                              ),
                              const SizedBox(width: 5),
                              Text(col.name),
                            ],
                          ),
                          selected: selected,
                          selectedColor: inkPrimary,
                          backgroundColor: softBg,
                          labelStyle: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: selected ? canvasBg : inkPrimary,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide.none,
                          ),
                          onSelected: (_) =>
                              setState(() => _collectionId = col.id),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SegmentedButton<NoteImportance>(
                      showSelectedIcon: false,
                      style: ButtonStyle(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: MaterialStateProperty.all(
                          const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        textStyle: MaterialStateProperty.all(
                          const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      segments: const [
                        ButtonSegment(
                          value: NoteImportance.unreviewed,
                          label: Text('Inbox'),
                        ),
                        ButtonSegment(
                          value: NoteImportance.important,
                          label: Text('IMP ★'),
                        ),
                        ButtonSegment(
                          value: NoteImportance.unimportant,
                          label: Text('Later'),
                        ),
                      ],
                      selected: {_importance},
                      onSelectionChanged: (set) {
                        setState(() => _importance = set.first);
                      },
                    ),
                    FilterChip(
                      key: const Key('editor_vault_chip'),
                      selected: _inVault,
                      avatar: Icon(
                        _inVault
                            ? Icons.lock_rounded
                            : Icons.lock_outline_rounded,
                        size: 16,
                        color: _inVault ? Colors.white : inkPrimary,
                      ),
                      label: Text(
                        'Vault',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: _inVault ? Colors.white : inkPrimary,
                        ),
                      ),
                      selectedColor: AppColors.vaultIndigo,
                      backgroundColor: softBg,
                      showCheckmark: false,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide.none,
                      ),
                      onSelected: _handleVaultToggle,
                    ),
                  ],
                ),
                if (!_inVault &&
                    (_isChecklistMode ||
                        NotePointParser.hasChecklistContent(
                            _contentController.text))) ...[
                  const SizedBox(height: 12),
                  InkWell(
                    key: const Key('editor_lockscreen_pin_tile'),
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _toggleLockScreenPin(!_pinnedToLockScreen),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: softBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: (_pinnedToLockScreen && widget.hasPro)
                              ? AppColors.impGreen.withOpacity(0.55)
                              : borderSubtle,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.phonelink_lock_rounded,
                            size: 19,
                            color: (_pinnedToLockScreen && widget.hasPro)
                                ? AppColors.impGreen
                                : inkSecondary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        'Pin Checklist on Lock Screen',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: inkPrimary,
                                        ),
                                      ),
                                    ),
                                    if (!widget.hasPro) ...[
                                      const SizedBox(width: 6),
                                      const ProBadgePill(compact: true),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Live preview of pending tasks on Android lock screen',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: inkSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_pinnedToLockScreen && widget.hasPro)
                            IconButton(
                              key: const Key('editor_lockscreen_settings_btn'),
                              tooltip: 'OS Lock Screen Notification Settings',
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                              padding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                              onPressed:
                                  LockScreenService.openNotificationSettings,
                              icon: Icon(
                                Icons.tune_rounded,
                                size: 17,
                                color: inkSecondary,
                              ),
                            ),
                          Switch(
                            value: _pinnedToLockScreen && widget.hasPro,
                            onChanged: _toggleLockScreenPin,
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
      ),
      ),
    );
  }
}

class _QuickPointPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color textColor;
  final Color bgColor;
  final VoidCallback onTap;

  const _QuickPointPill({
    super.key,
    required this.icon,
    required this.label,
    required this.textColor,
    required this.bgColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: textColor),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
