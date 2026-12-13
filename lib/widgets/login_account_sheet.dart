import 'package:flutter/material.dart';
import '../services/auth_sync_service.dart';
import '../services/pro_access.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';
import 'admin_console_sheet.dart';
import 'ball_action_artwork.dart';
import 'pro_invoice_sheet.dart';
import 'pro_plan_sheet.dart';
import 'profile_onboarding_sheet.dart';
import 'sign_in_sheet.dart';
import 'skeleton_loaders.dart';
import 'vault_pin_dialog.dart';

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
  final TextEditingController _cloudPassphraseController =
      TextEditingController();
  final TextEditingController _cloudPassphraseConfirmController =
      TextEditingController();
  String? _localMessage;
  bool _justSignedOut = false;

  @override
  void initState() {
    super.initState();
    widget.authSync.clearError(notify: false);
  }

  @override
  void dispose() {
    _cloudPassphraseController.dispose();
    _cloudPassphraseConfirmController.dispose();
    super.dispose();
  }

  Future<void> _handleGoogleSignIn() async {
    setState(() {
      _localMessage = null;
      _justSignedOut = false;
    });
    final ok = await widget.authSync.signInWithGoogle();
    if (!ok || !mounted) return;
    if (widget.authSync.needsOnboarding) {
      // Pop account sheet and let HomeScreen's listener open onboarding safely
      Navigator.of(context).pop();
    } else {
      setState(() => _localMessage = 'Signed in with Google & synced!');
    }
  }

  Future<void> _uploadCloudBackup() async {
    if (!ProAccess.hasPro(
      widget.authSync.user,
      hasPaidPlan: widget.authSync.hasPaidPlan,
      adminForceFree: widget.store.adminForceFree,
    )) {
      await showProFeatureDialog(
        context: context,
        feature: ProFeature.cloudEncryptedBackup,
        isSignedIn: widget.authSync.isSignedIn,
        onViewPlans: () => showProPlanSheet(
          context: context,
          user: widget.authSync.user,
          hasPro: ProAccess.hasPro(
            widget.authSync.user,
            hasPaidPlan: widget.authSync.hasPaidPlan,
            adminForceFree: widget.store.adminForceFree,
          ),
          store: widget.store,
          authSync: widget.authSync,
        ),
      );
      return;
    }
    final pass = _cloudPassphraseController.text.trim();
    final confirm = _cloudPassphraseConfirmController.text.trim();
    if (pass.length < 4) {
      setState(
          () => _localMessage = 'Enter a backup passphrase (min 4 chars).');
      return;
    }
    if (confirm.isNotEmpty && pass != confirm) {
      setState(() => _localMessage = 'Passphrases do not match.');
      return;
    }
    if (!widget.store.isVaultUnlocked &&
        (widget.store.hasVaultPin ||
            widget.store.hasEncryptedVaultOnDisk ||
            widget.store.vaultCount > 0)) {
      final unlocked = await ensureVaultUnlockedWithPrompt(
        context: context,
        store: widget.store,
      );
      if (!mounted) return;
      if (!unlocked) {
        setState(() => _localMessage =
            'Vault was not unlocked — uploading public notes only or unlock Vault to include secrets.');
      }
    }
    final ok = await widget.authSync.uploadEncryptedBackup(pass);
    if (ok && mounted) {
      setState(() => _localMessage = widget.store.isVaultUnlocked
          ? 'Private backup (including Vault) safely saved to Cloud!'
          : 'Public notes backed up to Cloud (Vault stayed locked and was not included).');
    }
  }

  Future<void> _restoreCloudBackup() async {
    if (!ProAccess.hasPro(
      widget.authSync.user,
      hasPaidPlan: widget.authSync.hasPaidPlan,
      adminForceFree: widget.store.adminForceFree,
    )) {
      await showProFeatureDialog(
        context: context,
        feature: ProFeature.cloudEncryptedBackup,
        isSignedIn: widget.authSync.isSignedIn,
        onViewPlans: () => showProPlanSheet(
          context: context,
          user: widget.authSync.user,
          hasPro: ProAccess.hasPro(
            widget.authSync.user,
            hasPaidPlan: widget.authSync.hasPaidPlan,
            adminForceFree: widget.store.adminForceFree,
          ),
          store: widget.store,
          authSync: widget.authSync,
        ),
      );
      return;
    }
    final pass = _cloudPassphraseController.text.trim();
    if (pass.length < 4) {
      setState(
          () => _localMessage = 'Enter your backup passphrase to decrypt.');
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
    final result = await widget.authSync.restoreEncryptedBackupDetailed(pass);
    if (result != null && mounted) {
      setState(() => _localMessage = result.vaultSkippedLocked
          ? 'Restored ${result.importedCount} public items (Vault items were skipped because Vault is locked).'
          : 'Restored ${result.importedCount} items from encrypted Cloud backup!');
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
      animation: Listenable.merge([widget.authSync, widget.store]),
      builder: (context, _) {
        final user = widget.authSync.user;
        final busy = widget.authSync.isBusy || widget.authSync.isSyncing;
        final err = widget.authSync.lastError;
        final isAdmin = ProAccess.isAdmin(user);
        final hasPro = ProAccess.hasPro(
          user,
          hasPaidPlan: widget.authSync.hasPaidPlan,
          adminForceFree: widget.store.adminForceFree,
        );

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
                      if (_justSignedOut) ...[
                        Container(
                          key: const Key('logout_ball_card'),
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                          decoration: BoxDecoration(
                            color: softBg,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: Colors.blueAccent.withOpacity(0.28),
                            ),
                          ),
                          child: Column(
                            children: [
                              const BallActionArtwork(
                                key: Key('logout_ball_img'),
                                assetPath: BallActionAssets.logout,
                                size: 114,
                                fallbackIcon: Icons.logout_rounded,
                                fallbackColor: Colors.blueAccent,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'Signed Out Safely',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: inkPrimary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Your notes stay saved on this device. Sign in again anytime to resume cloud sync.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.4,
                                  color: inkSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        Row(
                          children: [
                            Container(
                              width: 52,
                              height: 52,
                              padding: const EdgeInsets.all(7),
                              decoration: BoxDecoration(
                                color: AppColors.isDark(context)
                                    ? const Color(0xFF142A23)
                                    : const Color(0xFFEFFCF6),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: AppColors.impGreen.withOpacity(0.28),
                                ),
                              ),
                              child: const SlideNotesLogoMark(size: 36),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Google Sign-In & Sync',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.4,
                                      color: inkPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'Sign in or create your Slide Notes profile securely with Google.',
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
                      ],
                      const SizedBox(height: 20),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: softBg,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'What you get with Google Sign-In',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: inkPrimary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '• Sync public notes & collections across devices\n• Personalized username & profession profile\n• Vault stays locked & encrypted on your device',
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.45,
                                color: inkSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (err != null || _localMessage != null) ...[
                        const SizedBox(height: 14),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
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
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          key: const Key('login_google_btn'),
                          style: FilledButton.styleFrom(
                            backgroundColor: inkPrimary,
                            foregroundColor: canvasBg,
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: busy ? null : _handleGoogleSignIn,
                          icon: busy
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: canvasBg,
                                  ),
                                )
                              : const Icon(Icons.g_mobiledata_rounded, size: 26),
                          label: Text(
                            busy ? 'Signing in...' : 'Continue with Google',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        key: const Key('account_pro_plan_btn'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(46),
                          foregroundColor: inkPrimary,
                          side: BorderSide(color: borderSubtle),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: () {
                          showProPlanSheet(
                            context: context,
                            user: user,
                            hasPro: hasPro,
                            store: widget.store,
                            authSync: widget.authSync,
                          );
                        },
                        icon: const SlideNotesLogoMark(size: 20, isPro: true),
                        label: const Text(
                          'View Pro Unlimited Plans',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ] else ...[
                      Row(
                        children: [
                          ProAvatarBadge(
                            initials: user.initials,
                            hasPro: hasPro,
                            radius: 22,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        user.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w800,
                                          color: inkPrimary,
                                        ),
                                      ),
                                    ),
                                    if (hasPro) ...[
                                      const SizedBox(width: 6),
                                      const ProBadgePill(compact: true),
                                    ],
                                  ],
                                ),
                                Text(
                                  user.username.isNotEmpty
                                      ? '@${user.username} • ${user.profession}'
                                      : user.email,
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
                          IconButton(
                            key: const Key('account_signout_btn'),
                            tooltip: 'Sign Out',
                            onPressed: busy
                                ? null
                                : () async {
                                    await widget.authSync.signOut();
                                    if (mounted) {
                                      setState(() {
                                        _justSignedOut = true;
                                        _localMessage = null;
                                      });
                                    }
                                  },
                            icon: const Icon(
                              Icons.logout_rounded,
                              size: 20,
                              color: AppColors.unimpCoral,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            key: const Key('edit_profile_btn'),
                            onPressed: busy
                                ? null
                                : () async {
                                    await showProfileOnboardingSheet(
                                      context: context,
                                      authSync: widget.authSync,
                                      allowCancel: true,
                                    );
                                  },
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            label: Text(
                              user.isProfileComplete
                                  ? 'Edit Profile (@${user.username})'
                                  : 'Complete Profile Onboarding',
                            ),
                          ),
                          FilledButton.icon(
                            key: const Key('account_pro_plan_btn'),
                            style: FilledButton.styleFrom(
                              backgroundColor: hasPro
                                  ? AppColors.vaultIndigo
                                  : AppColors.impGreen,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: () {
                              showProPlanSheet(
                                context: context,
                                user: user,
                                hasPro: hasPro,
                                store: widget.store,
                                authSync: widget.authSync,
                              );
                            },
                            icon: SlideNotesLogoMark(
                              size: 18,
                              isPro: hasPro,
                            ),
                            label: Text(
                              isAdmin
                                  ? (hasPro ? 'Admin Pro • Active' : 'Admin (Unpro Preview)')
                                  : 'Go Unlimited',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (widget.authSync.latestEntitlement != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          key: const Key('account_pro_invoice_card'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: softBg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: (widget.authSync.latestEntitlement!
                                              .status
                                              .toLowerCase() ==
                                          'refunded'
                                      ? AppColors.unimpCoral
                                      : AppColors.impGreen)
                                  .withOpacity(0.45),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.receipt_long_rounded,
                                size: 20,
                                color: widget.authSync.latestEntitlement!.status
                                            .toLowerCase() ==
                                        'refunded'
                                    ? AppColors.unimpCoral
                                    : AppColors.impGreen,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      widget.authSync.latestEntitlement!
                                          .planTitle,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: inkPrimary,
                                      ),
                                    ),
                                    Text(
                                      widget.authSync.latestEntitlement!.status
                                                  .toLowerCase() ==
                                              'refunded'
                                          ? 'Refunded • Pro Revoked'
                                          : widget.authSync.latestEntitlement!
                                                      .expiresAt !=
                                                  null
                                              ? 'Expires ${formatShortDate(widget.authSync.latestEntitlement!.expiresAt)}'
                                              : 'Active Pro Membership',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: inkSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              TextButton(
                                key: const Key('account_view_invoice_btn'),
                                onPressed: () => showProInvoiceSheet(
                                  context: context,
                                  entitlement:
                                      widget.authSync.latestEntitlement!,
                                  allInvoices: widget.authSync.invoiceHistory,
                                  userName: user.displayName,
                                  authSync: widget.authSync,
                                ),
                                child: Text(
                                  widget.authSync.invoiceHistory.length > 1
                                      ? 'All Logs (${widget.authSync.invoiceHistory.length})'
                                      : 'View Invoice',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (isAdmin) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: softBg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: borderSubtle),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                hasPro
                                    ? Icons.admin_panel_settings_rounded
                                    : Icons.visibility_outlined,
                                size: 18,
                                color: hasPro
                                    ? AppColors.vaultIndigo
                                    : inkSecondary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  hasPro
                                      ? 'Admin Pro Mode Active'
                                      : 'Admin Previewing Free Mode',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: inkPrimary,
                                  ),
                                ),
                              ),
                              Switch(
                                key: const Key('account_admin_pro_switch'),
                                value: !widget.store.adminForceFree,
                                onChanged: (v) =>
                                    widget.store.setAdminForceFree(!v),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        InkWell(
                          key: const Key('admin_console_entry_card'),
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => showAdminConsoleSheet(
                            context: context,
                            authSync: widget.authSync,
                          ),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.vaultIndigo.withOpacity(0.10),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: AppColors.vaultIndigo.withOpacity(0.35),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.insights_rounded,
                                  size: 20,
                                  color: AppColors.vaultIndigo,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Admin Console • Users & Payments',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800,
                                          color: inkPrimary,
                                        ),
                                      ),
                                      Text(
                                        'See signed-in users, plans & ₹ revenue',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: inkSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  color: AppColors.vaultIndigo,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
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
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Encrypted Cloud Backup (Includes Vault)',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: inkPrimary,
                              ),
                            ),
                          ),
                          if (!hasPro) ...[
                            const SizedBox(width: 8),
                            const ProBadgePill(compact: true),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Locked with your passphrase on this device before saving to Cloud — only you can open it.',
                        style: TextStyle(fontSize: 12, color: inkSecondary),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Cloud Backup Passphrase',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _cloudPassphraseController,
                        obscureText: true,
                        style: TextStyle(color: inkPrimary),
                        decoration: InputDecoration(
                          hintText: 'Min 4 characters',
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
                        controller: _cloudPassphraseConfirmController,
                        obscureText: true,
                        style: TextStyle(color: inkPrimary),
                        decoration: InputDecoration(
                          hintText: 'Confirm passphrase (for new upload)',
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
                      if (busy) ...[
                        const CardListSkeleton(rows: 2),
                        const SizedBox(height: 12),
                      ],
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
                              icon: Icon(
                                hasPro
                                    ? Icons.cloud_upload_outlined
                                    : Icons.workspace_premium_rounded,
                                size: 18,
                              ),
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
                          'Open Local Clipboard Backup',
                          style: TextStyle(fontSize: 12.5, color: inkSecondary),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Divider(
                      height: 1,
                      color: AppColors.borderSubtleOf(context),
                    ),
                    const SizedBox(height: 14),
                    Center(
                      child: InkWell(
                        key: const Key('arigato_labs_footer_btn'),
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => _showArigatoLabsDialog(context),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          child: Column(
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Image.asset(
                                    'assets/branding/arigato-single-logo.png',
                                    width: 18,
                                    height: 18,
                                    fit: BoxFit.contain,
                                    errorBuilder: (_, __, ___) => Icon(
                                      Icons.auto_awesome_rounded,
                                      size: 16,
                                      color: inkSecondary,
                                    ),
                                  ),
                                  const SizedBox(width: 7),
                                  Text(
                                    'Arigato Labs',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      color: inkPrimary,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.info_outline_rounded,
                                    size: 14,
                                    color: inkSecondary,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Copyright © 2026 Arigato Labs. All Rights Reserved.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: inkSecondary,
                                ),
                              ),
                            ],
                          ),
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

  Future<void> _showArigatoLabsDialog(BuildContext context) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1A1B20) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        contentPadding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withOpacity(0.06)
                    : const Color(0xFFF6F6F9),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Image.asset(
                'assets/branding/arigato-labs-logo.png',
                height: 36,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => Text(
                  'ARIGATO LABS',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: inkPrimary,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Slide Notes is crafted by Arigato Labs — focused on fast, private, and joyful productivity apps.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: inkSecondary,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withOpacity(0.04)
                    : const Color(0xFFF8F9FB),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AppColors.borderSubtleOf(context),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Built by Kumar Devanshu',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: inkPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Support: kumardevanshu3001@gmail.com',
                    style: TextStyle(fontSize: 11.5, color: inkSecondary),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Copyright © 2026 Arigato Labs. All Rights Reserved.',
                    style: TextStyle(fontSize: 11, color: inkSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  String _formatTime(DateTime t) {
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return 'at $hh:$mm';
  }
}
