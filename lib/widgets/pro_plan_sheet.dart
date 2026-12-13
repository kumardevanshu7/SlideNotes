import 'dart:async';
import 'package:flutter/material.dart';
import '../services/app_branding_service.dart';
import '../services/auth_sync_service.dart';
import '../services/cashfree_payment_service.dart';
import '../services/external_link_service.dart';
import '../services/pro_access.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';
import 'pro_invoice_sheet.dart';
import 'skeleton_loaders.dart';

/// Opens the Go Unlimited / Pro Membership experience modeled on Slide Notes'
/// Dark & Light theme palettes.
Future<void> showProPlanSheet({
  required BuildContext context,
  AuthUserProfile? user,
  bool hasPro = false,
  NotesStore? store,
  AuthSyncService? authSync,
  VoidCallback? onOpenLogin,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _ProPlanSheet(
      user: user,
      hasPro: hasPro,
      store: store,
      authSync: authSync,
      onOpenLogin: onOpenLogin,
    ),
  );
}

enum _BillingTier {
  monthly30d,
  quarterly,
  annual,
}

class _ProPlanSheet extends StatefulWidget {
  final AuthUserProfile? user;
  final bool hasPro;
  final NotesStore? store;
  final AuthSyncService? authSync;
  final VoidCallback? onOpenLogin;

  const _ProPlanSheet({
    this.user,
    required this.hasPro,
    this.store,
    this.authSync,
    this.onOpenLogin,
  });

  @override
  State<_ProPlanSheet> createState() => _ProPlanSheetState();
}

class _ProPlanSheetState extends State<_ProPlanSheet> {
  bool _showConvertedProLogo = false;
  bool _wasActivePro = false;
  Timer? _morphTimer;

  AuthUserProfile? get _effectiveUser => widget.authSync?.user ?? widget.user;

  bool get _isAdmin => ProAccess.isAdmin(_effectiveUser);

  bool get _hasActivePro {
    final u = _effectiveUser;
    if (widget.store != null || widget.authSync != null) {
      return ProAccess.hasPro(
        u,
        hasPaidPlan: widget.authSync?.hasPaidPlan ?? false,
        adminForceFree: widget.store?.adminForceFree ?? false,
      );
    }
    return widget.hasPro || _isAdmin;
  }

  bool get _adminForceFree => widget.store?.adminForceFree ?? false;

  @override
  void initState() {
    super.initState();
    _wasActivePro = _hasActivePro;
    // Smoothly showcase the Unpro Cyan mascot converting to the Crowned Purple Pro logo
    // when Pro is active (or let user inspect it).
    if (_wasActivePro) {
      _morphTimer = Timer(const Duration(milliseconds: 420), () {
        if (!mounted || !_hasActivePro) return;
        setState(() => _showConvertedProLogo = true);
      });
    }
  }

  @override
  void dispose() {
    _morphTimer?.cancel();
    super.dispose();
  }

  void _setAdminForceFree(bool forceFree) {
    widget.store?.setAdminForceFree(forceFree);
    setState(() {
      _showConvertedProLogo = !forceFree;
    });
  }

  void _openPricingModal() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (modalCtx) => _ProPricingBottomModal(
        isAdmin: _isAdmin,
        hasActivePro: _hasActivePro,
        user: _effectiveUser,
        authSync: widget.authSync,
        onOpenLogin: widget.onOpenLogin == null
            ? null
            : () {
                Navigator.pop(modalCtx);
                Navigator.pop(context);
                widget.onOpenLogin?.call();
              },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final listenables = <Listenable>[
      if (widget.store != null) widget.store!,
      if (widget.authSync != null) widget.authSync!,
    ];
    if (listenables.isEmpty) {
      return _buildContent(context);
    }
    return AnimatedBuilder(
      animation: Listenable.merge(listenables),
      builder: (ctx, _) => _buildContent(ctx),
    );
  }

  Widget _buildContent(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);
    final mediaH = MediaQuery.of(context).size.height;

