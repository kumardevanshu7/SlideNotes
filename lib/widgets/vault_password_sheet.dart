import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/note_models.dart';
import '../services/clipboard_guard.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';
import 'pattern_lock_pad.dart';
import 'vault_pin_dialog.dart';

Future<VaultPasswordEntry?> showVaultPasswordSheet({
  required BuildContext context,
  required NotesStore store,
  VaultPasswordEntry? existingEntry,
}) {
  return showModalBottomSheet<VaultPasswordEntry>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _VaultPasswordSheet(
      store: store,
      existingEntry: existingEntry,
    ),
  );
}

class _VaultPasswordSheet extends StatefulWidget {
  final NotesStore store;
  final VaultPasswordEntry? existingEntry;

  const _VaultPasswordSheet({
    required this.store,
    this.existingEntry,
  });

  @override
  State<_VaultPasswordSheet> createState() => _VaultPasswordSheetState();
}

class _VaultPasswordSheetState extends State<_VaultPasswordSheet> {
  static const int minPatternDots = 4;

  late final TextEditingController _titleController;
  late final TextEditingController _subtitleController;
  late final TextEditingController _secretController;
  late VaultSecretType _type;
  late List<int> _patternPoints;
  late String _colorId;
  bool _obscureText = true;
  bool _isDrawingPattern = false;
  String? _error;

