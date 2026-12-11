import 'dart:collection';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'studio_theme.dart';

// ============================================================================
// 1. SoundCloud-Style Interactive Waveform Seek Bar
// ============================================================================

class WaveformSeekBar extends StatefulWidget {
  final List<double> peaks;
  final bool isRealScan;
  final double progress;
  final StudioTheme theme;
  final ValueChanged<double> onSeek;
  final VoidCallback? onDragStart;
  final VoidCallback? onDragEnd;

  const WaveformSeekBar({
    super.key,
    required this.peaks,
    required this.isRealScan,
    required this.progress,
    required this.theme,
    required this.onSeek,
    this.onDragStart,
    this.onDragEnd,
  });

  @override
  State<WaveformSeekBar> createState() => _WaveformSeekBarState();
}

class _WaveformSeekBarState extends State<WaveformSeekBar> {
  double? _dragFrac;

  void _updateFromLocal(Offset pos, double width) {
    if (width <= 16) return;
    final frac = ((pos.dx - 8.0) / (width - 16.0)).clamp(0.0, 1.0);
    setState(() => _dragFrac = frac);
  }

  @override
  Widget build(BuildContext context) {
    final displayProg = _dragFrac ?? widget.progress.clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) {
            final frac = ((d.localPosition.dx - 8.0) / (w - 16.0)).clamp(0.0, 1.0);
            widget.onSeek(frac);
          },
          onHorizontalDragStart: (d) {
            widget.onDragStart?.call();
            _updateFromLocal(d.localPosition, w);
          },
          onHorizontalDragUpdate: (d) => _updateFromLocal(d.localPosition, w),
          onHorizontalDragEnd: (_) {
            final f = _dragFrac;
            setState(() => _dragFrac = null);
            widget.onDragEnd?.call();
            if (f != null) widget.onSeek(f);
          },
          child: SizedBox(
            height: 46,
            width: double.infinity,
            child: CustomPaint(
              painter: _WaveformPainter(
                peaks: widget.peaks,
                isRealScan: widget.isRealScan,
                progress: displayProg,
                theme: widget.theme,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WaveformPainter extends CustomPainter {
  final List<double> peaks;
  final bool isRealScan;
  final double progress;
  final StudioTheme theme;

  _WaveformPainter({
    required this.peaks,
    required this.isRealScan,
    required this.progress,
    required this.theme,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w < 16 || h < 10) return;

    final troughRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0.5, 0.5, w - 1, h - 1),
      const Radius.circular(9),
    );
    canvas.drawRRect(
      troughRect,
      Paint()..color = theme.cardBg.withValues(alpha: theme.isDark ? 0.78 : 0.94),
    );
    canvas.drawRRect(
      troughRect,
      Paint()
        ..color = theme.border.withValues(alpha: 0.60)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );

    const padX = 8.0;
    const padY = 5.0;
    final innerW = math.max(1.0, w - padX * 2);
    final innerH = math.max(8.0, h - padY * 2);
    final midY = padY + innerH * 0.64;
    final upperMax = innerH * 0.60;
    final lowerMax = innerH * 0.30;

    final n = peaks.isEmpty ? 1 : peaks.length;
    final step = innerW / n;
    final barW = math.max(1.4, step - 1.2);

    final playedPaint = Paint()
      ..shader = LinearGradient(
        colors: [theme.specLow, theme.accent, theme.specHigh],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(Rect.fromLTWH(padX, 0, innerW, h));

    final reflPaint = Paint()
      ..shader = LinearGradient(
        colors: [
          theme.specLow.withValues(alpha: 0.36),
          theme.accent.withValues(alpha: 0.38),
          theme.specHigh.withValues(alpha: 0.36),
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(Rect.fromLTWH(padX, 0, innerW, h));

    final unplayedAlpha = isRealScan ? 0.36 : 0.20;
    final unplayedPaint = Paint()
      ..color = theme.textMuted.withValues(alpha: unplayedAlpha);
    final unplayedReflPaint = Paint()
      ..color = theme.textMuted.withValues(alpha: unplayedAlpha * 0.45);

    for (int i = 0; i < n; i++) {
      final frac = (i + 0.5) / n;
      final x = padX + i * step;
      final amp = (i < peaks.length ? peaks[i] : 0.2).clamp(0.08, 1.0);
      final upH = math.max(2.0, amp * upperMax);
      final dnH = math.max(1.5, amp * lowerMax);
      final isPlayed = frac <= progress;

      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, midY - upH - 0.5, barW, upH),
          const Radius.circular(1.2),
        ),
        isPlayed ? playedPaint : unplayedPaint,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, midY + 1.0, barW, dnH),
          const Radius.circular(1.0),
        ),
        isPlayed ? reflPaint : unplayedReflPaint,
      );
    }

    // Centerline
    canvas.drawLine(
      Offset(padX, midY + 0.25),
      Offset(padX + innerW, midY + 0.25),
      Paint()
        ..color = theme.border.withValues(alpha: 0.35)
        ..strokeWidth = 0.8,
    );

    // Glowing playhead cursor
    if (progress > 0.001) {
      final headX = padX + progress * innerW;
      canvas.drawRect(
        Rect.fromLTWH(headX - 3.5, padY, 7.0, innerH),
        Paint()..color = theme.accent.withValues(alpha: 0.28),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(headX - 1.0, padY, 2.0, innerH),
          const Radius.circular(1.0),
        ),
        Paint()..color = theme.textMain.withValues(alpha: 0.94),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter old) =>
      old.progress != progress ||
      old.peaks != peaks ||
      old.isRealScan != isRealScan ||
      old.theme.mode != theme.mode;
}

// ============================================================================
// 2. Custom Glowing Studio Volume Fader
// ============================================================================

class StudioVolumeFader extends StatefulWidget {
  final int valuePct;
  final bool muted;
  final StudioTheme theme;
  final ValueChanged<int> onChanged;

