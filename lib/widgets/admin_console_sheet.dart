import 'package:flutter/material.dart';
import '../services/auth_sync_service.dart';
import '../theme/app_theme.dart';
import 'pro_invoice_sheet.dart';
import 'skeleton_loaders.dart';

/// Admin-only console showing signed-in users and all Pro payments.
Future<void> showAdminConsoleSheet({
  required BuildContext context,
  required AuthSyncService authSync,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _AdminConsoleSheet(authSync: authSync),
  );
}

class _AdminConsoleSheet extends StatefulWidget {
  final AuthSyncService authSync;

  const _AdminConsoleSheet({required this.authSync});

  @override
  State<_AdminConsoleSheet> createState() => _AdminConsoleSheetState();
}

class _AdminConsoleSheetState extends State<_AdminConsoleSheet> {
  int _tabIndex = 0; // 0 = Payments, 1 = Refunds, 2 = Users
  bool _loading = true;
  final Set<String> _busyRefundOrderIds = <String>{};
  String? _error;
  AdminDashboardSnapshot? _snapshot;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.authSync.fetchAdminDashboard();
      if (!mounted) return;
      setState(() {
        _snapshot = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _acceptRefund(RefundRequestRecord req) async {
    if (_busyRefundOrderIds.contains(req.orderId)) return;
    setState(() => _busyRefundOrderIds.add(req.orderId));
    try {
      await widget.authSync.adminAcceptRefundRequest(
        orderId: req.orderId,
        adminMessage:
            'Request accepted — please allow up to 24 hours while we process your refund.',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Sent 24h acceptance update to user!'),
          ),
        );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Failed: $e')));
    } finally {
      if (mounted) setState(() => _busyRefundOrderIds.remove(req.orderId));
    }
  }

  Future<void> _completeRefund(RefundRequestRecord req) async {
    if (_busyRefundOrderIds.contains(req.orderId)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Mark Order as Refunded?'),
        content: Text(
          'This will revoke Pro access for ${req.email} (Order ${req.orderId}, ₹${req.amountInr}). Proceed?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.unimpCoral,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Mark Refunded'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busyRefundOrderIds.add(req.orderId));
    try {
      await widget.authSync.adminCompleteRefundRequest(
        req: req,
        adminMessage:
            'Refund completed! ₹${req.amountInr} has been sent back to your UPI account and your Pro pass is closed.',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Pro revoked & refund success sent to user!'),
          ),
        );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Failed: $e')));
    } finally {
      if (mounted) setState(() => _busyRefundOrderIds.remove(req.orderId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    final snap = _snapshot;
    final usersCount = snap?.users.length ?? 0;
    final paymentsCount = snap?.payments.length ?? 0;
    final refundsCount = snap?.refundRequests.length ?? 0;
    final totalRevenue = snap?.totalRevenueInr ?? 0;

    return Container(
      key: const Key('admin_console_sheet'),
      height: MediaQuery.of(context).size.height * 0.85,
      decoration: BoxDecoration(
        color: canvasBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      ),
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
      child: Column(
        children: [
          Container(
            width: 42,
            height: 4,
            decoration: BoxDecoration(
              color: borderSubtle,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.vaultIndigo.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.admin_panel_settings_rounded,
                  color: AppColors.vaultIndigo,
                  size: 22,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Admin Console',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: inkPrimary,
                      ),
                    ),
                    Text(
                      'Signed-in users & Pro payments',
                      style: TextStyle(fontSize: 12, color: inkSecondary),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: _loading ? null : _load,
                tooltip: 'Refresh',
                icon: const Icon(Icons.refresh_rounded),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _StatCard(
                  label: 'Revenue',
                  value: '₹$totalRevenue',
                  color: AppColors.impGreen,
                  bg: softBg,
                  border: borderSubtle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _StatCard(
                  label: 'Pro Paid',
                  value: '$paymentsCount',
                  color: AppColors.vaultIndigo,
                  bg: softBg,
                  border: borderSubtle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _StatCard(
                  label: 'Users',
                  value: '$usersCount',
                  color: inkPrimary,
                  bg: softBg,
                  border: borderSubtle,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: softBg,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _TabPill(
                    key: const Key('admin_tab_payments'),
                    label: 'Payments ($paymentsCount)',
                    selected: _tabIndex == 0,
                    onTap: () => setState(() => _tabIndex = 0),
                  ),
                ),
                Expanded(
                  child: _TabPill(
                    key: const Key('admin_tab_refunds'),
                    label: 'Refunds ($refundsCount)',
                    selected: _tabIndex == 1,
                    onTap: () => setState(() => _tabIndex = 1),
                  ),
                ),
                Expanded(
                  child: _TabPill(
                    key: const Key('admin_tab_users'),
                    label: 'Users ($usersCount)',
                    selected: _tabIndex == 2,
                    onTap: () => setState(() => _tabIndex = 2),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _loading
                ? const CardListSkeleton(rows: 4)
                : _error != null
                    ? Center(
                        child: Text(
                          'Could not load admin data: $_error',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppColors.unimpCoral),
                        ),
                      )
                    : _tabIndex == 0
                        ? _buildPaymentsList(
                            snap?.payments ?? const [],
                            softBg,
                            borderSubtle,
                            inkPrimary,
                            inkSecondary,
                          )
                        : _tabIndex == 1
                            ? _buildRefundsList(
                                snap?.refundRequests ?? const [],
                                softBg,
                                borderSubtle,
                                inkPrimary,
                                inkSecondary,
                              )
                            : _buildUsersList(
                                snap?.users ?? const [],
                                softBg,
                                borderSubtle,
                                inkPrimary,
                                inkSecondary,
                              ),
          ),
        ],
      ),
    );
  }

  Widget _buildRefundsList(
    List<RefundRequestRecord> requests,
    Color softBg,
    Color borderSubtle,
    Color inkPrimary,
    Color inkSecondary,
  ) {
    if (requests.isEmpty) {
      return Center(
        child: Text(
          'No refund requests yet.',
          style: TextStyle(color: inkSecondary),
        ),
      );
    }
    return ListView.separated(
      itemCount: requests.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, idx) {
        final r = requests[idx];
        final isBusy = _busyRefundOrderIds.contains(r.orderId);
        final isRequested = r.status == 'requested';
        final isAccepted = r.status == 'accepted';
        final isDone = r.status == 'refunded';
        final badgeColor = isDone
            ? AppColors.unimpCoral
            : isAccepted
                ? const Color(0xFFD97706)
                : AppColors.vaultIndigo;

        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: softBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      r.email,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: inkPrimary,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      r.status.toUpperCase(),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: badgeColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${r.productTitle} • ₹${r.amountInr} • ${formatShortDate(r.requestedAt)}',
                style: TextStyle(fontSize: 12, color: inkSecondary),
              ),
              if (r.reason.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  'Reason: ${r.reason}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: inkPrimary,
                  ),
                ),
              ],
              if (!isDone) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    if (isRequested) ...[
                      Expanded(
                        child: OutlinedButton(
                          key: const Key('admin_accept_refund_btn'),
                          onPressed: isBusy ? null : () => _acceptRefund(r),
                          child: const Text(
                            'Accept (Wait 24h)',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: FilledButton(
                        key: const Key('admin_complete_refund_btn'),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.unimpCoral,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: isBusy ? null : () => _completeRefund(r),
                        child: Text(
                          isBusy ? 'Updating...' : 'Mark Refunded',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildPaymentsList(
    List<AdminPaymentRecord> payments,
    Color softBg,
    Color borderSubtle,
    Color inkPrimary,
    Color inkSecondary,
  ) {
    if (payments.isEmpty) {
      return Center(
        child: Text(
          'No Pro payments recorded yet.',
          style: TextStyle(color: inkSecondary),
        ),
      );
    }
    return ListView.separated(
      itemCount: payments.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, idx) {
        final p = payments[idx];
        final isRefunded = p.status.toUpperCase() == 'REFUNDED';
        final pillColor =
            isRefunded ? AppColors.unimpCoral : const Color(0xFF16A34A);
        return Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: softBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderSubtle),
          ),
          child: Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: pillColor.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  children: [
                    Text(
                      '₹${p.amountInr}',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: pillColor,
                        decoration:
                            isRefunded ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    if (isRefunded)
                      Text(
                        'REFUND',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                          color: pillColor,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.email,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${p.productTitle} • Paid ${formatShortDate(p.paidAt)}',
                      style: TextStyle(fontSize: 11.5, color: inkSecondary),
                    ),
                    Text(
                      isRefunded
                          ? 'Refunded • ${p.orderId}'
                          : 'Expires ${formatShortDate(p.expiresAt)} • ${p.orderId}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: inkSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildUsersList(
    List<AdminUserRecord> users,
    Color softBg,
    Color borderSubtle,
    Color inkPrimary,
    Color inkSecondary,
  ) {
    if (users.isEmpty) {
      return Center(
        child: Text(
          'No signed-in users yet.',
          style: TextStyle(color: inkSecondary),
        ),
      );
    }
    return ListView.separated(
      itemCount: users.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, idx) {
        final u = users[idx];
        final initials = u.displayName.trim().isNotEmpty
            ? u.displayName.trim()[0].toUpperCase()
            : 'U';
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: softBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderSubtle),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: AppColors.vaultIndigo.withOpacity(0.16),
                child: Text(
                  initials,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: AppColors.vaultIndigo,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      u.username.isNotEmpty
                          ? '${u.displayName} (@${u.username})'
                          : u.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: inkPrimary,
                      ),
                    ),
                    Text(
                      u.email,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: inkSecondary),
                    ),
                    if (u.profession.isNotEmpty || u.updatedAt != null)
                      Text(
                        [
                          if (u.profession.isNotEmpty) u.profession,
                          if (u.updatedAt != null)
                            'Active ${formatShortDate(u.updatedAt)}',
                        ].join(' • '),
                        style: TextStyle(fontSize: 11, color: inkSecondary),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final Color bg;
  final Color border;

  const _StatCard({
    required this.label,
    required this.value,
    required this.color,
    required this.bg,
    required this.border,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppColors.inkSecondaryOf(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TabPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: selected ? canvasBg : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: selected ? inkPrimary : inkSecondary,
          ),
        ),
      ),
    );
  }
}