  bool get _isEditing => widget.existingEntry != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existingEntry;
    _titleController = TextEditingController(text: e?.title ?? '');
    _subtitleController = TextEditingController(text: e?.subtitle ?? '');
    _secretController = TextEditingController(text: e?.secretValue ?? '');
    _type = e?.type ?? VaultSecretType.pattern;
    _patternPoints = List<int>.from(e?.patternPoints ?? const []);
    _colorId = e?.colorId ?? 'violet';
  }

  @override
  void dispose() {
    _titleController.dispose();
    _subtitleController.dispose();
    _secretController.dispose();
    super.dispose();
  }

  void _copySecretWithAutoClear() {
    final text = _secretController.text;
    if (text.isEmpty) return;
    unawaited(ClipboardGuard.copySensitive(text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Copied (clipboard clears automatically in 30s).'),
      ),
    );
  }

  Future<void> _save() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Please enter a title (e.g., Phone Name).');
      return;
    }
    if (_type == VaultSecretType.pattern &&
        _patternPoints.length < minPatternDots) {
      setState(() => _error =
          'Draw at least $minPatternDots dots on the 9-dot pattern pad.');
      return;
    }
    if (_type != VaultSecretType.pattern &&
        _secretController.text.trim().isEmpty) {
      setState(() => _error =
          'Please enter the ${_type == VaultSecretType.number ? 'PIN / number' : 'password'}.');
      return;
    }

    if (!widget.store.isVaultUnlocked &&
        (widget.store.hasVaultPin || widget.store.hasEncryptedVaultOnDisk)) {
      final unlocked = await ensureVaultUnlockedWithPrompt(
        context: context,
        store: widget.store,
      );
      if (!unlocked || !mounted) return;
    }

    if (_isEditing) {
      final updated = widget.existingEntry!.copyWith(
        title: title,
        subtitle: _subtitleController.text.trim(),
        type: _type,
        patternPoints:
            _type == VaultSecretType.pattern ? _patternPoints : const [],
        secretValue:
            _type == VaultSecretType.pattern ? '' : _secretController.text.trim(),
        colorId: _colorId,
      );
      widget.store.updateVaultPassword(updated);
      if (mounted) Navigator.of(context).pop(updated);
    } else {
      final created = widget.store.addVaultPassword(
        title: title,
        subtitle: _subtitleController.text.trim(),
        type: _type,
        patternPoints:
            _type == VaultSecretType.pattern ? _patternPoints : const [],
        secretValue:
            _type == VaultSecretType.pattern ? '' : _secretController.text.trim(),
        colorId: _colorId,
      );
      if (mounted) Navigator.of(context).pop(created);
    }
  }

  Future<void> _delete() async {
    if (!_isEditing) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Saved Password?'),
        content: Text(
          'Permanently remove "${widget.existingEntry!.title}" from Vault?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.unimpCoral,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (!widget.store.isVaultUnlocked &&
        (widget.store.hasVaultPin || widget.store.hasEncryptedVaultOnDisk)) {
      final unlocked = await ensureVaultUnlockedWithPrompt(
        context: context,
        store: widget.store,
      );
      if (!unlocked || !mounted) return;
    }
    widget.store.deleteVaultPassword(widget.existingEntry!.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final maxHeight = MediaQuery.of(context).size.height * 0.90;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Container(
          decoration: BoxDecoration(
            color: canvasBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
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
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Text(
                            _isEditing ? 'Saved Password' : 'Add Password',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                              color: inkPrimary,
                            ),
                          ),
                          const Spacer(),
                          if (_isEditing)
                            IconButton(
                              onPressed: _delete,
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                color: AppColors.unimpCoral,
                              ),
                              tooltip: 'Delete password',
                            ),
                          FilledButton(
                            key: const Key('vpwd_save_btn'),
                            style: FilledButton.styleFrom(
                              backgroundColor: inkPrimary,
                              foregroundColor: canvasBg,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: _save,
                            child: const Text(
                              'Save',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    physics: _isDrawingPattern
                        ? const NeverScrollableScrollPhysics()
                        : const ClampingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Lock Type',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: inkSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<VaultSecretType>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(
                                value: VaultSecretType.pattern,
                                icon: Icon(Icons.pattern_rounded, size: 17),
                                label: Text('Pattern'),
                              ),
                              ButtonSegment(
                                value: VaultSecretType.number,
                                icon: Icon(Icons.pin_outlined, size: 17),
                                label: Text('Number'),
                              ),
                              ButtonSegment(
                                value: VaultSecretType.text,
                                icon: Icon(Icons.password_rounded, size: 17),
                                label: Text('Text'),
                              ),
                            ],
                            selected: {_type},
                            onSelectionChanged: (set) {
                              setState(() {
                                _type = set.first;
                                _error = null;
                              });
                            },
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Device or Account Name',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: inkSecondary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          key: const Key('vpwd_title_field'),
                          controller: _titleController,
                          textCapitalization: TextCapitalization.words,
                          style: TextStyle(
                              color: inkPrimary, fontWeight: FontWeight.w600),
                          decoration: InputDecoration(
                            hintText: 'e.g., My Phone Lock, Laptop, Bank PIN',
                            filled: true,
                            fillColor: softBg,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 13,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Note / Hint (optional)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: inkSecondary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _subtitleController,
                          textCapitalization: TextCapitalization.sentences,
                          style: TextStyle(color: inkPrimary, fontSize: 13.5),
                          decoration: InputDecoration(
                            hintText: 'e.g., Work phone or email username',
                            filled: true,
                            fillColor: softBg,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 13,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (_type == VaultSecretType.pattern) ...[
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Draw 9-Dot Pattern (min 4 dots)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: inkPrimary,
                                  ),
                                ),
                              ),
                              if (_patternPoints.isNotEmpty)
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  onPressed: () =>
                                      setState(() => _patternPoints = const []),
                                  icon: const Icon(Icons.refresh_rounded,
                                      size: 16),
                                  label: const Text('Clear'),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 12,
                            runSpacing: 4,
                            children: [
                              _LegendDot(
                                color: const Color(0xFF22C55E),
                                label: 'Start point',
                                textColor: inkSecondary,
                              ),
                              _LegendDot(
                                color: const Color(0xFF7C5CFF),
                                label: 'Arrows show direction',
                                textColor: inkSecondary,
                              ),
                              _LegendDot(
                                color: const Color(0xFFF59E0B),
                                label: 'End point',
                                textColor: inkSecondary,
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Center(
                            child: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: softBg,
                                borderRadius: BorderRadius.circular(22),
                                border: Border.all(color: borderSubtle),
                              ),
                              child: PatternLockPad(
                                key: const Key('vpwd_pattern_pad'),
                                pattern: _patternPoints,
                                size: 228,
                                onDrawingChanged: (drawing) {
                                  if (_isDrawingPattern != drawing) {
                                    setState(() => _isDrawingPattern = drawing);
                                  }
                                },
                                onChanged: (pts) {
                                  setState(() {
                                    _patternPoints = pts;
                                    _error = null;
                                  });
                                },
                              ),
                            ),
                          ),
                          if (_patternPoints.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Center(
                              child: Text(
                                'Path: ${_patternPoints.map((d) => d + 1).join(' → ')}',
                                key: const Key('vpwd_pattern_path_text'),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: inkSecondary,
                                ),
                              ),
                            ),
                          ],
                        ] else ...[
                          Text(
                            _type == VaultSecretType.number
                                ? 'PIN / Number'
                                : 'Password Text',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: inkSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            key: const Key('vpwd_secret_field'),
                            controller: _secretController,
                            keyboardType: _type == VaultSecretType.number
                                ? TextInputType.number
                                : TextInputType.visiblePassword,
                            inputFormatters: _type == VaultSecretType.number
                                ? [FilteringTextInputFormatter.digitsOnly]
                                : null,
                            obscureText: _obscureText,
                            style: TextStyle(
                              color: inkPrimary,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              letterSpacing:
                                  _type == VaultSecretType.number ? 2.5 : 0.4,
                            ),
                            decoration: InputDecoration(
                              hintText: _type == VaultSecretType.number
                                  ? 'e.g., 258045'
                                  : 'Enter password...',
                              filled: true,
                              fillColor: softBg,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 13,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide.none,
                              ),
                              suffixIcon: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    onPressed: () => setState(
                                        () => _obscureText = !_obscureText),
                                    icon: Icon(
                                      _obscureText
                                          ? Icons.visibility_outlined
                                          : Icons.visibility_off_outlined,
                                      size: 20,
                                    ),
                                  ),
                                  IconButton(
                                    onPressed: _copySecretWithAutoClear,
                                    icon:
                                        const Icon(Icons.copy_rounded, size: 18),
                                    tooltip: 'Copy (clears in 30s)',
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _error!,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.unimpCoral,
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Text(
                              'Card Color',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: inkSecondary,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children:
                                      AppColors.palettesFor(context).map((p) {
                                    final selected = p.id == _colorId;
                                    return GestureDetector(
                                      onTap: () =>
                                          setState(() => _colorId = p.id),
                                      child: Container(
                                        margin:
                                            const EdgeInsets.only(right: 10),
                                        width: 30,
                                        height: 30,
                                        decoration: BoxDecoration(
                                          color: p.background,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: selected
                                                ? inkPrimary
                                                : p.foldColor,
                                            width: selected ? 2.2 : 1.2,
                                          ),
                                        ),
                                        child: selected
                                            ? Icon(
                                                Icons.check_rounded,
                                                size: 14,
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

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  final Color textColor;

  const _LegendDot({
    required this.color,
    required this.label,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(fontSize: 11, color: textColor),
        ),
      ],
    );
  }
}
