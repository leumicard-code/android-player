import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import 'eq_studio_sheet.dart';
import 'player_controller.dart';
import 'studio_theme.dart';
import 'studio_widgets.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AudioEngineV10App());
}

class AudioEngineV10App extends StatefulWidget {
  const AudioEngineV10App({super.key});

  @override
  State<AudioEngineV10App> createState() => _AudioEngineV10AppState();
}

class _AudioEngineV10AppState extends State<AudioEngineV10App> {
  late final PlayerController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = PlayerController();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final th = _ctrl.theme;
        SystemChrome.setSystemUIOverlayStyle(
          SystemUiOverlayStyle(
            statusBarColor: th.panelBg,
            statusBarIconBrightness:
                th.isDark ? Brightness.light : Brightness.dark,
            systemNavigationBarColor: th.btnBg,
            systemNavigationBarIconBrightness:
                th.isDark ? Brightness.light : Brightness.dark,
          ),
        );
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Audio Engine V10 — Audiophile Studio',
          theme: ThemeData(
            useMaterial3: true,
            brightness: th.isDark ? Brightness.dark : Brightness.light,
            scaffoldBackgroundColor: th.panelBg,
            colorScheme: ColorScheme.fromSeed(
              seedColor: th.accent,
              brightness: th.isDark ? Brightness.dark : Brightness.light,
            ),
          ),
          home: StudioPlayerHome(ctrl: _ctrl),
        );
      },
    );
  }
}

class StudioPlayerHome extends StatefulWidget {
  final PlayerController ctrl;

  const StudioPlayerHome({super.key, required this.ctrl});

  @override
  State<StudioPlayerHome> createState() => _StudioPlayerHomeState();
}

class _StudioPlayerHomeState extends State<StudioPlayerHome> {
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<bool> _ensureAudioPermission() async {
    if (!Platform.isAndroid) return true;
    var status = await Permission.audio.request();
    if (status.isGranted) return true;
    status = await Permission.storage.request();
    return status.isGranted;
  }