  const StudioVolumeFader({
    super.key,
    required this.valuePct,
    required this.muted,
    required this.theme,
    required this.onChanged,
  });

  @override
  State<StudioVolumeFader> createState() => _StudioVolumeFaderState();
}

class _StudioVolumeFaderState extends State<StudioVolumeFader> {
  bool _dragging = false;

  void _emit(Offset local, double width) {
    if (width <= 24) return;
    final pct = (((local.dx - 12.0) / (width - 24.0)).clamp(0.0, 1.0) * 100).round();
    if (pct != widget.valuePct || widget.muted) {
      widget.onChanged(pct);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _emit(d.localPosition, w),
          onHorizontalDragStart: (d) {
            setState(() => _dragging = true);
            _emit(d.localPosition, w);
          },
          onHorizontalDragUpdate: (d) => _emit(d.localPosition, w),
          onHorizontalDragEnd: (_) => setState(() => _dragging = false),
          child: SizedBox(
            height: 32,
            width: double.infinity,
            child: CustomPaint(
              painter: _VolumeFaderPainter(
                value: widget.valuePct / 100.0,
                muted: widget.muted,
                activeBoost: _dragging ? 1.0 : 0.0,
                theme: widget.theme,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _VolumeFaderPainter extends CustomPainter {
  final double value;
  final bool muted;
  final double activeBoost;
  final StudioTheme theme;

  _VolumeFaderPainter({
    required this.value,
    required this.muted,
    required this.activeBoost,
    required this.theme,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    const padX = 12.0;
    final trackW = math.max(1.0, w - padX * 2);
    const trackH = 6.5;
    final cy = h / 2.0;
    final ty = cy - trackH / 2.0;
    final frac = value.clamp(0.0, 1.0);
    final activeW = frac * trackW;
    final thumbX = padX + activeW;

    // 1. Calibration ticks (25%, 50%, 75%)
    final tickPaint = Paint()
      ..color = theme.textMuted.withValues(alpha: theme.isDark ? 0.30 : 0.36)
      ..strokeWidth = 1.0;
    for (final mark in const [0.25, 0.50, 0.75]) {
      final mx = (padX + mark * trackW).roundToDouble() + 0.5;
      canvas.drawLine(
        Offset(mx, ty + trackH + 2.5),
        Offset(mx, ty + trackH + 5.2),
        tickPaint,
      );
    }

    // 2. Recessed pill track
    final trackRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(padX, ty, trackW, trackH),
      const Radius.circular(trackH / 2),
    );
    canvas.drawRRect(
      trackRect,
      Paint()..color = theme.specSlot.withValues(alpha: 0.90),
    );
    canvas.drawRRect(
      trackRect,
      Paint()
        ..color = theme.border.withValues(alpha: 0.70)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9,
    );

    // 3. Active gradient bar + neon bloom
    if (activeW > 1.5) {
      if (!muted) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(padX - 1.5, ty - 2.5, activeW + 3.0, trackH + 5.0),
            const Radius.circular(6.0),
          ),
          Paint()
            ..color = theme.accent.withValues(
              alpha: (theme.isDark ? 0.22 : 0.14) + 0.12 * activeBoost,
            ),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(padX, ty, activeW, trackH),
            const Radius.circular(trackH / 2),
          ),
          Paint()
            ..shader = LinearGradient(
              colors: [theme.specLow, theme.accent, theme.specHigh],
              stops: const [0.0, 0.55, 1.0],
            ).createShader(Rect.fromLTWH(padX, 0, trackW, h)),
        );
        // Glossy top highlight
        if (activeW > 4.0) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(padX + 1.5, ty + 1.0, activeW - 3.0, 1.5),
              const Radius.circular(0.8),
            ),
            Paint()..color = Colors.white.withValues(alpha: theme.isDark ? 0.24 : 0.32),
          );
        }
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(padX, ty, activeW, trackH),
            const Radius.circular(trackH / 2),
          ),
          Paint()..color = theme.textMuted.withValues(alpha: 0.45),
        );
      }
    }

    // 4. Glowing Studio Knob
    final glowColor = muted ? theme.textMuted : theme.accent;
    final haloR = 11.0 + 3.0 * activeBoost;
    canvas.drawCircle(
      Offset(thumbX, cy),
      haloR,
      Paint()
        ..shader = RadialGradient(
          colors: [
            glowColor.withValues(alpha: (theme.isDark ? 0.38 : 0.24) + 0.22 * activeBoost),
            glowColor.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: Offset(thumbX, cy), radius: haloR)),
    );

    final knobR = 6.8 + 1.4 * activeBoost;
    canvas.drawCircle(
      Offset(thumbX, cy),
      knobR,
      Paint()..color = theme.isDark ? theme.cardBg : Colors.white,
    );
    canvas.drawCircle(
      Offset(thumbX, cy),
      knobR,
      Paint()
        ..color = glowColor.withValues(alpha: muted ? 0.65 : 0.96)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
    canvas.drawCircle(
      Offset(thumbX, cy),
      2.3 + 0.4 * activeBoost,
      Paint()..color = glowColor.withValues(alpha: muted ? 0.45 : 0.96),
    );
  }

  @override
  bool shouldRepaint(covariant _VolumeFaderPainter old) =>
      old.value != value ||
      old.muted != muted ||
      old.activeBoost != activeBoost ||
      old.theme.mode != theme.mode;
}

