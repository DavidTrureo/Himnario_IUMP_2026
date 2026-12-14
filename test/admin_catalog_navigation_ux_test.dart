import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:himnario_iump/features/favorites/domain/favorites_notifier.dart';
import 'package:himnario_iump/features/hymns/domain/hymn.dart';
import 'package:himnario_iump/features/hymns/presentation/admin_dashboard_screen.dart';
import 'package:himnario_iump/features/hymns/presentation/hymn_list_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _AlwaysAdminNotifier extends AdminModeNotifier {
  @override
  bool build() => true;
}

class _TestHymnsNotifier extends HymnsNotifier {
  final List<Hymn> _items;
  _TestHymnsNotifier(super.collection, this._items);

  @override
  Future<List<Hymn>> build() async => _items;
}

class _TestFavoritesNotifier extends FavoritesNotifier {
  final Set<String> _initial;
  _TestFavoritesNotifier(this._initial);

  @override
  Set<String> build() => _initial;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  final sampleIump = <Hymn>[
    Hymn(
      id: 1,
      title: 'SANTO, SANTO, SANTO',
      toneNote: 'DO',
      beats: '4 TIEMPOS',
      timeSignature: '4/4',
      lyrics: 'Santo, santo, santo',
      collection: 'iump',
      reviewedAt: '2026-12-10T12:00:00.000Z',
      reviewedBy: 'David',
    ),
    Hymn(
      id: 2,
      title: 'FIRMES Y ADELANTE',
      toneNote: 'RE',
      beats: '4 TIEMPOS',
      timeSignature: '4/4',
      lyrics: 'Firmes y adelante',
      collection: 'iump',
    ),
  ];

  final sampleEsp = <Hymn>[
    Hymn(
      id: 10,
      title: 'REY MESÍAS',
      toneNote: 'SOL',
      beats: '4 TIEMPOS',
      timeSignature: '4/4',
      lyrics: 'Tan solo una oportunidad',
      collection: 'especiales',
      reviewedAt: '2026-12-11T12:00:00.000Z',
      reviewedBy: 'María Paz',
    ),
  ];

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  List<dynamic> buildOverrides({Set<String> favorites = const <String>{}}) {
    return [
      adminModeProvider.overrideWith(_AlwaysAdminNotifier.new),
      hymnsProvider('iump').overrideWith(
        () => _TestHymnsNotifier('iump', sampleIump),
      ),
      hymnsProvider('especiales').overrideWith(
        () => _TestHymnsNotifier('especiales', sampleEsp),
      ),
      hymnsProvider('coros').overrideWith(
        () => _TestHymnsNotifier('coros', const <Hymn>[]),
      ),
      favoritesProvider.overrideWith(() => _TestFavoritesNotifier(favorites)),
    ];
  }