  Future<void> _pickAudioFiles() async {
    await _ensureAudioPermission();
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: kAudioExtensions.toList(),
    );
    final paths = files.map((f) => f.path).whereType<String>().toList();
    if (paths.isNotEmpty) {
      widget.ctrl.addFiles(paths, autoPlayFirst: true);
    }
  }

  Future<void> _pickMusicFolder() async {
    final ok = await _ensureAudioPermission();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please allow Audio permission to scan folders')),
      );
      return;
    }

    String? dirPath = await FilePicker.getDirectoryPath();
    dirPath ??= Directory('/storage/emulated/0/Music').existsSync()
        ? '/storage/emulated/0/Music'
        : null;
    if (dirPath == null) return;

    final dir = Directory(dirPath);
    if (!dir.existsSync()) return;

    final found = <String>[];
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          final ext = p.extension(entity.path).replaceFirst('.', '').toLowerCase();
          if (kAudioExtensions.contains(ext)) {
            found.add(entity.path);
          }
        }
      }
    } catch (_) {}

    found.sort();
    if (found.isNotEmpty) {
      widget.ctrl.addFiles(found, autoPlayFirst: true);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No audio files found in ${p.basename(dirPath)}')),
      );
    }
  }

  void _showAboutStudio() {
    final th = widget.ctrl.theme;
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: th.cardBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: th.border),
        ),
        title: Row(
          children: [
            Icon(Icons.graphic_eq_rounded, color: th.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Audio Engine V10 Mobile',
                style: TextStyle(
                  color: th.textMain,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          'Version 10.2.0 • Pure Rust 32-Bit Float DSP\n\n'
          'Created by Shay Kadosh\n'
          '© 2000–2026 Shay Kadosh. All Rights Reserved.\n\n'
          '• Pure Rust Symphonia Universal Decoder (FLAC / WAV / MP3 / AAC / OGG)\n'
          '• Native Android AAudio PCM_FLOAT 32-Bit Output\n'
          '• 10-Band Peaking Biquad EQ + Smart Auto-Headroom + Peak Limiter\n'
          '• 64-Band Real-Time RustFFT Studio Visualizer (3 Modes)\n'
          '• SoundCloud Interactive Waveform Scanner',
          style: TextStyle(color: th.textMuted, fontSize: 13, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Close', style: TextStyle(color: th.accent)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final th = ctrl.theme;
    final cur = ctrl.currentTrack;
    final progress =
        ctrl.durationSec > 0 ? (ctrl.positionSec / ctrl.durationSec).clamp(0.0, 1.0) : 0.0;
    final visible = ctrl.visibleIndices;

    return Scaffold(
      backgroundColor: th.panelBg,
      body: SafeArea(
        child: Column(
          children: [
            // ── Compact Studio Header Bar ──────────────────────────────────
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: th.btnBg,
                border: Border(bottom: BorderSide(color: th.border)),
              ),
              child: Row(
                children: [
                  Icon(Icons.graphic_eq_rounded, color: th.accent, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Audio Engine V10',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: th.textMain,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                  // Spectrum Visualizer ON / OFF Toggle Pill
                  GestureDetector(
                    onTap: ctrl.toggleSpectrum,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: ctrl.showSpectrum
                            ? th.accent.withValues(alpha: 0.18)
                            : th.pillBg,
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(
                          color: ctrl.showSpectrum ? th.rowSelBorder : th.border,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6.5,
                            height: 6.5,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: ctrl.showSpectrum
                                  ? const Color(0xFF10B981)
                                  : th.textMuted.withValues(alpha: 0.45),
                              boxShadow: ctrl.showSpectrum
                                  ? [
                                      BoxShadow(
                                        color: const Color(0xFF10B981)
                                            .withValues(alpha: 0.7),
                                        blurRadius: 6,
                                      ),
                                    ]
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            ctrl.showSpectrum ? 'RTA ON' : 'RTA OFF',
                            style: TextStyle(
                              color: ctrl.showSpectrum ? th.textMain : th.textMuted,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  // Theme Picker Menu
                  PopupMenuButton<StudioThemeMode>(
                    tooltip: 'Switch Studio Skin',
                    color: th.cardBg,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: th.border),
                    ),
                    onSelected: ctrl.setTheme,
                    itemBuilder: (_) => StudioThemeMode.values.map((m) {
                      final st = StudioTheme.get(m);
                      final selected = m == ctrl.themeMode;
                      return PopupMenuItem(
                        value: m,
                        child: Row(
                          children: [
                            Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: st.accent,
                                border: Border.all(color: st.border),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              st.name,
                              style: TextStyle(
                                color: selected ? th.accent : th.textMain,
                                fontWeight:
                                    selected ? FontWeight.w800 : FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: th.pillBg,
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(color: th.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.palette_outlined, color: th.accent, size: 15),
                          const SizedBox(width: 5),
                          Text(
                            th.name,
                            style: TextStyle(
                              color: th.textMain,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: _showAboutStudio,
                    icon: Icon(Icons.info_outline_rounded, color: th.textMuted, size: 20),
                  ),
                ],
              ),
            ),

            // ── Main Content Body ──────────────────────────────────────────
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                child: Column(
                  children: [
                    // 1. Audio Controller Card
                    _StudioSectionCard(
                      title: 'Audio Controller',
                      theme: th,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            cur?.title ?? 'No Track Loaded',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: th.textMain,
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            cur != null
                                ? (cur.artist.isNotEmpty
                                    ? cur.artist
                                    : 'Pure 32-Bit Rust Audio Stream')
                                : 'Tap + or Folder below to add FLAC / MP3 / WAV',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: th.accent,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          // Time + SoundCloud Waveform Row
                          Row(
                            children: [
                              SizedBox(
                                width: 58,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      formatTime(ctrl.positionSec),
                                      maxLines: 1,
                                      softWrap: false,
                                      style: TextStyle(
                                        color: th.textMain,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      '/ ${formatTime(ctrl.durationSec)}',
                                      maxLines: 1,
                                      softWrap: false,
                                      style: TextStyle(
                                        color: th.textMuted,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: WaveformSeekBar(
                                  peaks: ctrl.waveformPeaks,
                                  isRealScan: ctrl.waveformIsReal,
                                  progress: progress,
                                  theme: th,
                                  onDragStart: () => ctrl.isSeeking = true,
                                  onDragEnd: () => ctrl.isSeeking = false,
                                  onSeek: ctrl.seekFraction,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          // Transport Controls Row
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  GlassIconButton(
                                    icon: Icons.skip_previous_rounded,
                                    role: GlassButtonRole.standard,
                                    theme: th,
                                    onTap: ctrl.prevTrack,
                                    tooltip: 'Previous',
                                  ),
                                  const SizedBox(width: 8),
                                  GlassIconButton(
                                    icon: ctrl.isPlaying
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    role: GlassButtonRole.hero,
                                    theme: th,
                                    onTap: ctrl.togglePlayPause,
                                    tooltip: 'Play / Pause',
                                  ),
                                  const SizedBox(width: 8),
                                  GlassIconButton(
                                    icon: Icons.skip_next_rounded,
                                    role: GlassButtonRole.standard,
                                    theme: th,
                                    onTap: ctrl.nextTrack,
                                    tooltip: 'Next',
                                  ),
                                  const SizedBox(width: 8),
                                  GlassIconButton(
                                    icon: Icons.stop_rounded,
                                    role: GlassButtonRole.standard,
                                    theme: th,
                                    onTap: ctrl.stop,
                                    tooltip: 'Stop',
                                  ),
                                  const SizedBox(width: 8),
                                  GlassIconButton(
                                    icon: Icons.tune_rounded,
                                    role: GlassButtonRole.accent,
                                    theme: th,
                                    onTap: () => showEqStudioSheet(context, ctrl),
                                    tooltip: '10-Band EQ & DSP Studio',
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          // Custom Studio Volume Fader Row
                          Row(
                            children: [
                              GlassIconButton(
                                icon: (ctrl.isMuted || ctrl.volumePct == 0)
                                    ? Icons.volume_off_rounded
                                    : Icons.volume_up_rounded,
                                role: GlassButtonRole.micro,
                                theme: th,
                                onTap: ctrl.toggleMute,
                                tooltip: 'Mute / Unmute',
                              ),
                              const SizedBox(width: 6),
                              SizedBox(
                                width: 46,
                                child: Text(
                                  ctrl.isMuted ? 'MUTE' : '${ctrl.volumePct}%',
                                  maxLines: 1,
                                  softWrap: false,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: ctrl.isMuted ? th.textMuted : th.textMain,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: StudioVolumeFader(
                                  valuePct: ctrl.volumePct,
                                  muted: ctrl.isMuted,
                                  theme: th,
                                  onChanged: ctrl.setVolume,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    if (ctrl.showSpectrum) ...[
                      const SizedBox(height: 8),
                      // 2. Live Spectrum Studio (3-Mode 60 FPS Visualizer)
                      _StudioSectionCard(
                        title: 'Live Spectrum Studio',
                        theme: th,
                        trailing: GestureDetector(
                          onTap: ctrl.cycleVisualizerMode,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: th.pillBg,
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(
                                color: th.border.withValues(alpha: 0.7),
                              ),
                            ),
                            child: Text(
                              ctrl.vizMode.label,
                              style: TextStyle(
                                color: th.accent,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        child: LiveSpectrumStudio(
                          bars: ctrl.bars,
                          peaks: ctrl.peaks,
                          history: ctrl.history,
                          animPhase: ctrl.animPhase,
                          bassEnergy: ctrl.bassEnergy,
                          mode: ctrl.vizMode,
                          theme: th,
                          onTapCycle: ctrl.cycleVisualizerMode,
                        ),
                      ),
                    ],

                    const SizedBox(height: 8),

                    // 3. Playlist & Media Library (3-Column BiDi-Safe)
                    Expanded(
                      child: _StudioSectionCard(
                        title: 'Playlist & Media Library',
                        theme: th,
                        expandChild: true,
                        child: Column(
                          children: [
                            // Integrated Search Pill + Add Files / Folder / Clear
                            Row(
                              children: [
                                Expanded(
                                  child: Container(
                                    height: 36,
                                    padding: const EdgeInsets.symmetric(horizontal: 10),
                                    decoration: BoxDecoration(
                                      color: th.cardBg,
                                      borderRadius: BorderRadius.circular(99),
                                      border: Border.all(
                                        color: th.border.withValues(alpha: 0.75),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.search_rounded,
                                          size: 17,
                                          color: th.textMuted,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: TextField(
                                            controller: _searchCtrl,
                                            onChanged: ctrl.setFilter,
                                            style: TextStyle(
                                              color: th.textMain,
                                              fontSize: 12.5,
                                            ),
                                            decoration: InputDecoration(
                                              isDense: true,
                                              border: InputBorder.none,
                                              hintText: 'Filter tracks or artists...',
                                              hintStyle: TextStyle(
                                                color: th.textMuted.withValues(alpha: 0.75),
                                                fontSize: 12.5,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                GlassIconButton(
                                  icon: Icons.add_rounded,
                                  role: GlassButtonRole.compact,
                                  theme: th,
                                  onTap: _pickAudioFiles,
                                  tooltip: 'Add Audio Files',
                                ),
                                const SizedBox(width: 5),
                                GlassIconButton(
                                  icon: Icons.folder_open_rounded,
                                  role: GlassButtonRole.compact,
                                  theme: th,
                                  onTap: _pickMusicFolder,
                                  tooltip: 'Scan Music Folder',
                                ),
                                const SizedBox(width: 5),
                                GlassIconButton(
                                  icon: Icons.delete_outline_rounded,
                                  role: GlassButtonRole.compact,
                                  theme: th,
                                  onTap: ctrl.clearPlaylist,
                                  tooltip: 'Clear Playlist',
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            // Spacious Rounded BiDi-Safe Track List
                            Expanded(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: th.cardBg,
                                  borderRadius: BorderRadius.circular(11),
                                  border: Border.all(
                                    color: th.border.withValues(alpha: 0.65),
                                  ),
                                ),
                                child: visible.isEmpty
                                    ? Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.library_music_outlined,
                                              size: 34,
                                              color: th.textMuted.withValues(alpha: 0.5),
                                            ),
                                            const SizedBox(height: 6),
                                            Text(
                                              ctrl.playlist.isEmpty
                                                  ? 'Tap + or Folder to load your music'
                                                  : 'No matching tracks',
                                              style: TextStyle(
                                                color: th.textMuted,
                                                fontSize: 12.5,
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                                    : ListView.builder(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 4,
                                          horizontal: 5,
                                        ),
                                        itemCount: visible.length,
                                        itemBuilder: (context, pos) {
                                          final realIdx = visible[pos];
                                          final item = ctrl.playlist[realIdx];
                                          final isCur = ctrl.currentIndex == realIdx;
                                          return _PlaylistTrackTile(
                                            index: realIdx,
                                            track: item,
                                            isCurrent: isCur,
                                            theme: th,
                                            onTap: () => ctrl.playTrack(realIdx),
                                          );
                                        },
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── 4. Bottom FabFilter LED Status Bar ─────────────────────────
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: th.btnBg,
                border: Border(top: BorderSide(color: th.border)),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    FabFilterPill(
                      label: '${ctrl.playlist.length} tracks',
                      theme: th,
                    ),
                    if (ctrl.streamBadge.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      FabFilterPill(
                        label: ctrl.streamBadge,
                        theme: th,
                        active: true,
                        accentLed: true,
                      ),
                    ],
                    const SizedBox(width: 6),
                    FabFilterPill(
                      label: ctrl.autoHeadroom ? 'Headroom ON' : 'Headroom OFF',
                      theme: th,
                      showLed: true,
                      active: ctrl.autoHeadroom,
                      onTap: () => ctrl.setAutoHeadroom(!ctrl.autoHeadroom),
                    ),
                    const SizedBox(width: 6),
                    FabFilterPill(
                      label: ctrl.hasActiveEnhancements
                          ? '32-Bit DSP+'
                          : '32-Bit Rust',
                      theme: th,
                      showLed: true,
                      active: true,
                      accentLed: ctrl.hasActiveEnhancements,
                      onTap: () => showEqStudioSheet(context, ctrl),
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

class _StudioSectionCard extends StatelessWidget {
  final String title;
  final StudioTheme theme;
  final Widget child;
  final Widget? trailing;
  final bool expandChild;

  const _StudioSectionCard({
    required this.title,
    required this.theme,
    required this.child,
    this.trailing,
    this.expandChild = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        color: theme.panelBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.border.withValues(alpha: 0.65)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title,
                style: TextStyle(
                  color: theme.accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                ),
              ),
              const Spacer(),
              ?trailing,
            ],
          ),
          const SizedBox(height: 6),
          if (expandChild) Expanded(child: child) else child,
        ],
      ),
    );
  }
}

class _PlaylistTrackTile extends StatelessWidget {
  final int index;
  final PlaylistTrack track;
  final bool isCurrent;
  final StudioTheme theme;
  final VoidCallback onTap;

  const _PlaylistTrackTile({
    required this.index,
    required this.track,
    required this.isCurrent,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: isCurrent ? theme.rowSelBg : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: isCurrent ? theme.rowSelBorder : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              // Column 1: Fixed-width LTR track number or crisp vector play icon
              SizedBox(
                width: 28,
                child: isCurrent
                    ? Icon(
                        Icons.play_arrow_rounded,
                        size: 18,
                        color: theme.accent,
                      )
                    : Text(
                        '${index + 1}'.padLeft(2, '0'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: theme.textMuted,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
              ),
              const SizedBox(width: 8),
              // Column 2: Title + Artist (handles Hebrew & English cleanly)
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isCurrent ? theme.accent : theme.textMain,
                        fontSize: 13,
                        fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w700,
                      ),
                    ),
                    if (track.artist.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: theme.textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // Column 3: Format Badge Pill (FLAC/WAV Hi-Res highlighted)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: track.isHiRes
                      ? theme.accent.withValues(alpha: 0.18)
                      : theme.pillBg,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: track.isHiRes
                        ? theme.rowSelBorder
                        : theme.border.withValues(alpha: 0.65),
                  ),
                ),
                child: Text(
                  track.extBadge,
                  style: TextStyle(
                    color: track.isHiRes ? theme.accent : theme.textMuted,
                    fontSize: 10,
                    fontWeight: track.isHiRes ? FontWeight.w800 : FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