// ============================================================================
// 3. Live 64-Band Spectrum Studio (Breathing Mesh + Bloom + 3 Modes)
// ============================================================================

class LiveSpectrumStudio extends StatelessWidget {
  final List<double> bars;
  final List<double> peaks;
  final ListQueue<List<double>> history;
  final double animPhase;
  final double bassEnergy;
  final VisualizerMode mode;
  final StudioTheme theme;
  final VoidCallback onTapCycle;

  const LiveSpectrumStudio({
    super.key,
    required this.bars,
    required this.peaks,
    required this.history,
    required this.animPhase,
    required this.bassEnergy,
    required this.mode,
    required this.theme,
    required this.onTapCycle,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTapCycle,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(11),
        child: SizedBox(
          height: 118,
          width: double.infinity,
          child: CustomPaint(
            painter: _SpectrumPainter(
              bars: bars,
              peaks: peaks,
              history: history,
              animPhase: animPhase,
              bassEnergy: bassEnergy,
              mode: mode,
              theme: theme,
            ),
          ),
        ),
      ),
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  final List<double> bars;
  final List<double> peaks;
  final ListQueue<List<double>> history;
  final double animPhase;
  final double bassEnergy;
  final VisualizerMode mode;
  final StudioTheme theme;

  _SpectrumPainter({
    required this.bars,
    required this.peaks,
    required this.history,
    required this.animPhase,
    required this.bassEnergy,
    required this.mode,
    required this.theme,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 1. Breathing Bass-Reactive Fluid Mesh Backdrop
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = theme.cardBg);

    final x1 = w * (0.28 + 0.16 * math.sin(animPhase * 0.55));
    final y1 = h * (0.58 + 0.18 * math.cos(animPhase * 0.41));
    final r1 = math.max(40.0, math.max(w, h) * (0.44 + 0.18 * bassEnergy));
    canvas.drawCircle(
      Offset(x1, y1),
      r1,
      Paint()
        ..shader = RadialGradient(
          colors: [
            theme.specLow.withValues(alpha: (theme.isDark ? 0.16 : 0.08) + 0.14 * bassEnergy),
            theme.specLow.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: Offset(x1, y1), radius: r1)),
    );

    final x2 = w * (0.74 + 0.14 * math.cos(animPhase * 0.37 + 1.8));
    final y2 = h * (0.42 + 0.18 * math.sin(animPhase * 0.49 + 0.7));
    final r2 = math.max(40.0, math.max(w, h) * (0.40 + 0.15 * bassEnergy));
    canvas.drawCircle(
      Offset(x2, y2),
      r2,
      Paint()
        ..shader = RadialGradient(
          colors: [
            theme.specHigh.withValues(alpha: (theme.isDark ? 0.14 : 0.07) + 0.12 * bassEnergy),
            theme.accent.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: Offset(x2, y2), radius: r2)),
    );

    // Subtle dB reference gridlines
    final gridPaint = Paint()
      ..color = theme.border.withValues(alpha: theme.isDark ? 0.22 : 0.32)
      ..strokeWidth = 0.8;
    for (final frac in const [0.25, 0.50, 0.75]) {
      final gy = (h * frac).roundToDouble() + 0.5;
      canvas.drawLine(Offset(8, gy), Offset(w - 8, gy), gridPaint);
    }

    switch (mode) {
      case VisualizerMode.neonBars:
        _paintNeonBars(canvas, w, h);
      case VisualizerMode.spectrogram:
        _paintSpectrogram(canvas, w, h);
      case VisualizerMode.ribbonWave:
        _paintRibbonWave(canvas, w, h);
    }
  }

  void _paintNeonBars(Canvas canvas, double w, double h) {
    final count = bars.length;
    if (count == 0) return;
    const padX = 8.0;
    const padY = 8.0;
    final innerW = math.max(count.toDouble(), w - padX * 2);
    final innerH = math.max(12.0, h - padY * 2);
    const gap = 1.6;
    final step = innerW / count;
    final baseY = padY + innerH * 0.86;
    final barMaxH = innerH * 0.84;
    final reflMaxH = innerH * 0.14;

    final slotPaint = Paint()
      ..color = theme.specSlot.withValues(alpha: theme.isDark ? 0.30 : 0.48);

    for (int i = 0; i < count; i++) {
      final x0 = padX + i * step;
      final barW = math.max(1.8, step - gap);

      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x0, padY, barW, barMaxH),
          const Radius.circular(1.8),
        ),
        slotPaint,
      );