    final activePro = _hasActivePro;
    if (activePro && !_wasActivePro && !_showConvertedProLogo) {
      _wasActivePro = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _hasActivePro && !_showConvertedProLogo) {
          setState(() => _showConvertedProLogo = true);
        }
      });
    } else if (!activePro && _wasActivePro) {
      _wasActivePro = false;
    }
    final logoIsPro = activePro ? (_showConvertedProLogo || _wasActivePro) : false;

    final heroWashTop = isDark
        ? (activePro
            ? AppColors.vaultIndigo.withOpacity(0.24)
            : AppColors.impGreen.withOpacity(0.20))
        : (activePro
            ? const Color(0xFFF1E8FF)
            : const Color(0xFFE5F9EC));

    final bottomWashColors = isDark
        ? [
            canvasBg.withOpacity(0.0),
            AppColors.impGreen.withOpacity(0.22),
            AppColors.impGreen.withOpacity(0.45),
          ]
        : [
            canvasBg.withOpacity(0.0),
            const Color(0xFFCCF3DA),
            const Color(0xFF22C55E),
          ];

    return Container(
      key: const Key('pro_plan_sheet'),
      constraints: BoxConstraints(maxHeight: mediaH * 0.94),
      decoration: BoxDecoration(
        color: canvasBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            color: heroWashTop,
            padding: const EdgeInsets.fromLTRB(22, 10, 14, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const SizedBox(width: 36),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: borderSubtle,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                IconButton(
                  key: const Key('pro_plan_close_btn'),
                  constraints:
                      const BoxConstraints(minWidth: 36, minHeight: 36),
                  padding: EdgeInsets.zero,
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: inkSecondary,
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Top Radial Hero Header with Smooth Unpro -> Pro Logo Conversion
                  Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [heroWashTop, canvasBg],
                      ),
                    ),
                    padding: const EdgeInsets.fromLTRB(22, 6, 22, 16),
                    child: Column(
                      children: [
                        const SizedBox(height: 6),
                  GestureDetector(
                    onTap: () {
                      setState(() =>
                          _showConvertedProLogo = !_showConvertedProLogo);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF191B24)
                            : Colors.white.withOpacity(0.88),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: logoIsPro
                              ? AppColors.vaultIndigo.withOpacity(0.45)
                              : borderSubtle,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: (logoIsPro
                                    ? AppColors.vaultIndigo
                                    : AppColors.impGreen)
                                .withOpacity(0.16),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SlideNotesLogoMark(
                            key: const Key('pro_plan_hero_logo'),
                            size: 38,
                            isPro: logoIsPro,
                          ),
                          if (activePro && _effectiveUser != null) ...[
                            const SizedBox(width: 10),
                            ProAvatarBadge(
                              initials: _effectiveUser!.initials,
                              hasPro: true,
                              radius: 15,
                            ),
                          ],
                          const SizedBox(width: 10),
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _isAdmin
                                      ? (activePro
                                          ? 'ADMIN PRO ICON'
                                          : 'ADMIN • UNPRO PREVIEW')
                                      : (logoIsPro
                                          ? 'CROWNED PRO ICON'
                                          : 'STARTER ICON'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.7,
                                    color: logoIsPro
                                        ? AppColors.vaultIndigo
                                        : inkSecondary,
                                  ),
                                ),
                                Text(
                                  _isAdmin
                                      ? (activePro
                                          ? 'Unlocked Forever'
                                          : 'Testing Starter experience')
                                      : 'Tap to preview icon morph',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: inkMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _isAdmin
                        ? (activePro
                            ? 'DEVELOPER ADMIN'
                            : 'ADMIN FREE PREVIEW')
                        : 'SPECIAL OFFER',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: inkSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Go Unlimited',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.9,
                      color: inkPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Supercharge your productivity\nfrom the get go!',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.35,
                      color: inkSecondary,
                    ),
                  ),
                ],
              ),
            ),

            // Plan Comparison Table
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 10),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Choose the right plan for you',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: inkMuted,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 56,
                        child: Center(
                          child: Text(
                            'Starter',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: inkPrimary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        width: 76,
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        decoration: BoxDecoration(
                          color: isDark
                              ? AppColors.impGreen.withOpacity(0.22)
                              : const Color(0xFFBDF2CE),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Center(
                          child: Text(
                            'Unlimited',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: isDark
                                  ? AppColors.impGreen
                                  : const Color(0xFF0F6B36),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const _PlanComparisonRow(
                    icon: Icons.style_outlined,
                    title: 'Sticky Notes & Slide Deck',
                    subtitle: 'Tinder triage & IMP heat shades',
                    freeIncluded: true,
                    proIncluded: true,
                  ),
                  const _PlanComparisonRow(
                    icon: Icons.select_all_rounded,
                    title: 'Bunch Select & Bulk Edit',
                    subtitle: 'Hold cards to move or delete many',
                    freeIncluded: false,
                    proIncluded: true,
                  ),
                  const _PlanComparisonRow(
                    icon: Icons.phonelink_lock_rounded,
                    title: 'Lock Screen Checklists',
                    subtitle: 'Pin live to-dos directly on lock screen',
                    freeIncluded: false,
                    proIncluded: true,
                  ),
                  const _PlanComparisonRow(
                    icon: Icons.insights_rounded,
                    title: 'Heatmap & Focus Analytics',
                    subtitle: 'Activity heatmap, streaks & breakdown',
                    freeIncluded: false,
                    proIncluded: true,
                  ),
                  const _PlanComparisonRow(
                    icon: Icons.push_pin_rounded,
                    title: 'Pin Important Notes to Top',
                    subtitle: 'Free: 2 Home • Pro: 5 Home + 5 per Collection',
                    freeIncluded: false,
                    proIncluded: true,
                  ),
                  const _PlanComparisonRow(
                    icon: Icons.workspace_premium_outlined,
                    title: 'Crowned Pro App Icon & Badge',
                    subtitle: 'Purple crown logo, rainbow ring & layouts',
                    freeIncluded: false,
                    proIncluded: true,
                    isLast: true,
                  ),
                ],
              ),
            ),

            // Admin Authority Card: Toggle Pro <-> Unpro anytime!
            if (_isAdmin) ...[
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: activePro
                        ? (isDark
                            ? [
                                const Color(0xFF23173C),
                                const Color(0xFF132922),
                              ]
                            : [
                                const Color(0xFFF3EBFF),
                                const Color(0xFFE6FAEE),
                              ])
                        : [softBg, canvasBg],
                  ),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: activePro
                        ? AppColors.vaultIndigo.withOpacity(0.45)
                        : borderSubtle,
                  ),
                ),
                child: Column(
                  key: const Key('pro_plan_admin_subscribed_card'),
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: canvasBg,
                            borderRadius: BorderRadius.circular(18),
                            boxShadow: [
                              BoxShadow(
                                color: (activePro
                                        ? AppColors.vaultIndigo
                                        : AppColors.impGreen)
                                    .withOpacity(0.24),
                                blurRadius: 12,
                              ),
                            ],
                          ),
                          child: SlideNotesLogoMark(
                            size: 46,
                            isPro: activePro,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (activePro) ...[
                                    const ProBadgePill(compact: true),
                                    const SizedBox(width: 6),
                                  ],
                                  Flexible(
                                    child: Text(
                                      activePro
                                          ? 'ALREADY SUBSCRIBED'
                                          : 'UNPRO PREVIEW MODE',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.6,
                                        color: activePro
                                            ? AppColors.impGreen
                                            : AppColors.unimpCoral,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'You are Developer Admin',
                                style: TextStyle(
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w800,
                                  color: inkPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                activePro
                                    ? '${_effectiveUser?.email ?? ProAccess.adminEmail} • Unlimited plan & Crowned Pro Logo active.'
                                    : 'Temporarily acting as a Free user so you can test Pro locks & plans.',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.3,
                                  color: inkSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (widget.store != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: canvasBg.withOpacity(0.72),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: borderSubtle),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              activePro
                                  ? Icons.admin_panel_settings_rounded
                                  : Icons.visibility_outlined,
                              size: 18,
                              color: activePro
                                  ? AppColors.vaultIndigo
                                  : inkSecondary,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Admin Mode: ${activePro ? 'Pro Active' : 'Unpro (Free)'}',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: inkPrimary,
                                    ),
                                  ),
                                  Text(
                                    'Switch between Pro & Unpro anytime',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: inkMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch(
                              key: const Key('admin_pro_mode_switch'),
                              value: !_adminForceFree,
                              onChanged: (wantsPro) =>
                                  _setAdminForceFree(!wantsPro),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            key: const Key('pro_plan_preview_pricing_btn'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: inkPrimary,
                              side: BorderSide(color: borderSubtle),
                              padding:
                                  const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: _openPricingModal,
                            child: const Text(
                              'Preview Plans UI',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.impGreen,
                              foregroundColor: Colors.white,
                              padding:
                                  const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: () => Navigator.pop(context),
                            child: const Text(
                              'Done',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],

            // Paid Non-Admin Subscriber Card
            if (!_isAdmin && activePro) ...[
              Container(
                key: const Key('pro_plan_paid_subscribed_card'),
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 6, 16, 18),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isDark
                        ? const [Color(0xFF23173C), Color(0xFF132922)]
                        : const [Color(0xFFF3EBFF), Color(0xFFE6FAEE)],
                  ),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: AppColors.vaultIndigo.withOpacity(0.45),
                  ),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: canvasBg,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: const SlideNotesLogoMark(size: 44, isPro: true),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const ProBadgePill(compact: true),
                              const SizedBox(height: 4),
                              Text(
                                widget.authSync?.proEntitlement?.planTitle ??
                                    'Slide Notes Unlimited Active',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: inkPrimary,
                                ),
                              ),
                              if (widget.authSync?.proEntitlement?.expiresAt !=
                                  null)
                                Text(
                                  'Active until ${widget.authSync!.proEntitlement!.expiresAt!.toLocal().toIso8601String().split('T').first}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: inkSecondary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        if (widget.authSync?.proEntitlement != null) ...[
                          Expanded(
                            child: OutlinedButton.icon(
                              key: const Key('pro_view_invoice_btn'),
                              style: OutlinedButton.styleFrom(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              onPressed: () => showProInvoiceSheet(
                                context: context,
                                entitlement: widget.authSync!.proEntitlement!,
                                userName: _effectiveUser?.displayName,
                                authSync: widget.authSync,
                              ),
                              icon: const Icon(
                                Icons.receipt_long_rounded,
                                size: 17,
                              ),
                              label: const Text(
                                'View Invoice',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.impGreen,
                              foregroundColor: Colors.white,
                              padding:
                                  const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: () => Navigator.pop(context),
                            child: const Text(
                              'Done',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],

            // Starter / Free CTA Gradient Card (shown for non-Admin OR when Admin toggles to Unpro preview!)
            if (!activePro)
              Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: bottomWashColors,
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
                child: Column(
                  children: [
                    Material(
                      color: isDark
                          ? const Color(0xFF19221E)
                          : Colors.white.withOpacity(0.92),
                      borderRadius: BorderRadius.circular(20),
                      elevation: isDark ? 0 : 2,
                      child: InkWell(
                        key: const Key('pro_plan_upgrade_card'),
                        borderRadius: BorderRadius.circular(20),
                        onTap: _openPricingModal,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: AppColors.impGreen.withOpacity(0.45),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Go Unlimited now',
                                      style: TextStyle(
                                        fontSize: 16.5,
                                        fontWeight: FontWeight.w800,
                                        color: inkPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      'Starts at ₹9 for 30 days • ₹199 qtr • ₹269/yr',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: inkSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? AppColors.impGreen.withOpacity(0.22)
                                      : const Color(0xFFCCF5D8),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '₹269/yr',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: isDark
                                        ? AppColors.impGreen
                                        : const Color(0xFF0E6E37),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        key: const Key('pro_plan_starter_btn'),
                        style: FilledButton.styleFrom(
                          backgroundColor: isDark
                              ? softBg.withOpacity(0.95)
                              : const Color(0xFF16A34A),
                          foregroundColor:
                              isDark ? inkPrimary : Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 15),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        onPressed: () => Navigator.pop(context),
                        child: const Text(
                          'Continue with Starter Plan',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanComparisonRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool freeIncluded;
  final bool proIncluded;
  final bool isLast;

  const _PlanComparisonRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.freeIncluded,
    required this.proIncluded,
    this.isLast = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);

    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 6 : 16),
      child: Row(
        children: [
          Icon(icon, size: 22, color: inkPrimary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: inkPrimary,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: inkSecondary,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 56,
            child: Center(
              child: freeIncluded
                  ? const _CheckCircle(included: true)
                  : _CheckCircle(included: false, mutedColor: inkMuted),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            width: 76,
            padding: const EdgeInsets.symmetric(vertical: 4),
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.impGreen.withOpacity(0.08)
                  : const Color(0xFFEBFAF0),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              child: proIncluded
                  ? const _CheckCircle(included: true)
                  : _CheckCircle(included: false, mutedColor: inkMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _CheckCircle extends StatelessWidget {
  final bool included;
  final Color? mutedColor;

  const _CheckCircle({required this.included, this.mutedColor});

  @override
  Widget build(BuildContext context) {
    if (included) {
      return Container(
        width: 22,
        height: 22,
        decoration: const BoxDecoration(
          color: Color(0xFF16A34A),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.check_rounded,
          size: 14,
          color: Colors.white,
        ),
      );
    }
    final c = (mutedColor ?? Colors.grey).withOpacity(0.55);
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: c, width: 1.3),
      ),
      child: Icon(
        Icons.close_rounded,
        size: 13,
        color: c,
      ),
    );
  }
}

class _ProPricingBottomModal extends StatefulWidget {
  final bool isAdmin;
  final bool hasActivePro;
  final AuthUserProfile? user;
  final AuthSyncService? authSync;
  final VoidCallback? onOpenLogin;

  const _ProPricingBottomModal({
    required this.isAdmin,
    required this.hasActivePro,
    this.user,
    this.authSync,
    this.onOpenLogin,
  });

  @override
  State<_ProPricingBottomModal> createState() => _ProPricingBottomModalState();
}

class _ProPricingBottomModalState extends State<_ProPricingBottomModal> {
  _BillingTier _tier = _BillingTier.monthly30d;
  AppPricingConfig _pricing = AppPricingConfig.defaults();
  CashfreeOrderSession? _orderSession;
  bool _creatingOrder = false;
  bool _checkingPro = false;
  String? _statusFeedback;

  @override
  void initState() {
    super.initState();
    _loadLivePricing();
  }

  Future<void> _loadLivePricing() async {
    final cfg = await CashfreePaymentService.fetchPricingConfig();
    if (!mounted) return;
    setState(() {
      _pricing = cfg;
    });
  }

  void _selectTier(_BillingTier nextTier) {
    if (_tier == nextTier) return;
    setState(() {
      _tier = nextTier;
      _orderSession = null;
      _statusFeedback = null;
    });
  }

  String get _tierId {
    switch (_tier) {
      case _BillingTier.monthly30d:
        return 'monthly_30d';
      case _BillingTier.quarterly:
        return 'quarterly';
      case _BillingTier.annual:
        return 'annual';
    }
  }

  String get _selectedPlanLabel {
    switch (_tier) {
      case _BillingTier.monthly30d:
        return '₹${_pricing.monthly30d.amountInr} / 30 days';
      case _BillingTier.quarterly:
        return '₹${_pricing.quarterly.amountInr} / quarter';
      case _BillingTier.annual:
        return '₹${_pricing.annual.amountInr} / year';
    }
  }

  Future<void> _startCheckout() async {
    if (widget.hasActivePro) {
      Navigator.pop(context);
      return;
    }

    final currentUser = widget.authSync?.user ?? widget.user;
    if (currentUser == null) {
      setState(() {
        _statusFeedback =
            'Sign in with Google first so your Pro unlocks automatically on that Gmail.';
      });
      if (widget.onOpenLogin != null) {
        widget.onOpenLogin!();
      }
      return;
    }

    setState(() {
      _creatingOrder = true;
      _statusFeedback = null;
    });

    try {
      final session = await CashfreePaymentService.createOrder(
        user: currentUser,
        tierId: _tierId,
      );
      if (!mounted) return;
      setState(() {
        _orderSession = session;
        _creatingOrder = false;
      });
      if (!session.hasAnyUpiLink &&
          (session.checkoutUrl?.trim().isNotEmpty ?? false)) {
        await _openInAppCheckout();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _creatingOrder = false;
        _statusFeedback =
            'Could not start UPI checkout: ${e.toString().replaceFirst('Exception: ', '')}';
      });
    }
  }

  Future<void> _openInAppCheckout() async {
    final url = _orderSession?.checkoutUrl?.trim();
    if (url == null || url.isEmpty) return;

    var opened = await CashfreePaymentService.openInAppCheckout(url);
    if (!opened) {
      opened = await ExternalLinkService.openUrl(url);
    }
    if (!mounted) return;
    if (opened) {
      await _verifyPurchaseNow();
    } else {
      setState(() {
        _statusFeedback =
            'Could not open UPI checkout screen. Check your internet connection & try again.';
      });
    }
  }

  Future<void> _launchUpiLink(String? preferredUrl) async {
    final session = _orderSession;
    if (session == null) return;

    final candidates = <String>[
      if (preferredUrl != null && preferredUrl.trim().isNotEmpty)
        preferredUrl.trim(),
      if (session.defaultUpiUrl != null &&
          session.defaultUpiUrl!.trim().isNotEmpty)
        session.defaultUpiUrl!.trim(),
      if (session.webUrl != null && session.webUrl!.trim().isNotEmpty)
        session.webUrl!.trim(),
    ];

    for (final url in candidates) {
      final opened = await ExternalLinkService.openUrl(url);
      if (opened) {
        if (!mounted) return;
        setState(() {
          _statusFeedback =
              'Complete payment in your UPI app. Pro unlocks automatically as soon as you return!';
        });
        return;
      }
    }

    if (!mounted) return;
    setState(() {
      _statusFeedback =
          'No UPI app could handle this link. Try "Any UPI App" or install GPay / PhonePe / Paytm.';
    });
  }

  Future<void> _verifyPurchaseNow() async {
    final auth = widget.authSync;
    if (auth == null && _orderSession == null) return;
    setState(() {
      _checkingPro = true;
      _statusFeedback = null;
    });

    var unlocked = false;
    String? verifyErr;
    try {
      if (_orderSession != null) {
        final res = await CashfreePaymentService.verifyOrderAndSync(
          orderId: _orderSession!.orderId,
          authSync: auth,
        );
        unlocked = res.paid;
        if (!unlocked && (res.error?.trim().isNotEmpty ?? false)) {
          verifyErr = res.error!.trim();
        }
      }
      if (!unlocked && auth != null) {
        await AppBrandingService.markPendingProCelebration();
        unlocked = await auth.refreshProEntitlement(silent: false);
      }

      if (!mounted) return;
      if (unlocked) {
        unawaited(AppBrandingService.markPendingProCelebration());
        final messenger = ScaffoldMessenger.of(context);
        Navigator.pop(context);
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                  'Payment verified! Slide Notes Unlimited Pro is now active 🎉'),
            ),
          );
      } else {
        setState(() {
          _statusFeedback = verifyErr != null
              ? 'Verification issue: $verifyErr'
              : 'Payment not confirmed yet. Finish paying in your UPI app, then tap Verify Payment again.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusFeedback =
              'Verification failed: ${e.toString().replaceFirst('Exception: ', '')}';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _checkingPro = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    final modalWash = isDark
        ? const Color(0xFF13221A)
        : const Color(0xFFE7FAEE);
    final maxH = MediaQuery.of(context).size.height * 0.90;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Container(
        key: const Key('pro_pricing_modal'),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [modalWash, canvasBg],
          ),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
            Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: borderSubtle,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppColors.impGreen.withOpacity(0.18),
                    shape: BoxShape.circle,
                  ),
                  child: const SlideNotesLogoMark(size: 32, isPro: true),
                ),
                const SizedBox(width: 10),
                Text(
                  'Unlimited',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    color: inkPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Choose your Slide Notes Pro plan',
              style: TextStyle(
                fontSize: 13.5,
                color: inkSecondary,
              ),
            ),
            if (_pricing.offerBannerEnabled &&
                _pricing.offerBannerText.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                key: const Key('pro_offer_banner'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF16A34A), Color(0xFF0D9488)],
                  ),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  _pricing.offerBannerText,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 22),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: _PricingCard(
                    key: const Key('pricing_monthly_card'),
                    durationLabel: _pricing.monthly30d.durationLabel,
                    priceLabel: '₹${_pricing.monthly30d.amountInr}',
                    originalPriceLabel: _pricing.monthly30d.hasDiscount
                        ? '₹${_pricing.monthly30d.originalAmountInr}'
                        : null,
                    footerLabel: _pricing.monthly30d.footerLabel,
                    selected: _tier == _BillingTier.monthly30d,
                    highlighted: _pricing.highlightPlanId == 'monthly_30d',
                    badgeText: _pricing.monthly30d.effectiveBadge.isEmpty
                        ? null
                        : _pricing.monthly30d.effectiveBadge,
                    onTap: () => _selectTier(_BillingTier.monthly30d),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _PricingCard(
                    key: const Key('pricing_quarterly_card'),
                    durationLabel: _pricing.quarterly.durationLabel,
                    priceLabel: '₹${_pricing.quarterly.amountInr}',
                    originalPriceLabel: _pricing.quarterly.hasDiscount
                        ? '₹${_pricing.quarterly.originalAmountInr}'
                        : null,
                    footerLabel: _pricing.quarterly.footerLabel,
                    selected: _tier == _BillingTier.quarterly,
                    highlighted: _pricing.highlightPlanId == 'quarterly',
                    badgeText: _pricing.quarterly.effectiveBadge.isEmpty
                        ? null
                        : _pricing.quarterly.effectiveBadge,
                    onTap: () => _selectTier(_BillingTier.quarterly),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _PricingCard(
                    key: const Key('pricing_yearly_card'),
                    durationLabel: _pricing.annual.durationLabel,
                    priceLabel: '₹${_pricing.annual.amountInr}',
                    originalPriceLabel: _pricing.annual.hasDiscount
                        ? '₹${_pricing.annual.originalAmountInr}'
                        : null,
                    footerLabel: _pricing.annual.footerLabel,
                    selected: _tier == _BillingTier.annual,
                    highlighted: _pricing.highlightPlanId == 'annual',
                    badgeText: _pricing.annual.effectiveBadge.isEmpty
                        ? null
                        : _pricing.annual.effectiveBadge,
                    onTap: () => _selectTier(_BillingTier.annual),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_orderSession != null) ...[
              Container(
                key: const Key('pro_awaiting_payment_card'),
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1A2220)
                      : Colors.white.withOpacity(0.95),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: AppColors.impGreen.withOpacity(0.45),
                  ),
                ),
                child: Column(
                  children: [
                    Text(
                      'Pay ₹${_orderSession!.amountInr} via UPI',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _orderSession!.hasAnyUpiLink
                          ? 'Tap your UPI app to pay directly inside Slide Notes:'
                          : 'Complete UPI payment inside Slide Notes using Google Pay, PhonePe, Paytm, or QR:',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: inkSecondary),
                    ),
                    const SizedBox(height: 12),
                    if (_orderSession!.hasAnyUpiLink)
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          _UpiAppChip(
                            key: const Key('cf_upi_gpay_btn'),
                            label: 'Google Pay',
                            icon: Icons.account_balance_wallet_rounded,
                            accentColor: const Color(0xFF1A73E8),
                            onTap: () =>
                                _launchUpiLink(_orderSession!.gpayUrl),
                          ),
                          _UpiAppChip(
                            key: const Key('cf_upi_phonepe_btn'),
                            label: 'PhonePe',
                            icon: Icons.currency_rupee_rounded,
                            accentColor: const Color(0xFF5F259F),
                            onTap: () =>
                                _launchUpiLink(_orderSession!.phonepeUrl),
                          ),
                          _UpiAppChip(
                            key: const Key('cf_upi_paytm_btn'),
                            label: 'Paytm',
                            icon: Icons.qr_code_2_rounded,
                            accentColor: const Color(0xFF00BAF2),
                            onTap: () =>
                                _launchUpiLink(_orderSession!.paytmUrl),
                          ),
                          _UpiAppChip(
                            key: const Key('cf_upi_any_btn'),
                            label: 'Any UPI App',
                            icon: Icons.open_in_new_rounded,
                            accentColor: AppColors.impGreen,
                            onTap: () => _launchUpiLink(
                              _orderSession!.defaultUpiUrl ??
                                  _orderSession!.bhimUrl ??
                                  _orderSession!.webUrl,
                            ),
                          ),
                        ],
                      )
                    else
                      _UpiAppChip(
                        key: const Key('cf_open_checkout_btn'),
                        label: 'Open GPay / PhonePe / Paytm',
                        icon: Icons.qr_code_scanner_rounded,
                        accentColor: AppColors.impGreen,
                        onTap: _openInAppCheckout,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_statusFeedback != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(11),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: AppColors.vaultIndigo.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _statusFeedback!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: inkPrimary,
                  ),
                ),
              ),
            ],
            if (_orderSession != null) ...[
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('pro_refresh_status_btn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF16A34A),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _checkingPro ? null : _verifyPurchaseNow,
                  child: Text(
                    _checkingPro
                        ? 'Checking Pro Status...'
                        : 'Verify Payment • Activate Pro',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: _checkingPro
                    ? null
                    : () => setState(() {
                          _orderSession = null;
                          _statusFeedback = null;
                        }),
                child: const Text('Change Plan'),
              ),
            ] else
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('pro_checkout_continue_btn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: widget.hasActivePro
                        ? AppColors.vaultIndigo
                        : const Color(0xFF16A34A),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _creatingOrder ? null : _startCheckout,
                  child: Text(
                    widget.hasActivePro
                        ? (widget.isAdmin
                            ? 'Already Subscribed (Admin)'
                            : 'Already Subscribed (Pro)')
                        : _creatingOrder
                            ? 'Starting UPI Checkout...'
                            : 'Continue ($_selectedPlanLabel)',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            if (widget.user == null && widget.onOpenLogin != null) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: widget.onOpenLogin,
                child: const Text(
                  'Already Admin or Pro? Sign in with Google',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.impGreen,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              'Cancel anytime. Plans: ₹${_pricing.monthly30d.amountInr} (${_pricing.monthly30d.durationDays} days), ₹${_pricing.quarterly.amountInr} (${_pricing.quarterly.durationLabel}), ₹${_pricing.annual.amountInr} (${_pricing.annual.durationLabel}). Instant activation via Cashfree UPI Payments.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.35,
                color: inkMuted,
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

class _PricingCard extends StatelessWidget {
  final String durationLabel;
  final String priceLabel;
  final String? originalPriceLabel;
  final String footerLabel;
  final bool selected;
  final bool highlighted;
  final String? badgeText;
  final VoidCallback onTap;

  const _PricingCard({
    super.key,
    required this.durationLabel,
    required this.priceLabel,
    this.originalPriceLabel,
    required this.footerLabel,
    required this.selected,
    this.highlighted = false,
    required this.badgeText,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    const activeGreen = Color(0xFF16A34A);

    return GestureDetector(
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            width: double.infinity,
            decoration: BoxDecoration(
              color: selected ? canvasBg : softBg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: selected
                    ? activeGreen
                    : highlighted
                        ? activeGreen.withOpacity(0.5)
                        : borderSubtle,
                width: selected ? 2 : (highlighted ? 1.5 : 1),
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: activeGreen.withOpacity(0.18),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ]
                  : const [],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(selected ? 16 : 17),
              child: Column(
                children: [
                const SizedBox(height: 18),
                Text(
                  durationLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: inkSecondary,
                  ),
                ),
                if (originalPriceLabel != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    originalPriceLabel!,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: inkSecondary.withOpacity(0.75),
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
                ] else
                  const SizedBox(height: 6),
                Text(
                  priceLabel,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.6,
                    color: inkPrimary,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    color: selected
                        ? (isDark
                            ? activeGreen.withOpacity(0.28)
                            : const Color(0xFFB5F0C8))
                        : (isDark
                            ? Colors.white.withOpacity(0.05)
                            : const Color(0xFFDCF6E6)),
                  ),
                  child: Center(
                    child: Text(
                      footerLabel,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: selected
                            ? (isDark ? Colors.white : const Color(0xFF0A4D25))
                            : inkSecondary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            ),
          ),
          if (badgeText != null)
            Positioned(
              top: -11,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                decoration: BoxDecoration(
                  color: activeGreen,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  badgeText!,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _UpiAppChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color accentColor;
  final VoidCallback onTap;

  const _UpiAppChip({
    super.key,
    required this.label,
    required this.icon,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    return Material(
      color: accentColor.withOpacity(isDark ? 0.22 : 0.10),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: accentColor.withOpacity(0.35),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: accentColor),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : accentColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
