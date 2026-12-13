import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/auth_sync_service.dart';
import '../theme/app_theme.dart';
import 'sheet_drag_handle.dart';
import 'skeleton_loaders.dart';

String formatShortDate(DateTime? dt) {
  if (dt == null) return '—';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final local = dt.toLocal();
  final d = local.day.toString().padLeft(2, '0');
  final m = months[local.month - 1];
  return '$d $m ${local.year}';
}

/// Official Pro Membership Receipt, Expiry, 7-Day Refund status & All Invoice Logs.
Future<void> showProInvoiceSheet({
  required BuildContext context,
  required ProEntitlement entitlement,
  List<ProEntitlement>? allInvoices,
  String? userName,
  AuthSyncService? authSync,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _ProInvoiceModal(
      entitlement: entitlement,
      allInvoices: allInvoices,
      userName: userName,
      authSync: authSync,
    ),
  );
}

class _ProInvoiceModal extends StatefulWidget {
  final ProEntitlement entitlement;
  final List<ProEntitlement>? allInvoices;
  final String? userName;
  final AuthSyncService? authSync;

  const _ProInvoiceModal({
    required this.entitlement,
    this.allInvoices,
    this.userName,
    this.authSync,
  });

  @override
  State<_ProInvoiceModal> createState() => _ProInvoiceModalState();
}

class _ProInvoiceModalState extends State<_ProInvoiceModal> {
  late ProEntitlement _selectedEntitlement;
  RefundRequestRecord? _refundReq;
  bool _loadingRefund = false;
  bool _submittingRefund = false;

  List<ProEntitlement> get _allLogs {
    final source = widget.allInvoices ??
        widget.authSync?.invoiceHistory ??
        [widget.entitlement];
    if (source.isEmpty) return [_selectedEntitlement];
    final byId = <String, ProEntitlement>{};
    for (final e in source) {
      final k = (e.lastOrderId?.trim().isNotEmpty ?? false)
          ? e.lastOrderId!.trim()
          : '${e.plan}_${e.grantedAt?.toIso8601String() ?? e.email}';
      byId[k] = e;
    }
    final selKey = (_selectedEntitlement.lastOrderId?.trim().isNotEmpty ?? false)
        ? _selectedEntitlement.lastOrderId!.trim()
        : '${_selectedEntitlement.plan}_${_selectedEntitlement.grantedAt?.toIso8601String() ?? _selectedEntitlement.email}';
    byId.putIfAbsent(selKey, () => _selectedEntitlement);
    return byId.values.toList()
      ..sort((a, b) {
        final da = a.grantedAt ?? a.expiresAt ?? DateTime(2000);
        final db = b.grantedAt ?? b.expiresAt ?? DateTime(2000);
        return db.compareTo(da);
      });
  }

  String _orderIdFor(ProEntitlement ent) =>
      (ent.lastOrderId?.trim().isNotEmpty ?? false)
          ? ent.lastOrderId!.trim()
          : FirebaseAuthSyncBackend.deterministicFallbackOrderId(ent.email);

  String get _orderId => _orderIdFor(_selectedEntitlement);

  bool get _hasVerifiableOrderId =>
      _selectedEntitlement.lastOrderId?.trim().isNotEmpty ?? false;

  bool get _isRefunded =>
      _selectedEntitlement.status.toLowerCase() == 'refunded' ||
      _refundReq?.status == 'refunded';

  bool get _within7Days {
    if (!_hasVerifiableOrderId) return false;
    final bought = _selectedEntitlement.grantedAt;
    if (bought == null) return false;
    return DateTime.now().difference(bought).inHours <= 7 * 24;
  }

  @override
  void initState() {
    super.initState();
    _selectedEntitlement = widget.entitlement;
    _loadRefundStatus();
  }

  Future<void> _loadRefundStatus() async {
    final auth = widget.authSync;
    if (auth == null) return;
    final requestedOrderId = _orderId;
    setState(() => _loadingRefund = true);
    RefundRequestRecord? req;
    try {
      req = await auth.fetchMyRefundRequest(requestedOrderId);
    } catch (_) {
      req = null;
    } finally {
      if (mounted && _orderId == requestedOrderId) {
        setState(() {
          _refundReq = req;
          _loadingRefund = false;
        });
      }
    }
  }

