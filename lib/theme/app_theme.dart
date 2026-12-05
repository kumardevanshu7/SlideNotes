import 'package:flutter/material.dart';

class StickyPalette {
  final String id;
  final String name;
  final Color background;
  final Color foldColor;
  final Color stackBack;
  final Color textColor;
  final Color mutedColor;

  const StickyPalette({
    required this.id,
    required this.name,
    required this.background,
    required this.foldColor,
    required this.stackBack,
    required this.textColor,
    required this.mutedColor,
  });
}

class AppColors {
  AppColors._();

  // Light surfaces
  static const Color lightCanvas = Color(0xFFFFFFFF);
  static const Color lightSurfaceSoft = Color(0xFFF3F3F6);
  static const Color lightSurfaceCard = Color(0xFFF7F7FA);
  static const Color lightInkPrimary = Color(0xFF141417);
  static const Color lightInkSecondary = Color(0xFF555660);
  static const Color lightInkMuted = Color(0xFF9496A1);
  static const Color lightBorderSubtle = Color(0xFFE8E8EE);

  // Dark surfaces (Obsidian studio aesthetic)
  static const Color darkCanvas = Color(0xFF0C0D11);
  static const Color darkSurfaceSoft = Color(0xFF181922);
  static const Color darkSurfaceCard = Color(0xFF14151C);
  static const Color darkInkPrimary = Color(0xFFF4F5F8);
  static const Color darkInkSecondary = Color(0xFFA7A9B7);
  static const Color darkInkMuted = Color(0xFF6B6D7C);
  static const Color darkBorderSubtle = Color(0xFF262836);

  // Shared semantic accents
  static const Color impGreen = Color(0xFF22C55E);
  static const Color impGold = Color(0xFFFACC15);
  static const Color unimpCoral = Color(0xFFEF4444);
  static const Color vaultIndigo = Color(0xFF7C5CFF);

  // Backward-compatible static aliases for light contexts
  static const Color canvas = lightCanvas;
  static const Color surfaceSoft = lightSurfaceSoft;
  static const Color surfaceCard = lightSurfaceCard;
  static const Color inkPrimary = lightInkPrimary;
  static const Color inkSecondary = lightInkSecondary;
  static const Color inkMuted = lightInkMuted;
  static const Color borderSubtle = lightBorderSubtle;

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color canvasOf(BuildContext context) =>
      isDark(context) ? darkCanvas : lightCanvas;

  static Color surfaceSoftOf(BuildContext context) =>
      isDark(context) ? darkSurfaceSoft : lightSurfaceSoft;

  static Color surfaceCardOf(BuildContext context) =>
      isDark(context) ? darkSurfaceCard : lightSurfaceCard;

  static Color inkPrimaryOf(BuildContext context) =>
      isDark(context) ? darkInkPrimary : lightInkPrimary;

  static Color inkSecondaryOf(BuildContext context) =>
      isDark(context) ? darkInkSecondary : lightInkSecondary;

  static Color inkMutedOf(BuildContext context) =>
      isDark(context) ? darkInkMuted : lightInkMuted;

  static Color borderSubtleOf(BuildContext context) =>
      isDark(context) ? darkBorderSubtle : lightBorderSubtle;

