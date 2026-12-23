import 'dart:ui';
import 'dart:convert';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:cloud_functions/cloud_functions.dart';
import '../../../../core/services/gemini_ai_service.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../domain/hymn.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../favorites/domain/favorites_notifier.dart';
import 'notation_provider.dart';
import 'widgets/duplicate_pairs_dialog.dart';
import 'widgets/semantic_search_dialog.dart';
import 'add_hymn_screen.dart';
import '../../setlists/presentation/add_to_setlist_dialog.dart';
import 'package:flutter/services.dart';

class UpperCaseTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    return TextEditingValue(
      text: newValue.text.toUpperCase(),
      selection: newValue.selection,
    );
  }
}

// Notifier para la colección activa ('iump', 'especiales', etc.)
class ActiveCollectionNotifier extends Notifier<String> {
  @override
  String build() => 'iump';

  void setCollection(String collection) {
    state = collection;
  }
}

final activeCollectionProvider =
    NotifierProvider<ActiveCollectionNotifier, String>(() {
      return ActiveCollectionNotifier();
    });

// Notifier para controlar si el usuario navegó al catálogo desde el Panel de Administrador
class FromAdminNavigationNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setFromAdmin(bool value) {
    state = value;
  }
}

final fromAdminNavigationProvider =
    NotifierProvider<FromAdminNavigationNotifier, bool>(() {
  return FromAdminNavigationNotifier();
});

// Provider asíncrono para cargar todos los himnos
final allHymnsProvider = Provider<AsyncValue<List<Hymn>>>((ref) {
  final collection = ref.watch(activeCollectionProvider);
  return ref.watch(hymnsProvider(collection));
});

// Provider asíncrono para cargar todos los himnos de todas las colecciones (para favoritos)
final allHymnsGlobalProvider = Provider<AsyncValue<List<Hymn>>>((ref) {
  final list1 = ref.watch(hymnsProvider('iump'));
  final list2 = ref.watch(hymnsProvider('especiales'));
  final list3 = ref.watch(hymnsProvider('coros'));

  final val1 = list1.value;
  final val2 = list2.value;
  final val3 = list3.value;

  if (list1.hasError) return AsyncValue.error(list1.error!, list1.stackTrace!);
  if (list2.hasError) return AsyncValue.error(list2.error!, list2.stackTrace!);
  if (list3.hasError) return AsyncValue.error(list3.error!, list3.stackTrace!);

  if (val1 == null || val2 == null || val3 == null) {
    return const AsyncValue.loading();
  }

  return AsyncValue.data([...val1, ...val2, ...val3]);
});

// Función de alto nivel (debe ser top-level para poder usarse en compute)
Set<String> findDuplicatesWorker(Map<String, dynamic> args) {
  final List<Hymn> allHymns = args['hymns'] as List<Hymn>;
  final Set<String> ignoredPairs = args['ignoredPairs'] as Set<String>;
  final Set<String> duplicateKeys = {};

  final List<Map<String, dynamic>> normalizedList = allHymns.map((h) {
    final cleanLyrics = h.lyrics
        .replaceAll(RegExp(r'\[[^\]]*\]'), '')
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]'), '');
    final List<String> trigrams = [];
    for (int k = 0; k < cleanLyrics.length - 2; k++) {
      trigrams.add(cleanLyrics.substring(k, k + 3));
    }
    return {
      'key': '${h.collection}-${h.id}',
      'collection': h.collection,
      'id': h.id,
      'title': h.title,
      'normTitle': h.title
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]'), '')
          .trim(),
      'cleanLyrics': cleanLyrics,
      'trigramsSet': Set<String>.from(trigrams),
    };
  }).toList();

  for (int i = 0; i < normalizedList.length; i++) {
    final item1 = normalizedList[i];
    final String key1 = item1['key'];
    final String normTitle1 = item1['normTitle'];
    final String cleanLyrics1 = item1['cleanLyrics'];
    final Set<String> trigramsSet1 = item1['trigramsSet'] as Set<String>;
    final String col1 = item1['collection'];
    final int id1 = item1['id'];

    for (int j = i + 1; j < normalizedList.length; j++) {
      final item2 = normalizedList[j];
      final String key2 = item2['key'];
      final String col2 = item2['collection'];
      final int id2 = item2['id'];

      if (col1 == col2 && id1 == id2) continue;

      // Si la pareja de cantos ya fue confirmada como no duplicada, la omitimos
      if (ignoredPairs.contains('${key1}_${key2}') ||
          ignoredPairs.contains('${key2}_${key1}')) {
        continue;
      }

      // 1. Títulos idénticos
      final String normTitle2 = item2['normTitle'];
      if (normTitle1.length > 3 && normTitle1 == normTitle2) {
        duplicateKeys.add(key1);
        duplicateKeys.add(key2);
        continue;
      }

      // 2. Letras idénticas
      final String cleanLyrics2 = item2['cleanLyrics'];
      if (cleanLyrics1 == cleanLyrics2 && cleanLyrics1.isNotEmpty) {
        duplicateKeys.add(key1);
        duplicateKeys.add(key2);
        continue;
      }

      // 3. Similitud de trigramas (solo si son suficientemente largas)
      if (cleanLyrics1.length > 50 && cleanLyrics2.length > 50) {
        final trigramsSet2 = item2['trigramsSet'] as Set<String>;
        if (trigramsSet1.isNotEmpty && trigramsSet2.isNotEmpty) {
          int intersection = 0;
          for (final t1 in trigramsSet1) {
            if (trigramsSet2.contains(t1)) intersection++;
          }
          final double similarity =
              (2.0 * intersection) /
              (trigramsSet1.length + trigramsSet2.length);
          // Usamos un umbral estricto del 85% para evitar falsos positivos
          if (similarity >= 0.85) {
            duplicateKeys.add(key1);
            duplicateKeys.add(key2);
          }
        }
      }
    }
  }

  return duplicateKeys;
}

// Stream Provider para leer en tiempo real la lista global de pares ignorados en Firestore (solo Admin)
final ignoredDuplicatePairsProvider = StreamProvider<Set<String>>((ref) {
  if (!ref.watch(adminModeProvider)) {
    return Stream.value(<String>{});
  }
  final firestore = FirebaseFirestore.instance;
  return firestore
      .collection('app_config')
      .doc('ignored_duplicates')
      .snapshots()
      .map((doc) {
        if (!doc.exists) return <String>{};
        final data = doc.data();
        final List<dynamic> list = data?['ignoredPairs'] ?? [];
        return list.map((e) => e.toString()).toSet();
      });
});

// Provider asíncrono para duplicados (desactivado del flujo automático para rendimiento máximo)
final duplicateHymnsKeysProvider = FutureProvider<Set<String>>((ref) async {
  return {};
});

// Notifier para la búsqueda con Debounce integrado para que no procese síncronamente en cada letra
class SearchQueryNotifier extends Notifier<String> {
  Timer? _debounceTimer;

  @override
  String build() {
    ref.onDispose(() {
      _debounceTimer?.cancel();
    });
    return '';
  }

  void updateQuery(String query) {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 180), () {
      state = query;
    });
  }

  void updateQueryImmediately(String query) {
    _debounceTimer?.cancel();
    state = query;
  }
}

final searchQueryProvider = NotifierProvider<SearchQueryNotifier, String>(() {
  return SearchQueryNotifier();
});

final favoritesSearchQueryProvider =
    NotifierProvider<SearchQueryNotifier, String>(() {
      return SearchQueryNotifier();
    });

// Notifier para el toggle de favoritos
class ShowFavoritesNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setFavorites(bool value) {
    state = value;
  }

  void toggle() {
    state = !state;
  }
}

final showFavoritesProvider = NotifierProvider<ShowFavoritesNotifier, bool>(() {
  return ShowFavoritesNotifier();
});

// Notifier para la categoría activa
class ActiveCategoryNotifier extends Notifier<String> {
  @override
  String build() => 'Todos';

  void setCategory(String category) {
    state = category;
  }
}

final activeCategoryProvider = NotifierProvider<ActiveCategoryNotifier, String>(
  () {
    return ActiveCategoryNotifier();
  },
);

// Notifier para filtro de tono musical
class SelectedToneFilterNotifier extends Notifier<String> {
  @override
  String build() => 'Todos';

  void setTone(String tone) {
    state = tone;
  }
}

final selectedToneFilterProvider =
    NotifierProvider<SelectedToneFilterNotifier, String>(() {
      return SelectedToneFilterNotifier();
    });

// Notifier para filtro de solo cantos con acordes
class OnlyChordsFilterNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setOnlyChords(bool onlyChords) {
    state = onlyChords;
  }
}

final onlyChordsFilterProvider =
    NotifierProvider<OnlyChordsFilterNotifier, bool>(() {
      return OnlyChordsFilterNotifier();
    });

// Notifier para filtro de solo cantos con audio grabado
class OnlyAudioFilterNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setOnlyAudio(bool onlyAudio) {
    state = onlyAudio;
  }
}

final onlyAudioFilterProvider =
    NotifierProvider<OnlyAudioFilterNotifier, bool>(() {
      return OnlyAudioFilterNotifier();
    });

// Notifier para filtro de solo cantos con partituras o guías
class OnlyScoresFilterNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setOnlyScores(bool onlyScores) {
    state = onlyScores;
  }
}

final onlyScoresFilterProvider =
    NotifierProvider<OnlyScoresFilterNotifier, bool>(() {
      return OnlyScoresFilterNotifier();
    });

// Notifier para filtro de revisión de administrador ('all', 'pending', 'reviewed')
class AdminReviewFilterNotifier extends Notifier<String> {
  @override
  String build() => 'all';

  void setFilter(String filter) {
    state = filter;
  }
}

final adminReviewFilterProvider =
    NotifierProvider<AdminReviewFilterNotifier, String>(() {
  return AdminReviewFilterNotifier();
});

/// Restablece los filtros transitorios del catálogo para evitar que estados
/// previos (p. ej. desde las tarjetas de auditoría del Panel Admin) persistan
/// al regresar al Inicio, abrir el Buscador Global o cambiar de colección.
void resetCatalogFilters(
  WidgetRef ref, {
  bool resetFromAdmin = true,
  bool resetFavoritesFlag = true,
  bool resetSearch = true,
}) {
  if (resetFromAdmin) {
    ref.read(fromAdminNavigationProvider.notifier).setFromAdmin(false);
  }
  if (resetFavoritesFlag) {
    ref.read(showFavoritesProvider.notifier).setFavorites(false);
  }
  if (resetSearch) {
    ref.read(searchQueryProvider.notifier).updateQueryImmediately('');
  }
  ref.read(activeCategoryProvider.notifier).setCategory('Todos');
  ref.read(selectedToneFilterProvider.notifier).setTone('Todos');
  ref.read(onlyChordsFilterProvider.notifier).setOnlyChords(false);
  ref.read(onlyAudioFilterProvider.notifier).setOnlyAudio(false);
  ref.read(onlyScoresFilterProvider.notifier).setOnlyScores(false);
  ref.read(adminReviewFilterProvider.notifier).setFilter('all');
}

// Provider para filtrar los himnos cargados
final filteredHymnsProvider = Provider.family<AsyncValue<List<Hymn>>, bool>((
  ref,
  isFavoritesTab,
) {
  final showFavorites = isFavoritesTab || ref.watch(showFavoritesProvider);
  final activeCollection = ref.watch(activeCollectionProvider);

  final hymnsAsyncValue =
      (showFavorites ||
          activeCollection == 'all' ||
          activeCollection == 'acordes')
      ? ref.watch(allHymnsGlobalProvider)
      : ref.watch(allHymnsProvider);

  final query = isFavoritesTab
      ? ref.watch(favoritesSearchQueryProvider)
      : ref.watch(searchQueryProvider);
  final favorites = ref.watch(favoritesProvider);
  final activeCategory = ref.watch(activeCategoryProvider);
  final selectedTone = ref.watch(selectedToneFilterProvider);
  final onlyChords = ref.watch(onlyChordsFilterProvider);
  final onlyAudio = ref.watch(onlyAudioFilterProvider);
  final onlyScores = ref.watch(onlyScoresFilterProvider);
  final adminReviewFilter = ref.watch(adminReviewFilterProvider);
  final adminMode = ref.watch(adminModeProvider);

  final Map<String, List<int>> categoryNumbers = {
    'Predicación': [
      8,
      13,
      39,
      48,
      79,
      85,
      92,
      93,
      97,
      119,
      128,
      133,
      141,
      155,
      159,
      162,
      163,
      166,
      178,
      182,
      183,
      187,
      189,
      192,
      215,
      219,
      220,
      230,
      231,
      236,
      237,
      238,
      242,
      244,
      249,
      254,
      265,
      273,
      274,
      288,
      297,
      300,
      302,
      303,
      305,
      314,
      315,
      316,
      323,
      349,
      371,
      395,
      402,
      408,
      420,
    ],
    'Fúnebre': [
      38,
      40,
      47,
      54,
      66,
      123,
      152,
      153,
      187,
      266,
      277,
      293,
      304,
      351,
      375,
      388,
    ],
    'Santa Cena': [27],
    'Consagración': [35],
    'Adoración': [
      18,
      43,
      67,
      73,
      87,
      109,
      114,
      137,
      152,
      170,
      171,
      178,
      180,
      193,
      194,
      207,
      379,
      406,
      430,
      436,
      470,
      471,
    ],
    'Navidad': [31, 57, 73, 74, 103, 116, 117, 118, 258, 278, 299, 399, 409],
    'Coritos': List.generate(29, (index) => 463 + index), // 463 al 491
  };

  return hymnsAsyncValue.whenData((hymns) {
    List<Hymn> result = List.from(hymns);

    // Si no estamos buscando de forma global, forzamos que solo pertenezcan a la sección actual
    if (!showFavorites &&
        activeCollection != 'all' &&
        activeCollection != 'acordes') {
      result = result
          .where((hymn) => hymn.collection == activeCollection)
          .toList();
    }

    if (activeCollection == 'especiales' || activeCollection == 'coros') {
      result.sort((a, b) => a.title.compareTo(b.title));
    }

    if (showFavorites) {
      // Map based on the order of 'favorites' which is a LinkedHashSet preserving order
      final favoritesList = favorites.toList();
      final hymnsMap = {for (var h in result) '${h.collection}-${h.id}': h};
      result = favoritesList
          .where((fav) => hymnsMap.containsKey(fav))
          .map<Hymn>((fav) => hymnsMap[fav]!)
          .toList();
    } else if (activeCollection == 'all') {
      result.sort((a, b) {
        final priorityA = a.collection == 'iump'
            ? 1
            : (a.collection == 'especiales' ? 2 : 3);
        final priorityB = b.collection == 'iump'
            ? 1
            : (b.collection == 'especiales' ? 2 : 3);
        if (priorityA != priorityB) {
          return priorityA.compareTo(priorityB);
        }
        if (a.collection == 'iump') {
          return a.id.compareTo(b.id);
        } else {
          return a.title.compareTo(b.title);
        }
      });
    } else if (activeCollection == 'acordes') {
      result = result.where((hymn) => hymn.lyrics.contains('[')).toList();
      result.sort((a, b) {
        final priorityA = a.collection == 'iump'
            ? 1
            : (a.collection == 'especiales' ? 2 : 3);
        final priorityB = b.collection == 'iump'
            ? 1
            : (b.collection == 'especiales' ? 2 : 3);
        if (priorityA != priorityB) {
          return priorityA.compareTo(priorityB);
        }
        if (a.collection == 'iump') {
          return a.id.compareTo(b.id);
        } else {
          return a.title.compareTo(b.title);
        }
      });
    }

    if (onlyChords) {
      result = result.where((hymn) => hymn.lyrics.contains('[')).toList();
    }

    if (onlyAudio) {
      result = result.where((hymn) => hymn.audioUrl.trim().isNotEmpty).toList();
    }

    if (onlyScores) {
      result = result.where((hymn) => hymn.sheetMusicUrls.isNotEmpty).toList();
    }

    if (!isFavoritesTab && adminMode && adminReviewFilter != 'all') {
      if (adminReviewFilter == 'pending') {
        result = result.where((hymn) => !hymn.isReviewed).toList();
      } else if (adminReviewFilter == 'reviewed') {
        result = result.where((hymn) => hymn.isReviewed).toList();
      } else if (adminReviewFilter == 'david') {
        result = result.where((hymn) => hymn.isReviewed && (hymn.reviewedBy?.toLowerCase() == 'david')).toList();
      } else if (adminReviewFilter == 'mariapaz') {
        result = result.where((hymn) => hymn.isReviewed && (hymn.reviewedBy?.toLowerCase().contains('maría') == true || hymn.reviewedBy?.toLowerCase().contains('maria') == true)).toList();
      }
    }

    if (selectedTone != 'Todos') {
      result = result.where((hymn) {
        final toneUpper = hymn.toneNote.toUpperCase();
        if (selectedTone == 'Menores') {
          return toneUpper.endsWith('M') ||
              toneUpper.contains('MIM') ||
              toneUpper.contains('LAM') ||
              toneUpper.contains('REM') ||
              toneUpper.contains('SIM') ||
              toneUpper.contains('SOLM');
        }
        return toneUpper.contains(selectedTone.toUpperCase());
      }).toList();
    }

    if (!showFavorites &&
        activeCollection == 'iump' &&
        activeCategory != 'Todos' &&
        categoryNumbers.containsKey(activeCategory)) {
      final allowedIds = categoryNumbers[activeCategory]!;
      result = result.where((hymn) => allowedIds.contains(hymn.id)).toList();
    } else if (!showFavorites &&
        activeCollection == 'especiales' &&
        activeCategory != 'Todos') {
      result = result.where((hymn) => hymn.category == activeCategory).toList();
    } else if (!showFavorites &&
        activeCollection == 'coros' &&
        activeCategory != 'Todos') {
      if (activeCategory == 'Con Acordes') {
        result = result.where((hymn) => hymn.lyrics.contains('[')).toList();
      } else if (activeCategory == 'Menores') {
        result = result
            .where(
              (hymn) =>
                  hymn.toneNote.toUpperCase().endsWith('M') ||
                  hymn.toneNote.toLowerCase().contains('m'),
            )
            .toList();
      } else {
        result = result
            .where(
              (hymn) => hymn.toneNote.toUpperCase().contains(
                activeCategory.toUpperCase(),
              ),
            )
            .toList();
      }
    }

    if (query.isNotEmpty) {
      final cleanQuery = query.trim().toLowerCase();
      final normQuery = Hymn.normalizeString(cleanQuery);

      // Filtrar himnos que tengan coincidencia
      result = result.where((hymn) => hymn.matchesSearch(query)).toList();

      // Si la colección activa es "all" (búsqueda global), ordenamos de forma inteligente:
      // 1. Prioridad: Coincidencia en el título (ej: "gracias señor" en título)
      // 2. Coincidencia solo en la letra
      if (normQuery.isNotEmpty) {
        result.sort((a, b) {
          // Priority 1: Exact ID match
          final aIdMatch = a.id.toString() == cleanQuery ? 1 : 0;
          final bIdMatch = b.id.toString() == cleanQuery ? 1 : 0;

          if (aIdMatch != bIdMatch) {
            return bIdMatch.compareTo(aIdMatch);
          }

          // Priority 2: Title match
          final aTitleMatch = a.normalizedTitle.contains(normQuery) ? 1 : 0;
          final bTitleMatch = b.normalizedTitle.contains(normQuery) ? 1 : 0;

          if (aTitleMatch != bTitleMatch) {
            // El que coincide en el título va primero (orden descendente de prioridad)
            return bTitleMatch.compareTo(aTitleMatch);
          }

          // A igualdad de condiciones, ordenar según colección (IUMP -> Especiales -> Coros)
          final priorityA = a.collection == 'iump'
              ? 1
              : (a.collection == 'especiales' ? 2 : 3);
          final priorityB = b.collection == 'iump'
              ? 1
              : (b.collection == 'especiales' ? 2 : 3);
          if (priorityA != priorityB) {
            return priorityA.compareTo(priorityB);
          }
          return a.id.compareTo(b.id);
        });
      }
    }

    return result;
  });
});

