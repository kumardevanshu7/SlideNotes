import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';
import 'vault_pin_dialog.dart';

/// Proper English 1–2 day reminder popup encouraging local-only users to create
/// an encrypted backup so they never lose notes if they switch or reset phones.
Future<void> showBackupReminderDialog({
  required BuildContext context,
  required NotesStore store,
}) {
  final canvasBg = AppColors.canvasOf(context);
  final softBg = AppColors.surfaceSoftOf(context);
  final inkPrimary = AppColors.inkPrimaryOf(context);
  final inkSecondary = AppColors.inkSecondaryOf(context);

  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) {
      return AlertDialog(
        backgroundColor: canvasBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        contentPadding: const EdgeInsets.fromLTRB(22, 22, 22, 14),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                color: softBg,
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Icon(
                Icons.shield_outlined,
                size: 28,
                color: AppColors.vaultIndigo,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Back Up Your Slide Notes',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
                color: inkPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Slide Notes stores your data locally on this device. Export a passphrase-encrypted backup so your notes, collections, and Vault entries stay safe if you switch or reset your phone.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: inkSecondary,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            key: const Key('backup_later_btn'),
            onPressed: () {
              store.snoozeBackupReminder();
              Navigator.of(ctx).pop();
            },
            child: Text(
              'Remind Me Later',
              style: TextStyle(color: inkSecondary),
            ),
          ),
          FilledButton(
            key: const Key('backup_now_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: inkPrimary,
              foregroundColor: canvasBg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () {
              store.snoozeBackupReminder();
              Navigator.of(ctx).pop();
              showBackupSheet(context: context, store: store);
            },
            child: const Text(
              'Back Up Now',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      );
    },
  ).whenComplete(() {
    store.snoozeBackupReminder();
  });
}

Future<void> showBackupSheet({
  required BuildContext context,
  required NotesStore store,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _BackupSheet(store: store),
  );
}

class _BackupSheet extends StatefulWidget {
  final NotesStore store;

  const _BackupSheet({required this.store});

  @override
  State<_BackupSheet> createState() => _BackupSheetState();
}

class _BackupSheetState extends State<_BackupSheet> {
  final TextEditingController _exportPassController = TextEditingController();
  final TextEditingController _exportConfirmPassController =
      TextEditingController();
  final TextEditingController _importPayloadController =
      TextEditingController();
  final TextEditingController _importPassController = TextEditingController();

  bool _isRestoreTab = false;
  bool _replaceOnRestore = false;
  bool _isBusy = false;
  String? _error;

  @override
  void dispose() {
    _exportPassController.dispose();
    _exportConfirmPassController.dispose();
    _importPayloadController.dispose();
    _importPassController.dispose();
    super.dispose();
  }

  Future<void> _exportBackup() async {
    final pass = _exportPassController.text.trim();
    final confirm = _exportConfirmPassController.text.trim();
    if (pass.length < 4) {
      setState(() => _error = 'Enter a backup passphrase (min 4 characters).');
      return;
    }
    if (confirm.isNotEmpty && pass != confirm) {
      setState(() => _error = 'Passphrases do not match.');
      return;
    }
    if (!widget.store.isVaultUnlocked &&
        (widget.store.hasVaultPin ||
            widget.store.hasEncryptedVaultOnDisk ||
            widget.store.vaultCount > 0)) {
      await ensureVaultUnlockedWithPrompt(
        context: context,
        store: widget.store,
      );
      if (!mounted) return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      final encrypted = await widget.store.exportEncryptedBackup(pass);
      await Clipboard.setData(ClipboardData(text: encrypted));
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.store.isVaultUnlocked
                ? 'Encrypted backup (including Vault) copied!'
                : 'Encrypted backup copied (Vault remained locked and was excluded).',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Export failed: $e');
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _importBackup() async {
    final payload = _importPayloadController.text.trim();
    final pass = _importPassController.text.trim();
    if (payload.isEmpty || pass.isEmpty) {
      setState(
          () => _error = 'Paste your encrypted backup and enter its passphrase.');
      return;
    }
    if (!widget.store.isVaultUnlocked &&
        (widget.store.hasVaultPin || widget.store.hasEncryptedVaultOnDisk)) {
      await ensureVaultUnlockedWithPrompt(
        context: context,
        store: widget.store,
      );
      if (!mounted) return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      final result = await widget.store.importEncryptedBackupDetailed(
        payload,
        pass,
        replaceExisting: _replaceOnRestore,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.vaultSkippedLocked
                ? 'Restored ${result.importedCount} public items (Vault items skipped while Vault is locked).'
                : 'Restored ${result.importedCount} items from encrypted backup.',
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() =>
            _error = 'Invalid backup text or wrong passphrase. Check and retry.');
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    final lastBackup = widget.store.lastBackupAt;
    final backupStatusText = lastBackup == null
        ? 'No encrypted backup created yet'
        : 'Last backed up ${lastBackup.day}/${lastBackup.month}/${lastBackup.year}';

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: BoxDecoration(
          color: canvasBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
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
                Text(
                  'Encrypted Backup & Restore',
                  style: TextStyle(
                    fontSize: 19.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    color: inkPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  backupStatusText,
                  style: TextStyle(fontSize: 12.5, color: inkSecondary),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, label: Text('Export Backup')),
                      ButtonSegment(value: true, label: Text('Restore Backup')),
                    ],
                    selected: {_isRestoreTab},
                    onSelectionChanged: (s) {
                      setState(() {
                        _isRestoreTab = s.first;
                        _error = null;
                      });
                    },
                  ),
                ),
                const SizedBox(height: 16),
                if (!_isRestoreTab) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: softBg,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      widget.store.isVaultUnlocked
                          ? 'Your locked backup includes public notes, collections, and unlocked Vault entries.'
                          : 'Your locked backup includes public notes & collections. Unlock Vault first to include Vault items too.',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: inkSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Encryption Passphrase',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    key: const Key('backup_export_pass_field'),
                    controller: _exportPassController,
                    obscureText: true,
                    style: TextStyle(color: inkPrimary),
                    decoration: InputDecoration(
                      hintText: 'Choose a passphrase (min 4 chars)',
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
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('backup_export_confirm_field'),
                    controller: _exportConfirmPassController,
                    obscureText: true,
                    style: TextStyle(color: inkPrimary),
                    decoration: InputDecoration(
                      hintText: 'Confirm passphrase',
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
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.unimpCoral,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: const Key('backup_export_submit_btn'),
                      style: FilledButton.styleFrom(
                        backgroundColor: inkPrimary,
                        foregroundColor: canvasBg,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: _isBusy ? null : _exportBackup,
                      icon: _isBusy
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: canvasBg,
                              ),
                            )
                          : const Icon(Icons.lock_outline_rounded, size: 18),
                      label: const Text(
                        'Copy Encrypted Backup',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ] else ...[
                  Text(
                    'Encrypted Backup Text',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    key: const Key('backup_import_payload_field'),
                    controller: _importPayloadController,
                    maxLines: 3,
                    style: TextStyle(color: inkPrimary, fontSize: 12.5),
                    decoration: InputDecoration(
                      hintText: 'Paste your backed-up text here',
                      filled: true,
                      fillColor: softBg,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Decryption Passphrase',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    key: const Key('backup_import_pass_field'),
                    controller: _importPassController,
                    obscureText: true,
                    style: TextStyle(color: inkPrimary),
                    decoration: InputDecoration(
                      hintText: 'Enter passphrase',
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
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Replace existing notes',
                      style: TextStyle(fontSize: 13.5),
                    ),
                    subtitle: const Text(
                      'Off merges imported notes with current ones',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    value: _replaceOnRestore,
                    onChanged: (v) => setState(() => _replaceOnRestore = v),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      _error!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.unimpCoral,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: const Key('backup_import_submit_btn'),
                      style: FilledButton.styleFrom(
                        backgroundColor: inkPrimary,
                        foregroundColor: canvasBg,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: _isBusy ? null : _importBackup,
                      icon: const Icon(Icons.restore_rounded, size: 18),
                      label: const Text(
                        'Decrypt & Restore',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Center(
                  child: TextButton(
                    onPressed: () {
                      widget.store.snoozeBackupReminder();
                      Navigator.of(context).pop();
                    },
                    child: Text(
                      'Continue Locally Without Backing Up',
                      style: TextStyle(fontSize: 12.5, color: inkSecondary),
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