  static const List<StickyPalette> lightPalettes = [
    StickyPalette(
      id: 'cloud',
      name: 'Cloud',
      background: Color(0xFFF3F4F6),
      foldColor: Color(0xFF9DA2AE),
      stackBack: Color(0xFFE7E8EC),
      textColor: Color(0xFF17171B),
      mutedColor: Color(0xFF5D5E68),
    ),
    StickyPalette(
      id: 'pink',
      name: 'Orchid',
      background: Color(0xFFFBC8FA),
      foldColor: Color(0xFFD511A1),
      stackBack: Color(0xFFF4B6F3),
      textColor: Color(0xFF17171B),
      mutedColor: Color(0xFF524054),
    ),
    StickyPalette(
      id: 'violet',
      name: 'Lavender',
      background: Color(0xFFD7CEFF),
      foldColor: Color(0xFF6233FF),
      stackBack: Color(0xFFC8BCFB),
      textColor: Color(0xFF17171B),
      mutedColor: Color(0xFF474263),
    ),
    StickyPalette(
      id: 'butter',
      name: 'Butter',
      background: Color(0xFFFFF3C2),
      foldColor: Color(0xFFF5B700),
      stackBack: Color(0xFFF8E8AC),
      textColor: Color(0xFF17171B),
      mutedColor: Color(0xFF5C543A),
    ),
    StickyPalette(
      id: 'mint',
      name: 'Mint',
      background: Color(0xFFD9F7E4),
      foldColor: Color(0xFF16B257),
      stackBack: Color(0xFFC5ECD3),
      textColor: Color(0xFF17171B),
      mutedColor: Color(0xFF395744),
    ),
    StickyPalette(
      id: 'sky',
      name: 'Sky',
      background: Color(0xFFD6EEFF),
      foldColor: Color(0xFF1484E6),
      stackBack: Color(0xFFC2E2FA),
      textColor: Color(0xFF17171B),
      mutedColor: Color(0xFF395064),
    ),
    StickyPalette(
      id: 'peach',
      name: 'Peach',
      background: Color(0xFFFFE1C6),
      foldColor: Color(0xFFEA580C),
      stackBack: Color(0xFFFAD1AD),
      textColor: Color(0xFF17171B),
      mutedColor: Color(0xFF63442F),
    ),
    StickyPalette(
      id: 'coral',
      name: 'Coral',
      background: Color(0xFFFFD8DE),
      foldColor: Color(0xFFE11D48),
      stackBack: Color(0xFFFAC3CB),
      textColor: Color(0xFF17171B),
      mutedColor: Color(0xFF643B43),
    ),
    StickyPalette(
      id: 'teal',
      name: 'Teal',
      background: Color(0xFFCCF5F1),
      foldColor: Color(0xFF0D9488),
      stackBack: Color(0xFFB7EAE5),
      textColor: Color(0xFF17171B),
      mutedColor: Color(0xFF2D5954),
    ),
    StickyPalette(
      id: 'indigo',
      name: 'Indigo',
      background: Color(0xFFDBE2FF),
      foldColor: Color(0xFF4F46E5),
      stackBack: Color(0xFFC8D2FA),
      textColor: Color(0xFF17171B),
      mutedColor: Color(0xFF3A4166),
    ),
  ];

  static const List<StickyPalette> darkPalettes = [
    StickyPalette(
      id: 'cloud',
      name: 'Cloud',
      background: Color(0xFF1D1F28),
      foldColor: Color(0xFF6B7285),
      stackBack: Color(0xFF161820),
      textColor: Color(0xFFF3F4F8),
      mutedColor: Color(0xFFA7AAB8),
    ),
    StickyPalette(
      id: 'pink',
      name: 'Orchid',
      background: Color(0xFF2B192E),
      foldColor: Color(0xFFE93BC0),
      stackBack: Color(0xFF221324),
      textColor: Color(0xFFFCF2FD),
      mutedColor: Color(0xFFD3AFDA),
    ),
    StickyPalette(
      id: 'violet',
      name: 'Lavender',
      background: Color(0xFF1F1C34),
      foldColor: Color(0xFF815AFF),
      stackBack: Color(0xFF181629),
      textColor: Color(0xFFF4F2FF),
      mutedColor: Color(0xFFB9B2E0),
    ),
    StickyPalette(
      id: 'butter',
      name: 'Butter',
      background: Color(0xFF292415),
      foldColor: Color(0xFFF5B700),
      stackBack: Color(0xFF201C10),
      textColor: Color(0xFFFFFAEB),
      mutedColor: Color(0xFFD7C896),
    ),
    StickyPalette(
      id: 'mint',
      name: 'Mint',
      background: Color(0xFF152920),
      foldColor: Color(0xFF22C56A),
      stackBack: Color(0xFF102019),
      textColor: Color(0xFFEDFDF3),
      mutedColor: Color(0xFFA1D3B6),
    ),
    StickyPalette(
      id: 'sky',
      name: 'Sky',
      background: Color(0xFF162433),
      foldColor: Color(0xFF369CFA),
      stackBack: Color(0xFF111C28),
      textColor: Color(0xFFEEF7FF),
      mutedColor: Color(0xFFA6C6E4),
    ),
    StickyPalette(
      id: 'peach',
      name: 'Peach',
      background: Color(0xFF2D1E15),
      foldColor: Color(0xFFFB923C),
      stackBack: Color(0xFF231710),
      textColor: Color(0xFFFFF5ED),
      mutedColor: Color(0xFFDDB79B),
    ),
    StickyPalette(
      id: 'coral',
      name: 'Coral',
      background: Color(0xFF2F181F),
      foldColor: Color(0xFFFB7185),
      stackBack: Color(0xFF251218),
      textColor: Color(0xFFFFF1F4),
      mutedColor: Color(0xFFDDA5B0),
    ),
    StickyPalette(
      id: 'teal',
      name: 'Teal',
      background: Color(0xFF132928),
      foldColor: Color(0xFF2DD4BF),
      stackBack: Color(0xFF0E201F),
      textColor: Color(0xFFECFEFC),
      mutedColor: Color(0xFF9AD4CD),
    ),
    StickyPalette(
      id: 'indigo',
      name: 'Indigo',
      background: Color(0xFF181E35),
      foldColor: Color(0xFF818CF8),
      stackBack: Color(0xFF13172A),
      textColor: Color(0xFFF0F3FF),
      mutedColor: Color(0xFFAEB8E4),
    ),
  ];