      final val = bars[i].clamp(0.0, 1.0);
      final barH = math.max(2.5, val * barMaxH);
      final y = baseY - barH;
      final col = theme.barColor(i, count);

      // Soft neon bloom aura on energetic bars
      if (val > 0.08) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x0 - 2.0, y - 3.0, barW + 4.0, barH + 5.0),
            const Radius.circular(3.5),
          ),
          Paint()
            ..color = col.withValues(alpha: (theme.isDark ? 0.24 : 0.14) * val),
        );
      }

      // Main bar
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x0, y, barW, barH),
          const Radius.circular(1.8),
        ),
        Paint()..color = col.withValues(alpha: 0.96),
      );

      // Mirror reflection below baseline
      if (val > 0.05) {
        final rh = math.max(1.5, val * reflMaxH);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x0, baseY + 1.5, barW, rh),
            const Radius.circular(1.2),
          ),
          Paint()..color = col.withValues(alpha: theme.isDark ? 0.24 : 0.15),
        );
      }

      // Glowing floating Peak-Hold cap
      final peak = peaks[i].clamp(0.0, 1.0);
      if (peak > 0.05) {
        final py = baseY - peak * barMaxH;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x0 - 1.2, py - 3.5, barW + 2.4, 5.0),
            const Radius.circular(2.0),
          ),
          Paint()..color = col.withValues(alpha: 0.36),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x0, py - 2.2, barW, 2.2),
            const Radius.circular(1.0),
          ),
          Paint()..color = theme.textMain.withValues(alpha: 0.95),
        );
      }
    }
  }

  void _paintSpectrogram(Canvas canvas, double w, double h) {
    const padX = 8.0;
    const padY = 6.0;
    final innerW = math.max(10.0, w - padX * 2);
    final innerH = math.max(10.0, h - padY * 2);

    if (history.isEmpty) return;

    final rows = history.toList();
    final rowH = innerH / 96.0;
    final cols = bars.length;
    final colW = innerW / cols;

    for (int r = 0; r < rows.length; r++) {
      final frame = rows[rows.length - 1 - r];
      final y = padY + innerH - (r + 1) * rowH;
      final ageFade = (1.0 - (r / 96.0) * 0.45).clamp(0.25, 1.0);

      for (int c = 0; c < cols && c < frame.length; c++) {
        final v = frame[c].clamp(0.0, 1.0);
        if (v < 0.04) continue;
        final col = Color.lerp(
          theme.specLow,
          v > 0.72 ? theme.textMain : theme.specHigh,
          v,
        )!;
        canvas.drawRect(
          Rect.fromLTWH(padX + c * colW, y, colW + 0.6, rowH + 0.6),
          Paint()..color = col.withValues(alpha: (0.20 + 0.78 * v) * ageFade),
        );
      }
    }
  }

  void _paintRibbonWave(Canvas canvas, double w, double h) {
    final count = bars.length;
    if (count < 4) return;
    const padX = 10.0;
    final innerW = math.max(10.0, w - padX * 2);
    final baseY = h * 0.84;

    // 3 layered 3D perspective frequency ribbons
    for (int layer = 2; layer >= 0; layer--) {
      final depth = layer / 2.0; // 1.0 = back, 0.0 = front
      final yShift = -depth * 18.0;
      final ampScale = (0.48 + (1.0 - depth) * 0.36) * h;
      final layerCol = Color.lerp(theme.specLow, theme.specHigh, depth)!;

      final fillPath = Path();
      final strokePath = Path();
      for (int i = 0; i < count; i++) {
        final t = i / (count - 1);
        final x = padX + t * innerW;
        final b = bars[i].clamp(0.0, 1.0);
        final ripple = 0.03 * math.sin(animPhase * 2.2 + i * 0.35 + layer * 1.4);
        final y = (baseY + yShift - (b + ripple).clamp(0.0, 1.0) * ampScale)
            .clamp(8.0, h - 6.0);
        if (i == 0) {
          fillPath.moveTo(x, baseY + yShift);
          fillPath.lineTo(x, y);
          strokePath.moveTo(x, y);
        } else {
          fillPath.lineTo(x, y);
          strokePath.lineTo(x, y);
        }
      }
      fillPath.lineTo(padX + innerW, baseY + yShift);
      fillPath.close();

      canvas.drawPath(
        fillPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              layerCol.withValues(alpha: 0.30 - depth * 0.12),
              layerCol.withValues(alpha: 0.02),
            ],
          ).createShader(Rect.fromLTWH(0, 0, w, h)),
      );

      // Glow stroke
      canvas.drawPath(
        strokePath,
        Paint()
          ..color = layerCol.withValues(alpha: 0.32)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5.0
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawPath(
        strokePath,
        Paint()
          ..color = layer == 0 ? theme.accent : layerCol.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = layer == 0 ? 2.2 : 1.4
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpectrumPainter old) => true;
}

