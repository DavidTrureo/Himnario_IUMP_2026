import 'dart:ui';
import 'dart:io';
import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart' hide PlayerState;
import 'package:firebase_storage/firebase_storage.dart';
import 'package:file_picker/file_picker.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform, compute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:share_plus/share_plus.dart';
import '../domain/hymn.dart';
import '../../../core/services/gemini_ai_service.dart';
import '../../../core/services/global_audio_service.dart';
import 'hymn_list_screen.dart';
import 'notation_provider.dart';
import 'presentation_screen.dart';
import 'package:youtube_player_flutter/youtube_player_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Type;
import '../../favorites/domain/favorites_notifier.dart';
import '../../setlists/presentation/setlists_provider.dart';
import '../../setlists/presentation/add_to_setlist_dialog.dart';
import '../../../core/services/chord_transposer_service.dart';
import '../../../core/services/local_hymn_storage_service.dart';
import '../../../core/services/cloud_user_sync_service.dart';
import 'widgets/chord_diagram_dialog.dart';
import 'widgets/visual_metronome_widget.dart';
import 'widgets/hymn_structure_toolbar.dart';
import '../../../core/widgets/app_music_icons.dart';
import '../../../core/services/hymn_pdf_service.dart';
import '../../../core/utils/web_window_helper.dart';
import 'widgets/sheet_music_viewer.dart';
import 'spinning_vinyl.dart';
import 'obs_remote_screen.dart';
import '../../history/presentation/recent_hymns_provider.dart';
// Notifier para controlar el tamaño de la letra
class FontSizeNotifier extends Notifier<double> {
  @override
  double build() => 18.0;

  void increase() {
    if (state < 40.0) state += 2.0;
  }

  void decrease() {
    if (state > 12.0) state -= 2.0;
  }

  void setFontSize(double val) {
    state = val.clamp(14.0, 32.0);
  }
}

final fontSizeProvider = NotifierProvider<FontSizeNotifier, double>(() {
  return FontSizeNotifier();
});

final ignoredDuplicatePairsProvider = FutureProvider<Set<String>>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  final list = prefs.getStringList('ignored_duplicate_pairs') ?? [];
  return list.toSet();
});

String _normalizeTitleFast(String title) {
  return title
      .toLowerCase()
      .replaceAll('á', 'a')
      .replaceAll('é', 'e')
      .replaceAll('í', 'i')
      .replaceAll('ó', 'o')
      .replaceAll('ú', 'u')
      .replaceAll('ü', 'u')
      .replaceAll('ñ', 'n')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');
}

String _cleanLyricsFast(String lyrics) {
  return lyrics
      .replaceAll(RegExp(r'\[[^\]]*\]'), '')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-záéíóúñ0-9]'), '');
}

/// Worker top-level ejecutado en isolate secundario (`compute`) para detectar cantos similares
/// en O(L) con bolsa de bigramas por entero, sin bloquear jamás el hilo principal de UI.
String? _findSimilarHymnWorker(Map<String, dynamic> args) {
  final String currentKey = args['currentKey'] as String;
  final String currentTitle = args['currentTitle'] as String;
  final String currentLyrics = args['currentLyrics'] as String;
  final List<dynamic> candidates = args['candidates'] as List<dynamic>;
  final Set<String> ignoredPairs = (args['ignoredPairs'] as List<dynamic>).cast<String>().toSet();

  final normTitle1 = _normalizeTitleFast(currentTitle);
  final clean1 = _cleanLyricsFast(currentLyrics);
  final len1 = currentLyrics.length;

  Map<int, int>? bag1;
  int totalBigrams1 = 0;

  Map<int, int> getBag1() {
    if (bag1 != null) return bag1!;
    final m = <int, int>{};
    if (clean1.length >= 2) {
      totalBigrams1 = clean1.length - 1;
      for (int i = 0; i < totalBigrams1; i++) {
        final code = (clean1.codeUnitAt(i) << 16) | clean1.codeUnitAt(i + 1);
        m[code] = (m[code] ?? 0) + 1;
      }
    }
    bag1 = m;
    return m;
  }

  for (final raw in candidates) {
    final item = raw as List<dynamic>;
    final key2 = item[0] as String;
    if (key2 == currentKey) continue;
    if (ignoredPairs.contains('${currentKey}_$key2') || ignoredPairs.contains('${key2}_$currentKey')) {
      continue;
    }

    final title2 = item[1] as String;
    final lyrics2 = item[2] as String;

    // 1. Coincidencia exacta de título normalizado (súper rápido)
    if (normTitle1.length > 3 && normTitle1 == _normalizeTitleFast(title2)) {
      return key2;
    }

    // 2. Pre-filtro rápido por diferencia de longitud (>35%)
    final len2 = lyrics2.length;
    final maxLen = len1 > len2 ? len1 : len2;
    final minLen = len1 < len2 ? len1 : len2;
    if (maxLen == 0 || minLen < maxLen * 0.65) continue;

    // 3. Similitud de Dice O(L) sobre bigramas empaquetados en int
    final clean2 = _cleanLyricsFast(lyrics2);
    if (clean1.isEmpty || clean2.isEmpty) continue;
    if (clean1 == clean2) return key2;
    if (clean1.length < 2 || clean2.length < 2) continue;

    final b1 = getBag1();
    final totalBigrams2 = clean2.length - 1;
    final remaining = Map<int, int>.from(b1);
    int intersection = 0;
    for (int i = 0; i < totalBigrams2; i++) {
      final code = (clean2.codeUnitAt(i) << 16) | clean2.codeUnitAt(i + 1);
      final count = remaining[code];
      if (count != null && count > 0) {
        intersection++;
        remaining[code] = count - 1;
      }
    }

    final similarity = (2.0 * intersection) / (totalBigrams1 + totalBigrams2);
    if (similarity >= 0.8) {
      return key2;
    }
  }
  return null;
}

class HymnDetailScreen extends ConsumerStatefulWidget {
  final String hymnId;
  final bool fromSetlist;

  const HymnDetailScreen({
    super.key,
    required this.hymnId,
    this.fromSetlist = false,
  });

  static AudioPlayer? _activeGlobalAudioPlayer;

  /// Detiene y limpia cualquier reproducción de audio activa en la aplicación.
  static void stopGlobalAudio() {
    GlobalAudioNotifier.stopActiveGlobalAudio();
    final player = _activeGlobalAudioPlayer;
    if (player != null) {
      try {
        player.stop();
        player.dispose();
      } catch (_) {}
      _activeGlobalAudioPlayer = null;
    }
  }

  @override
  ConsumerState<HymnDetailScreen> createState() => _HymnDetailScreenState();
}

class _HymnDetailScreenState extends ConsumerState<HymnDetailScreen> {
  PageController? _pageController;
  int? _currentIndex;
  List<Hymn> _sortedHymns = [];
  bool _initialized = false;
  int _transposeOffset = 0;
  bool _showChords = true;
  String _notation = 'spanish';
  bool _showControlPanel = false; // Oculto por defecto para no tapar las letras
  bool _showMetronome = false; // Metrónomo visual silencioso
  bool _metronomeTop = true;
  bool _metronomeVertical = false;

  // Modo Atril / Culto (Pantalla limpia sin distracciones)
  static const List<double> _atrilScrollSpeeds = [
    0.2,
    0.3,
    0.5,
    0.7,
    1.0,
    1.5,
    2.0,
  ];

  static String _getAtrilScrollSpeedLabel(double spd) {
    if ((spd - 0.2).abs() < 0.01) return 'Ultra lenta (Adagio)';
    if ((spd - 0.3).abs() < 0.01) return 'Muy lenta';
    if ((spd - 0.5).abs() < 0.01) return 'Lenta suave';
    if ((spd - 0.7).abs() < 0.01) return 'Lenta moderada';
    if ((spd - 1.0).abs() < 0.01) return 'Normal (1.0x)';
    if ((spd - 1.5).abs() < 0.01) return 'Rápida (1.5x)';
    if ((spd - 2.0).abs() < 0.01) return 'Muy rápida (2.0x)';
    return '${spd}x';
  }

  bool _isAtrilMode = false;
  bool _isAtrilControlsMinimized = false;
  Timer? _atrilAutoScrollTimer;
  bool _isAtrilAutoScrolling = false;
  double _atrilScrollSpeed = 1.0;

  // Modo de vista: 'texto' o 'partitura'
  String _viewMode = 'texto';

  YoutubePlayerController? _youtubeController;
  String? _activeYoutubeKey;
  StreamSubscription? _youtubeSubscription;
  bool _isYoutubePlaying = false;
  GlobalKey? _activeYoutubeGlobalKey;
  final Map<int, ScrollController> _pageScrollControllers = {};
  bool _lockSwipe = false;
  bool _isVerticalDragging = false;
  int _lastVerticalDragAtMs = 0;
  Drag? _pageDrag;
  ScrollHoldController? _pageHold;

  ScrollController _scrollControllerForIndex(int index) {
    return _pageScrollControllers.putIfAbsent(index, ScrollController.new);
  }

  ScrollController? get _activeScrollController {
    final idx = _currentIndex;
    if (idx == null) return null;
    return _pageScrollControllers[idx];
  }

