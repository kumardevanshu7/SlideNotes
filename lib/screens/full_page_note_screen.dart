import 'package:flutter/material.dart';
import '../models/note_models.dart';
import '../services/auth_sync_service.dart';
import '../services/lock_screen_service.dart';
import '../services/pro_access.dart';
import '../services/security_bridge.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';
import '../widgets/checklist_items_editor.dart';
import '../widgets/delete_confirm_dialog.dart';
import '../widgets/pro_plan_sheet.dart';
import '../widgets/vault_pin_dialog.dart';

class FullPageNoteScreen extends StatefulWidget {
  final NotesStore store;
  final StickyNote? existingNote;
  final String initialTitle;
  final String initialContent;
  final String initialColorId;
  final String initialCollectionId;
  final NoteImportance initialImportance;
  final bool initialInVault;
  final bool hasPro;
  final bool isSignedIn;
  final VoidCallback? onOpenLogin;
  final AuthSyncService? authSync;
  final bool initialPinnedToLockScreen;

  const FullPageNoteScreen({
    super.key,
    required this.store,
    this.existingNote,
    this.initialTitle = '',
    this.initialContent = '',
    this.initialColorId = 'butter',
    required this.initialCollectionId,
    this.initialImportance = NoteImportance.unreviewed,
    this.initialInVault = false,
    this.hasPro = false,
    this.isSignedIn = false,
    this.onOpenLogin,
    this.authSync,
    this.initialPinnedToLockScreen = false,
  });

  @override
  State<FullPageNoteScreen> createState() => _FullPageNoteScreenState();
}

class _FullPageNoteScreenState extends State<FullPageNoteScreen> {
  late final TextEditingController _titleController;
  late final TextEditingController _contentController;
  late String _colorId;
  late String _collectionId;
  late NoteImportance _importance;
  late bool _inVault;
  late bool _isChecklistMode;
  late bool _pinnedToLockScreen;
  bool _autoFocusChecklist = false;
  bool _hasChecklistInPlain = false;
  bool _heldSecure = false;
  String _prevContent = '';

  bool get _isEditing => widget.existingNote != null;

