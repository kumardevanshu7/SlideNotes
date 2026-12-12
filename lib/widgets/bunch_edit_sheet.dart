import 'package:flutter/material.dart';
import '../models/note_models.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';
import 'vault_pin_dialog.dart';

Future<bool?> showBunchEditSheet({
  required BuildContext context,
  required NotesStore store,
  required Set<String> selectedNoteIds,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _BunchEditSheet(
      store: store,
      selectedNoteIds: selectedNoteIds,
    ),
  );
}

class _BunchEditSheet extends StatefulWidget {
  final NotesStore store;
  final Set<String> selectedNoteIds;

  const _BunchEditSheet({
    required this.store,
    required this.selectedNoteIds,
  });

  @override
  State<_BunchEditSheet> createState() => _BunchEditSheetState();
}

class _BunchEditSheetState extends State<_BunchEditSheet> {
  String? _selectedColorId;
  String? _selectedCollectionId;
  NoteImportance? _selectedImportance;
  bool _moveToVault = false;
  bool _applying = false;

  Future<void> _applyChanges() async {
    if (_selectedColorId == null &&
        _selectedCollectionId == null &&
        _selectedImportance == null &&
        !_moveToVault) {
      Navigator.of(context).pop(false);
      return;
    }

    if (_moveToVault) {
      final unlocked = await ensureVaultUnlockedWithPrompt(
        context: context,
        store: widget.store,
      );
      if (!mounted || !unlocked) return;
    }

    setState(() => _applying = true);
    try {
      await widget.store.batchUpdateNotes(
        widget.selectedNoteIds,
        colorId: _selectedColorId,
        collectionId: _selectedCollectionId,
        importance: _selectedImportance,
        moveToVault: _moveToVault,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.toString().replaceFirst('StateError: ', ''),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _applying = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    return Container(
      decoration: BoxDecoration(
        color: canvasBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 14, 22, 26),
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
                      'Bunch Edit (${widget.selectedNoteIds.length} notes)',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: inkPrimary,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: Text('Cancel', style: TextStyle(color: inkSecondary)),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Change Color',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: inkSecondary,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: AppColors.palettesFor(context).map((p) {
                  final active = p.id == _selectedColorId;
                  return GestureDetector(
                    key: Key('bunch_color_${p.id}'),
                    onTap: () => setState(() =>
                        _selectedColorId = active ? null : p.id),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: p.background,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: active ? inkPrimary : p.foldColor,
                          width: active ? 2.4 : 1.2,
                        ),
                      ),
                      child: active
                          ? Icon(Icons.check_rounded,
                              size: 16, color: inkPrimary)
                          : null,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 20),
              Text(
                'Move to Collection',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: inkSecondary,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: widget.store.collections.map((col) {
                  final active = col.id == _selectedCollectionId;
                  return FilterChip(
                    key: Key('bunch_col_${col.id}'),
                    avatar: Icon(
                      col.iconData,
                      size: 16,
                      color: active ? canvasBg : inkPrimary,
                    ),
                    label: Text(col.name),
                    selected: active,
                    showCheckmark: false,
                    selectedColor: inkPrimary,
                    backgroundColor: softBg,
                    labelStyle: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: active ? canvasBg : inkPrimary,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide.none,
                    ),
                    onSelected: (_) => setState(() =>
                        _selectedCollectionId = active ? null : col.id),
                  );
                }).toList(),
              ),
              const SizedBox(height: 20),
              Text(
                'Set Status',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: inkSecondary,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    key: const Key('bunch_status_unreviewed'),
                    label: const Text('Inbox'),
                    selected: _selectedImportance == NoteImportance.unreviewed,
                    selectedColor: inkPrimary,
                    backgroundColor: softBg,
                    labelStyle: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: _selectedImportance == NoteImportance.unreviewed
                          ? canvasBg
                          : inkPrimary,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide.none,
                    ),
                    onSelected: (_) => setState(() => _selectedImportance =
                        _selectedImportance == NoteImportance.unreviewed
                            ? null
                            : NoteImportance.unreviewed),
                  ),
                  ChoiceChip(
                    key: const Key('bunch_status_important'),
                    label: const Text('IMP ★'),
                    selected: _selectedImportance == NoteImportance.important,
                    selectedColor: AppColors.impGreen,
                    backgroundColor: softBg,
                    labelStyle: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: _selectedImportance == NoteImportance.important
                          ? Colors.white
                          : inkPrimary,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide.none,
                    ),
                    onSelected: (_) => setState(() => _selectedImportance =
                        _selectedImportance == NoteImportance.important
                            ? null
                            : NoteImportance.important),
                  ),
                  ChoiceChip(
                    key: const Key('bunch_status_unimportant'),
                    label: const Text('Later'),
                    selected: _selectedImportance == NoteImportance.unimportant,
                    selectedColor: inkPrimary,
                    backgroundColor: softBg,
                    labelStyle: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: _selectedImportance == NoteImportance.unimportant
                          ? canvasBg
                          : inkPrimary,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide.none,
                    ),
                    onSelected: (_) => setState(() => _selectedImportance =
                        _selectedImportance == NoteImportance.unimportant
                            ? null
                            : NoteImportance.unimportant),
                  ),
                  FilterChip(
                    key: const Key('bunch_move_vault'),
                    selected: _moveToVault,
                    avatar: Icon(
                      _moveToVault
                          ? Icons.lock_rounded
                          : Icons.lock_outline_rounded,
                      size: 16,
                      color: _moveToVault ? Colors.white : inkPrimary,
                    ),
                    label: Text(
                      'Move to Vault',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: _moveToVault ? Colors.white : inkPrimary,
                      ),
                    ),
                    selectedColor: AppColors.vaultIndigo,
                    backgroundColor: softBg,
                    showCheckmark: false,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide.none,
                    ),
                    onSelected: (v) => setState(() => _moveToVault = v),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('bunch_apply_btn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: inkPrimary,
                    foregroundColor: canvasBg,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _applying ? null : _applyChanges,
                  child: Text(
                    _applying ? 'Updating...' : 'Apply Changes',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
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
