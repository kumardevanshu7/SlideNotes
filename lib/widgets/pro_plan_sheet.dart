import 'dart:async';
import 'package:flutter/material.dart';
import '../services/auth_sync_service.dart';
import '../services/pro_access.dart';
import '../theme/app_theme.dart';
import 'skeleton_loaders.dart';

/// Opens the Go Unlimited / Pro Membership experience modeled on Slide Notes'
/// Dark & Light theme palettes.
Future<void> showProPlanSheet({
  required BuildContext context,
  AuthUserProfile? user,
  bool hasPro = false,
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
      onOpenLogin: onOpenLogin,
    ),
  );
}

class _ProPlanSheet extends StatefulWidget {
  final AuthUserProfile? user;
  final bool hasPro;
  final VoidCallback? onOpenLogin;

  const _ProPlanSheet({
    this.user,
    required this.hasPro,
    this.onOpenLogin,
  });

  @override
  State<_ProPlanSheet> createState() => _ProPlanSheetState();
}

class _ProPlanSheetState extends State<_ProPlanSheet> {
  bool _showConvertedProLogo = false;
  Timer? _morphTimer;

  bool get _isAdmin => ProAccess.isAdmin(widget.user);
  bool get _hasActivePro => widget.hasPro || _isAdmin;

  @override
  void initState() {
    super.initState();
    // Smoothly showcase the Unpro Cyan mascot converting to the Crowned Purple Pro logo.
    _morphTimer = Timer(const Duration(milliseconds: 420), () {
      if (!mounted) return;
      setState(() => _showConvertedProLogo = true);
    });
  }

  @override
  void dispose() {
    _morphTimer?.cancel();
    super.dispose();
  }

  void _openPricingModal() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (modalCtx) => _ProPricingBottomModal(
        isAdmin: _isAdmin,
        user: widget.user,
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
    final isDark = AppColors.isDark(context);
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);
    final mediaH = MediaQuery.of(context).size.height;

    final heroWashTop = isDark
        ? (_hasActivePro
            ? AppColors.vaultIndigo.withOpacity(0.24)
            : AppColors.impGreen.withOpacity(0.20))
        : (_hasActivePro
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
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 16),
              child: Column(
                children: [
                  Row(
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
                  const SizedBox(height: 6),
                  // Animated Unpro -> Pro Logo Preview Pill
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
                          color: _showConvertedProLogo
                              ? AppColors.vaultIndigo.withOpacity(0.45)
                              : borderSubtle,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: (_showConvertedProLogo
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
                            isPro: _showConvertedProLogo,
                          ),
                          if (_isAdmin && widget.user != null) ...[
                            const SizedBox(width: 10),
                            ProAvatarBadge(
                              initials: widget.user!.initials,
                              hasPro: true,
                              radius: 15,
                            ),
                          ],
                          const SizedBox(width: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _isAdmin
                                    ? 'ADMIN PRO ICON'
                                    : (_showConvertedProLogo
                                        ? 'CROWNED PRO ICON'
                                        : 'STARTER ICON'),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.7,
                                  color: _showConvertedProLogo
                                      ? AppColors.vaultIndigo
                                      : inkSecondary,
                                ),
                              ),
                              Text(
                                _isAdmin
                                    ? 'Unlocked Forever'
                                    : 'Tap to preview icon morph',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: inkMuted,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _isAdmin ? 'DEVELOPER ADMIN' : 'SPECIAL OFFER',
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
                    subtitle: 'Pin live to-dos on lock screen',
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

            // Bottom CTA Area (Admin Status vs Go Unlimited Gradient Box)
            if (_isAdmin)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 6, 16, 20),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isDark
                        ? [
                            const Color(0xFF23173C),
                            const Color(0xFF132922),
                          ]
                        : [
                            const Color(0xFFF3EBFF),
                            const Color(0xFFE6FAEE),
                          ],
                  ),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: AppColors.vaultIndigo.withOpacity(0.45),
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
                                color:
                                    AppColors.vaultIndigo.withOpacity(0.28),
                                blurRadius: 12,
                              ),
                            ],
                          ),
                          child: const SlideNotesLogoMark(
                            size: 46,
                            isPro: true,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  ProBadgePill(compact: true),
                                  SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      'ALREADY SUBSCRIBED',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.6,
                                        color: AppColors.impGreen,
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
                                '${widget.user?.email ?? ProAccess.adminEmail} • Unlimited plan & Crowned Pro Logo active.',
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
                    const SizedBox(height: 14),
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
              )
            else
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
                                      'From only \$6 a month!',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: inkSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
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
                                  'Save 25%',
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
  final AuthUserProfile? user;
  final VoidCallback? onOpenLogin;

  const _ProPricingBottomModal({
    required this.isAdmin,
    this.user,
    this.onOpenLogin,
  });

  @override
  State<_ProPricingBottomModal> createState() => _ProPricingBottomModalState();
}

