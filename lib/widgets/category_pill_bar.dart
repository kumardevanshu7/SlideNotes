import 'package:flutter/material.dart';
import '../models/note_models.dart';
import '../theme/app_theme.dart';

class CategoryPillItem {
  final HomeCategoryTab tab;
  final String label;
  final IconData icon;
  final IconData activeIcon;
  final int? badgeCount;

  const CategoryPillItem({
    required this.tab,
    required this.label,
    required this.icon,
    required this.activeIcon,
    this.badgeCount,
  });
}

class CategoryPillBar extends StatelessWidget {
  final HomeCategoryTab selectedTab;
  final ValueChanged<HomeCategoryTab> onSelect;
  final int allCount;
  final int impCount;
  final int collectionsCount;
  final int vaultCount;
  final bool isVaultUnlocked;

  const CategoryPillBar({
    super.key,
    required this.selectedTab,
    required this.onSelect,
    required this.allCount,
    required this.impCount,
    required this.collectionsCount,
    required this.vaultCount,
    required this.isVaultUnlocked,
  });

  @override
  Widget build(BuildContext context) {
    final items = [
      CategoryPillItem(
        tab: HomeCategoryTab.allNotes,
        label: 'All Notes',
        icon: Icons.sticky_note_2_outlined,
        activeIcon: Icons.sticky_note_2_rounded,
        badgeCount: allCount,
      ),
      CategoryPillItem(
        tab: HomeCategoryTab.impNotes,
        label: 'IMP Notes',
        icon: Icons.star_outline_rounded,
        activeIcon: Icons.star_rounded,
        badgeCount: impCount,
      ),
      CategoryPillItem(
        tab: HomeCategoryTab.collections,
        label: 'Collections',
        icon: Icons.folder_outlined,
        activeIcon: Icons.folder_rounded,
        badgeCount: collectionsCount,
      ),
      CategoryPillItem(
        tab: HomeCategoryTab.vault,
        label: 'Vault',
        icon: isVaultUnlocked
            ? Icons.lock_open_rounded
            : Icons.lock_outline_rounded,
        activeIcon: isVaultUnlocked
            ? Icons.lock_open_rounded
            : Icons.lock_rounded,
        badgeCount: vaultCount,
      ),
    ];

    return Row(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(
            child: _CategoryTile(
              item: items[i],
              isSelected: items[i].tab == selectedTab,
              onTap: () => onSelect(items[i].tab),
            ),
          ),
        ],
      ],
    );
  }
}

class _CategoryTile extends StatelessWidget {
  final CategoryPillItem item;
  final bool isSelected;
  final VoidCallback onTap;

  const _CategoryTile({
    required this.item,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final canvasBg = AppColors.canvasOf(context);
    final softBg = AppColors.surfaceSoftOf(context);
    final inkPrimary = AppColors.inkPrimaryOf(context);
    final inkSecondary = AppColors.inkSecondaryOf(context);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            height: 48,
            decoration: BoxDecoration(
              color: isSelected ? canvasBg : softBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isSelected ? inkPrimary : Colors.transparent,
                width: 1.8,
              ),
              boxShadow: isSelected
                  ? [
                      BoxShadow(
                        color: Colors.black.withOpacity(
                          AppColors.isDark(context) ? 0.35 : 0.05,
                        ),
                        blurRadius: 8,
                        offset: const Offset(0, 3),
                      ),
                    ]
                  : null,
            ),
            child: Stack(
              children: [
                Center(
                  child: Icon(
                    isSelected ? item.activeIcon : item.icon,
                    size: 22,
                    color: isSelected ? inkPrimary : inkSecondary,
                  ),
                ),
                if ((item.badgeCount ?? 0) > 0)
                  Positioned(
                    top: 6,
                    right: 7,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4.5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? inkPrimary
                            : inkPrimary.withOpacity(0.10),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${item.badgeCount}',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: isSelected ? canvasBg : inkSecondary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              letterSpacing: -0.1,
              color: isSelected ? inkPrimary : inkSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
