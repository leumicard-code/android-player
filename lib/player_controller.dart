import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio_ffi.dart';
import 'studio_theme.dart';

const Set<String> kAudioExtensions = {
  'mp3', 'wav', 'flac', 'ogg', 'm4a', 'aac', 'opus',
};

class PlaylistTrack {
  final String path;
  String title;
  String artist;

  PlaylistTrack({
    required this.path,
    required this.title,
    required this.artist,
  });

  String get extBadge {
    final ext = p.extension(path).replaceFirst('.', '').toUpperCase();
    return ext.isEmpty ? 'AUD' : ext;
  }

  bool get isHiRes => extBadge == 'FLAC' || extBadge == 'WAV' || extBadge == 'ALAC';

  Map<String, dynamic> toJson() => {'path': path, 'title': title, 'artist': artist};

  factory PlaylistTrack.fromJson(Map<String, dynamic> json) => PlaylistTrack(
        path: (json['path'] ?? '') as String,
        title: (json['title'] ?? '') as String,
        artist: (json['artist'] ?? '') as String,
      );

  static PlaylistTrack fromPath(String path) {
    final stem = p.basenameWithoutExtension(path);
    // Clean leading track number like "01. Title" or "03 - Title"
    final cleaned = stem.replaceFirst(RegExp(r'^\s*\d{1,3}\s*[\.\-_)\s]\s*'), '').trim();
    final parts = cleaned.split(RegExp(r'\s+[-—]\s+'));
    if (parts.length >= 2) {
      return PlaylistTrack(
        path: path,
        artist: parts.first.trim(),
        title: parts.sublist(1).join(' - ').trim(),
      );
    }
    return PlaylistTrack(
      path: path,
      title: cleaned.isEmpty ? stem : cleaned,
      artist: '',
    );
  }
}

class PlayerController extends ChangeNotifier {
  final RustAudioEngine _engine = RustAudioEngine.instance;

  StudioThemeMode _themeMode = StudioThemeMode.cyberpunkNeon;
  VisualizerMode _vizMode = VisualizerMode.neonBars;
  bool showSpectrum = false;

  final List<PlaylistTrack> playlist = [];
  int? currentIndex;
  String filterQuery = '';
  bool isPlaying = false;
  bool isMuted = false;
  int volumePct = 85;

  // DSP State (32-Bit Float Rust Engine)
  final List<double> eqBands = List<double>.filled(10, 0.0);
  bool autoHeadroom = true;
  int stereoWidthPct = 0;
  bool punchEnabled = false;
  int roomReverbPct = 0;

  // Live playback & waveform
  double positionSec = 0.0;
  double durationSec = 0.0;
  bool isSeeking = false;
  String streamBadge = '';
  String statusMessage = '32-Bit Rust DSP Ready';

  static const int waveformBars = 128;
  List<double> waveformPeaks = _buildPlaceholderWave(waveformBars);
  bool waveformIsReal = false;
  int _waveformGen = 0;

  // 64-band Spectrum + Peak Hold + 96-row Waterfall Spectrogram + Bass Mesh
  static const int spectrumBars = 64;
  static const int spectrogramHistory = 96;
  final List<double> bars = List<double>.filled(spectrumBars, 0.0);
  final List<double> peaks = List<double>.filled(spectrumBars, 0.0);
  final List<int> peakHold = List<int>.filled(spectrumBars, 0);
  final ListQueue<List<double>> history = ListQueue<List<double>>(spectrogramHistory);
  final List<double> _rawFft = List<double>.filled(spectrumBars, 0.0);
  double bassEnergy = 0.0;
  double animPhase = 0.0;

  static const MethodChannel _mediaChannel =
      MethodChannel('audio_engine_v10/media_service');

  Timer? _uiTimer;
  int _tickCounter = 0;
  bool _notifPermRequested = false;

  StudioTheme get theme => StudioTheme.get(_themeMode);
  StudioThemeMode get themeMode => _themeMode;
  VisualizerMode get vizMode => _vizMode;

