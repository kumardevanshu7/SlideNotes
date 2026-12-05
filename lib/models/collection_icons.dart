import 'package:flutter/material.dart';

class CollectionIconPreset {
  final String id;
  final String label;
  final IconData icon;

  const CollectionIconPreset({
    required this.id,
    required this.label,
    required this.icon,
  });
}

/// 20 reliable vector icons for Collections (no inconsistent OS emojis).
class CollectionIcons {
  CollectionIcons._();

  static const List<CollectionIconPreset> all = [
    CollectionIconPreset(
      id: 'ic_bulb',
      label: 'Ideas',
      icon: Icons.lightbulb_outline_rounded,
    ),
    CollectionIconPreset(
      id: 'ic_movie',
      label: 'Reels',
      icon: Icons.movie_creation_outlined,
    ),
    CollectionIconPreset(
      id: 'ic_bolt',
      label: 'Sprint',
      icon: Icons.bolt_rounded,
    ),
    CollectionIconPreset(
      id: 'ic_leaf',
      label: 'Personal',
      icon: Icons.eco_outlined,
    ),
    CollectionIconPreset(
      id: 'ic_rocket',
      label: 'Launch',
      icon: Icons.rocket_launch_outlined,
    ),
    CollectionIconPreset(
      id: 'ic_book',
      label: 'Study',
      icon: Icons.menu_book_rounded,
    ),
    CollectionIconPreset(
      id: 'ic_work',
      label: 'Work',
      icon: Icons.work_outline_rounded,
    ),
    CollectionIconPreset(
      id: 'ic_pin',
      label: 'Pinned',
      icon: Icons.push_pin_outlined,
    ),
    CollectionIconPreset(
      id: 'ic_check',
      label: 'Tasks',
      icon: Icons.fact_check_outlined,
    ),
    CollectionIconPreset(
      id: 'ic_star',
      label: 'Goals',
      icon: Icons.star_outline_rounded,
    ),
    CollectionIconPreset(
      id: 'ic_code',
      label: 'Dev',
      icon: Icons.code_rounded,
    ),
    CollectionIconPreset(
      id: 'ic_heart',
      label: 'Wellness',
      icon: Icons.favorite_border_rounded,
    ),
    CollectionIconPreset(
      id: 'ic_palette',
      label: 'Design',
      icon: Icons.palette_outlined,
    ),
    CollectionIconPreset(
      id: 'ic_travel',
      label: 'Travel',
      icon: Icons.flight_takeoff_rounded,
    ),
    CollectionIconPreset(
      id: 'ic_music',
      label: 'Audio',
      icon: Icons.headphones_rounded,
    ),
    CollectionIconPreset(
      id: 'ic_cart',
      label: 'Shopping',
      icon: Icons.shopping_bag_outlined,
    ),
    CollectionIconPreset(
      id: 'ic_wallet',
      label: 'Finance',
      icon: Icons.account_balance_wallet_outlined,
    ),
    CollectionIconPreset(
      id: 'ic_fitness',
      label: 'Fitness',
      icon: Icons.fitness_center_rounded,
    ),
    CollectionIconPreset(
      id: 'ic_camera',
      label: 'Shots',
      icon: Icons.photo_camera_outlined,
    ),
    CollectionIconPreset(
      id: 'ic_bookmark',
      label: 'Saved',
      icon: Icons.bookmark_border_rounded,
    ),
  ];

  static const Map<String, String> _legacyEmojiMap = {
    '💡': 'ic_bulb',
    '🎬': 'ic_movie',
    '⚡': 'ic_bolt',
    '🌿': 'ic_leaf',
    '🚀': 'ic_rocket',
    '📚': 'ic_book',
    '💼': 'ic_work',
    '📌': 'ic_pin',
    '🗂️': 'ic_bookmark',
    '📝': 'ic_check',
  };

  static IconData resolve(String storedIdOrEmoji) {
    final clean = storedIdOrEmoji.trim();
    final mappedId = _legacyEmojiMap[clean] ?? clean;
    for (final item in all) {
      if (item.id == mappedId) return item.icon;
    }
    return Icons.folder_outlined;
  }

  static String normalizeId(String storedIdOrEmoji) {
    final clean = storedIdOrEmoji.trim();
    final mapped = _legacyEmojiMap[clean] ?? clean;
    if (all.any((item) => item.id == mapped)) return mapped;
    return all.first.id;
  }
}