  void _prunePageScrollControllers(int activeIndex) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final toRemove = <int>[];
      _pageScrollControllers.forEach((index, controller) {
        if ((index - activeIndex).abs() > 3 && !controller.hasClients) {
          controller.dispose();
          toRemove.add(index);
        }
      });
      for (final idx in toRemove) {
        _pageScrollControllers.remove(idx);
      }
    });
  }

  void _resetPageScrollControllers() {
    for (final controller in _pageScrollControllers.values) {
      controller.dispose();
    }
    _pageScrollControllers.clear();
  }



  String _youtubeKeyFor(Hymn hymn, String videoId) =>
      '${hymn.collection}-${hymn.id}:$videoId';

  void _disposeYoutubePlayer({bool notify = true}) {
    _youtubeSubscription?.cancel();
    _youtubeSubscription = null;
    final controller = _youtubeController;
    final hadActive = controller != null || _activeYoutubeKey != null;
    _youtubeController = null;
    _activeYoutubeKey = null;
    _isYoutubePlaying = false;
    _activeYoutubeGlobalKey = null;
    if (controller != null) {
      try {
        controller.close();
      } catch (_) {}
    }
    if (notify && hadActive && mounted) {
      setState(() {});
    }
  }

  void _activateYoutubePlayer(Hymn hymn, String videoId) {
    final targetKey = _youtubeKeyFor(hymn, videoId);
    if (_activeYoutubeKey == targetKey && _youtubeController != null) {
      return;
    }

    // Detener y cerrar el reproductor de audio global para evitar superposiciones y colisiones sonoras
    try {
      ref.read(globalAudioProvider.notifier).stopAndClose();
    } catch (_) {}

    _disposeYoutubePlayer(notify: false);
    try {
      final controller = YoutubePlayerController.fromVideoId(
        videoId: videoId,
        autoPlay: true,
        params: const YoutubePlayerParams(showControls: true, mute: false),
      );
      _youtubeController = controller;
      _activeYoutubeKey = targetKey;
      _isYoutubePlaying = true;
      _activeYoutubeGlobalKey = GlobalKey();

      // Suscripción al estado de reproducción de YouTube: sincroniza audio global y estado visual
      _youtubeSubscription?.cancel();
      _youtubeSubscription = controller.stream.listen((value) {
        final isPlaying = value.playerState == PlayerState.playing;
        if (isPlaying) {
          try {
            ref.read(globalAudioProvider.notifier).stopAndClose();
          } catch (_) {}
        }
        if (mounted && _isYoutubePlaying != isPlaying) {
          setState(() {
            _isYoutubePlaying = isPlaying;
          });
        }
      });

      if (mounted) {
        setState(() {});
      }
    } catch (_) {
      _disposeYoutubePlayer(notify: false);
    }
  }

  final Map<String, List<String>> _blocksCache = {};
  List<Hymn>? _lastSyncedHymnsList;
  Timer? _similarityDebounceTimer;
  final Set<String> _inFlightSimilarityKeys = {};

  static final Map<String, Hymn?> _similarityCache = {};

  /// Devuelve el canto similar SOLO desde caché instantánea O(1).
  /// Si aún no se calculó para el canto activo, programa el cálculo en isolate secundario
  /// (350 ms después de detener el hojeo) para que abrir y deslizar cantos tome 0 ms en UI.
  Hymn? _getSimilarHymnCached(
    Hymn current,
    List<Hymn> allHymns,
    Set<String> ignoredPairs, {
    required bool isCurrentPage,
  }) {
    final key = '${current.collection}-${current.id}';
    if (_similarityCache.containsKey(key)) {
      final cached = _similarityCache[key];
      if (cached != null) {
        final pairKey2 = '${cached.collection}-${cached.id}';
        if (ignoredPairs.contains('${key}_$pairKey2') || ignoredPairs.contains('${pairKey2}_$key')) {
          _similarityCache[key] = null;
          return null;
        }
      }
      return cached;
    }

    if (isCurrentPage && !_inFlightSimilarityKeys.contains(key) && allHymns.isNotEmpty) {
      _scheduleAsyncSimilarityCheck(current, allHymns, ignoredPairs);
    }
    return null;
  }

  void _scheduleAsyncSimilarityCheck(
    Hymn current,
    List<Hymn> allHymns,
    Set<String> ignoredPairs,
  ) {
    final key = '${current.collection}-${current.id}';
    _similarityDebounceTimer?.cancel();
    _similarityDebounceTimer = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted || _similarityCache.containsKey(key) || _inFlightSimilarityKeys.contains(key)) {
        return;
      }
      // Verificar que el usuario siga en este canto (si ya deslizó a otro, no desperdiciar CPU)
      if (_currentIndex == null ||
          _currentIndex! >= _sortedHymns.length ||
          '${_sortedHymns[_currentIndex!].collection}-${_sortedHymns[_currentIndex!].id}' != key) {
        return;
      }

      _inFlightSimilarityKeys.add(key);
      try {
        final candidates = allHymns
            .map((h) => ['${h.collection}-${h.id}', h.title, h.lyrics])
            .toList(growable: false);
        final matchKey = await compute(_findSimilarHymnWorker, <String, dynamic>{
          'currentKey': key,
          'currentTitle': current.title,
          'currentLyrics': current.lyrics,
          'candidates': candidates,
          'ignoredPairs': ignoredPairs.toList(growable: false),
        });

        Hymn? matched;
        if (matchKey != null) {
          matched = allHymns
              .where((h) => '${h.collection}-${h.id}' == matchKey)
              .firstOrNull;
        }
        _similarityCache[key] = matched;
        if (mounted && matched != null) {
          setState(() {});
        }
      } catch (_) {
        _similarityCache[key] = null;
      } finally {
        _inFlightSimilarityKeys.remove(key);
      }
    });
  }

  List<String> _getMergedBlocksCached(String lyrics, int transposeOffset) {
    final cacheKey = '$transposeOffset|${lyrics.hashCode}|${lyrics.length}';
    final cached = _blocksCache[cacheKey];
    if (cached != null) {
      return cached;
    }
    final sanitized = Hymn.ensureHeadersOnOwnLine(lyrics);
    final transposedLyrics = Hymn.transposeLyrics(sanitized, transposeOffset);
    final computedBlocks = _getMergedBlocks(transposedLyrics);
    if (_blocksCache.length >= 12) {
      _blocksCache.remove(_blocksCache.keys.first);
    }
    _blocksCache[cacheKey] = computedBlocks;
    return computedBlocks;
  }

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _showChords = prefs.getBool('pref_show_chords') ?? true;
      _notation = prefs.getString('pref_chords_notation') ?? 'spanish';
      _lockSwipe = prefs.getBool('pref_lock_hymn_swipe') ?? false;
      final savedSpeed = prefs.getDouble('pref_atril_scroll_speed') ?? 1.0;
      _atrilScrollSpeed = _atrilScrollSpeeds.contains(savedSpeed) ? savedSpeed : 1.0;
    });
  }

  Future<void> _savePreferences() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('pref_show_chords', _showChords);
    await prefs.setString('pref_chords_notation', _notation);
    await prefs.setBool('pref_lock_hymn_swipe', _lockSwipe);
    await prefs.setDouble('pref_atril_scroll_speed', _atrilScrollSpeed);
  }

  Future<void> _saveLastViewedHymn(Hymn hymn) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_hymn_id', '${hymn.collection}-${hymn.id}');
      await prefs.setInt('last_hymn_time', DateTime.now().millisecondsSinceEpoch);
      CloudUserSyncService.recordHymnHistory(
        hymnKey: '${hymn.collection}-${hymn.id}',
        id: hymn.id,
        title: hymn.title,
        collection: hymn.collection,
      );
    } catch (_) {}
  }

  // ── Historial Inteligente de Cantados Recientemente ──
  Timer? _engagementTimer;
  bool _recordedInHistory = false;

  void _startEngagementTracking(Hymn hymn) {
    _engagementTimer?.cancel();
    _recordedInHistory = false;
    // Si el usuario permanece más de 25 segundos leyendo o cantando, se registra inteligentemente
    _engagementTimer = Timer(const Duration(seconds: 25), () {
      _recordCurrentHymnEngagement(hymn);
    });
  }

  void _recordCurrentHymnEngagement(Hymn hymn) {
    if (_recordedInHistory) return;
    _recordedInHistory = true;
    _engagementTimer?.cancel();

    final key = '${hymn.collection}-${hymn.id}';
    String tone = hymn.toneNote;
    if (_transposeOffset != 0 && tone.isNotEmpty) {
      try {
        tone = Hymn.transposeLyrics(tone, _transposeOffset).trim();
      } catch (_) {}
    }

    ref.read(recentHymnsProvider.notifier).recordHymn(key, tone: tone);
  }

  Future<void> _clearLastViewedHymn() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('last_hymn_id');
      await prefs.remove('last_hymn_time');
    } catch (_) {}
  }

  @override
  void dispose() {
    _pageHold?.cancel();
    _pageHold = null;
    _pageDrag?.cancel();
    _pageDrag = null;
    _resetPageScrollControllers();

    _stopAtrilAutoScroll();
    _engagementTimer?.cancel();
    _similarityDebounceTimer?.cancel();
    if (_isAtrilMode) {
      try {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      } catch (_) {}
    }
    _pageController?.dispose();
    _disposeYoutubePlayer(notify: false);
    super.dispose();
  }

  void _toggleAtrilMode() {
    setState(() {
      _isAtrilMode = !_isAtrilMode;
      if (_isAtrilMode) {
        _showControlPanel = false;
        _isAtrilControlsMinimized = false;
        if (_currentIndex != null && _currentIndex! < _sortedHymns.length) {
          _recordCurrentHymnEngagement(_sortedHymns[_currentIndex!]);
        }
        try {
          WakelockPlus.enable();
        } catch (_) {}
        try {
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
        } catch (_) {}
      } else {
        _stopAtrilAutoScroll();
        _isAtrilAutoScrolling = false;
        try {
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        } catch (_) {}
      }
    });
  }

  void _toggleAtrilAutoScroll() {
    setState(() {
      _isAtrilAutoScrolling = !_isAtrilAutoScrolling;
      if (_isAtrilAutoScrolling) {
        _startAtrilAutoScroll();
      } else {
        _stopAtrilAutoScroll();
      }
    });
  }

  void _startAtrilAutoScroll() {
    if (_currentIndex != null && _currentIndex! < _sortedHymns.length) {
      _recordCurrentHymnEngagement(_sortedHymns[_currentIndex!]);
    }
    _atrilAutoScrollTimer?.cancel();
    _atrilAutoScrollTimer = Timer.periodic(const Duration(milliseconds: 50), (timer) {
      final controller = _activeScrollController;
      if (controller != null && controller.hasClients) {
        if (controller.offset >= controller.position.maxScrollExtent) {
          _stopAtrilAutoScroll();
          if (mounted) setState(() => _isAtrilAutoScrolling = false);
          return;
        }
        final delta = 1.2 * _atrilScrollSpeed;
        controller.jumpTo((controller.offset + delta).clamp(0.0, controller.position.maxScrollExtent));
      }
    });
  }

  void _stopAtrilAutoScroll() {
    _atrilAutoScrollTimer?.cancel();
    _atrilAutoScrollTimer = null;
  }

  Future<void> _setAtrilScrollSpeed(double speed) async {
    setState(() {
      _atrilScrollSpeed = speed;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('pref_atril_scroll_speed', speed);
    } catch (_) {}
  }

  void _cycleAtrilScrollSpeed() {
    final currentIndex = _atrilScrollSpeeds.indexOf(_atrilScrollSpeed);
    final nextIndex = currentIndex == -1 ? 0 : (currentIndex + 1) % _atrilScrollSpeeds.length;
    _setAtrilScrollSpeed(_atrilScrollSpeeds[nextIndex]);
  }

  void _showAtrilSpeedSelectorModal(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);

    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final bottomInset = MediaQuery.of(ctx).padding.bottom;
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.82,
          ),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 16,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          padding: EdgeInsets.fromLTRB(20, 16, 20, 24 + bottomInset),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : Colors.black12,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.speed_rounded, color: theme.colorScheme.primary, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Velocidad de Autoscroll',
                          style: GoogleFonts.outfit(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                        Text(
                          'Toca para seleccionar el ritmo ideal para tu alabanza',
                          style: GoogleFonts.nunito(
                            fontSize: 12,
                            color: isDark ? Colors.white60 : Colors.black54,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Flexible(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: _atrilScrollSpeeds.map((spd) {
                      final isSelected = (_atrilScrollSpeed - spd).abs() < 0.01;
                      return InkWell(
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _setAtrilScrollSpeed(spd);
                        },
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          margin: const EdgeInsets.only(bottom: 6),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? theme.colorScheme.primary.withValues(alpha: 0.15)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isSelected
                                  ? theme.colorScheme.primary.withValues(alpha: 0.4)
                                  : (isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.05)),
                            ),
                          ),
                          child: Row(
                            children: [
                              Text(
                                '${spd}x',
                                style: GoogleFonts.outfit(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  color: isSelected ? theme.colorScheme.primary : theme.colorScheme.onSurface,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  _getAtrilScrollSpeedLabel(spd),
                                  style: GoogleFonts.nunito(
                                    fontSize: 13.5,
                                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                    color: isSelected
                                        ? theme.colorScheme.primary
                                        : (isDark ? Colors.white70 : Colors.black87),
                                  ),
                                ),
                              ),
                              if (isSelected)
                                Icon(Icons.check_circle_rounded, color: theme.colorScheme.primary, size: 20),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _scrollDownByHalfPage() {
    final controller = _activeScrollController;
    if (controller != null && controller.hasClients) {
      final viewportHeight = controller.position.viewportDimension;
      final offset = controller.offset + (viewportHeight * 0.85); // 85% de la pantalla
      controller.animateTo(
        offset.clamp(0.0, controller.position.maxScrollExtent),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _scrollUpByHalfPage() {
    final controller = _activeScrollController;
    if (controller != null && controller.hasClients) {
      final viewportHeight = controller.position.viewportDimension;
      final offset = controller.offset - (viewportHeight * 0.85);
      controller.animateTo(
        offset.clamp(0.0, controller.position.maxScrollExtent),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _goToAdjacentHymn(int delta) {
    final idx = _currentIndex;
    final controller = _pageController;
    if (idx == null || controller == null || !controller.hasClients) return;
    final target = (idx + delta).clamp(0, _sortedHymns.length - 1);
    if (target == idx) return;
    controller.animateToPage(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis == Axis.vertical) {
      if (notification is ScrollStartNotification) {
        if (notification.dragDetails != null) {
          _isVerticalDragging = true;
          _lastVerticalDragAtMs = DateTime.now().millisecondsSinceEpoch;
        }
      } else if (notification is ScrollUpdateNotification) {
        if (notification.dragDetails != null) {
          _isVerticalDragging = true;
          _lastVerticalDragAtMs = DateTime.now().millisecondsSinceEpoch;
        } else if (_isVerticalDragging) {
          _isVerticalDragging = false;
          _lastVerticalDragAtMs = DateTime.now().millisecondsSinceEpoch;
        }
      } else if (notification is ScrollEndNotification) {
        if (_isVerticalDragging) {
          _isVerticalDragging = false;
          _lastVerticalDragAtMs = DateTime.now().millisecondsSinceEpoch;
        }
      }
    }
    return false;
  }

  bool _canStartHorizontalSwipe() {
    if (_lockSwipe || _sortedHymns.length <= 1) return false;
    if (_isVerticalDragging) return false;
    final elapsed = DateTime.now().millisecondsSinceEpoch - _lastVerticalDragAtMs;
    return elapsed > 200;
  }

  void _handlePageDragDown(DragDownDetails details) {
    if (_pageController == null || !_pageController!.hasClients) return;
    _pageDrag = null;
    _pageHold = _pageController!.position.hold(() {
      _pageHold = null;
    });
  }

  void _handlePageDragStart(DragStartDetails details) {
    if (_pageController == null || !_pageController!.hasClients) return;
    _pageDrag = _pageController!.position.drag(details, () {
      _pageDrag = null;
    });
    _pageHold = null;
  }

  void _handlePageDragUpdate(DragUpdateDetails details) {
    _pageDrag?.update(details);
  }

  void _handlePageDragEnd(DragEndDetails details) {
    _pageDrag?.end(details);
    _pageDrag = null;
  }

  void _handlePageDragCancel() {
    _pageHold?.cancel();
    _pageHold = null;
    _pageDrag?.cancel();
    _pageDrag = null;
  }

  @override
  void didUpdateWidget(covariant HymnDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hymnId != widget.hymnId) {
      _pageHold?.cancel();
      _pageHold = null;
      _pageDrag?.cancel();
      _pageDrag = null;
      _initialized = false;
      final allHymnsAsync = ref.read(allHymnsGlobalProvider);
      final hymns = allHymnsAsync.whenOrNull(data: (d) => d);
      if (hymns != null) {
        _initializeHymns(hymns);
      }
    }
  }

  void _initializeHymns(List<Hymn> hymns) {
    if (_initialized) return;
    final parts = widget.hymnId.split('-');
    final collectionParam = parts.length > 1 ? parts[0] : 'iump';
    final idString = parts.length > 1 ? parts.sublist(1).join('-') : widget.hymnId;
    final id = int.tryParse(idString) ?? 0;

    // Buscar el canto objetivo de manera precisa
    Hymn? targetHymn = hymns.where((h) => h.collection == collectionParam && h.id == id).firstOrNull;
    if (targetHymn == null && parts.length == 1) {
      // Fallback: buscar en cualquier colección por ID solo cuando no se indicó colección explícita
      targetHymn = hymns.where((h) => h.id == id).firstOrNull;
    }

    // Si aún no está cargado el canto (ej: Firestore aún descargando datos en segundo plano),
    // NO inicializamos en la página 0 a ciegas para evitar mostrar una letra que no corresponde.
    if (targetHymn == null) {
      return;
    }

    final effectiveCollection = targetHymn.collection;
    final activeSetlist = widget.fromSetlist ? ref.read(activeSetlistProvider) : null;

    List<Hymn> newSortedHymns = [];

    if (widget.fromSetlist && activeSetlist != null) {
      for (final hId in activeSetlist.hymnIds) {
        final hParts = hId.split('-');
        final hCol = hParts[0];
        final hIdNum = int.tryParse(hParts.sublist(1).join('-')) ?? 0;
        final matching = hymns.where((h) => h.collection == hCol && h.id == hIdNum).firstOrNull;
        if (matching != null) {
          newSortedHymns.add(matching);
        }
      }
    }

    // Si no venimos de un repertorio o el setlist no contiene el canto buscado, cargar la colección completa
    if (newSortedHymns.isEmpty || !newSortedHymns.any((h) => h.collection == effectiveCollection && h.id == targetHymn!.id)) {
      newSortedHymns = hymns.where((h) => h.collection == effectiveCollection).toList();
      if (effectiveCollection == 'iump') {
        newSortedHymns.sort((a, b) => a.id.compareTo(b.id));
      } else {
        newSortedHymns.sort((a, b) => a.title.compareTo(b.title));
      }
    }

    final targetIndex = newSortedHymns.indexWhere((h) => h.collection == effectiveCollection && h.id == targetHymn!.id);

    if (targetIndex != -1) {
      _sortedHymns = newSortedHymns;
      final wasDifferent = _currentIndex != targetIndex;
      _currentIndex = targetIndex;

      if (_pageController == null) {
        _pageController = PageController(initialPage: targetIndex);
      } else if (_pageController!.hasClients) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_pageController != null && _pageController!.hasClients) {
            if (_pageController!.page?.round() != targetIndex) {
              _pageController!.jumpToPage(targetIndex);
            }
          }
        });
      } else {
        _pageController = PageController(initialPage: targetIndex);
      }

      _initialized = true;
      _lastSyncedHymnsList = hymns;
      final currentH = _sortedHymns[targetIndex];
      _saveLastViewedHymn(currentH);
      _startEngagementTracking(currentH);
      if (wasDifferent) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _disposeYoutubePlayer();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final allHymnsAsync = ref.watch(allHymnsGlobalProvider);
    final fontSize = ref.watch(fontSizeProvider);
    final favorites = ref.watch(favoritesProvider);
    final theme = Theme.of(context);
    final adminMode = ref.watch(adminModeProvider);
    final isDark = theme.brightness == Brightness.dark;
    final dbStatus = ref.watch(databaseStatusProvider);
    final notation = ref.watch(notationProvider);

    // Sincronización bidireccional: si el usuario reanuda el audio global, pausar YouTube para evitar conflicto
    ref.listen<bool>(globalAudioProvider.select((s) => s.isPlaying), (previous, isPlaying) {
      if (isPlaying && _youtubeController != null) {
        try {
          _youtubeController?.pauseVideo();
        } catch (_) {}
      }
    });

    // Si el usuario toca el mini-reproductor después de haber deslizado a otro canto en PageView,
    // regresar inmediatamente a la página del canto que está sonando.
    ref.listen<int>(jumpToPlayingHymnSignalProvider, (previous, next) {
      final playingHymn = ref.read(globalAudioProvider).hymn;
      if (playingHymn == null || !mounted) return;
      final existingIdx = _sortedHymns.indexWhere(
        (h) => h.collection == playingHymn.collection && h.id == playingHymn.id,
      );
      if (existingIdx != -1) {
        if (_currentIndex != existingIdx) {
          setState(() {
            _currentIndex = existingIdx;
            _transposeOffset = 0;
          });
          if (_pageController != null && _pageController!.hasClients) {
            _pageController!.jumpToPage(existingIdx);
          }
        }
      }
    });

    // Usar datos previos durante la recarga para evitar pantalla en blanco
    final hymns = allHymnsAsync.whenOrNull(data: (d) => d);

    // Si nunca se han cargado datos, mostrar estados de carga/error
    if (hymns == null) {
      return allHymnsAsync.when(
        data: (_) => const SizedBox.shrink(), // no debería llegar aquí
        loading: () => const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
        error: (e, s) => Scaffold(
          body: Center(child: Text('Error: $e')),
        ),
      );
    }

    _initializeHymns(hymns);

    // Actualizar los datos de los himnos en la lista ordenada SOLO cuando la lista global realmente cambió,
    // usando un mapa O(1) en lugar de un doble bucle O(N*M) para mantener el hojeo a 60/120 FPS.
    if (_initialized && !identical(_lastSyncedHymnsList, hymns)) {
      _lastSyncedHymnsList = hymns;
      final byKey = <String, Hymn>{
        for (final h in hymns) '${h.collection}-${h.id}': h,
      };
      for (int i = 0; i < _sortedHymns.length; i++) {
        final old = _sortedHymns[i];
        final updated = byKey['${old.collection}-${old.id}'];
        if (updated != null && updated != old) {
          _sortedHymns[i] = updated;
        }
      }
      if (_currentIndex != null &&
          _sortedHymns.isNotEmpty &&
          _currentIndex! >= _sortedHymns.length) {
        _currentIndex = _sortedHymns.length - 1;
      }
    }

    if (_sortedHymns.isEmpty || _currentIndex == null || _pageController == null) {
      final bool isDefinitelyMissing =
          hymns.isNotEmpty && !allHymnsAsync.isLoading && !allHymnsAsync.isRefreshing;

      return Scaffold(
        appBar: AppBar(
          title: Text(
            isDefinitelyMissing ? 'Alabanza no disponible' : 'Cargando alabanza...',
            style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
          ),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded),
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/home');
              }
            },
          ),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (isDefinitelyMissing) ...[
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.music_off_rounded,
                      size: 52,
                      color: Colors.amber,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Esta alabanza ya no está disponible',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.outfit(fontSize: 19, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Es posible que haya sido eliminada o movida del catálogo oficial por el administrador.',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.nunito(
                      fontSize: 14,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/home');
                      }
                    },
                    icon: const Icon(Icons.arrow_back_rounded),
                    label: const Text('Volver atrás'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ] else ...[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 18),
                  Text(
                    'Cargando alabanza...',
                    style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 20),
                  TextButton.icon(
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/home');
                      }
                    },
                    icon: const Icon(Icons.home_outlined),
                    label: const Text('Volver al inicio'),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    final hymn = _sortedHymns[_currentIndex!];
    final isFavorite = favorites.contains('${hymn.collection}-${hymn.id}');

    final activeSetlist = widget.fromSetlist ? ref.watch(activeSetlistProvider) : null;
    final bool isViewingInSetlist = widget.fromSetlist &&
        activeSetlist != null &&
        activeSetlist.hymnIds.contains('${hymn.collection}-${hymn.id}');

    final String moduleBadgeText = isViewingInSetlist
        ? '📋 MODO CULTO • ${activeSetlist!.title}'
        : (hymn.collection == 'iump' 
            ? '🏛️ HIMNARIO IUMP' 
            : (hymn.collection == 'especiales' ? '✨ ALABANZAS ESPECIALES' : '🔥 COROS DE AVIVAMIENTO'));

    return PopScope(
      canPop: !_isAtrilMode,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          _clearLastViewedHymn();
          return;
        }
        if (_isAtrilMode) {
          _toggleAtrilMode();
        }
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent) {
            final key = event.logicalKey;
            // Pedales que envían Space, Enter, PageDown o ArrowDown -> Bajar media página
            if (key == LogicalKeyboardKey.space || 
                key == LogicalKeyboardKey.enter || 
                key == LogicalKeyboardKey.pageDown || 
                key == LogicalKeyboardKey.arrowDown) {
              _scrollDownByHalfPage();
              return KeyEventResult.handled;
            }
            // Pedales que envían PageUp o ArrowUp -> Subir media página
            if (key == LogicalKeyboardKey.pageUp || 
                key == LogicalKeyboardKey.arrowUp) {
              _scrollUpByHalfPage();
              return KeyEventResult.handled;
            }
            // Pedales que envían Izquierda/Derecha -> Cambiar himno (usando PageController)
            if (key == LogicalKeyboardKey.arrowLeft && _pageController != null) {
              _pageController!.previousPage(duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.arrowRight && _pageController != null) {
              _pageController!.nextPage(duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        child: Scaffold(
          extendBodyBehindAppBar: true,
          appBar: _isAtrilMode ? null : AppBar(
            elevation: 0,
            backgroundColor: Colors.transparent,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back_ios_new_rounded),
              onPressed: () {
                _clearLastViewedHymn();
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go('/home');
                }
              },
            ),
          flexibleSpace: ClipRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Container(
                decoration: BoxDecoration(
                  color: isDark 
                    ? theme.colorScheme.surface.withValues(alpha: 0.88) 
                    : Colors.white.withValues(alpha: 0.88),
                  border: Border(
                    bottom: BorderSide(
                      color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06),
                      width: 0.8,
                    ),
                  ),
                ),
              ),
            ),
          ),
          title: AutoScrollingAppBarTitle(
            badgeText: moduleBadgeText,
            titleText: hymn.collection == 'iump' ? 'Himno ${hymn.id} - ${hymn.title}' : hymn.title,
            primaryColor: theme.colorScheme.primary,
          ),
            actions: [
              _buildDatabaseStatusWidget(dbStatus, theme, isDark),

              if (hymn.audioUrl.isNotEmpty && !hymn.audioUrl.contains('youtube.com') && !hymn.audioUrl.contains('youtu.be'))
                IconButton(
                  icon: const Icon(Icons.cloud_download_rounded),
                  tooltip: kIsWeb ? 'Descargar audio a tu PC / dispositivo' : 'Descargar audio para escuchar sin internet',
                  onPressed: () => _downloadAudio(hymn),
                ),
              if (hymn.audioUrl.isNotEmpty)
                Builder(
                  builder: (context) {
                    final isPlayingThis = ref.watch(
                      globalAudioProvider.select(
                        (s) => s.isPlaying && s.hymn?.id == hymn.id && s.hymn?.collection == hymn.collection,
                      ),
                    );

                    return IconButton(
                      icon: Icon(
                        hymn.audioUrl.contains('youtube.com') || hymn.audioUrl.contains('youtu.be')
                            ? Icons.play_circle_filled_rounded
                            : (isPlayingThis
                                ? Icons.pause_circle_filled_rounded
                                : Icons.play_circle_filled_rounded),
                        color: hymn.audioUrl.contains('youtube.com') || hymn.audioUrl.contains('youtu.be')
                            ? Colors.redAccent
                            : (isPlayingThis ? theme.colorScheme.primary : null),
                      ),
                      tooltip: hymn.audioUrl.contains('youtube.com') || hymn.audioUrl.contains('youtu.be')
                          ? 'Ver en YouTube (Enlace Oficial)'
                          : (isPlayingThis ? 'Pausar audio' : 'Escuchar audio (Streaming)'),
                      onPressed: () {
                        _recordCurrentHymnEngagement(hymn);
                        final isYoutube = hymn.audioUrl.contains('youtube.com') || hymn.audioUrl.contains('youtu.be');
                        if (isYoutube) {
                          ref.read(globalAudioProvider.notifier).pause();
                          final uri = Uri.parse(hymn.audioUrl.trim());
                          launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) {
                            return launchUrl(uri, mode: LaunchMode.platformDefault);
                          }).catchError((e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('No se pudo abrir el enlace: $e'),
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                            return false;
                          });
                        } else {
                          _disposeYoutubePlayer();
                          ref.read(globalAudioProvider.notifier).playHymn(hymn);
                        }
                      },
                    );
                  },
                ),
              IconButton(
                icon: const Icon(Icons.playlist_add_rounded),
                tooltip: 'Agregar a Repertorio',
                onPressed: () {
                  _showAddToSetlistDialog(context, ref, hymn);
                },
              ),
              IconButton(
                icon: Icon(
                  isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: isFavorite ? Colors.red : (isDark ? Colors.white60 : Colors.black54),
                ),
                tooltip: isFavorite ? 'Quitar marcador' : 'Guardar himno',
                onPressed: () {
                  ref.read(favoritesProvider.notifier).toggleFavorite('${hymn.collection}-${hymn.id}');
                },
              ),
              IconButton(
                icon: const Icon(Icons.share_rounded),
                tooltip: 'Compartir canto (Enlace y PDF)',
                onPressed: () {
                  _showShareHymnModal(context, hymn);
                },
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert_rounded),
                onSelected: (value) {
                  switch (value) {
                    case 'share':
                    case 'pdf':
                      _showShareHymnModal(context, hymn);
                      break;
                    case 'obs_remote':
                      Navigator.of(context).push(MaterialPageRoute(
                        builder: (context) => ObsRemoteScreen(hymn: hymn),
                      ));
                      break;
                    case 'atril_mode':
                      _toggleAtrilMode();
                      break;
                    case 'metronome':
                      setState(() {
                        _showMetronome = !_showMetronome;
                      });
                      break;
                    case 'sheet_music':
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => SheetMusicViewer(hymn: hymn)),
                      );
                      break;
                    case 'pdf':
                      _showExportPdfModal(context, hymn);
                      break;
                    case 'projector_pc':
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (context) => PresentationScreen(hymn: hymn),
                        ),
                      );
                      break;
                    case 'projector_tv':
                      _showConnectToTvDialog(context, hymn);
                      break;
                    case 'projector_guide':
                      _showProjectionModesGuideModal(context);
                      break;
                    case 'youtube':
                      ref.read(globalAudioProvider.notifier).pause();
                      _launchYouTubeSearch(hymn.title);
                      break;
                    case 'toggle_review':
                      final newStatus = !hymn.isReviewed;
                      final activeAdmin = ref.read(currentAdminNameProvider) ?? 'Admin';
                      ref.read(hymnsProvider(hymn.collection).notifier).setHymnReviewed(
                        hymn.id,
                        isReviewed: newStatus,
                        adminName: activeAdmin,
                      );
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            newStatus
                                ? '✓ Canto firmado como Revisado por $activeAdmin'
                                : 'Estado de revisión removido',
                            style: GoogleFonts.nunito(),
                          ),
                          behavior: SnackBarBehavior.floating,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      );
                      break;
                    case 'edit':
                      _showEditHymnDialog(context, ref, hymn);
                      break;
                    case 'delete':
                      _confirmDeleteHymn(context, ref, hymn);
                      break;
                  }
                },
                itemBuilder: (context) => [
                  if (!kIsWeb)
                    PopupMenuItem(
                      value: 'obs_remote',
                      child: Row(
                        children: [
                          Icon(Icons.live_tv_rounded, color: theme.colorScheme.primary),
                          const SizedBox(width: 10),
                          Text('Transmitir a OBS', style: GoogleFonts.nunito(fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                  PopupMenuItem(
                    value: 'atril_mode',
                    child: Row(
                      children: [
                        Icon(Icons.auto_stories_rounded, color: theme.colorScheme.primary),
                        const SizedBox(width: 10),
                        Text('Modo Atril / Culto', style: GoogleFonts.nunito(fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'metronome',
                    child: Row(
                      children: [
                        TraditionalMetronomeIcon(
                          size: 20,
                          color: _showMetronome ? theme.colorScheme.primary : (isDark ? Colors.white70 : Colors.black87),
                        ),
                        const SizedBox(width: 10),
                        Text(_showMetronome ? 'Ocultar metrónomo' : 'Metrónomo silencioso', style: GoogleFonts.nunito()),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'sheet_music',
                    child: Row(
                      children: [
                        Stack(
                          children: [
                            Icon(
                              Icons.library_music_rounded,
                              size: 20,
                              color: theme.colorScheme.primary,
                            ),
                            if (hymn.sheetMusicUrls.isNotEmpty)
                              Positioned(
                                right: 0,
                                top: 0,
                                child: Container(
                                  padding: const EdgeInsets.all(2),
                                  decoration: const BoxDecoration(
                                    color: Colors.red,
                                    shape: BoxShape.circle,
                                  ),
                                  constraints: const BoxConstraints(minWidth: 6, minHeight: 6),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(width: 10),
                        Text('Gestionar Partituras', style: GoogleFonts.nunito()),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'projector_pc',
                    child: Row(
                      children: [
                        const Icon(Icons.computer_rounded, size: 20),
                        const SizedBox(width: 10),
                        Text('Modo Proyector (PC/Mac)', style: GoogleFonts.nunito()),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'projector_tv',
                    child: Row(
                      children: [
                        const Icon(Icons.tv_rounded, size: 20),
                        const SizedBox(width: 10),
                        Text('Control Remoto (Smart TV)', style: GoogleFonts.nunito()),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'projector_guide',
                    child: Row(
                      children: [
                        Icon(Icons.help_outline_rounded, size: 20, color: theme.colorScheme.primary),
                        const SizedBox(width: 10),
                        Text('¿Cómo Proyectar? (2 Modos)', style: GoogleFonts.nunito(fontWeight: FontWeight.bold, color: theme.colorScheme.primary)),
                      ],
                    ),
                  ),
                  if (hymn.audioUrl.isEmpty)
                    PopupMenuItem(
                      value: 'youtube',
                      child: Row(
                        children: [
                          const Icon(Icons.play_circle_outline_rounded, size: 20),
                          const SizedBox(width: 10),
                          Text('Buscar en YouTube', style: GoogleFonts.nunito()),
                        ],
                      ),
                    ),
                  if (adminMode) ...[
                    const PopupMenuDivider(),
                    PopupMenuItem(
                      value: 'toggle_review',
                      child: Row(
                        children: [
                          Icon(
                            hymn.isReviewed ? Icons.verified_rounded : Icons.pending_actions_rounded,
                            size: 20,
                            color: hymn.isReviewed ? const Color(0xFF10B981) : Colors.amber.shade700,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              hymn.isReviewed
                                  ? 'Revisado (${hymn.formattedReviewedDate ?? "Listo"})'
                                  : 'Marcar como Revisado hoy',
                              style: GoogleFonts.nunito(
                                color: hymn.isReviewed ? const Color(0xFF10B981) : Colors.amber.shade900,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'edit',
                      child: Row(
                        children: [
                          Icon(Icons.edit_note_rounded, size: 20, color: theme.colorScheme.primary),
                          const SizedBox(width: 10),
                          Text('Editar himno', style: GoogleFonts.nunito(color: theme.colorScheme.primary)),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          const Icon(Icons.delete_outline_rounded, size: 20, color: Colors.redAccent),
                          const SizedBox(width: 10),
                          Text('Eliminar himno', style: GoogleFonts.nunito(color: Colors.redAccent)),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          body: Stack(
            children: [
              // Fondo Aurora Decorativa (Estático detrás del PageView)
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: isDark 
                      ? [const Color(0xFF0F172A), const Color(0xFF020617)]
                      : [const Color(0xFFF8FAFC), const Color(0xFFF1F5F9)],
                  ),
                ),
              ),
              Positioned(
                top: 40,
                right: -120,
                child: IgnorePointer(
                  child: Container(
                    width: 360,
                    height: 360,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          (isDark ? const Color(0xFF6366F1) : const Color(0xFF818CF8))
                              .withValues(alpha: isDark ? 0.10 : 0.07),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // PageView Deslizable con las Alabanzas (Con recorte estricto bajo el AppBar)
              Positioned(
                top: MediaQuery.of(context).padding.top + kToolbarHeight,
                left: 0,
                right: 0,
                bottom: 0,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 900),
                    child: ClipRect(
                      child: NotificationListener<ScrollNotification>(
                        onNotification: _handleScrollNotification,
                        child: RawGestureDetector(
                          behavior: HitTestBehavior.translucent,
                          gestures: <Type, GestureRecognizerFactory>{
                            _IntentionalHorizontalDragGestureRecognizer:
                                GestureRecognizerFactoryWithHandlers<_IntentionalHorizontalDragGestureRecognizer>(
                              () => _IntentionalHorizontalDragGestureRecognizer(
                                canStartHorizontalSwipe: _canStartHorizontalSwipe,
                              ),
                              (_IntentionalHorizontalDragGestureRecognizer instance) {
                                instance
                                  ..onDown = _handlePageDragDown
                                  ..onStart = _handlePageDragStart
                                  ..onUpdate = _handlePageDragUpdate
                                  ..onEnd = _handlePageDragEnd
                                  ..onCancel = _handlePageDragCancel
                                  ..minFlingVelocity = 420.0
                                  ..minFlingDistance = 36.0;
                              },
                            ),
                          },
                          child: PageView.builder(
                            controller: _pageController,
                            physics: const _ManualOnlyPageScrollPhysics(),
                            itemCount: _sortedHymns.length,
                            onPageChanged: (index) {
                              if (_isAtrilAutoScrolling) {
                                _stopAtrilAutoScroll();
                                _isAtrilAutoScrolling = false;
                              }
                              setState(() {
                                _currentIndex = index;
                                _transposeOffset = 0; // Resetear transposición al cambiar de himno
                              });
                              _disposeYoutubePlayer();
                              _saveLastViewedHymn(_sortedHymns[index]);
                              _startEngagementTracking(_sortedHymns[index]);
                              _prunePageScrollControllers(index);
                            },
                            itemBuilder: (context, index) {
                              final currentHymn = _sortedHymns[index];
                              final pageScrollController = _scrollControllerForIndex(index);
                              return KeyedSubtree(
                                key: ValueKey('hymn_page_${currentHymn.collection}_${currentHymn.id}_${currentHymn.reviewedAt}'),
                                child: _buildHymnPage(
                                  context,
                                  currentHymn,
                                  index,
                                  pageScrollController,
                                  fontSize,
                                  isDark,
                                  theme,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              
              // Controlador flotante de tamaño de letra al fondo de la pantalla (Colapsable)
              if (_showControlPanel)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 20 + MediaQuery.of(context).padding.bottom,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 900),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                          color: isDark 
                            ? const Color(0xFF1E293B).withValues(alpha: 0.8) 
                            : Colors.white.withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.05),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            )
                          ]
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Fila de encabezado con botón de cerrar
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.tune_rounded,
                                      size: 18,
                                      color: theme.colorScheme.primary,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Ajustes de Lectura',
                                      style: GoogleFonts.outfit(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                        color: isDark ? Colors.white70 : Colors.black87,
                                      ),
                                    ),
                                  ],
                                ),
                                IconButton(
                                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 22),
                                  constraints: const BoxConstraints(),
                                  padding: const EdgeInsets.all(4),
                                  tooltip: 'Ocultar ajustes',
                                  onPressed: () {
                                    setState(() {
                                      _showControlPanel = false;
                                    });
                                  },
                                ),
                              ],
                            ),
                            const Divider(height: 12),
                            InkWell(
                              onTap: _toggleAtrilMode,
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primary.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: theme.colorScheme.primary.withValues(alpha: 0.3),
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.auto_stories_rounded, size: 18, color: theme.colorScheme.primary),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Entrar a Modo Atril / Culto',
                                      style: GoogleFonts.outfit(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: theme.colorScheme.primary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.speed_rounded,
                                      size: 18,
                                      color: isDark ? Colors.white60 : Colors.black45,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Velocidad Autoscroll',
                                      style: GoogleFonts.nunito(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        color: isDark ? Colors.white70 : Colors.black54,
                                      ),
                                    ),
                                  ],
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.primary.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '${_atrilScrollSpeed}x',
                                    style: GoogleFonts.outfit(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.bold,
                                      color: theme.colorScheme.primary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: _atrilScrollSpeeds.map((spd) {
                                  final isSelected = (_atrilScrollSpeed - spd).abs() < 0.01;
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      label: Text(
                                        '${spd}x',
                                        style: GoogleFonts.outfit(
                                          fontSize: 11.5,
                                          fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                          color: isSelected ? theme.colorScheme.onPrimary : null,
                                        ),
                                      ),
                                      selected: isSelected,
                                      selectedColor: theme.colorScheme.primary,
                                      showCheckmark: false,
                                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
                                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      visualDensity: VisualDensity.compact,
                                      onSelected: (val) {
                                        if (val) _setAtrilScrollSpeed(spd);
                                      },
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                            const Divider(height: 12),
                            if (hymn.lyrics.contains('[')) ...[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.music_note_rounded,
                                      size: 18,
                                      color: isDark ? Colors.white60 : Colors.black45,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Transponer Tono',
                                      style: GoogleFonts.nunito(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        color: isDark ? Colors.white70 : Colors.black54,
                                      ),
                                    ),
                                  ],
                                ),
                                Row(
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
                                      constraints: const BoxConstraints(),
                                      padding: const EdgeInsets.all(4),
                                      onPressed: () {
                                        setState(() {
                                          _transposeOffset--;
                                        });
                                      },
                                    ),
                                    Container(
                                      constraints: const BoxConstraints(minWidth: 32),
                                      alignment: Alignment.center,
                                      child: Text(
                                        _transposeOffset == 0 
                                          ? 'Orig.' 
                                          : (_transposeOffset > 0 ? '+$_transposeOffset' : '$_transposeOffset'),
                                        style: GoogleFonts.outfit(
                                          fontSize: 13,
                                          fontWeight: FontWeight.bold,
                                          color: theme.colorScheme.primary,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                                      constraints: const BoxConstraints(),
                                      padding: const EdgeInsets.all(4),
                                      onPressed: () {
                                        setState(() {
                                          _transposeOffset++;
                                        });
                                      },
                                    ),
                                    if (_transposeOffset != 0)
                                      IconButton(
                                        icon: const Icon(Icons.settings_backup_restore_rounded, size: 16),
                                        constraints: const BoxConstraints(),
                                        padding: const EdgeInsets.all(4),
                                        tooltip: 'Restablecer',
                                        onPressed: () {
                                          setState(() {
                                            _transposeOffset = 0;
                                          });
                                        },
                                      ),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      _showChords ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                                      size: 18,
                                      color: isDark ? Colors.white60 : Colors.black45,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Ver Acordes',
                                      style: GoogleFonts.nunito(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        color: isDark ? Colors.white70 : Colors.black54,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    SizedBox(
                                      height: 20,
                                      width: 32,
                                      child: Transform.scale(
                                        scale: 0.75,
                                        child: Switch(
                                          value: _showChords,
                                          activeThumbColor: theme.colorScheme.primary,
                                          onChanged: (val) {
                                            setState(() {
                                              _showChords = val;
                                              _savePreferences();
                                            });
                                          },
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                Container(
                                  decoration: BoxDecoration(
                                    color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.03),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.03),
                                      width: 0.8,
                                    ),
                                  ),
                                  padding: const EdgeInsets.all(2),
                                  child: Row(
                                    children: [
                                      _buildNotationPill('spanish', 'Latino (DO)', theme, isDark),
                                      const SizedBox(width: 2),
                                      _buildNotationPill('american', 'Amer. (C)', theme, isDark),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const Divider(height: 12),
                          ],
                          Row(
                            children: [
                              Icon(
                                Icons.text_fields_rounded, 
                                size: 20, 
                                color: isDark ? Colors.white60 : Colors.black45
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: SliderTheme(
                                  data: SliderTheme.of(context).copyWith(
                                    trackHeight: 3.5,
                                    activeTrackColor: theme.colorScheme.primary,
                                    inactiveTrackColor: isDark ? Colors.white12 : Colors.black12,
                                    thumbColor: theme.colorScheme.primary,
                                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                                  ),
                                  child: Slider(
                                    min: 14.0,
                                    max: 32.0,
                                    value: fontSize,
                                    onChanged: (val) {
                                      ref.read(fontSizeProvider.notifier).setFontSize(val);
                                    },
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                '${fontSize.toInt()}',
                                style: GoogleFonts.outfit(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? Colors.white70 : Colors.black54,
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 12),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    _lockSwipe ? Icons.lock_rounded : Icons.swipe_rounded,
                                    size: 18,
                                    color: _lockSwipe
                                        ? theme.colorScheme.primary
                                        : (isDark ? Colors.white60 : Colors.black45),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Fijar canto (bloquear hojear)',
                                    style: GoogleFonts.nunito(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: isDark ? Colors.white70 : Colors.black54,
                                    ),
                                  ),
                                ],
                              ),
                              SizedBox(
                                height: 20,
                                width: 32,
                                child: Transform.scale(
                                  scale: 0.75,
                                  child: Switch(
                                    value: _lockSwipe,
                                    activeThumbColor: theme.colorScheme.primary,
                                    onChanged: (val) {
                                      setState(() {
                                        _lockSwipe = val;
                                        _savePreferences();
                                      });
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                          ],
                        ),
                      ),
                    ),
                  ),
                        ),
                      ),
                    ),
                ).animate().fadeIn(delay: 100.ms).slideY(begin: 0.2),

              // Botón flotante para abrir los Ajustes de Lectura
              if (!_isAtrilMode && !_showControlPanel)
                Builder(
                  builder: (context) {
                    final isAudioActive = ref.watch(
                      globalAudioProvider.select((s) => s.isVisible && s.hymn != null),
                    );
                    final isTablet = MediaQuery.of(context).size.width >= 600;

                    final double bottomPos;
                    if (isTablet) {
                      bottomPos = (isAudioActive ? 95.0 : 20.0) + MediaQuery.of(context).padding.bottom;
                    } else {
                      // En móvil, la barra de navegación mide ~96px; si hay mini reproductor añade ~70px
                      bottomPos = (isAudioActive ? 175.0 : 100.0) + MediaQuery.of(context).padding.bottom;
                    }

                    return Positioned(
                      right: 20,
                      bottom: bottomPos,
                      child: FloatingActionButton.small(
                        heroTag: 'show-tools-fab',
                        elevation: 4,
                        backgroundColor: theme.colorScheme.primaryContainer,
                        foregroundColor: theme.colorScheme.onPrimaryContainer,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        onPressed: () {
                          setState(() {
                            _showControlPanel = true;
                          });
                        },
                        child: const Icon(Icons.tune_rounded),
                      ),
                    );
                  },
                ),



              // Barra Flotante de Controles en Modo Atril / Culto
              if (_isAtrilMode)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 20 + MediaQuery.of(context).padding.bottom,
                  child: Center(
                    child: _buildAtrilFloatingBar(context, hymn, isDark, theme),
                  ),
                ),


              // Metrónomo Flotante Interactivo (Ubicación Rápida mediante Botones Dedicados)
              if (_showMetronome)
                Positioned(
                  top: _metronomeTop ? (MediaQuery.of(context).padding.top + kToolbarHeight + 4) : null,
                  bottom: !_metronomeTop ? (85 + MediaQuery.of(context).padding.bottom) : null,
                  left: _metronomeVertical ? (MediaQuery.of(context).size.width - 82) : 4,
                  right: _metronomeVertical ? 6 : 4,
                  child: VisualMetronomeWidget(
                    hymnId: hymn.id,
                    initialBpm: 80,
                    isTopPosition: _metronomeTop,
                    isVerticalLayout: _metronomeVertical,
                    onClose: () {
                      setState(() {
                        _showMetronome = false;
                      });
                    },
                    onTogglePosition: () {
                      setState(() {
                        _metronomeTop = !_metronomeTop;
                      });
                    },
                    onToggleOrientation: () {
                      setState(() {
                        _metronomeVertical = !_metronomeVertical;
                      });
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<String> _getLocalAudioPath(String url) async {
    if (kIsWeb) return '';
    final dir = await getApplicationDocumentsDirectory();
    final hash = url.hashCode.toString();
    
    String ext = 'mp3';
    try {
      final uri = Uri.parse(url);
      final decodedPath = Uri.decodeComponent(uri.path);
      if (decodedPath.contains('.')) {
        final possibleExt = decodedPath.split('.').last.toLowerCase();
        if (['mp3', 'm4a', 'aac', 'wav', 'ogg', 'flac'].contains(possibleExt)) {
          ext = possibleExt;
        }
      }
    } catch (_) {}
    
    return '${dir.path}/hymn_audio_$hash.$ext';
  }

  Future<void> _downloadAudio(Hymn hymn) async {
    if (hymn.audioUrl.isEmpty) return;

    if (kIsWeb) {
      String ext = 'mp3';
      try {
        final uri = Uri.parse(hymn.audioUrl);
        final decodedPath = Uri.decodeComponent(uri.path);
        if (decodedPath.contains('.')) {
          final possibleExt = decodedPath.split('.').last.toLowerCase();
          if (['mp3', 'm4a', 'aac', 'wav', 'ogg', 'flac'].contains(possibleExt)) {
            ext = possibleExt;
          }
        }
      } catch (_) {}

      final cleanTitle = hymn.title.replaceAll('/', '-').replaceAll('\\', '-').trim();
      final fileName = '$cleanTitle.$ext';

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Color(0xFF38BDF8),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text('Descargando "$fileName" a tu PC (carpeta Descargas)...'),
              ),
            ],
          ),
          duration: const Duration(seconds: 15),
          behavior: SnackBarBehavior.floating,
        ),
      );

      try {
        await WebWindowHelper.triggerDownload(hymn.audioUrl, fileName);

        if (mounted) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('¡"$fileName" guardado con éxito en la carpeta Descargas de tu equipo!'),
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 4),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Error al descargar el audio: $e'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
      return;
    }
    
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Descargando audio...'), behavior: SnackBarBehavior.floating),
    );

    try {
      final localPath = await _getLocalAudioPath(hymn.audioUrl);
      final file = File(localPath);
      
      if (await file.exists()) {
        if (mounted) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Este audio ya estaba descargado localmente.'), behavior: SnackBarBehavior.floating),
          );
          setState(() {});
        }
        return;
      }
      
      final response = await http.get(Uri.parse(hymn.audioUrl));
      if (response.statusCode == 200) {
        await file.writeAsBytes(response.bodyBytes);
        if (mounted) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('¡Audio descargado con éxito para escuchar sin internet!'), behavior: SnackBarBehavior.floating),
          );
          setState(() {}); 
        }
      } else {
        throw Exception('Código de estado HTTP: ${response.statusCode}');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al descargar audio: $e'), behavior: SnackBarBehavior.floating),
        );
      }
    }
  }


  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }


  Widget _buildDatabaseStatusWidget(String status, ThemeData theme, bool isDark) {
    IconData icon;
    Color color;
    String tooltip;

    if (status == 'Conectado') {
      icon = Icons.cloud_done_rounded;
      color = Colors.green;
      tooltip = 'Base de datos: Conectado (Online)';
    } else if (status.startsWith('Offline')) {
      icon = Icons.cloud_off_rounded;
      color = Colors.orange;
      tooltip = 'Base de datos: Offline / Modo Local\n${status.replaceAll('Offline: ', '')}';
    } else {
      icon = Icons.cloud_queue_rounded;
      color = Colors.grey;
      tooltip = 'Base de datos: Conectando...';
    }

    return Tooltip(
      message: tooltip,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10.0),
        child: Icon(icon, color: color, size: 21),
      ),
    );
  }

  String _getTransposedTone(String originalTone, int semitones) {
    if (semitones == 0) return originalTone;
    final cleanTone = originalTone.replaceAll('TONO: ', '').trim();
    if (cleanTone.isEmpty) return originalTone;
    final transposed = Hymn.transposeChord(cleanTone, semitones);
    return 'TONO: $transposed';
  }

  Widget _buildViewToggle(String mode, String label, IconData icon, bool isDark, ThemeData theme) {
    final isSelected = _viewMode == mode;
    return GestureDetector(
      onTap: () {
        setState(() {
          _viewMode = mode;
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected ? theme.colorScheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 17,
              color: isSelected ? theme.colorScheme.onPrimary : (isDark ? Colors.white70 : Colors.black54),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: GoogleFonts.outfit(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                color: isSelected ? theme.colorScheme.onPrimary : (isDark ? Colors.white70 : Colors.black54),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAtrilHeader(Hymn hymn, String displayedTone, bool isDark, ThemeData theme) {
    final title = hymn.collection == 'iump' ? 'Himno ${hymn.id} • ${hymn.title}' : hymn.title;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: GoogleFonts.outfit(
                    fontWeight: FontWeight.bold,
                    fontSize: 20,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (hymn.beats.isNotEmpty || hymn.timeSignature.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      [
                        if (hymn.beats.isNotEmpty) hymn.beats,
                        if (hymn.timeSignature.isNotEmpty) '(${hymn.timeSignature})',
                      ].join(' • '),
                      style: GoogleFonts.nunito(
                        fontSize: 12,
                        color: isDark ? Colors.white54 : Colors.black45,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (displayedTone.isNotEmpty) ...[
            const SizedBox(width: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: theme.colorScheme.primary.withValues(alpha: 0.4),
                  width: 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.music_note_rounded,
                    size: 14,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Tono $displayedTone',
                    style: GoogleFonts.outfit(
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAtrilFloatingBar(BuildContext context, Hymn hymn, bool isDark, ThemeData theme) {
    if (_isAtrilControlsMinimized) {
      return GestureDetector(
        onTap: () {
          setState(() {
            _isAtrilControlsMinimized = false;
          });
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: isDark
                ? const Color(0xFF0F172A).withValues(alpha: 0.85)
                : Colors.white.withValues(alpha: 0.88),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(
              color: theme.colorScheme.primary.withValues(alpha: 0.4),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.15),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _isAtrilAutoScrolling ? Icons.pause_circle_filled_rounded : Icons.auto_stories_rounded,
                size: 18,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                _isAtrilAutoScrolling ? 'Autoscroll Activo' : 'Controles Atril',
                style: GoogleFonts.outfit(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: isDark
                ? const Color(0xFF0F172A).withValues(alpha: 0.90)
                : Colors.white.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: theme.colorScheme.primary.withValues(alpha: 0.35),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.15),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Botón Salir de Modo Atril
              Tooltip(
                message: 'Salir del Modo Atril',
                child: InkWell(
                  onTap: _toggleAtrilMode,
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: Colors.redAccent.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.fullscreen_exit_rounded, size: 18, color: Colors.redAccent),
                        const SizedBox(width: 4),
                        Text(
                          'Salir',
                          style: GoogleFonts.outfit(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Colors.redAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(height: 20, width: 1, color: isDark ? Colors.white12 : Colors.black12),
              const SizedBox(width: 6),

              // Scroll manual: Subir media página
              IconButton(
                icon: const Icon(Icons.keyboard_arrow_up_rounded),
                iconSize: 24,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                tooltip: 'Subir página',
                onPressed: _scrollUpByHalfPage,
              ),

              // Scroll manual: Bajar media página
              IconButton(
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
                iconSize: 24,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                tooltip: 'Bajar página',
                onPressed: _scrollDownByHalfPage,
              ),
              const SizedBox(width: 4),
              Container(height: 20, width: 1, color: isDark ? Colors.white12 : Colors.black12),
              const SizedBox(width: 6),

              // Botón Desplazamiento automático (Autoscroll)
              Tooltip(
                message: _isAtrilAutoScrolling ? 'Pausar autoscroll' : 'Iniciar autoscroll manos libres',
                child: InkWell(
                  onTap: _toggleAtrilAutoScroll,
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      color: _isAtrilAutoScrolling
                          ? theme.colorScheme.primary
                          : theme.colorScheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _isAtrilAutoScrolling ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          size: 16,
                          color: _isAtrilAutoScrolling ? Colors.white : theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Auto',
                          style: GoogleFonts.outfit(
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                            color: _isAtrilAutoScrolling ? Colors.white : theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Si está activo el autoscroll, botón selector de velocidad
              if (_isAtrilAutoScrolling) ...[
                const SizedBox(width: 4),
                Tooltip(
                  message: 'Velocidad ${_atrilScrollSpeed}x (Toca para cambiar, mantén presionado para opciones)',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: _cycleAtrilScrollSpeed,
                    onLongPress: () => _showAtrilSpeedSelectorModal(context),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${_atrilScrollSpeed}x',
                        style: GoogleFonts.outfit(
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],

              const SizedBox(width: 4),
              Container(height: 20, width: 1, color: isDark ? Colors.white12 : Colors.black12),
              const SizedBox(width: 4),

              // Ajuste rápido de tamaño letra: A- y A+
              IconButton(
                icon: const Text('A-', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 32),
                tooltip: 'Reducir letra',
                onPressed: () {
                  ref.read(fontSizeProvider.notifier).decrease();
                },
              ),
              IconButton(
                icon: const Text('A+', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 32),
                tooltip: 'Aumentar letra',
                onPressed: () {
                  ref.read(fontSizeProvider.notifier).increase();
                },
              ),

              // Botón minimizar controles
              IconButton(
                icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 32),
                tooltip: 'Minimizar controles',
                onPressed: () {
                  setState(() {
                    _isAtrilControlsMinimized = true;
                  });
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHymnHeader(Hymn hymn, int pageIndex, double fontSize, bool isDark, ThemeData theme, String displayedTone) {
    return Column(
      children: [
        // Alerta inteligente de duplicados / similitud
        Builder(
          builder: (context) {
            final adminMode = ref.watch(adminModeProvider);
            if (!adminMode) return const SizedBox.shrink();
            final allHymnsState = ref.watch(allHymnsGlobalProvider);
            final allHymns = allHymnsState.value ?? [];
            final ignoredPairsState = ref.watch(ignoredDuplicatePairsProvider);
            final ignoredPairsSet = ignoredPairsState.value ?? {};
            final similarHymn = _getSimilarHymnCached(
              hymn,
              allHymns,
              ignoredPairsSet,
              isCurrentPage: pageIndex == _currentIndex,
            );
            if (similarHymn == null) return const SizedBox.shrink();
            
            return Container(
              margin: const EdgeInsets.only(bottom: 24),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: isDark ? 0.15 : 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: Colors.amber.withValues(alpha: isDark ? 0.3 : 0.2),
                  width: 1.2,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 24),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '¡Canto similar detectado!',
                          style: GoogleFonts.outfit(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: isDark ? Colors.amber[200] : Colors.amber[900],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Este canto (de ${_getCollectionName(hymn.collection)}) es muy similar o idéntico a "${similarHymn.title}" en la sección "${_getCollectionName(similarHymn.collection)}" (ID: ${similarHymn.id}).',
                    style: GoogleFonts.nunito(
                      fontSize: 13,
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.amber,
                      foregroundColor: Colors.black87,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    ),
                    icon: const Icon(Icons.compare_rounded, size: 16),
                    label: Text(
                      'Comparar y Resolver',
                      style: GoogleFonts.outfit(fontSize: 12.5, fontWeight: FontWeight.bold),
                    ),
                    onPressed: () => _openComparisonView(context, hymn, similarHymn),
                  ),
                ],
              ),
            ).animate().shake(duration: 400.ms);
          },
        ),
        
        // Icono / Número Hero con flechas discretas para hojear sin deslizar
        Builder(
          builder: (context) {
            final hasMultiple = _sortedHymns.length > 1;
            final hasPrev = pageIndex > 0;
            final hasNext = pageIndex < _sortedHymns.length - 1;
            final (List<Color> badgeGradient, Color badgeBorder, Color badgeShadow) = switch (hymn.collection) {
              'iump' => (
                [const Color(0xFF1D4ED8), const Color(0xFF3B82F6)],
                const Color(0xFF60A5FA).withValues(alpha: 0.45),
                const Color(0xFF2563EB).withValues(alpha: 0.35),
              ),
              'especiales' => (
                [const Color(0xFF6D28D9), const Color(0xFF8B5CF6)],
                const Color(0xFFA78BFA).withValues(alpha: 0.45),
                const Color(0xFF7C3AED).withValues(alpha: 0.35),
              ),
              'coros' => (
                [const Color(0xFF047857), const Color(0xFF10B981)],
                const Color(0xFF34D399).withValues(alpha: 0.45),
                const Color(0xFF059669).withValues(alpha: 0.35),
              ),
              _ => (
                [const Color(0xFF0284C7), const Color(0xFF0EA5E9)],
                const Color(0xFF38BDF8).withValues(alpha: 0.45),
                const Color(0xFF0284C7).withValues(alpha: 0.35),
              ),
            };

            final badgeHero = Hero(
              tag: 'hymn_icon_${hymn.collection}-${hymn.id}',
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: badgeGradient,
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: badgeBorder,
                    width: 1.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: badgeShadow,
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: hymn.collection == 'iump'
                    ? Text(
                        hymn.id.toString(),
                        style: GoogleFonts.outfit(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 22,
                          letterSpacing: 0.5,
                          shadows: const [
                            Shadow(
                              color: Colors.black45,
                              offset: Offset(0, 1.5),
                              blurRadius: 3,
                            ),
                          ],
                        ),
                      )
                    : Icon(
                        hymn.collection == 'especiales'
                            ? Icons.music_note_rounded
                            : Icons.library_music_rounded,
                        color: Colors.white,
                        size: 32,
                        shadows: const [
                          Shadow(
                            color: Colors.black45,
                            offset: Offset(0, 1.5),
                            blurRadius: 3,
                          ),
                        ],
                      ),
              ),
            );

            // En modo partitura oficial omitimos el icono decorativo gigante
            // para maximizar el espacio vertical de la partitura
            if (_viewMode == 'partitura') {
              return const SizedBox.shrink();
            }

            if (!hasMultiple) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: badgeHero,
              );
            }

            return Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded, size: 28),
                    tooltip: 'Canto anterior',
                    color: hasPrev
                        ? (isDark ? Colors.white70 : theme.colorScheme.primary)
                        : (isDark ? Colors.white12 : Colors.black12),
                    onPressed: hasPrev ? () => _goToAdjacentHymn(-1) : null,
                  ),
                  const SizedBox(width: 8),
                  badgeHero,
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded, size: 28),
                    tooltip: 'Siguiente canto',
                    color: hasNext
                        ? (isDark ? Colors.white70 : theme.colorScheme.primary)
                        : (isDark ? Colors.white12 : Colors.black12),
                    onPressed: hasNext ? () => _goToAdjacentHymn(1) : null,
                  ),
                ],
              ),
            );
          },
        ),

        // Título Elegante
        Hero(
          tag: 'hymn-title-${hymn.collection}-${hymn.id}',
          child: Material(
            type: MaterialType.transparency,
            child: Text(
              hymn.title,
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontSize: _viewMode == 'partitura'
                    ? (fontSize * 1.05).clamp(16.0, 20.0)
                    : fontSize * 1.25,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : theme.colorScheme.primary,
                height: 1.2,
              ),
            ),
          ),
        ),
        SizedBox(height: _viewMode == 'partitura' ? 8 : 14),
        
        if (hymn.audioUrl.isNotEmpty && (hymn.audioUrl.contains('youtube.com') || hymn.audioUrl.contains('youtu.be')))
          Builder(
            builder: (context) {
              final videoId = YoutubePlayerController.convertUrlToId(hymn.audioUrl);
              if (videoId == null || videoId.isEmpty) {
                return const SizedBox.shrink();
              }
              final isThisYoutubeActive = _youtubeController != null &&
                  _activeYoutubeKey == _youtubeKeyFor(hymn, videoId) &&
                  pageIndex == _currentIndex;

              // En modo partitura oficial: mini reproductor PIP compacto para ver partituras sin pausar el audio
              if (_viewMode == 'partitura') {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isThisYoutubeActive) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1E293B) : Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: Colors.redAccent.withValues(alpha: 0.35),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            // Mini ventana de video de YouTube real (al tener dimensiones visibles, WebKit y Android NUNCA detienen el audio)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: SizedBox(
                                width: 88,
                                height: 49.5,
                                child: YoutubePlayer(
                                  key: _activeYoutubeGlobalKey ?? ValueKey('yt_${hymn.collection}_${hymn.id}_$videoId'),
                                  controller: _youtubeController!,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: InkWell(
                                onTap: () {
                                  setState(() {
                                    _viewMode = 'texto';
                                  });
                                },
                                borderRadius: BorderRadius.circular(8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          width: 7,
                                          height: 7,
                                          decoration: BoxDecoration(
                                            color: _isYoutubePlaying ? Colors.redAccent : Colors.grey,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          _isYoutubePlaying ? 'YouTube Oficial (Activo)' : 'YouTube Oficial (Pausado)',
                                          style: GoogleFonts.outfit(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            color: _isYoutubePlaying ? Colors.redAccent : (isDark ? Colors.white60 : Colors.black54),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      hymn.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.outfit(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            // Botón Play / Pause directo
                            IconButton(
                              icon: Icon(
                                _isYoutubePlaying
                                    ? Icons.pause_circle_filled_rounded
                                    : Icons.play_circle_filled_rounded,
                                color: Colors.redAccent,
                                size: 30,
                              ),
                              tooltip: _isYoutubePlaying ? 'Pausar audio' : 'Reanudar audio',
                              onPressed: () {
                                if (_isYoutubePlaying) {
                                  _youtubeController?.pauseVideo();
                                } else {
                                  _youtubeController?.playVideo();
                                }
                              },
                            ),
                            // Botón Cerrar
                            IconButton(
                              icon: Icon(
                                Icons.close_rounded,
                                color: isDark ? Colors.white60 : Colors.black45,
                                size: 20,
                              ),
                              tooltip: 'Detener YouTube',
                              onPressed: () {
                                _disposeYoutubePlayer();
                              },
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: InkWell(
                          onTap: () => _activateYoutubePlayer(hymn, videoId),
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.redAccent.withValues(alpha: isDark ? 0.15 : 0.08),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: Colors.redAccent.withValues(alpha: 0.3),
                                width: 0.9,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.play_circle_fill_rounded, color: Colors.redAccent, size: 15),
                                const SizedBox(width: 6),
                                Text(
                                  'Escuchar versión oficial (YouTube)',
                                  style: GoogleFonts.outfit(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isDark ? const Color(0xFFFCA5A5) : Colors.redAccent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              }

              return Container(
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 10, offset: const Offset(0, 4)),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: isThisYoutubeActive
                        ? Stack(
                            fit: StackFit.expand,
                            children: [
                              YoutubePlayer(
                                key: _activeYoutubeGlobalKey ?? ValueKey('yt_${hymn.collection}_${hymn.id}_$videoId'),
                                controller: _youtubeController!,
                              ),
                              // Si está en pausa o silenciado, asegurar SIEMPRE un botón central de Play grande y accesible
                              if (!_isYoutubePlaying)
                                Positioned.fill(
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {
                                      _youtubeController?.playVideo();
                                    },
                                    child: Container(
                                      color: Colors.black.withValues(alpha: 0.35),
                                      child: Center(
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                                          decoration: BoxDecoration(
                                            color: Colors.redAccent.withValues(alpha: 0.92),
                                            borderRadius: BorderRadius.circular(16),
                                            boxShadow: [
                                              BoxShadow(
                                                color: Colors.black.withValues(alpha: 0.4),
                                                blurRadius: 12,
                                                offset: const Offset(0, 4),
                                              ),
                                            ],
                                          ),
                                          child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 36),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          )
                        : Material(
                            key: ValueKey('yt_thumb_${hymn.collection}_${hymn.id}_$videoId'),
                            color: Colors.black,
                            child: InkWell(
                              onTap: () => _activateYoutubePlayer(hymn, videoId),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.network(
                                    'https://img.youtube.com/vi/$videoId/hqdefault.jpg',
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => Container(
                                      color: Colors.black26,
                                      alignment: Alignment.center,
                                      child: const Icon(
                                        Icons.ondemand_video_rounded,
                                        color: Colors.white54,
                                        size: 40,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Colors.black.withValues(alpha: 0.10),
                                          Colors.black.withValues(alpha: 0.35),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Center(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                                      decoration: BoxDecoration(
                                        color: Colors.redAccent.withValues(alpha: 0.92),
                                        borderRadius: BorderRadius.circular(16),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(alpha: 0.4),
                                            blurRadius: 12,
                                            offset: const Offset(0, 4),
                                          ),
                                        ],
                                      ),
                                      child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 36),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                  ),
                ),
              );
            },
          ),
        
        // Fila de Metadatos (Tono Musical)
        if (displayedTone.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: _viewMode == 'partitura' ? 8 : 16),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5.5),
              decoration: BoxDecoration(
                color: const Color(0xFF0EA5E9).withValues(alpha: isDark ? 0.14 : 0.08),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: const Color(0xFF38BDF8).withValues(alpha: isDark ? 0.35 : 0.22),
                  width: 0.9,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.music_note_rounded,
                    size: 14,
                    color: Color(0xFF38BDF8),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    Hymn.formatToneDisplay(displayedTone, ref.read(notationProvider)),
                    style: GoogleFonts.outfit(
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                      color: isDark ? const Color(0xFF7DD3FC) : const Color(0xFF0284C7),
                      letterSpacing: 0.4,
                    ),
                  ),
                ],
              ),
            ),
          ),

        // Distintivo de Auditoría / Revisión para Administradores
        if (ref.watch(adminModeProvider))
          Padding(
            padding: EdgeInsets.only(bottom: _viewMode == 'partitura' ? 8 : 12),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () async {
                final newStatus = !hymn.isReviewed;
                final activeAdmin = ref.read(currentAdminNameProvider) ?? 'Admin';
                setState(() {
                  final currentIdx = _currentIndex;
                  if (currentIdx != null && currentIdx < _sortedHymns.length) {
                    _sortedHymns[currentIdx] = _sortedHymns[currentIdx].copyWith(
                      reviewedAt: newStatus ? DateTime.now().toIso8601String() : null,
                      reviewedBy: newStatus ? activeAdmin : null,
                      clearReviewedAt: !newStatus,
                      clearReviewedBy: !newStatus,
                    );
                  }
                });
                await ref.read(hymnsProvider(hymn.collection).notifier).setHymnReviewed(
                  hymn.id,
                  isReviewed: newStatus,
                  adminName: activeAdmin,
                );
                if (context.mounted) {
                  ScaffoldMessenger.of(context).hideCurrentSnackBar();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        newStatus
                            ? '✓ Canto firmado como Revisado por $activeAdmin'
                            : 'Estado de revisión removido',
                        style: GoogleFonts.nunito(),
                      ),
                      behavior: SnackBarBehavior.floating,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  );
                }
              },
              child: Container(
                key: ValueKey('hymn_badge_${hymn.collection}_${hymn.id}_${hymn.reviewedAt}_${hymn.reviewedBy}'),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: hymn.isReviewed
                      ? const Color(0xFF10B981).withValues(alpha: isDark ? 0.16 : 0.10)
                      : Colors.amber.withValues(alpha: isDark ? 0.14 : 0.08),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: hymn.isReviewed
                        ? const Color(0xFF10B981).withValues(alpha: isDark ? 0.45 : 0.3)
                        : Colors.amber.withValues(alpha: isDark ? 0.4 : 0.25),
                    width: 1.0,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      hymn.isReviewed ? Icons.verified_rounded : Icons.pending_actions_rounded,
                      size: 15,
                      color: hymn.isReviewed ? const Color(0xFF10B981) : Colors.amber.shade700,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      hymn.isReviewed
                          ? '✓ Revisado por ${hymn.reviewedBy ?? "Admin"}: ${hymn.formattedReviewedDate ?? "Hoy"}'
                          : 'Pendiente de Revisión (Toca para firmar como ${ref.watch(currentAdminNameProvider) ?? "Admin"})',
                      style: GoogleFonts.outfit(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: hymn.isReviewed
                            ? (isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857))
                            : (isDark ? Colors.amber.shade200 : Colors.amber.shade900),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

        // Toggle Letra / Partitura
        Container(
          decoration: BoxDecoration(
            color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.all(4),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildViewToggle('texto', 'Letra y Acordes', Icons.text_format_rounded, isDark, theme),
                _buildViewToggle('partitura', 'Partitura Oficial', Icons.library_music_rounded, isDark, theme),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHymnPage(
    BuildContext context,
    Hymn hymn,
    int pageIndex,
    ScrollController pageScrollController,
    double fontSize,
    bool isDark,
    ThemeData theme,
  ) {
    final hasChords = hymn.lyrics.contains('[');
    final displayedTone = _getTransposedTone(hymn.tone, _transposeOffset);
    final effectiveFontSize = _isAtrilMode ? (fontSize * 1.15).clamp(16.0, 36.0) : fontSize;
    final header = _isAtrilMode
        ? _buildAtrilHeader(hymn, displayedTone, isDark, theme)
        : _buildHymnHeader(hymn, pageIndex, fontSize, isDark, theme, displayedTone);

    return SizedBox.expand(
      child: SafeArea(
        top: false,
        bottom: false,
        child: _viewMode == 'texto'
            ? Scrollbar(
                controller: pageScrollController,
                interactive: true,
                child: SingleChildScrollView(
                controller: pageScrollController,
                physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                padding: EdgeInsets.fromLTRB(
                  20.0, 
                  _isAtrilMode ? (MediaQuery.of(context).padding.top + 20.0) : 16.0, 
                  20.0, 
                  100.0 + MediaQuery.of(context).padding.bottom
                ),
                child: Center(
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 700),
                    child: Column(
                      children: [
                        if (kIsWeb)
                          _buildWebDownloadAppBanner(context, hymn, isDark, theme),
                        header,
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 24.0),
                          child: Divider(indent: 80, endIndent: 80, thickness: 1, color: Colors.black12),
                        ),
                        ..._getMergedBlocksCached(hymn.lyrics, _transposeOffset).map(
                          (block) => _buildLyricsBlock(context, hymn, block, effectiveFontSize, isDark, theme)
                        ),
                        if (_sortedHymns.length > 1)
                          _buildBottomHymnNavigator(pageIndex, isDark, theme),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeOutCubic,
                          height: _showControlPanel
                              ? (hymn.lyrics.contains('[') ? 280.0 : 200.0)
                              : (ref.watch(globalAudioProvider.select((s) => s.isVisible && s.hymn != null))
                                  ? (MediaQuery.of(context).size.width >= 600 ? 160.0 : 180.0)
                                  : (MediaQuery.of(context).size.width >= 600 ? 40.0 : 110.0)),
                        ),
                      ],
                    ),
                  ),
                ),
                ),
              )
            : Scrollbar(
                controller: pageScrollController,
                interactive: true,
                child: SingleChildScrollView(
                  controller: pageScrollController,
                  physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                  padding: EdgeInsets.fromLTRB(
                    12.0, 
                    10.0, 
                    12.0, 
                    MediaQuery.of(context).padding.bottom
                  ),
                  child: Center(
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 800),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (kIsWeb)
                            _buildWebDownloadAppBanner(context, hymn, isDark, theme),
                          header,
                          const SizedBox(height: 10),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(16),
                            child: Container(
                              height: MediaQuery.of(context).size.width >= 600
                                  ? (MediaQuery.of(context).size.height * 0.72).clamp(520.0, 950.0)
                                  : (MediaQuery.of(context).size.height * 0.65).clamp(460.0, 620.0),
                              color: isDark ? Colors.black26 : Colors.white70,
                              child: SheetMusicViewer(hymn: hymn, isEmbedded: true),
                            ),
                          ),
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 250),
                            curve: Curves.easeOutCubic,
                            height: _showControlPanel
                                ? 210.0
                                : (ref.watch(globalAudioProvider.select((s) => s.isVisible && s.hymn != null))
                                    ? (MediaQuery.of(context).size.width >= 600 ? 160.0 : 185.0)
                                    : (MediaQuery.of(context).size.width >= 600 ? 40.0 : 105.0)),
                          ),
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildBottomHymnNavigator(int pageIndex, bool isDark, ThemeData theme) {
    final hasPrev = pageIndex > 0;
    final hasNext = pageIndex < _sortedHymns.length - 1;
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF334155).withValues(alpha: 0.8) : const Color(0xFFE2E8F0);

    return Container(
      margin: const EdgeInsets.only(top: 28, bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor, width: 1.1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          TextButton.icon(
            onPressed: hasPrev ? () => _goToAdjacentHymn(-1) : null,
            icon: const Icon(Icons.chevron_left_rounded, size: 20),
            label: Text(
              'Anterior',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.primary,
              disabledForegroundColor: isDark ? Colors.white24 : Colors.black26,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
          ),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              setState(() {
                _lockSwipe = !_lockSwipe;
                _savePreferences();
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _lockSwipe ? Icons.lock_rounded : Icons.swipe_rounded,
                    size: 15,
                    color: _lockSwipe
                        ? theme.colorScheme.primary
                        : (isDark ? Colors.white54 : Colors.black45),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${pageIndex + 1} de ${_sortedHymns.length}',
                    style: GoogleFonts.outfit(
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white70 : Colors.black54,
                    ),
                  ),
                ],
              ),
            ),
          ),
          TextButton(
            onPressed: hasNext ? () => _goToAdjacentHymn(1) : null,
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.primary,
              disabledForegroundColor: isDark ? Colors.white24 : Colors.black26,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Siguiente',
                  style: GoogleFonts.outfit(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right_rounded, size: 20),
              ],
            ),
          ),
        ],
      ),
    );
  }

  int? _parseRomanNumeral(String input) {
    final clean = input.toUpperCase().trim();
    final RegExp romanRegExp = RegExp(r'^(XII|XI|X|IX|VIII|VII|VI|V|IV|III|II|I)$');
    if (!romanRegExp.hasMatch(clean)) return null;
    
    const map = {
      'I': 1,
      'II': 2,
      'III': 3,
      'IV': 4,
      'V': 5,
      'VI': 6,
      'VII': 7,
      'VIII': 8,
      'IX': 9,
      'X': 10,
      'XI': 11,
      'XII': 12,
    };
    return map[clean];
  }

  static bool _hasBlockHeader(String firstLine) {
    if (Hymn.matchStructuralHeader(firstLine) != null) return true;
    final RegExp verseRegExp = RegExp(
      r'^(\d+|[IVXivx]+|estrofa\s*\d+)(?:\s*[\.\-:\s]|$)', 
      caseSensitive: false,
    );
    return verseRegExp.hasMatch(firstLine);
  }

  List<String> _getMergedBlocks(String lyrics) {
    final List<String> rawBlocks = lyrics.split('\n\n');
    final List<String> merged = [];

    for (final block in rawBlocks) {
      final trimmedBlock = block.trim();
      if (trimmedBlock.isEmpty) continue;
      
      if (merged.isEmpty) {
        merged.add(trimmedBlock);
      } else {
        final lastBlock = merged.last;
        final firstLineLast = lastBlock.split('\n').first.trim();
        final firstLineCurrent = trimmedBlock.split('\n').first.trim();
        
        final prevHasPrefix = _hasBlockHeader(firstLineLast);
        final currentHasPrefix = _hasBlockHeader(firstLineCurrent);
        
        if (prevHasPrefix && !currentHasPrefix) {
          // Fusionar con el bloque anterior
          merged[merged.length - 1] = '$lastBlock\n\n$trimmedBlock';
        } else {
          merged.add(trimmedBlock);
        }
      }
    }
    return merged;
  }

  Widget _buildLyricsBlock(BuildContext context, Hymn hymn, String block, double fontSize, bool isDark, ThemeData theme) {
    final trimmed = block.trim();
    if (trimmed.isEmpty) return const SizedBox();

    final lines = trimmed.split('\n');
    final firstLine = lines.first.trim();

    final structMatch = Hymn.matchStructuralHeader(firstLine);
    final isChorus = structMatch != null;

    if (isChorus) {
      String keyword = structMatch.header.toLowerCase();

      // Convertir coro con número romano (ej: "coro ii" -> "coro 2")
      final RegExp coroRomanRegExp = RegExp(r'^coro\s+([ivx]+)$', caseSensitive: false);
      final coroRomanMatch = coroRomanRegExp.firstMatch(keyword);
      if (coroRomanMatch != null) {
        final romanPart = coroRomanMatch.group(1)!;
        final decimal = _parseRomanNumeral(romanPart);
        if (decimal != null) {
          keyword = 'coro $decimal';
        }
      }

      final String headerText = keyword.toUpperCase();
      final String firstLineContent = structMatch.rest;
      
      final restOfLines = lines.skip(1).toList();
      final List<String> bodyLines = [];
      if (firstLineContent.isNotEmpty) {
        bodyLines.add(firstLineContent);
      }
      bodyLines.addAll(restOfLines);
      
      final chorusWidget = Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 16.0),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: isDark
                ? [
                    const Color(0xFF6366F1).withValues(alpha: 0.10),
                    const Color(0xFF4F46E5).withValues(alpha: 0.03),
                  ]
                : [
                    theme.colorScheme.primary.withValues(alpha: 0.08),
                    theme.colorScheme.primary.withValues(alpha: 0.02),
                  ],
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isDark
                ? const Color(0xFF6366F1).withValues(alpha: 0.25)
                : theme.colorScheme.primary.withValues(alpha: 0.20),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: (isDark ? const Color(0xFF6366F1) : theme.colorScheme.primary).withValues(alpha: isDark ? 0.08 : 0.03),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 4.5,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: isDark
                          ? [const Color(0xFF818CF8), const Color(0xFF4F46E5)]
                          : [theme.colorScheme.primary, theme.colorScheme.secondary],
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18.0, 18.0, 18.0, 20.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4.5),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF6366F1).withValues(alpha: 0.22)
                                : theme.colorScheme.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                              color: isDark
                                  ? const Color(0xFF818CF8).withValues(alpha: 0.35)
                                  : theme.colorScheme.primary.withValues(alpha: 0.25),
                              width: 0.8,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.auto_awesome_rounded,
                                size: 11,
                                color: isDark ? const Color(0xFFA5B4FC) : theme.colorScheme.primary,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                headerText,
                                style: GoogleFonts.outfit(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: isDark ? const Color(0xFFC7D2FE) : theme.colorScheme.primary,
                                  letterSpacing: 2.0,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            for (final line in bodyLines) ...[
                              Wrap(
                                alignment: WrapAlignment.center,
                                crossAxisAlignment: WrapCrossAlignment.end,
                                children: _buildLineWithChords(Hymn.formatLineCasing(line), fontSize, isDark, theme, isItalic: true),
                              ),
                              if (line != bodyLines.last)
                                SizedBox(height: _showChords && line.contains('[') ? 10 : 4),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return RepaintBoundary(child: chorusWidget);
    } else {
      final lines = trimmed.split('\n');
      Widget verseWidget;
      String? parsedNumber;
      String firstLineRest = '';
      
      if (lines.isNotEmpty) {
        // 1. Intentar con número árabe (1, 2, 3...)
        final arabicMatch = RegExp(r'^(\d+)(?:\s*\.\s*|\s*\-\s*|\s+|$)(.*)').firstMatch(lines.first);
        if (arabicMatch != null) {
          parsedNumber = arabicMatch.group(1);
          firstLineRest = arabicMatch.group(2)?.trim() ?? '';
        } else {
          // 2. Intentar con número romano (I, II, III...)
          final romanMatch = RegExp(r'^([IVXivx]+)(\s*\.\s*|\s*\-\s*|\s+|$)(.*)').firstMatch(lines.first);
          if (romanMatch != null) {
            final romanStr = romanMatch.group(1)!;
            final converted = _parseRomanNumeral(romanStr);
            if (converted != null) {
              final separator = romanMatch.group(2) ?? '';
              final restText = romanMatch.group(3) ?? '';
              if (romanStr.toLowerCase() == 'vi' && !separator.contains('.') && !separator.contains('-') && restText.trim().isNotEmpty) {
                // Falso positivo: es la palabra "Vi" (del verbo ver), no el número romano VI.
              } else {
                parsedNumber = converted.toString();
                firstLineRest = restText.trim();
              }
            }
          }
        }
      }
      
      if (parsedNumber != null) {
        final rawRest = [firstLineRest, ...lines.skip(1)].join('\n').trim();
        final rest = rawRest.split('\n').map((l) => Hymn.formatLineCasing(l)).join('\n');
        
        verseWidget = Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 12.0),
          padding: const EdgeInsets.symmetric(horizontal: 12.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFF1F5F9),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF38BDF8).withValues(alpha: 0.40)
                        : const Color(0xFF0EA5E9).withValues(alpha: 0.35),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: (isDark ? const Color(0xFF38BDF8) : Colors.black).withValues(alpha: isDark ? 0.14 : 0.04),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: Text(
                  parsedNumber,
                  style: GoogleFonts.outfit(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  for (final line in rest.split('\n')) ...[
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.end,
                      children: _buildLineWithChords(line, fontSize, isDark, theme),
                    ),
                    if (line != rest.split('\n').last)
                      SizedBox(height: _showChords && line.contains('[') ? 10 : 4),
                  ],
                ],
              ),
            ],
          ),
        );
      } else {
        final textToDisplay = trimmed.split('\n').map((l) => Hymn.formatLineCasing(l)).join('\n');
        verseWidget = Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 12.0),
          padding: const EdgeInsets.symmetric(horizontal: 12.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (final line in textToDisplay.split('\n')) ...[
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  children: _buildLineWithChords(line, fontSize, isDark, theme),
                ),
                if (line != textToDisplay.split('\n').last)
                  SizedBox(height: _showChords && line.contains('[') ? 10 : 4),
              ],
            ],
          ),
        );
      }
      
      return RepaintBoundary(child: verseWidget);
    }
  }

  List<Widget> _buildLineWithChords(String line, double fontSize, bool isDark, ThemeData theme, {bool isItalic = false}) {
    line = ChordTransposerService.normalizeEmbeddedChords(line);
    final RegExp blockRegex = RegExp(r'((?:\[[^\]]+\]\s*)+)');
    final matchesList = blockRegex.allMatches(line).toList();

    if (matchesList.isEmpty || !_showChords) {
      final cleanLine = line.replaceAll(RegExp(r'\[[^\]]+\]'), '');
      return [
        Text(
          cleanLine,
          textAlign: TextAlign.center,
          style: GoogleFonts.nunito(
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
            fontStyle: isItalic ? FontStyle.italic : FontStyle.normal,
            color: isDark ? Colors.white.withValues(alpha: 0.85) : theme.colorScheme.onSurface,
            height: 1.5,
          ),
        )
      ];
    }

    final List<Widget> inlineWidgets = [];

    // 1. Texto plano antes del primer bloque de acordes
    if (matchesList.first.start > 0) {
      final textBefore = line.substring(0, matchesList.first.start);
      if (textBefore.isNotEmpty) {
        inlineWidgets.add(
          Text(
            textBefore,
            style: GoogleFonts.nunito(
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              fontStyle: isItalic ? FontStyle.italic : FontStyle.normal,
              color: isDark ? Colors.white.withValues(alpha: 0.85) : theme.colorScheme.onSurface,
            ),
          ),
        );
      }
    }

    for (int i = 0; i < matchesList.length; i++) {
      final match = matchesList[i];
      final chordBlock = match.group(0)!;
      final rawChords = RegExp(r'\[([^\]]+)\]')
          .allMatches(chordBlock)
          .map((m) => m.group(1)!)
          .toList();

      final displayedChords = rawChords.map((rc) {
        final transposedChord = ChordTransposerService.transposeSingleChord(rc, _transposeOffset);
        return Hymn.convertChordNotation(transposedChord, ref.read(notationProvider));
      }).toList();

      final nextMatchStart = (i == matchesList.length - 1)
          ? line.length
          : matchesList[i + 1].start;

      final textUnder = line.substring(match.end, nextMatchStart);
      final chordFontSize = fontSize * 0.65;
      final minChordWidth = displayedChords.fold<double>(
        0.0,
        (sum, chord) => sum + (chord.length * (chordFontSize * 0.58)) + 4.0,
      );

      inlineWidgets.add(
        ConstrainedBox(
          constraints: BoxConstraints(minWidth: minChordWidth),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final displayedChord in displayedChords) ...[
                    InkWell(
                      onTap: () => ChordDiagramDialog.show(context, displayedChord),
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                        child: Text(
                          displayedChord,
                          style: GoogleFonts.outfit(
                            fontSize: chordFontSize,
                            fontWeight: FontWeight.w900,
                            color: Colors.amber[600],
                          ),
                        ),
                      ),
                    ),
                    if (displayedChord != displayedChords.last)
                      const SizedBox(width: 4),
                  ],
                ],
              ),
              Text(
                textUnder.isEmpty ? ' ' : textUnder,
                style: GoogleFonts.nunito(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w600,
                  fontStyle: isItalic ? FontStyle.italic : FontStyle.normal,
                  color: isDark ? Colors.white.withValues(alpha: 0.85) : theme.colorScheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return inlineWidgets;
  }

  Widget _buildNotationPill(String notationType, String label, ThemeData theme, bool isDark) {
    final currentNotation = ref.watch(notationProvider);
    final isSelected = currentNotation == notationType;
    return GestureDetector(
      onTap: () {
        ref.read(notationProvider.notifier).setNotation(notationType);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: isSelected 
            ? theme.colorScheme.primary 
            : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: GoogleFonts.outfit(
            fontSize: 10.5,
            fontWeight: FontWeight.bold,
            color: isSelected 
              ? Colors.white 
              : (isDark ? Colors.white60 : Colors.black54),
          ),
        ),
      ),
    );
  }

  void _showEditHymnDialog(BuildContext context, WidgetRef ref, Hymn hymn) {
    final titleController = TextEditingController(text: hymn.title);
    final parsedTone = Hymn.parseToneComponents(hymn.tone);
    String rawToneNote = hymn.toneNote.isNotEmpty ? hymn.toneNote : (parsedTone['toneNote'] ?? '');
    
    bool isInitialMinor = rawToneNote.endsWith('m') ||
        rawToneNote.toLowerCase().contains('menor') ||
        rawToneNote.endsWith('M');
    String selectedMode = isInitialMinor ? 'Menor' : 'Mayor';

    String cleanRootNote = rawToneNote;
    if (cleanRootNote.endsWith('m') && cleanRootNote.length > 1) {
      cleanRootNote = cleanRootNote.substring(0, cleanRootNote.length - 1);
    } else if (cleanRootNote.toLowerCase().endsWith('menor')) {
      cleanRootNote = cleanRootNote.replaceAll(RegExp(r'menor', caseSensitive: false), '').trim();
    }
    final toneNoteController = TextEditingController(text: cleanRootNote);
    final beatsController = TextEditingController(
      text: hymn.beats.isNotEmpty ? hymn.beats : parsedTone['beats'],
    );
    final timeSignatureController = TextEditingController(
      text: hymn.timeSignature.isNotEmpty ? hymn.timeSignature : parsedTone['timeSignature'],
    );
    final lyricsController = TextEditingController(text: hymn.lyrics);
    final audioUrlController = TextEditingController(text: hymn.audioUrl);
    final formKey = GlobalKey<FormState>();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    // Saneamos la colección seleccionada para que sea una de las tres principales del dropdown,
    // previniendo aserciones de Flutter al construir el DropdownButtonFormField y bloqueos de interfaz.
    final validCollections = const ['iump', 'especiales', 'coros'];
    String selectedCollection = validCollections.contains(hymn.collection)
        ? hymn.collection
        : 'iump';
    String selectedCategory = hymn.category;
    bool markAsReviewed = hymn.isReviewed;

    // Variables de estado locales para la subida y grabación de audio
    bool isUploading = false;
    double uploadProgress = 0.0;
    String uploadStatusText = '';

    bool isRecording = false;
    int recordingSeconds = 0;
    AudioRecorder? recorder;
    Timer? recordingTimer;

    Future<void> pickAndUploadAudio(void Function(void Function()) dialogSetState) async {
      try {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.audio,
        );
        if (result == null || result.files.isEmpty) return;

        final file = result.files.first;
        final fileSizeMB = file.size / (1024 * 1024);

        if (fileSizeMB > 20.0) {
          final proceed = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Archivo pesado'),
              content: Text(
                'El archivo seleccionado mide ${fileSizeMB.toStringAsFixed(1)} MB, lo cual supera el límite recomendado de 20 MB.\n\n¿Deseas subirlo de todas formas?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Cancelar'),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Subir de todas formas'),
                ),
              ],
            ),
          );
          if (proceed != true) return;
        }

        dialogSetState(() {
          isUploading = true;
          uploadProgress = 0.0;
          uploadStatusText = 'Preparando subida...';
        });

        String ext = file.extension ?? 'mp3';

        dialogSetState(() {
          uploadStatusText = 'Subiendo a la nube...';
        });

        final storageRef = FirebaseStorage.instance
            .ref()
            .child('audios/canto_${hymn.collection}_${hymn.id}.$ext');

        UploadTask uploadTask;
        if (kIsWeb) {
          if (file.bytes == null) {
            throw Exception('No se pudieron leer los bytes del archivo en web.');
          }
          uploadTask = storageRef.putData(
            file.bytes!,
            SettableMetadata(contentType: 'audio/mpeg'),
          );
        } else {
          if (file.path == null) {
            throw Exception('Ruta de archivo no válida.');
          }
          File fileToUpload = File(file.path!);
          uploadTask = storageRef.putFile(
            fileToUpload,
            SettableMetadata(contentType: ext == 'm4a' ? 'audio/mp4' : 'audio/mpeg'),
          );
        }

        uploadTask.snapshotEvents.listen((TaskSnapshot snapshot) {
          final progress = snapshot.bytesTransferred / snapshot.totalBytes;
          dialogSetState(() {
            uploadProgress = progress.isNaN || progress.isInfinite ? 0.0 : progress;
            uploadStatusText = 'Subiendo: ${(uploadProgress * 100).toInt()}%';
          });
        }, onError: (e) {
          debugPrint('>>> Error en flujo de subida: $e');
        });

        final snapshot = await uploadTask;
        final downloadUrl = await snapshot.ref.getDownloadURL();

        dialogSetState(() {
          isUploading = false;
          audioUrlController.text = downloadUrl;
        });

        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Audio subido con éxito.'),
              backgroundColor: Colors.green,
            ),
          );
        }
      } catch (e) {
        dialogSetState(() {
          isUploading = false;
        });
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Error al subir archivo: $e'),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
      }
    }

    Future<void> processYoutubeUrl(void Function(void Function()) dialogSetState) async {
      final inputUrl = audioUrlController.text.trim();
      if (inputUrl.isEmpty || (!inputUrl.contains('youtube.com') && !inputUrl.contains('youtu.be'))) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Ingresa una URL válida de YouTube.'),
              backgroundColor: Colors.orange,
            ),
          );
        }
        return;
      }

      dialogSetState(() {
        audioUrlController.text = inputUrl;
      });

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('🎵 Enlace de YouTube guardado. Cierra y vuelve a abrir el himno para ver el reproductor.'),
            backgroundColor: Colors.green,
            duration: Duration(seconds: 4),
          ),
        );
      }
    }

    Future<void> startRecording(void Function(void Function()) dialogSetState) async {
      try {
        final hasPermission = await Permission.microphone.request().isGranted;
        if (!hasPermission) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Permiso de micrófono denegado.'),
                backgroundColor: Colors.redAccent,
              ),
            );
          }
          return;
        }

        recorder = AudioRecorder();
        final tempDir = await getTemporaryDirectory();
        final path = '${tempDir.path}/canto_${hymn.collection}_${hymn.id}.m4a';

        const config = RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 64000,
          sampleRate: 44100,
          numChannels: 1,
        );

        await recorder!.start(config, path: path);

        dialogSetState(() {
          isRecording = true;
          recordingSeconds = 0;
        });

        recordingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
          dialogSetState(() {
            recordingSeconds++;
          });
        });
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Error al iniciar grabación: $e'),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
      }
    }

    Future<void> stopAndUploadRecording(void Function(void Function()) dialogSetState) async {
      try {
        recordingTimer?.cancel();
        final path = await recorder?.stop();
        await recorder?.dispose();
        recorder = null;

        dialogSetState(() {
          isRecording = false;
        });

        if (path == null) {
          throw Exception('No se generó el archivo de grabación.');
        }

        dialogSetState(() {
          isUploading = true;
          uploadProgress = 0.0;
          uploadStatusText = 'Subiendo grabación...';
        });

        final storageRef = FirebaseStorage.instance
            .ref()
            .child('audios/canto_${hymn.collection}_${hymn.id}.m4a');

        final uploadTask = storageRef.putFile(
          File(path),
          SettableMetadata(contentType: 'audio/mpeg'),
        );

        uploadTask.snapshotEvents.listen((TaskSnapshot snapshot) {
          final progress = snapshot.bytesTransferred / snapshot.totalBytes;
          dialogSetState(() {
            uploadProgress = progress.isNaN || progress.isInfinite ? 0.0 : progress;
            uploadStatusText = 'Subiendo: ${(uploadProgress * 100).toInt()}%';
          });
        });

        final snapshot = await uploadTask;
        final downloadUrl = await snapshot.ref.getDownloadURL();

        dialogSetState(() {
          isUploading = false;
          audioUrlController.text = downloadUrl;
        });

        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Grabación subida con éxito.'),
              backgroundColor: Colors.green,
            ),
          );
        }
      } catch (e) {
        dialogSetState(() {
          isUploading = false;
          isRecording = false;
        });
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Error al subir grabación: $e'),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
      }
    }

    Future<void> deleteAudioFile(void Function(void Function()) dialogSetState) async {
      final url = audioUrlController.text.trim();
      if (url.isEmpty) return;

      final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('¿Eliminar audio?'),
          content: const Text(
            'Se eliminará de forma permanente el archivo de audio físico almacenado en la nube. Esta acción no se puede deshacer.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Eliminar definitivamente'),
            ),
          ],
        ),
      );
      if (confirm != true) return;

      dialogSetState(() {
        isUploading = true;
        uploadStatusText = 'Eliminando archivo...';
      });

      try {
        if (url.contains('firebasestorage.googleapis.com')) {
          final storageRef = FirebaseStorage.instance.refFromURL(url);
          await storageRef.delete();
        }

        dialogSetState(() {
          isUploading = false;
          audioUrlController.text = '';
        });

        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Audio eliminado de la nube con éxito.'),
              backgroundColor: Colors.green,
            ),
          );
        }
      } catch (e) {
        dialogSetState(() {
          isUploading = false;
        });
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Error al eliminar archivo: $e'),
              backgroundColor: Colors.redAccent,
            ),
          );
        }
      }
    }

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Editar Himno ${hymn.id}',
                          style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          'Editor activo: ${ref.watch(currentAdminNameProvider) ?? "Administrador"}',
                          style: GoogleFonts.nunito(
                            fontSize: 12,
                            color: isDark ? Colors.amber.shade300 : Colors.amber.shade800,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Mejorar Ortografía y Puntuación con IA',
                    icon: const Icon(Icons.auto_awesome_rounded, color: Colors.amber),
                    onPressed: () async {
                      if (lyricsController.text.trim().isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Ingresa la letra antes de pulir con IA')),
                        );
                        return;
                      }
                      final result = await GeminiAiService.correctHymnGrammar(
                        context: context,
                        title: titleController.text.trim(),
                        lyrics: lyricsController.text.trim(),
                      );
                      if (result != null) {
                        titleController.text = result['title']!;
                        lyricsController.text = result['lyrics']!;
                      }
                    },
                  ),
                ],
              ),
              content: Form(
                key: formKey,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextFormField(
                        controller: titleController,
                        decoration: const InputDecoration(labelText: 'Título'),
                        textCapitalization: TextCapitalization.sentences,
                        validator: (value) {
                          if (value == null || value.isEmpty) return 'Requerido';
                          return null;
                        },
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            flex: 1,
                            child: TextFormField(
                              controller: toneNoteController,
                              decoration: const InputDecoration(
                                labelText: 'Tono (ej: RE, D)',
                                isDense: true,
                              ),
                              textCapitalization: TextCapitalization.characters,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 1,
                            child: DropdownButtonFormField<String>(
                              value: selectedMode,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Modo',
                                isDense: true,
                              ),
                              items: const [
                                DropdownMenuItem(value: 'Mayor', child: Text('Mayor (M)')),
                                DropdownMenuItem(value: 'Menor', child: Text('Menor (m)')),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() {
                                    selectedMode = val;
                                  });
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            flex: 1,
                            child: TextFormField(
                              controller: beatsController,
                              decoration: const InputDecoration(
                                labelText: 'Tiempos (ej: 3)',
                                isDense: true,
                              ),
                              keyboardType: TextInputType.number,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 1,
                            child: TextFormField(
                              controller: timeSignatureController,
                              decoration: const InputDecoration(
                                labelText: 'Métrica (ej: 4/4)',
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            flex: 1,
                            child: DropdownButtonFormField<String>(
                              value: selectedCollection,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Sección',
                                isDense: true,
                              ),
                              items: const [
                                DropdownMenuItem(value: 'iump', child: Text('Himnario IUMP', overflow: TextOverflow.ellipsis)),
                                DropdownMenuItem(value: 'especiales', child: Text('Alabanzas Esp.', overflow: TextOverflow.ellipsis)),
                                DropdownMenuItem(value: 'coros', child: Text('Coros Avivamiento', overflow: TextOverflow.ellipsis)),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() {
                                    selectedCollection = val;
                                    selectedCategory = '';
                                  });
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 1,
                            child: DropdownButtonFormField<String>(
                              value: _getValidCategoryValueForEdit(selectedCollection, selectedCategory),
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Categoría',
                                isDense: true,
                              ),
                              items: _getCategoryDropdownItemsForEdit(selectedCollection),
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() {
                                    selectedCategory = val;
                                  });
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: audioUrlController,
                        decoration: const InputDecoration(
                          labelText: 'URL del Audio (Enlace Firebase Storage / MP3)',
                          prefixIcon: Icon(Icons.music_video_rounded),
                        ),
                        keyboardType: TextInputType.url,
                      ),
                      const SizedBox(height: 8),

                      // Panel de subida en curso
                      if (isUploading)
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            children: [
                              Text(
                                uploadStatusText,
                                style: GoogleFonts.nunito(fontSize: 12, fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 6),
                              if (uploadProgress > 0)
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: uploadProgress,
                                    minHeight: 6,
                                  ),
                                )
                              else
                                const SizedBox(
                                  height: 6,
                                  child: LinearProgressIndicator(),
                                ),
                            ],
                          ),
                        ),

                      // Panel de grabación activa
                      if (isRecording)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          margin: const EdgeInsets.only(top: 8),
                          decoration: BoxDecoration(
                            color: Colors.red.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.red.withValues(alpha: 0.15)),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.fiber_manual_record, color: Colors.red, size: 16)
                                      .animate(onPlay: (controller) => controller.repeat())
                                      .fadeIn(duration: 500.ms)
                                      .fadeOut(duration: 500.ms),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Grabando: ${_formatDuration(Duration(seconds: recordingSeconds))}',
                                    style: GoogleFonts.outfit(
                                      fontWeight: FontWeight.bold,
                                      color: Colors.red[700],
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.red,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                icon: const Icon(Icons.stop, size: 16),
                                label: const Text('Detener y subir', style: TextStyle(fontSize: 12)),
                                onPressed: isUploading ? null : () => stopAndUploadRecording(setState),
                              ),
                            ],
                          ),
                        ),

                      if (!isUploading && !isRecording)
                        Padding(
                          padding: const EdgeInsets.only(top: 8.0),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  elevation: 0,
                                  backgroundColor: theme.colorScheme.primaryContainer,
                                  foregroundColor: theme.colorScheme.onPrimaryContainer,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                icon: const Icon(Icons.file_upload_outlined, size: 18),
                                label: Text('Subir Archivo', style: GoogleFonts.nunito(fontSize: 12, fontWeight: FontWeight.bold)),
                                onPressed: () => pickAndUploadAudio(setState),
                              ),
                              if (!kIsWeb)
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    elevation: 0,
                                    backgroundColor: Colors.amber.withValues(alpha: 0.15),
                                    foregroundColor: Colors.amber[900],
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                  icon: const Icon(Icons.mic_none_rounded, size: 18),
                                  label: Text('Grabar Audio', style: GoogleFonts.nunito(fontSize: 12, fontWeight: FontWeight.bold)),
                                  onPressed: () => startRecording(setState),
                                ),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  elevation: 0,
                                  backgroundColor: Colors.redAccent.withValues(alpha: 0.15),
                                  foregroundColor: Colors.redAccent,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                icon: const Icon(Icons.cloud_download_rounded, size: 18),
                                label: Text('Extraer YouTube', style: GoogleFonts.nunito(fontSize: 12, fontWeight: FontWeight.bold)),
                                onPressed: () => processYoutubeUrl(setState),
                              ),
                              if (audioUrlController.text.isNotEmpty)
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    elevation: 0,
                                    backgroundColor: Colors.redAccent.withValues(alpha: 0.1),
                                    foregroundColor: Colors.redAccent,
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                                  label: Text('Eliminar', style: GoogleFonts.nunito(fontSize: 12, fontWeight: FontWeight.bold)),
                                  onPressed: () => deleteAudioFile(setState),
                                ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 12),
                      const SizedBox(height: 12),
                      // Encabezado Asistente de Acordes
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.piano_rounded, size: 18, color: theme.colorScheme.primary),
                              const SizedBox(width: 6),
                              Text(
                                'Asistente de Acordes:',
                                style: GoogleFonts.outfit(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: theme.colorScheme.onSurface,
                                ),
                              ),
                            ],
                          ),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.redAccent,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            ),
                            icon: const Icon(Icons.cleaning_services_rounded, size: 15),
                            label: Text(
                              'Borrar acordes',
                              style: GoogleFonts.nunito(fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                            onPressed: () {
                              lyricsController.text = lyricsController.text.replaceAll(RegExp(r'\[[^\]]*\]'), '');
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Se limpiaron todos los acordes del canto', style: GoogleFonts.nunito()),
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),

                      // Botón Constructor de Acordes Compuestos
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                            side: BorderSide(color: theme.colorScheme.primary.withValues(alpha: 0.3)),
                          ),
                          icon: const Icon(Icons.tune_rounded, size: 16),
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '🎼 Constructor de Acordes (Compuestos, Séptimas, Slash)',
                              style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                          ),
                          onPressed: () {
                            _showInteractiveChordBuilderModal(context, lyricsController, theme, isDark);
                          },
                        ),
                      ),
                      const SizedBox(height: 8),

                      // Paleta Rápida de Acordes de Alabanza (1-Tap direct insert)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(),
                        child: Row(
                          children: [
                            for (final chord in [
                              'MIm', 'LAm', 'REm', 'SIm', 'SOL', 'DO', 'RE', 'FA', 'LA', 'MI',
                              'DO7', 'SOL7', 'FA#m', 'SI7', 'SIb', 'DOmaj7', 'SOL#m'
                            ])
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: InkWell(
                                  onTap: () {
                                    final text = lyricsController.text;
                                    final selection = lyricsController.selection;
                                    final chordTag = '[$chord]';
                                    final start = selection.start;
                                    final end = selection.end;

                                    if (start < 0) {
                                      lyricsController.text = '$text$chordTag';
                                      lyricsController.selection = TextSelection.collapsed(offset: lyricsController.text.length);
                                    } else {
                                      final newText = text.replaceRange(start, end, chordTag);
                                      lyricsController.text = newText;
                                      lyricsController.selection = TextSelection.collapsed(offset: start + chordTag.length);
                                    }
                                  },
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: theme.colorScheme.primary.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: theme.colorScheme.primary.withValues(alpha: 0.25),
                                      ),
                                    ),
                                    child: Text(
                                      chord,
                                      style: GoogleFonts.outfit(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.bold,
                                        color: theme.colorScheme.primary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      HymnStructureToolbar(controller: lyricsController),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: lyricsController,
                        decoration: const InputDecoration(
                          labelText: 'Letra',
                          alignLabelWithHint: true,
                          border: OutlineInputBorder(),
                        ),
                        maxLines: 12,
                        validator: (value) {
                          if (value == null || value.isEmpty) return 'Requerido';
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),
                      // Casilla de verificación: Marcar como Canto Revisado y Listo
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: (markAsReviewed ? const Color(0xFF10B981) : Colors.amber).withValues(alpha: isDark ? 0.12 : 0.08),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: (markAsReviewed ? const Color(0xFF10B981) : Colors.amber).withValues(alpha: 0.35),
                            width: 1.1,
                          ),
                        ),
                        child: CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: markAsReviewed,
                          activeColor: const Color(0xFF10B981),
                          title: Row(
                            children: [
                              Icon(
                                markAsReviewed ? Icons.verified_rounded : Icons.pending_actions_rounded,
                                size: 18,
                                color: markAsReviewed ? const Color(0xFF10B981) : Colors.amber.shade700,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Marcar como Canto Revisado y Listo',
                                  style: GoogleFonts.outfit(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13.5,
                                    color: isDark ? Colors.white : Colors.black87,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          subtitle: Text(
                            markAsReviewed && hymn.isReviewed && hymn.formattedReviewedDate != null
                                ? 'Última revisión efectiva: ${hymn.formattedReviewedDate}'
                                : (markAsReviewed
                                    ? 'Se registrará con la fecha de hoy al guardar'
                                    : 'Sin marcar como revisado'),
                            style: GoogleFonts.nunito(
                              fontSize: 11.5,
                              color: isDark ? Colors.white70 : Colors.black54,
                            ),
                          ),
                          onChanged: (val) {
                            setState(() {
                              markAsReviewed = val ?? false;
                            });
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    recordingTimer?.cancel();
                    recorder?.dispose();
                    Navigator.pop(context);
                  },
                  child: Text('Cancelar', style: GoogleFonts.nunito()),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: (isUploading || isRecording) ? null : () async {
                    if (formKey.currentState!.validate()) {
                      await LocalHymnStorageService.saveLocalHymnEdit(
                        hymn.collection,
                        hymn.id,
                        lyricsController.text.trim(),
                      );

                      String finalToneNote = toneNoteController.text.trim();
                      if (finalToneNote.isNotEmpty) {
                        String rootNote = finalToneNote.toUpperCase();
                        if (rootNote.endsWith('M')) {
                          rootNote = rootNote.substring(0, rootNote.length - 1);
                        }
                        if (selectedMode == 'Menor') {
                          finalToneNote = '${rootNote}m';
                        } else {
                          finalToneNote = rootNote;
                        }
                      }

                      final hasRealChanges =
                          titleController.text.trim().toUpperCase() != hymn.title.trim().toUpperCase() ||
                          finalToneNote != hymn.toneNote ||
                          beatsController.text.trim() != hymn.beats.trim() ||
                          timeSignatureController.text.trim() != hymn.timeSignature.trim() ||
                          lyricsController.text.trim() != hymn.lyrics.trim() ||
                          audioUrlController.text.trim() != hymn.audioUrl.trim() ||
                          selectedCategory.trim() != hymn.category.trim() ||
                          selectedCollection != hymn.collection;

                      final String? finalReviewedAt;
                      final bool shouldClearReviewedAt;
                      if (!markAsReviewed) {
                        finalReviewedAt = null;
                        shouldClearReviewedAt = true;
                      } else {
                        shouldClearReviewedAt = false;
                        if (hasRealChanges || !hymn.isReviewed) {
                          finalReviewedAt = DateTime.now().toIso8601String();
                        } else {
                          finalReviewedAt = hymn.reviewedAt;
                        }
                      }

                      final messenger = ScaffoldMessenger.of(context);
                      final isMoving = selectedCollection != hymn.collection;

                      Navigator.pop(context); // Cerrar diálogo de inmediato
                      if (isMoving) {
                        if (this.context.mounted) {
                          if (this.context.canPop()) {
                            this.context.pop();
                          } else {
                            this.context.go('/hymns');
                          }
                        }
                      }

                      // Ejecutar la actualización en Riverpod después de que la navegación se complete
                      Future.delayed(const Duration(milliseconds: 100), () {
                        final activeAdmin = ref.read(currentAdminNameProvider) ?? 'Admin';
                        if (isMoving) {
                          ref.read(hymnsProvider(hymn.collection).notifier).moveHymnTo(
                            hymn.copyWith(
                              title: titleController.text.trim(),
                              toneNote: finalToneNote,
                              beats: beatsController.text.trim(),
                              timeSignature: timeSignatureController.text.trim(),
                              lyrics: lyricsController.text.trim(),
                              audioUrl: audioUrlController.text.trim(),
                              category: selectedCategory,
                              reviewedAt: finalReviewedAt,
                              clearReviewedAt: shouldClearReviewedAt,
                              reviewedBy: finalReviewedAt != null ? (hymn.reviewedBy ?? activeAdmin) : null,
                              clearReviewedBy: shouldClearReviewedAt,
                              lastEditedBy: activeAdmin,
                              lastEditedAt: DateTime.now().toIso8601String(),
                            ),
                            selectedCollection,
                          );
                        } else {
                          ref.read(hymnsProvider(hymn.collection).notifier).saveHymn(
                            id: hymn.id,
                            title: titleController.text.trim(),
                            toneNote: finalToneNote,
                            beats: beatsController.text.trim(),
                            timeSignature: timeSignatureController.text.trim(),
                            lyrics: lyricsController.text.trim(),
                            isNew: false,
                            audioUrl: audioUrlController.text.trim(),
                            category: selectedCategory,
                            sheetMusicUrls: hymn.sheetMusicUrls,
                            reviewedAt: finalReviewedAt,
                            clearReviewedAt: shouldClearReviewedAt,
                            reviewedBy: finalReviewedAt != null ? (hymn.reviewedBy ?? activeAdmin) : null,
                            clearReviewedBy: shouldClearReviewedAt,
                            lastEditedBy: activeAdmin,
                          );
                        }

                        // Mantener sincronizado el historial de recientes inmediatamente
                        ref.read(recentHymnsProvider.notifier).updateHymnTone(
                          '${hymn.collection}-${hymn.id}',
                          finalToneNote,
                        );

                        messenger.showSnackBar(
                          SnackBar(
                            content: Text(
                              finalReviewedAt != null
                                  ? (hasRealChanges
                                      ? 'Himno modificado y registrado con fecha de hoy'
                                      : 'Himno guardado y marcado como revisado')
                                  : 'Himno guardado con éxito',
                              style: GoogleFonts.nunito(),
                            ),
                            behavior: SnackBarBehavior.floating,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        );
                      });
                    }
                  },
                  child: Text('Guardar', style: GoogleFonts.nunito(fontWeight: FontWeight.bold)),
                ),
              ],

            );
          },
        );
      },
    );

  }

  List<DropdownMenuItem<String>> _getCategoryDropdownItemsForEdit(String collection) {
    final List<Map<String, String>> categories;
    if (collection == 'especiales') {
      categories = [
        {'id': '', 'name': 'Sin Categoría / Ninguna'},
        {'id': 'Coro Nacional', 'name': 'Coro Nacional'},
        {'id': 'Coros Unidos', 'name': 'Coros Unidos'},
      ];
    } else if (collection == 'coros') {
      categories = [
        {'id': '', 'name': 'Sin Categoría / Ninguna'},
        {'id': 'Con Acordes', 'name': 'Con Acordes'},
        {'id': 'DO', 'name': 'Tono DO'},
        {'id': 'RE', 'name': 'Tono RE'},
        {'id': 'MI', 'name': 'Tono MI'},
        {'id': 'FA', 'name': 'Tono FA'},
        {'id': 'SOL', 'name': 'Tono SOL'},
        {'id': 'LA', 'name': 'Tono LA'},
        {'id': 'SI', 'name': 'Tono SI'},
        {'id': 'Menores', 'name': 'Ritmo Menor'},
      ];
    } else {
      categories = [
        {'id': '', 'name': 'Sin Categoría / Ninguna'},
        {'id': 'Predicación', 'name': 'Predicación'},
        {'id': 'Adoración', 'name': 'Adoración'},
        {'id': 'Consagración', 'name': 'Consagración'},
        {'id': 'Santa Cena', 'name': 'Santa Cena'},
        {'id': 'Coritos', 'name': 'Coritos'},
        {'id': 'Fúnebre', 'name': 'Fúnebre'},
        {'id': 'Navidad', 'name': 'Navidad'},
      ];
    }

    return categories.map((cat) {
      return DropdownMenuItem<String>(
        value: cat['id']!,
        child: Text(cat['name']!, overflow: TextOverflow.ellipsis),
      );
    }).toList();
  }

  String _getValidCategoryValueForEdit(String collection, String category) {
    final items = _getCategoryDropdownItemsForEdit(collection);
    if (items.any((item) => item.value == category)) {
      return category;
    }
    return '';
  }

  void _showInteractiveChordBuilderModal(
    BuildContext context,
    TextEditingController lyricsController,
    ThemeData theme,
    bool isDark,
  ) {
    String selectedRoot = 'DO';
    String selectedAccidental = '';
    String selectedQuality = '';
    String selectedSlash = '';

    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final rawChord = '$selectedRoot$selectedAccidental$selectedQuality$selectedSlash';
            final chordTag = '[$rawChord]';
            final bottomPadding = 20.0 + MediaQuery.of(context).padding.bottom;

            return SafeArea(
              child: Container(
                padding: EdgeInsets.fromLTRB(20, 20, 20, bottomPadding),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF0F172A) : Colors.white,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                ),
                child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white24 : Colors.black12,
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Constructor Interactivo de Acordes',
                      style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 12),

                    // Badge de Vista Previa
                    Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.amber.withValues(alpha: 0.4), width: 1.5),
                        ),
                        child: Text(
                          chordTag,
                          style: GoogleFonts.outfit(
                            fontSize: 26,
                            fontWeight: FontWeight.w900,
                            color: Colors.amber[800],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // 1. Tónica (Nota)
                    Text('1. Nota Tónica:', style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: ['DO', 'RE', 'MI', 'FA', 'SOL', 'LA', 'SI'].map((root) {
                        final isSel = selectedRoot == root;
                        return ChoiceChip(
                          label: Text(root),
                          labelStyle: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13),
                          selected: isSel,
                          selectedColor: theme.colorScheme.primary,
                          onSelected: (val) {
                            if (val) setModalState(() => selectedRoot = root);
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),

                    // 2. Alteración
                    Text('2. Alteración:', style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: [
                        {'label': 'Natural ♮', 'val': ''},
                        {'label': 'Sostenido ♯ (#)', 'val': '#'},
                        {'label': 'Bemol ♭ (b)', 'val': 'b'},
                      ].map((alt) {
                        final isSel = selectedAccidental == alt['val'];
                        return ChoiceChip(
                          label: Text(alt['label']!),
                          labelStyle: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 12),
                          selected: isSel,
                          selectedColor: Colors.amber[700],
                          onSelected: (val) {
                            if (val) setModalState(() => selectedAccidental = alt['val']!);
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),

                    // 3. Calidad / Modo
                    Text('3. Tipo / Calidad del Acorde:', style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        {'label': 'Mayor', 'val': ''},
                        {'label': 'Menor (m)', 'val': 'm'},
                        {'label': 'Séptima (7)', 'val': '7'},
                        {'label': 'Menor 7 (m7)', 'val': 'm7'},
                        {'label': 'Mayor 7 (maj7)', 'val': 'maj7'},
                        {'label': 'Sus4', 'val': 'sus4'},
                        {'label': 'Sus2', 'val': 'sus2'},
                        {'label': '7sus4', 'val': '7sus4'},
                        {'label': 'Add9', 'val': 'add9'},
                        {'label': 'Novena (9)', 'val': '9'},
                        {'label': 'Menor 9 (m9)', 'val': 'm9'},
                        {'label': 'Mayor 9 (maj9)', 'val': 'maj9'},
                        {'label': 'Sexta (6)', 'val': '6'},
                        {'label': 'Menor 6 (m6)', 'val': 'm6'},
                        {'label': 'Onceava (11)', 'val': '11'},
                        {'label': 'Menor 11 (m11)', 'val': 'm11'},
                        {'label': 'Treceava (13)', 'val': '13'},
                        {'label': '13sus', 'val': '13sus'},
                        {'label': 'Disminuido (dim)', 'val': 'dim'},
                        {'label': 'Dim 7 (dim7)', 'val': 'dim7'},
                        {'label': 'm7(b5)', 'val': 'm7(b5)'},
                        {'label': 'Aumentado (aug)', 'val': 'aug'},
                        {'label': '7(b9)', 'val': '7(b9)'},
                        {'label': '7(#5)', 'val': '7(#5)'},
                        {'label': 'Quinta (5)', 'val': '5'},
                      ].map((qual) {
                        final isSel = selectedQuality == qual['val'];
                        return ChoiceChip(
                          label: Text(qual['label']!),
                          labelStyle: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 11.5),
                          selected: isSel,
                          selectedColor: theme.colorScheme.secondary,
                          onSelected: (val) {
                            if (val) setModalState(() => selectedQuality = qual['val']!);
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),

                    // 4. Bajo Alternativo (Slash Chord)
                    Text('4. Bajo Alternativo (Slash Chord /):', style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        '',
                        '/DO', '/RE', '/MI', '/FA', '/SOL', '/LA', '/SI',
                        '/DO#', '/RE#', '/FA#', '/SOL#', '/LA#',
                        '/REb', '/MIb', '/SOLb', '/LAb', '/SIb',
                      ].map((b) {
                        final isSel = selectedSlash == b;
                        return ChoiceChip(
                          label: Text(b.isEmpty ? 'Sin Bajo' : b),
                          labelStyle: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 11.5),
                          selected: isSel,
                          selectedColor: Colors.teal,
                          onSelected: (val) {
                            if (val) setModalState(() => selectedSlash = b);
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 20),

                    // Botón Insertar con Posicionamiento Automático del Cursor
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: theme.colorScheme.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        ),
                        icon: const Icon(Icons.add_circle_outline_rounded),
                        label: Text(
                          'Insertar $chordTag en Cursor',
                          style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                        onPressed: () {
                          final text = lyricsController.text;
                          final selection = lyricsController.selection;
                          final start = selection.start;
                          final end = selection.end;

                          if (start < 0) {
                            lyricsController.text = '$text$chordTag';
                            lyricsController.selection = TextSelection.collapsed(offset: lyricsController.text.length);
                          } else {
                            final newText = text.replaceRange(start, end, chordTag);
                            lyricsController.text = newText;
                            lyricsController.selection = TextSelection.collapsed(offset: start + chordTag.length);
                          }

                          Navigator.pop(context);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          },
        );
      },
    );

  }

  void _confirmDeleteHymn(BuildContext context, WidgetRef ref, Hymn hymn) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(
            'Eliminar Himno',
            style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
          ),
          content: Text(
            '¿Estás seguro de que deseas eliminar "${hymn.title}"? Esta acción no se puede deshacer.',
            style: GoogleFonts.nunito(fontSize: 15),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('Cancelar', style: GoogleFonts.nunito()),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.redAccent,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () async {
                await ref.read(hymnsProvider(hymn.collection).notifier).deleteHymn(hymn.id);
                if (!context.mounted) return;
                Navigator.pop(context); // Cerrar diálogo
                
                if (this.context.mounted) {
                  if (this.context.canPop()) {
                    this.context.pop();
                  } else {
                    this.context.go('/hymns');
                  }
                }
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Himno eliminado con éxito', style: GoogleFonts.nunito()),
                    behavior: SnackBarBehavior.floating,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                );
              },
              child: Text('Eliminar', style: GoogleFonts.nunito(fontWeight: FontWeight.bold, color: Colors.white)),
            ),
          ],
        );
      },
    );

  }

  Future<void> _launchYouTubeSearch(String title) async {
    final query = Uri.encodeComponent('Iglesia Unida Metodista Pentecostal $title');
    final url = Uri.parse('https://www.youtube.com/results?search_query=$query');
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('No se pudo abrir YouTube', style: GoogleFonts.nunito()),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  String _getCollectionName(String collection) {
    switch (collection) {
      case 'iump':
        return 'Himnario IUMP';
      case 'especiales':
        return 'Alabanzas Especiales';
      case 'coros':
        return 'Coros de Avivamiento';
      default:
        return collection;
    }
  }

  void _openComparisonView(BuildContext context, Hymn hymn1, Hymn hymn2) {
    showGeneralDialog(
      context: context,
      barrierDismissible: false,
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        final theme = Theme.of(dialogContext);
        final isDark = theme.brightness == Brightness.dark;
        
        return Scaffold(
          appBar: AppBar(
            title: Text(
              'Comparador Inteligente de Cantos',
              style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
            ),
            leading: IconButton(
              icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
          ),
          body: SafeArea(
            child: LayoutBuilder(
              builder: (layoutContext, constraints) {
                final isWide = constraints.maxWidth > 700;
                
                final songView1 = _buildComparisonCard(dialogContext, hymn1, hymn2.lyrics, isDark, theme, isWide);
                final songView2 = _buildComparisonCard(dialogContext, hymn2, hymn1.lyrics, isDark, theme, isWide);
                
                return Column(
                  children: [
                    Expanded(
                      child: isWide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(child: songView1),
                                const VerticalDivider(width: 1),
                                Expanded(child: songView2),
                              ],
                            )
                          : Column(
                              children: [
                                Expanded(child: songView1),
                                const Divider(height: 1, thickness: 1),
                                Expanded(child: songView2),
                              ],
                            ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: isDark ? Colors.black26 : Colors.white,
                        border: Border(
                          top: BorderSide(
                            color: isDark ? Colors.white10 : Colors.black12,
                          ),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '¿Cómo deseas resolver este duplicado/similitud?',
                            style: GoogleFonts.outfit(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 12,
                            runSpacing: 10,
                            alignment: WrapAlignment.center,
                            children: [
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.green,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: () => _resolveDuplicate(dialogContext, ref, keep: hymn2, delete: hymn1),
                                child: Text('Conservar en ${_getCollectionName(hymn2.collection)} (Eliminar ${_getCollectionName(hymn1.collection)})'),
                              ),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.green,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: () => _resolveDuplicate(dialogContext, ref, keep: hymn1, delete: hymn2),
                                child: Text('Conservar en ${_getCollectionName(hymn1.collection)} (Eliminar ${_getCollectionName(hymn2.collection)})'),
                              ),
                              TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: Colors.orange,
                                ),
                                onPressed: () => _ignoreDuplicatePair(dialogContext, ref, hymn1, hymn2),
                                child: const Text('Conservar ambos (No son duplicados)'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );

  }

  Widget _buildComparisonCard(BuildContext context, Hymn hymn, String otherLyrics, bool isDark, ThemeData theme, bool isWide) {
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.folder_open_rounded,
                size: 14,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                'ORIGEN: ${_getCollectionName(hymn.collection)}'.toUpperCase(),
                style: GoogleFonts.outfit(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${hymn.title} (ID: ${hymn.id})',
          style: GoogleFonts.outfit(
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
        if (hymn.tone.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            'Tono: ${hymn.tone}',
            style: GoogleFonts.outfit(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Colors.grey,
            ),
          ),
        ],
        const SizedBox(height: 12),
        const Divider(),
        const SizedBox(height: 12),
        Expanded(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: _buildHighlightedLyrics(hymn.lyrics, otherLyrics, isDark, theme),
          ),
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.all(16),
      child: body,
    );
  }

  Widget _buildHighlightedLyrics(String lyrics, String otherLyrics, bool isDark, ThemeData theme) {
    final otherLinesNormalized = otherLyrics
        .split('\n')
        .map((l) => l.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '').trim())
        .where((l) => l.length > 5)
        .toSet();

    final lines = lyrics.split('\n');
    final List<TextSpan> spans = [];

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i];
      final normLine = line.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '').trim();
      final isSimilar = normLine.length > 5 && otherLinesNormalized.contains(normLine);
      
      spans.add(
        TextSpan(
          text: line + (i < lines.length - 1 ? '\n' : ''),
          style: GoogleFonts.nunito(
            fontSize: 14,
            height: 1.5,
            fontWeight: isSimilar ? FontWeight.bold : FontWeight.normal,
            color: isSimilar 
              ? (isDark ? Colors.redAccent[100] : Colors.red[700]) 
              : (isDark ? Colors.white.withValues(alpha: 0.8) : Colors.black87),
            backgroundColor: isSimilar 
              ? (isDark ? Colors.red.withValues(alpha: 0.15) : Colors.red.withValues(alpha: 0.05))
              : null,
          ),
        ),
      );
    }

    return RichText(
      text: TextSpan(children: spans),
    );
  }

  Future<void> _ignoreDuplicatePair(BuildContext context, WidgetRef ref, Hymn h1, Hymn h2) async {
    final prefs = await SharedPreferences.getInstance();
    final List<String> ignoredPairs = prefs.getStringList('ignored_duplicate_pairs') ?? [];
    
    final pair1 = '${h1.collection}-${h1.id}_${h2.collection}-${h2.id}';
    final pair2 = '${h2.collection}-${h2.id}_${h1.collection}-${h1.id}';
    
    if (!ignoredPairs.contains(pair1)) ignoredPairs.add(pair1);
    if (!ignoredPairs.contains(pair2)) ignoredPairs.add(pair2);
    
    await prefs.setStringList('ignored_duplicate_pairs', ignoredPairs);
    
    _similarityCache.clear();
    ref.invalidate(allHymnsGlobalProvider);
    ref.invalidate(duplicateHymnsKeysProvider);
    ref.invalidate(ignoredDuplicatePairsProvider);
    
    if (context.mounted) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Se conservarán ambos cantos y no se volverán a mostrar como duplicados.', style: GoogleFonts.nunito()),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
    }
  }

  Future<void> _resolveDuplicate(
    BuildContext context, 
    WidgetRef ref, {
    required Hymn keep, 
    required Hymn delete,
  }) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(
            '¿Confirmar eliminación?',
            style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
          ),
          content: Text(
            '¿Estás seguro de que deseas eliminar la alabanza "${delete.title}" de la sección "${_getCollectionName(delete.collection)}"? Esta acción no se puede deshacer y conservará únicamente la versión en "${_getCollectionName(keep.collection)}".',
            style: GoogleFonts.nunito(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Eliminar definitivamente'),
            ),
          ],
        );
      },
    );
    
    if (confirm != true) return;
    
    try {
      await ref.read(hymnsProvider(delete.collection).notifier).deleteHymn(delete.id);
      
      _similarityCache.clear();
      ref.invalidate(allHymnsGlobalProvider);
      ref.invalidate(duplicateHymnsKeysProvider);
      ref.invalidate(ignoredDuplicatePairsProvider);
      
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Se eliminó "${delete.title}" correctamente.'),
            backgroundColor: Colors.green,
          ),
        );
        Navigator.of(context).pop();
        
        final parts = widget.hymnId.split('-');
        final currentCollection = parts.length > 1 ? parts[0] : 'iump';
        final idString = parts.length > 1 ? parts.sublist(1).join('-') : widget.hymnId;
        final currentId = int.tryParse(idString) ?? 0;
        
        if (delete.collection == currentCollection && delete.id == currentId) {
          if (this.context.mounted) {
            if (this.context.canPop()) {
              this.context.pop();
            } else {
              this.context.go('/hymns');
            }
          }
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al eliminar: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _showConnectToTvDialog(BuildContext context, Hymn hymn) async {
    final prefs = await SharedPreferences.getInstance();
    if (!context.mounted) return;
    final lastCode = prefs.getString('last_tv_room');
    final codeController = TextEditingController(text: lastCode);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
        titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
        contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
        actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF0EA5E9).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.connected_tv_rounded, color: Color(0xFF0EA5E9), size: 24),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Control Remoto Smart TV',
                style: GoogleFonts.outfit(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: isDark ? Colors.white10 : Colors.black12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Paso a paso para proyectar:',
                      style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.bold, color: const Color(0xFF0EA5E9)),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '1. En tu Smart TV o PC abre el navegador:\n   👉 himnario-vito-2026.web.app/tv',
                      style: GoogleFonts.nunito(fontSize: 12.5, fontWeight: FontWeight.w600, color: isDark ? Colors.white70 : Colors.black87),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '2. Verás en grande un Código de Sala de 4 dígitos.',
                      style: GoogleFonts.nunito(fontSize: 12.5, color: isDark ? Colors.white70 : Colors.black87),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '3. Escríbelo aquí para conectar tu celular:',
                      style: GoogleFonts.nunito(fontSize: 12.5, color: isDark ? Colors.white70 : Colors.black87),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: codeController,
                keyboardType: TextInputType.number,
                maxLength: 4,
                textAlign: TextAlign.center,
                style: GoogleFonts.outfit(fontSize: 28, letterSpacing: 10, fontWeight: FontWeight.bold),
                decoration: InputDecoration(
                  counterText: '',
                  filled: true,
                  fillColor: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: const BorderSide(color: Color(0xFF0EA5E9), width: 1.5),
                  ),
                  hintText: '1234',
                ),
              ),
              const SizedBox(height: 12),
              Center(
                child: TextButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _showProjectionModesGuideModal(context);
                  },
                  icon: const Icon(Icons.help_outline_rounded, size: 16),
                  label: Text(
                    '¿Usas cable HDMI en PC? Ver guía de 2 modos',
                    style: GoogleFonts.nunito(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancelar', style: GoogleFonts.nunito(fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0EA5E9),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            ),
            onPressed: () {
              final code = codeController.text.trim();
              if (code.length == 4) {
                FirebaseFirestore.instance.collection('tv_rooms').doc(code).get().then((doc) async {
                  if (doc.exists) {
                    final p = await SharedPreferences.getInstance();
                    await p.setString('last_tv_room', code);
                    if (context.mounted) {
                      Navigator.pop(ctx);
                      GoRouter.of(context).push('/remote', extra: {'hymn': hymn, 'roomId': code});
                    }
                  } else {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('La sala no existe o está inactiva en el TV.')),
                      );
                    }
                  }
                });
              }
            },
            child: Text('Conectar', style: GoogleFonts.nunito(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _showProjectionModesGuideModal(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.85,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (_, scrollController) => Container(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(
              color: isDark ? Colors.white12 : Colors.black12,
              width: 1,
            ),
          ),
          child: Column(
            children: [
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 12, bottom: 8),
                  width: 48,
                  height: 5,
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : Colors.black26,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0EA5E9).withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.tv_rounded, color: Color(0xFF0EA5E9), size: 26),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Las 2 Formas de Proyectar',
                                style: GoogleFonts.outfit(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? Colors.white : Colors.black87,
                                ),
                              ),
                              Text(
                                'Elige el método ideal según el equipamiento de tu templo',
                                style: GoogleFonts.nunito(
                                  fontSize: 13,
                                  color: isDark ? Colors.white60 : Colors.black54,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    _buildProjectionModeCard(
                      context,
                      isDark: isDark,
                      badgeText: 'MODO 1 • CONEXIÓN POR CABLE',
                      badgeColor: const Color(0xFF3B82F6),
                      icon: Icons.laptop_mac_rounded,
                      title: 'Proyector Directo (PC / Mac / HDMI / OBS)',
                      subtitle: 'Ideal cuando el proyector está conectado físicamente por cable a una laptop en la cabina multimedia.',
                      steps: [
                        'Conecta tu laptop o PC al proyector mediante cable HDMI o VGA.',
                        'En el menú de este canto selecciona "Modo Proyector (PC/Mac)".',
                        'Presiona el botón "Despegar Proyector" (icono de ventana externa con flecha en la barra superior).',
                        'Arrastra esa ventana limpia a la pantalla del proyector. En tu pantalla mantienes la consola para avanzar estrofas y poner pantalla negra.',
                      ],
                      tipText: 'Ventaja: Cero latencia e independencia total de internet durante el servicio.',
                    ),
                    const SizedBox(height: 18),
                    _buildProjectionModeCard(
                      context,
                      isDark: isDark,
                      badgeText: 'MODO 2 • CONEXIÓN INALÁMBRICA',
                      badgeColor: const Color(0xFF10B981),
                      icon: Icons.connected_tv_rounded,
                      title: 'Control Remoto en Vivo (Smart TV / Nube)',
                      subtitle: 'Ideal para cambiar estrofas desde tu celular o tablet caminando libremente por el templo.',
                      steps: [
                        'En el televisor Smart TV o computador frente al templo abre el navegador en: himnario-vito-2026.web.app/tv',
                        'En la pantalla gigante aparecerá un Código de Sala de 4 dígitos (ej: 8492).',
                        'En tu celular, abre el canto, toca "Control Remoto (Smart TV)" e ingresa ese código de 4 dígitos.',
                        '¡Listo! Tu celular se convierte en un control táctil para pasar estrofas, cambiar de canto o apagar la pantalla en la oración.',
                      ],
                      tipText: 'Ventaja: Libertad de movimiento para el pastor, líder de alabanza o coro sin cables.',
                    ),
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: theme.colorScheme.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        ),
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.check_circle_rounded, size: 20),
                        label: Text('Entendido', style: GoogleFonts.nunito(fontWeight: FontWeight.bold, fontSize: 16)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProjectionModeCard(
    BuildContext context, {
    required bool isDark,
    required String badgeText,
    required Color badgeColor,
    required IconData icon,
    required String title,
    required String subtitle,
    required List<String> steps,
    required String tipText,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: badgeColor.withValues(alpha: 0.3),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  badgeText,
                  style: GoogleFonts.outfit(
                    color: badgeColor,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              const Spacer(),
              Icon(icon, color: badgeColor, size: 24),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: GoogleFonts.outfit(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: GoogleFonts.nunito(
              fontSize: 13,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
          const SizedBox(height: 12),
          ...steps.asMap().entries.map((entry) {
            final idx = entry.key + 1;
            final step = entry.value;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8.0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    margin: const EdgeInsets.only(top: 2, right: 10),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.2),
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '$idx',
                      style: GoogleFonts.outfit(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: badgeColor,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      step,
                      style: GoogleFonts.nunito(
                        fontSize: 13,
                        height: 1.35,
                        color: isDark ? Colors.white.withValues(alpha: 0.85) : Colors.black87,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(Icons.lightbulb_outline_rounded, size: 16, color: badgeColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tipText,
                    style: GoogleFonts.nunito(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWebDownloadAppBanner(BuildContext context, Hymn hymn, bool isDark, ThemeData theme) {
    final hymnKey = '${hymn.collection}-${hymn.id}';
    final intentUrl = 'intent://himnario-vito-2026.web.app/hymn/$hymnKey#Intent;scheme=https;package=org.iump.himnario2026;S.browser_fallback_url=${Uri.encodeComponent('https://play.google.com/store/apps/details?id=org.iump.himnario2026')};end';

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF1E293B), const Color(0xFF0F172A)]
              : [const Color(0xFFEFF6FF), const Color(0xFFDBEAFE)],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.3),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.phone_android_rounded, color: theme.colorScheme.primary, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Himnario Oficial IUMP (Versión Web)',
                  style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13.5),
                ),
                Text(
                  'Consulta online. La app oficial está disponible actualmente para dispositivos Android (próximamente en iOS).',
                  style: GoogleFonts.outfit(fontSize: 11.5, color: isDark ? Colors.white70 : Colors.black87),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: const Icon(Icons.open_in_new_rounded, size: 16),
            label: Text(
              'Abrir en la App',
              style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold),
            ),
            onPressed: () async {
              final isAndroid = defaultTargetPlatform == TargetPlatform.android;

              // En iOS, iPadOS y escritorio, informamos con total claridad que la app instalable
              // está en Android (Google Play) y próximamente en iOS, evitando el error de Safari.
              if (!isAndroid) {
                _showAndroidOnlyDialog(context, isDark, theme);
                return;
              }

              // En dispositivos Android, usamos el Intent oficial de Chrome
              try {
                final uri = Uri.parse(intentUrl);
                if (await launchUrl(uri, mode: LaunchMode.externalNonBrowserApplication)) {
                  return;
                }
              } catch (_) {}

              final playStoreUri = Uri.parse('https://play.google.com/store/apps/details?id=org.iump.himnario2026');
              await launchUrl(playStoreUri, mode: LaunchMode.externalApplication);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _showAndroidOnlyDialog(BuildContext context, bool isDark, ThemeData theme) async {
    WebWindowHelper.setIframesPointerEvents(false);

    await showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.phone_android_rounded, color: theme.colorScheme.primary, size: 24),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Disponible para Android',
                style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 17),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Por ahora, la aplicación nativa instalable está disponible exclusivamente para dispositivos Android en Google Play Store.',
              style: GoogleFonts.outfit(fontSize: 13.5, height: 1.4),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark ? Colors.white12 : Colors.black12,
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.apple_rounded, size: 28, color: isDark ? Colors.white70 : Colors.black87),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'La versión para iPhone e iPad (iOS / iPadOS) estará disponible próximamente en la App Store.',
                      style: GoogleFonts.outfit(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(
              '¡Mientras tanto, puedes continuar utilizando y cantando todas las alabanzas directamente en este portal Web interactivo sin necesidad de instalar nada!',
              style: GoogleFonts.outfit(
                fontSize: 12.5,
                color: isDark ? Colors.white70 : Colors.black54,
                height: 1.3,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Continuar en la Web',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w600),
            ),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.shop_rounded, size: 16),
            label: Text(
              'Ver en Google Play',
              style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 12.5),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              final playStoreUri = Uri.parse('https://play.google.com/store/apps/details?id=org.iump.himnario2026');
              await launchUrl(playStoreUri, mode: LaunchMode.externalApplication);
            },
          ),
        ],
      ),
    );

    WebWindowHelper.setIframesPointerEvents(true);
  }

  void _showExportPdfModal(BuildContext context, Hymn hymn) => _showShareHymnModal(context, hymn);

  Future<void> _showShareHymnModal(BuildContext context, Hymn hymn) async {
    WebWindowHelper.setIframesPointerEvents(false);

    final smartUrl = 'https://himnario-vito-2026.web.app/hymn/${hymn.collection}-${hymn.id}';
    final hymnDisplayTitle = hymn.collection == 'iump' ? 'Himno ${hymn.id} - ${hymn.title}' : hymn.title;
    final shareMessage = '''🎵 *$hymnDisplayTitle*
🏛️ _Himnario Oficial IUMP 2026_

📖 Abre y canta esta alabanza en la App o en la Web interactiva con acordes y audio:
$smartUrl

✨ ¡A Dios sea la Gloria!''';

    await showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final theme = Theme.of(ctx);

        return Container(
          padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + MediaQuery.of(ctx).padding.bottom),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(
              color: isDark ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.06),
              width: 1,
            ),
          ),
          child: SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Barra de agarre
                  Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white24 : Colors.black12,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Encabezado
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              theme.colorScheme.primary,
                              theme.colorScheme.primary.withValues(alpha: 0.7),
                            ],
                          ),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.share_rounded, color: Colors.white, size: 22),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Compartir Canto',
                              style: GoogleFonts.outfit(
                                fontWeight: FontWeight.bold,
                                fontSize: 19,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                            Text(
                              hymnDisplayTitle,
                              style: GoogleFonts.outfit(
                                fontSize: 13,
                                color: isDark ? Colors.white60 : Colors.black54,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // ── SECCIÓN 1: ENLACE INTELIGENTE ──
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: isDark
                          ? theme.colorScheme.primary.withValues(alpha: 0.12)
                          : const Color(0xFFEEF2FF),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: theme.colorScheme.primary.withValues(alpha: 0.3),
                        width: 1.2,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.link_rounded, color: theme.colorScheme.primary, size: 20),
                            const SizedBox(width: 8),
                            Text(
                              'Enlace Inteligente (App & Web)',
                              style: GoogleFonts.outfit(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                                color: isDark ? Colors.white : const Color(0xFF1E1B4B),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Si el destinatario tiene la App, se abrirá directamente en su teléfono. Si no la tiene, se abrirá al instante en la versión web interactiva con acordes y audio.',
                          style: GoogleFonts.outfit(
                            fontSize: 12.5,
                            height: 1.35,
                            color: isDark ? Colors.white70 : const Color(0xFF374151),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            // Botón principal: Compartir directo
                            Expanded(
                              flex: 3,
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF25D366),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                ),
                                icon: const Icon(Icons.send_rounded, size: 18),
                                label: Text(
                                  'Enviar Enlace',
                                  style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 14),
                                ),
                                onPressed: () async {
                                  final box = context.findRenderObject() as RenderBox?;
                                  final rect = box != null ? box.localToGlobal(Offset.zero) & box.size : null;
                                  if (ctx.mounted) ctx.pop();

                                  if (kIsWeb) {
                                    await Clipboard.setData(ClipboardData(text: smartUrl));
                                    final whatsappUrl = Uri.parse('https://wa.me/?text=${Uri.encodeComponent(shareMessage)}');
                                    // ignore: deprecated_member_use
                                    if (await canLaunchUrl(whatsappUrl)) {
                                      await launchUrl(whatsappUrl, mode: LaunchMode.externalApplication);
                                    }
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text('¡Enlace copiado y abriendo WhatsApp!'),
                                          behavior: SnackBarBehavior.floating,
                                        ),
                                      );
                                    }
                                  } else {
                                    // ignore: deprecated_member_use
                                    await Share.share(
                                      shareMessage,
                                      subject: hymnDisplayTitle,
                                      sharePositionOrigin: rect,
                                    );
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            // Botón secundario: Copiar Enlace
                            Expanded(
                              flex: 2,
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                  side: BorderSide(
                                    color: isDark ? Colors.white24 : Colors.black26,
                                  ),
                                ),
                                icon: const Icon(Icons.copy_rounded, size: 16),
                                label: Text(
                                  'Copiar',
                                  style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                                onPressed: () async {
                                  await Clipboard.setData(ClipboardData(text: smartUrl));
                                  if (ctx.mounted) ctx.pop();
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Row(
                                          children: [
                                            const Icon(Icons.check_circle_rounded, color: Colors.greenAccent),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text('¡Enlace copiado al portapapeles!\n$smartUrl'),
                                            ),
                                          ],
                                        ),
                                        behavior: SnackBarBehavior.floating,
                                        duration: const Duration(seconds: 3),
                                      ),
                                    );
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  // ── INVITACIÓN A LA VERSIÓN WEB GENERAL ──
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.05),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0284C7).withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.devices_rounded, color: Color(0xFF0284C7), size: 18),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Versión Web (PC y iPhone)',
                                style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              Text(
                                'Para hermanos sin la app instalada',
                                style: GoogleFonts.outfit(fontSize: 11, color: isDark ? Colors.white60 : Colors.black54),
                              ),
                            ],
                          ),
                        ),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.share_rounded, size: 14),
                          label: Text('Invitar', style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold)),
                          onPressed: () async {
                            final box = context.findRenderObject() as RenderBox?;
                            final rect = box != null ? box.localToGlobal(Offset.zero) & box.size : null;
                            if (ctx.mounted) ctx.pop();

                            const webPortalMessage = '''🏛️ *Himnario Oficial IUMP 2026 - Versión Web*

¿No tienes Android o estás desde un computador o iPhone?
Accede al portal interactivo sin instalar nada:
https://himnario-vito-2026.web.app

ℹ️ *Nota:* La versión web permite consultar letras, acordes y reproducir audios vía streaming. El modo 100% sin internet, descargas y transmisión a pantallas están disponibles en la App móvil.

✨ ¡A Dios sea la Gloria!''';

                            if (kIsWeb) {
                              await Clipboard.setData(const ClipboardData(text: 'https://himnario-vito-2026.web.app'));
                              final whatsappUrl = Uri.parse('https://wa.me/?text=${Uri.encodeComponent(webPortalMessage)}');
                              // ignore: deprecated_member_use
                              if (await canLaunchUrl(whatsappUrl)) {
                                await launchUrl(whatsappUrl, mode: LaunchMode.externalApplication);
                              }
                            } else {
                              // ignore: deprecated_member_use
                              await Share.share(
                                webPortalMessage,
                                subject: 'Himnario IUMP - Versión Web',
                                sharePositionOrigin: rect,
                              );
                            }
                          },
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),

                  // Separador ornamental
                  Row(
                    children: [
                      Expanded(child: Divider(color: isDark ? Colors.white12 : Colors.black12)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          'O FORMATO IMPRIMIBLE (PDF)',
                          style: GoogleFonts.outfit(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.8,
                            color: isDark ? Colors.white38 : Colors.black38,
                          ),
                        ),
                      ),
                      Expanded(child: Divider(color: isDark ? Colors.white12 : Colors.black12)),
                    ],
                  ),

                  const SizedBox(height: 10),

                  // ── SECCIÓN 2: PDF COMPLETO ──
                  ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    tileColor: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC),
                    leading: const CircleAvatar(
                      backgroundColor: Color(0xFFEEF2FF),
                      child: Icon(Icons.music_note_rounded, color: Color(0xFF4F46E5)),
                    ),
                    title: Text(
                      'PDF Completo (Letra y Acordes)',
                      style: GoogleFonts.outfit(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    subtitle: Text(
                      _transposeOffset != 0
                          ? 'Incluye acordes transponidos ($_transposeOffset semitono/s)'
                          : 'Tonalidad, métrica y cifrado completo',
                      style: GoogleFonts.outfit(fontSize: 11.5),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.print_rounded, size: 20),
                          tooltip: 'Imprimir directamente',
                          onPressed: () async {
                            if (ctx.mounted) ctx.pop();
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  backgroundColor: const Color(0xFF1E293B),
                                  content: Row(
                                    children: [
                                      const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Color(0xFF38BDF8),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        'Abriendo servicio de impresión...',
                                        style: GoogleFonts.outfit(color: Colors.white),
                                      ),
                                    ],
                                  ),
                                  duration: const Duration(seconds: 2),
                                  behavior: SnackBarBehavior.floating,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    side: const BorderSide(color: Color(0xFF334155), width: 1),
                                  ),
                                ),
                              );
                            }
                            await HymnPdfService.printHymnPdf(
                              hymn,
                              transposeOffset: _transposeOffset,
                              includeChords: true,
                              notation: ref.read(notationProvider),
                            );
                          },
                        ),
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: const Color(0xFF38BDF8).withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.share_rounded, size: 16, color: Color(0xFF38BDF8)),
                        ),
                      ],
                    ),
                    onTap: () async {
                      if (ctx.mounted) ctx.pop();
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: const Color(0xFF1E293B),
                            content: Row(
                              children: [
                                const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFF38BDF8),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  kIsWeb ? 'Generando y descargando PDF...' : 'Abriendo compartir PDF...',
                                  style: GoogleFonts.outfit(color: Colors.white),
                                ),
                              ],
                            ),
                            duration: const Duration(seconds: 2),
                            behavior: SnackBarBehavior.floating,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                              side: const BorderSide(color: Color(0xFF334155), width: 1),
                            ),
                          ),
                        );
                      }
                      await HymnPdfService.shareHymnPdf(
                        hymn,
                        transposeOffset: _transposeOffset,
                        includeChords: true,
                        notation: ref.read(notationProvider),
                      );
                    },
                  ),

                  const SizedBox(height: 8),

                  // ── SECCIÓN 3: PDF SOLO LETRA ──
                  ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    tileColor: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC),
                    leading: const CircleAvatar(
                      backgroundColor: Color(0xFFF0FDF4),
                      child: Icon(Icons.description_rounded, color: Color(0xFF16A34A)),
                    ),
                    title: Text(
                      'PDF Solo Letra (Sin Acordes)',
                      style: GoogleFonts.outfit(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    subtitle: Text(
                      'Ideal para la congregación o imprimir folletos',
                      style: GoogleFonts.outfit(fontSize: 11.5),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.print_rounded, size: 20),
                          tooltip: 'Imprimir en papel',
                          onPressed: () async {
                            if (ctx.mounted) ctx.pop();
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  backgroundColor: const Color(0xFF1E293B),
                                  content: Row(
                                    children: [
                                      const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Color(0xFF38BDF8),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        'Abriendo servicio de impresión...',
                                        style: GoogleFonts.outfit(color: Colors.white),
                                      ),
                                    ],
                                  ),
                                  duration: const Duration(seconds: 2),
                                  behavior: SnackBarBehavior.floating,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    side: const BorderSide(color: Color(0xFF334155), width: 1),
                                  ),
                                ),
                              );
                            }
                            await HymnPdfService.printHymnPdf(
                              hymn,
                              transposeOffset: _transposeOffset,
                              includeChords: false,
                              notation: ref.read(notationProvider),
                            );
                          },
                        ),
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: const Color(0xFF16A34A).withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.share_rounded, size: 16, color: Color(0xFF16A34A)),
                        ),
                      ],
                    ),
                    onTap: () async {
                      if (ctx.mounted) ctx.pop();
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: const Color(0xFF1E293B),
                            content: Row(
                              children: [
                                const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFF38BDF8),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  kIsWeb ? 'Generando y descargando PDF...' : 'Abriendo compartir PDF...',
                                  style: GoogleFonts.outfit(color: Colors.white),
                                ),
                              ],
                            ),
                            duration: const Duration(seconds: 2),
                            behavior: SnackBarBehavior.floating,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                              side: const BorderSide(color: Color(0xFF334155), width: 1),
                            ),
                          ),
                        );
                      }
                      await HymnPdfService.shareHymnPdf(
                        hymn,
                        transposeOffset: _transposeOffset,
                        includeChords: false,
                        notation: ref.read(notationProvider),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    WebWindowHelper.setIframesPointerEvents(true);
  }

  void _showCreateSetlistDialog(BuildContext context, WidgetRef ref, String hymnKey) {
    showCreateSetlistDialog(context, ref, hymnKey);
  }

  void _showAddToSetlistDialog(BuildContext context, WidgetRef ref, Hymn hymn) {
    showAddToSetlistDialog(context, ref, hymn);
  }
}

