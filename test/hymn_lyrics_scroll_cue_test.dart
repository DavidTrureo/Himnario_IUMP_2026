import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:himnario_iump/features/hymns/presentation/widgets/hymn_lyrics_scroll_cue.dart';

void main() {
  group('computeLyricsScrollCueMetrics (detección exacta de falso fondo)', () {
    test('canto corto que cabe completo en pantalla NO muestra aviso aunque haya relleno inferior', () {
      final metrics = computeLyricsScrollCueMetrics(
        endMarkerBottomInViewport: 420,
        visibleBottomY: 600,
        scrollOffset: 0,
      );

      expect(metrics.hasOverflow, isFalse);
      expect(metrics.hasMoreBelow, isFalse);
      expect(metrics.progress, 1.0);
    });

    test('canto largo con estrofas debajo del borde visible activa aviso y calcula progreso inicial', () {
      final metrics = computeLyricsScrollCueMetrics(
        endMarkerBottomInViewport: 1200,
        visibleBottomY: 600,
        scrollOffset: 0,
      );

      expect(metrics.hasOverflow, isTrue);
      expect(metrics.hasMoreBelow, isTrue);
      expect(metrics.progress, closeTo(0.5, 0.01));
    });

    test('al bajar hasta que el sello FIN DEL CANTO queda visible, desaparece el aviso y progreso llega a 1.0', () {
      final metrics = computeLyricsScrollCueMetrics(
        endMarkerBottomInViewport: 580,
        visibleBottomY: 600,
        scrollOffset: 620,
      );

      expect(metrics.hasOverflow, isTrue);
      expect(metrics.hasMoreBelow, isFalse);
      expect(metrics.progress, 1.0);
    });
  });

  group('HymnLyricsScrollCue Widget Tests', () {
    testWidgets('oculta la píldora en cantos cortos incluso con espaciador inferior de 300px', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 600,
              width: 390,
              child: HymnLyricsScrollCue(
                controller: controller,
                isDark: true,
                accentColor: const Color(0xFF0EA5E9),
                bottomObstructionHeight: 90,
                hideFloatingPill: false,
                childBuilder: (endMarkerKey) => SingleChildScrollView(
                  controller: controller,
                  child: Column(
                    children: [
                      const SizedBox(height: 220, child: Text('Estrofa 1 y 2 cortas')),
                      HymnEndMarker(
                        key: endMarkerKey,
                        isDark: true,
                        accentColor: const Color(0xFF0EA5E9),
                      ),
                      // Espaciador inferior simulando barra de navegación / mini-reproductor
                      const SizedBox(height: 320),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('FIN DEL CANTO'), findsOneWidget);
      final pillOpacity = tester.widget<AnimatedOpacity>(
        find.ancestor(
          of: find.text('Continúa abajo'),
          matching: find.byType(AnimatedOpacity),
        ),
      );
      expect(pillOpacity.opacity, 0.0);
    });

    testWidgets('muestra la píldora en cantos largos, avanza al tocarla y se oculta al llegar al final', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 600,
              width: 390,
              child: HymnLyricsScrollCue(
                controller: controller,
                isDark: true,
                accentColor: const Color(0xFF0EA5E9),
                bottomObstructionHeight: 90,
                hideFloatingPill: false,
                childBuilder: (endMarkerKey) => SingleChildScrollView(
                  controller: controller,
                  child: Column(
                    children: [
                      for (var i = 1; i <= 8; i++)
                        SizedBox(
                          height: 150,
                          child: Center(child: Text('Estrofa $i')),
                        ),
                      HymnEndMarker(
                        key: endMarkerKey,
                        isDark: true,
                        accentColor: const Color(0xFF0EA5E9),
                      ),
                      const SizedBox(height: 140),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Al abrir, hay estrofas ocultas abajo -> píldora visible
      AnimatedOpacity getPillOpacity() => tester.widget<AnimatedOpacity>(
            find.ancestor(
              of: find.text('Continúa abajo'),
              matching: find.byType(AnimatedOpacity),
            ),
          );

      expect(getPillOpacity().opacity, 1.0);
      expect(controller.offset, 0.0);

      // Al tocar la píldora, baja suavemente hacia las siguientes estrofas
      await tester.tap(find.text('Continúa abajo'));
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(200.0));

      // Al llegar al final real, la píldora se desvanece automáticamente
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(getPillOpacity().opacity, 0.0);
    });
  });
}
