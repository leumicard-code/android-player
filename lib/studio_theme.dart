import 'package:flutter/material.dart';

enum StudioThemeMode {
  cyberpunkNeon,
  frostLight,
  darkElegance,
  warmVintage,
  matrixEmerald,
  tokyoNight,
}

enum VisualizerMode {
  neonBars,
  spectrogram,
  ribbonWave,
}

extension VisualizerModeExt on VisualizerMode {
  String get label {
    switch (this) {
      case VisualizerMode.neonBars:
        return 'Neon Bars + Bloom';
      case VisualizerMode.spectrogram:
        return 'Waterfall Spectrogram';
      case VisualizerMode.ribbonWave:
        return '3D Ribbon Wave';
    }
  }

  VisualizerMode get next {
    switch (this) {
      case VisualizerMode.neonBars:
        return VisualizerMode.spectrogram;
      case VisualizerMode.spectrogram:
        return VisualizerMode.ribbonWave;
      case VisualizerMode.ribbonWave:
        return VisualizerMode.neonBars;
    }
  }
}

class StudioTheme {
  final StudioThemeMode mode;
  final String name;
  final bool isDark;
  final Color panelBg;
  final Color cardBg;
  final Color btnBg;
  final Color border;
  final Color accent;
  final Color accentFg;
  final Color textMain;
  final Color textMuted;
  final Color specLow;
  final Color specHigh;
  final Color specSlot;

  const StudioTheme({
    required this.mode,
    required this.name,
    required this.isDark,
    required this.panelBg,
    required this.cardBg,
    required this.btnBg,
    required this.border,
    required this.accent,
    required this.accentFg,
    required this.textMain,
    required this.textMuted,
    required this.specLow,
    required this.specHigh,
    required this.specSlot,
  });

  Color barColor(int index, int total) {
    final t = (index / (total > 0 ? total : 1)).clamp(0.0, 1.0);
    return Color.lerp(specLow, specHigh, t) ?? accent;
  }

  Color get pillBg => isDark
      ? const Color.fromRGBO(0, 0, 0, 0.30)
      : const Color.fromRGBO(15, 23, 42, 0.06);

  Color get rowSelBg => accent.withValues(alpha: isDark ? 0.24 : 0.16);
  Color get rowSelBorder => accent.withValues(alpha: 0.55);