class AutoScrollingAppBarTitle extends StatefulWidget {
  final String badgeText;
  final String titleText;
  final Color primaryColor;

  const AutoScrollingAppBarTitle({
    super.key,
    required this.badgeText,
    required this.titleText,
    required this.primaryColor,
  });

  @override
  State<AutoScrollingAppBarTitle> createState() => _AutoScrollingAppBarTitleState();
}

class _AutoScrollingAppBarTitleState extends State<AutoScrollingAppBarTitle> {
  final ScrollController _scrollController = ScrollController();
  bool _isScrolling = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startMarqueeLoop();
    });
  }

  @override
  void didUpdateWidget(covariant AutoScrollingAppBarTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.titleText != widget.titleText) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _startMarqueeLoop();
      });
    }
  }

  void _startMarqueeLoop() async {
    if (_isScrolling || !mounted) return;
    _isScrolling = true;

    while (mounted && _scrollController.hasClients) {
      final maxExtent = _scrollController.position.maxScrollExtent;
      if (maxExtent <= 5) {
        // Si el título cabe holgadamente en el AppBar, se detiene el bucle para evitar fugas de memoria
        break;
      }

      await Future.delayed(const Duration(seconds: 2));
      if (!mounted || !_scrollController.hasClients) break;

      final durationMs = (maxExtent * 40).clamp(2000, 10000).toInt();

      await _scrollController.animateTo(
        maxExtent,
        duration: Duration(milliseconds: durationMs),
        curve: Curves.easeInOut,
      );

      await Future.delayed(const Duration(seconds: 2));
      if (!mounted || !_scrollController.hasClients) break;

      await _scrollController.animateTo(
        0,
        duration: Duration(milliseconds: durationMs),
        curve: Curves.easeInOut,
      );
    }
    _isScrolling = false;
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: _scrollController,
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.badgeText.toUpperCase(),
            style: GoogleFonts.outfit(
              fontSize: 10,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.1,
              color: widget.primaryColor,
            ),
          ),
          Text(
            widget.titleText,
            style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 15),
            softWrap: false,
          ),
        ],
      ),
    );
  }
}