  bool get _hasUnsavedChanges {
    return _titleController.text != widget.initialTitle ||
        _contentController.text != widget.initialContent ||
        _colorId != widget.initialColorId ||
        _collectionId != widget.initialCollectionId ||
        _importance != widget.initialImportance ||
        _inVault != widget.initialInVault ||
        _pinnedToLockScreen !=
            (!widget.initialInVault &&
                (widget.initialPinnedToLockScreen ||
                    (widget.existingNote?.pinnedToLockScreen ?? false)));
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
    _titleController = TextEditingController(text: widget.initialTitle);
    _contentController = TextEditingController(text: widget.initialContent);
    _prevContent = widget.initialContent;
    _colorId = widget.initialColorId;
    _collectionId = widget.store.ensureValidCollection(widget.initialCollectionId);
    _importance = widget.initialImportance;
    _inVault = widget.initialInVault;
    _isChecklistMode = NotePointParser.hasChecklistContent(_prevContent);
    _hasChecklistInPlain = _isChecklistMode;
    _pinnedToLockScreen = !_inVault &&
        (widget.initialPinnedToLockScreen ||
            (widget.existingNote?.pinnedToLockScreen ?? false));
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

  /// Auto-continues bullet, checklist, or numbered points when Enter is pressed.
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

        final bulletMatch = RegExp(r'^(\s*[-*•]\s+)(.*)$').firstMatch(prevLine);
        final checkMatch =
            RegExp(r'^(\s*\[[ xX]\]\s+)(.*)$').firstMatch(prevLine);
        final numMatch = RegExp(r'^(\s*)(\d+)([.)]\s+)(.*)$').firstMatch(prevLine);

        if (checkMatch != null) {
          if ((checkMatch.group(2) ?? '').trim().isEmpty) {
            _replaceEmptyMarker(lastNl + 1, cursor, next);
            return;
          }
          nextPrefix = '[ ] ';
        } else if (bulletMatch != null) {
          if ((bulletMatch.group(2) ?? '').trim().isEmpty) {
            _replaceEmptyMarker(lastNl + 1, cursor, next);
            return;
          }
          nextPrefix = '• ';
        } else if (numMatch != null) {
          if ((numMatch.group(4) ?? '').trim().isEmpty) {
            _replaceEmptyMarker(lastNl + 1, cursor, next);
            return;
          }
          final n = (int.tryParse(numMatch.group(2) ?? '1') ?? 1) + 1;
          nextPrefix = '$n. ';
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

  void _replaceEmptyMarker(int lineStart, int cursor, String text) {
    final cleaned = '${text.substring(0, lineStart)}${text.substring(cursor)}';
    _prevContent = cleaned;
    _contentController.value = TextEditingValue(
      text: cleaned,
      selection: TextSelection.collapsed(offset: lineStart),
    );
  }

  void _insertLinePrefix(String prefix) {
    if (_isChecklistMode) {
      final converted = ChecklistItemsEditor.convertChecklistToBullets(
        _contentController.text,
        prefix: prefix,
      );
      _prevContent = converted;
      _contentController.value = TextEditingValue(
        text: converted,
        selection: TextSelection.collapsed(offset: converted.length),
      );
      setState(() {
        _isChecklistMode = false;
        _autoFocusChecklist = false;
      });
      return;
    }
    final text = _contentController.text;
    final sel = _contentController.selection;
    final cursor = sel.isValid ? sel.baseOffset : text.length;
    final safeCursor = cursor.clamp(0, text.length);

    final before = text.substring(0, safeCursor);
    final after = text.substring(safeCursor);
    final needsNewline = before.isNotEmpty && !before.endsWith('\n');
    final inserted = '${needsNewline ? '\n' : ''}$prefix';

    final nextText = '$before$inserted$after';
    _prevContent = nextText;
    _contentController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(
        offset: before.length + inserted.length,
      ),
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

  void _insertNumberedPoint() {
    if (_isChecklistMode) {
      final converted = ChecklistItemsEditor.convertChecklistToNumbered(
        _contentController.text,
      );
      _prevContent = converted;
      _contentController.value = TextEditingValue(
        text: converted,
        selection: TextSelection.collapsed(offset: converted.length),
      );
      setState(() {
        _isChecklistMode = false;
        _autoFocusChecklist = false;
      });
      return;
    }
    final lines = _contentController.text.split('\n');
    var nextNum = 1;
    for (final line in lines) {
      final m = RegExp(r'^(\d+)[.)]\s+').firstMatch(line.trim());
      if (m != null) {
        final n = int.tryParse(m.group(1) ?? '') ?? 0;
        if (n >= nextNum) nextNum = n + 1;
      }
    }
    _insertLinePrefix('$nextNum. ');
  }

  Future<bool> _handleWillPop() async {
    if (!_hasUnsavedChanges) return true;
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
        content: const Text('Save your edits before closing this note?'),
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

  Future<void> _toggleLockScreenPin() async {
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
    setState(() => _pinnedToLockScreen = !_pinnedToLockScreen);
    if (_pinnedToLockScreen) {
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
            content: Text('Note was no longer available to update.'),
          ),
        );
      }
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
    Navigator.of(context).pop(
      NoteEditorResult(action: NoteEditorAction.deleted, note: target),
    );
  }

  Future<void> _pickCollection() async {
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);
    final cols = widget.store.collections;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: canvasBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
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
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  'Choose Collection',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: inkPrimary,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: cols.length,
                  itemBuilder: (_, idx) {
                    final col = cols[idx];
                    final colPal = AppColors.paletteOf(context, col.colorId);
                    final selected = col.id == _collectionId;
                    return ListTile(
                      key: Key('fullpage_col_opt_${col.id}'),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      leading: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: colPal.background,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: colPal.foldColor.withOpacity(0.5),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          col.iconData,
                          size: 18,
                          color: colPal.foldColor,
                        ),
                      ),
                      title: Text(
                        col.name,
                        style: TextStyle(
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w600,
                          color: inkPrimary,
                        ),
                      ),
                      trailing: selected
                          ? const Icon(
                              Icons.check_circle_rounded,
                              color: AppColors.impGreen,
                            )
                          : Icon(
                              Icons.circle_outlined,
                              size: 18,
                              color: inkMuted.withOpacity(0.4),
                            ),
                      onTap: () {
                        setState(() => _collectionId = col.id);
                        Navigator.pop(ctx);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppColors.paletteOf(context, _colorId);
    final inkPrimary = AppColors.inkPrimaryOf(context);

    return WillPopScope(
      onWillPop: _handleWillPop,
      child: Scaffold(
        backgroundColor: palette.background,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 14, 6),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () async {
                        final navigator = Navigator.of(context);
                        if (await _handleWillPop() && mounted) {
                          navigator.pop(
                            const NoteEditorResult(
                              action: NoteEditorAction.cancelled,
                            ),
                          );
                        }
                      },
                      icon: Icon(
                        Icons.arrow_back_ios_new_rounded,
                        size: 20,
                        color: palette.textColor,
                      ),
                      tooltip: 'Back',
                    ),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            key: const Key('fullpage_collection_picker_btn'),
                            borderRadius: BorderRadius.circular(20),
                            onTap: _pickCollection,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: palette.foldColor.withOpacity(0.18),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    widget.store
                                            .collectionById(_collectionId)
                                            ?.iconData ??
                                        Icons.folder_outlined,
                                    size: 14,
                                    color: palette.textColor,
                                  ),
                                  const SizedBox(width: 5),
                                  Flexible(
                                    child: Text(
                                      widget.store.collectionName(_collectionId),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: palette.textColor,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    size: 16,
                                    color: palette.textColor,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (_isEditing)
                      IconButton(
                        key: const Key('fullpage_delete_btn'),
                        onPressed: _deleteNote,
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          color: AppColors.unimpCoral,
                        ),
                        tooltip: 'Move to Trash',
                      ),
                    FilledButton(
                      key: const Key('fullpage_save_btn'),
                      style: FilledButton.styleFrom(
                        backgroundColor: inkPrimary,
                        foregroundColor: AppColors.canvasOf(context),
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
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        key: const Key('fullpage_title_field'),
                        controller: _titleController,
                        textCapitalization: TextCapitalization.sentences,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                          color: palette.textColor,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Note title...',
                          hintStyle: TextStyle(
                            color: palette.mutedColor.withOpacity(0.55),
                          ),
                          border: InputBorder.none,
                        ),
                      ),
                      if (_isEditing)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            key: const Key('fullpage_last_edited_label'),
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
                                  color: palette.mutedColor.withOpacity(0.70),
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 6),
                      Expanded(
                        child: _isChecklistMode
                            ? ChecklistItemsEditor(
                                key: const Key('fullpage_checklist_widget'),
                                contentController: _contentController,
                                palette: palette,
                                autoFocusFirstEmpty: _autoFocusChecklist,
                                expandable: true,
                                textSize: 16,
                              )
                            : TextField(
                                key: const Key('fullpage_content_field'),
                                controller: _contentController,
                                textCapitalization: TextCapitalization.sentences,
                                maxLines: null,
                                expands: true,
                                textAlignVertical: TextAlignVertical.top,
                                style: TextStyle(
                                  fontSize: 16,
                                  height: 1.55,
                                  color: palette.textColor.withOpacity(0.9),
                                ),
                                decoration: InputDecoration(
                                  hintText:
                                      'Write freely in full page or tap a point button below to build a list...',
                                  hintStyle: TextStyle(
                                    color: palette.mutedColor.withOpacity(0.55),
                                  ),
                                  border: InputBorder.none,
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                decoration: BoxDecoration(
                  color: AppColors.canvasOf(context).withOpacity(0.92),
                  border: Border(
                    top: BorderSide(color: AppColors.borderSubtleOf(context)),
                  ),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _ToolbarActionChip(
                        key: const Key('fullpage_bullet_btn'),
                        icon: Icons.format_list_bulleted_rounded,
                        label: 'Bullet',
                        onTap: () => _insertLinePrefix('• '),
                      ),
                      const SizedBox(width: 8),
                      _ToolbarActionChip(
                        icon: Icons.format_list_numbered_rounded,
                        label: 'Number',
                        onTap: _insertNumberedPoint,
                      ),
                      const SizedBox(width: 8),
                      _ToolbarActionChip(
                        key: const Key('fullpage_check_btn'),
                        icon: _isChecklistMode
                            ? Icons.check_box_rounded
                            : Icons.check_box_outlined,
                        label: _isChecklistMode ? 'Checkboxes' : 'Check',
                        active: _isChecklistMode,
                        onTap: _toggleChecklistMode,
                      ),
                      const SizedBox(width: 10),
                      _ToolbarActionChip(
                        icon: _importance == NoteImportance.important
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        label: 'IMP',
                        active: _importance == NoteImportance.important,
                        onTap: () {
                          setState(() {
                            _importance =
                                _importance == NoteImportance.important
                                    ? NoteImportance.unreviewed
                                    : NoteImportance.important;
                          });
                        },
                      ),
                      const SizedBox(width: 10),
                      _ToolbarActionChip(
                        key: const Key('fullpage_vault_btn'),
                        icon: _inVault
                            ? Icons.lock_rounded
                            : Icons.lock_outline_rounded,
                        label: 'Vault',
                        active: _inVault,
                        onTap: () async {
                          if (!_inVault) {
                            final ok = await ensureVaultUnlockedWithPrompt(
                              context: context,
                              store: widget.store,
                            );
                            if (!mounted || !ok) return;
                          }
                          setState(() {
                            _inVault = !_inVault;
                            if (_inVault) _pinnedToLockScreen = false;
                          });
                          _syncVaultScreenHold();
                        },
                      ),
                      if (!_inVault &&
                          (_isChecklistMode ||
                              NotePointParser.hasChecklistContent(
                                  _contentController.text))) ...[
                        const SizedBox(width: 10),
                        _ToolbarActionChip(
                          key: const Key('fullpage_lockscreen_pin_btn'),
                          icon: Icons.phonelink_lock_rounded,
                          label: 'Lock Pin',
                          active: _pinnedToLockScreen && widget.hasPro,
                          onTap: _toggleLockScreenPin,
                        ),
                      ],
                      const SizedBox(width: 10),
                      ...AppColors.palettesFor(context).map((p) {
                        final active = p.id == _colorId;
                        return GestureDetector(
                          onTap: () => setState(() => _colorId = p.id),
                          child: Container(
                            margin: const EdgeInsets.only(right: 8),
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: p.background,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: active ? inkPrimary : p.foldColor,
                                width: active ? 2.2 : 1.2,
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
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

class _ToolbarActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _ToolbarActionChip({
    super.key,
    required this.icon,
    required this.label,
    this.active = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final canvasBg = AppColors.canvasOf(context);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: active ? inkPrimary : softBg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: active ? canvasBg : inkPrimary,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: active ? canvasBg : inkPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
