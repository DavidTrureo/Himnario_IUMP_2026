import 'dart:async';
import 'dart:io';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../features/hymns/domain/hymn.dart';

class GlobalAudioState {
  final Hymn? hymn;
  final bool isPlaying;
  final bool isLoading;
  final bool isLooping;
  final Duration position;
  final Duration duration;
  final bool isVisible;
  final String? errorMessage;

  const GlobalAudioState({
    this.hymn,
    this.isPlaying = false,
    this.isLoading = false,
    this.isLooping = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.isVisible = false,
    this.errorMessage,
  });

  GlobalAudioState copyWith({
    Hymn? hymn,
    bool? isPlaying,
    bool? isLoading,
    bool? isLooping,
    Duration? position,
    Duration? duration,
    bool? isVisible,
    String? errorMessage,
    bool clearErrorMessage = false,
    bool clearHymn = false,
  }) {
    return GlobalAudioState(
      hymn: clearHymn ? null : (hymn ?? this.hymn),
      isPlaying: isPlaying ?? this.isPlaying,
      isLoading: isLoading ?? this.isLoading,
      isLooping: isLooping ?? this.isLooping,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      isVisible: isVisible ?? this.isVisible,
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class GlobalAudioNotifier extends Notifier<GlobalAudioState>
    with WidgetsBindingObserver {
  static AudioPlayer? _persistentPlayerInstance;

  /// Detiene y limpia globalmente cualquier reproducción activa
  static void stopActiveGlobalAudio() {
    final p = _persistentPlayerInstance;
    if (p != null) {
      try {
        p.stop();
      } catch (_) {}
    }
  }

  static const String _trueDurationPrefPrefix = 'audio_true_dur_ms_';
  static final Map<String, Duration> _knownTrueDurations = {};

  /// Calcula la duración efectiva evitando que un estimado corto de iOS (MP3 VBR)
  /// trunque o congele el contador visual y la barra de progreso.
  static Duration computeEffectiveDuration({
    required Duration reportedDuration,
    required Duration currentPosition,
    Duration? knownTrueDuration,
  }) {
    var best = reportedDuration;
    if (knownTrueDuration != null && knownTrueDuration > best) {
      best = knownTrueDuration;
    }
    if (currentPosition > best) {
      best = currentPosition;
    }
    return best;
  }

  AudioPlayer? _player;
  StreamSubscription? _playerStateSub;
  StreamSubscription? _durationSub;
  StreamSubscription? _positionSub;
  StreamSubscription? _interruptionSub;
  StreamSubscription? _becomingNoisySub;
  Timer? _overrunTicker;
  String? _currentAudioUrl;
  Duration _lastEmittedPos = Duration.zero;
  Duration _reportedPlayerDuration = Duration.zero;
  Duration _lastRawPlayerPos = Duration.zero;
  bool _isInIosOverrun = false;
  int _activeSessionId = 0;

  @override
  GlobalAudioState build() {
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() {
      WidgetsBinding.instance.removeObserver(this);
      _cleanup();
    });
    return const GlobalAudioState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      // Al salir de la app (ej. abrir WhatsApp o cambiar de aplicación),
      // pausamos limpiamente para fijar el estado en pausa sin que el OS congele el socket de audio.
      _stopOverrunTicker();
      if (_player != null && _player!.playing) {
        _player!.pause();
        this.state = this.state.copyWith(
          isPlaying: false,
          isLoading: false,
        );
      }
    } else if (state == AppLifecycleState.resumed) {
      _syncWithHardwarePlayer();
    }
  }

  void _stopOverrunTicker() {
    _overrunTicker?.cancel();
    _overrunTicker = null;
  }

  void _resetOverrunState() {
    _stopOverrunTicker();
    _isInIosOverrun = false;
    _reportedPlayerDuration = Duration.zero;
    _lastRawPlayerPos = Duration.zero;
  }

  /// En iOS/iPadOS, AVPlayer puede subestimar la duración de archivos MP3 VBR
  /// y `just_audio` congela `player.position` en ese tope estimado aunque el audio
  /// siga sonando hasta el final real. Este reloj continúa el conteo fluido mientras
  /// el hardware siga reproduciendo activamente (`playing && ready`).
  void _startOverrunTicker(AudioPlayer player) {
    if (_overrunTicker != null) return;
    _lastRawPlayerPos = player.position;
    _overrunTicker = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_player != player) {
        _stopOverrunTicker();
        return;
      }
      if (player.processingState == ProcessingState.completed ||
          player.processingState == ProcessingState.idle) {
        _stopOverrunTicker();
        return;
      }
      if (!player.playing || player.processingState != ProcessingState.ready) {
        return;
      }

      final rawPos = player.position;
      // Si el usuario retrocedió manualmente lejos del tope estimado, salir del modo overrun.
      if (_isInIosOverrun &&
          _reportedPlayerDuration > Duration.zero &&
          rawPos < _reportedPlayerDuration - const Duration(seconds: 2)) {
        _isInIosOverrun = false;
        _stopOverrunTicker();
        return;
      }

      if (rawPos > state.position) {
        _lastRawPlayerPos = rawPos;
        _lastEmittedPos = rawPos;
        final nextDur = computeEffectiveDuration(
          reportedDuration: _reportedPlayerDuration,
          currentPosition: rawPos,
          knownTrueDuration: _currentAudioUrl != null
              ? _knownTrueDurations[_currentAudioUrl!]
              : null,
        );
        state = state.copyWith(position: rawPos, duration: nextDur);
      } else if (rawPos <= _lastRawPlayerPos &&
          _reportedPlayerDuration > Duration.zero &&
          rawPos >= _reportedPlayerDuration - const Duration(milliseconds: 600)) {
        // `just_audio` bloqueó la posición en el estimado corto de Apple, pero sigue sonando.
        _isInIosOverrun = true;
        final nextPos = state.position + const Duration(milliseconds: 500);
        _lastEmittedPos = nextPos;
        final nextDur = computeEffectiveDuration(
          reportedDuration: _reportedPlayerDuration,
          currentPosition: nextPos,
          knownTrueDuration: _currentAudioUrl != null
              ? _knownTrueDurations[_currentAudioUrl!]
              : null,
        );
        state = state.copyWith(position: nextPos, duration: nextDur);
      } else {
        _lastRawPlayerPos = rawPos;
      }
    });
  }

  Future<Duration?> _loadKnownTrueDuration(String url) async {
    final cached = _knownTrueDurations[url];
    if (cached != null) return cached;
    try {
      final prefs = await SharedPreferences.getInstance();
      final ms = prefs.getInt('$_trueDurationPrefPrefix${url.hashCode}');
      if (ms != null && ms > 0) {
        final d = Duration(milliseconds: ms);
        _knownTrueDurations[url] = d;
        return d;
      }
    } catch (_) {}
    return null;
  }

  Future<void> _saveKnownTrueDuration(String url, Duration duration) async {
    if (duration <= Duration.zero) return;
    final previous = _knownTrueDurations[url];
    if (previous != null && previous >= duration) return;
    _knownTrueDurations[url] = duration;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        '$_trueDurationPrefPrefix${url.hashCode}',
        duration.inMilliseconds,
      );
    } catch (_) {}
  }

  /// Sincroniza el estado reactivo con el reproductor nativo
  /// garantizando que el botón de play/pause refleje fielmente si hay audio saliendo.
  void _syncWithHardwarePlayer() {
    final player = _player;
    if (player == null) {
      if (state.isPlaying) {
        state = state.copyWith(isPlaying: false, isLoading: false);
      }
      return;
    }

    final isActuallyPlaying = player.playing &&
        player.processingState == ProcessingState.ready;

    final isLoading = player.processingState == ProcessingState.loading ||
        (player.playing && player.processingState == ProcessingState.buffering);

    if (state.isPlaying != isActuallyPlaying || state.isLoading != isLoading) {
      debugPrint(
          '>>> [GlobalAudio] Sincronización con hardware nativo: playing=$isActuallyPlaying, loading=$isLoading');
      state = state.copyWith(
        isPlaying: isActuallyPlaying,
        isLoading: isLoading,
      );
    }
  }

  void _cleanup() {
    _cleanupSubscriptions();
    try {
      _player?.stop();
      _player?.dispose();
    } catch (_) {}
    _player = null;
    _persistentPlayerInstance = null;
  }

  void _cleanupSubscriptions() {
    _stopOverrunTicker();
    _playerStateSub?.cancel();
    _playerStateSub = null;
    _durationSub?.cancel();
    _durationSub = null;
    _positionSub?.cancel();
    _positionSub = null;
    _interruptionSub?.cancel();
    _interruptionSub = null;
    _becomingNoisySub?.cancel();
    _becomingNoisySub = null;
  }

  /// Inicializa de forma perezosa una ÚNICA instancia persistente de AudioPlayer
  /// para evitar saturar los canales de hardware nativos de Android/iOS (AudioTrack limit en Android OS).
  AudioPlayer _getOrCreatePlayer() {
    if (_player != null) return _player!;

    final player = AudioPlayer();
    _player = player;
    _persistentPlayerInstance = player;

    _cleanupSubscriptions();

    _playerStateSub = player.playerStateStream.listen((ps) {
      final isActuallyPlaying =
          ps.playing && ps.processingState == ProcessingState.ready;
      final loading = ps.processingState == ProcessingState.loading ||
          (ps.playing && ps.processingState == ProcessingState.buffering);

      if (ps.processingState == ProcessingState.completed) {
        final finalActualDuration =
            state.position > state.duration ? state.position : state.duration;
        final activeUrl = _currentAudioUrl;
        if (activeUrl != null &&
            _reportedPlayerDuration > Duration.zero &&
            finalActualDuration >
                _reportedPlayerDuration + const Duration(seconds: 2)) {
          _saveKnownTrueDuration(activeUrl, finalActualDuration);
        }
        _stopOverrunTicker();
        _isInIosOverrun = false;
        _lastEmittedPos = Duration.zero;
        _lastRawPlayerPos = Duration.zero;

        if (state.isLooping) {
          player.seek(Duration.zero);
          player.play();
        } else {
          player.pause();
          player.seek(Duration.zero);
          state = state.copyWith(
            isPlaying: false,
            isLoading: false,
            position: Duration.zero,
            duration: finalActualDuration,
          );
        }
      } else {
        if (!isActuallyPlaying) {
          _stopOverrunTicker();
        } else if (_isInIosOverrun) {
          _startOverrunTicker(player);
        }
        // En estado idle/stopped o sin audio cargado, isPlaying es false
        state = state.copyWith(
          isPlaying: isActuallyPlaying,
          isLoading: loading,
        );
      }
    });

    _durationSub = player.durationStream.listen((d) {
      if (d != null) {
        _reportedPlayerDuration = d;
        final knownTrue = _currentAudioUrl != null
            ? _knownTrueDurations[_currentAudioUrl!]
            : null;
        final effective = computeEffectiveDuration(
          reportedDuration: d,
          currentPosition: state.position,
          knownTrueDuration: knownTrue,
        );
        state = state.copyWith(duration: effective);
      }
    });

    _lastEmittedPos = Duration.zero;
    _positionSub = player.positionStream.listen((p) {
      // Si estamos en modo overrun (Apple AVPlayer subestimó la duración de un MP3 VBR
      // y just_audio congeló `p` en ese tope), ignoramos el valor congelado salvo que
      // el usuario haya retrocedido manualmente.
      if (_isInIosOverrun) {
        if (_reportedPlayerDuration > Duration.zero &&
            p < _reportedPlayerDuration - const Duration(seconds: 2)) {
          _isInIosOverrun = false;
          _stopOverrunTicker();
        } else {
          return;
        }
      }

      // Al acercarnos al tope estimado por la plataforma mientras sigue reproduciendo,
      // activamos el vigilante de overrun para continuar sin congelar el mini reproductor.
      if (_reportedPlayerDuration > Duration.zero &&
          p >= _reportedPlayerDuration - const Duration(milliseconds: 600) &&
          player.playing &&
          player.processingState == ProcessingState.ready) {
        _startOverrunTicker(player);
      }

      // Throttling a 500ms para mantener el scroll a 120 FPS
      if ((p - _lastEmittedPos).abs() >= const Duration(milliseconds: 500) ||
          p == Duration.zero) {
        _lastEmittedPos = p;
        final knownTrue = _currentAudioUrl != null
            ? _knownTrueDurations[_currentAudioUrl!]
            : null;
        final effectiveDuration = computeEffectiveDuration(
          reportedDuration:
              _reportedPlayerDuration > Duration.zero ? _reportedPlayerDuration : state.duration,
          currentPosition: p,
          knownTrueDuration: knownTrue,
        );
        state = state.copyWith(position: p, duration: effectiveDuration);
      }
    });

    // Gestión de interrupciones de audio nativas (llamadas telefónicas, Siri, desconexión de auriculares)
    if (!kIsWeb) {
      AudioSession.instance.then((session) {
        _interruptionSub?.cancel();
        _interruptionSub = session.interruptionEventStream.listen((event) {
          if (event.begin) {
            switch (event.type) {
              case AudioInterruptionType.duck:
                break;
              case AudioInterruptionType.pause:
              case AudioInterruptionType.unknown:
                pause();
                break;
            }
          } else {
            _syncWithHardwarePlayer();
          }
        });

        _becomingNoisySub?.cancel();
        _becomingNoisySub = session.becomingNoisyEventStream.listen((_) {
          debugPrint(
              '>>> [GlobalAudio] Auriculares desconectados (Becoming Noisy): pausando audio automáticamente');
          pause();
        });
      }).catchError((e) {
        debugPrint('>>> [GlobalAudio] Advertencia configurando AudioSession: $e');
      });
    }

    return player;
  }

  Future<String> _getLocalAudioPath(String url) async {
    if (kIsWeb) return '';
    try {
      final dir = await getApplicationDocumentsDirectory();
      final hash = url.hashCode.toString();
      String ext = 'mp3';
      final uri = Uri.parse(url);
      final decodedPath = Uri.decodeComponent(uri.path);
      if (decodedPath.contains('.')) {
        final possibleExt = decodedPath.split('.').last.toLowerCase();
        if (['mp3', 'm4a', 'aac', 'wav', 'ogg', 'flac'].contains(possibleExt)) {
          ext = possibleExt;
        }
      }
      return '${dir.path}/hymn_audio_$hash.$ext';
    } catch (_) {
      return '';
    }
  }

  Future<void> playHymn(Hymn hymn, {Duration? startPosition}) async {
    if (hymn.audioUrl.trim().isEmpty) return;

    final url = hymn.audioUrl.trim();

    // 1. Si es exactamente el mismo canto y URL, alternar según el estado real del hardware
    if (_player != null &&
        _currentAudioUrl == url &&
        _player?.audioSource != null &&
        state.hymn?.id == hymn.id &&
        state.hymn?.collection == hymn.collection) {
      state = state.copyWith(isVisible: true);
      final isActuallyPlaying = _player!.playing &&
          _player!.processingState == ProcessingState.ready;
      if (isActuallyPlaying) {
        await pause();
      } else {
        await resume();
      }
      return;
    }

    // 2. Token de sesión incremental: invalida en seco cualquier solicitud previa que siga volando
    final currentSession = ++_activeSessionId;
    final initialPos = startPosition ?? Duration.zero;
    _resetOverrunState();
    _lastEmittedPos = initialPos;

    final cachedTrueDuration = await _loadKnownTrueDuration(url);
    if (_activeSessionId != currentSession) return;

    // 3. Notificar inmediatamente a la UI del nuevo canto y poner en estado de carga
    state = state.copyWith(
      hymn: hymn,
      isLoading: true,
      isPlaying: false,
      isVisible: true,
      position: initialPos,
      duration: cachedTrueDuration ?? Duration.zero,
      clearErrorMessage: true,
    );

    try {
      final player = _getOrCreatePlayer();

      // Detener audio anterior en el mismo reproductor sin destruirlo ni matar los canales nativos
      await player.stop();

      // Si el usuario ya tocó otro canto mientras se detenía el anterior, abortar de inmediato
      if (_activeSessionId != currentSession) return;

      _currentAudioUrl = url;

      if (state.isLooping) {
        await player.setLoopMode(LoopMode.one);
      }

      if (_activeSessionId != currentSession) return;

      // 4. Carga segura del audio (Local vs Streaming Directo) con timeout de seguridad
      Duration? loadedDuration;
      if (kIsWeb) {
        loadedDuration =
            await player.setUrl(url).timeout(const Duration(seconds: 14));
      } else {
        final localPath = await _getLocalAudioPath(url);
        final file = localPath.isNotEmpty ? File(localPath) : null;
        if (file != null && await file.exists()) {
          debugPrint(
              '>>> [GlobalAudio] Reproduciendo desde caché local: $localPath');
          loadedDuration = await player.setFilePath(localPath);
        } else {
          debugPrint(
              '>>> [GlobalAudio] Streaming directo nativo desde URL: $url');
          loadedDuration = await player
              .setAudioSource(
                AudioSource.uri(Uri.parse(url)),
                preload: true,
              )
              .timeout(const Duration(seconds: 14));
        }
      }

      // Si otra solicitud superó a esta durante la conexión de red, descartar en silencio
      if (_activeSessionId != currentSession) return;

      if (loadedDuration != null) {
        _reportedPlayerDuration = loadedDuration;
      }

      final effectiveDur = computeEffectiveDuration(
        reportedDuration: _reportedPlayerDuration,
        currentPosition: initialPos,
        knownTrueDuration: cachedTrueDuration ?? _knownTrueDurations[url],
      );

      if (initialPos > Duration.zero) {
        await player.seek(initialPos);
      }

      state = state.copyWith(
        isLoading: false,
        duration: effectiveDur,
      );
      await player.play();
    } on TimeoutException {
      if (_activeSessionId == currentSession) {
        debugPrint('>>> [GlobalAudio] Timeout al conectar con el audio');
        _resetOverrunState();
        _currentAudioUrl = null;
        try {
          await _player?.stop();
        } catch (_) {}
        state = state.copyWith(
          isLoading: false,
          isPlaying: false,
          errorMessage: 'Tiempo de espera agotado al cargar audio',
        );
      }
    } catch (e) {
      if (_activeSessionId == currentSession) {
        debugPrint('>>> [GlobalAudio] Error al reproducir audio: $e');
        _resetOverrunState();
        _currentAudioUrl = null;
        try {
          await _player?.stop();
        } catch (_) {}
        state = state.copyWith(
          isLoading: false,
          isPlaying: false,
          errorMessage: 'Error al reproducir audio',
        );
      }
    }
  }

  Future<void> _reloadAudioSource(Hymn hymn, Duration seekPosition) async {
    final url = hymn.audioUrl.trim();
    if (url.isEmpty) return;

    final currentSession = ++_activeSessionId;
    _resetOverrunState();
    _lastEmittedPos = seekPosition;
    final cachedTrueDuration = await _loadKnownTrueDuration(url);
    if (_activeSessionId != currentSession) return;

    state = state.copyWith(isLoading: true, isPlaying: false, isVisible: true);

    try {
      final player = _getOrCreatePlayer();
      _currentAudioUrl = url;

      Duration? loadedDuration;
      if (kIsWeb) {
        loadedDuration =
            await player.setUrl(url).timeout(const Duration(seconds: 14));
      } else {
        final localPath = await _getLocalAudioPath(url);
        final file = localPath.isNotEmpty ? File(localPath) : null;
        if (file != null && await file.exists()) {
          loadedDuration = await player.setFilePath(localPath);
        } else {
          loadedDuration = await player
              .setAudioSource(
                AudioSource.uri(Uri.parse(url)),
                preload: true,
              )
              .timeout(const Duration(seconds: 14));
        }
      }

      if (_activeSessionId != currentSession) return;

      if (loadedDuration != null) {
        _reportedPlayerDuration = loadedDuration;
      }

      if (seekPosition > Duration.zero) {
        await player.seek(seekPosition);
      }

      final effectiveDur = computeEffectiveDuration(
        reportedDuration: _reportedPlayerDuration,
        currentPosition: seekPosition,
        knownTrueDuration: cachedTrueDuration ?? _knownTrueDurations[url],
      );

      state = state.copyWith(
        isLoading: false,
        isPlaying: true,
        position: seekPosition,
        duration: effectiveDur,
        clearErrorMessage: true,
      );
      await player.play();
    } catch (e) {
      if (_activeSessionId == currentSession) {
        debugPrint('>>> [GlobalAudio] Error en _reloadAudioSource: $e');
        state = state.copyWith(
          isLoading: false,
          isPlaying: false,
          errorMessage: 'Error al reanudar audio',
        );
      }
    }
  }

  Future<void> pause() async {
    _stopOverrunTicker();
    try {
      await _player?.pause();
    } catch (_) {}
    state = state.copyWith(isPlaying: false, isLoading: false);
  }

  Future<void> resume() async {
    final currentHymn = state.hymn;
    if (currentHymn == null) return;

    final player = _player;
    if (player == null || player.audioSource == null || _currentAudioUrl == null) {
      await _reloadAudioSource(currentHymn, state.position);
      return;
    }

    try {
      if (player.processingState == ProcessingState.completed) {
        _isInIosOverrun = false;
        _stopOverrunTicker();
        await player.seek(Duration.zero);
      } else if (player.processingState == ProcessingState.idle) {
        await _reloadAudioSource(currentHymn, state.position);
        return;
      }
      state = state.copyWith(isPlaying: true, isLoading: false, isVisible: true);
      if (_isInIosOverrun) {
        _startOverrunTicker(player);
      }
      await player.play();
    } catch (e) {
      debugPrint('>>> [GlobalAudio] Falló play() en resume, recargando socket en ${state.position}: $e');
      await _reloadAudioSource(currentHymn, state.position);
    }
  }

  Future<void> togglePlayPause() async {
    final player = _player;
    final isActuallyPlaying = player != null &&
        player.playing &&
        player.processingState == ProcessingState.ready;

    if (isActuallyPlaying) {
      await pause();
    } else {
      await resume();
    }
  }

  Future<void> seek(Duration pos) async {
    try {
      _stopOverrunTicker();
      _isInIosOverrun = false;
      await _player?.seek(pos);
      _lastEmittedPos = pos;
      _lastRawPlayerPos = pos;
      final effectiveDur = computeEffectiveDuration(
        reportedDuration: _reportedPlayerDuration > Duration.zero
            ? _reportedPlayerDuration
            : state.duration,
        currentPosition: pos,
        knownTrueDuration: _currentAudioUrl != null
            ? _knownTrueDurations[_currentAudioUrl!]
            : null,
      );
      state = state.copyWith(position: pos, duration: effectiveDur);
    } catch (_) {}
  }

  Future<void> seekRelative(Duration delta) async {
    final current = state.position;
    final total = state.duration;
    var target = current + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (total > Duration.zero && target > total) target = total;
    await seek(target);
  }

  Future<void> toggleLoop() async {
    final newLoop = !state.isLooping;
    state = state.copyWith(isLooping: newLoop);
    try {
      await _player?.setLoopMode(newLoop ? LoopMode.one : LoopMode.off);
    } catch (_) {}
  }

  Future<void> stopAndClose() async {
    _activeSessionId++; // Invalida cualquier solicitud en curso
    _resetOverrunState();
    _currentAudioUrl = null;
    try {
      await _player?.stop();
    } catch (_) {}
    state = const GlobalAudioState();
  }
}

final globalAudioProvider =
    NotifierProvider<GlobalAudioNotifier, GlobalAudioState>(
  GlobalAudioNotifier.new,
);

/// Señal ligera para indicar a HymnDetailScreen que salte de inmediato al canto en reproducción
/// (útil si el usuario deslizó a otro himno dentro del PageView y luego tocó el mini-reproductor).
class JumpToPlayingHymnSignalNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void trigger() => state = state + 1;
}

final jumpToPlayingHymnSignalProvider =
    NotifierProvider<JumpToPlayingHymnSignalNotifier, int>(
  JumpToPlayingHymnSignalNotifier.new,
);