  /// Progressive green level-up shades when an IMP note is reinforced (1×, 2×, 3×+).
  static StickyPalette impLevelPalette(BuildContext context, int impLevel) {
    final dark = isDark(context);
    if (impLevel >= 3) {
      return dark
          ? const StickyPalette(
              id: 'imp_l3',
              name: 'IMP Level 3',
              background: Color(0xFF0D442B),
              foldColor: Color(0xFF10B981),
              stackBack: Color(0xFF09321F),
              textColor: Color(0xFFECFDF5),
              mutedColor: Color(0xFFA7F3D0),
            )
          : const StickyPalette(
              id: 'imp_l3',
              name: 'IMP Level 3',
              background: Color(0xFF8CE9B5),
              foldColor: Color(0xFF059669),
              stackBack: Color(0xFF73DC9F),
              textColor: Color(0xFF062E1C),
              mutedColor: Color(0xFF165B3A),
            );
    }
    if (impLevel == 2) {
      return dark
          ? const StickyPalette(
              id: 'imp_l2',
              name: 'IMP Level 2',
              background: Color(0xFF113825),
              foldColor: Color(0xFF22C55E),
              stackBack: Color(0xFF0C2A1C),
              textColor: Color(0xFFECFDF5),
              mutedColor: Color(0xFFA3E6C3),
            )
          : const StickyPalette(
              id: 'imp_l2',
              name: 'IMP Level 2',
              background: Color(0xFFB5F2CC),
              foldColor: Color(0xFF16A34A),
              stackBack: Color(0xFF9EE8BA),
              textColor: Color(0xFF0B321C),
              mutedColor: Color(0xFF25613E),
            );
    }
    return dark
        ? const StickyPalette(
            id: 'imp_l1',
            name: 'IMP Level 1',
            background: Color(0xFF152920),
            foldColor: Color(0xFF34D378),
            stackBack: Color(0xFF102019),
            textColor: Color(0xFFEDFDF3),
            mutedColor: Color(0xFFA1D3B6),
          )
        : const StickyPalette(
            id: 'imp_l1',
            name: 'IMP Level 1',
            background: Color(0xFFD9F7E4),
            foldColor: Color(0xFF22C55E),
            stackBack: Color(0xFFC5ECD3),
            textColor: Color(0xFF143420),
            mutedColor: Color(0xFF355C45),
          );
  }

  static List<StickyPalette> palettesFor(BuildContext context) =>
      isDark(context) ? darkPalettes : lightPalettes;

  static List<StickyPalette> get palettes => lightPalettes;

  static StickyPalette paletteById(String id, {bool dark = false}) {
    final list = dark ? darkPalettes : lightPalettes;
    for (final p in list) {
      if (p.id == id) return p;
    }
    return list.first;
  }

  static StickyPalette paletteOf(BuildContext context, String id) =>
      paletteById(id, dark: isDark(context));
}

class AppTheme {
  AppTheme._();

  static ThemeData get lightTheme {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: AppColors.lightCanvas,
      colorScheme: const ColorScheme.light(
        primary: AppColors.lightInkPrimary,
        secondary: AppColors.vaultIndigo,
        surface: AppColors.lightCanvas,
        background: AppColors.lightCanvas,
        onPrimary: Colors.white,
        onSurface: AppColors.lightInkPrimary,
      ),
      fontFamily: 'Roboto',
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.lightCanvas,
        foregroundColor: AppColors.lightInkPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      splashFactory: InkRipple.splashFactory,
    );
  }

  static ThemeData get darkTheme {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: AppColors.darkCanvas,
      colorScheme: const ColorScheme.dark(
        primary: AppColors.darkInkPrimary,
        secondary: AppColors.vaultIndigo,
        surface: AppColors.darkSurfaceCard,
        background: AppColors.darkCanvas,
        onPrimary: Color(0xFF111216),
        onSurface: AppColors.darkInkPrimary,
      ),
      fontFamily: 'Roboto',
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.darkCanvas,
        foregroundColor: AppColors.darkInkPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      splashFactory: InkRipple.splashFactory,
    );
  }
}
