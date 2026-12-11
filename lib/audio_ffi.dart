import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'package:ffi/ffi.dart';

typedef _InitNative = Int32 Function();
typedef _InitDart = int Function();

typedef _LoadFileNative = Int32 Function(Pointer<Utf8>);
typedef _LoadFileDart = int Function(Pointer<Utf8>);

typedef _VoidIntNative = Int32 Function();
typedef _VoidIntDart = int Function();

typedef _SeekNative = Int32 Function(Double);
typedef _SeekDart = int Function(double);

typedef _GetDoubleNative = Double Function();
typedef _GetDoubleDart = double Function();

typedef _SetDoubleNative = Void Function(Double);
typedef _SetDoubleDart = void Function(double);

typedef _SetFloatNative = Void Function(Float);
typedef _SetFloatDart = void Function(double);

typedef _SetIntNative = Void Function(Int32);
typedef _SetIntDart = void Function(int);

typedef _SetEqBandNative = Void Function(Int32, Double);
typedef _SetEqBandDart = void Function(int, double);

typedef _GetSpectrumNative = Int32 Function(Pointer<Float>, IntPtr);
typedef _GetSpectrumDart = int Function(Pointer<Float>, int);

typedef _GetStrNative = IntPtr Function(Pointer<Uint8>, IntPtr);
typedef _GetStrDart = int Function(Pointer<Uint8>, int);

typedef _ScanWaveformNative = Int32 Function(Pointer<Utf8>, Pointer<Float>, IntPtr);
typedef _ScanWaveformDart = int Function(Pointer<Utf8>, Pointer<Float>, int);

DynamicLibrary _openRustLib() {
  if (Platform.isAndroid || Platform.isLinux) {
    return DynamicLibrary.open('libaudio_engine_v10.so');
  }
  return DynamicLibrary.process();
}

class RustAudioEngine {
  static final RustAudioEngine instance = RustAudioEngine._();

  late final DynamicLibrary _lib;
  late final _InitDart _aeInit;
  late final _LoadFileDart _aeLoadFile;
  late final _VoidIntDart _aePlay;
  late final _VoidIntDart _aePause;
  late final _VoidIntDart _aeStop;
  late final _SeekDart _aeSeek;
  late final _VoidIntDart _aeIsPlaying;
  late final _VoidIntDart _aeTakeEos;
  late final _GetDoubleDart _aeGetPosition;
  late final _GetDoubleDart _aeGetDuration;
  late final _SetDoubleDart _aeSetVolume;
  late final _SetIntDart _aeSetMute;
  late final _SetEqBandDart _aeSetEqBand;
  late final _SetIntDart _aeSetAutoHeadroom;
  late final _SetFloatDart _aeSetStereoWidening;
  late final _SetIntDart _aeSetPunchEnabled;
  late final _SetFloatDart _aeSetRoomReverb;
  late final _VoidIntDart _aeIsLimiterActive;
  late final _GetSpectrumDart _aeGetSpectrum;
  late final _GetStrDart _aeGetStreamBadge;
  late final _GetStrDart _aeGetTitle;
  late final _GetStrDart _aeGetArtist;

  final Pointer<Float> _specBuf = calloc<Float>(64);
  final Pointer<Uint8> _strBuf = calloc<Uint8>(256);

  bool _ready = false;

  RustAudioEngine._() {
    try {
      _lib = _openRustLib();
      _aeInit = _lib.lookupFunction<_InitNative, _InitDart>('ae_init');
      _aeLoadFile = _lib.lookupFunction<_LoadFileNative, _LoadFileDart>('ae_load_file');
      _aePlay = _lib.lookupFunction<_VoidIntNative, _VoidIntDart>('ae_play');
      _aePause = _lib.lookupFunction<_VoidIntNative, _VoidIntDart>('ae_pause');
      _aeStop = _lib.lookupFunction<_VoidIntNative, _VoidIntDart>('ae_stop');
      _aeSeek = _lib.lookupFunction<_SeekNative, _SeekDart>('ae_seek');
      _aeIsPlaying = _lib.lookupFunction<_VoidIntNative, _VoidIntDart>('ae_is_playing');
      _aeTakeEos = _lib.lookupFunction<_VoidIntNative, _VoidIntDart>('ae_take_eos');
      _aeGetPosition = _lib.lookupFunction<_GetDoubleNative, _GetDoubleDart>('ae_get_position');
      _aeGetDuration = _lib.lookupFunction<_GetDoubleNative, _GetDoubleDart>('ae_get_duration');
      _aeSetVolume = _lib.lookupFunction<_SetDoubleNative, _SetDoubleDart>('ae_set_volume');
      _aeSetMute = _lib.lookupFunction<_SetIntNative, _SetIntDart>('ae_set_mute');
      _aeSetEqBand = _lib.lookupFunction<_SetEqBandNative, _SetEqBandDart>('ae_set_eq_band');
      _aeSetAutoHeadroom = _lib.lookupFunction<_SetIntNative, _SetIntDart>('ae_set_auto_headroom');
      _aeSetStereoWidening = _lib.lookupFunction<_SetFloatNative, _SetFloatDart>('ae_set_stereo_widening');
      _aeSetPunchEnabled = _lib.lookupFunction<_SetIntNative, _SetIntDart>('ae_set_punch_enabled');
      _aeSetRoomReverb = _lib.lookupFunction<_SetFloatNative, _SetFloatDart>('ae_set_room_reverb');
      _aeIsLimiterActive = _lib.lookupFunction<_VoidIntNative, _VoidIntDart>('ae_is_limiter_active');
      _aeGetSpectrum = _lib.lookupFunction<_GetSpectrumNative, _GetSpectrumDart>('ae_get_spectrum');
      _aeGetStreamBadge = _lib.lookupFunction<_GetStrNative, _GetStrDart>('ae_get_stream_badge');
      _aeGetTitle = _lib.lookupFunction<_GetStrNative, _GetStrDart>('ae_get_title');
      _aeGetArtist = _lib.lookupFunction<_GetStrNative, _GetStrDart>('ae_get_artist');
      _aeInit();
      _ready = true;
    } catch (_) {
      _ready = false;
    }
  }

