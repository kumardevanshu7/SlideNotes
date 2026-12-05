import 'package:flutter/material.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';

/// Prompts the user to create a Vault PIN (if none exists) or unlock their
/// existing Vault PIN right inside any open sheet or editor.
/// Returns `true` when Vault is unlocked after this flow.
Future<bool> ensureVaultUnlockedWithPrompt({
  required BuildContext context,
  required NotesStore store,
}) async {
  if (store.isVaultUnlocked) return true;
  final needsSetup = !store.hasVaultPin;
  final unlocked = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => needsSetup
        ? _SetupVaultPinDialog(store: store)
        : _UnlockVaultPinDialog(store: store),
  );
  return unlocked == true || store.isVaultUnlocked;
}

class _SetupVaultPinDialog extends StatefulWidget {
  final NotesStore store;

  const _SetupVaultPinDialog({required this.store});

  @override
  State<_SetupVaultPinDialog> createState() => _SetupVaultPinDialogState();
}

class _SetupVaultPinDialogState extends State<_SetupVaultPinDialog> {
  final TextEditingController _pinController = TextEditingController();
  final TextEditingController _confirmController = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _pinController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final p1 = _pinController.text.trim();
    final p2 = _confirmController.text.trim();
    if (!RegExp(r'^\d{4,6}$').hasMatch(p1)) {
      setState(() => _error = 'PIN must be 4 to 6 digits.');
      return;
    }
    if (p1 != p2) {
      setState(() => _error = 'PINs do not match.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    await widget.store.setVaultPin(p1);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);

    return AlertDialog(
      key: const Key('vault_setup_dialog'),
      backgroundColor: canvasBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(
        'Create Vault PIN',
        style: TextStyle(fontWeight: FontWeight.w700, color: inkPrimary),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Enter a 4–6 digit PIN to lock encrypted notes inside your Vault.',
            style: TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 14),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'New Vault PIN (4-6 digits)',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            key: const Key('vault_setup_pin_field'),
            controller: _pinController,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            autofocus: true,
            decoration: InputDecoration(
              hintText: 'Enter 4–6 digit PIN',
              counterText: '',
              filled: true,
              fillColor: softBg,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(
                  color: AppColors.vaultIndigo,
                  width: 1.5,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Confirm PIN',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            key: const Key('vault_setup_confirm_field'),
            controller: _confirmController,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            decoration: InputDecoration(
              hintText: 'Re-enter PIN',
              counterText: '',
              filled: true,
              fillColor: softBg,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(
                  color: AppColors.vaultIndigo,
                  width: 1.5,
                ),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.unimpCoral,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('vault_setup_submit_btn'),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.vaultIndigo,
            foregroundColor: Colors.white,
          ),
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Saving...' : 'Create PIN'),
        ),
      ],
    );
  }
}

class _UnlockVaultPinDialog extends StatefulWidget {
  final NotesStore store;

  const _UnlockVaultPinDialog({required this.store});

  @override
  State<_UnlockVaultPinDialog> createState() => _UnlockVaultPinDialogState();
}

class _UnlockVaultPinDialogState extends State<_UnlockVaultPinDialog> {
  final TextEditingController _pinController = TextEditingController();
  String? _error;
  bool _verifying = false;

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    final pin = _pinController.text.trim();
    if (!RegExp(r'^\d{4,6}$').hasMatch(pin)) {
      setState(() => _error = 'Enter your ${widget.store.pinLength}-digit PIN.');
      return;
    }
    if (widget.store.isVaultLockedOut) {
      setState(() => _error =
          'Locked out. Try again in ${widget.store.vaultLockoutRemainingSeconds}s.');
      return;
    }
    setState(() {
      _verifying = true;
      _error = null;
    });
    final ok = await widget.store.verifyVaultPin(pin);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _verifying = false;
        _error = widget.store.isVaultLockedOut
            ? 'Too many attempts. Locked for ${widget.store.vaultLockoutRemainingSeconds}s.'
            : 'Incorrect PIN. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);

    return AlertDialog(
      key: const Key('vault_unlock_dialog'),
      backgroundColor: canvasBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Row(
        children: [
          const Icon(Icons.lock_open_rounded, color: AppColors.vaultIndigo),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Unlock Vault',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w700, color: inkPrimary),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Enter your ${widget.store.pinLength}-digit Vault PIN to move notes into Vault.',
            style: const TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 14),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Vault PIN',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            key: const Key('vault_unlock_pin_field'),
            controller: _pinController,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            autofocus: true,
            onSubmitted: (_) => _unlock(),
            decoration: InputDecoration(
              hintText: 'Enter Vault PIN',
              counterText: '',
              filled: true,
              fillColor: softBg,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(
                  color: AppColors.vaultIndigo,
                  width: 1.5,
                ),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.unimpCoral,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('vault_unlock_submit_btn'),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.vaultIndigo,
            foregroundColor: Colors.white,
          ),
          onPressed: _verifying ? null : _unlock,
          child: Text(_verifying ? 'Unlocking...' : 'Unlock'),
        ),
      ],
    );
  }
}
