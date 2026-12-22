import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/note_models.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';
import 'ball_action_artwork.dart';
import 'skeleton_loaders.dart';
import 'sticky_note_card.dart';
import 'vault_password_sheet.dart';

enum _VaultFilter {
  all,
  notes,
  passwords,
}

enum _PinFlowMode {
  unlock,
  createNew,
  confirmNew,
  verifyOldBeforeChange,
}

class VaultView extends StatefulWidget {
  final NotesStore store;
  final ValueChanged<StickyNote> onTapNote;
  final ValueChanged<StickyNote> onMenuNote;
  final VoidCallback onAddVaultNote;
  final String searchQuery;

  const VaultView({
    super.key,
    required this.store,
    required this.onTapNote,
    required this.onMenuNote,
    required this.onAddVaultNote,
    this.searchQuery = '',
  });

  @override
  State<VaultView> createState() => _VaultViewState();
}

class _VaultViewState extends State<VaultView>
    with SingleTickerProviderStateMixin {
  String _enteredPin = '';
  String? _firstSetupPin;
  String? _errorText;
  _PinFlowMode _pinFlowMode = _PinFlowMode.unlock;
  int _setupPinLength = 4;
  bool _isBusy = false;
  _VaultFilter _filter = _VaultFilter.all;

  late final AnimationController _shakeController;
  Timer? _lockoutTicker;
  Timer? _submitTimer;
  String? _lastAccountUid;

  @override
  void initState() {
    super.initState();
    _lastAccountUid = widget.store.activeAccountUid;
    widget.store.addListener(_onStoreChanged);
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );
    _syncLockoutTimer();
  }

  void _onStoreChanged() {
    if (!mounted) return;
    final uidChanged = _lastAccountUid != widget.store.activeAccountUid;
    final lockedDuringChange = !widget.store.isVaultUnlocked &&
        _pinFlowMode != _PinFlowMode.unlock &&
        widget.store.hasVaultPin;
    if (uidChanged || lockedDuringChange) {
      _submitTimer?.cancel();
      _lastAccountUid = widget.store.activeAccountUid;
      setState(() {
        _pinFlowMode = _PinFlowMode.unlock;
        _enteredPin = '';
        _firstSetupPin = null;
        _errorText = null;
      });
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStoreChanged);
    _submitTimer?.cancel();
    _lockoutTicker?.cancel();
    _shakeController.dispose();
    super.dispose();
  }

  void _syncLockoutTimer() {
    _lockoutTicker?.cancel();
    if (widget.store.isVaultLockedOut) {
      _lockoutTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {});
        if (!widget.store.isVaultLockedOut) {
          _lockoutTicker?.cancel();
        }
      });
    }
  }

  int get _activeTargetLen {
    if (!widget.store.hasVaultPin ||
        _pinFlowMode == _PinFlowMode.createNew ||
        _pinFlowMode == _PinFlowMode.confirmNew) {
      return _setupPinLength;
    }
    return widget.store.pinLength;
  }

  void _onDigit(String digit) {
    if (_isBusy || widget.store.isVaultLockedOut) return;
    if (_enteredPin.length >= _activeTargetLen) return;
    HapticFeedback.selectionClick();
    setState(() {
      _enteredPin += digit;
      _errorText = null;
    });

    if (_enteredPin.length == _activeTargetLen) {
      _submitTimer?.cancel();
      _submitTimer = Timer(const Duration(milliseconds: 90), _submitPin);
    }
  }

  void _onBackspace() {
    if (_isBusy || _enteredPin.isEmpty) return;
    _submitTimer?.cancel();
    HapticFeedback.selectionClick();
    setState(() {
      _enteredPin = _enteredPin.substring(0, _enteredPin.length - 1);
      _errorText = null;
    });
  }

  Future<void> _submitPin() async {
    if (!mounted || _isBusy) return;
    if (_enteredPin.length != _activeTargetLen) return;
    setState(() => _isBusy = true);

    try {
      if (!widget.store.hasVaultPin ||
          _pinFlowMode == _PinFlowMode.createNew ||
          _pinFlowMode == _PinFlowMode.confirmNew) {
        if (_firstSetupPin == null) {
          setState(() {
            _firstSetupPin = _enteredPin;
            _enteredPin = '';
            _pinFlowMode = _PinFlowMode.confirmNew;
            _errorText = null;
          });
        } else if (_firstSetupPin == _enteredPin) {
          await widget.store.setVaultPin(_enteredPin);
          if (!mounted) return;
          setState(() {
            _enteredPin = '';
            _firstSetupPin = null;
            _pinFlowMode = _PinFlowMode.unlock;
            _errorText = null;
          });
        } else {
          _triggerError('PINs did not match. Try again.');
          setState(() {
            _firstSetupPin = null;
            _enteredPin = '';
            _pinFlowMode = _PinFlowMode.createNew;
          });
        }
        return;
      }

      if (_pinFlowMode == _PinFlowMode.verifyOldBeforeChange) {
        // Use verifyVaultPin (not checkPinOnly) so decrypted Vault data stays loaded before PIN re-encryption
        final ok = await widget.store.verifyVaultPin(_enteredPin);
        if (!mounted) return;
        if (ok) {
          setState(() {
            _enteredPin = '';
            _firstSetupPin = null;
            _pinFlowMode = _PinFlowMode.createNew;
            _errorText = null;
          });
        } else {
          _syncLockoutTimer();
          _triggerError(_buildWrongPinMessage());
          setState(() => _enteredPin = '');
        }
        return;
      }

      // Standard Unlock
      final ok = await widget.store.verifyVaultPin(_enteredPin);
      if (!mounted) return;
      if (ok) {
        setState(() {
          _enteredPin = '';
          _errorText = null;
        });
      } else {
        _syncLockoutTimer();
        _triggerError(_buildWrongPinMessage());
        setState(() => _enteredPin = '');
      }
    } catch (e) {
      if (mounted) {
        _triggerError(e.toString().replaceFirst('StateError: ', ''));
        setState(() => _enteredPin = '');
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  String _buildWrongPinMessage() {
    final secs = widget.store.vaultLockoutRemainingSeconds;
    if (secs > 0) {
      return 'Too many attempts. Locked for ${secs}s.';
    }
    final remaining = 5 - widget.store.failedPinAttempts;
    if (remaining > 0 && remaining <= 2) {
      return 'Incorrect PIN ($remaining attempt${remaining == 1 ? '' : 's'} left).';
    }
    return 'Incorrect PIN. Try again.';
  }

  void _triggerError(String msg) {
    HapticFeedback.heavyImpact();
    _shakeController.forward(from: 0);
    setState(() => _errorText = msg);
  }

  Future<void> _confirmForgotPinReset() async {
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: canvasBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Reset Vault & Erase Contents?',
          style: TextStyle(fontWeight: FontWeight.w700, color: inkPrimary),
        ),
        content: const Text(
          'Because Vault data is encrypted with your PIN-protected key, forgetting your PIN cannot be recovered. Resetting will permanently erase all Vault notes and saved passwords.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.unimpCoral,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Erase & Reset Vault'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await widget.store.resetVaultCompletely();
      if (!mounted) return;
      setState(() {
        _enteredPin = '';
        _firstSetupPin = null;
        _pinFlowMode = _PinFlowMode.createNew;
        _errorText = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isBusy && !widget.store.isVaultUnlocked) {
      return const Padding(
        padding: EdgeInsets.only(top: 14),
        child: NotesGridSkeleton(viewMode: NotesViewMode.grid2, count: 4),
      );
    }

    if (widget.store.pinMetaCorrupted ||
        (widget.store.hasEncryptedVaultOnDisk && !widget.store.hasVaultPin)) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                size: 42,
                color: AppColors.unimpCoral,
              ),
              const SizedBox(height: 12),
              Text(
                'Vault PIN Metadata Unreadable',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.inkPrimaryOf(context),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'An encrypted Vault exists on this device, but its PIN metadata was damaged. To prevent accidental data loss, creating a new PIN is blocked unless you reset the Vault.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: AppColors.inkSecondaryOf(context),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.unimpCoral,
                  foregroundColor: Colors.white,
                ),
                onPressed: _confirmForgotPinReset,
                child: const Text('Reset Vault & Erase Contents'),
              ),
            ],
          ),
        ),
      );
    }

    if (!widget.store.hasVaultPin ||
        _pinFlowMode == _PinFlowMode.createNew ||
        _pinFlowMode == _PinFlowMode.confirmNew) {
      return _buildPinPad(
        title: _firstSetupPin == null
            ? (!widget.store.hasVaultPin ? 'Create Vault PIN' : 'New Vault PIN')
            : 'Confirm Vault PIN',
        subtitle: _firstSetupPin == null
            ? 'Protect encrypted notes and device passwords with a $_setupPinLength-digit PIN.'
            : 'Re-enter your $_setupPinLength-digit PIN to confirm.',
        showLengthChoice: _firstSetupPin == null,
        showCancel: widget.store.hasVaultPin,
        showForgot: false,
      );
    }

    if (_pinFlowMode == _PinFlowMode.verifyOldBeforeChange) {
      return _buildPinPad(
        title: 'Verify Current PIN',
        subtitle: 'Enter your current PIN before setting a new one.',
        showLengthChoice: false,
        showCancel: true,
        showForgot: false,
      );
    }

    if (!widget.store.isVaultUnlocked) {
      return _buildPinPad(
        title: 'Vault Locked',
        subtitle:
            'Enter your ${widget.store.pinLength}-digit PIN to decrypt notes & passwords.',
        showLengthChoice: false,
        showCancel: false,
        showForgot: true,
      );
    }

    final q = widget.searchQuery.trim().toLowerCase();
    final vaultNotes = q.isEmpty
        ? widget.store.vaultNotes
        : widget.store.vaultNotes
            .where((n) =>
                n.title.toLowerCase().contains(q) ||
                n.content.toLowerCase().contains(q))
            .toList();
    final vaultPasswords = q.isEmpty
        ? widget.store.vaultPasswords
        : widget.store.vaultPasswords
            .where((p) =>
                p.title.toLowerCase().contains(q) ||
                p.subtitle.toLowerCase().contains(q))
            .toList();
    final softBg = AppColors.surfaceSoftOf(context);
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    final showPasswords =
        _filter == _VaultFilter.all || _filter == _VaultFilter.passwords;
    final showNotes =
        _filter == _VaultFilter.all || _filter == _VaultFilter.notes;

    final gridItems = <Widget>[
      if (showPasswords)
        for (final entry in vaultPasswords)
          VaultPasswordCard(
            key: Key('vault_pwd_${entry.id}'),
            entry: entry,
            onTap: () => showVaultPasswordSheet(
              context: context,
              store: widget.store,
              existingEntry: entry,
            ),
          ),
      if (showNotes)
        for (final note in vaultNotes)
          StickyNoteCard(
            key: Key('vault_note_${note.id}'),
            note: note,
            collectionLabel: widget.store.collectionName(note.collectionId),
            onTap: () => widget.onTapNote(note),
            onMenuTap: () => widget.onMenuNote(note),
            onToggleChecklistLine: (lineIdx) {
              final nextContent =
                  NotePointParser.toggleChecklistLine(note.content, lineIdx);
              widget.store.updateNote(note.copyWith(content: nextContent));
            },
          ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: softBg,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.verified_user_outlined,
                size: 18,
                color: AppColors.vaultIndigo,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Vault Unlocked • Your Eyes Only',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: inkPrimary,
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: inkSecondary,
                ),
                onPressed: () {
                  setState(() {
                    _pinFlowMode = _PinFlowMode.verifyOldBeforeChange;
                    _firstSetupPin = null;
                    _enteredPin = '';
                    _errorText = null;
                  });
                },
                child: const Text('PIN', style: TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 4),
              FilledButton.tonal(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: inkPrimary,
                  foregroundColor: canvasBg,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: widget.store.lockVault,
                child: const Text('Lock', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _VaultFilterChip(
                      label: 'All',
                      selected: _filter == _VaultFilter.all,
                      onTap: () => setState(() => _filter = _VaultFilter.all),
                    ),
                    const SizedBox(width: 6),
                    _VaultFilterChip(
                      label: 'Notes (${vaultNotes.length})',
                      selected: _filter == _VaultFilter.notes,
                      onTap: () =>
                          setState(() => _filter = _VaultFilter.notes),
                    ),
                    const SizedBox(width: 6),
                    _VaultFilterChip(
                      label: 'Passwords (${vaultPasswords.length})',
                      selected: _filter == _VaultFilter.passwords,
                      onTap: () =>
                          setState(() => _filter = _VaultFilter.passwords),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              key: const Key('vault_add_password_btn'),
              onTap: () => showVaultPasswordSheet(
                context: context,
                store: widget.store,
              ),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.vaultIndigo,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: borderSubtle.withOpacity(0.1)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.key_rounded, size: 13, color: Colors.white),
                    SizedBox(width: 4),
                    Text(
                      '+ Password',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (gridItems.isEmpty)
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (q.isNotEmpty) ...[
                      const BallActionArtwork(
                        key: Key('not_found_notes_ball_img'),
                        assetPath: BallActionAssets.notFoundNotes,
                        size: 114,
                        fallbackIcon: Icons.search_off_rounded,
                        fallbackColor: AppColors.vaultIndigo,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No matching Vault items',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Try a different search keyword in Vault.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: inkSecondary,
                        ),
                      ),
                    ] else ...[
                      Container(
                        width: 60,
                        height: 60,
                        decoration: BoxDecoration(
                          color: softBg,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: const Icon(
                          Icons.lock_open_rounded,
                          size: 28,
                          color: AppColors.vaultIndigo,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Vault is Empty',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Save encrypted notes, phone lock patterns (9 dots), PINs, or passwords safely.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: inkSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.vaultIndigo,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () => showVaultPasswordSheet(
                            context: context,
                            store: widget.store,
                          ),
                          icon: const Icon(Icons.pattern_rounded, size: 18),
                          label: const Text('Add Password'),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: inkPrimary,
                            side: BorderSide(color: borderSubtle),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: widget.onAddVaultNote,
                          icon: const Icon(Icons.note_add_outlined, size: 18),
                          label: const Text('Add Note'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          )
        else if (widget.store.viewMode == NotesViewMode.list)
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.only(top: 4, bottom: 96),
              itemCount: gridItems.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) => gridItems[index],
            ),
          )
        else
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.only(top: 4, bottom: 96),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: widget.store.viewMode == NotesViewMode.grid3
                    ? 3
                    : widget.store.viewMode == NotesViewMode.grid1
                        ? 1
                        : 2,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: widget.store.viewMode == NotesViewMode.grid1
                    ? 2.35
                    : widget.store.viewMode == NotesViewMode.grid3
                        ? 0.78
                        : 0.94,
              ),
              itemCount: gridItems.length,
              itemBuilder: (context, index) => gridItems[index],
            ),
          ),
      ],
    );
  }

  Widget _buildPinPad({
    required String title,
    required String subtitle,
    required bool showLengthChoice,
    required bool showCancel,
    required bool showForgot,
  }) {
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);
    final lockoutSecs = widget.store.vaultLockoutRemainingSeconds;
    final disabled = _isBusy || lockoutSecs > 0;

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 84, top: 8),
      child: Column(
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: softBg,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              lockoutSecs > 0
                  ? Icons.timer_outlined
                  : Icons.lock_outline_rounded,
              size: 26,
              color: lockoutSecs > 0 ? AppColors.unimpCoral : inkPrimary,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
              color: inkPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: inkSecondary,
              ),
            ),
          ),
          if (showLengthChoice) ...[
            const SizedBox(height: 12),
            SegmentedButton<int>(
              showSelectedIcon: false,
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
              ),
              segments: const [
                ButtonSegment(value: 4, label: Text('4 Digits')),
                ButtonSegment(value: 6, label: Text('6 Digits')),
              ],
              selected: {_setupPinLength},
              onSelectionChanged: (s) {
                setState(() {
                  _setupPinLength = s.first;
                  _enteredPin = '';
                });
              },
            ),
          ],
          const SizedBox(height: 20),
          AnimatedBuilder(
            animation: _shakeController,
            builder: (context, child) {
              final t = _shakeController.value;
              final dx = t == 0
                  ? 0.0
                  : 10.0 *
                      (1 - t) *
                      ((t * 16).floor().isEven ? 1.0 : -1.0);
              return Transform.translate(offset: Offset(dx, 0), child: child);
            },
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(_activeTargetLen, (i) {
                final filled = i < _enteredPin.length;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  margin: const EdgeInsets.symmetric(horizontal: 7),
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: filled ? inkPrimary : softBg,
                    border: Border.all(
                      color: filled
                          ? inkPrimary
                          : inkMuted.withOpacity(0.5),
                      width: 1.5,
                    ),
                  ),
                );
              }),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 20,
            child: lockoutSecs > 0
                ? Text(
                    'Too many wrong attempts. Try again in ${lockoutSecs}s',
                    key: const Key('vault_lockout_text'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.unimpCoral,
                    ),
                  )
                : (_errorText != null
                    ? Text(
                        _errorText!,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.unimpCoral,
                        ),
                      )
                    : null),
          ),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 270),
            child: Opacity(
              opacity: disabled ? 0.45 : 1.0,
              child: Column(
                children: [
                  for (final row in const [
                    ['1', '2', '3'],
                    ['4', '5', '6'],
                    ['7', '8', '9'],
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: row
                            .map((d) => _PinKeyButton(
                                  key: Key('pin_key_$d'),
                                  label: d,
                                  onTap: disabled ? null : () => _onDigit(d),
                                ))
                            .toList(),
                      ),
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      if (showCancel)
                        _PinKeyButton(
                          label: '✕',
                          isMuted: true,
                          onTap: () => setState(() {
                            _pinFlowMode = _PinFlowMode.unlock;
                            _firstSetupPin = null;
                            _enteredPin = '';
                            _errorText = null;
                          }),
                        )
                      else
                        const SizedBox(width: 68, height: 54),
                      _PinKeyButton(
                        key: const Key('pin_key_0'),
                        label: '0',
                        onTap: disabled ? null : () => _onDigit('0'),
                      ),
                      _PinIconButton(
                        key: const Key('pin_key_back'),
                        icon: Icons.backspace_outlined,
                        onTap: disabled ? null : _onBackspace,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (showForgot) ...[
            const SizedBox(height: 12),
            TextButton(
              key: const Key('vault_forgot_pin_btn'),
              onPressed: _confirmForgotPinReset,
              child: Text(
                'Forgot PIN? Reset Vault',
                style: TextStyle(fontSize: 12.5, color: inkSecondary),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _VaultFilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _VaultFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? softBg : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? inkPrimary : borderSubtle,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? inkPrimary : inkSecondary,
          ),
        ),
      ),
    );
  }
}

class _PinKeyButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool isMuted;

  const _PinKeyButton({
    super.key,
    required this.label,
    required this.onTap,
    this.isMuted = false,
  });

  @override
  Widget build(BuildContext context) {
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);

    return Material(
      color: softBg,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: SizedBox(
          width: 68,
          height: 54,
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: isMuted ? 18 : 22,
                fontWeight: FontWeight.w600,
                color: isMuted ? inkSecondary : inkPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PinIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;

  const _PinIconButton({
    super.key,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final inkPrimary = AppColors.inkPrimaryOf(context);

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: SizedBox(
          width: 68,
          height: 54,
          child: Center(
            child: Icon(
              icon,
              size: 22,
              color: inkPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