  static StudioTheme get(StudioThemeMode mode) {
    switch (mode) {
      case StudioThemeMode.frostLight:
        return const StudioTheme(
          mode: StudioThemeMode.frostLight,
          name: 'Frost Light',
          isDark: false,
          panelBg: Color.fromRGBO(242, 245, 250, 1),
          cardBg: Color.fromRGBO(255, 255, 255, 1),
          btnBg: Color.fromRGBO(231, 237, 246, 1),
          border: Color.fromRGBO(205, 214, 228, 1),
          accent: Color.fromRGBO(37, 99, 235, 1),
          accentFg: Color.fromRGBO(255, 255, 255, 1),
          textMain: Color.fromRGBO(15, 23, 42, 1),
          textMuted: Color.fromRGBO(94, 108, 132, 1),
          specLow: Color.fromRGBO(37, 99, 235, 1),
          specHigh: Color.fromRGBO(6, 182, 212, 1),
          specSlot: Color.fromRGBO(229, 236, 247, 1),
        );
      case StudioThemeMode.darkElegance:
        return const StudioTheme(
          mode: StudioThemeMode.darkElegance,
          name: 'Dark Elegance',
          isDark: true,
          panelBg: Color.fromRGBO(18, 22, 31, 1),
          cardBg: Color.fromRGBO(26, 32, 46, 1),
          btnBg: Color.fromRGBO(36, 44, 62, 1),
          border: Color.fromRGBO(56, 68, 94, 1),
          accent: Color.fromRGBO(56, 189, 248, 1),
          accentFg: Color.fromRGBO(12, 18, 30, 1),
          textMain: Color.fromRGBO(241, 245, 249, 1),
          textMuted: Color.fromRGBO(148, 163, 184, 1),
          specLow: Color.fromRGBO(59, 130, 246, 1),
          specHigh: Color.fromRGBO(56, 189, 248, 1),
          specSlot: Color.fromRGBO(36, 44, 62, 1),
        );
      case StudioThemeMode.cyberpunkNeon:
        return const StudioTheme(
          mode: StudioThemeMode.cyberpunkNeon,
          name: 'Cyberpunk Neon',
          isDark: true,
          panelBg: Color.fromRGBO(13, 11, 26, 1),
          cardBg: Color.fromRGBO(22, 18, 43, 1),
          btnBg: Color.fromRGBO(35, 27, 66, 1),
          border: Color.fromRGBO(72, 49, 128, 1),
          accent: Color.fromRGBO(0, 229, 255, 1),
          accentFg: Color.fromRGBO(12, 10, 24, 1),
          textMain: Color.fromRGBO(244, 240, 255, 1),
          textMuted: Color.fromRGBO(169, 146, 214, 1),
          specLow: Color.fromRGBO(0, 229, 255, 1),
          specHigh: Color.fromRGBO(217, 70, 239, 1),
          specSlot: Color.fromRGBO(33, 25, 64, 1),
        );
      case StudioThemeMode.warmVintage:
        return const StudioTheme(
          mode: StudioThemeMode.warmVintage,
          name: 'Warm Vintage',
          isDark: true,
          panelBg: Color.fromRGBO(28, 22, 18, 1),
          cardBg: Color.fromRGBO(39, 31, 25, 1),
          btnBg: Color.fromRGBO(56, 44, 36, 1),
          border: Color.fromRGBO(86, 68, 55, 1),
          accent: Color.fromRGBO(245, 158, 11, 1),
          accentFg: Color.fromRGBO(24, 17, 11, 1),
          textMain: Color.fromRGBO(247, 238, 226, 1),
          textMuted: Color.fromRGBO(186, 164, 144, 1),
          specLow: Color.fromRGBO(217, 119, 6, 1),
          specHigh: Color.fromRGBO(251, 191, 36, 1),
          specSlot: Color.fromRGBO(52, 41, 33, 1),
        );
      case StudioThemeMode.matrixEmerald:
        return const StudioTheme(
          mode: StudioThemeMode.matrixEmerald,
          name: 'Matrix Emerald',
          isDark: true,
          panelBg: Color.fromRGBO(10, 20, 15, 1),
          cardBg: Color.fromRGBO(16, 30, 23, 1),
          btnBg: Color.fromRGBO(24, 46, 35, 1),
          border: Color.fromRGBO(40, 78, 58, 1),
          accent: Color.fromRGBO(16, 185, 129, 1),
          accentFg: Color.fromRGBO(8, 20, 14, 1),
          textMain: Color.fromRGBO(230, 248, 238, 1),
          textMuted: Color.fromRGBO(132, 178, 154, 1),
          specLow: Color.fromRGBO(16, 185, 129, 1),
          specHigh: Color.fromRGBO(163, 230, 53, 1),
          specSlot: Color.fromRGBO(24, 44, 34, 1),
        );
      case StudioThemeMode.tokyoNight:
        return const StudioTheme(
          mode: StudioThemeMode.tokyoNight,
          name: 'Tokyo Night',
          isDark: true,
          panelBg: Color.fromRGBO(26, 27, 38, 1),
          cardBg: Color.fromRGBO(36, 40, 59, 1),
          btnBg: Color.fromRGBO(52, 59, 88, 1),
          border: Color.fromRGBO(65, 72, 104, 1),
          accent: Color.fromRGBO(122, 162, 247, 1),
          accentFg: Color.fromRGBO(22, 22, 30, 1),
          textMain: Color.fromRGBO(192, 202, 245, 1),
          textMuted: Color.fromRGBO(169, 177, 214, 1),
          specLow: Color.fromRGBO(122, 162, 247, 1),
          specHigh: Color.fromRGBO(187, 154, 247, 1),
          specSlot: Color.fromRGBO(44, 49, 74, 1),
        );
    }
  }
}

const List<int> kEqFrequencies = [
  29, 59, 119, 237, 474, 947, 1889, 3770, 7523, 15011,
];

class EqPreset {
  final String name;
  final List<double> gains;

  const EqPreset(this.name, this.gains);
}

const List<EqPreset> kStudioPresets = [
  EqPreset('Flat', [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
  EqPreset('Warm Vintage', [2.0, 2.5, 1.5, 0.5, 0.0, 0.0, 0.0, -0.5, -1.0, -1.5]),
  EqPreset('Modern Clean', [1.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 1.5, 1.0]),
  EqPreset('Bass Boosted', [6.8, 5.2, 2.8, 1.5, 0.5, 0.0, 0.0, 0.0, 0.0, 0.0]),
  EqPreset('Vocal Enhance', [0.0, 0.0, 0.0, -1.0, 1.0, 2.5, 2.0, 1.5, 0.0, 0.0]),
  EqPreset('Club Master', [7.65, 5.85, 3.15, 2.0, 1.0, 0.0, 0.0, 2.0, 2.5, 0.0]),
];
