import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/collection_icons.dart';
import '../models/note_models.dart';
import '../services/app_branding_service.dart';
import '../services/auth_sync_service.dart';
import '../services/cashfree_payment_service.dart';
import '../services/lock_screen_service.dart';
import '../services/ota_update_service.dart';
import '../services/pro_access.dart';
import '../services/pro_gift_service.dart';
import '../services/security_bridge.dart';
import '../state/notes_store.dart';
import '../theme/app_theme.dart';
import '../widgets/ball_action_artwork.dart';
import '../widgets/bunch_edit_sheet.dart';
import '../widgets/category_pill_bar.dart';
import '../widgets/delete_confirm_dialog.dart';
import '../widgets/draggable_notes_grid.dart';
import '../widgets/insights_analytics_widgets.dart';
import '../widgets/login_account_sheet.dart';
import '../widgets/note_editor_sheet.dart';
import '../widgets/notes_toolbar.dart';
import '../widgets/ota_update_dialog.dart';
import '../widgets/pro_gift_claim_dialog.dart';
import '../widgets/pro_plan_sheet.dart';
import '../widgets/pro_unlock_overlay.dart';
import '../widgets/profile_onboarding_sheet.dart';
import '../widgets/sign_in_sheet.dart';
import '../widgets/skeleton_loaders.dart';
import '../widgets/sticky_note_card.dart';
import '../widgets/vault_password_sheet.dart';
import '../widgets/vault_pin_dialog.dart';
import '../widgets/vault_view.dart';
import 'collection_detail_screen.dart';
import 'slide_notes_screen.dart';

enum _BottomView {
  notesHome,
  triageBoard,
  stats,
}

class HomeScreen extends StatefulWidget {
  final NotesStore store;
  final OtaUpdateController? otaController;
  final AuthSyncService? authSync;

