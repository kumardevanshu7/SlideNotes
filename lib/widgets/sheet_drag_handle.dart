import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Full-width non-scrolling top grab pill so [showModalBottomSheet] slides down
/// smoothly when the user drags vertically from the top handle area.
class SheetDragHandle extends StatelessWidget {
  final EdgeInsetsGeometry padding;

  const SheetDragHandle({
    super.key,
    this.padding = const EdgeInsets.only(top: 12, bottom: 12),
  });

  @override
  Widget build(BuildContext context) {
    final borderSubtle = AppColors.borderSubtleOf(context);
    return Container(
      width: double.infinity,
      color: Colors.transparent,
      padding: padding,
      alignment: Alignment.center,
      child: Container(
        width: 44,
        height: 4.5,
        decoration: BoxDecoration(
          color: borderSubtle,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }
}