  Future<void> _openRequestRefundSheet() async {
    const reasons = [
      'Purchased by mistake',
      'Not using Pro features',
      'Faced an issue in app',
      'Other reason',
    ];
    var selectedReason = reasons.first;

    final confirmed = await showDialog<String>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text(
            'Request Refund',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'You can request a full refund within 7 days of purchase. Once reviewed, your Pro pass closes and the amount returns to your UPI account.',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              ...reasons.map(
                (r) => RadioListTile<String>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: r,
                  groupValue: selectedReason,
                  title: Text(r, style: const TextStyle(fontSize: 13.5)),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => selectedReason = v);
                  },
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('confirm_refund_request_btn'),
              onPressed: () => Navigator.pop(dialogCtx, selectedReason),
              child: const Text('Submit Request'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == null || widget.authSync == null) return;
    setState(() => _submittingRefund = true);
    try {
      final created = await widget.authSync!.submitRefundRequest(
        entitlement: _selectedEntitlement,
        reason: confirmed,
      );
      if (!mounted) return;
      setState(() {
        _refundReq = created;
        _submittingRefund = false;
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Refund request sent! We will update you shortly.'),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      setState(() => _submittingRefund = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Could not send request: $e')),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    final active = _selectedEntitlement.isActive && !_isRefunded;
    final daysLeft = _selectedEntitlement.daysRemaining;
    final logs = _allLogs;

    String badgeText = 'EXPIRED';
    Color badgeColor = AppColors.unimpCoral;
    if (_isRefunded) {
      badgeText = 'REFUNDED • REVOKED';
      badgeColor = AppColors.unimpCoral;
    } else if (_refundReq?.status == 'accepted') {
      badgeText = 'REFUND ACCEPTED';
      badgeColor = const Color(0xFFD97706);
    } else if (_refundReq?.status == 'declined') {
      badgeText = 'REFUND UPDATE';
      badgeColor = AppColors.unimpCoral;
    } else if (_refundReq?.status == 'requested') {
      badgeText = 'REFUND REQUESTED';
      badgeColor = AppColors.vaultIndigo;
    } else if (active) {
      badgeText = 'PAID • ACTIVE';
      badgeColor = const Color(0xFF16A34A);
    }

    final rawSupportMsg = _refundReq?.adminMessage.trim() ?? '';
    final isStaleAcceptMsg =
        rawSupportMsg.toLowerCase().contains('wait 24 hours') ||
            rawSupportMsg.toLowerCase().contains('request accepted');
    final refundBannerMsg =
        (rawSupportMsg.isNotEmpty && !isStaleAcceptMsg)
            ? rawSupportMsg
            : 'Your refund of ₹${_selectedEntitlement.resolvedAmountInr} has been sent! Please check your bank account and UPI app — it will reflect shortly.';

    return Container(
      key: const Key('pro_invoice_sheet'),
      decoration: BoxDecoration(
        color: canvasBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetDragHandle(key: Key('pro_invoice_drag_handle')),
            Row(
              children: [
                SlideNotesLogoMark(size: 38, isPro: active),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Pro Membership Receipt',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: inkPrimary,
                        ),
                      ),
                      Text(
                        'Slide Notes • Official Invoice',
                        style: TextStyle(
                          fontSize: 12,
                          color: inkSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: badgeColor.withOpacity(0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    badgeText,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: badgeColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
              if (_isRefunded) ...[
                Container(
                  key: const Key('invoice_refund_success_card'),
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 14),
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    color: AppColors.isDark(context)
                        ? AppColors.impGreen.withOpacity(0.16)
                        : const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: AppColors.impGreen.withOpacity(0.55),
                      width: 1.4,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AppColors.impGreen.withOpacity(0.18),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.check_circle_rounded,
                          color: AppColors.impGreen,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Refund Successful! · ₹${_selectedEntitlement.resolvedAmountInr}',
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: AppColors.impGreen,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              refundBannerMsg,
                              style: TextStyle(
                                fontSize: 12.2,
                                height: 1.4,
                                fontWeight: FontWeight.w500,
                                color: inkPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: softBg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: borderSubtle),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _selectedEntitlement.planTitle,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: inkPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _isRefunded
                                    ? 'Refunded & Pro pass revoked'
                                    : active && daysLeft != null
                                        ? '$daysLeft day${daysLeft == 1 ? '' : 's'} remaining'
                                        : 'Plan ended',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: active
                                      ? AppColors.impGreen
                                      : AppColors.unimpCoral,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '₹${_selectedEntitlement.resolvedAmountInr}',
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w900,
                            color: inkPrimary,
                            decoration: _isRefunded
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Divider(height: 1, color: borderSubtle),
                    const SizedBox(height: 14),
                    if (widget.userName != null &&
                        widget.userName!.trim().isNotEmpty)
                      _InvoiceRow(
                        label: 'Account Name',
                        value: widget.userName!.trim(),
                        inkPrimary: inkPrimary,
                        inkSecondary: inkSecondary,
                      ),
                    _InvoiceRow(
                      label: 'Google Email',
                      value: _selectedEntitlement.email,
                      inkPrimary: inkPrimary,
                      inkSecondary: inkSecondary,
                    ),
                    _InvoiceRow(
                      label: 'Purchased On',
                      value: formatShortDate(_selectedEntitlement.grantedAt),
                      inkPrimary: inkPrimary,
                      inkSecondary: inkSecondary,
                    ),
                    _InvoiceRow(
                      label: _isRefunded ? 'Closed On' : 'Expires On',
                      value: formatShortDate(_selectedEntitlement.expiresAt),
                      inkPrimary: inkPrimary,
                      inkSecondary: inkSecondary,
                      highlightValue: active,
                    ),
                    _InvoiceRow(
                      label: 'Payment Method',
                      value: _selectedEntitlement.source.toLowerCase() ==
                              'cashfree'
                          ? 'UPI • Cashfree'
                          : _selectedEntitlement.source.toUpperCase(),
                      inkPrimary: inkPrimary,
                      inkSecondary: inkSecondary,
                    ),
                    _InvoiceRow(
                      label: 'Receipt / Order ID',
                      value: _orderId,
                      inkPrimary: inkPrimary,
                      inkSecondary: inkSecondary,
                      isLast: true,
                    ),
                  ],
                ),
              ),
              if (_refundReq != null || _isRefunded) ...[
                const SizedBox(height: 12),
                _RefundLogCard(
                  entitlement: _selectedEntitlement,
                  refundReq: _refundReq,
                  isRefunded: _isRefunded,
                  softBg: softBg,
                  borderSubtle: borderSubtle,
                  inkPrimary: inkPrimary,
                  inkSecondary: inkSecondary,
                ),
              ],
              if (logs.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  key: const Key('all_invoice_logs_card'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: softBg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'All Invoice Logs (${logs.length})',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Every purchase and refund receipt stays recorded here.',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      ...logs.map((entry) {
                        final entryOrderId = _orderIdFor(entry);
                        final isSelected = entryOrderId == _orderId;
                        final entryRefunded =
                            entry.status.toLowerCase() == 'refunded';
                        final entryActive = entry.isActive && !entryRefunded;
                        final statusLabel = entryRefunded
                            ? 'REFUNDED'
                            : (entryActive ? 'ACTIVE' : 'EXPIRED');
                        final statusColor = entryRefunded
                            ? AppColors.unimpCoral
                            : (entryActive
                                ? const Color(0xFF16A34A)
                                : inkSecondary);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              if (isSelected) return;
                              setState(() {
                                _selectedEntitlement = entry;
                                _refundReq = null;
                              });
                              _loadRefundStatus();
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? canvasBg
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isSelected
                                      ? AppColors.vaultIndigo
                                      : borderSubtle,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${entry.planTitle} • ₹${entry.resolvedAmountInr}',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: inkPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${formatShortDate(entry.grantedAt)} • $entryOrderId',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: inkSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: statusColor.withOpacity(0.14),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      statusLabel,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: statusColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],
              if (!_loadingRefund &&
                  active &&
                  _within7Days &&
                  _refundReq == null &&
                  widget.authSync != null) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    key: const Key('request_refund_btn'),
                    onPressed:
                        _submittingRefund ? null : _openRequestRefundSheet,
                    icon: const Icon(
                      Icons.assignment_return_outlined,
                      size: 17,
                      color: AppColors.unimpCoral,
                    ),
                    label: Text(
                      _submittingRefund
                          ? 'Sending Request...'
                          : 'Need a refund? Request within 7 days',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.unimpCoral,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('copy_invoice_id_btn'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _orderId));
                        ScaffoldMessenger.of(context)
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            const SnackBar(
                              content: Text('Receipt ID copied to clipboard'),
                            ),
                          );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Copy Receipt ID'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: inkPrimary,
                        foregroundColor: canvasBg,
                      ),
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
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
    );
  }
}

class _RefundLogCard extends StatelessWidget {
  final ProEntitlement entitlement;
  final RefundRequestRecord? refundReq;
  final bool isRefunded;
  final Color softBg;
  final Color borderSubtle;
  final Color inkPrimary;
  final Color inkSecondary;

  const _RefundLogCard({
    required this.entitlement,
    required this.refundReq,
    required this.isRefunded,
    required this.softBg,
    required this.borderSubtle,
    required this.inkPrimary,
    required this.inkSecondary,
  });

  @override
  Widget build(BuildContext context) {
    final status = refundReq?.status ?? (isRefunded ? 'refunded' : 'requested');
    final adminMsg = refundReq?.adminMessage ?? '';

    return Container(
      key: const Key('invoice_refund_log_card'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: softBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Status Log',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: inkPrimary,
            ),
          ),
          const SizedBox(height: 8),
          _LogStep(
            done: true,
            title: 'Payment Received (₹${entitlement.resolvedAmountInr})',
            subtitle: formatShortDate(entitlement.grantedAt),
            inkPrimary: inkPrimary,
            inkSecondary: inkSecondary,
          ),
          if (refundReq != null)
            _LogStep(
              done: true,
              title: 'Refund Requested (${refundReq!.reason})',
              subtitle: formatShortDate(refundReq!.requestedAt),
              inkPrimary: inkPrimary,
              inkSecondary: inkSecondary,
            ),
          if (status == 'accepted' || status == 'refunded')
            _LogStep(
              done: true,
              title: 'Request Accepted • Wait 24 hours',
              subtitle: formatShortDate(refundReq?.acceptedAt),
              inkPrimary: inkPrimary,
              inkSecondary: inkSecondary,
            ),
          if (status == 'declined')
            _LogStep(
              done: true,
              isWarning: true,
              title: 'Refund Request Reviewed',
              subtitle: formatShortDate(refundReq?.acceptedAt),
              inkPrimary: inkPrimary,
              inkSecondary: inkSecondary,
            ),
          if (isRefunded || status == 'refunded')
            _LogStep(
              done: true,
              isWarning: true,
              title: 'Refund Completed • Pro Revoked',
              subtitle: formatShortDate(
                refundReq?.refundedAt ?? entitlement.expiresAt,
              ),
              inkPrimary: inkPrimary,
              inkSecondary: inkSecondary,
              isLast: true,
            ),
          if (adminMsg.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.vaultIndigo.withOpacity(0.10),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Reply from Slide Notes Support',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.vaultIndigo,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    adminMsg,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: inkPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LogStep extends StatelessWidget {
  final bool done;
  final bool isWarning;
  final String title;
  final String subtitle;
  final Color inkPrimary;
  final Color inkSecondary;
  final bool isLast;

  const _LogStep({
    required this.done,
    required this.title,
    required this.subtitle,
    required this.inkPrimary,
    required this.inkSecondary,
    this.isWarning = false,
    this.isLast = false,
  });

  @override
  Widget build(BuildContext context) {
    final dotColor = isWarning ? AppColors.unimpCoral : AppColors.impGreen;
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 8),
      child: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: done ? dotColor : inkSecondary,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: inkPrimary,
              ),
            ),
          ),
          Text(
            subtitle,
            style: TextStyle(fontSize: 11, color: inkSecondary),
          ),
        ],
      ),
    );
  }
}

class _InvoiceRow extends StatelessWidget {
  final String label;
  final String value;
  final Color inkPrimary;
  final Color inkSecondary;
  final bool highlightValue;
  final bool isLast;

  const _InvoiceRow({
    required this.label,
    required this.value,
    required this.inkPrimary,
    required this.inkSecondary,
    this.highlightValue = false,
    this.isLast = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 122,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                color: inkSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: highlightValue ? AppColors.impGreen : inkPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