final suggestedFavoritesHymnsProvider = Provider<List<Hymn>>((ref) {
  final query = ref.watch(favoritesSearchQueryProvider);
  if (query.trim().isEmpty) return const [];

  final allHymnsAsync = ref.watch(allHymnsGlobalProvider);
  final favorites = ref.watch(favoritesProvider);

  return allHymnsAsync.maybeWhen(
    data: (allHymns) {
      final cleanQuery = query.trim().toLowerCase();
      final normQuery = Hymn.normalizeString(cleanQuery);

      var suggestions = allHymns.where((hymn) {
        final key = '${hymn.collection}-${hymn.id}';
        if (favorites.contains(key)) return false;
        return hymn.matchesSearch(query);
      }).toList();

      if (normQuery.isNotEmpty) {
        suggestions.sort((a, b) {
          final aIdMatch = a.id.toString() == cleanQuery ? 1 : 0;
          final bIdMatch = b.id.toString() == cleanQuery ? 1 : 0;
          if (aIdMatch != bIdMatch) return bIdMatch.compareTo(aIdMatch);

          final aTitleMatch = a.normalizedTitle.contains(normQuery) ? 1 : 0;
          final bTitleMatch = b.normalizedTitle.contains(normQuery) ? 1 : 0;
          if (aTitleMatch != bTitleMatch) return bTitleMatch.compareTo(aTitleMatch);

          final priorityA = a.collection == 'iump' ? 1 : (a.collection == 'especiales' ? 2 : 3);
          final priorityB = b.collection == 'iump' ? 1 : (b.collection == 'especiales' ? 2 : 3);
          if (priorityA != priorityB) return priorityA.compareTo(priorityB);

          return a.id.compareTo(b.id);
        });
      }

      return suggestions.take(30).toList();
    },
    orElse: () => const [],
  );
});

class HymnListScreen extends ConsumerStatefulWidget {
  final bool isFavoritesTab;
  final bool autoFocusSearch;
  const HymnListScreen({super.key, this.isFavoritesTab = false, this.autoFocusSearch = false});

  @override
  ConsumerState<HymnListScreen> createState() => _HymnListScreenState();
}

class _HymnListScreenState extends ConsumerState<HymnListScreen> {
  final Set<String> _selectedKeys = {}; // Formato: 'coleccion-id'
  bool _isMultiSelectMode = false;
  String _notation = 'spanish';
  late final TextEditingController _searchBarController;
  late final ScrollController _scrollController;

  NotifierProvider<SearchQueryNotifier, String> get _activeSearchProvider =>
      widget.isFavoritesTab ? favoritesSearchQueryProvider : searchQueryProvider;