  testWidgets(
    'Admin audit flow: single back button, no duplicate banner, clean return stack and filter reset',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final rootKey = GlobalKey<NavigatorState>();
      final homeBranchKey = GlobalKey<NavigatorState>();
      late GoRouter router;

      router = GoRouter(
        navigatorKey: rootKey,
        initialLocation: '/home',
        routes: [
          StatefulShellRoute.indexedStack(
            builder: (context, state, shell) => Scaffold(body: shell),
            branches: [
              StatefulShellBranch(
                navigatorKey: homeBranchKey,
                routes: [
                  GoRoute(
                    path: '/home',
                    builder: (context, state) => Consumer(
                      builder: (context, ref, _) => Scaffold(
                        body: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('HOME_ROOT_MARKER'),
                              ElevatedButton(
                                onPressed: () => context.push('/admin-dashboard'),
                                child: const Text('OPEN_ADMIN'),
                              ),
                              ElevatedButton(
                                onPressed: () {
                                  resetCatalogFilters(ref);
                                  ref
                                      .read(activeCollectionProvider.notifier)
                                      .setCollection('all');
                                  context.push('/home/hymns');
                                },
                                child: const Text('OPEN_GLOBAL_SEARCH'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    routes: [
                      GoRoute(
                        path: 'hymns',
                        builder: (context, state) => const HymnListScreen(),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          GoRoute(
            parentNavigatorKey: rootKey,
            path: '/admin-dashboard',
            builder: (context, state) => const AdminDashboardScreen(),
          ),
        ],
      );

      final container = ProviderContainer(overrides: buildOverrides().cast());
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: ThemeData.dark(useMaterial3: true),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Open Admin Dashboard from Home
      await tester.tap(find.text('OPEN_ADMIN'));
      await tester.pumpAndSettle();
      expect(find.text('Panel de Control Oficial'), findsOneWidget);

      // 2. Tap "Revisados" card inside Progreso de Revisión de Cantos
      await tester.scrollUntilVisible(
        find.text('Revisados'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Revisados').first);
      await tester.pumpAndSettle();

      // Verify: NO duplicate return buttons or bulky amber banner!
      expect(find.text('Volver al Panel'), findsNothing);
      expect(find.text('Panel Admin'), findsNothing);
      expect(find.text('Explorando Catálogo como Administrador'), findsNothing);

      // Verify: Single sleek back button with tooltip + contextual single-line title
      expect(find.byTooltip('Volver al Panel Admin'), findsOneWidget);
      expect(find.text('Cantos Revisados'), findsOneWidget);
      expect(find.text('Panel Admin · Toca un canto para editar'), findsOneWidget);

      // Verify: Only reviewed hymns are listed (2 of 3)
      expect(find.text('SANTO, SANTO, SANTO'), findsOneWidget);
      expect(find.text('REY MESÍAS'), findsOneWidget);
      expect(find.text('FIRMES Y ADELANTE'), findsNothing);

      // Verify: "Todos" chip is NOT selected while "Revisados" IS selected
      final todosChip = tester.widget<ChoiceChip>(
        find.ancestor(
          of: find.text('Todos'),
          matching: find.byType(ChoiceChip),
        ),
      );
      expect(todosChip.selected, isFalse);

      final revisadosChip = tester.widget<FilterChip>(
        find.ancestor(
          of: find.text('Revisados'),
          matching: find.byType(FilterChip),
        ),
      );
      expect(revisadosChip.selected, isTrue);

      // 3. Tap the single back button to return to Admin Dashboard
      await tester.tap(find.byTooltip('Volver al Panel Admin'));
      await tester.pumpAndSettle();

      // Must be back on Admin Dashboard AND filters must already be reset
      expect(find.text('Panel de Control Oficial'), findsOneWidget);
      expect(container.read(adminReviewFilterProvider), 'all');
      expect(container.read(fromAdminNavigationProvider), isFalse);

      // 4. Exit Admin Dashboard -> must land directly on HOME (not ghost /home/hymns!)
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('HOME_ROOT_MARKER'), findsOneWidget);

      // 5. Open Buscador Global from Home -> must show ALL 3 hymns cleanly!
      await tester.tap(find.text('OPEN_GLOBAL_SEARCH'));
      await tester.pumpAndSettle();
      expect(find.text('Buscador Global'), findsOneWidget);
      expect(find.text('SANTO, SANTO, SANTO'), findsOneWidget);
      expect(find.text('FIRMES Y ADELANTE'), findsOneWidget);
      expect(find.text('REY MESÍAS'), findsOneWidget);

      final todosAfterReset = tester.widget<ChoiceChip>(
        find.ancestor(
          of: find.text('Todos'),
          matching: find.byType(ChoiceChip),
        ),
      );
      expect(todosAfterReset.selected, isTrue);
    },
  );

  testWidgets(
    'Favorites tab stays isolated from adminReviewFilter and fromAdminNavigation',
    (tester) async {
      final container = ProviderContainer(
        overrides: buildOverrides(favorites: {'iump-2'}).cast(),
      );
      addTearDown(container.dispose);

      // Simulate active admin audit state in catalog
      container.read(fromAdminNavigationProvider.notifier).setFromAdmin(true);
      container.read(adminReviewFilterProvider.notifier).setFilter('reviewed');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const HymnListScreen(isFavoritesTab: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Unreviewed favorite hymn #2 MUST still appear in Favorites!
      expect(find.text('Mis Favoritos'), findsOneWidget);
      expect(find.text('FIRMES Y ADELANTE'), findsOneWidget);
      expect(find.byTooltip('Volver al Panel Admin'), findsNothing);
    },
  );
}