// ============================================================================
// 4. Glassmorphic Circular Transport & Toolbar Buttons
// ============================================================================

enum GlassButtonRole { hero, accent, standard, compact, micro }

class GlassIconButton extends StatelessWidget {
  final IconData icon;
  final GlassButtonRole role;
  final StudioTheme theme;
  final VoidCallback onTap;
  final String? tooltip;

  const GlassIconButton({
    super.key,
    required this.icon,
    required this.role,
    required this.theme,
    required this.onTap,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final double size;
    final double iconSize;
    switch (role) {
      case GlassButtonRole.hero:
        size = 54;
        iconSize = 28;
      case GlassButtonRole.accent:
        size = 42;
        iconSize = 20;
      case GlassButtonRole.standard:
        size = 40;
        iconSize = 20;
      case GlassButtonRole.compact:
        size = 36;
        iconSize = 18;
      case GlassButtonRole.micro:
        size = 32;
        iconSize = 18;
    }

    final Color bg;
    final Color borderCol;
    final Color fg;
    List<BoxShadow>? shadows;

    switch (role) {
      case GlassButtonRole.hero:
        bg = theme.accent;
        borderCol = Colors.white.withValues(alpha: 0.25);
        fg = theme.accentFg;
        shadows = [
          BoxShadow(
            color: theme.accent.withValues(alpha: theme.isDark ? 0.45 : 0.30),
            blurRadius: 16,
            spreadRadius: 1,
          ),
        ];
      case GlassButtonRole.accent:
        bg = theme.accent.withValues(alpha: 0.14);
        borderCol = theme.accent.withValues(alpha: 0.38);
        fg = theme.accent;
      case GlassButtonRole.standard:
      case GlassButtonRole.compact:
      case GlassButtonRole.micro:
        bg = (theme.isDark ? Colors.white : Colors.black).withValues(alpha: 0.04);
        borderCol = (theme.isDark ? Colors.white : Colors.black).withValues(alpha: 0.12);
        fg = theme.textMain;
    }

    final btn = InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      splashColor: theme.accent.withValues(alpha: 0.25),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: bg,
          border: Border.all(color: borderCol, width: 1.2),
          boxShadow: shadows,
        ),
        child: Icon(icon, size: iconSize, color: fg),
      ),
    );

    if (tooltip != null) {
      return Tooltip(message: tooltip!, child: btn);
    }
    return btn;
  }
}