  void _resetScrollToTop() {
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0.0);
    }
  }

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _searchBarController = TextEditingController(
      text: ref.read(_activeSearchProvider),
    );
    _searchBarController.addListener(() {
      if (mounted) setState(() {});
    });
    _loadPreferences();
  }

  @override
  void dispose() {
    _searchBarController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _notation = prefs.getString('pref_chords_notation') ?? 'spanish';
      });
    }
  }

  Future<void> _showSemanticSearchDialog(
    BuildContext context,
    WidgetRef ref, {
    String? initialQuery,
  }) async {
    final selectedKey = await showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (context) => SemanticSearchDialog(initialQuery: initialQuery),
    );

    if (selectedKey != null && context.mounted) {
      final location = GoRouterState.of(context).uri.path;
      final target = location.endsWith('/')
          ? '${location}hymn/$selectedKey'
          : '$location/hymn/$selectedKey';
      context.push(target);
    }
  }

  Future<void> _deleteSelectedHymns(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          '¿Eliminar ${_selectedKeys.length} cantos?',
          style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
        ),
        content: Text(
          'Esta acción eliminará de forma definitiva los ${_selectedKeys.length} cantos seleccionados de Firestore y del archivo local. ¿Confirmar?',
          style: GoogleFonts.nunito(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Cancelar', style: GoogleFonts.nunito()),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Eliminar',
              style: GoogleFonts.nunito(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      if (!mounted) return;
      final scaffoldMessenger = ScaffoldMessenger.of(context);

      BuildContext? loaderContext;
      showDialog(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        builder: (dContext) {
          loaderContext = dContext;
          return const Center(child: CircularProgressIndicator());
        },
      );

      try {
        final List<String> keys = _selectedKeys.toList();
        for (final key in keys) {
          final parts = key.split('-');
          final collection = parts[0];
          final id = int.parse(parts[1]);
          await ref.read(hymnsProvider(collection).notifier).deleteHymn(id);
        }

        if (mounted) {
          setState(() {
            _selectedKeys.clear();
            _isMultiSelectMode = false;
          });
          scaffoldMessenger.showSnackBar(
            SnackBar(
              content: Text(
                'Se eliminaron los cantos con éxito',
                style: GoogleFonts.nunito(),
              ),
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          scaffoldMessenger.showSnackBar(
            SnackBar(
              content: Text(
                'Error al eliminar: $e',
                style: GoogleFonts.nunito(),
              ),
              backgroundColor: Colors.redAccent,
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          );
        }
      } finally {
        if (loaderContext != null && Navigator.canPop(loaderContext!)) {
          Navigator.pop(loaderContext!);
        }
      }
    }
  }

  Future<void> _moveSelectedHymns(BuildContext context) async {
    String? targetCollection = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Trasladar ${_selectedKeys.length} cantos a:',
          style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
        ),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'iump'),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: 8.0,
                horizontal: 8.0,
              ),
              child: Row(
                children: [
                  const Icon(Icons.favorite_border_rounded, size: 20),
                  const SizedBox(width: 12),
                  Text(
                    'Himnario IUMP',
                    style: GoogleFonts.nunito(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'especiales'),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: 8.0,
                horizontal: 8.0,
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.music_note,
                    size: 20,
                    color: Color(0xFF8B5CF6),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Alabanzas Especiales',
                    style: GoogleFonts.nunito(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'coros'),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: 8.0,
                horizontal: 8.0,
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.library_music,
                    size: 20,
                    color: Color(0xFF10B981),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Coros de Avivamiento',
                    style: GoogleFonts.nunito(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (targetCollection != null) {
      if (!mounted) return;
      final scaffoldMessenger = ScaffoldMessenger.of(context);

      BuildContext? loaderContext;
      showDialog(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        builder: (dContext) {
          loaderContext = dContext;
          return const Center(child: CircularProgressIndicator());
        },
      );

      try {
        final List<String> keys = _selectedKeys.toList();
        final allHymns = ref.read(allHymnsGlobalProvider).value ?? [];

        for (final key in keys) {
          final parts = key.split('-');
          final collection = parts[0];
          final id = int.parse(parts[1]);

          if (collection == targetCollection) continue;

          final hymn = allHymns.firstWhere(
            (h) => h.collection == collection && h.id == id,
          );
          await ref
              .read(hymnsProvider(collection).notifier)
              .moveHymnTo(hymn, targetCollection);
        }

        if (mounted) {
          setState(() {
            _selectedKeys.clear();
            _isMultiSelectMode = false;
          });
          scaffoldMessenger.showSnackBar(
            SnackBar(
              content: Text(
                'Se trasladaron los cantos con éxito',
                style: GoogleFonts.nunito(),
              ),
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          scaffoldMessenger.showSnackBar(
            SnackBar(
              content: Text(
                'Error al trasladar: $e',
                style: GoogleFonts.nunito(),
              ),
              backgroundColor: Colors.redAccent,
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          );
        }
      } finally {
        if (loaderContext != null && Navigator.canPop(loaderContext!)) {
          Navigator.pop(loaderContext!);
        }
      }
    }
  }

  Future<void> _removeSelectedFromFavorites(BuildContext context) async {
    final count = _selectedKeys.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Quitar de Favoritos', style: GoogleFonts.outfit(fontWeight: FontWeight.bold)),
        content: Text('¿Deseas quitar los $count cantos seleccionados de tus favoritos?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Cancelar', style: GoogleFonts.nunito()),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text('Quitar', style: GoogleFonts.outfit(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      for (final key in _selectedKeys) {
        await ref.read(favoritesProvider.notifier).toggleFavorite(key);
      }
      if (mounted) {
        setState(() {
          _selectedKeys.clear();
          _isMultiSelectMode = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF1E293B),
            content: Text(
              'Se quitaron $count cantos de tus favoritos',
              style: GoogleFonts.nunito(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFF334155), width: 1),
            ),
          ),
        );
      }
    }
  }

  void _showFavoriteRemovedSnackBar(Hymn hymn, String key) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();

    final controller = messenger.showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF1E293B),
        content: Text(
          'Se quitó "${hymn.title}" de Favoritos',
          style: GoogleFonts.nunito(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        duration: const Duration(milliseconds: 2500),
        behavior: SnackBarBehavior.floating,
        dismissDirection: DismissDirection.down,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF334155), width: 1),
        ),
        action: SnackBarAction(
          label: 'DESHACER',
          textColor: const Color(0xFF38BDF8),
          onPressed: () {
            ref.read(favoritesProvider.notifier).toggleFavorite(key);
          },
        ),
      ),
    );

    // En Android (especialmente Samsung One UI), la presencia de un SnackBarAction
    // hace que el sistema fuerce el timeout de accesibilidad a 10-15 segundos.
    // Forzamos el cierre a los 2.5 segundos exactos para evitar que se quede pegado.
    Timer(const Duration(milliseconds: 2500), () {
      try {
        controller.close();
      } catch (_) {}
    });
  }

  Future<void> _assignCategoryToSelectedHymns(BuildContext context) async {
    final activeCollection = ref.read(activeCollectionProvider);
    final List<Map<String, String>> categories;
    if (activeCollection == 'especiales') {
      categories = [
        {'id': '', 'name': 'Sin Categoría / Ninguna (Desvincular)'},
        {'id': 'Coro Nacional', 'name': 'Coro Nacional'},
        {'id': 'Coros Unidos', 'name': 'Coros Unidos'},
      ];
    } else if (activeCollection == 'coros') {
      categories = [
        {'id': '', 'name': 'Sin Categoría / Ninguna (Desvincular)'},
        {'id': 'Con Acordes', 'name': 'Con Acordes'},
        {'id': 'DO', 'name': 'Tono DO'},
        {'id': 'RE', 'name': 'Tono RE'},
        {'id': 'MI', 'name': 'Tono MI'},
        {'id': 'FA', 'name': 'Tono FA'},
        {'id': 'SOL', 'name': 'Tono SOL'},
        {'id': 'LA', 'name': 'Tono LA'},
        {'id': 'SI', 'name': 'Tono SI'},
        {'id': 'Menores', 'name': 'Ritmo / Modo Menor'},
      ];
    } else {
      categories = [
        {'id': '', 'name': 'Sin Categoría / Ninguna (Desvincular)'},
        {'id': 'Predicación', 'name': 'Predicación'},
        {'id': 'Adoración', 'name': 'Adoración'},
        {'id': 'Consagración', 'name': 'Consagración'},
        {'id': 'Santa Cena', 'name': 'Santa Cena'},
        {'id': 'Coritos', 'name': 'Coritos'},
        {'id': 'Fúnebre', 'name': 'Fúnebre'},
        {'id': 'Navidad', 'name': 'Navidad'},
      ];
    }

    String selectedCategory = '';

    final categoryToAssign = await showDialog<String>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              title: Text(
                'Asignar Categoría (${_selectedKeys.length} cantos)',
                style: GoogleFonts.outfit(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Selecciona la categoría a la que deseas vincular o desvincular los cantos seleccionados:',
                    style: GoogleFonts.nunito(fontSize: 13.5),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: selectedCategory,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Categoría',
                      border: OutlineInputBorder(),
                    ),
                    items: categories.map((cat) {
                      return DropdownMenuItem<String>(
                        value: cat['id']!,
                        child: Text(cat['name']!, style: GoogleFonts.nunito()),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() {
                          selectedCategory = val;
                        });
                      }
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, null),
                  child: Text('Cancelar', style: GoogleFonts.nunito()),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () => Navigator.pop(context, selectedCategory),
                  child: Text(
                    'Aplicar a Seleccionados',
                    style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    if (categoryToAssign == null) return;

    if (!mounted) return;
    final scaffoldMessenger = ScaffoldMessenger.of(context);

    // Salir del modo de selección múltiple de inmediato para dar respuesta instantánea al usuario
    final List<String> keys = _selectedKeys.toList();
    setState(() {
      _selectedKeys.clear();
      _isMultiSelectMode = false;
    });

    // Mostrar feedback visual no bloqueante (evita para siempre pantallas negras o bloqueos de UI)
    scaffoldMessenger.hideCurrentSnackBar();
    scaffoldMessenger.showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF1E293B),
        content: Row(
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF38BDF8)),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                categoryToAssign.isEmpty
                    ? 'Removiendo categoría de ${keys.length} cantos...'
                    : 'Asignando categoría "$categoryToAssign" a ${keys.length} cantos...',
                style: GoogleFonts.nunito(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        duration: const Duration(seconds: 4),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF334155), width: 1),
        ),
      ),
    );

    int updatedCount = 0;
    try {
      final allHymns = ref.read(allHymnsGlobalProvider).value ?? [];

      for (final key in keys) {
        final parts = key.split('-');
        if (parts.length < 2) continue;
        final coll = parts[0];
        final id = int.parse(parts[1]);

        Hymn? existingHymn;
        final localHymns = ref.read(hymnsProvider(coll)).value;
        if (localHymns != null && localHymns.isNotEmpty) {
          final idx = localHymns.indexWhere((h) => h.id == id);
          if (idx != -1) existingHymn = localHymns[idx];
        }
        existingHymn ??= allHymns.where((h) => h.collection == coll && h.id == id).firstOrNull;

        if (existingHymn != null) {
          await ref
              .read(hymnsProvider(coll).notifier)
              .saveHymn(
                id: existingHymn.id,
                title: existingHymn.title,
                toneNote: existingHymn.toneNote,
                beats: existingHymn.beats,
                timeSignature: existingHymn.timeSignature,
                lyrics: existingHymn.lyrics,
                isNew: false,
                audioUrl: existingHymn.audioUrl,
                category: categoryToAssign,
                sheetMusicUrls: existingHymn.sheetMusicUrls,
              )
              .timeout(const Duration(seconds: 8));
          updatedCount++;
        }
      }

      scaffoldMessenger.hideCurrentSnackBar();
      scaffoldMessenger.showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF1E293B),
          content: Text(
            categoryToAssign.isEmpty
                ? 'Se removió la categoría a $updatedCount cantos'
                : 'Categoría "$categoryToAssign" asignada con éxito a $updatedCount cantos',
            style: GoogleFonts.nunito(
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFF334155), width: 1),
          ),
        ),
      );
    } catch (e) {
      debugPrint('>>> Error al asignar categoría: $e');
      scaffoldMessenger.hideCurrentSnackBar();
      scaffoldMessenger.showSnackBar(
        SnackBar(
          content: Text(
            'Error al asignar categoría: $e',
            style: GoogleFonts.nunito(),
          ),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
    }
  }

  void _returnToAdminDashboard() {
    final router = GoRouter.maybeOf(context);
    resetCatalogFilters(ref);
    if (router != null) {
      router.go('/home');
      router.push('/admin-dashboard');
    } else if (Navigator.canPop(context)) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(_activeSearchProvider, (previous, next) {
      if (next.isEmpty && _searchBarController.text.isNotEmpty) {
        _searchBarController.clear();
      }
    });

    final filteredHymnsAsync = ref.watch(
      filteredHymnsProvider(widget.isFavoritesTab),
    );
    final favorites = ref.watch(favoritesProvider);
    final activeCollection = ref.watch(activeCollectionProvider);
    final showFavorites =
        widget.isFavoritesTab || ref.watch(showFavoritesProvider);
    final activeCategory = ref.watch(activeCategoryProvider);
    final selectedTone = ref.watch(selectedToneFilterProvider);
    final onlyChords = ref.watch(onlyChordsFilterProvider);
    final adminMode = ref.watch(adminModeProvider);
    final fromAdmin =
        !widget.isFavoritesTab && ref.watch(fromAdminNavigationProvider);
    final adminReviewFilter = ref.watch(adminReviewFilterProvider);
    final hasActiveAdminReviewFilter =
        !widget.isFavoritesTab && adminMode && adminReviewFilter != 'all';
    final duplicateKeysAsync = adminMode
        ? ref.watch(duplicateHymnsKeysProvider)
        : null;
    final duplicateKeys = duplicateKeysAsync?.value ?? const <String>{};
    final duplicatePairs = const <DuplicatePair>[];
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final notation = ref.watch(notationProvider);
    final activeSearch = ref.watch(_activeSearchProvider);

    final onlyAudio = ref.watch(onlyAudioFilterProvider);
    final onlyScores = ref.watch(onlyScoresFilterProvider);

    final isFilterActive =
        activeCategory != 'Todos' ||
        selectedTone != 'Todos' ||
        onlyChords ||
        onlyAudio ||
        onlyScores ||
        hasActiveAdminReviewFilter;
    final showFilterBar =
        activeCollection == 'iump' ||
        activeCollection == 'especiales' ||
        activeCollection == 'coros' ||
        activeCollection == 'all' ||
        activeCollection == 'acordes' ||
        showFavorites;

    String getTitle() {
      if (showFavorites) return 'Mis Favoritos';
      if (hasActiveAdminReviewFilter) {
        return switch (adminReviewFilter) {
          'pending' => 'Cantos Pendientes',
          'reviewed' => 'Cantos Revisados',
          'david' => 'Auditoría · David',
          'mariapaz' => 'Auditoría · María Paz',
          _ => 'Buscador Global',
        };
      }
      if (activeCollection == 'especiales') return 'Alabanzas Especiales';
      if (activeCollection == 'coros') return 'Coros de Avivamiento';
      if (activeCollection == 'all') return 'Buscador Global';
      if (activeCollection == 'acordes') return 'Acordes & Guías';
      return 'Himnario IUMP';
    }

    final currentQuery = ref.watch(searchQueryProvider);

    return PopScope(
      canPop: !fromAdmin,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && fromAdmin) {
          _returnToAdminDashboard();
        }
      },
      child: Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // Fondo base gradiente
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

          // Círculo decorativo aurora superior derecha
          Positioned(
            top: -120,
            right: -120,
            child: Container(
              width: 320,
              height: 320,
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF6366F1).withValues(alpha: 0.18)
                    : const Color(0xFF818CF8).withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
            ),
          ),

          // Círculo decorativo aurora inferior izquierda
          Positioned(
            bottom: -80,
            left: -80,
            child: Container(
              width: 280,
              height: 280,
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFFEC4899).withValues(alpha: 0.12)
                    : const Color(0xFFF472B6).withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
            ),
          ),

          SafeArea(
            child: Column(
                  children: [
                    // Header fijo y elegante
                    Container(
                      decoration: BoxDecoration(
                        color: isDark
                            ? theme.colorScheme.surface.withValues(alpha: 0.8)
                            : Colors.white.withValues(alpha: 0.8),
                        border: Border(
                          bottom: BorderSide(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.05)
                                : Colors.black.withValues(alpha: 0.05),
                            width: 1,
                          ),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // AppBar Row
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8.0,
                              vertical: 4.0,
                            ),
                            child: Row(
                              children: [
                                if (_isMultiSelectMode)
                                  IconButton(
                                    icon: const Icon(Icons.close_rounded),
                                    onPressed: () {
                                      setState(() {
                                        _selectedKeys.clear();
                                        _isMultiSelectMode = false;
                                      });
                                    },
                                  )
                                else if (fromAdmin)
                                  IconButton(
                                    tooltip: 'Volver al Panel Admin',
                                    style: IconButton.styleFrom(
                                      backgroundColor: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                                      foregroundColor: const Color(0xFFF59E0B),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        side: BorderSide(
                                          color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
                                          width: 1,
                                        ),
                                      ),
                                    ),
                                    onPressed: _returnToAdminDashboard,
                                    icon: const Icon(Icons.arrow_back_rounded, size: 20),
                                  )
                                else if (Navigator.canPop(context))
                                  IconButton(
                                    icon: const Icon(Icons.arrow_back_rounded),
                                    onPressed: () => Navigator.pop(context),
                                  )
                                else
                                  const SizedBox(width: 8),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        _isMultiSelectMode
                                            ? '${_selectedKeys.length} seleccionados'
                                            : getTitle(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.outfit(
                                          fontWeight: FontWeight.bold,
                                          fontSize: fromAdmin ? 21 : 24,
                                          height: 1.15,
                                          color: theme.colorScheme.onSurface,
                                        ),
                                      ),
                                      if (!_isMultiSelectMode && fromAdmin)
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.shield_rounded,
                                              size: 12,
                                              color: Color(0xFFF59E0B),
                                            ),
                                            const SizedBox(width: 4),
                                            Flexible(
                                              child: Text(
                                                'Panel Admin · Toca un canto para editar',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts.nunito(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: isDark
                                                      ? const Color(0xFFFCD34D).withValues(alpha: 0.85)
                                                      : const Color(0xFFB45309),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                    ],
                                  ),
                                ),
                                if (!_isMultiSelectMode) ...[
                                  Tooltip(
                                    message:
                                        ref.watch(notationProvider) == 'spanish'
                                        ? 'Notación Latina (DO, RE). Toca para cambiar a Americana (C, D)'
                                        : 'Notación Americana (C, D). Toca para cambiar a Latina (DO, RE)',
                                    child: InkWell(
                                      onTap: () {
                                        ref
                                            .read(notationProvider.notifier)
                                            .toggleNotation();
                                      },
                                      borderRadius: BorderRadius.circular(20),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isDark
                                              ? theme.colorScheme.primary
                                                    .withValues(alpha: 0.15)
                                              : theme.colorScheme.primary
                                                    .withValues(alpha: 0.1),
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
                                          border: Border.all(
                                            color: theme.colorScheme.primary
                                                .withValues(alpha: 0.35),
                                            width: 1.2,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.music_note_rounded,
                                              size: 15,
                                              color: theme.colorScheme.primary,
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              ref.watch(notationProvider) ==
                                                      'spanish'
                                                  ? 'Latino (DO)'
                                                  : 'Amer. (C)',
                                              style: GoogleFonts.outfit(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 12,
                                                color:
                                                    theme.colorScheme.primary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                                if (_isMultiSelectMode) ...[
                                  if (widget.isFavoritesTab) ...[
                                    IconButton(
                                      icon: const Icon(
                                        Icons.heart_broken_rounded,
                                        color: Colors.redAccent,
                                      ),
                                      tooltip: 'Quitar de Favoritos',
                                      onPressed: _selectedKeys.isEmpty
                                          ? null
                                          : () => _removeSelectedFromFavorites(
                                              context,
                                            ),
                                    ),
                                  ] else ...[
                                    IconButton(
                                      icon: const Icon(
                                        Icons.category_rounded,
                                        color: Colors.amber,
                                      ),
                                      tooltip: 'Asignar Categoría',
                                      onPressed: _selectedKeys.isEmpty
                                          ? null
                                          : () => _assignCategoryToSelectedHymns(
                                              context,
                                            ),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.delete_rounded,
                                        color: Colors.redAccent,
                                      ),
                                      tooltip: 'Eliminar seleccionados',
                                      onPressed: _selectedKeys.isEmpty
                                          ? null
                                          : () => _deleteSelectedHymns(context),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.drive_file_move_rounded,
                                      ),
                                      tooltip: 'Trasladar seleccionados',
                                      onPressed: _selectedKeys.isEmpty
                                          ? null
                                          : () => _moveSelectedHymns(context),
                                    ),
                                  ],
                                ] else if (adminMode || widget.isFavoritesTab) ...[
                                  IconButton(
                                    icon: const Icon(Icons.checklist_rounded),
                                    tooltip: widget.isFavoritesTab
                                        ? 'Selección múltiple (quitar de favoritos)'
                                        : 'Selección múltiple (administrar)',
                                    onPressed: () {
                                      setState(() {
                                        _isMultiSelectMode = true;
                                      });
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),
                          // Buscador y botones rápidos
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              16.0,
                              8.0,
                              16.0,
                              12.0,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Material(
                                    type: MaterialType.transparency,
                                    child: SearchBar(
                                        controller: _searchBarController,
                                        autoFocus: widget.autoFocusSearch,
                                        hintText:
                                            'Buscar por título, número o letra...',
                                        hintStyle: WidgetStatePropertyAll(
                                          GoogleFonts.nunito(
                                            color: isDark
                                                ? Colors.white38
                                                : Colors.black38,
                                            fontSize: 14,
                                          ),
                                        ),
                                        leading: Padding(
                                          padding: const EdgeInsets.only(
                                            left: 8.0,
                                          ),
                                          child: Icon(
                                            Icons.search_rounded,
                                            color: isDark
                                                ? Colors.white60
                                                : Colors.black45,
                                          ),
                                        ),
                                        trailing: [
                                          IconButton(
                                            icon: const Icon(
                                              Icons.auto_awesome_rounded,
                                              color: Colors.amber,
                                              size: 22,
                                            ),
                                            tooltip: 'Asistente Bíblico e IA ✨',
                                            onPressed: () {
                                              final currentQuery = ref.read(_activeSearchProvider);
                                              _showSemanticSearchDialog(
                                                context,
                                                ref,
                                                initialQuery: currentQuery,
                                              );
                                            },
                                          ),
                                          if (_searchBarController.text.isNotEmpty)
                                            IconButton(
                                              icon: Icon(
                                                Icons.close_rounded,
                                                color: isDark
                                                    ? Colors.white70
                                                    : Colors.black54,
                                              ),
                                              tooltip: 'Borrar búsqueda',
                                              onPressed: () {
                                                _searchBarController.clear();
                                                ref
                                                    .read(
                                                      _activeSearchProvider
                                                          .notifier,
                                                    )
                                                    .updateQueryImmediately('');
                                                _resetScrollToTop();
                                              },
                                            ),
                                        ],
                                        elevation: const WidgetStatePropertyAll(
                                          0,
                                        ),
                                        backgroundColor: WidgetStatePropertyAll(
                                          isDark
                                              ? Colors.white.withValues(
                                                  alpha: 0.04,
                                                )
                                              : theme
                                                    .colorScheme
                                                    .surfaceContainerHighest
                                                    .withValues(alpha: 0.4),
                                        ),
                                        onChanged: (value) {
                                          ref
                                              .read(
                                                _activeSearchProvider.notifier,
                                              )
                                              .updateQuery(value);
                                          _resetScrollToTop();
                                        },
                                        onSubmitted: (_) {
                                          FocusScope.of(context).unfocus();
                                        },
                                      ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                if (showFilterBar)
                                  IconButton(
                                    onPressed: () =>
                                        _showFilterBottomSheet(context, ref),
                                    tooltip: 'Filtrar por categoría o tono',
                                    style: IconButton.styleFrom(
                                      backgroundColor: isFilterActive
                                          ? theme.colorScheme.primary
                                                .withValues(alpha: 0.12)
                                          : (isDark
                                                ? Colors.white.withValues(
                                                    alpha: 0.04,
                                                  )
                                                : theme
                                                      .colorScheme
                                                      .surfaceContainerHighest
                                                      .withValues(alpha: 0.4)),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      minimumSize: const Size(50, 50),
                                    ),
                                    icon: Icon(
                                      Icons.filter_list_rounded,
                                      color: isFilterActive
                                          ? theme.colorScheme.primary
                                          : (isDark
                                                ? Colors.white70
                                                : Colors.black54),
                                    ),
                                  ),
                                if (showFilterBar) const SizedBox(width: 8),
                                if (!widget.isFavoritesTab) ...[
                                  IconButton(
                                    onPressed: () {
                                      ref
                                          .read(showFavoritesProvider.notifier)
                                          .toggle();
                                    },
                                    tooltip: showFavorites
                                        ? 'Mostrar todos'
                                        : 'Mostrar guardados',
                                    style: IconButton.styleFrom(
                                      backgroundColor: showFavorites
                                          ? theme.colorScheme.primary.withValues(
                                              alpha: 0.12,
                                            )
                                          : (isDark
                                                ? Colors.white.withValues(
                                                    alpha: 0.04,
                                                  )
                                                : theme
                                                      .colorScheme
                                                      .surfaceContainerHighest
                                                      .withValues(alpha: 0.4)),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      minimumSize: const Size(50, 50),
                                    ),
                                    icon: Icon(
                                      showFavorites
                                          ? Icons.favorite_rounded
                                          : Icons.favorite_border_rounded,
                                      color: showFavorites
                                          ? theme.colorScheme.primary
                                          : (isDark
                                                ? Colors.white70
                                                : Colors.black54),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          // Categorías deslizantes (IUMP, Alabanzas Especiales, Coros)
                          if (showFilterBar)
                            _buildHorizontalFilterChips(
                              ref,
                              activeCollection,
                              activeCategory,
                              fromAdmin: fromAdmin,
                            ),

                          // Panel Administrador de Revisión de Duplicados en Pares (1 vs 1)
                          if (adminMode && duplicatePairs.isNotEmpty) ...[
                            Container(
                              margin: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 6,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.amber.withValues(
                                  alpha: isDark ? 0.12 : 0.08,
                                ),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: Colors.amber.withValues(alpha: 0.4),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.warning_amber_rounded,
                                    color: Colors.amber,
                                    size: 22,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Panel Administrador • Auditoría',
                                          style: GoogleFonts.outfit(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13,
                                            color: Colors.amber[700],
                                          ),
                                        ),
                                        Text(
                                          '⚠️ Quedan ${duplicatePairs.length} pares por revisar',
                                          style: GoogleFonts.nunito(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                            color: isDark
                                                ? Colors.white70
                                                : Colors.black87,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  ElevatedButton.icon(
                                    onPressed: () => DuplicatePairsDialog.show(
                                      context,
                                      duplicatePairs,
                                    ),
                                    icon: const Icon(
                                      Icons.compare_arrows_rounded,
                                      size: 16,
                                      color: Colors.black,
                                    ),
                                    label: Text(
                                      'Revisar (1 vs 1)',
                                      style: GoogleFonts.outfit(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                        color: Colors.black,
                                      ),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.amber[500],
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 8,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    // Contenido de la lista expandido, asegurando que no se superponga
                    Expanded(
                      child: filteredHymnsAsync.when(
                        data: (hymns) {
                          final query = ref.watch(_activeSearchProvider);
                          final isSearchingFavorites = showFavorites && query.trim().isNotEmpty;
                          final suggestions = isSearchingFavorites
                              ? ref.watch(suggestedFavoritesHymnsProvider)
                              : const <Hymn>[];

                          if (hymns.isEmpty && suggestions.isEmpty) {
                            return Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 32.0,
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      showFavorites
                                          ? Icons.favorite_border_rounded
                                          : (hasActiveAdminReviewFilter && query.isEmpty
                                              ? (adminReviewFilter == 'pending'
                                                  ? Icons.verified_rounded
                                                  : Icons.fact_check_outlined)
                                              : Icons.search_off_rounded),
                                      size: 64,
                                      color: (hasActiveAdminReviewFilter &&
                                              adminReviewFilter == 'pending' &&
                                              query.isEmpty)
                                          ? const Color(0xFF10B981).withValues(alpha: 0.7)
                                          : (isDark
                                              ? Colors.white24
                                              : Colors.black12),
                                    ),
                                    const SizedBox(height: 16),
                                    Text(
                                      showFavorites
                                          ? (query.isNotEmpty
                                              ? 'No se encontraron cantos con "$query"'
                                              : 'Aún no tienes cantos en tus favoritos')
                                          : (hasActiveAdminReviewFilter && query.isEmpty
                                              ? switch (adminReviewFilter) {
                                                  'pending' => '¡Excelente! No hay cantos pendientes de revisión',
                                                  'reviewed' => 'Aún no hay cantos marcados como revisados',
                                                  'david' => 'David aún no tiene cantos firmados en esta vista',
                                                  'mariapaz' => 'María Paz aún no tiene cantos firmados en esta vista',
                                                  _ => 'No se encontraron himnos locales',
                                                }
                                              : 'No se encontraron himnos locales'),
                                      style: GoogleFonts.outfit(
                                        fontSize: 18,
                                        color: isDark ? Colors.white70 : Colors.black87,
                                        fontWeight: FontWeight.bold,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                    if (hasActiveAdminReviewFilter && query.isEmpty) ...[
                                      const SizedBox(height: 18),
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 18,
                                            vertical: 11,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(14),
                                          ),
                                        ),
                                        onPressed: () {
                                          ref
                                              .read(adminReviewFilterProvider.notifier)
                                              .setFilter('all');
                                          _resetScrollToTop();
                                        },
                                        icon: const Icon(Icons.filter_alt_off_rounded, size: 18),
                                        label: Text(
                                          'Ver todos los cantos',
                                          style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                    ],
                                    if (showFavorites && query.isEmpty) ...[
                                      const SizedBox(height: 8),
                                      Text(
                                        'Busca cualquier canto arriba o explora el himnario para guardarlos aquí con el corazón ♡',
                                        style: GoogleFonts.outfit(
                                          fontSize: 14,
                                          color: Colors.grey,
                                        ),
                                        textAlign: TextAlign.center,
                                      ),
                                      const SizedBox(height: 20),
                                      ElevatedButton.icon(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: theme.colorScheme.primary,
                                          foregroundColor: theme.colorScheme.onPrimary,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 20,
                                            vertical: 12,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(16),
                                          ),
                                        ),
                                        icon: const Icon(Icons.menu_book_rounded, size: 20),
                                        label: Text(
                                          'Explorar Himnario',
                                          style: GoogleFonts.outfit(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        onPressed: () {
                                          resetCatalogFilters(ref);
                                          ref.read(activeCollectionProvider.notifier).setCollection('all');
                                          context.go('/home/hymns');
                                        },
                                      ),
                                    ],
                                    if (query.isNotEmpty) ...[
                                      const SizedBox(height: 18),
                                      ElevatedButton.icon(
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Colors.amber.shade700,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 20,
                                            vertical: 12,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              16,
                                            ),
                                          ),
                                        ),
                                        icon: const Icon(
                                          Icons.auto_awesome_rounded,
                                          color: Colors.white,
                                          size: 20,
                                        ),
                                        label: Text(
                                          'Asistente Bíblico e IA ✨',
                                          style: GoogleFonts.nunito(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        onPressed: () => _showSemanticSearchDialog(
                                          context,
                                          ref,
                                          initialQuery: query,
                                        ),
                                      ),
                                      if (!kIsWeb || adminMode) ...[
                                        const SizedBox(height: 10),
                                        OutlinedButton.icon(
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 20,
                                              vertical: 12,
                                            ),
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(
                                                16,
                                              ),
                                            ),
                                          ),
                                          icon: const Icon(
                                            Icons.cloud_sync_rounded,
                                          ),
                                          label: Text(
                                            'Buscar en Internet',
                                            style: GoogleFonts.nunito(
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          onPressed: () =>
                                              _showOnlineSearchDialog(
                                                context,
                                                ref,
                                                query,
                                              ),
                                        ),
                                      ],
                                    ],
                                  ],
                                ),
                              ),
                            );
                          }

                          Widget buildHymnCard(
                            BuildContext context,
                            Hymn hymn, {
                            int? reorderIndex,
                            bool isSuggestion = false,
                          }) {
                            final key = '${hymn.collection}-${hymn.id}';
                            final isSelected = _selectedKeys.contains(key);
                            final isFavorite = favorites.contains(key);
                            final isDuplicate =
                                adminMode && duplicateKeys.contains(key);

                            final (List<Color> badgeGradient, Color badgeBorder, Color badgeShadow, Color badgeTagColor, String collectionName) = switch (hymn.collection) {
                              'iump' => (
                                [const Color(0xFF1D4ED8), const Color(0xFF3B82F6)],
                                const Color(0xFF60A5FA).withValues(alpha: 0.4),
                                const Color(0xFF2563EB).withValues(alpha: 0.3),
                                const Color(0xFF3B82F6),
                                'Himnario IUMP',
                              ),
                              'especiales' => (
                                [const Color(0xFF6D28D9), const Color(0xFF8B5CF6)],
                                const Color(0xFFA78BFA).withValues(alpha: 0.4),
                                const Color(0xFF7C3AED).withValues(alpha: 0.3),
                                const Color(0xFF8B5CF6),
                                'Especial',
                              ),
                              'coros' => (
                                [const Color(0xFF047857), const Color(0xFF10B981)],
                                const Color(0xFF34D399).withValues(alpha: 0.4),
                                const Color(0xFF059669).withValues(alpha: 0.3),
                                const Color(0xFF10B981),
                                'Coro',
                              ),
                              _ => (
                                [const Color(0xFF0284C7), const Color(0xFF0EA5E9)],
                                const Color(0xFF38BDF8).withValues(alpha: 0.4),
                                const Color(0xFF0284C7).withValues(alpha: 0.3),
                                const Color(0xFF0EA5E9),
                                'Alabanza',
                              ),
                            };

                            final Color defaultCardColor = isDark
                                ? const Color(0xFF162032)
                                : Colors.white;
                            final Color cardColor = isSelected
                                ? theme.colorScheme.primary.withValues(
                                    alpha: isDark ? 0.16 : 0.08,
                                  )
                                : (isDuplicate
                                      ? Colors.amber.withValues(
                                          alpha: isDark ? 0.12 : 0.06,
                                        )
                                      : defaultCardColor);

                            final cardWidget = Container(
                              margin: const EdgeInsets.only(bottom: 12.0),
                              decoration: BoxDecoration(
                                color: cardColor,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: isSelected
                                      ? theme.colorScheme.primary
                                      : (isDuplicate
                                            ? Colors.amber.withValues(
                                                alpha: isDark ? 0.5 : 0.35,
                                              )
                                            : (isDark
                                                  ? const Color(0xFF2A374D).withValues(
                                                      alpha: 0.7,
                                                    )
                                                  : const Color(0xFFE2E8F0))),
                                  width: isSelected
                                      ? 1.5
                                      : (isDuplicate ? 1.5 : 1.1),
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(
                                      alpha: isDark ? 0.22 : 0.04,
                                    ),
                                    blurRadius: 10,
                                    offset: const Offset(0, 3),
                                  ),
                                ],
                              ),
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(18),
                                  onTap: () {
                                    if (_isMultiSelectMode) {
                                      setState(() {
                                        if (isSelected) {
                                          _selectedKeys.remove(key);
                                          if (_selectedKeys.isEmpty) {
                                            _isMultiSelectMode = false;
                                          }
                                        } else {
                                          _selectedKeys.add(key);
                                        }
                                      });
                                    } else {
                                      {
                                        final location = GoRouterState.of(
                                          context,
                                        ).uri.path;
                                        final target = location.endsWith('/')
                                            ? '${location}hymn/$key'
                                            : '$location/hymn/$key';
                                        context.push(target);
                                      }
                                    }
                                  },
                                  onLongPress: adminMode
                                      ? () {
                                          setState(() {
                                            _isMultiSelectMode = true;
                                            _selectedKeys.add(key);
                                          });
                                        }
                                      : null,
                                  child: Padding(
                                    padding: const EdgeInsets.all(14.0),
                                    child: Row(
                                      children: [
                                        if (_isMultiSelectMode) ...[
                                          Checkbox(
                                            value: isSelected,
                                            activeColor:
                                                theme.colorScheme.primary,
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            onChanged: (val) {
                                              setState(() {
                                                if (isSelected) {
                                                  _selectedKeys.remove(key);
                                                  if (_selectedKeys.isEmpty) {
                                                    _isMultiSelectMode = false;
                                                  }
                                                } else {
                                                  _selectedKeys.add(key);
                                                }
                                              });
                                            },
                                          ),
                                          const SizedBox(width: 8),
                                        ],
                                        Hero(
                                          tag: 'hymn_icon_$key',
                                          child: Container(
                                            width: 48,
                                            height: 48,
                                            decoration: BoxDecoration(
                                              gradient: LinearGradient(
                                                colors: badgeGradient,
                                                begin: Alignment.topLeft,
                                                end: Alignment.bottomRight,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(15),
                                              border: Border.all(
                                                color: badgeBorder,
                                                width: 1.2,
                                              ),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: badgeShadow,
                                                  blurRadius: 8,
                                                  offset: const Offset(0, 2),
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
                                                      fontSize: 16,
                                                      letterSpacing: 0.2,
                                                      shadows: const [
                                                        Shadow(
                                                          color: Colors.black38,
                                                          offset: Offset(0, 1),
                                                          blurRadius: 2,
                                                        ),
                                                      ],
                                                    ),
                                                  )
                                                : Icon(
                                                    hymn.collection == 'especiales'
                                                        ? Icons.music_note_rounded
                                                        : Icons.library_music_rounded,
                                                    color: Colors.white,
                                                    size: 24,
                                                    shadows: const [
                                                      Shadow(
                                                        color: Colors.black38,
                                                        offset: Offset(0, 1),
                                                        blurRadius: 2,
                                                      ),
                                                    ],
                                                  ),
                                          ),
                                        ),
                                        const SizedBox(width: 14),
                                        // Detalles
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Hero(
                                                tag:
                                                    'hymn-title-${hymn.collection}-${hymn.id}',
                                                child: Material(
                                                  type:
                                                      MaterialType.transparency,
                                                  child: Text(
                                                    hymn.title,
                                                    style: GoogleFonts.outfit(
                                                      fontSize: 16,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: theme
                                                          .colorScheme
                                                          .onSurface,
                                                    ),
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(height: 5),
                                              Wrap(
                                                spacing: 6,
                                                runSpacing: 4,
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                children: [
                                                  if (isDuplicate) ...[
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 8,
                                                            vertical: 3,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: Colors.amber
                                                            .withValues(
                                                              alpha: isDark
                                                                  ? 0.15
                                                                  : 0.08,
                                                            ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              8,
                                                            ),
                                                        border: Border.all(
                                                          color: Colors.amber
                                                              .withValues(
                                                                alpha: isDark
                                                                    ? 0.3
                                                                    : 0.2,
                                                              ),
                                                          width: 0.8,
                                                        ),
                                                      ),
                                                      child: Row(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          const Icon(
                                                            Icons
                                                                .warning_amber_rounded,
                                                            color: Colors.amber,
                                                            size: 12,
                                                          ),
                                                          const SizedBox(
                                                            width: 4,
                                                          ),
                                                          Text(
                                                            'DUPLICADO',
                                                            style: GoogleFonts.nunito(
                                                              fontSize: 10,
                                                              color: isDark
                                                                  ? Colors
                                                                        .amber[200]
                                                                  : Colors
                                                                        .amber[900],
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ],
                                                  if (showFavorites ||
                                                      activeCollection ==
                                                          'all') ...[
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 8,
                                                            vertical: 3,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: badgeTagColor
                                                            .withValues(
                                                              alpha: isDark
                                                                  ? 0.14
                                                                  : 0.08,
                                                            ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              8,
                                                            ),
                                                        border: Border.all(
                                                          color: badgeTagColor
                                                              .withValues(
                                                                alpha: isDark
                                                                    ? 0.3
                                                                    : 0.2,
                                                              ),
                                                          width: 0.8,
                                                        ),
                                                      ),
                                                      child: Text(
                                                        collectionName,
                                                        style:
                                                            GoogleFonts.outfit(
                                                              fontSize: 11,
                                                              color: isDark
                                                                  ? badgeTagColor
                                                                      .withValues(
                                                                        alpha: 0.95,
                                                                      )
                                                                  : badgeTagColor,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                            ),
                                                      ),
                                                    ),
                                                  ],
                                                  if (adminMode) ...[
                                                    Container(
                                                      key: ValueKey('list_badge_${hymn.collection}_${hymn.id}_${hymn.reviewedAt}'),
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 8,
                                                            vertical: 3,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: (hymn.isReviewed
                                                                ? const Color(0xFF10B981)
                                                                : Colors.amber)
                                                            .withValues(
                                                              alpha: isDark
                                                                  ? 0.16
                                                                  : 0.09,
                                                            ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              8,
                                                            ),
                                                        border: Border.all(
                                                          color: (hymn.isReviewed
                                                                  ? const Color(0xFF10B981)
                                                                  : Colors.amber)
                                                              .withValues(
                                                                alpha: isDark
                                                                    ? 0.35
                                                                    : 0.25,
                                                              ),
                                                          width: 0.8,
                                                        ),
                                                      ),
                                                      child: Row(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          Icon(
                                                            hymn.isReviewed
                                                                ? Icons.check_circle_rounded
                                                                : Icons.pending_actions_rounded,
                                                            color: hymn.isReviewed
                                                                ? const Color(0xFF10B981)
                                                                : Colors.amber.shade700,
                                                            size: 12,
                                                          ),
                                                          const SizedBox(
                                                            width: 4,
                                                          ),
                                                          Text(
                                                            hymn.isReviewed
                                                                ? (hymn.reviewedBy != null
                                                                    ? 'Revisado (${hymn.reviewedBy} • ${hymn.formattedReviewedDate ?? "Hoy"})'
                                                                    : (hymn.formattedReviewedDate != null
                                                                        ? 'Revisado (${hymn.formattedReviewedDate})'
                                                                        : 'Revisado'))
                                                                : 'Pendiente',
                                                            style: GoogleFonts.nunito(
                                                              fontSize: 10,
                                                              color: hymn.isReviewed
                                                                  ? (isDark
                                                                      ? const Color(0xFF6EE7B7)
                                                                      : const Color(0xFF047857))
                                                                  : (isDark
                                                                      ? Colors.amber[200]
                                                                      : Colors.amber[900]),
                                                              fontWeight:
                                                                  FontWeight.bold,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ],
                                                  if (hymn.tone.isNotEmpty)
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 7,
                                                            vertical: 2.5,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: const Color(
                                                          0xFF0EA5E9,
                                                        ).withValues(
                                                          alpha: isDark
                                                              ? 0.15
                                                              : 0.08,
                                                        ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              7,
                                                            ),
                                                        border: Border.all(
                                                          color: const Color(
                                                            0xFF38BDF8,
                                                          ).withValues(
                                                            alpha: isDark
                                                                ? 0.30
                                                                : 0.20,
                                                          ),
                                                          width: 0.8,
                                                        ),
                                                      ),
                                                      child: Row(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          const Icon(
                                                            Icons
                                                                .music_note_rounded,
                                                            size: 11,
                                                            color: Color(
                                                              0xFF38BDF8,
                                                            ),
                                                          ),
                                                          const SizedBox(
                                                            width: 3,
                                                          ),
                                                          Text(
                                                            Hymn.formatToneDisplay(
                                                              hymn.tone,
                                                              notation,
                                                            ),
                                                            style: GoogleFonts.outfit(
                                                              fontSize: 11,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                              color: isDark
                                                                  ? const Color(
                                                                      0xFF7DD3FC,
                                                                    )
                                                                  : const Color(
                                                                      0xFF0284C7,
                                                                    ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        // Acciones rápidas (Indicadores de Audio/YouTube/Partitura, Favoritos y Navegación)
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (hymn.hasAudioFile) ...[
                                              Tooltip(
                                                message: 'Tiene pista o audio de práctica',
                                                child: Container(
                                                  padding: const EdgeInsets.all(4.5),
                                                  decoration: BoxDecoration(
                                                    color: Colors.amber.withValues(
                                                      alpha: isDark ? 0.20 : 0.12,
                                                    ),
                                                    shape: BoxShape.circle,
                                                  ),
                                                  child: const Icon(
                                                    Icons.headphones_rounded,
                                                    size: 14,
                                                    color: Colors.amber,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                            ],
                                            if (hymn.hasYoutube) ...[
                                              Tooltip(
                                                message: 'Tiene video oficial en YouTube',
                                                child: Container(
                                                  padding: const EdgeInsets.all(4.5),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFEF4444).withValues(
                                                      alpha: isDark ? 0.20 : 0.12,
                                                    ),
                                                    shape: BoxShape.circle,
                                                  ),
                                                  child: const Icon(
                                                    Icons.play_circle_fill_rounded,
                                                    size: 14,
                                                    color: Color(0xFFEF4444),
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                            ],
                                            if (hymn.sheetMusicUrls.isNotEmpty) ...[
                                              Tooltip(
                                                message: 'Tiene partituras o guías adjuntas',
                                                child: Container(
                                                  padding: const EdgeInsets.all(4.5),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFF8B5CF6).withValues(
                                                      alpha: isDark ? 0.20 : 0.12,
                                                    ),
                                                    shape: BoxShape.circle,
                                                  ),
                                                  child: const Icon(
                                                    Icons.menu_book_rounded,
                                                    size: 14,
                                                    color: Color(0xFF8B5CF6),
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                            ],
                                            IconButton(
                                              visualDensity: VisualDensity.compact,
                                              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                              padding: EdgeInsets.zero,
                                              icon: Icon(
                                                isFavorite
                                                    ? Icons.favorite_rounded
                                                    : Icons
                                                          .favorite_border_rounded,
                                                color: isFavorite
                                                    ? const Color(0xFFF43F5E)
                                                    : (isSuggestion
                                                          ? Colors.amber.shade700
                                                          : (isDark
                                                                ? Colors.white30
                                                                : Colors.black26)),
                                                size: 20,
                                              ),
                                              tooltip: isFavorite ? 'En favoritos' : 'Añadir a favoritos',
                                              onPressed: () {
                                                ref
                                                    .read(
                                                      favoritesProvider
                                                          .notifier,
                                                    )
                                                    .toggleFavorite(key);
                                                if (isSuggestion && !isFavorite) {
                                                  ScaffoldMessenger.of(context).hideCurrentSnackBar();
                                                  ScaffoldMessenger.of(context).showSnackBar(
                                                    SnackBar(
                                                      content: Text(
                                                        '¡${hymn.title} añadido a Favoritos! ✨',
                                                        style: GoogleFonts.nunito(fontWeight: FontWeight.bold),
                                                      ),
                                                      duration: const Duration(seconds: 2),
                                                      behavior: SnackBarBehavior.floating,
                                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                                    ),
                                                  );
                                                }
                                              },
                                            ),
                                            if (showFavorites &&
                                                !_isMultiSelectMode &&
                                                activeSearch.isEmpty &&
                                                reorderIndex != null)
                                              ReorderableDragStartListener(
                                                index: reorderIndex,
                                                child: Icon(
                                                  Icons.drag_handle_rounded,
                                                  color: theme
                                                      .colorScheme
                                                      .onSurfaceVariant
                                                      .withValues(alpha: 0.5),
                                                ),
                                              )
                                            else
                                              Icon(
                                                Icons.chevron_right_rounded,
                                                color: theme
                                                    .colorScheme
                                                    .onSurfaceVariant
                                                    .withValues(alpha: 0.3),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );

                            if (_isMultiSelectMode || isSuggestion) {
                              return KeyedSubtree(
                                key: ValueKey(key),
                                child: cardWidget,
                              );
                            }

                            final canSwipeLeft = widget.isFavoritesTab || showFavorites || isFavorite;

                            return Dismissible(
                              key: ValueKey('swipe_$key'),
                              dragStartBehavior: DragStartBehavior.start,
                              direction: canSwipeLeft
                                  ? DismissDirection.horizontal
                                  : DismissDirection.startToEnd,
                              confirmDismiss: (direction) async {
                                if (direction == DismissDirection.startToEnd) {
                                  showAddToSetlistDialog(context, ref, hymn);
                                  return false; // Rebota suavemente a su posición
                                }
                                if (direction == DismissDirection.endToStart) {
                                  if (widget.isFavoritesTab || showFavorites) {
                                    // Pestaña o filtro exclusivo de Favoritos: SÍ se descarta visualmente de la lista de favoritos
                                    return true;
                                  }
                                  // Catálogo general o buscador:
                                  // NO se elimina el canto de la pantalla.
                                  // Solo quitamos el favorito (el corazón pasa a estar vacío)
                                  // y rebotamos la tarjeta suavemente a su lugar.
                                  ref.read(favoritesProvider.notifier).toggleFavorite(key);
                                  _showFavoriteRemovedSnackBar(hymn, key);
                                  return false; // Rebota suavemente y permanece en la lista
                                }
                                return false;
                              },
                              onDismissed: (direction) {
                                if (direction == DismissDirection.endToStart) {
                                  ref.read(favoritesProvider.notifier).toggleFavorite(key);
                                  _showFavoriteRemovedSnackBar(hymn, key);
                                }
                              },
                              background: Container(
                                margin: const EdgeInsets.only(bottom: 12.0),
                                decoration: BoxDecoration(
                                  gradient: const LinearGradient(
                                    colors: [Color(0xFF0284C7), Color(0xFF0EA5E9)],
                                    begin: Alignment.centerLeft,
                                    end: Alignment.centerRight,
                                  ),
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                alignment: Alignment.centerLeft,
                                padding: const EdgeInsets.symmetric(horizontal: 24.0),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.playlist_add_rounded, color: Colors.white, size: 26),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Añadir a Repertorio',
                                      style: GoogleFonts.outfit(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              secondaryBackground: canSwipeLeft
                                  ? Container(
                                      margin: const EdgeInsets.only(bottom: 12.0),
                                      decoration: BoxDecoration(
                                        gradient: const LinearGradient(
                                          colors: [Color(0xFFEF4444), Color(0xFFDC2626)],
                                          begin: Alignment.centerLeft,
                                          end: Alignment.centerRight,
                                        ),
                                        borderRadius: BorderRadius.circular(18),
                                      ),
                                      alignment: Alignment.centerRight,
                                      padding: const EdgeInsets.symmetric(horizontal: 24.0),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            'Quitar de Favoritos',
                                            style: GoogleFonts.outfit(
                                              color: Colors.white,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          const Icon(Icons.heart_broken_rounded, color: Colors.white, size: 24),
                                        ],
                                      ),
                                    )
                                  : null,
                              child: cardWidget,
                            );
                          }

                          Widget buildHymnItem(
                            BuildContext context,
                            int index,
                          ) {
                            final hymn = hymns[index];
                            final key = '${hymn.collection}-${hymn.id}';
                            return RepaintBoundary(
                              key: ValueKey('repaint_$key'),
                              child: buildHymnCard(
                                context,
                                hymn,
                                reorderIndex: index,
                              ),
                            );
                          }

                          if (isSearchingFavorites && suggestions.isNotEmpty) {
                            final hasFavs = hymns.isNotEmpty;
                            final favCount = hymns.length;
                            final sugCount = suggestions.length;
                            final totalCount = hasFavs
                                ? (1 + favCount + 1 + sugCount)
                                : (1 + sugCount);

                            return Scrollbar(
                              interactive: true,
                              controller: _scrollController,
                              child: ListView.builder(
                                controller: _scrollController,
                                cacheExtent: 800.0,
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                                padding: const EdgeInsets.fromLTRB(
                                  16.0,
                                  8.0,
                                  16.0,
                                  180.0,
                                ),
                                itemCount: totalCount,
                                itemBuilder: (context, index) {
                                  if (hasFavs) {
                                    if (index == 0) {
                                      return Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 8.0,
                                          top: 4.0,
                                        ),
                                        child: Text(
                                          '⭐ En tus Favoritos ($favCount)',
                                          style: GoogleFonts.outfit(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                            color: theme.colorScheme.primary,
                                          ),
                                        ),
                                      );
                                    }
                                    if (index <= favCount) {
                                      final h = hymns[index - 1];
                                      final k = '${h.collection}-${h.id}';
                                      return RepaintBoundary(
                                        key: ValueKey('repaint_fav_$k'),
                                        child: buildHymnCard(
                                          context,
                                          h,
                                        ),
                                      );
                                    }
                                    if (index == favCount + 1) {
                                      return Padding(
                                        padding: const EdgeInsets.only(
                                          top: 16.0,
                                          bottom: 10.0,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            color: (isDark
                                                    ? Colors.amber.shade900
                                                    : Colors.amber.shade50)
                                                .withValues(alpha: 0.25),
                                            borderRadius:
                                                BorderRadius.circular(12),
                                            border: Border.all(
                                              color: Colors.amber.shade700
                                                  .withValues(alpha: 0.3),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.travel_explore_rounded,
                                                size: 18,
                                                color: Colors.amber.shade700,
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  'Del Himnario general',
                                                  style: GoogleFonts.outfit(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 13,
                                                    color: isDark
                                                        ? Colors.amber.shade200
                                                        : Colors.amber.shade900,
                                                  ),
                                                ),
                                              ),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 2,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: theme
                                                      .colorScheme
                                                      .primary
                                                      .withValues(alpha: 0.15),
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                ),
                                                child: Text(
                                                  'Toca ♡ para guardar',
                                                  style: GoogleFonts.outfit(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: theme
                                                        .colorScheme
                                                        .primary,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    }
                                    final sugIndex = index - favCount - 2;
                                    final h = suggestions[sugIndex];
                                    final k = '${h.collection}-${h.id}';
                                    return RepaintBoundary(
                                      key: ValueKey('repaint_sug_$k'),
                                      child: buildHymnCard(
                                        context,
                                        h,
                                        isSuggestion: true,
                                      ),
                                    );
                                  } else {
                                    if (index == 0) {
                                      return Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 12.0,
                                          top: 4.0,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            color: (isDark
                                                    ? Colors.amber.shade900
                                                    : Colors.amber.shade50)
                                                .withValues(alpha: 0.25),
                                            borderRadius:
                                                BorderRadius.circular(12),
                                            border: Border.all(
                                              color: Colors.amber.shade700
                                                  .withValues(alpha: 0.3),
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.travel_explore_rounded,
                                                size: 18,
                                                color: Colors.amber.shade700,
                                              ),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  'Encontrado en el Himnario general',
                                                  style: GoogleFonts.outfit(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 13,
                                                    color: isDark
                                                        ? Colors.amber.shade200
                                                        : Colors.amber.shade900,
                                                  ),
                                                ),
                                              ),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 2,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: theme
                                                      .colorScheme
                                                      .primary
                                                      .withValues(alpha: 0.15),
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                ),
                                                child: Text(
                                                  'Toca ♡ para guardar',
                                                  style: GoogleFonts.outfit(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: theme
                                                        .colorScheme
                                                        .primary,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    }
                                    final h = suggestions[index - 1];
                                    final k = '${h.collection}-${h.id}';
                                    return RepaintBoundary(
                                      key: ValueKey('repaint_sug_nofav_$k'),
                                      child: buildHymnCard(
                                        context,
                                        h,
                                        isSuggestion: true,
                                      ),
                                    );
                                  }
                                },
                              ),
                            );
                          }

                          if (showFavorites &&
                              !_isMultiSelectMode &&
                              activeSearch.isEmpty) {
                            return Scrollbar(
                              interactive: true,
                              controller: _scrollController,
                              child: ReorderableListView.builder(
                                scrollController: _scrollController,
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                buildDefaultDragHandles: false,
                                physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                                padding: const EdgeInsets.fromLTRB(
                                  16.0,
                                  8.0,
                                  16.0,
                                  180.0,
                                ),
                                itemCount: hymns.length,
                                onReorder: (oldIndex, newIndex) {
                                  ref
                                      .read(favoritesProvider.notifier)
                                      .reorder(oldIndex, newIndex);
                                },
                                itemBuilder: buildHymnItem,
                              ),
                            );
                          }

                          return Scrollbar(
                            interactive: true,
                            controller: _scrollController,
                            child: ListView.builder(
                              controller: _scrollController,
                              cacheExtent: 800.0,
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                              padding: const EdgeInsets.fromLTRB(
                                16.0,
                                8.0,
                                16.0,
                                180.0,
                              ),
                              itemCount: hymns.length,
                              itemBuilder: buildHymnItem,
                            ),
                          );
                        },
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (err, stack) =>
                            Center(child: Text('Error: $err')),
                      ),
                    ),
                  ],
              ),
            ),
        ],
      ),
      floatingActionButton: widget.isFavoritesTab
          ? null
          : ((kIsWeb && !adminMode)
              ? null
              : Padding(
                  padding: const EdgeInsets.only(bottom: 140.0),
                  child: FloatingActionButton(
                    tooltip: adminMode ? 'Publicar Canto' : 'Añadir Canto',
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => AddHymnScreen(
                          initialCollection: activeCollection,
                        ),
                      ),
                    ),
                    child: const Icon(Icons.add),
                  ),
                )),
      ),
    );
  }

  Widget _buildQuickFilterChip(
    WidgetRef ref,
    String name,
    String activeCategory, {
    bool isTodosClearAll = false,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onlyAudio = ref.watch(onlyAudioFilterProvider);
    final onlyScores = ref.watch(onlyScoresFilterProvider);
    final onlyChords = ref.watch(onlyChordsFilterProvider);
    final adminMode = ref.watch(adminModeProvider);
    final adminReviewFilter = ref.watch(adminReviewFilterProvider);
    final hasAnyQuickFilter =
        onlyAudio ||
        onlyScores ||
        onlyChords ||
        (!widget.isFavoritesTab && adminMode && adminReviewFilter != 'all');

    final isSelected = name == 'Todos'
        ? (activeCategory == 'Todos' && !hasAnyQuickFilter)
        : activeCategory == name;
    return Padding(
      padding: const EdgeInsets.only(right: 8.0),
      child: ChoiceChip(
        label: Text(name),
        labelStyle: GoogleFonts.outfit(
          fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
          fontSize: 13,
          color: isSelected
              ? Colors.white
              : (isDark ? Colors.white70 : Colors.black87),
        ),
        selected: isSelected,
        selectedColor: theme.colorScheme.primary,
        backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
        side: BorderSide(
          color: isSelected
              ? theme.colorScheme.primary
              : (isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
          width: isSelected ? 1.2 : 1.0,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        onSelected: (selected) {
          if (name == 'Todos' && isTodosClearAll) {
            ref.read(activeCategoryProvider.notifier).setCategory('Todos');
            ref.read(onlyAudioFilterProvider.notifier).setOnlyAudio(false);
            ref.read(onlyScoresFilterProvider.notifier).setOnlyScores(false);
            ref.read(onlyChordsFilterProvider.notifier).setOnlyChords(false);
            if (!widget.isFavoritesTab) {
              ref.read(adminReviewFilterProvider.notifier).setFilter('all');
            }
          } else if (selected) {
            ref.read(activeCategoryProvider.notifier).setCategory(name);
          } else {
            ref.read(activeCategoryProvider.notifier).setCategory('Todos');
          }
          _resetScrollToTop();
        },
      ),
    );
  }

  Widget _buildHorizontalFilterChips(
    WidgetRef ref,
    String activeCollection,
    String activeCategory, {
    bool fromAdmin = false,
  }) {
    final onlyAudio = ref.watch(onlyAudioFilterProvider);
    final onlyScores = ref.watch(onlyScoresFilterProvider);
    final onlyChords = ref.watch(onlyChordsFilterProvider);
    final adminReviewFilter = ref.watch(adminReviewFilterProvider);
    final adminMode = ref.watch(adminModeProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final List<String> chips;
    if (widget.isFavoritesTab) {
      chips = ['Todos'];
    } else if (activeCollection == 'especiales') {
      chips = ['Todos', 'Coro Nacional', 'Coros Unidos'];
    } else if (activeCollection == 'coros') {
      chips = [
        'Todos',
        'DO',
        'RE',
        'MI',
        'FA',
        'SOL',
        'LA',
        'SI',
        'Menores',
      ];
    } else if (activeCollection == 'iump') {
      chips = [
        'Todos',
        'Predicación',
        'Adoración',
        'Consagración',
        'Santa Cena',
        'Coritos',
        'Fúnebre',
        'Navidad',
      ];
    } else {
      chips = ['Todos'];
    }

    final mediaChips = <Widget>[
      // Filtro rápido: Con Audio
      Padding(
        padding: const EdgeInsets.only(right: 8.0),
        child: FilterChip(
          avatar: Icon(
            Icons.headphones_rounded,
            size: 16,
            color: onlyAudio ? Colors.white : Colors.amber,
          ),
          label: const Text('Con Audio'),
          labelStyle: GoogleFonts.outfit(
            fontWeight: onlyAudio ? FontWeight.bold : FontWeight.w600,
            fontSize: 13,
            color: onlyAudio
                ? Colors.white
                : (isDark ? Colors.amber[200] : Colors.amber[900]),
          ),
          selected: onlyAudio,
          selectedColor: Colors.amber[700],
          backgroundColor: isDark
              ? Colors.amber.withValues(alpha: 0.12)
              : Colors.amber.withValues(alpha: 0.08),
          side: BorderSide(
            color: onlyAudio
                ? Colors.amber[700]!
                : Colors.amber.withValues(alpha: 0.35),
            width: 1.1,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          onSelected: (val) {
            ref.read(onlyAudioFilterProvider.notifier).setOnlyAudio(val);
            _resetScrollToTop();
          },
        ),
      ),
      // Filtro rápido: Con Partitura
      Padding(
        padding: const EdgeInsets.only(right: 8.0),
        child: FilterChip(
          avatar: Icon(
            Icons.menu_book_rounded,
            size: 16,
            color: onlyScores ? Colors.white : const Color(0xFF8B5CF6),
          ),
          label: const Text('Con Partitura'),
          labelStyle: GoogleFonts.outfit(
            fontWeight: onlyScores ? FontWeight.bold : FontWeight.w600,
            fontSize: 13,
            color: onlyScores
                ? Colors.white
                : (isDark ? const Color(0xFFA78BFA) : const Color(0xFF6D28D9)),
          ),
          selected: onlyScores,
          selectedColor: const Color(0xFF7C3AED),
          backgroundColor: isDark
              ? const Color(0xFF8B5CF6).withValues(alpha: 0.12)
              : const Color(0xFF8B5CF6).withValues(alpha: 0.08),
          side: BorderSide(
            color: onlyScores
                ? const Color(0xFF7C3AED)
                : const Color(0xFF8B5CF6).withValues(alpha: 0.35),
            width: 1.1,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          onSelected: (val) {
            ref.read(onlyScoresFilterProvider.notifier).setOnlyScores(val);
            _resetScrollToTop();
          },
        ),
      ),
      // Filtro rápido: Con Acordes
      Padding(
        padding: const EdgeInsets.only(right: 8.0),
        child: FilterChip(
          avatar: Icon(
            Icons.music_note_rounded,
            size: 16,
            color: onlyChords ? Colors.white : const Color(0xFF10B981),
          ),
          label: const Text('Con Acordes'),
          labelStyle: GoogleFonts.outfit(
            fontWeight: onlyChords ? FontWeight.bold : FontWeight.w600,
            fontSize: 13,
            color: onlyChords
                ? Colors.white
                : (isDark ? const Color(0xFF34D399) : const Color(0xFF047857)),
          ),
          selected: onlyChords,
          selectedColor: const Color(0xFF059669),
          backgroundColor: isDark
              ? const Color(0xFF10B981).withValues(alpha: 0.12)
              : const Color(0xFF10B981).withValues(alpha: 0.08),
          side: BorderSide(
            color: onlyChords
                ? const Color(0xFF059669)
                : const Color(0xFF10B981).withValues(alpha: 0.35),
            width: 1.1,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          onSelected: (val) {
            ref.read(onlyChordsFilterProvider.notifier).setOnlyChords(val);
            _resetScrollToTop();
          },
        ),
      ),
    ];

    final adminAuditChips = (adminMode && !widget.isFavoritesTab)
        ? <Widget>[
            // Filtro: Pendientes de Revisión
            Padding(
              padding: const EdgeInsets.only(right: 8.0),
              child: FilterChip(
                avatar: Icon(
                  Icons.pending_actions_rounded,
                  size: 16,
                  color: adminReviewFilter == 'pending' ? Colors.white : Colors.amber.shade700,
                ),
                label: const Text('Pendientes'),
                labelStyle: GoogleFonts.outfit(
                  fontWeight: adminReviewFilter == 'pending' ? FontWeight.bold : FontWeight.w600,
                  fontSize: 13,
                  color: adminReviewFilter == 'pending'
                      ? Colors.white
                      : (isDark ? Colors.amber[200] : Colors.amber[900]),
                ),
                selected: adminReviewFilter == 'pending',
                selectedColor: Colors.amber[700],
                backgroundColor: isDark
                    ? Colors.amber.withValues(alpha: 0.12)
                    : Colors.amber.withValues(alpha: 0.08),
                side: BorderSide(
                  color: adminReviewFilter == 'pending'
                      ? Colors.amber[700]!
                      : Colors.amber.withValues(alpha: 0.35),
                  width: 1.1,
                ),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                onSelected: (val) {
                  ref.read(adminReviewFilterProvider.notifier).setFilter(val ? 'pending' : 'all');
                  _resetScrollToTop();
                },
              ),
            ),
            // Filtro: Revisados y Listos
            Padding(
              padding: const EdgeInsets.only(right: 8.0),
              child: FilterChip(
                avatar: Icon(
                  Icons.verified_rounded,
                  size: 16,
                  color: adminReviewFilter == 'reviewed' ? Colors.white : const Color(0xFF10B981),
                ),
                label: const Text('Revisados'),
                labelStyle: GoogleFonts.outfit(
                  fontWeight: adminReviewFilter == 'reviewed' ? FontWeight.bold : FontWeight.w600,
                  fontSize: 13,
                  color: adminReviewFilter == 'reviewed'
                      ? Colors.white
                      : (isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857)),
                ),
                selected: adminReviewFilter == 'reviewed',
                selectedColor: const Color(0xFF059669),
                backgroundColor: isDark
                    ? const Color(0xFF10B981).withValues(alpha: 0.12)
                    : const Color(0xFF10B981).withValues(alpha: 0.08),
                side: BorderSide(
                  color: adminReviewFilter == 'reviewed'
                      ? const Color(0xFF059669)
                      : const Color(0xFF10B981).withValues(alpha: 0.35),
                  width: 1.1,
                ),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                onSelected: (val) {
                  ref.read(adminReviewFilterProvider.notifier).setFilter(val ? 'reviewed' : 'all');
                  _resetScrollToTop();
                },
              ),
            ),
            // Filtro: Revisados por David
            Padding(
              padding: const EdgeInsets.only(right: 8.0),
              child: FilterChip(
                avatar: Icon(
                  Icons.person_rounded,
                  size: 16,
                  color: adminReviewFilter == 'david' ? Colors.white : const Color(0xFF2563EB),
                ),
                label: const Text('Por David'),
                labelStyle: GoogleFonts.outfit(
                  fontWeight: adminReviewFilter == 'david' ? FontWeight.bold : FontWeight.w600,
                  fontSize: 13,
                  color: adminReviewFilter == 'david'
                      ? Colors.white
                      : (isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8)),
                ),
                selected: adminReviewFilter == 'david',
                selectedColor: const Color(0xFF2563EB),
                backgroundColor: isDark
                    ? const Color(0xFF2563EB).withValues(alpha: 0.12)
                    : const Color(0xFF2563EB).withValues(alpha: 0.08),
                side: BorderSide(
                  color: adminReviewFilter == 'david'
                      ? const Color(0xFF2563EB)
                      : const Color(0xFF2563EB).withValues(alpha: 0.35),
                  width: 1.1,
                ),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                onSelected: (val) {
                  ref.read(adminReviewFilterProvider.notifier).setFilter(val ? 'david' : 'all');
                  _resetScrollToTop();
                },
              ),
            ),
            // Filtro: Revisados por María Paz
            Padding(
              padding: const EdgeInsets.only(right: 8.0),
              child: FilterChip(
                avatar: Icon(
                  Icons.verified_user_rounded,
                  size: 16,
                  color: adminReviewFilter == 'mariapaz' ? Colors.white : const Color(0xFF9333EA),
                ),
                label: const Text('Por María Paz'),
                labelStyle: GoogleFonts.outfit(
                  fontWeight: adminReviewFilter == 'mariapaz' ? FontWeight.bold : FontWeight.w600,
                  fontSize: 13,
                  color: adminReviewFilter == 'mariapaz'
                      ? Colors.white
                      : (isDark ? const Color(0xFFD8B4FE) : const Color(0xFF7E22CE)),
                ),
                selected: adminReviewFilter == 'mariapaz',
                selectedColor: const Color(0xFF9333EA),
                backgroundColor: isDark
                    ? const Color(0xFF9333EA).withValues(alpha: 0.12)
                    : const Color(0xFF9333EA).withValues(alpha: 0.08),
                side: BorderSide(
                  color: adminReviewFilter == 'mariapaz'
                      ? const Color(0xFF9333EA)
                      : const Color(0xFF9333EA).withValues(alpha: 0.35),
                  width: 1.1,
                ),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                onSelected: (val) {
                  ref.read(adminReviewFilterProvider.notifier).setFilter(val ? 'mariapaz' : 'all');
                  _resetScrollToTop();
                },
              ),
            ),
          ]
        : const <Widget>[];

    final prioritizeAuditChips =
        adminAuditChips.isNotEmpty && (fromAdmin || adminReviewFilter != 'all');

    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0),
      child: SizedBox(
        height: 40,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          physics: const BouncingScrollPhysics(),
          children: [
            _buildQuickFilterChip(
              ref,
              chips.first,
              activeCategory,
              isTodosClearAll: true,
            ),
            if (prioritizeAuditChips) ...adminAuditChips,
            ...chips.skip(1).map((c) => _buildQuickFilterChip(ref, c, activeCategory)),
            ...mediaChips,
            if (!prioritizeAuditChips) ...adminAuditChips,
          ],
        ),
      ),
    );
  }

  void _showFilterBottomSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final activeCollection = ref.watch(activeCollectionProvider);
            final activeCategory = ref.watch(activeCategoryProvider);
            final selectedTone = ref.watch(selectedToneFilterProvider);
            final onlyChords = ref.watch(onlyChordsFilterProvider);
            final onlyAudio = ref.watch(onlyAudioFilterProvider);
            final onlyScores = ref.watch(onlyScoresFilterProvider);
            final adminMode = ref.watch(adminModeProvider);
            final adminReviewFilter = ref.watch(adminReviewFilterProvider);

            final List<Map<String, dynamic>> categories;
            if (activeCollection == 'especiales') {
              categories = [
                {
                  'name': 'Todos',
                  'icon': Icons.grid_view_rounded,
                  'color': Colors.indigo,
                },
                {
                  'name': 'Coro Nacional',
                  'icon': Icons.groups_rounded,
                  'color': Colors.purple,
                },
                {
                  'name': 'Coros Unidos',
                  'icon': Icons.diversity_3_rounded,
                  'color': Colors.teal,
                },
              ];
            } else if (activeCollection == 'coros') {
              categories = [
                {
                  'name': 'Todos',
                  'icon': Icons.grid_view_rounded,
                  'color': Colors.indigo,
                },
                {
                  'name': 'Con Acordes',
                  'icon': Icons.music_note_rounded,
                  'color': Colors.amber,
                },
                {
                  'name': 'DO',
                  'icon': Icons.library_music_rounded,
                  'color': Colors.blue,
                },
                {
                  'name': 'RE',
                  'icon': Icons.library_music_rounded,
                  'color': Colors.cyan,
                },
                {
                  'name': 'MI',
                  'icon': Icons.library_music_rounded,
                  'color': Colors.teal,
                },
                {
                  'name': 'FA',
                  'icon': Icons.library_music_rounded,
                  'color': Colors.green,
                },
                {
                  'name': 'SOL',
                  'icon': Icons.library_music_rounded,
                  'color': Colors.orange,
                },
                {
                  'name': 'LA',
                  'icon': Icons.library_music_rounded,
                  'color': Colors.deepOrange,
                },
                {
                  'name': 'SI',
                  'icon': Icons.library_music_rounded,
                  'color': Colors.purple,
                },
                {
                  'name': 'Menores',
                  'icon': Icons.music_off_rounded,
                  'color': Colors.pink,
                },
              ];
            } else {
              categories = [
                {
                  'name': 'Todos',
                  'icon': Icons.grid_view_rounded,
                  'color': Colors.indigo,
                },
                {
                  'name': 'Predicación',
                  'icon': Icons.auto_stories_rounded,
                  'color': Colors.blue,
                },
                {
                  'name': 'Fúnebre',
                  'icon': Icons.brightness_4_rounded,
                  'color': Colors.grey,
                },
                {
                  'name': 'Santa Cena',
                  'icon': Icons.local_cafe_rounded,
                  'color': Colors.red,
                },
                {
                  'name': 'Consagración',
                  'icon': Icons.volunteer_activism_rounded,
                  'color': Colors.teal,
                },
                {
                  'name': 'Adoración',
                  'icon': Icons.favorite_rounded,
                  'color': Colors.pink,
                },
                {
                  'name': 'Navidad',
                  'icon': Icons.star_rounded,
                  'color': Colors.amber,
                },
                {
                  'name': 'Coritos',
                  'icon': Icons.music_note_rounded,
                  'color': Colors.orange,
                },
              ];
            }

            final theme = Theme.of(context);
            final isDark = theme.brightness == Brightness.dark;
            final tonesList = [
              'Todos',
              'MIm',
              'LAm',
              'DO',
              'SOL',
              'RE',
              'LA',
              'MI',
              'REm',
              'SIm',
              'SOLm',
              'FA',
            ];
            final bottomInset = MediaQuery.of(context).viewInsets.bottom;
            final bottomPadding = MediaQuery.of(context).padding.bottom;

            return SafeArea(
              child: Container(
                padding: EdgeInsets.fromLTRB(
                  24,
                  16,
                  24,
                  24 + bottomInset + bottomPadding,
                ),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF0F172A) : Colors.white,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(28),
                    topRight: Radius.circular(28),
                  ),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 46,
                          height: 4.5,
                          decoration: BoxDecoration(
                            color: isDark ? Colors.white24 : Colors.black12,
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Filtros Avanzados',
                            style: GoogleFonts.outfit(
                              fontSize: 21,
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                          if (activeCategory != 'Todos' ||
                              selectedTone != 'Todos' ||
                              onlyChords ||
                              onlyAudio ||
                              onlyScores ||
                              (!widget.isFavoritesTab &&
                                  adminMode &&
                                  adminReviewFilter != 'all'))
                            TextButton.icon(
                              icon: const Icon(Icons.refresh_rounded, size: 16),
                              label: const Text(
                                'Restablecer',
                                style: TextStyle(fontSize: 12),
                              ),
                              onPressed: () {
                                ref
                                    .read(activeCategoryProvider.notifier)
                                    .setCategory('Todos');
                                ref
                                    .read(selectedToneFilterProvider.notifier)
                                    .setTone('Todos');
                                ref
                                    .read(onlyChordsFilterProvider.notifier)
                                    .setOnlyChords(false);
                                ref
                                    .read(onlyAudioFilterProvider.notifier)
                                    .setOnlyAudio(false);
                                ref
                                    .read(onlyScoresFilterProvider.notifier)
                                    .setOnlyScores(false);
                                if (!widget.isFavoritesTab) {
                                  ref
                                      .read(adminReviewFilterProvider.notifier)
                                      .setFilter('all');
                                }
                                setModalState(() {});
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Notación Musical (Clave Latina vs Clave Americana)
                      Text(
                        'Notación de Tonalidad y Acordes',
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              label: Center(
                                child: Text(
                                  'Clave Latina (DO, RE)',
                                  style: GoogleFonts.outfit(
                                    fontWeight:
                                        ref.watch(notationProvider) == 'spanish'
                                        ? FontWeight.bold
                                        : FontWeight.w500,
                                    fontSize: 12,
                                    color:
                                        ref.watch(notationProvider) == 'spanish'
                                        ? theme.colorScheme.onPrimary
                                        : theme.colorScheme.onSurface,
                                  ),
                                ),
                              ),
                              selected:
                                  ref.watch(notationProvider) == 'spanish',
                              selectedColor: theme.colorScheme.primary,
                              onSelected: (val) {
                                if (val) {
                                  ref
                                      .read(notationProvider.notifier)
                                      .setNotation('spanish');
                                  setModalState(() {});
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ChoiceChip(
                              label: Center(
                                child: Text(
                                  'Clave Americana (C, D)',
                                  style: GoogleFonts.outfit(
                                    fontWeight:
                                        ref.watch(notationProvider) ==
                                            'american'
                                        ? FontWeight.bold
                                        : FontWeight.w500,
                                    fontSize: 12,
                                    color:
                                        ref.watch(notationProvider) ==
                                            'american'
                                        ? theme.colorScheme.onPrimary
                                        : theme.colorScheme.onSurface,
                                  ),
                                ),
                              ),
                              selected:
                                  ref.watch(notationProvider) == 'american',
                              selectedColor: theme.colorScheme.primary,
                              onSelected: (val) {
                                if (val) {
                                  ref
                                      .read(notationProvider.notifier)
                                      .setNotation('american');
                                  setModalState(() {});
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 24),

                      // Switch de Acordes
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          'Solo cantos con acordes 🎸',
                          style: GoogleFonts.outfit(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          'Mostrar únicamente cantos con cifrado armónico',
                          style: GoogleFonts.nunito(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
                        ),
                        value: onlyChords,
                        onChanged: (val) {
                          ref
                              .read(onlyChordsFilterProvider.notifier)
                              .setOnlyChords(val);
                          setModalState(() {});
                        },
                      ),
                      const Divider(height: 12),

                      // Switch de Audio
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          'Solo cantos con audio grabado 🎵',
                          style: GoogleFonts.outfit(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          'Mostrar cantos que cuentan con pista o audio de práctica',
                          style: GoogleFonts.nunito(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
                        ),
                        value: onlyAudio,
                        onChanged: (val) {
                          ref
                              .read(onlyAudioFilterProvider.notifier)
                              .setOnlyAudio(val);
                          setModalState(() {});
                        },
                      ),
                      const Divider(height: 12),

                      // Switch de Partituras
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          'Solo cantos con partituras o guías 📄',
                          style: GoogleFonts.outfit(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          'Mostrar cantos con documentos o partituras adjuntas',
                          style: GoogleFonts.nunito(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
                        ),
                        value: onlyScores,
                        onChanged: (val) {
                          ref
                              .read(onlyScoresFilterProvider.notifier)
                              .setOnlyScores(val);
                          setModalState(() {});
                        },
                      ),
                      const Divider(height: 20),

                      // Filtro por Tono Musical
                      Text(
                        'Tono Musical',
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: tonesList.map((tone) {
                          final isToneSelected = selectedTone == tone;
                          return ChoiceChip(
                            label: Text(tone),
                            labelStyle: GoogleFonts.outfit(
                              fontWeight: isToneSelected
                                  ? FontWeight.bold
                                  : FontWeight.w500,
                              fontSize: 12,
                              color: isToneSelected
                                  ? theme.colorScheme.onPrimary
                                  : theme.colorScheme.onSurface,
                            ),
                            selected: isToneSelected,
                            selectedColor: theme.colorScheme.primary,
                            onSelected: (val) {
                              ref
                                  .read(selectedToneFilterProvider.notifier)
                                  .setTone(val ? tone : 'Todos');
                              setModalState(() {});
                            },
                          );
                        }).toList(),
                      ),
                      const Divider(height: 24),

                      // Categoría
                      Text(
                        activeCollection == 'especiales'
                            ? 'Categoría (Alabanzas Especiales)'
                            : (activeCollection == 'coros'
                                  ? 'Filtro por Tono o Modo (Coros)'
                                  : 'Categoría (Himnario IUMP)'),
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              childAspectRatio: 2.8,
                              crossAxisSpacing: 10,
                              mainAxisSpacing: 10,
                            ),
                        itemCount: categories.length,
                        itemBuilder: (context, index) {
                          final cat = categories[index];
                          final catName = cat['name'] as String;
                          final catIcon = cat['icon'] as IconData;
                          final catColor = cat['color'] as Color;
                          final isSelected = activeCategory == catName;

                          return GestureDetector(
                            onTap: () {
                              ref
                                  .read(activeCategoryProvider.notifier)
                                  .setCategory(catName);
                              setModalState(() {});
                            },
                            child: Container(
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? catColor.withValues(alpha: 0.12)
                                    : (isDark
                                          ? Colors.white.withValues(alpha: 0.03)
                                          : Colors.black.withValues(
                                              alpha: 0.02,
                                            )),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isSelected
                                      ? catColor.withValues(alpha: 0.3)
                                      : Colors.transparent,
                                  width: 1.2,
                                ),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    catIcon,
                                    color: isSelected
                                        ? catColor
                                        : (isDark
                                              ? Colors.white54
                                              : Colors.black45),
                                    size: 18,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      catName,
                                      style: GoogleFonts.nunito(
                                        fontWeight: isSelected
                                            ? FontWeight.bold
                                            : FontWeight.w600,
                                        color: isSelected
                                            ? (isDark ? Colors.white : catColor)
                                            : theme.colorScheme.onSurface,
                                        fontSize: 13.5,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          onPressed: () => Navigator.pop(context),
                          child: Text(
                            'Aplicar Filtros',
                            style: GoogleFonts.outfit(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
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

  List<DropdownMenuItem<String>> _getCategoryDropdownItemsForList(
    String collection,
  ) {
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
        {'id': 'Menores', 'name': 'Ritmo / Modo Menor'},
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

  void _showCreateHymnDialog(
    BuildContext context,
    WidgetRef ref,
    String collection,
  ) {
    final hymns = ref.read(hymnsProvider(collection)).value ?? [];

    int nextId = 1;
    if (hymns.isNotEmpty) {
      nextId = hymns.map((h) => h.id).reduce((a, b) => a > b ? a : b) + 1;
    }

    final idController = TextEditingController(text: nextId.toString());
    final titleController = TextEditingController();
    final toneNoteController = TextEditingController();
    final beatsController = TextEditingController();
    final timeSignatureController = TextEditingController();
    final lyricsController = TextEditingController();
    String selectedMode = 'Mayor';
    String selectedCategory = '';
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              title: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      collection == 'iump'
                          ? 'Nuevo Himno IUMP'
                          : (collection == 'especiales'
                                ? 'Nueva Alabanza Especial'
                                : 'Nuevo Coro'),
                      style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Buscar Letra en Internet',
                        icon: const Icon(
                          Icons.travel_explore_rounded,
                          color: Colors.teal,
                        ),
                        onPressed: () {
                          Navigator.pop(context);
                          showDialog(
                            context: context,
                            builder: (context) => OnlineSearchDialog(
                              initialQuery: titleController.text,
                            ),
                          );
                        },
                      ),
                      IconButton(
                        tooltip: 'Escanear Letra con IA',
                        icon: const Icon(
                          Icons.document_scanner_rounded,
                          color: Colors.blue,
                        ),
                        onPressed: () async {
                          final dummyToneController = TextEditingController();
                          await _handleImageOcr(
                            context,
                            titleController,
                            dummyToneController,
                            lyricsController,
                          );
                          if (dummyToneController.text.isNotEmpty) {
                            final parsed = Hymn.parseToneComponents(
                              dummyToneController.text.trim(),
                            );
                            toneNoteController.text = parsed['toneNote'] ?? '';
                            beatsController.text = parsed['beats'] ?? '';
                            timeSignatureController.text =
                                parsed['timeSignature'] ?? '';
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ),
              content: Form(
                key: formKey,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (collection == 'iump') ...[
                        TextFormField(
                          controller: idController,
                          decoration: const InputDecoration(
                            labelText: 'Número del Himno',
                          ),
                          keyboardType: TextInputType.number,
                          validator: (value) {
                            if (value == null || value.isEmpty)
                              return 'Requerido';
                            if (int.tryParse(value) == null)
                              return 'Debe ser un número';
                            final parsed = int.parse(value);
                            if (hymns.any((h) => h.id == parsed))
                              return 'Este número de himno ya existe';
                            return null;
                          },
                        ),
                        const SizedBox(height: 10),
                      ],
                      TextFormField(
                        controller: titleController,
                        decoration: const InputDecoration(labelText: 'Título'),
                        textCapitalization: TextCapitalization.characters,
                        inputFormatters: [UpperCaseTextFormatter()],
                        validator: (value) {
                          if (value == null || value.isEmpty)
                            return 'Requerido';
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
                                DropdownMenuItem(
                                  value: 'Mayor',
                                  child: Text('Mayor (M)'),
                                ),
                                DropdownMenuItem(
                                  value: 'Menor',
                                  child: Text('Menor (m)'),
                                ),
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
                      DropdownButtonFormField<String>(
                        value: selectedCategory,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Categoría',
                          isDense: true,
                        ),
                        items: _getCategoryDropdownItemsForList(collection),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              selectedCategory = val;
                            });
                          }
                        },
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: lyricsController,
                        decoration: const InputDecoration(
                          labelText: 'Letra',
                          alignLabelWithHint: true,
                          border: OutlineInputBorder(),
                        ),
                        maxLines: 8,
                        validator: (value) {
                          if (value == null || value.isEmpty)
                            return 'Requerido';
                          return null;
                        },
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text('Cancelar', style: GoogleFonts.nunito()),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () async {
                    if (formKey.currentState!.validate()) {
                      final id = collection == 'iump'
                          ? int.parse(idController.text)
                          : nextId;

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

                      final messenger = ScaffoldMessenger.of(context);
                      Navigator.pop(context);

                      ref
                          .read(hymnsProvider(collection).notifier)
                          .saveHymn(
                            id: id,
                            title: titleController.text.trim(),
                            toneNote: finalToneNote,
                            beats: beatsController.text.trim(),
                            timeSignature: timeSignatureController.text.trim(),
                            lyrics: lyricsController.text.trim(),
                            isNew: true,
                            category: selectedCategory,
                          );

                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            'Himno creado con éxito',
                            style: GoogleFonts.nunito(),
                          ),
                          behavior: SnackBarBehavior.floating,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      );
                    }
                  },
                  child: Text(
                    'Crear',
                    style: GoogleFonts.nunito(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _handleImageOcr(
    BuildContext context,
    TextEditingController titleCtrl,
    TextEditingController toneCtrl,
    TextEditingController lyricsCtrl,
  ) async {
    // 1. Obtener la API key de Gemini
    final prefs = await SharedPreferences.getInstance();
    String apiKey = prefs.getString('gemini_api_key') ?? '';
    if (apiKey.isEmpty) {
      if (!context.mounted) return;
      final enteredKey = await _showGeminiKeyInputDialog(context);
      if (enteredKey == null || enteredKey.trim().isEmpty) return;
      apiKey = enteredKey.trim();
      await prefs.setString('gemini_api_key', apiKey);
    }

    // 2. Mostrar selector de cámara o galería
    if (!context.mounted) return;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      useRootNavigator: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded),
              title: const Text('Tomar Foto con Cámara'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded),
              title: const Text('Elegir de la Galería'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );

    if (source == null) return;

    // 3. Seleccionar la imagen
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(
      source: source,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 85,
    );

    if (pickedFile == null) return;

    // 4. Mostrar cargando con animación
    if (!context.mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 20),
            Expanded(
              child: Text(
                'Analizando texto con Gemini...',
                style: GoogleFonts.nunito(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );

    // 5. Convertir imagen a base64
    try {
      final bytes = await pickedFile.readAsBytes();
      final base64Image = base64Encode(bytes);

      // 6. Preparar llamada a Gemini
      final requestBody = jsonEncode({
        'contents': [
          {
            'parts': [
              {
                'text':
                    'Analiza esta imagen y extrae el texto del canto, himno o alabanza cristiana. '
                    'Identifica el título oficial del canto (si no está, infiérelo de la letra), '
                    'los acordes iniciales / tono (ej: RE / 2 TIEMPOS, SOLm / 3 TIEMPOS) si vienen escritos en alguna parte (si no vienen, deja el tono vacío), '
                    'y la letra completa del canto organizada de forma prolija en estrofas y coros claros, '
                    'eliminando cualquier acorde escrito entre medio de la letra (queremos solo el texto limpio de la letra). \n'
                    'Retorna el resultado estrictamente en este formato JSON, sin bloques de código markdown, sin explicaciones ni textos decorativos, solo el JSON:\n'
                    '{\n'
                    '  "title": "Título del canto",\n'
                    '  "tone": "Acorde / N tiempos (dejar vacío si no hay indicación)",\n'
                    '  "lyrics": "Letra completa limpia"\n'
                    '}',
              },
              {
                'inlineData': {'mimeType': 'image/jpeg', 'data': base64Image},
              },
            ],
          },
        ],
      });

      // Intentar llamar a los modelos en v1 o v1beta
      http.Response? response;
      final modelsToTry = [
        'gemini-3.1-flash-lite',
        'gemini-3.5-flash-lite',
        'gemini-flash-latest',
        'gemini-flash-lite-latest',
        'gemini-3.6-flash',
      ];

      for (final model in modelsToTry) {
        try {
          final url = Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent',
          );
          final res = await http
              .post(
                url,
                headers: {
                  'Content-Type': 'application/json',
                  'x-goog-api-key': apiKey,
                },
                body: requestBody,
              )
              .timeout(const Duration(seconds: 15));

          if (res.statusCode == 200) {
            response = res;
            break;
          }
        } catch (_) {}

        if (response == null) {
          try {
            final url = Uri.parse(
              'https://generativelanguage.googleapis.com/v1/models/$model:generateContent',
            );
            final res = await http
                .post(
                  url,
                  headers: {
                    'Content-Type': 'application/json',
                    'x-goog-api-key': apiKey,
                  },
                  body: requestBody,
                )
                .timeout(const Duration(seconds: 15));

            if (res.statusCode == 200) {
              response = res;
              break;
            }
          } catch (_) {}
        }
      }

      // Cerrar diálogo de cargando
      if (context.mounted) {
        Navigator.pop(context); // Cierra cargando
      }

      if (response != null && response.statusCode == 200) {
        final respData = jsonDecode(response.body);
        String rawText =
            respData['candidates'][0]['content']['parts'][0]['text'] as String;

        rawText = rawText.trim();
        if (rawText.startsWith('```json')) {
          rawText = rawText.substring(7);
        } else if (rawText.startsWith('```')) {
          rawText = rawText.substring(3);
        }
        if (rawText.endsWith('```')) {
          rawText = rawText.substring(0, rawText.length - 3);
        }
        rawText = rawText.trim();

        final parsed = jsonDecode(rawText);
        if (parsed is Map) {
          final titleVal = parsed['title']?.toString() ?? '';
          final toneVal = parsed['tone']?.toString() ?? '';
          final lyricsVal = parsed['lyrics']?.toString() ?? '';

          if (titleVal.isNotEmpty) titleCtrl.text = titleVal.toUpperCase();
          if (toneVal.isNotEmpty) toneCtrl.text = toneVal.toUpperCase();
          if (lyricsVal.isNotEmpty) lyricsCtrl.text = lyricsVal;

          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('¡Texto y estructura cargados con éxito!'),
                backgroundColor: Colors.green,
              ),
            );
          }
        }
      } else {
        throw Exception(response?.body ?? 'Error al llamar a Gemini');
      }
    } catch (e) {
      if (context.mounted) {
        // Asegurarnos de que cerramos el diálogo cargando si todavía está abierto
        if (Navigator.canPop(context)) {
          Navigator.pop(context);
        }
        showDialog(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Error en el escaneo'),
            content: Text(
              'Los servidores de IA están temporalmente ocupados o hubo un error de conexión.\n\nPor favor, intenta nuevamente en un momento.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    }
  }

  Future<String?> _showGeminiKeyInputDialog(BuildContext context) async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Text(
            'Ingresar API Key de Gemini',
            style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Para escanear letras de cantos necesitas una API Key de Gemini. Es totalmente gratuita y la puedes obtener en la web de Google AI Studio.',
                style: GoogleFonts.nunito(fontSize: 14),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                decoration: InputDecoration(
                  labelText: 'API Key de Gemini',
                  hintText: 'AIzaSy...',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('Guardar y Escanear'),
            ),
          ],
        );
      },
    );
  }

  void _showOnlineSearchDialog(
    BuildContext context,
    WidgetRef ref,
    String initialQuery,
  ) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => OnlineSearchDialog(initialQuery: initialQuery),
    );
  }
}

class OnlineSearchDialog extends ConsumerStatefulWidget {
  final String initialQuery;
  final bool returnResults;
  const OnlineSearchDialog({
    super.key,
    required this.initialQuery,
    this.returnResults = false,
  });

  @override
  ConsumerState<OnlineSearchDialog> createState() => _OnlineSearchDialogState();
}

class _OnlineSearchDialogState extends ConsumerState<OnlineSearchDialog> {
  late String query;
  String geminiKey = '';
  bool isLoadingKey = true;
  bool isSearching = false;
  String errorMessage = '';
  String rawErrorDetails = '';
  String foundTitle = '';
  String foundLyrics = '';
  String selectedCollection = 'especiales'; // 'iump', 'especiales' o 'coros'
  bool hasSearched = false;

  final titleController = TextEditingController();
  final toneController = TextEditingController();
  final lyricsController = TextEditingController();
  final keyController = TextEditingController();
  final idController = TextEditingController();
  final searchTitleController = TextEditingController();
  final searchAuthorController = TextEditingController();

  @override
  void initState() {
    super.initState();
    query = widget.initialQuery;
    _loadApiKey();
  }

  @override
  void dispose() {
    titleController.dispose();
    toneController.dispose();
    lyricsController.dispose();
    keyController.dispose();
    idController.dispose();
    searchTitleController.dispose();
    searchAuthorController.dispose();
    super.dispose();
  }

  Future<void> _loadApiKey() async {
    final key = await GeminiAiService.getApiKey();
    if (mounted) {
      setState(() {
        geminiKey = key;
        keyController.text = geminiKey;
        isLoadingKey = false;
        searchTitleController.text = query;
      });
    }
  }

  Future<void> _performSearch() async {
    setState(() {
      isSearching = true;
      errorMessage = '';
      hasSearched = false;
    });

    // 1. Intentar primero a través de Cloud Function (usa la clave oficial del servidor)
    try {
      final callable = FirebaseFunctions.instance.httpsCallable('searchOnlineHymnWithAi');
      final cfRes = await callable.call({
        'query': '${searchTitleController.text} ${searchAuthorController.text}'.trim(),
        if (geminiKey.trim().isNotEmpty) 'apiKey': geminiKey.trim(),
      }).timeout(const Duration(seconds: 25));

      final cfData = cfRes.data;
      if (cfData is Map && cfData['success'] == true) {
        final foundTitle = cfData['title']?.toString().trim() ?? '';
        final foundLyrics = cfData['lyrics']?.toString().trim() ?? '';
        if (foundTitle.isNotEmpty && foundLyrics.isNotEmpty) {
          if (mounted) {
            setState(() {
              titleController.text = foundTitle;
              lyricsController.text = foundLyrics;
              isSearching = false;
              hasSearched = true;
            });
            return;
          }
        }
      }
    } catch (cfErr) {
      debugPrint('searchOnlineHymnWithAi Cloud Function falló: $cfErr. Probando llamada directa...');
    }

    if (geminiKey.trim().isEmpty) {
      if (mounted) {
        setState(() {
          isSearching = false;
          hasSearched = true;
          errorMessage =
              'No se pudo conectar con el servicio en la nube. Verifica tu conexión o configura una API Key personal.';
        });
      }
      return;
    }

    List<String> errors = [];

    try {
      http.Response? response;
      final requestBody = jsonEncode({
        'contents': [
          {
            'parts': [
              {
                'text':
                    'Encuentra la letra oficial de la alabanza, himno o coro de iglesia cristiano titulado: "${searchTitleController.text}"'
                    '${searchAuthorController.text.trim().isNotEmpty ? ' del cantante o autor: "${searchAuthorController.text}"' : ''}. \n'
                    'REGLA DE FILTRADO TEMÁTICO: Si la canción solicitada es de carácter claramente comercial, popular o secular (es decir, amor romántico de pareja, reggaetón comercial, pop secular, rock secular, etc. sin ninguna relación con la fe, Dios, Jesucristo o la iglesia), debes retornar el JSON con los campos vacíos: {"title": "", "lyrics": ""}. \n'
                    'Si es un canto cristiano de adoración, alabanza, coro o himnario, devuelve el resultado ESTRICTAMENTE en este formato JSON, sin bloques de código markdown, sin explicaciones ni textos decorativos, solo el JSON:\n'
                    '{\n'
                    '  "title": "Título oficial de la alabanza",\n'
                    '  "lyrics": "Letra completa de la alabanza o coro, organizada con estrofas y coros claros."\n'
                    '}',
              },
            ],
          },
        ],
      });
      final modelsToTry = [
        'gemini-3.1-flash-lite',
        'gemini-3.5-flash-lite',
        'gemini-flash-latest',
        'gemini-flash-lite-latest',
        'gemini-3.6-flash',
      ];

      for (final model in modelsToTry) {
        if (response != null) break;
        // Intentar v1beta
        try {
          final url = Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent',
          );
          final res = await http
              .post(
                url,
                headers: {
                  'Content-Type': 'application/json',
                  'x-goog-api-key': geminiKey,
                },
                body: requestBody,
              )
              .timeout(const Duration(seconds: 10));
          if (res.statusCode == 200) {
            response = res;
            break;
          } else {
            errors.add('v1beta/$model (Cod: ${res.statusCode}): ${res.body}');
          }
        } catch (e) {
          errors.add('v1beta/$model (Exc): $e');
        }

        // Intentar v1
        if (response == null) {
          try {
            final url = Uri.parse(
              'https://generativelanguage.googleapis.com/v1/models/$model:generateContent',
            );
            final res = await http
                .post(
                  url,
                  headers: {
                    'Content-Type': 'application/json',
                    'x-goog-api-key': geminiKey,
                  },
                  body: requestBody,
                )
                .timeout(const Duration(seconds: 10));
            if (res.statusCode == 200) {
              response = res;
              break;
            } else {
              errors.add('v1/$model (Cod: ${res.statusCode}): ${res.body}');
            }
          } catch (e) {
            errors.add('v1/$model (Exc): $e');
          }
        }
      }

      if (response != null && response.statusCode == 200) {
        final respData = jsonDecode(response.body);
        String rawText =
            respData['candidates'][0]['content']['parts'][0]['text'] as String;

        rawText = rawText.trim();
        if (rawText.startsWith('```json')) {
          rawText = rawText.substring(7);
        } else if (rawText.startsWith('```')) {
          rawText = rawText.substring(3);
        }
        if (rawText.endsWith('```')) {
          rawText = rawText.substring(0, rawText.length - 3);
        }
        rawText = rawText.trim();

        final parsed = jsonDecode(rawText);

        String titleVal = '';
        String lyricsVal = '';
        if (parsed is Map) {
          parsed.forEach((k, v) {
            final keyLower = k.toString().toLowerCase();
            if (keyLower == 'title' ||
                keyLower == 'titulo' ||
                keyLower == 'título') {
              titleVal = v?.toString() ?? '';
            } else if (keyLower == 'lyrics' || keyLower == 'letra') {
              lyricsVal = v?.toString() ?? '';
            }
          });
        }
        foundTitle = titleVal.trim();
        foundLyrics = lyricsVal.trim();

        if (mounted) {
          if (foundTitle.isEmpty || foundLyrics.isEmpty) {
            setState(() {
              errorMessage =
                  'No pudimos encontrar la letra de "$query" automáticamente en internet.';
              isSearching = false;
              hasSearched = true;
            });
          } else {
            setState(() {
              titleController.text = foundTitle;
              lyricsController.text = foundLyrics;
              isSearching = false;
              hasSearched = true;
            });
          }
        }
      } else {
        if (mounted) {
          setState(() {
            errorMessage = parseFriendlyGeminiError(errors);
            rawErrorDetails = errors.join('\n');
            isSearching = false;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          errorMessage =
              'No se pudo conectar con la IA de Google.\n\nRevisa tu conexión a internet o intenta de nuevo más tarde.';
          rawErrorDetails = e.toString();
          isSearching = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    // Cargar la API Key de SharedPreferences
    if (isLoadingKey) {
      return AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Cargando configuración...'),
          ],
        ),
      );
    }

    // Si está buscando en internet
    if (isSearching) {
      return AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 16),
            const CircularProgressIndicator(),
            const SizedBox(height: 24),
            Text(
              'Buscando letra oficial de:',
              style: GoogleFonts.nunito(color: Colors.grey, fontSize: 14),
            ),
            const SizedBox(height: 4),
            Text(
              '"$query"',
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      );
    }

    // Vista 1.5: Formulario de Búsqueda (si hay API Key pero aún no se busca)
    if (geminiKey.trim().isNotEmpty && !isSearching && !hasSearched) {
      return AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Buscar en Internet',
              style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
            ),
            IconButton(
              icon: const Icon(Icons.vpn_key_rounded, size: 20),
              tooltip: 'Configurar API Key personal',
              onPressed: () async {
                final newKey = await GeminiAiService.showApiKeyInputDialog(
                  context,
                  reason:
                      'Opcional: configura tu propia Clave API de Gemini (la app ya usa el servidor oficial por defecto).',
                );
                if (newKey != null && mounted) {
                  setState(() {
                    geminiKey = newKey.trim();
                    errorMessage = '';
                  });
                }
              },
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Ingresa los detalles para realizar una búsqueda más precisa en la web.',
                style: GoogleFonts.nunito(fontSize: 14),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: searchTitleController,
                decoration: InputDecoration(
                  labelText: 'Título o letra del canto',
                  labelStyle: GoogleFonts.nunito(),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  prefixIcon: const Icon(Icons.music_note_rounded),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: searchAuthorController,
                decoration: InputDecoration(
                  labelText: 'Cantante / Autor (Opcional)',
                  labelStyle: GoogleFonts.nunito(),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  hintText: 'Ej. Marcos Witt, Miel San Marcos...',
                  prefixIcon: const Icon(Icons.person_rounded),
                ),
              ),
              if (errorMessage.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  errorMessage,
                  style: GoogleFonts.nunito(color: Colors.red, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancelar', style: GoogleFonts.nunito()),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () {
              if (searchTitleController.text.trim().isEmpty) {
                setState(
                  () => errorMessage =
                      'Debes ingresar al menos el título o letra.',
                );
                return;
              }
              setState(() => query = searchTitleController.text.trim());
              _performSearch();
            },
            child: Text(
              'Buscar ahora',
              style: GoogleFonts.nunito(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      );
    }

    // Vista 1 eliminada: La Cloud Function ya cuenta con clave oficial del servidor;
    // el botón de llave en la cabecera sigue permitiendo configurar una clave personal opcional.

    // Vista 2: Error o sin resultados
    if (errorMessage.isNotEmpty || (hasSearched && foundTitle.isEmpty)) {
      return AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(
          'Búsqueda fallida',
          style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded, size: 48, color: Colors.red[400]),
            const SizedBox(height: 16),
            Text(
              errorMessage.isNotEmpty
                  ? errorMessage
                  : 'No se pudo encontrar la letra de "$query" de forma automática.',
              textAlign: TextAlign.center,
              style: GoogleFonts.nunito(fontSize: 14),
            ),
            const SizedBox(height: 16),
            Text(
              'Puedes intentar cambiar tu consulta o ingresar los datos manualmente.',
              textAlign: TextAlign.center,
              style: GoogleFonts.nunito(color: Colors.grey, fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              SharedPreferences.getInstance().then((prefs) {
                prefs.remove('gemini_api_key');
                setState(() {
                  geminiKey = '';
                  errorMessage = '';
                  hasSearched = false;
                });
              });
            },
            child: Text(
              'Borrar Key',
              style: GoogleFonts.nunito(color: Colors.red),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cerrar', style: GoogleFonts.nunito()),
          ),
        ],
      );
    }

    // Vista 3: Resultados encontrados - Previsualización y Edición
    final isAdmin = ref.watch(adminModeProvider);
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      title: Text(
        'Letra encontrada en Internet',
        style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Revisa y edita los datos antes de guardarlos en el himnario.',
                style: GoogleFonts.nunito(color: Colors.grey, fontSize: 13),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: titleController,
                decoration: const InputDecoration(labelText: 'Título'),
                textCapitalization: TextCapitalization.sentences,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: toneController,
                decoration: const InputDecoration(
                  labelText: 'Tono (opcional, ej: SOL MAYOR)',
                ),
                textCapitalization: TextCapitalization.characters,
              ),
              const SizedBox(height: 16),
              Text(
                'Vista Previa de la Letra Encontrada:',
                style: GoogleFonts.nunito(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                constraints: const BoxConstraints(maxHeight: 180),
                width: double.maxFinite,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.03)
                      : Colors.grey.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.black.withValues(alpha: 0.08),
                  ),
                ),
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Text(
                    lyricsController.text.trim().isNotEmpty
                        ? lyricsController.text
                        : '(Letra vacía)',
                    style: GoogleFonts.nunito(
                      fontSize: 13.5,
                      height: 1.5,
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: lyricsController,
                onChanged: (val) {
                  setState(
                    () {},
                  ); // Re-renderiza para actualizar la vista previa en tiempo real
                },
                decoration: const InputDecoration(
                  labelText: 'Editar Letra (Si es necesario)',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                ),
                maxLines: 6,
              ),
              if (selectedCollection == 'iump' && !widget.returnResults) ...[
                const SizedBox(height: 8),
                TextFormField(
                  controller: idController,
                  decoration: const InputDecoration(
                    labelText: 'Número del Himno IUMP',
                    hintText: 'Ej: 492',
                  ),
                  keyboardType: TextInputType.number,
                ),
              ],
              if (!widget.returnResults) ...[
                const SizedBox(height: 16),
                // Selector de colección
                Text(
                  '¿Dónde deseas agregar esta alabanza?',
                  style: GoogleFonts.nunito(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Himnario IUMP'),
                      selected: selectedCollection == 'iump',
                      onSelected: (selected) {
                        if (selected) {
                          setState(() {
                            selectedCollection = 'iump';
                            if (idController.text.isEmpty) {
                              final targetHymns = (ref.read(hymnsProvider('iump')).value ?? [])
                                  .where((h) => !h.isLocalOnly)
                                  .toList();
                              int nextId = 1;
                              if (targetHymns.isNotEmpty) {
                                nextId =
                                    targetHymns
                                        .map((h) => h.id)
                                        .reduce((a, b) => a > b ? a : b) +
                                    1;
                              }
                              idController.text = nextId.toString();
                            }
                          });
                        }
                      },
                    ),
                    ChoiceChip(
                      label: const Text('Alabanzas Especiales'),
                      selected: selectedCollection == 'especiales',
                      onSelected: (selected) {
                        if (selected) {
                          setState(() {
                            selectedCollection = 'especiales';
                          });
                        }
                      },
                    ),
                    ChoiceChip(
                      label: const Text('Coros de Avivamiento'),
                      selected: selectedCollection == 'coros',
                      onSelected: (selected) {
                        if (selected) {
                          setState(() {
                            selectedCollection = 'coros';
                          });
                        }
                      },
                    ),
                  ],
                ),
              ],
              if (!isAdmin && !widget.returnResults) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.amber.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        color: Colors.amber,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Debes activar el Modo Administrador para guardar himnos.',
                          style: GoogleFonts.nunito(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            SharedPreferences.getInstance().then((prefs) {
              prefs.remove('gemini_api_key');
              setState(() {
                geminiKey = '';
                hasSearched = false;
              });
            });
          },
          child: Text(
            'Cambiar Key',
            style: GoogleFonts.nunito(color: Colors.red),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancelar', style: GoogleFonts.nunito()),
        ),
        if (widget.returnResults)
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () {
              Navigator.pop(context, {
                'title': titleController.text,
                'lyrics': lyricsController.text,
                'key': toneController.text,
              });
            },
            child: Text(
              'Usar Letra',
              style: GoogleFonts.nunito(fontWeight: FontWeight.bold),
            ),
          )
        else
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: isAdmin
                ? () async {
                    final targetCollection = selectedCollection;
                    final int? explicitId = targetCollection == 'iump'
                        ? (int.tryParse(idController.text) ?? 1)
                        : null;

                    final parsedTone = Hymn.parseToneComponents(
                      toneController.text.trim(),
                    );
                    try {
                      await ref
                          .read(hymnsProvider(targetCollection).notifier)
                          .publishNewOfficialHymn(
                            title: titleController.text.trim(),
                            toneNote: parsedTone['toneNote']!,
                            beats: parsedTone['beats']!,
                            timeSignature: parsedTone['timeSignature']!,
                            lyrics: lyricsController.text.trim(),
                            explicitId: explicitId,
                          );
                    } on StateError catch (e) {
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            e.message,
                            style: GoogleFonts.nunito(),
                          ),
                          behavior: SnackBarBehavior.floating,
                          backgroundColor: Colors.redAccent,
                        ),
                      );
                      return;
                    }

                    if (!context.mounted) return;
                    Navigator.pop(context);

                    String friendlyCollectionName = targetCollection == 'iump'
                        ? 'el Himnario IUMP'
                        : (targetCollection == 'especiales'
                              ? 'Alabanzas Especiales'
                              : 'Coros');

                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Alabanza agregada a $friendlyCollectionName con éxito',
                          style: GoogleFonts.nunito(),
                        ),
                        behavior: SnackBarBehavior.floating,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        backgroundColor: const Color(0xFF10B981),
                      ),
                    );
                  }
                : null,
            child: Text(
              'Agregar al Himnario',
              style: GoogleFonts.nunito(fontWeight: FontWeight.bold),
            ),
          ),
      ],
    );
  }
}

String parseFriendlyGeminiError(List<String> errors) {
  bool hasQuotaError = false;
  bool hasInvalidKeyError = false;
  bool hasRegionError = false;
  bool hasNetworkError = false;

  for (final err in errors) {
    final errLower = err.toLowerCase();
    if (errLower.contains('429') ||
        errLower.contains('exhausted') ||
        errLower.contains('quota') ||
        errLower.contains('limit')) {
      hasQuotaError = true;
    }
    if (errLower.contains('api key not valid') ||
        errLower.contains('key not found') ||
        errLower.contains('invalid key') ||
        errLower.contains('api_key_invalid') ||
        errLower.contains('400') ||
        errLower.contains('403')) {
      if (errLower.contains('location') ||
          errLower.contains('supported') ||
          errLower.contains('region') ||
          errLower.contains('country')) {
        hasRegionError = true;
      } else {
        hasInvalidKeyError = true;
      }
    }
    if (errLower.contains('exc') ||
        errLower.contains('socket') ||
        errLower.contains('timeout') ||
        errLower.contains('connect')) {
      hasNetworkError = true;
    }
  }

  if (hasQuotaError) {
    return 'Límite de la versión gratuita superado.\n\n'
        'Por favor, espera unos minutos antes de intentar de nuevo.\n\n'
        'Nota: Google restringe el uso gratuito por dirección IP. Si compartes la red móvil (celular) con otros usuarios o tu zona de cobertura está saturada, es posible que el límite se alcance de inmediato aunque cambies de API Key. Te sugerimos conectarte a una red Wi-Fi privada, usar una VPN, o activar la facturación en Google AI Studio (que elimina los límites de IP y sigue teniendo un consumo inicial gratuito enorme).';
  }
  if (hasInvalidKeyError) {
    return 'La clave API Key de Gemini no es válida o no tiene los permisos necesarios.\n\n'
        'Por favor, verifica que esté bien copiada desde Google AI Studio.';
  }
  if (hasRegionError) {
    return 'El servicio de IA no está disponible en tu ubicación geográfica.\n\n'
        'Google restringe el acceso a Gemini en ciertos países o redes. Intenta conectarte usando otra red o VPN.';
  }
  if (hasNetworkError) {
    return 'No se pudo conectar con el servidor de Google.\n\n'
        'Revisa tu conexión a internet (móvil o wifi) y vuelve a intentarlo.';
  }

  return 'No se pudo conectar con la IA de Google.\n\n'
      'Verifica tu API Key, tu conexión a internet y vuelve a intentarlo.';
}
