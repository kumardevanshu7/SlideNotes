import 'package:flutter/material.dart';
import '../services/auth_sync_service.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';
import 'sign_in_sheet.dart';

Future<void> showLoginAccountSheet({
  required BuildContext context,
  required AuthSyncService authSync,
  required NotesStore store,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _LoginAccountSheet(
      authSync: authSync,
      store: store,
    ),
  );
}

class _LoginAccountSheet extends StatefulWidget {
  final AuthSyncService authSync;
  final NotesStore store;

  const _LoginAccountSheet({
    required this.authSync,
    required this.store,
  });

  @override
  State<_LoginAccountSheet> createState() => _LoginAccountSheetState();
}

class _LoginAccountSheetState extends State<_LoginAccountSheet> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _cloudPassphraseController =
      TextEditingController();

  bool _isCreateMode = false;
  bool _obscurePassword = true;
  String? _localMessage;

  @override
  void initState() {
    super.initState();
    widget.authSync.clearError(notify: false);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _cloudPassphraseController.dispose();
    super.dispose();
  }

  Future<void> _submitEmailAuth() async {
    final email = _emailController.text.trim();
    final pass = _passwordController.text;
    final name = _nameController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() => _localMessage = 'Please enter a valid email address.');
      return;
    }
    if (pass.length < 6) {
      setState(() => _localMessage = 'Password must be at least 6 characters.');
      return;
    }
    setState(() => _localMessage = null);

    final ok = _isCreateMode
        ? await widget.authSync.registerWithEmail(email, pass, name)
        : await widget.authSync.signInWithEmail(email, pass);

    if (ok && mounted) {
      setState(() {
        _localMessage = _isCreateMode
            ? 'Account created & notes synced!'
            : 'Signed in & synced!';
      });
    }
  }

  Future<void> _forgotPassword() async {
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(
          () => _localMessage = 'Enter your email first to receive reset link.');
      return;
    }
    final ok = await widget.authSync.sendPasswordReset(email);
    if (ok && mounted) {
      setState(() => _localMessage = 'Password reset email sent to $email.');
    }
  }

  Future<void> _uploadCloudBackup() async {
    final pass = _cloudPassphraseController.text.trim();
    if (pass.length < 4) {
      setState(() => _localMessage = 'Enter a backup passphrase (min 4 chars).');
      return;
    }
    final ok = await widget.authSync.uploadEncryptedBackup(pass);
    if (ok && mounted) {
      setState(() => _localMessage =
          'AES-256 encrypted backup (including unlocked Vault) saved to Cloud!');
    }
  }

  Future<void> _restoreCloudBackup() async {
    final pass = _cloudPassphraseController.text.trim();
    if (pass.length < 4) {
      setState(() => _localMessage = 'Enter your backup passphrase to decrypt.');
      return;
    }
    final count = await widget.authSync.restoreEncryptedBackup(pass);
    if (count != null && mounted) {
      setState(() =>
          _localMessage = 'Restored $count items from encrypted Cloud backup!');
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

    return AnimatedBuilder(
      animation: widget.authSync,
      builder: (context, _) {
        final user = widget.authSync.user;
        final busy = widget.authSync.isBusy || widget.authSync.isSyncing;
        final err = widget.authSync.lastError;

        return Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: Container(
            decoration: BoxDecoration(
              color: canvasBg,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(28)),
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
                    const SizedBox(height: 18),
                    if (user == null) ...[
                      Row(
                        children: [
                          Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: AppColors.vaultIndigo.withOpacity(0.14),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.person_outline_rounded,
                              size: 24,
                              color: AppColors.vaultIndigo,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Account & Cloud Sync',
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.4,
                                    color: inkPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Sync public notes across devices. Vault stays end-to-end encrypted.',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: inkSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: false,
                              label: Text('Sign In'),
                            ),
                            ButtonSegment(
                              value: true,
                              label: Text('Create Account'),
                            ),
                          ],
                          selected: {_isCreateMode},
                          onSelectionChanged: (s) {
                            setState(() {
                              _isCreateMode = s.first;
                              _localMessage = null;
                            });
                            widget.authSync.clearError();
                          },
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (_isCreateMode) ...[
                        TextField(
                          key: const Key('login_name_field'),
                          controller: _nameController,
                          textCapitalization: TextCapitalization.words,
                          style: TextStyle(color: inkPrimary),
                          decoration: InputDecoration(
                            labelText: 'Your Name',
                            prefixIcon: const Icon(Icons.badge_outlined),
                            filled: true,
                            fillColor: softBg,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      TextField(
                        key: const Key('login_email_field'),
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        autocorrect: false,
                        style: TextStyle(color: inkPrimary),
                        decoration: InputDecoration(
                          labelText: 'Email Address',
                          prefixIcon: const Icon(Icons.mail_outline_rounded),
                          filled: true,
                          fillColor: softBg,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('login_password_field'),
                        controller: _passwordController,
                        obscureText: _obscurePassword,
                        style: TextStyle(color: inkPrimary),
                        decoration: InputDecoration(
                          labelText: 'Password',
                          prefixIcon: const Icon(Icons.lock_outline_rounded),
                          suffixIcon: IconButton(
                            onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword),
                            icon: Icon(_obscurePassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined),
                          ),
                          filled: true,
                          fillColor: softBg,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      if (!_isCreateMode)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: busy ? null : _forgotPassword,
                            child: const Text('Forgot password?'),
                          ),
                        )
                      else
                        const SizedBox(height: 12),
                      if (err != null || _localMessage != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: err != null
                                ? AppColors.unimpCoral.withOpacity(0.12)
                                : AppColors.impGreen.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            err ?? _localMessage!,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: err != null
                                  ? AppColors.unimpCoral
                                  : AppColors.impGreen,
                            ),
                          ),
                        ),
                      ],
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          key: const Key('login_submit_btn'),
                          style: FilledButton.styleFrom(
                            backgroundColor: inkPrimary,
                            foregroundColor: canvasBg,
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: busy ? null : _submitEmailAuth,
                          child: busy
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: canvasBg,
                                  ),
                                )
                              : Text(
                                  _isCreateMode ? 'Create Account' : 'Sign In',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(child: Divider(color: borderSubtle)),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              'or',
                              style: TextStyle(
                                  fontSize: 12, color: inkSecondary),
                            ),
                          ),
                          Expanded(child: Divider(color: borderSubtle)),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          key: const Key('login_google_btn'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            side: BorderSide(color: borderSubtle, width: 1.4),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: busy
                              ? null
                              : () => widget.authSync.signInWithGoogle(),
                          icon: const Icon(Icons.g_mobiledata_rounded, size: 24),
                          label: Text(
                            'Continue with Google',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: inkPrimary,
                            ),
                          ),
                        ),
                      ),
                    ] else ...[
                      // Signed-in state
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 24,
                            backgroundColor: AppColors.impGreen.withOpacity(0.18),
                            child: Text(
                              user.initials,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: AppColors.impGreen,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  user.displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    color: inkPrimary,
                                  ),
                                ),
                                Text(
                                  user.email,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: inkSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          TextButton.icon(
                            key: const Key('account_signout_btn'),
                            onPressed: busy
                                ? null
                                : () => widget.authSync.signOut(),
                            icon: const Icon(
                              Icons.logout_rounded,
                              size: 18,
                              color: AppColors.unimpCoral,
                            ),
                            label: const Text(
                              'Sign Out',
                              style: TextStyle(color: AppColors.unimpCoral),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: softBg,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.cloud_done_outlined,
                              color: AppColors.impGreen,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Public Notes & Collections Sync',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: inkPrimary,
                                    ),
                                  ),
                                  Text(
                                    widget.authSync.lastSyncAt == null
                                        ? 'Tap Sync Now to merge with Firestore'
                                        : 'Last synced ${_formatTime(widget.authSync.lastSyncAt!)}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: inkSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            FilledButton(
                              key: const Key('account_sync_now_btn'),
                              style: FilledButton.styleFrom(
                                backgroundColor: inkPrimary,
                                foregroundColor: canvasBg,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: busy
                                  ? null
                                  : () async {
                                      final ok = await widget.authSync
                                          .syncNow(silent: false);
                                      if (ok && mounted) {
                                        setState(() => _localMessage =
                                            'Public notes synced with cloud!');
                                      }
                                    },
                              child: Text(widget.authSync.isSyncing
                                  ? 'Syncing...'
                                  : 'Sync Now'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'Encrypted Cloud Backup (Includes Vault)',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Encrypted on your device with AES-256-GCM before upload — Firebase only stores ciphertext.',
                        style: TextStyle(fontSize: 12, color: inkSecondary),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _cloudPassphraseController,
                        obscureText: true,
                        style: TextStyle(color: inkPrimary),
                        decoration: InputDecoration(
                          labelText: 'Cloud Backup Passphrase',
                          hintText: 'Min 4 characters',
                          filled: true,
                          fillColor: softBg,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (err != null || _localMessage != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: err != null
                                ? AppColors.unimpCoral.withOpacity(0.12)
                                : AppColors.impGreen.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            err ?? _localMessage!,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: err != null
                                  ? AppColors.unimpCoral
                                  : AppColors.impGreen,
                            ),
                          ),
                        ),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: busy ? null : _uploadCloudBackup,
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.vaultIndigo,
                                foregroundColor: Colors.white,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 13),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              icon: const Icon(Icons.cloud_upload_outlined,
                                  size: 18),
                              label: const Text('Upload Backup'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: busy ? null : _restoreCloudBackup,
                              style: OutlinedButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 13),
                                side: BorderSide(color: borderSubtle),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              icon: const Icon(Icons.cloud_download_outlined,
                                  size: 18),
                              label: Text(
                                'Restore',
                                style: TextStyle(color: inkPrimary),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 14),
                    Center(
                      child: TextButton.icon(
                        onPressed: () {
                          Navigator.of(context).pop();
                          showBackupSheet(
                            context: context,
                            store: widget.store,
                          );
                        },
                        icon: Icon(Icons.shield_outlined,
                            size: 17, color: inkSecondary),
                        label: Text(
                          'Open Local File / Clipboard Backup',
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
      },
    );
  }

  String _formatTime(DateTime t) {
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return 'at $hh:$mm';
  }
}