  bool get hasActiveEnhancements =>
      punchEnabled || stereoWidthPct > 0 || roomReverbPct > 0;
  bool get isLimiterActive => _engine.isLimiterActive;

  PlaylistTrack? get currentTrack =>
      (currentIndex != null && currentIndex! < playlist.length)
          ? playlist[currentIndex!]
          : null;

  List<int> get visibleIndices {
    final q = filterQuery.trim().toLowerCase();
    final out = <int>[];
    for (int i = 0; i < playlist.length; i++) {
      if (q.isEmpty ||
          playlist[i].title.toLowerCase().contains(q) ||
          playlist[i].artist.toLowerCase().contains(q) ||
          playlist[i].extBadge.toLowerCase().contains(q)) {
        out.add(i);
      }
    }
    return out;
  }

  PlayerController() {
    _setupMediaServiceHandler();
    _loadPrefs();
    _startUiLoop();
  }

  void _setupMediaServiceHandler() {
    if (!Platform.isAndroid) return;
    _mediaChannel.setMethodCallHandler((call) async {
      if (call.method == 'mediaCommand') {
        switch (call.arguments as String?) {
          case 'play':
            if (!isPlaying) togglePlayPause();
          case 'pause':
            if (isPlaying) togglePlayPause();
          case 'toggle':
            togglePlayPause();
          case 'next':
            nextTrack();
          case 'prev':
            prevTrack();
          case 'stop':
            stop();
        }
      }
    });
  }

  Future<void> _syncAndroidMediaService({bool stopService = false}) async {
    if (!Platform.isAndroid) return;
    try {
      if (stopService || currentTrack == null) {
        await _mediaChannel.invokeMethod('stopService');
        return;
      }
      if (!_notifPermRequested) {
        _notifPermRequested = true;
        await Permission.notification.request();
      }
      final tr = currentTrack!;
      await _mediaChannel.invokeMethod('updateService', {
        'title': tr.title.isNotEmpty ? tr.title : 'Audio Engine V10',
        'artist': tr.artist.isNotEmpty ? tr.artist : '32-Bit Rust DSP',
        'isPlaying': isPlaying,
      });
    } catch (_) {}
  }

  static List<double> _buildPlaceholderWave(int count) {
    return List<double>.generate(count, (i) {
      final t = i / count;
      final env = (0.35 + 0.65 * math.sin(t * math.pi).abs());
      final ripple = 0.55 +
          0.25 * math.sin(t * 28.0) +
          0.16 * math.cos(t * 63.0 + 0.8);
      return (env * ripple).clamp(0.14, 0.88);
    });
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final themeIdx = prefs.getInt('theme_mode') ?? 0;
    if (themeIdx >= 0 && themeIdx < StudioThemeMode.values.length) {
      _themeMode = StudioThemeMode.values[themeIdx];
    }
    final vizIdx = prefs.getInt('viz_mode') ?? 0;
    if (vizIdx >= 0 && vizIdx < VisualizerMode.values.length) {
      _vizMode = VisualizerMode.values[vizIdx];
    }
    showSpectrum = prefs.getBool('show_spectrum') ?? false;
    volumePct = (prefs.getInt('volume_pct') ?? 85).clamp(0, 100);
    autoHeadroom = prefs.getBool('auto_headroom') ?? true;
    stereoWidthPct = (prefs.getInt('stereo_width') ?? 0).clamp(0, 100);
    punchEnabled = prefs.getBool('punch_enabled') ?? false;
    roomReverbPct = (prefs.getInt('room_reverb') ?? 0).clamp(0, 100);

    final eqJson = prefs.getString('eq_bands');
    if (eqJson != null) {
      try {
        final decoded = (jsonDecode(eqJson) as List).cast<num>();
        for (int i = 0; i < 10 && i < decoded.length; i++) {
          eqBands[i] = decoded[i].toDouble().clamp(-12.0, 12.0);
        }
      } catch (_) {}
    }

    final plJson = prefs.getString('playlist');
    if (plJson != null) {
      try {
        final decoded = (jsonDecode(plJson) as List).cast<Map<String, dynamic>>();
        playlist.clear();
        for (final item in decoded) {
          final tr = PlaylistTrack.fromJson(item);
          if (tr.path.isNotEmpty && File(tr.path).existsSync()) {
            playlist.add(tr);
          }
        }
      } catch (_) {}
    }
    final savedIdx = prefs.getInt('current_idx');
    if (savedIdx != null && savedIdx >= 0 && savedIdx < playlist.length) {
      currentIndex = savedIdx;
      _triggerWaveformScan(playlist[savedIdx].path);
    }

    _syncDspToRust();
    notifyListeners();
  }

