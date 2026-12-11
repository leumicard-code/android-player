import 'package:flutter/material.dart';
import 'player_controller.dart';
import 'studio_theme.dart';

void showEqStudioSheet(BuildContext context, PlayerController ctrl) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => AnimatedBuilder(
      animation: ctrl,
      builder: (context, _) {
        final th = ctrl.theme;
        return Container(
          height: MediaQuery.of(context).size.height * 0.86,
          decoration: BoxDecoration(
            color: th.panelBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            border: Border.all(color: th.border.withValues(alpha: 0.8)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: th.border,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                  child: Row(
                    children: [
                      Icon(Icons.equalizer_rounded, color: th.accent, size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '10-Band EQ & 32-Bit Rust DSP Studio',
                          style: TextStyle(
                            color: th.textMain,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: ctrl.resetPureDsp,
                        child: Text(
                          'Reset Pure',
                          style: TextStyle(
                            color: th.accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: Icon(Icons.close_rounded, color: th.textMuted),
                      ),
                    ],
                  ),
                ),
                // Studio Presets Row
                SizedBox(
                  height: 36,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    scrollDirection: Axis.horizontal,
                    itemCount: kStudioPresets.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, idx) {
                      final preset = kStudioPresets[idx];
                      final isMatch = _matchesPreset(ctrl.eqBands, preset.gains);
                      return InkWell(
                        onTap: () => ctrl.applyPreset(preset),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isMatch ? th.accent : th.btnBg,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isMatch ? th.accent : th.border,
                            ),
                          ),
                          child: Text(
                            preset.name,
                            style: TextStyle(
                              color: isMatch ? th.accentFg : th.textMain,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
                // 10-Band Vertical Graphic Equalizer
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 14),
                    padding: const EdgeInsets.fromLTRB(6, 12, 6, 10),
                    decoration: BoxDecoration(
                      color: th.cardBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: th.border.withValues(alpha: 0.7)),
                    ),
                    child: Row(
                      children: List.generate(10, (i) {
                        final gain = ctrl.eqBands[i];
                        final freq = kEqFrequencies[i];
                        final freqStr = freq >= 1000
                            ? '${(freq / 1000).toStringAsFixed(freq % 1000 == 0 ? 0 : 1)}k'
                            : '$freq';
                        return Expanded(
                          child: Column(
                            children: [
                              Text(
                                '${gain >= 0 ? "+" : ""}${gain.toStringAsFixed(1)}',
                                style: TextStyle(
                                  color: gain.abs() > 0.1 ? th.accent : th.textMuted,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                              Expanded(
                                child: RotatedBox(
                                  quarterTurns: 3,
                                  child: SliderTheme(
                                    data: SliderTheme.of(context).copyWith(
                                      trackHeight: 4,
                                      activeTrackColor: th.accent,
                                      inactiveTrackColor: th.specSlot,
                                      thumbColor: th.accent,
                                      overlayColor: th.accent.withValues(alpha: 0.2),
                                      thumbShape: const RoundSliderThumbShape(
                                        enabledThumbRadius: 7,
                                      ),
                                    ),
                                    child: Slider(
                                      min: -12.0,
                                      max: 12.0,
                                      value: gain,
                                      onChanged: (v) => ctrl.setEqBand(i, v),
                                    ),
                                  ),
                                ),
                              ),
                              Text(
                                freqStr,
                                style: TextStyle(
                                  color: th.textMuted,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                // Pure 32-Bit Float Spatial & Dynamics Controls
                Container(
                  margin: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: th.cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: th.border.withValues(alpha: 0.7)),
                  ),
                  child: Column(
                    children: [
                      _DspSliderRow(
                        label: 'Stereo Stage (M/S)',
                        valuePct: ctrl.stereoWidthPct,
                        theme: th,
                        onChanged: ctrl.setStereoWidth,
                      ),
                      const SizedBox(height: 4),
                      _DspSliderRow(
                        label: 'Room Ambience',
                        valuePct: ctrl.roomReverbPct,
                        theme: th,
                        onChanged: ctrl.setRoomReverb,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _DspToggleChip(
                              label: 'Auto Headroom',
                              active: ctrl.autoHeadroom,
                              theme: th,
                              onTap: () => ctrl.setAutoHeadroom(!ctrl.autoHeadroom),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _DspToggleChip(
                              label: 'Studio Punch',
                              active: ctrl.punchEnabled,
                              theme: th,
                              onTap: () => ctrl.setPunchEnabled(!ctrl.punchEnabled),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

bool _matchesPreset(List<double> bands, List<double> preset) {
  for (int i = 0; i < 10; i++) {
    if ((bands[i] - preset[i]).abs() > 0.15) return false;
  }
  return true;
}

class _DspSliderRow extends StatelessWidget {
  final String label;
  final int valuePct;
  final StudioTheme theme;
  final ValueChanged<int> onChanged;

  const _DspSliderRow({
    required this.label,
    required this.valuePct,
    required this.theme,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 126,
          child: Text(
            label,
            style: TextStyle(
              color: theme.textMain,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              activeTrackColor: theme.accent,
              inactiveTrackColor: theme.specSlot,
              thumbColor: theme.accent,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            ),
            child: Slider(
              min: 0,
              max: 100,
              value: valuePct.toDouble(),
              onChanged: (v) => onChanged(v.round()),
            ),
          ),
        ),
        SizedBox(
          width: 38,
          child: Text(
            '$valuePct%',
            textAlign: TextAlign.end,
            style: TextStyle(
              color: valuePct > 0 ? theme.accent : theme.textMuted,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _DspToggleChip extends StatelessWidget {
  final String label;
  final bool active;
  final StudioTheme theme;
  final VoidCallback onTap;

  const _DspToggleChip({
    required this.label,
    required this.active,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
        decoration: BoxDecoration(
          color: active ? theme.accent.withValues(alpha: 0.18) : theme.btnBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? theme.accent : theme.border,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: active
                    ? const Color(0xFF10B981)
                    : theme.textMuted.withValues(alpha: 0.4),
              ),
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                color: active ? theme.textMain : theme.textMuted,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