  bool get isReady => _ready;

  bool loadFile(String path) {
    if (!_ready) return false;
    final ptr = path.toNativeUtf8();
    try {
      return _aeLoadFile(ptr) != 0;
    } finally {
      calloc.free(ptr);
    }
  }

  void play() {
    if (_ready) _aePlay();
  }

  void pause() {
    if (_ready) _aePause();
  }

  void stop() {
    if (_ready) _aeStop();
  }

  void seek(double seconds) {
    if (_ready) _aeSeek(seconds);
  }

  bool get isPlaying => _ready && _aeIsPlaying() != 0;
  bool takeEos() => _ready && _aeTakeEos() != 0;
  double get position => _ready ? _aeGetPosition() : 0.0;
  double get duration => _ready ? _aeGetDuration() : 0.0;
  bool get isLimiterActive => _ready && _aeIsLimiterActive() != 0;

  void setVolume(double vol) {
    if (_ready) _aeSetVolume(vol);
  }

  void setMute(bool muted) {
    if (_ready) _aeSetMute(muted ? 1 : 0);
  }

  void setEqBand(int band, double gainDb) {
    if (_ready) _aeSetEqBand(band, gainDb);
  }

  void setAutoHeadroom(bool enabled) {
    if (_ready) _aeSetAutoHeadroom(enabled ? 1 : 0);
  }

  void setStereoWidening(double amount) {
    if (_ready) _aeSetStereoWidening(amount);
  }

  void setPunchEnabled(bool enabled) {
    if (_ready) _aeSetPunchEnabled(enabled ? 1 : 0);
  }

  void setRoomReverb(double amount) {
    if (_ready) _aeSetRoomReverb(amount);
  }

  bool readSpectrum(List<double> dst) {
    if (!_ready) return false;
    final n = dst.length < 64 ? dst.length : 64;
    if (_aeGetSpectrum(_specBuf, n) != 0) {
      for (int i = 0; i < n; i++) {
        dst[i] = _specBuf[i];
      }
      return true;
    }
    return false;
  }

  String _readString(_GetStrDart fn) {
    if (!_ready) return '';
    final len = fn(_strBuf, 256);
    if (len <= 0) return '';
    final bytes = _strBuf.asTypedList(len);
    return utf8.decode(bytes, allowMalformed: true).trim();
  }

  String get streamBadge => _readString(_aeGetStreamBadge);
  String get trackTitle => _readString(_aeGetTitle);
  String get trackArtist => _readString(_aeGetArtist);

  /// Runs Rust Symphonia waveform peak scanner on a background Dart Isolate!
  static Future<List<double>?> scanWaveformAsync(String path, {int bars = 128}) {
    return Isolate.run(() {
      try {
        final lib = _openRustLib();
        final scanFn = lib.lookupFunction<_ScanWaveformNative, _ScanWaveformDart>(
          'ae_scan_waveform',
        );
        final pathPtr = path.toNativeUtf8();
        final peaksPtr = calloc<Float>(bars);
        try {
          final ok = scanFn(pathPtr, peaksPtr, bars);
          if (ok == 0) return null;
          return List<double>.generate(bars, (i) => peaksPtr[i].toDouble());
        } finally {
          calloc.free(pathPtr);
          calloc.free(peaksPtr);
        }
      } catch (_) {
        return null;
      }
    });
  }
}