  const HomeScreen({
    super.key,
    required this.store,
    this.otaController,
    this.authSync,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final SecurityBridge _securityBridge = SecurityBridge();
  late final OtaUpdateController _otaController;
  late final bool _ownsOtaController;
  late final AuthSyncService _authSync;
  late final bool _ownsAuthSync;
  bool _otaDialogOpen = false;
  BuildContext? _otaDialogContext;
  HomeCategoryTab _selectedTopTab = HomeCategoryTab.allNotes;
  _BottomView _bottomView = _BottomView.notesHome;
  AllNotesStatusFilter _allFilter = AllNotesStatusFilter.all;
  NoteContentFilter _contentFilter = NoteContentFilter.all;
  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  NoteImportance _triageBucket = NoteImportance.unimportant;
  bool _checkedStartupDialogs = false;
  bool _isScreenSecure = false;
  bool _isReorderMode = false;
  final Set<String> _selectedNoteIds = {};
  Timer? _usageTimer;
  DateTime? _lastActiveTick;
  bool _accountSheetOpen = false;
  bool _onboardingModalOpen = false;
  String? _promptedOnboardingUid;
  bool _headerShowsProLogo = false;
  bool _wasProActive = false;
  bool _showProCelebration = false;
  bool _checkedCelebration = false;
  Timer? _logoMorphTimer;
  String? _lastLockScreenSig;
  bool _dismissedTemplateBanner = false;
  bool _dismissedOtaLaunchPopup = false;
  bool _otaTileHighlighted = false;
  bool _checkedRefundNoticeThisSession = false;
  ProGiftTicket? _pendingGiftTicket;
  bool _giftDialogOpen = false;
  Timer? _giftCheckTimer;
  Timer? _otaHighlightTimer;
  Timer? _otaScrollTimer;
  final ScrollController _statsScrollController = ScrollController();
  final GlobalKey _otaTileKey = GlobalKey();
  final List<(_BottomView, HomeCategoryTab)> _navHistory = [];

  void _navigateToSection({
    _BottomView? bottomView,
    HomeCategoryTab? topTab,
  }) {
    final nextBottom = bottomView ?? _bottomView;
    final nextTop = topTab ?? _selectedTopTab;
    if (nextBottom == _bottomView && nextTop == _selectedTopTab) return;
    if (nextBottom == _BottomView.stats) {
      _flushActiveUsage();
    }
    setState(() {
      _navHistory.add((_bottomView, _selectedTopTab));
      if (_navHistory.length > 20) {
        _navHistory.removeAt(0);
      }
      _selectedNoteIds.clear();
      _bottomView = nextBottom;
      _selectedTopTab = nextTop;
    });
  }

  Future<bool> _handleSystemBack() async {
    if (_isSearching) {
      setState(() {
        _isSearching = false;
        _searchController.clear();
        _searchQuery = '';
      });
      return false;
    }
    if (_selectedNoteIds.isNotEmpty) {
      setState(() => _selectedNoteIds.clear());
      return false;
    }
    if (_navHistory.isNotEmpty) {
      final prev = _navHistory.removeLast();
      setState(() {
        _bottomView = prev.$1;
        _selectedTopTab = prev.$2;
        _selectedNoteIds.clear();
      });
      return false;
    }
    if (_bottomView != _BottomView.notesHome ||
        _selectedTopTab != HomeCategoryTab.allNotes) {
      setState(() {
        _bottomView = _BottomView.notesHome;
        _selectedTopTab = HomeCategoryTab.allNotes;
        _selectedNoteIds.clear();
      });
      return false;
    }
    return true;
  }

  bool get _hasPro => ProAccess.hasPro(
        _authSync.user,
        hasPaidPlan: _authSync.hasPaidPlan,
        adminForceFree: widget.store.adminForceFree,
      );

  @override
  void initState() {
    super.initState();
    _ownsOtaController = widget.otaController == null;
    _otaController = widget.otaController ?? OtaUpdateController();
    _otaController.addListener(_onOtaStateChanged);

    _ownsAuthSync = widget.authSync == null;
    _authSync = widget.authSync ?? AuthSyncService(store: widget.store);
    _authSync.addListener(_onAuthStateChanged);
    widget.store.addListener(_onStoreChanged);

    _wasProActive = _hasPro;
    _headerShowsProLogo = _hasPro;

    _lastActiveTick = DateTime.now();
    _usageTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _flushActiveUsage(),
    );
    _giftCheckTimer = Timer.periodic(
      const Duration(minutes: 10),
      (_) => unawaited(_checkProGiftTicket()),
    );

    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _checkedStartupDialogs) return;
      _checkedStartupDialogs = true;
      unawaited(_otaController.initializeAndSilentCheck());
      unawaited(_authSync.initializeInBackground());
      if (widget.store.loadRecoveryWarning != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 6),
            content: Text(widget.store.loadRecoveryWarning!),
          ),
        );
      } else if (widget.store.shouldShowBackupReminder) {
        showBackupReminderDialog(context: context, store: widget.store);
      }
    });
  }

  @override
  void dispose() {
    _usageTimer?.cancel();
    _giftCheckTimer?.cancel();
    _logoMorphTimer?.cancel();
    _otaHighlightTimer?.cancel();
    _otaScrollTimer?.cancel();
    _statsScrollController.dispose();
    widget.store.removeListener(_onStoreChanged);
    _otaController.removeListener(_onOtaStateChanged);
    if (_ownsOtaController) {
      _otaController.dispose();
    }
    _authSync.removeListener(_onAuthStateChanged);
    if (_ownsAuthSync) {
      _authSync.dispose();
    }
    WidgetsBinding.instance.removeObserver(this);
    if (_isScreenSecure) {
      _securityBridge.setSecureScreen(false);
    }
    _searchController.dispose();
    super.dispose();
  }

  void _syncBrandingState() {
    final nowPro = _hasPro;
    if (_authSync.hasResolvedInitialPro) {
      AppBrandingService.scheduleLauncherIcon(isPro: nowPro);
    }
    if (nowPro && !_checkedCelebration && _authSync.hasResolvedInitialPro) {
      _checkedCelebration = true;
      unawaited(_checkPendingProCelebration());
    }
    if (nowPro && !_wasProActive) {
      _wasProActive = true;
      _triggerHeaderLogoMorph();
    } else if (!nowPro) {
      _wasProActive = false;
      _checkedCelebration = false;
      _logoMorphTimer?.cancel();
      _headerShowsProLogo = false;
    }
  }

  Future<void> _checkPendingProCelebration() async {
    final pending = await AppBrandingService.consumePendingProCelebration();
    if (!mounted || !pending || !_hasPro) return;
    setState(() => _showProCelebration = true);
  }

  void _triggerHeaderLogoMorph() {
    _logoMorphTimer?.cancel();
    _headerShowsProLogo = false;
    _logoMorphTimer = Timer(const Duration(milliseconds: 520), () {
      if (!mounted || !_hasPro) return;
      setState(() => _headerShowsProLogo = true);
    });
  }

  void _onStoreChanged() {
    _syncBrandingState();
    _syncLockScreenPreview();
  }

  void _openProPlanSheet() {
    showProPlanSheet(
      context: context,
      user: _authSync.user,
      hasPro: _hasPro,
      store: widget.store,
      authSync: _authSync,
      onOpenLogin: _openAccountSheet,
    );
  }

  void _syncLockScreenPreview() {
    final pinned = widget.store.pinnedLockScreenNote;
    final sig =
        '$_hasPro|${pinned?.id ?? ''}|${pinned?.title ?? ''}|${pinned?.content ?? ''}';
    if (sig == _lastLockScreenSig) return;
    _lastLockScreenSig = sig;
    unawaited(
      LockScreenService.syncPinnedFromStore(widget.store, hasPro: _hasPro),
    );
  }

  void _flushActiveUsage() {
    if (!mounted) return;
    final now = DateTime.now();
    final last = _lastActiveTick;
    _lastActiveTick = now;
    if (last == null) return;
    final secs = now.difference(last).inSeconds.clamp(0, 300);
    if (secs > 0) {
      widget.store.recordActiveSeconds(secs, at: now);
    }
  }

  void _onAuthStateChanged() {
    if (!mounted) return;
    _syncBrandingState();
    setState(() {});
    _syncLockScreenPreview();
    unawaited(_maybeShowRefundSuccessNotice());
    unawaited(_checkProGiftTicket());
    final user = _authSync.user;
    if (user != null &&
        _authSync.needsOnboarding &&
        !_accountSheetOpen &&
        !_onboardingModalOpen &&
        _promptedOnboardingUid != user.uid) {
      _promptedOnboardingUid = user.uid;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted || _accountSheetOpen || _onboardingModalOpen) return;
        if (!_authSync.needsOnboarding) return;
        _onboardingModalOpen = true;
        try {
          await showProfileOnboardingSheet(
            context: context,
            authSync: _authSync,
          );
        } finally {
          _onboardingModalOpen = false;
        }
      });
    }
  }

  void _onOtaStateChanged() {
    if (!mounted) return;
    setState(() {});
    final state = _otaController.state;
    if (state is! OtaHidden &&
        !_otaDialogOpen &&
        !_otaController.isDialogDismissedByUser) {
      _otaDialogOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_otaDialogOpen ||
            _otaController.state is OtaHidden ||
            _otaController.isDialogDismissedByUser) {
          _otaDialogOpen = false;
          return;
        }
        showDialog<void>(
          context: context,
          builder: (dialogCtx) {
            _otaDialogContext = dialogCtx;
            return WillPopScope(
              onWillPop: () async {
                _otaDialogOpen = false;
                _otaDialogContext = null;
                if (_otaController.state is! OtaHidden) {
                  _otaController.dismiss();
                }
                return true;
              },
              child: OtaUpdateDialog(controller: _otaController),
            );
          },
        ).whenComplete(() {
          _otaDialogOpen = false;
          _otaDialogContext = null;
          if (mounted && _otaController.state is! OtaHidden) {
            _otaController.dismiss();
          }
        });
      });
    } else if (state is OtaHidden && _otaDialogOpen) {
      _otaDialogOpen = false;
      final dCtx = _otaDialogContext;
      _otaDialogContext = null;
      if (dCtx != null &&
          dCtx.mounted &&
          (ModalRoute.of(dCtx)?.isCurrent ?? false)) {
        Navigator.of(dCtx).pop();
      }
    }
  }

  Future<void> _verifyPendingCashfreeAndRefresh() async {
    final paid = await CashfreePaymentService.verifyPendingOrderOnResume(
      _authSync,
    );
    if (!paid) {
      await _authSync.refreshProEntitlement(silent: true);
      await _maybeShowRefundSuccessNotice();
      await _checkProGiftTicket();
    } else if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(buildProPurchasedSnackBar(context));
    }
  }

  Future<void> _maybeShowRefundSuccessNotice() async {
    if (!mounted || _checkedRefundNoticeThisSession) return;
    final user = _authSync.user;
    final ent = _authSync.proEntitlement;
    if (user == null || ent == null) return;
    if (widget.store.adminForceFree || ProAccess.isAdmin(user)) return;
    if (ent.status.toLowerCase() != 'refunded') return;

    final orderKey = (ent.lastOrderId?.trim().isNotEmpty ?? false)
        ? ent.lastOrderId!.trim()
        : (ent.expiresAt?.toIso8601String() ?? 'latest');
    final prefKey =
        'sn_seen_refund_notice_${user.email.trim().toLowerCase()}_$orderKey';

    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(prefKey) == true) {
        _checkedRefundNoticeThisSession = true;
        return;
      }
      await prefs.setBool(prefKey, true);
    } catch (_) {}

    _checkedRefundNoticeThisSession = true;
    if (!mounted) return;
    final parts = user.displayName.trim().split(RegExp(r'\s+'));
    final greeting =
        (parts.isNotEmpty && parts.first.isNotEmpty) ? parts.first : 'there';
    final cleanOrderId = ent.lastOrderId?.trim() ?? '';
    final refundReq = cleanOrderId.isNotEmpty
        ? await _authSync.fetchMyRefundRequest(cleanOrderId)
        : null;
    if (!mounted) return;
    final msg = (refundReq?.adminMessage.trim().isNotEmpty ?? false)
        ? refundReq!.adminMessage.trim()
        : 'Hi $greeting, your refund of ₹${ent.resolvedAmountInr} has been sent! Please check your bank account and UPI app — it will reflect shortly.';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('refund_success_launch_dialog'),
        backgroundColor: AppColors.canvasOf(ctx),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Row(
          children: [
            Icon(Icons.check_circle_rounded, color: AppColors.impGreen),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Refund Successful!',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        content: Text(
          msg,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.45,
            color: AppColors.inkSecondaryOf(ctx),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            style: FilledButton.styleFrom(backgroundColor: AppColors.impGreen),
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  Future<void> _checkProGiftTicket({bool forcePopup = false}) async {
    if (!mounted) return;
    final user = _authSync.user;
    if (user == null) {
      if (_pendingGiftTicket != null && mounted) {
        setState(() => _pendingGiftTicket = null);
      }
      return;
    }

    final ticket = await ProGiftService.fetchMyGiftTicket();
    if (!mounted) return;

    if (ticket == null || !ticket.isPending) {
      if (_pendingGiftTicket != null) {
        setState(() => _pendingGiftTicket = null);
      }
      return;
    }

    if (_pendingGiftTicket?.orderId != ticket.orderId ||
        _pendingGiftTicket?.status != ticket.status ||
        _pendingGiftTicket?.note != ticket.note) {
      setState(() => _pendingGiftTicket = ticket);
    }

    if (_giftDialogOpen || _onboardingModalOpen || _authSync.needsOnboarding) {
      return;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final prefKey =
        'sn_gift_popup_last_${user.email.trim().toLowerCase()}_${ticket.orderId}';
    var shouldShow = forcePopup;
    if (!shouldShow) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final lastShownMs = prefs.getInt(prefKey) ?? 0;
        if (lastShownMs <= 0 ||
            (nowMs - lastShownMs) >= const Duration(minutes: 10).inMilliseconds) {
          shouldShow = true;
        }
      } catch (_) {
        shouldShow = true;
      }
    }

    if (!shouldShow || !mounted || _giftDialogOpen) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(prefKey, nowMs);
    } catch (_) {}

    await _openGiftClaimDialog(ticket);
  }

  Future<void> _openGiftClaimDialog(ProGiftTicket ticket) async {
    if (!mounted || _giftDialogOpen) return;
    _giftDialogOpen = true;
    try {
      final result = await showProGiftClaimDialog(
        context: context,
        ticket: ticket,
        authSync: _authSync,
      );
      if (!mounted) return;
      if (result != null && (result.isSuccess || result.deactivated)) {
        setState(() => _pendingGiftTicket = null);
      }
    } finally {
      _giftDialogOpen = false;
    }
  }

  void _goToOtaUpdateFromPopup() {
    _otaHighlightTimer?.cancel();
    _otaScrollTimer?.cancel();
    setState(() {
      _dismissedOtaLaunchPopup = true;
      _otaTileHighlighted = true;
    });
    _navigateToSection(bottomView: _BottomView.stats);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _otaScrollTimer = Timer(const Duration(milliseconds: 60), () {
        if (!mounted) return;
        final ctx = _otaTileKey.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(
            ctx,
            duration: const Duration(milliseconds: 520),
            curve: Curves.easeOutCubic,
            alignment: 0.35,
          );
        }
      });
    });
    _otaHighlightTimer = Timer(const Duration(milliseconds: 2800), () {
      if (mounted) {
        setState(() => _otaTileHighlighted = false);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _lastActiveTick = DateTime.now();
      _syncLockScreenPreview();
      unawaited(_verifyPendingCashfreeAndRefresh());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _flushActiveUsage();
      widget.store.flushPersist();
      if (widget.store.isVaultUnlocked) {
        widget.store.lockVault();
      }
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.detached) {
        unawaited(AppBrandingService.flushPendingLauncherIcon());
      }
    }
  }

  void _syncSecureScreenFlag() {
    final wantsSecure = _bottomView == _BottomView.notesHome &&
        _selectedTopTab == HomeCategoryTab.vault;
    if (wantsSecure != _isScreenSecure) {
      _isScreenSecure = wantsSecure;
      _securityBridge.setSecureScreen(wantsSecure);
    }
  }

  void _openSlideNotes({
    String? collectionId,
    DeckScope scope = DeckScope.allInScope,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SlideNotesScreen(
          store: widget.store,
          authSync: _authSync,
          onOpenLogin: _openAccountSheet,
          initialCollectionId: collectionId,
          initialScope: scope,
          onViewImpNotes: () {
            setState(() {
              _bottomView = _BottomView.notesHome;
              _selectedTopTab = HomeCategoryTab.impNotes;
            });
          },
        ),
      ),
    );
  }

  void _handleFabPressed() {
    if (_bottomView == _BottomView.notesHome &&
        _selectedTopTab == HomeCategoryTab.vault &&
        widget.store.isVaultUnlocked) {
      _showVaultCreateChooser();
      return;
    }
    _openNewNoteEditor();
  }

  void _showVaultCreateChooser() {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: canvasBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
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
                  'Add to Private Vault',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: inkPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  tileColor: softBg,
                  leading: const Icon(
                    Icons.pattern_rounded,
                    color: AppColors.vaultIndigo,
                  ),
                  title: Text(
                    'Add Password / Pattern',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: inkPrimary,
                    ),
                  ),
                  subtitle: const Text('9-dot pattern, PIN number, or text'),
                  onTap: () {
                    Navigator.pop(ctx);
                    showVaultPasswordSheet(
                      context: context,
                      store: widget.store,
                    );
                  },
                ),
                const SizedBox(height: 10),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  tileColor: softBg,
                  leading: Icon(Icons.sticky_note_2_outlined, color: inkPrimary),
                  title: Text(
                    'Add Private Note',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: inkPrimary,
                    ),
                  ),
                  subtitle: const Text('Sticky or full-page private note'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openNewNoteEditor();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openNewNoteEditor() {
    final inVault = _selectedTopTab == HomeCategoryTab.vault &&
        widget.store.isVaultUnlocked;
    final imp = _selectedTopTab == HomeCategoryTab.impNotes
        ? NoteImportance.important
        : NoteImportance.unreviewed;
    showNoteEditorSheet(
      context: context,
      store: widget.store,
      initialInVault: inVault,
      initialImportance: imp,
      hasPro: _hasPro,
      isSignedIn: _authSync.isSignedIn,
      onOpenLogin: _openAccountSheet,
      authSync: _authSync,
    );
  }

  Future<void> _softDeleteWithUndo(StickyNote note) async {
    final confirmed = await showDeleteNoteConfirmDialog(
      context: context,
      noteTitle: note.title,
      count: 1,
      inVault: note.inVault,
    );
    if (!confirmed || !mounted) return;
    final deleted = widget.store.deleteNote(note.id);
    if (!deleted || !mounted) return;
    if (!note.inVault) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 5),
            content: Text(
              'Moved "${note.title.isEmpty ? 'Note' : note.title}" to Trash',
            ),
            action: SnackBarAction(
              label: 'UNDO',
              onPressed: () => widget.store.restoreFromTrash(note.id),
            ),
          ),
        );
    }
  }

  void _handleHomePinStatus(PinToggleStatus status) {
    if (!mounted) return;
    switch (status) {
      case PinToggleStatus.pinned:
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Pinned note to top of Home')),
          );
        break;
      case PinToggleStatus.unpinned:
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Unpinned from Home')),
          );
        break;
      case PinToggleStatus.proRequired:
        _showProDialog(ProFeature.pinNotes);
        break;
      case PinToggleStatus.limitReached:
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'You can pin up to 5 notes on Home. Unpin one first.',
              ),
            ),
          );
        break;
      case PinToggleStatus.notFound:
        break;
    }
  }

  void _pinSelectedBunch(List<StickyNote> visibleNotes) {
    if (_selectedNoteIds.isEmpty) return;
    final selected = visibleNotes
        .where((n) => _selectedNoteIds.contains(n.id) && !n.inVault)
        .toList();
    if (selected.isEmpty) return;
    final allPinned = selected.every((n) => n.pinnedHome);
    var changed = 0;
    PinToggleStatus? stopStatus;
    for (final n in selected) {
      if (allPinned) {
        if (n.pinnedHome) {
          widget.store.toggleHomePin(n.id, hasPro: _hasPro);
          changed++;
        }
      } else if (!n.pinnedHome) {
        final st = widget.store.toggleHomePin(n.id, hasPro: _hasPro);
        if (st == PinToggleStatus.pinned) {
          changed++;
        } else {
          stopStatus = st;
          break;
        }
      }
    }
    setState(() => _selectedNoteIds.clear());
    if (stopStatus != null) {
      _handleHomePinStatus(stopStatus);
    } else if (changed > 0 && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              allPinned
                  ? 'Unpinned $changed note(s) from Home'
                  : 'Pinned $changed note(s) to top of Home',
            ),
          ),
        );
    }
  }

  void _showNoteQuickActions(StickyNote note) {
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    showModalBottomSheet(
      context: context,
      backgroundColor: canvasBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: borderSubtle,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  note.title.isEmpty ? 'Untitled Note' : note.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: inkPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                if (!note.inVault)
                  ListTile(
                    key: const Key('quick_pin_home_tile'),
                    leading: Icon(
                      note.pinnedHome
                          ? Icons.push_pin_rounded
                          : Icons.push_pin_outlined,
                      color: note.pinnedHome ? AppColors.vaultIndigo : null,
                    ),
                    title: Text(
                      note.pinnedHome
                          ? 'Unpin from Home'
                          : 'Pin to Top of Home (${widget.store.pinnedHomeCount()}/${_hasPro ? NotesStore.maxProHomePins : NotesStore.maxFreeHomePins})',
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      final status = widget.store.toggleHomePin(
                        note.id,
                        hasPro: _hasPro,
                      );
                      _handleHomePinStatus(status);
                    },
                  ),
                if (!note.inVault)
                  ListTile(
                    key: const Key('quick_select_multiple_tile'),
                    leading: const Icon(Icons.checklist_rtl_rounded),
                    title: const Text('Select Multiple Notes'),
                    onTap: () {
                      Navigator.pop(ctx);
                      _handleLongPressNote(note);
                    },
                  ),
                if (!note.inVault)
                  ListTile(
                    leading: const Icon(Icons.style_rounded),
                    title: const Text('Slide this category'),
                    onTap: () {
                      Navigator.pop(ctx);
                      _openSlideNotes(collectionId: note.collectionId);
                    },
                  ),
                if (!note.inVault)
                  ListTile(
                    leading: Icon(
                      note.importance == NoteImportance.important
                          ? Icons.star_border_rounded
                          : Icons.star_rounded,
                      color: AppColors.impGold,
                    ),
                    title: Text(
                      note.importance == NoteImportance.important
                          ? 'Remove from IMP Notes'
                          : 'Mark as Important (IMP)',
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.store.classifyNote(
                        note.id,
                        note.importance == NoteImportance.important
                            ? NoteImportance.unreviewed
                            : NoteImportance.important,
                      );
                    },
                  ),
                if (!note.inVault &&
                    note.importance != NoteImportance.unimportant)
                  ListTile(
                    leading: const Icon(Icons.low_priority_rounded),
                    title: const Text('Move to Unimportant'),
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.store.classifyNote(
                        note.id,
                        NoteImportance.unimportant,
                      );
                    },
                  ),
                if (!note.inVault && note.hasChecklist)
                  ListTile(
                    leading: Icon(
                      Icons.phonelink_lock_rounded,
                      color: (note.pinnedToLockScreen && _hasPro)
                          ? AppColors.impGreen
                          : null,
                    ),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            (note.pinnedToLockScreen && _hasPro)
                                ? 'Unpin from Lock Screen'
                                : 'Pin Checklist on Lock Screen',
                          ),
                        ),
                        if (!_hasPro) ...[
                          const SizedBox(width: 6),
                          const ProBadgePill(compact: true),
                        ],
                      ],
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      if (!_hasPro) {
                        _showProDialog(ProFeature.lockScreenChecklist);
                        return;
                      }
                      final nextPin = !note.pinnedToLockScreen;
                      widget.store.setPinnedToLockScreen(note.id, nextPin);
                      if (nextPin) {
                        await LockScreenService.requestNotificationPermission();
                        final status = await LockScreenService.syncPinnedFromStore(
                          widget.store,
                          hasPro: _hasPro,
                        );
                        if (!mounted) return;
                        ScaffoldMessenger.of(context)
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            SnackBar(
                              duration: const Duration(seconds: 5),
                              content: Text(
                                status == 'PERMISSION_NEEDED'
                                    ? 'Allow notifications so your checklist shows on the lock screen.'
                                    : 'Pinned to Lock Screen! If hidden, enable Lock Screen notifications in OS Settings.',
                              ),
                              action: SnackBarAction(
                                label: 'Settings',
                                onPressed: () {
                                  LockScreenService.openNotificationSettings();
                                },
                              ),
                            ),
                          );
                      }
                    },
                  ),
                ListTile(
                  leading: Icon(
                    note.inVault
                        ? Icons.lock_open_rounded
                        : Icons.lock_outline_rounded,
                    color: AppColors.vaultIndigo,
                  ),
                  title: Text(
                    note.inVault ? 'Remove from Vault' : 'Move to Vault',
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    if (!note.inVault) {
                      final unlocked = await ensureVaultUnlockedWithPrompt(
                        context: context,
                        store: widget.store,
                      );
                      if (!unlocked || !mounted) return;
                    }
                    await widget.store.toggleVault(note.id, !note.inVault);
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.delete_outline_rounded,
                    color: AppColors.unimpCoral,
                  ),
                  title: Text(
                    note.inVault ? 'Delete Vault Note' : 'Move to Trash',
                    style: const TextStyle(color: AppColors.unimpCoral),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _softDeleteWithUndo(note);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showCollectionDialog({NoteCollection? existing}) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _CollectionEditorDialog(
        store: widget.store,
        existing: existing,
      ),
    );
  }

  void _showCollectionOptions(NoteCollection col) {
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);
    final canDelete = widget.store.collections.length > 1;
    final palette = AppColors.paletteOf(context, col.colorId);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: canvasBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: borderSubtle,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(col.iconData, size: 20, color: palette.foldColor),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        col.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: inkPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ListTile(
                  leading: const Icon(Icons.style_rounded),
                  title: const Text('Slide Notes in this collection'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openSlideNotes(collectionId: col.id);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Rename / Edit icon & color'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showCollectionDialog(existing: col);
                  },
                ),
                ListTile(
                  key: Key('col_delete_${col.id}'),
                  enabled: canDelete,
                  leading: Icon(
                    Icons.delete_outline_rounded,
                    color: canDelete ? AppColors.unimpCoral : borderSubtle,
                  ),
                  title: Text(
                    'Delete Collection',
                    style: TextStyle(
                      color: canDelete ? AppColors.unimpCoral : borderSubtle,
                    ),
                  ),
                  subtitle: Text(
                    canDelete
                        ? 'Notes will be moved to your first remaining collection'
                        : 'Keep at least 1 collection in your workspace',
                  ),
                  onTap: !canDelete
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          final deleted = widget.store.deleteCollection(col.id);
                          if (deleted && mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content:
                                    Text('Deleted collection "${col.name}"'),
                              ),
                            );
                          }
                        },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _checkForOtaUpdate() async {
    await _otaController.openFromToolbar();
  }

  void _showTrashSheet() {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: canvasBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return AnimatedBuilder(
          animation: widget.store,
          builder: (ctx, _) {
            final items = widget.store.trashedNotes;
            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.72,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: borderSubtle,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Text(
                            'Trash (${items.length})',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: inkPrimary,
                            ),
                          ),
                          const Spacer(),
                          if (items.isNotEmpty)
                            TextButton(
                              onPressed: widget.store.emptyTrash,
                              child: const Text(
                                'Empty Trash',
                                style: TextStyle(color: AppColors.unimpCoral),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (items.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 32),
                          child: Text(
                            'Trash is empty. Deleted notes stay here for 30 days before auto-purge.',
                            textAlign: TextAlign.center,
                            style:
                                TextStyle(fontSize: 13, color: inkSecondary),
                          ),
                        )
                      else
                        Flexible(
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: items.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 8),
                            itemBuilder: (_, i) {
                              final n = items[i];
                              return ListTile(
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                tileColor: softBg,
                                title: Text(
                                  n.title.isEmpty ? 'Untitled Note' : n.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: inkPrimary,
                                  ),
                                ),
                                subtitle: Text(
                                  n.content,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: inkSecondary,
                                  ),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Restore',
                                      icon: const Icon(
                                        Icons.restore_from_trash_rounded,
                                        color: AppColors.impGreen,
                                      ),
                                      onPressed: () =>
                                          widget.store.restoreFromTrash(n.id),
                                    ),
                                    IconButton(
                                      tooltip: 'Delete forever',
                                      icon: const Icon(
                                        Icons.delete_forever_outlined,
                                        color: AppColors.unimpCoral,
                                      ),
                                      onPressed: () => widget.store
                                          .permanentlyDeleteFromTrash(n.id),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  List<StickyNote> _filterNotes(
    List<StickyNote> source, {
    bool applyContentFilter = true,
  }) {
    final q = _searchQuery.trim().toLowerCase();
    return source.where((n) {
      if (applyContentFilter &&
          !NotePointParser.matchesContentFilter(n, _contentFilter)) {
        return false;
      }
      if (q.isEmpty) return true;
      final colName = widget.store.collectionName(n.collectionId).toLowerCase();
      return n.title.toLowerCase().contains(q) ||
          n.content.toLowerCase().contains(q) ||
          colName.contains(q);
    }).toList();
  }

  void _openAccountSheet() {
    _accountSheetOpen = true;
    showLoginAccountSheet(
      context: context,
      authSync: _authSync,
      store: widget.store,
    ).whenComplete(() {
      _accountSheetOpen = false;
      if (mounted) {
        _onAuthStateChanged();
      }
    });
  }

  void _showProDialog(ProFeature feature) {
    showProFeatureDialog(
      context: context,
      feature: feature,
      isSignedIn: _authSync.isSignedIn,
      onOpenLogin: _openAccountSheet,
      onViewPlans: _openProPlanSheet,
    );
  }

  void _handleLongPressNote(StickyNote note) {
    if (!_hasPro) {
      _showProDialog(ProFeature.bunchSelect);
      return;
    }
    setState(() {
      _isReorderMode = false;
      if (!_selectedNoteIds.add(note.id)) {
        _selectedNoteIds.remove(note.id);
      }
    });
  }

  void _handleTapNote(StickyNote note) {
    if (_selectedNoteIds.isNotEmpty) {
      setState(() {
        if (!_selectedNoteIds.add(note.id)) {
          _selectedNoteIds.remove(note.id);
        }
      });
      return;
    }
    showNoteEditorSheet(
      context: context,
      store: widget.store,
      existingNote: note,
      hasPro: _hasPro,
      isSignedIn: _authSync.isSignedIn,
      onOpenLogin: _openAccountSheet,
      authSync: _authSync,
    );
  }

  Future<void> _openBunchEdit([Set<String>? visibleIds]) async {
    final targetIds = visibleIds != null
        ? _selectedNoteIds.intersection(visibleIds)
        : Set<String>.from(_selectedNoteIds);
    if (targetIds.isEmpty) return;
    final changed = await showBunchEditSheet(
      context: context,
      store: widget.store,
      selectedNoteIds: targetIds,
    );
    if (changed == true && mounted) {
      setState(() => _selectedNoteIds.clear());
    }
  }

  Future<void> _deleteSelectedBunch([Set<String>? visibleIds]) async {
    final targetIds = visibleIds != null
        ? _selectedNoteIds.intersection(visibleIds)
        : Set<String>.from(_selectedNoteIds);
    if (targetIds.isEmpty) return;
    final ids = targetIds.toList(growable: false);
    final confirmed = await showDeleteNoteConfirmDialog(
      context: context,
      count: ids.length,
    );
    if (!confirmed || !mounted) return;
    final count = widget.store.batchDeleteNotes(ids);
    setState(() => _selectedNoteIds.clear());
    if (count > 0 && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 5),
            content: Text('Moved $count notes to Trash'),
            action: SnackBarAction(
              label: 'UNDO',
              onPressed: () {
                for (final id in ids) {
                  widget.store.restoreFromTrash(id);
                }
              },
            ),
          ),
        );
    }
  }

  Widget _buildBunchSelectionBar(List<StickyNote> visibleNotes) {
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final visibleIds = visibleNotes.map((n) => n.id).toSet();
    final activeCount = _selectedNoteIds.intersection(visibleIds).length;
    final allSelected =
        visibleNotes.isNotEmpty && activeCount == visibleNotes.length;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        key: const Key('bunch_action_bar'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: softBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: AppColors.impGreen.withOpacity(0.5),
          ),
        ),
        child: Row(
          children: [
            IconButton(
              key: const Key('bunch_clear_btn'),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              tooltip: 'Cancel selection',
              onPressed: () => setState(() => _selectedNoteIds.clear()),
              icon: Icon(Icons.close_rounded, size: 18, color: inkPrimary),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                '${_selectedNoteIds.length} selected',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: inkPrimary,
                ),
              ),
            ),
            TextButton(
              key: const Key('bunch_select_all_btn'),
              onPressed: () {
                setState(() {
                  if (allSelected) {
                    _selectedNoteIds.clear();
                  } else {
                    _selectedNoteIds.addAll(visibleIds);
                  }
                });
              },
              child: Text(
                allSelected ? 'Clear' : 'Select All',
                style: const TextStyle(fontSize: 12),
              ),
            ),
            IconButton(
              key: const Key('bunch_pin_btn'),
              tooltip: 'Pin / Unpin on Home',
              onPressed: () => _pinSelectedBunch(visibleNotes),
              icon: const Icon(
                Icons.push_pin_rounded,
                size: 19,
                color: AppColors.vaultIndigo,
              ),
            ),
            IconButton(
              key: const Key('bunch_edit_btn'),
              tooltip: 'Bunch Edit',
              onPressed: () => _openBunchEdit(visibleIds),
              icon: const Icon(
                Icons.edit_note_rounded,
                size: 21,
                color: AppColors.vaultIndigo,
              ),
            ),
            IconButton(
              key: const Key('bunch_delete_btn'),
              tooltip: 'Bunch Delete',
              onPressed: () => _deleteSelectedBunch(visibleIds),
              icon: const Icon(
                Icons.delete_outline_rounded,
                size: 20,
                color: AppColors.unimpCoral,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    return AnimatedBuilder(
      animation: widget.store,
      builder: (context, _) {
        _syncSecureScreenFlag();

        final showFab = _bottomView != _BottomView.stats &&
            (_bottomView != _BottomView.notesHome ||
                _selectedTopTab != HomeCategoryTab.vault ||
                widget.store.isVaultUnlocked);

        return WillPopScope(
          onWillPop: _handleSystemBack,
          child: Stack(
            children: [
              Scaffold(
              backgroundColor: canvasBg,
              floatingActionButton: showFab
                  ? StickyFabButton(
                      key: const Key('home_fab_btn'),
                      onPressed: _handleFabPressed,
                    )
                  : null,
              bottomNavigationBar: _buildBottomNav(),
              body: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: _buildBody(),
                ),
              ),
            ),
            if (_otaController.hasAvailableUpdate &&
                !_dismissedOtaLaunchPopup &&
                _bottomView != _BottomView.stats)
              Positioned(
                top: MediaQuery.paddingOf(context).top + 10,
                left: 16,
                right: 16,
                child: Material(
                  key: const Key('ota_launch_popup_card'),
                  elevation: 10,
                  shadowColor: Colors.black.withOpacity(0.22),
                  borderRadius: BorderRadius.circular(18),
                  color: AppColors.canvasOf(context),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: AppColors.impGreen.withOpacity(0.55),
                        width: 1.4,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: AppColors.impGreen.withOpacity(0.14),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: const Icon(
                            Icons.system_update_rounded,
                            color: AppColors.impGreen,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'New Update • v${_otaController.availableUpdate?.versionName ?? ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.2,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.inkPrimaryOf(context),
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                'Latest features & fixes ready',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.inkSecondaryOf(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          key: const Key('ota_go_to_update_btn'),
                          onPressed: _goToOtaUpdateFromPopup,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.impGreen,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: const Text(
                            'Go to Update',
                            style: TextStyle(
                              fontSize: 11.8,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          key: const Key('ota_dismiss_launch_popup_btn'),
                          onPressed: () {
                            setState(() => _dismissedOtaLaunchPopup = true);
                          },
                          icon: Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: AppColors.inkSecondaryOf(context),
                          ),
                          padding: const EdgeInsets.all(4),
                          constraints: const BoxConstraints(),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (_showProCelebration)
              Positioned.fill(
                child: ProUnlockCelebrationOverlay(
                  onFinished: () {
                    if (mounted) setState(() => _showProCelebration = false);
                  },
                ),
              ),
          ],
        ),
        );
      },
    );
  }

  Widget _buildBody() {
    switch (_bottomView) {
      case _BottomView.notesHome:
        return _buildNotesHomeView();
      case _BottomView.triageBoard:
        return _buildTriageBoardView();
      case _BottomView.stats:
        return _buildStatsView();
    }
  }

  Widget _buildNotesHomeView() {
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);
    final signedInUser = _authSync.user;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: GestureDetector(
                key: const Key('header_pro_plan_btn'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (_hasPro) {
                    setState(() => _triggerHeaderLogoMorph());
                  }
                  _openProPlanSheet();
                },
                child: Row(
                  children: [
                    SlideNotesLogoMark(
                      key: const Key('header_logo_mark'),
                      size: 28,
                      isPro: _hasPro && _headerShowsProLogo,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Slide Notes',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 21.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.7,
                          color: inkPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              key: const Key('search_header_btn'),
              constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              onPressed: () {
                setState(() {
                  _isSearching = !_isSearching;
                  if (!_isSearching) {
                    _searchController.clear();
                    _searchQuery = '';
                    _selectedNoteIds.clear();
                  }
                });
              },
              icon: Icon(
                _isSearching ? Icons.close_rounded : Icons.search_rounded,
                size: 21,
                color: inkPrimary,
              ),
              tooltip: 'Search notes',
            ),
            const SizedBox(width: 8),
            Tooltip(
              message: signedInUser != null
                  ? '${signedInUser.displayName} • Cloud Sync'
                  : 'Login & Cloud Sync',
              child: GestureDetector(
                key: const Key('account_header_btn'),
                onTap: _openAccountSheet,
                child: signedInUser != null
                    ? ProAvatarBadge(
                        initials: signedInUser.initials,
                        hasPro: _hasPro,
                        radius: 14,
                      )
                    : Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: softBg,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: borderSubtle, width: 1),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.person_outline_rounded,
                              size: 16,
                              color: inkPrimary,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'Login',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: inkPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ],
        ),

        if (_isSearching) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _searchController,
            autofocus: true,
            style: TextStyle(color: inkPrimary),
            onChanged: (v) => setState(() {
              _searchQuery = v;
              _selectedNoteIds.clear();
            }),
            decoration: InputDecoration(
              hintText: 'Search public notes or collections...',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              filled: true,
              fillColor: softBg,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ],

        const SizedBox(height: 16),

        CategoryPillBar(
          selectedTab: _selectedTopTab,
          onSelect: (tab) => _navigateToSection(topTab: tab),
          allCount: widget.store.totalPublicCount,
          impCount: widget.store.impCount,
          collectionsCount: widget.store.collections.length,
          vaultCount: widget.store.vaultCount,
          isVaultUnlocked: widget.store.isVaultUnlocked,
        ),

        const SizedBox(height: 16),

        Expanded(
          child: _buildTopTabContent(),
        ),
      ],
    );
  }

  Widget _buildTopTabContent() {
    switch (_selectedTopTab) {
      case HomeCategoryTab.allNotes:
        return _buildAllNotesGrid();
      case HomeCategoryTab.impNotes:
        return _buildImpNotesGrid();
      case HomeCategoryTab.collections:
        return _buildCollectionsGrid();
      case HomeCategoryTab.vault:
        return VaultView(
          store: widget.store,
          searchQuery: _isSearching ? _searchQuery : '',
          onTapNote: (note) => showNoteEditorSheet(
            context: context,
            store: widget.store,
            existingNote: note,
            hasPro: _hasPro,
            isSignedIn: _authSync.isSignedIn,
            onOpenLogin: _openAccountSheet,
            authSync: _authSync,
          ),
          onMenuNote: _showNoteQuickActions,
          onAddVaultNote: _openNewNoteEditor,
        );
    }
  }

  Widget _buildAllNotesGrid() {
    List<StickyNote> baseNotes;
    switch (_allFilter) {
      case AllNotesStatusFilter.all:
        baseNotes = widget.store.publicNotes;
        break;
      case AllNotesStatusFilter.unreviewed:
        baseNotes = widget.store.unreviewedNotes;
        break;
      case AllNotesStatusFilter.unimportant:
        baseNotes = widget.store.unimportantNotes;
        break;
    }

    final searchFilteredBase = _filterNotes(baseNotes, applyContentFilter: false);
    final pointsCount = searchFilteredBase.where((n) => n.hasBullets).length;
    final checklistCount = searchFilteredBase.where((n) => n.hasChecklist).length;
    final plainCount = searchFilteredBase
        .where((n) => !n.isPointsNote && !n.hasChecklist && !n.hasBullets)
        .length;

    final notes = _filterNotes(baseNotes);

    return Column(
      children: [
        NotesFilterAndViewBar(
          statusFilter: _allFilter,
          onStatusChanged: (f) => setState(() {
            _allFilter = f;
            _selectedNoteIds.clear();
          }),
          totalCount: widget.store.totalPublicCount,
          inboxCount: widget.store.unreviewedCount,
          laterCount: widget.store.unimportantCount,
          contentFilter: _contentFilter,
          onContentChanged: (f) => setState(() {
            _contentFilter = f;
            _selectedNoteIds.clear();
          }),
          allTypesCount: searchFilteredBase.length,
          pointsCount: pointsCount,
          checklistCount: checklistCount,
          plainCount: plainCount,
          viewMode: widget.store.viewMode,
          onViewModeChanged: (m) => widget.store.setViewMode(m),
          hasPro: _hasPro,
          onProFeatureRequested: _showProDialog,
          isReorderMode: _isReorderMode,
          onToggleReorder: (v) => setState(() {
            _isReorderMode = v;
            if (v) _selectedNoteIds.clear();
          }),
        ),
        const SizedBox(height: 14),
        if (_authSync.isSyncing && notes.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: ShimmerScope(
              child: Container(
                key: const Key('cloud_sync_skeleton_bar'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.surfaceSoftOf(context),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  children: [
                    ShimmerBox(width: 14, height: 14, borderRadius: 7),
                    SizedBox(width: 8),
                    Expanded(
                      child: ShimmerBox(height: 10, borderRadius: 5),
                    ),
                    SizedBox(width: 24),
                    ShimmerBox(width: 54, height: 10, borderRadius: 5),
                  ],
                ),
              ),
            ),
          ),
        if (_selectedNoteIds.isNotEmpty) _buildBunchSelectionBar(notes),
        if (notes.isNotEmpty &&
            widget.store.totalPublicCount <= 1 &&
            !_dismissedTemplateBanner &&
            _searchQuery.isEmpty &&
            _contentFilter == NoteContentFilter.all &&
            _allFilter == AllNotesStatusFilter.all)
          _buildStarterTemplatesBanner(),
        Expanded(
          child: (_authSync.isSyncing && notes.isEmpty)
              ? NotesGridSkeleton(viewMode: widget.store.viewMode)
              : notes.isEmpty
                  ? (widget.store.totalPublicCount == 0 &&
                          _searchQuery.isEmpty &&
                          _contentFilter == NoteContentFilter.all &&
                          _allFilter == AllNotesStatusFilter.all
                      ? _buildEmptyTemplatesView()
                      : _buildEmptyNotesState(
                          title: _searchQuery.isNotEmpty ||
                                  _contentFilter != NoteContentFilter.all
                              ? 'No matching notes'
                              : 'No notes in this view',
                          subtitle: _searchQuery.isNotEmpty ||
                                  _contentFilter != NoteContentFilter.all
                              ? 'Try a different filter or search keyword.'
                              : 'Tap + to jot down a sticky note, or switch filter.',
                          isNotFound: _searchQuery.trim().isNotEmpty ||
                              _contentFilter != NoteContentFilter.all,
                        ))
                  : DraggableNotesGrid(
                  store: widget.store,
                  notes: notes,
                  viewMode: widget.store.viewMode,
                  showStackBackOnFirst: true,
                  isReorderMode: _isReorderMode,
                  isSelectionMode: _selectedNoteIds.isNotEmpty,
                  hasPro: _hasPro,
                  selectedNoteIds: _selectedNoteIds,
                  onTapNote: _handleTapNote,
                  onLongPressNote: _handleLongPressNote,
                  onMenuNote: _showNoteQuickActions,
                ),
        ),
      ],
    );
  }

  Widget _buildImpNotesGrid() {
    final baseImp = widget.store.importantNotes;
    final searchImp = _filterNotes(baseImp, applyContentFilter: false);
    final pointsCount = searchImp.where((n) => n.hasBullets).length;
    final checklistCount = searchImp.where((n) => n.hasChecklist).length;
    final plainCount = searchImp
        .where((n) => !n.isPointsNote && !n.hasChecklist && !n.hasBullets)
        .length;

    final notes = _filterNotes(baseImp);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);
    final canvasBg = AppColors.canvasOf(context);

    return Column(
      children: [
        NotesFilterAndViewBar(
          contentFilter: _contentFilter,
          onContentChanged: (f) => setState(() {
            _contentFilter = f;
            _selectedNoteIds.clear();
          }),
          allTypesCount: searchImp.length,
          pointsCount: pointsCount,
          checklistCount: checklistCount,
          plainCount: plainCount,
          viewMode: widget.store.viewMode,
          onViewModeChanged: (m) => widget.store.setViewMode(m),
          hasPro: _hasPro,
          onProFeatureRequested: _showProDialog,
          isReorderMode: _isReorderMode,
          onToggleReorder: (v) => setState(() {
            _isReorderMode = v;
            if (v) _selectedNoteIds.clear();
          }),
        ),
        const SizedBox(height: 14),
        if (_selectedNoteIds.isNotEmpty) _buildBunchSelectionBar(notes),
        Expanded(
          child: (_authSync.isSyncing && notes.isEmpty)
              ? NotesGridSkeleton(viewMode: widget.store.viewMode)
              : notes.isEmpty
                  ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_searchQuery.trim().isNotEmpty ||
                            _contentFilter != NoteContentFilter.all)
                          const BallActionArtwork(
                            key: Key('not_found_notes_ball_img'),
                            assetPath: BallActionAssets.notFoundNotes,
                            size: 118,
                            fallbackIcon: Icons.search_off_rounded,
                            fallbackColor: AppColors.vaultIndigo,
                          )
                        else
                          Icon(
                            Icons.star_outline_rounded,
                            size: 46,
                            color: inkMuted,
                          ),
                        const SizedBox(height: 12),
                        Text(
                          _searchQuery.trim().isNotEmpty ||
                                  _contentFilter != NoteContentFilter.all
                              ? 'No matching IMP Notes'
                              : 'No IMP Notes yet',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: inkPrimary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _contentFilter != NoteContentFilter.all
                              ? 'Switch back to All Types to see every IMP note.'
                              : 'Swipe RIGHT on cards in Slide Notes to promote them to Important.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: inkSecondary,
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: inkPrimary,
                            foregroundColor: canvasBg,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () {
                            if (_contentFilter != NoteContentFilter.all) {
                              setState(
                                  () => _contentFilter = NoteContentFilter.all);
                            } else {
                              _openSlideNotes();
                            }
                          },
                          child: Text(_contentFilter != NoteContentFilter.all
                              ? 'Show All Types'
                              : 'Start Sliding'),
                        ),
                      ],
                    ),
                  ),
                )
              : DraggableNotesGrid(
                  store: widget.store,
                  notes: notes,
                  viewMode: widget.store.viewMode,
                  isReorderMode: _isReorderMode,
                  isSelectionMode: _selectedNoteIds.isNotEmpty,
                  hasPro: _hasPro,
                  selectedNoteIds: _selectedNoteIds,
                  onTapNote: _handleTapNote,
                  onLongPressNote: _handleLongPressNote,
                  onMenuNote: _showNoteQuickActions,
                ),
        ),
      ],
    );
  }

  Widget _buildCollectionsGrid() {
    final q = _searchQuery.trim().toLowerCase();
    final cols = q.isEmpty
        ? widget.store.collections
        : widget.store.collections
            .where((c) => c.name.toLowerCase().contains(q))
            .toList();
    final cardBg = AppColors.surfaceCardOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final canvasBg = AppColors.canvasOf(context);

    return GridView.builder(
      padding: const EdgeInsets.only(top: 2, bottom: 96),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 14,
        mainAxisSpacing: 16,
        childAspectRatio: 0.94,
      ),
      itemCount: cols.length + 1,
      itemBuilder: (context, index) {
        if (index == cols.length) {
          return GestureDetector(
            key: const Key('new_collection_tile'),
            onTap: () {
              if (!_hasPro) {
                _showProDialog(ProFeature.collectionCreate);
                return;
              }
              _showCollectionDialog();
            },
            child: Stack(
              children: [
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: borderSubtle,
                        width: 1.5,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.create_new_folder_outlined,
                          size: 30,
                          color: inkSecondary,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'New Collection',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: inkPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (!_hasPro)
                  const Positioned(
                    top: 10,
                    right: 10,
                    child: ProBadgePill(compact: true),
                  ),
              ],
            ),
          );
        }

        final col = cols[index];
        final colNotes = widget.store.notesForCollection(col.id);
        final unrevCount = colNotes
            .where((n) => n.importance == NoteImportance.unreviewed)
            .length;
        final palette = AppColors.paletteOf(context, col.colorId);

        return GestureDetector(
          key: Key('col_card_${col.id}'),
          onLongPress: () => _showCollectionOptions(col),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => CollectionDetailScreen(
                  store: widget.store,
                  authSync: _authSync,
                  collection: col,
                  hasPro: _hasPro,
                  isSignedIn: _authSync.isSignedIn,
                  onOpenLogin: _openAccountSheet,
                  onEditCollection: (c) => _showCollectionDialog(existing: c),
                  onJumpToImp: () {
                    setState(() {
                      _bottomView = _BottomView.notesHome;
                      _selectedTopTab = HomeCategoryTab.impNotes;
                    });
                  },
                ),
              ),
            );
          },
          child: CustomPaint(
            painter: StickyNotePainter(
              backgroundColor: palette.background,
              foldColor: palette.foldColor,
              cornerRadius: 16,
              foldSize: 22,
              drawShadow: true,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 10, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: palette.foldColor.withOpacity(0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          col.iconData,
                          size: 20,
                          color: palette.foldColor,
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        key: Key('col_slide_${col.id}'),
                        onTap: () => _openSlideNotes(collectionId: col.id),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: inkPrimary,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.style_rounded,
                                size: 11,
                                color: canvasBg,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                'Slide',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: canvasBg,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      GestureDetector(
                        key: Key('col_menu_${col.id}'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _showCollectionOptions(col),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(
                            Icons.more_vert_rounded,
                            size: 18,
                            color: palette.mutedColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    col.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                      color: palette.textColor,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${colNotes.length} notes${unrevCount > 0 ? ' · $unrevCount new' : ''}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: palette.mutedColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTriageBoardView() {
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);

    List<StickyNote> notes;
    switch (_triageBucket) {
      case NoteImportance.unreviewed:
        notes = widget.store.unreviewedNotes;
        break;
      case NoteImportance.important:
        notes = widget.store.importantNotes;
        break;
      case NoteImportance.unimportant:
        notes = widget.store.unimportantNotes;
        break;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Row(
          children: [
            Text(
              'Triage Board',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.7,
                color: inkPrimary,
              ),
            ),
            const Spacer(),
            if (_triageBucket == NoteImportance.unimportant &&
                notes.isNotEmpty)
              TextButton(
                onPressed: widget.store.restoreAllUnimportantToReview,
                child: const Text('Restore All'),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Review notes sorted by your right & left swipes.',
          style: TextStyle(fontSize: 13, color: inkSecondary),
        ),
        const SizedBox(height: 14),
        SegmentedButton<NoteImportance>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: NoteImportance.unreviewed,
              label: Text('Inbox (${widget.store.unreviewedCount})'),
            ),
            ButtonSegment(
              value: NoteImportance.important,
              label: Text('IMP (${widget.store.impCount})'),
            ),
            ButtonSegment(
              value: NoteImportance.unimportant,
              label: Text('Later (${widget.store.unimportantCount})'),
            ),
          ],
          selected: {_triageBucket},
          onSelectionChanged: (set) {
            setState(() {
              _triageBucket = set.first;
              _selectedNoteIds.clear();
            });
          },
        ),
        const SizedBox(height: 14),
        if (_selectedNoteIds.isNotEmpty) _buildBunchSelectionBar(notes),
        Expanded(
          child: notes.isEmpty
              ? _buildEmptyNotesState(
                  title: _searchQuery.trim().isNotEmpty ||
                          _contentFilter != NoteContentFilter.all
                      ? 'No matching notes'
                      : 'Nothing in this bucket',
                  subtitle: _searchQuery.trim().isNotEmpty ||
                          _contentFilter != NoteContentFilter.all
                      ? 'Try a different filter or search keyword.'
                      : _triageBucket == NoteImportance.unimportant
                          ? 'Notes you swipe left in Slide Notes land here safely.'
                          : 'Tap Slide Notes to sort your cards quickly.',
                  isNotFound: _searchQuery.trim().isNotEmpty ||
                      _contentFilter != NoteContentFilter.all,
                  customBallAsset: BallActionAssets.triageBoardEmpty,
                  customBallKey: const Key('triage_board_empty_img'),
                )
              : DraggableNotesGrid(
                  store: widget.store,
                  notes: notes,
                  isReorderMode: _isReorderMode,
                  isSelectionMode: _selectedNoteIds.isNotEmpty,
                  hasPro: _hasPro,
                  selectedNoteIds: _selectedNoteIds,
                  onTapNote: _handleTapNote,
                  onLongPressNote: _handleLongPressNote,
                  onMenuNote: _showNoteQuickActions,
                ),
        ),
      ],
    );
  }

  Widget _buildStatsView() {
    final total = widget.store.totalPublicCount;
    final imp = widget.store.impCount;
    final unrev = widget.store.unreviewedCount;
    final unimp = widget.store.unimportantCount;
    final vault = widget.store.vaultCount;
    final trashCount = widget.store.trashCount;

    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final lastBackup = widget.store.lastBackupAt;

    return SingleChildScrollView(
      controller: _statsScrollController,
      padding: const EdgeInsets.only(top: 12, bottom: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Insights',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
              color: inkPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Overview, encrypted backup & preferences',
            style: TextStyle(fontSize: 13.5, color: inkSecondary),
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: softBg,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              children: [
                if (_authSync.isSignedIn)
                  ProAvatarBadge(
                    initials: _authSync.user!.initials,
                    hasPro: _hasPro,
                    radius: 20,
                  )
                else
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppColors.vaultIndigo.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: const Icon(
                      Icons.person_outline_rounded,
                      color: AppColors.vaultIndigo,
                    ),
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
                              _authSync.isSignedIn
                                  ? _authSync.user!.displayName
                                  : 'Google Account & Sync',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: inkPrimary,
                              ),
                            ),
                          ),
                          if (_hasPro) ...[
                            const SizedBox(width: 6),
                            const ProBadgePill(compact: true),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _authSync.isSignedIn
                            ? (_authSync.user!.isProfileComplete
                                ? '@${_authSync.user!.username} • ${_authSync.user!.profession}'
                                : '${_authSync.user!.email} • Tap to complete profile')
                            : 'Sign in with Google to sync & unlock profile',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: inkSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  key: const Key('insights_account_btn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: inkPrimary,
                    foregroundColor: AppColors.canvasOf(context),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: _openAccountSheet,
                  child: Text(_authSync.isSignedIn ? 'Account' : 'Login'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          InkWell(
            key: const Key('insights_pro_plan_card'),
            borderRadius: BorderRadius.circular(18),
            onTap: _openProPlanSheet,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: AppColors.isDark(context)
                      ? [
                          (_hasPro
                                  ? AppColors.vaultIndigo
                                  : AppColors.impGreen)
                              .withOpacity(0.22),
                          softBg,
                        ]
                      : [
                          (_hasPro
                                  ? AppColors.vaultIndigo
                                  : AppColors.impGreen)
                              .withOpacity(0.12),
                          softBg,
                        ],
                ),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: (_hasPro
                          ? AppColors.vaultIndigo
                          : AppColors.impGreen)
                      .withOpacity(0.35),
                ),
              ),
              child: Row(
                children: [
                  SlideNotesLogoMark(size: 38, isPro: _hasPro),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                ProAccess.isAdmin(_authSync.user)
                                    ? (_hasPro
                                        ? 'Admin Pro Membership'
                                        : 'Admin (Unpro Preview)')
                                    : (_hasPro
                                        ? 'Slide Notes Unlimited'
                                        : 'Go Unlimited • Pro Plan'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: inkPrimary,
                                ),
                              ),
                            ),
                            if (_hasPro) ...[
                              const SizedBox(width: 6),
                              const ProBadgePill(compact: true),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          ProAccess.isAdmin(_authSync.user)
                              ? (_hasPro
                                  ? 'Already Subscribed • Tap to switch Pro/Unpro'
                                  : 'Free preview active • Tap to switch back to Pro')
                              : 'Starts at ₹9 • Crown logo, lock screen checklist & stats',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: inkSecondary),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 16,
                    color: inkSecondary,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: softBg,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: widget.store.hasRecentBackup
                        ? AppColors.impGreen.withOpacity(0.16)
                        : AppColors.vaultIndigo.withOpacity(0.16),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(
                    widget.store.hasRecentBackup
                        ? Icons.verified_user_rounded
                        : Icons.shield_outlined,
                    color: widget.store.hasRecentBackup
                        ? AppColors.impGreen
                        : AppColors.vaultIndigo,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Encrypted Backup',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: inkPrimary,
                        ),
                      ),
                      Text(
                        lastBackup == null
                            ? 'Local-only mode • Export encrypted backup'
                            : 'Last backup ${lastBackup.day}/${lastBackup.month}/${lastBackup.year}',
                        style: TextStyle(fontSize: 12, color: inkSecondary),
                      ),
                    ],
                  ),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: inkPrimary,
                    foregroundColor: AppColors.canvasOf(context),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () =>
                      showBackupSheet(context: context, store: widget.store),
                  child: const Text('Backup'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _StatStickyTile(
                  label: 'Total Notes',
                  value: '$total',
                  colorId: 'cloud',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatStickyTile(
                  label: 'IMP Notes',
                  value: '$imp',
                  colorId: 'butter',
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _StatStickyTile(
                  label: 'Unreviewed',
                  value: '$unrev',
                  colorId: 'pink',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatStickyTile(
                  label: 'Vault Items',
                  value: '$vault',
                  colorId: 'violet',
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          InsightsAnalyticsPanel(
            store: widget.store,
            hasPro: _hasPro,
            onRequestHeatmapPro: () =>
                _showProDialog(ProFeature.analyticsHeatmap),
            onOpenSmartSlide: () =>
                _openSlideNotes(scope: DeckScope.smartDueOnly),
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: softBg,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Preferences & Actions',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: inkPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                if (_pendingGiftTicket != null && _pendingGiftTicket!.isPending)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: AppColors.impGreen.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: AppColors.impGreen.withOpacity(0.45),
                      ),
                    ),
                    child: ListTile(
                      key: const Key('claim_pro_ticket_tile'),
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                      leading: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AppColors.impGreen.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.card_giftcard_rounded,
                          color: AppColors.impGreen,
                          size: 20,
                        ),
                      ),
                      title: const Text(
                        'Claim Pro Ticket',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(
                        '${_pendingGiftTicket!.planTitle} • Tap to claim free access',
                      ),
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.impGreen,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Text(
                          'CLAIM',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      onTap: () => _openGiftClaimDialog(_pendingGiftTicket!),
                    ),
                  ),
                SwitchListTile(
                  key: const Key('theme_toggle_btn'),
                  contentPadding: EdgeInsets.zero,
                  secondary: Icon(
                    widget.store.isDarkMode
                        ? Icons.dark_mode_rounded
                        : Icons.light_mode_rounded,
                  ),
                  title: const Text('Dark Mode'),
                  subtitle: const Text('Obsidian surface with glowing sticky corners'),
                  value: widget.store.isDarkMode,
                  onChanged: (v) => widget.store.toggleDarkMode(v),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.style_rounded),
                  title: const Text('Slide Unreviewed Notes'),
                  subtitle: Text('$unrev waiting for swipe triage'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _openSlideNotes(
                    scope: unrev > 0
                        ? DeckScope.unreviewedOnly
                        : DeckScope.allInScope,
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.delete_outline_rounded),
                  title: Text('Trash ($trashCount)'),
                  subtitle: const Text('Recover deleted notes within 30 days'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _showTrashSheet,
                ),
                AnimatedContainer(
                  key: _otaTileKey,
                  duration: const Duration(milliseconds: 350),
                  curve: Curves.easeOutCubic,
                  padding: _otaTileHighlighted
                      ? const EdgeInsets.symmetric(horizontal: 10, vertical: 2)
                      : EdgeInsets.zero,
                  decoration: BoxDecoration(
                    color: _otaTileHighlighted
                        ? AppColors.impGreen.withOpacity(0.14)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                    border: _otaTileHighlighted
                        ? Border.all(color: AppColors.impGreen, width: 1.6)
                        : null,
                  ),
                  child: ListTile(
                    key: const Key('ota_header_btn'),
                    contentPadding: EdgeInsets.zero,
                    leading: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Icon(
                          _otaController.hasAvailableUpdate
                              ? Icons.system_update_rounded
                              : Icons.system_update_outlined,
                          color: _otaController.hasAvailableUpdate
                              ? AppColors.impGreen
                              : null,
                        ),
                        if (_otaController.hasAvailableUpdate)
                          Positioned(
                            key: const Key('ota_update_dot'),
                            right: -1,
                            top: -1,
                            child: Container(
                              width: 7.5,
                              height: 7.5,
                              decoration: const BoxDecoration(
                                color: AppColors.impGreen,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                      ],
                    ),
                    title: const Text('Check for App Updates (OTA)'),
                    subtitle: Text(
                      _otaController.hasAvailableUpdate
                          ? 'Update v${_otaController.availableUpdate!.versionName} ready • Tap to install'
                          : 'In-app OTA • Multi-mirror GitHub & CDN',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: _checkForOtaUpdate,
                  ),
                ),
                if (unimp > 0)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.cleaning_services_outlined),
                    title: const Text('Move Unimportant Notes to Trash'),
                    subtitle: Text('$unimp notes marked Later'),
                    onTap: () async {
                      final confirm = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          backgroundColor: AppColors.canvasOf(ctx),
                          title: const Text('Move Unimportant to Trash?'),
                          content: Text(
                            '$unimp notes marked Later will be moved to Trash (recoverable for 30 days).',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('Cancel'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('Move to Trash'),
                            ),
                          ],
                        ),
                      );
                      if (confirm == true && mounted) {
                        final count = widget.store.clearUnimportant();
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Moved $count notes to Trash.'),
                          ),
                        );
                      }
                    },
                  ),
                if (kDebugMode)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.restore_rounded),
                    title: const Text('Reset Demo Notes (Debug)'),
                    subtitle: const Text('Restore starter sample sticky notes'),
                    onTap: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Reset Demo Notes?'),
                          content: const Text(
                            'This replaces public notes with starter sample notes.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('Cancel'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('Reset'),
                            ),
                          ],
                        ),
                      );
                      if (ok == true && mounted) {
                        widget.store.resetToDemo();
                      }
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyNotesState({
    required String title,
    required String subtitle,
    bool isNotFound = false,
    String? customBallAsset,
    Key? customBallKey,
  }) {
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isNotFound)
              const BallActionArtwork(
                key: Key('not_found_notes_ball_img'),
                assetPath: BallActionAssets.notFoundNotes,
                size: 122,
                fallbackIcon: Icons.search_off_rounded,
                fallbackColor: AppColors.vaultIndigo,
              )
            else if (customBallAsset != null)
              BallActionArtwork(
                key: customBallKey,
                assetPath: customBallAsset,
                size: 122,
                fallbackIcon: Icons.grid_view_rounded,
                fallbackColor: AppColors.vaultIndigo,
              )
            else
              Icon(
                Icons.sticky_note_2_outlined,
                size: 42,
                color: inkMuted,
              ),
            const SizedBox(height: 12),
            Text(
              title,
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: inkPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStarterTemplatesBanner() {
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final canvasBg = AppColors.canvasOf(context);

    return Container(
      key: const Key('starter_templates_banner'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: softBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.impGreen.withOpacity(0.35),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.auto_awesome_rounded,
            size: 18,
            color: AppColors.impGreen,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Load Ready Starter Templates',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: inkPrimary,
                  ),
                ),
                Text(
                  'Anime points, 5-step morning checklist, Loan IMP ★ & more',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: inkSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: const Key('banner_load_templates_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: inkPrimary,
              foregroundColor: canvasBg,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () {
              final added = widget.store.addAllStarterTemplates();
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(
                    content: Text(
                      'Added ${added.length} starter templates to Home!',
                    ),
                  ),
                );
            },
            child: const Text(
              'Add',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: () => setState(() => _dismissedTemplateBanner = true),
            icon: Icon(Icons.close_rounded, size: 16, color: inkSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyTemplatesView() {
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final canvasBg = AppColors.canvasOf(context);
    const specs = NotesStore.starterTemplates;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(2, 6, 2, 96),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Start with Templates',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Tap any card to add it, or load all 4 onto Home.',
                      style: TextStyle(fontSize: 12.5, color: inkSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const Key('load_all_templates_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: inkPrimary,
                  foregroundColor: canvasBg,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () {
                  final added = widget.store.addAllStarterTemplates();
                  ScaffoldMessenger.of(context)
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      SnackBar(
                        content: Text(
                          'Loaded ${added.length} starter templates onto Home!',
                        ),
                      ),
                    );
                },
                icon: const Icon(Icons.auto_awesome_rounded, size: 15),
                label: const Text(
                  'Add All',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
              childAspectRatio: 0.86,
            ),
            itemCount: specs.length,
            itemBuilder: (context, index) {
              final spec = specs[index];
              final pal = AppColors.paletteOf(context, spec.colorId);
              final previewText = spec.content
                  .replaceAll('[ ] ', '☐ ')
                  .replaceAll('[x] ', '☑ ');
              return GestureDetector(
                key: Key('starter_tpl_${spec.id}'),
                onTap: () {
                  widget.store.addStarterTemplate(spec);
                  ScaffoldMessenger.of(context)
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      SnackBar(
                        content: Text('Added "${spec.title}" template to Home'),
                      ),
                    );
                },
                child: CustomPaint(
                  painter: StickyNotePainter(
                    backgroundColor: pal.background,
                    foldColor: pal.foldColor,
                    cornerRadius: 18,
                    foldSize: 18,
                    drawShadow: true,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: pal.foldColor.withOpacity(0.22),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            spec.badge,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: pal.textColor,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          spec.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: pal.textColor,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              previewText,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.8,
                                height: 1.35,
                                color: pal.mutedColor,
                              ),
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3.5,
                          ),
                          decoration: BoxDecoration(
                            color: pal.foldColor.withOpacity(0.16),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.add_circle_outline_rounded,
                                size: 14,
                                color: pal.textColor,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Use',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: pal.textColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildBottomNav() {
    final canvasBg = AppColors.canvasOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    return Container(
      decoration: BoxDecoration(
        color: canvasBg,
        border: Border(
          top: BorderSide(color: borderSubtle, width: 0.8),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 58,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _BottomNavIcon(
                key: const Key('nav_notes_btn'),
                icon: Icons.sticky_note_2_outlined,
                activeIcon: Icons.sticky_note_2_rounded,
                selected: _bottomView == _BottomView.notesHome &&
                    _selectedTopTab != HomeCategoryTab.impNotes,
                tooltip: 'Notes',
                onTap: () => _navigateToSection(
                  bottomView: _BottomView.notesHome,
                  topTab: HomeCategoryTab.allNotes,
                ),
              ),
              _BottomNavIcon(
                key: const Key('nav_slide_btn'),
                icon: Icons.play_arrow_outlined,
                activeIcon: Icons.play_arrow_rounded,
                customAssetPath: BallActionAssets.decksSlidesNav,
                selected: false,
                tooltip: 'Slide Notes',
                onTap: () => _openSlideNotes(),
              ),
              _BottomNavIcon(
                key: const Key('nav_triage_btn'),
                icon: Icons.grid_view_outlined,
                activeIcon: Icons.grid_view_rounded,
                selected: _bottomView == _BottomView.triageBoard,
                tooltip: 'Triage Board',
                onTap: () =>
                    _navigateToSection(bottomView: _BottomView.triageBoard),
              ),
              _BottomNavIcon(
                key: const Key('nav_imp_btn'),
                icon: Icons.adjust_rounded,
                activeIcon: Icons.adjust_rounded,
                selected: _bottomView == _BottomView.notesHome &&
                    _selectedTopTab == HomeCategoryTab.impNotes,
                tooltip: 'IMP Notes',
                onTap: () => _navigateToSection(
                  bottomView: _BottomView.notesHome,
                  topTab: HomeCategoryTab.impNotes,
                ),
              ),
              _BottomNavIcon(
                key: const Key('nav_stats_btn'),
                icon: Icons.bar_chart_rounded,
                activeIcon: Icons.bar_chart_rounded,
                selected: _bottomView == _BottomView.stats,
                tooltip: 'Insights',
                onTap: () => _navigateToSection(bottomView: _BottomView.stats),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CollectionEditorDialog extends StatefulWidget {
  final NotesStore store;
  final NoteCollection? existing;

  const _CollectionEditorDialog({
    required this.store,
    this.existing,
  });

  @override
  State<_CollectionEditorDialog> createState() => _CollectionEditorDialogState();
}

class _CollectionEditorDialogState extends State<_CollectionEditorDialog> {
  late final TextEditingController _nameController;
  late String _selectedIconId;
  late String _selectedColor;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.existing?.name ?? '');
    _selectedIconId = CollectionIcons.normalizeId(
      widget.existing?.emoji ?? CollectionIcons.all.first.id,
    );
    _selectedColor = widget.existing?.colorId ?? 'pink';
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);
    final isEdit = widget.existing != null;

    return AlertDialog(
      backgroundColor: canvasBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
      ),
      title: Text(
        isEdit ? 'Edit Collection' : 'New Collection',
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: inkPrimary,
        ),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('col_name_field'),
              controller: _nameController,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              style: TextStyle(color: inkPrimary),
              decoration: InputDecoration(
                hintText: 'e.g. Startup Ideas, Travel...',
                filled: true,
                fillColor: softBg,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Icon (20 vector icons)',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: inkSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: CollectionIcons.all.map((preset) {
                final active = preset.id == _selectedIconId;
                return Tooltip(
                  message: preset.label,
                  child: GestureDetector(
                    key: Key('col_icon_${preset.id}'),
                    onTap: () => setState(() => _selectedIconId = preset.id),
                    child: Container(
                      width: 38,
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: active ? inkPrimary : softBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: active ? inkPrimary : borderSubtle,
                          width: 1,
                        ),
                      ),
                      child: Icon(
                        preset.icon,
                        size: 20,
                        color: active ? canvasBg : inkPrimary,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            Text(
              'Theme Color (10 shades)',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: inkSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: AppColors.palettesFor(context).map((p) {
                final active = p.id == _selectedColor;
                return GestureDetector(
                  key: Key('col_color_${p.id}'),
                  onTap: () => setState(() => _selectedColor = p.id),
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: p.background,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: active ? inkPrimary : p.foldColor,
                        width: active ? 2.4 : 1.2,
                      ),
                    ),
                    child: active
                        ? Icon(
                            Icons.check_rounded,
                            size: 14,
                            color: p.textColor,
                          )
                        : null,
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('col_save_btn'),
          style: FilledButton.styleFrom(
            backgroundColor: inkPrimary,
            foregroundColor: canvasBg,
          ),
          onPressed: () {
            final name = _nameController.text.trim();
            if (name.isEmpty) return;
            if (isEdit) {
              widget.store.updateCollection(
                widget.existing!.copyWith(
                  name: name,
                  emoji: _selectedIconId,
                  colorId: _selectedColor,
                ),
              );
            } else {
              widget.store.addCollection(
                name: name,
                emoji: _selectedIconId,
                colorId: _selectedColor,
              );
            }
            Navigator.pop(context);
          },
          child: Text(isEdit ? 'Save' : 'Create'),
        ),
      ],
    );
  }
}

class _BottomNavIcon extends StatelessWidget {
  final IconData icon;
  final IconData activeIcon;
  final String? customAssetPath;
  final bool selected;
  final String tooltip;
  final VoidCallback onTap;

  const _BottomNavIcon({
    super.key,
    required this.icon,
    required this.activeIcon,
    this.customAssetPath,
    required this.selected,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkMuted = AppColors.inkMutedOf(context);

    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: SizedBox(
          width: 52,
          height: 46,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (customAssetPath != null)
                Image.asset(
                  customAssetPath!,
                  key: const Key('nav_slide_ball_img'),
                  width: 28,
                  height: 28,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, __, ___) => Icon(
                    selected ? activeIcon : icon,
                    size: 24,
                    color: selected ? inkPrimary : inkMuted,
                  ),
                )
              else
                Icon(
                  selected ? activeIcon : icon,
                  size: 24,
                  color: selected ? inkPrimary : inkMuted,
                ),
              const SizedBox(height: 3),
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: selected ? 5 : 0,
                height: 4,
                decoration: BoxDecoration(
                  color: inkPrimary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatStickyTile extends StatelessWidget {
  final String label;
  final String value;
  final String colorId;

  const _StatStickyTile({
    required this.label,
    required this.value,
    required this.colorId,
  });

  @override
  Widget build(BuildContext context) {
    final palette = AppColors.paletteOf(context, colorId);
    return SizedBox(
      height: 108,
      child: CustomPaint(
        painter: StickyNotePainter(
          backgroundColor: palette.background,
          foldColor: palette.foldColor,
          cornerRadius: 16,
          foldSize: 20,
          drawShadow: true,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: palette.mutedColor,
                ),
              ),
              Text(
                value,
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                  color: palette.textColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