/// Física para PageView que desactiva el deslizamiento horizontal directo de
/// [Scrollable] manteniendo intactas la inercia y el encaje por página para que
/// el desplazamiento esté gobernado por [_IntentionalHorizontalDragGestureRecognizer].
class _ManualOnlyPageScrollPhysics extends PageScrollPhysics {
  const _ManualOnlyPageScrollPhysics({super.parent});

  @override
  _ManualOnlyPageScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _ManualOnlyPageScrollPhysics(parent: buildParent(ancestor));
  }

  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) => false;
}

/// Reconocedor horizontal que prioriza el scroll vertical de la letra y solo
/// inicia el cambio de página tras un desplazamiento claramente horizontal.
class _IntentionalHorizontalDragGestureRecognizer extends HorizontalDragGestureRecognizer {
  _IntentionalHorizontalDragGestureRecognizer({
    required this.canStartHorizontalSwipe,
  }) {
    onlyAcceptDragOnThreshold = true;
  }

  final bool Function() canStartHorizontalSwipe;
  final Map<int, Offset> _pointerDownOrigins = <int, Offset>{};
  final Set<int> _panZoomPointers = <int>{};
  double _cumulativeAbsDx = 0.0;
  double _cumulativeAbsDy = 0.0;
  bool _thresholdMet = false;

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (!canStartHorizontalSwipe()) {
      return false;
    }
    return super.isPointerAllowed(event);
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _pointerDownOrigins[event.pointer] = event.position;
    _cumulativeAbsDx = 0.0;
    _cumulativeAbsDy = 0.0;
    _thresholdMet = false;
    super.addAllowedPointer(event);
  }

  @override
  void addAllowedPointerPanZoom(PointerPanZoomStartEvent event) {
    _panZoomPointers.add(event.pointer);
    _cumulativeAbsDx = 0.0;
    _cumulativeAbsDy = 0.0;
    _thresholdMet = false;
    super.addAllowedPointerPanZoom(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      final origin = _pointerDownOrigins[event.pointer];
      if (origin != null) {
        final delta = event.position - origin;
        _cumulativeAbsDx = delta.dx.abs();
        _cumulativeAbsDy = delta.dy.abs();

        // Si el usuario desliza verticalmente o en diagonal vertical antes de
        // comprometer el swipe horizontal, cedemos el gesto de inmediato.
        if (!_thresholdMet &&
            (_cumulativeAbsDy > 10.0 && _cumulativeAbsDy >= _cumulativeAbsDx * 0.55 ||
                !canStartHorizontalSwipe())) {
          _pointerDownOrigins.remove(event.pointer);
          rejectGesture(event.pointer);
          return;
        }
      }
    } else if (event is PointerPanZoomUpdateEvent) {
      if (_panZoomPointers.contains(event.pointer)) {
        _cumulativeAbsDx = event.pan.dx.abs();
        _cumulativeAbsDy = event.pan.dy.abs();
        if (!_thresholdMet &&
            (_cumulativeAbsDy > 10.0 && _cumulativeAbsDy >= _cumulativeAbsDx * 0.55 ||
                !canStartHorizontalSwipe())) {
          _panZoomPointers.remove(event.pointer);
          rejectGesture(event.pointer);
          return;
        }
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _pointerDownOrigins.remove(event.pointer);
    } else if (event is PointerPanZoomEndEvent) {
      _panZoomPointers.remove(event.pointer);
    }
    super.handleEvent(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _thresholdMet = false;
    _pointerDownOrigins.clear();
    _panZoomPointers.clear();
    super.didStopTrackingLastPointer(pointer);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    if (!canStartHorizontalSwipe()) return false;
    final minHorizontalSlop = (deviceTouchSlop ?? kTouchSlop) * 2.1;
    final isIntentionalHorizontal =
        _cumulativeAbsDx >= minHorizontalSlop &&
        _cumulativeAbsDx > _cumulativeAbsDy * 2.2 &&
        super.hasSufficientGlobalDistanceToAccept(pointerDeviceKind, deviceTouchSlop);
    if (isIntentionalHorizontal) {
      _thresholdMet = true;
    }
    return isIntentionalHorizontal;
  }
}