  Future<void> _savePrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('theme_mode', _themeMode.index);
    await prefs.setInt('viz_mode', _vizMode.index);
    await prefs.setBool('show_spectrum', showSpectrum);
    await prefs.setInt('volume_pct', volumePct);
    await prefs.setBool('auto_headroom', autoHeadroom);
    await prefs.setInt('stereo_width', stereoWidthPct);
    await prefs.setBool('punch_enabled', punchEnabled);
    await prefs.setInt('room_reverb', roomReverbPct);
    await prefs.setString('eq_bands', jsonEncode(eqBands));
    await prefs.setString(
      'playlist',
      jsonEncode(playlist.map((e) => e.toJson()).toList()),
    );
    if (currentIndex != null) {
      await prefs.setInt('current_idx', currentIndex!);
    } else {
      await prefs.remove('current_idx');
    }
  }

  void _syncDspToRust() {
    _engine.setVolume(volumePct / 100.0);
    _engine.setMute(isMuted);
    _engine.setAutoHeadroom(autoHeadroom);
    _engine.setStereoWidening(stereoWidthPct / 100.0);
    _engine.setPunchEnabled(punchEnabled);
    _engine.setRoomReverb(roomReverbPct / 100.0);
    for (int i = 0; i < 10; i++) {
      _engine.setEqBand(i, eqBands[i]);
    }
  }

  void _startUiLoop() {
    _uiTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      _tickCounter++;
      animPhase += isPlaying ? (0.022 + 0.045 * bassEnergy) : 0.008;
      if (animPhase > 6283.0) animPhase -= 6283.0;

      if (_engine.takeEos()) {
        if (currentIndex != null && currentIndex! + 1 < playlist.length) {
          playTrack(currentIndex! + 1);
          return;
        } else {
          isPlaying = false;
          _syncAndroidMediaService(stopService: true);
        }
      }

      if (isPlaying && _engine.readSpectrum(_rawFft)) {
        double lowSum = 0.0;
        for (int i = 0; i < spectrumBars; i++) {
          final v = _rawFft[i].clamp(0.0, 1.0);
          bars[i] = v > bars[i] ? (bars[i] * 0.25 + v * 0.75) : (bars[i] * 0.72 + v * 0.28);
          if (i < 8) lowSum += bars[i];

          if (bars[i] >= peaks[i]) {
            peaks[i] = bars[i];
            peakHold[i] = 18;
          } else if (peakHold[i] > 0) {
            peakHold[i]--;
          } else {
            peaks[i] = (peaks[i] - 0.015).clamp(0.0, 1.0);
          }
        }
        bassEnergy = bassEnergy * 0.80 + (lowSum / 8.0) * 0.20;

        if (_tickCounter % 2 == 0) {
          if (history.length >= spectrogramHistory) {
            history.removeFirst();
          }
          history.addLast(List<double>.from(bars));
        }
      } else if (!isPlaying) {
        for (int i = 0; i < spectrumBars; i++) {
          bars[i] = (bars[i] * 0.88).clamp(0.0, 1.0);
          if (bars[i] < 0.004) bars[i] = 0.0;
          peaks[i] = (peaks[i] - 0.012).clamp(0.0, 1.0);
        }
        bassEnergy *= 0.90;
      }

      if (!isSeeking && isPlaying) {
        positionSec = _engine.position;
        final dur = _engine.duration;
        if (dur > 0.0) durationSec = dur;
      }

      // Refresh metadata/badge periodically right after track load
      if (_tickCounter % 15 == 0 && currentTrack != null) {
        final badge = _engine.streamBadge;
        if (badge.isNotEmpty && badge != streamBadge) {
          streamBadge = badge;
        }
        final t = _engine.trackTitle;
        final a = _engine.trackArtist;
        if (t.isNotEmpty && t != currentTrack!.title) {
          currentTrack!.title = t;
        }
        if (a.isNotEmpty && a != currentTrack!.artist) {
          currentTrack!.artist = a;
        }
      }

      if (showSpectrum || _tickCounter % 6 == 0) {
        notifyListeners();
      }
    });
  }

  void _triggerWaveformScan(String path) {
    final gen = ++_waveformGen;
    waveformPeaks = _buildPlaceholderWave(waveformBars);
    waveformIsReal = false;
    RustAudioEngine.scanWaveformAsync(path, bars: waveformBars).then((peaksRes) {
      if (peaksRes != null && gen == _waveformGen) {
        waveformPeaks = peaksRes;
        waveformIsReal = true;
        notifyListeners();
      }
    });
  }

  void addFiles(List<String> paths, {bool autoPlayFirst = false}) {
    int? firstAdded;
    for (final path in paths) {
      final ext = p.extension(path).replaceFirst('.', '').toLowerCase();
      if (!kAudioExtensions.contains(ext)) continue;
      if (playlist.any((t) => t.path == path)) continue;
      firstAdded ??= playlist.length;
      playlist.add(PlaylistTrack.fromPath(path));
    }
    _savePrefs();
    notifyListeners();
    if (autoPlayFirst && firstAdded != null && currentIndex == null) {
      playTrack(firstAdded);
    }
  }

  void clearPlaylist() {
    _engine.stop();
    playlist.clear();
    currentIndex = null;
    isPlaying = false;
    positionSec = 0;
    durationSec = 0;
    streamBadge = '';
    statusMessage = 'Playlist Cleared';
    _waveformGen++;
    waveformPeaks = _buildPlaceholderWave(waveformBars);
    waveformIsReal = false;
    _syncAndroidMediaService(stopService: true);
    _savePrefs();
    notifyListeners();
  }

  void playTrack(int index) {
    if (index < 0 || index >= playlist.length) return;
    currentIndex = index;
    final tr = playlist[index];
    positionSec = 0;
    durationSec = 0;
    streamBadge = '';
    statusMessage = 'Playing: ${tr.title}';

    _triggerWaveformScan(tr.path);
    final ok = _engine.loadFile(tr.path);
    isPlaying = ok;
    if (ok) {
      durationSec = _engine.duration;
      streamBadge = _engine.streamBadge;
      final t = _engine.trackTitle;
      final a = _engine.trackArtist;
      if (t.isNotEmpty) tr.title = t;
      if (a.isNotEmpty) tr.artist = a;
      _syncAndroidMediaService();
    } else {
      statusMessage = 'Cannot decode ${p.basename(tr.path)}';
      _syncAndroidMediaService(stopService: true);
    }
    _savePrefs();
    notifyListeners();
  }

  void togglePlayPause() {
    if (currentIndex == null) {
      if (playlist.isNotEmpty) {
        playTrack(0);
      }
      return;
    }
    if (isPlaying) {
      _engine.pause();
      isPlaying = false;
      statusMessage = 'Paused: ${currentTrack?.title ?? ""}';
      _syncAndroidMediaService();
    } else {
      if (_engine.duration <= 0.0) {
        playTrack(currentIndex!);
        return;
      }
      _engine.play();
      isPlaying = true;
      statusMessage = 'Playing: ${currentTrack?.title ?? ""}';
      _syncAndroidMediaService();
    }
    notifyListeners();
  }

  void stop() {
    _engine.stop();
    isPlaying = false;
    positionSec = 0;
    statusMessage = 'Stopped';
    _syncAndroidMediaService(stopService: true);
    notifyListeners();
  }

  void nextTrack() {
    if (playlist.isEmpty) return;
    final next = currentIndex == null ? 0 : (currentIndex! + 1) % playlist.length;
    playTrack(next);
  }

  void prevTrack() {
    if (playlist.isEmpty) return;
    final prev = currentIndex == null
        ? 0
        : (currentIndex! > 0 ? currentIndex! - 1 : playlist.length - 1);
    playTrack(prev);
  }

  void seekFraction(double frac) {
    if (durationSec <= 0) return;
    final target = frac.clamp(0.0, 1.0) * durationSec;
    positionSec = target;
    _engine.seek(target);
    notifyListeners();
  }

  void setVolume(int pct) {
    volumePct = pct.clamp(0, 100);
    if (isMuted && volumePct > 0) {
      isMuted = false;
      _engine.setMute(false);
    }
    _engine.setVolume(volumePct / 100.0);
    _savePrefs();
    notifyListeners();
  }

  void toggleMute() {
    isMuted = !isMuted;
    _engine.setMute(isMuted);
    notifyListeners();
  }

  void setFilter(String q) {
    filterQuery = q;
    notifyListeners();
  }

  void setTheme(StudioThemeMode mode) {
    _themeMode = mode;
    _savePrefs();
    notifyListeners();
  }

  void cycleVisualizerMode() {
    _vizMode = _vizMode.next;
    _savePrefs();
    notifyListeners();
  }

  void toggleSpectrum() {
    showSpectrum = !showSpectrum;
    _savePrefs();
    notifyListeners();
  }

  // ── DSP Studio Setters ──

  void setEqBand(int band, double db) {
    if (band < 0 || band >= 10) return;
    eqBands[band] = db.clamp(-12.0, 12.0);
    _engine.setEqBand(band, eqBands[band]);
    _savePrefs();
    notifyListeners();
  }

  void applyPreset(EqPreset preset) {
    for (int i = 0; i < 10; i++) {
      eqBands[i] = preset.gains[i];
      _engine.setEqBand(i, eqBands[i]);
    }
    statusMessage = 'EQ Preset: ${preset.name}';
    _savePrefs();
    notifyListeners();
  }

  void setAutoHeadroom(bool on) {
    autoHeadroom = on;
    _engine.setAutoHeadroom(on);
    statusMessage = on ? 'DSP: Auto Headroom ON' : 'DSP: Auto Headroom OFF';
    _savePrefs();
    notifyListeners();
  }

  void setStereoWidth(int pct) {
    stereoWidthPct = pct.clamp(0, 100);
    _engine.setStereoWidening(stereoWidthPct / 100.0);
    _savePrefs();
    notifyListeners();
  }

  void setPunchEnabled(bool on) {
    punchEnabled = on;
    _engine.setPunchEnabled(on);
    _savePrefs();
    notifyListeners();
  }

  void setRoomReverb(int pct) {
    roomReverbPct = pct.clamp(0, 100);
    _engine.setRoomReverb(roomReverbPct / 100.0);
    _savePrefs();
    notifyListeners();
  }

  void resetPureDsp() {
    for (int i = 0; i < 10; i++) {
      eqBands[i] = 0.0;
      _engine.setEqBand(i, 0.0);
    }
    stereoWidthPct = 0;
    punchEnabled = false;
    roomReverbPct = 0;
    autoHeadroom = true;
    _syncDspToRust();
    statusMessage = 'DSP: Pure 32-Bit Float Restored';
    _savePrefs();
    notifyListeners();
  }

  @override
  void dispose() {
    _uiTimer?.cancel();
    super.dispose();
  }
}

String formatTime(double seconds) {
  final total = seconds.isFinite && seconds > 0 ? seconds.floor() : 0;
  final m = total ~/ 60;
  final s = total % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}