class _ProPricingBottomModalState extends State<_ProPricingBottomModal> {
  bool _yearlySelected = true;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    final modalWash = isDark
        ? const Color(0xFF13221A)
        : const Color(0xFFE7FAEE);

    return Container(
      key: const Key('pro_pricing_modal'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [modalWash, canvasBg],
        ),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 26),
      child: SafeArea(
        top: false,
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
            const SizedBox(height: 18),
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
            const SizedBox(height: 8),
            Text(
              'Save 25% with the Yearly plan',
              style: TextStyle(
                fontSize: 13.5,
                color: inkSecondary,
              ),
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: _PricingCard(
                    key: const Key('pricing_monthly_card'),
                    durationLabel: '1 month',
                    priceLabel: '\$8.00',
                    perMonthLabel: '\$8.00 /mon',
                    selected: !_yearlySelected,
                    badgeText: null,
                    onTap: () => setState(() => _yearlySelected = false),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: _PricingCard(
                    key: const Key('pricing_yearly_card'),
                    durationLabel: '1 year',
                    priceLabel: '\$72.00',
                    perMonthLabel: '\$6.00 /mon',
                    selected: _yearlySelected,
                    badgeText: 'Save 25%',
                    onTap: () => setState(() => _yearlySelected = true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: widget.isAdmin
                      ? AppColors.vaultIndigo
                      : const Color(0xFF16A34A),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () {
                  Navigator.pop(context);
                  ScaffoldMessenger.of(this.context)
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      SnackBar(
                        content: Text(
                          widget.isAdmin
                              ? 'You are signed in as Developer Admin — Unlimited Pro is already active!'
                              : 'Payment integration coming soon! Plan selected: ${_yearlySelected ? 'Yearly (\$72/yr)' : 'Monthly (\$8/mo)'}.',
                        ),
                      ),
                    );
                },
                child: Text(
                  widget.isAdmin
                      ? 'Already Subscribed (Admin)'
                      : 'Continue (${_yearlySelected ? '\$72.00 / yr' : '\$8.00 / mo'})',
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
                child: Text(
                  'Already Admin or Pro? Sign in with Google',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: isDark ? AppColors.impGreen : softBg,
                  ).copyWith(color: AppColors.impGreen),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              'Recurring billing, cancel anytime. Save 25% with Yearly plan compared to Monthly. Payment gateway integration will be enabled soon. Terms & Conditions & Privacy Policy apply.',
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
    );
  }
}

class _PricingCard extends StatelessWidget {
  final String durationLabel;
  final String priceLabel;
  final String perMonthLabel;
  final bool selected;
  final String? badgeText;
  final VoidCallback onTap;

  const _PricingCard({
    super.key,
    required this.durationLabel,
    required this.priceLabel,
    required this.perMonthLabel,
    required this.selected,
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
                color: selected ? activeGreen : borderSubtle,
                width: selected ? 2 : 1,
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
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                const SizedBox(height: 22),
                Text(
                  durationLabel,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: inkSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  priceLabel,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.6,
                    color: inkPrimary,
                  ),
                ),
                const SizedBox(height: 18),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 9),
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
                      perMonthLabel,
                      style: TextStyle(
                        fontSize: 12,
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
          if (badgeText != null)
            Positioned(
              top: -11,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(
                  color: activeGreen,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  badgeText!,
                  style: const TextStyle(
                    fontSize: 11,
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