// ============================================================================
// 5. FabFilter-Style Glowing LED Status Capsule Pill
// ============================================================================

class FabFilterPill extends StatelessWidget {
  final String label;
  final StudioTheme theme;
  final bool showLed;
  final bool active;
  final bool accentLed;
  final VoidCallback? onTap;

  const FabFilterPill({
    super.key,
    required this.label,
    required this.theme,
    this.showLed = false,
    this.active = false,
    this.accentLed = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ledColor = !active
        ? theme.textMuted.withValues(alpha: 0.40)
        : (accentLed ? theme.accent : const Color(0xFF10B981));

    final child = Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: active ? theme.accent.withValues(alpha: 0.16) : theme.pillBg,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(
          color: active
              ? theme.rowSelBorder
              : theme.border.withValues(alpha: 0.65),
          width: 1.0,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showLed) ...[
            Container(
              width: 6.5,
              height: 6.5,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ledColor,
                boxShadow: active
                    ? [
                        BoxShadow(
                          color: ledColor.withValues(alpha: 0.70),
                          blurRadius: 6,
                        ),
                      ]
                    : null,
              ),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              color: active ? theme.textMain : theme.textMuted,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );

    if (onTap != null) {
      return GestureDetector(onTap: onTap, child: child);
    }
    return child;
  }
}
