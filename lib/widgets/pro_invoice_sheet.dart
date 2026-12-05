import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/auth_sync_service.dart';
import '../theme/app_theme.dart';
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

/// Official Pro Membership Receipt & Expiry modal for paid Slide Notes users.
Future<void> showProInvoiceSheet({
  required BuildContext context,
  required ProEntitlement entitlement,
  String? userName,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _ProInvoiceModal(
      entitlement: entitlement,
      userName: userName,
    ),
  );
}

class _ProInvoiceModal extends StatelessWidget {
  final ProEntitlement entitlement;
  final String? userName;

  const _ProInvoiceModal({
    required this.entitlement,
    this.userName,
  });

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);
    final borderSubtle = AppColors.borderSubtleOf(context);

    final active = entitlement.isActive;
    final daysLeft = entitlement.daysRemaining;
    final orderId = (entitlement.lastOrderId?.isNotEmpty ?? false)
        ? entitlement.lastOrderId!
        : 'SN-PRO-${entitlement.email.hashCode.abs()}';

    return Container(
      key: const Key('pro_invoice_sheet'),
      decoration: BoxDecoration(
        color: canvasBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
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
                children: [
                  const SlideNotesLogoMark(size: 38, isPro: true),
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
                      color: (active ? AppColors.impGreen : AppColors.unimpCoral)
                          .withOpacity(0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      active ? 'PAID • ACTIVE' : 'EXPIRED',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: active
                            ? const Color(0xFF16A34A)
                            : AppColors.unimpCoral,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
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
                                entitlement.planTitle,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: inkPrimary,
                                ),
                              ),
                              if (daysLeft != null) ...[
                                const SizedBox(height: 2),
                                Text(
                                  active
                                      ? '$daysLeft day${daysLeft == 1 ? '' : 's'} remaining'
                                      : 'Plan expired',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: active
                                        ? AppColors.impGreen
                                        : AppColors.unimpCoral,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Text(
                          '₹${entitlement.resolvedAmountInr}',
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w900,
                            color: inkPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Divider(height: 1, color: borderSubtle),
                    const SizedBox(height: 14),
                    if (userName != null && userName!.trim().isNotEmpty)
                      _InvoiceRow(
                        label: 'Account Name',
                        value: userName!.trim(),
                        inkPrimary: inkPrimary,
                        inkSecondary: inkSecondary,
                      ),
                    _InvoiceRow(
                      label: 'Google Email',
                      value: entitlement.email,
                      inkPrimary: inkPrimary,
                      inkSecondary: inkSecondary,
                    ),
                    _InvoiceRow(
                      label: 'Purchased On',
                      value: formatShortDate(entitlement.grantedAt),
                      inkPrimary: inkPrimary,
                      inkSecondary: inkSecondary,
                    ),
                    _InvoiceRow(
                      label: 'Expires On',
                      value: formatShortDate(entitlement.expiresAt),
                      inkPrimary: inkPrimary,
                      inkSecondary: inkSecondary,
                      highlightValue: true,
                    ),
                    _InvoiceRow(
                      label: 'Payment Method',
                      value: entitlement.source.toLowerCase() == 'cashfree'
                          ? 'UPI • Cashfree'
                          : entitlement.source.toUpperCase(),
                      inkPrimary: inkPrimary,
                      inkSecondary: inkSecondary,
                    ),
                    _InvoiceRow(
                      label: 'Receipt / Order ID',
                      value: orderId,
                      inkPrimary: inkPrimary,
                      inkSecondary: inkSecondary,
                      isLast: true,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('copy_invoice_id_btn'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: orderId));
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
