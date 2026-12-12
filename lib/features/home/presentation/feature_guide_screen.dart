import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../hymns/domain/hymn.dart';

const String kFeatureGuideSeenKey = 'feature_guide_seen_v1';

class _GuideSlide {
  final String audience;
  final String title;
  final String description;
  final List<String> bullets;
  final IconData icon;
  final Color accentColor;

  const _GuideSlide({
    required this.audience,
    required this.title,
    required this.description,
    required this.bullets,
    required this.icon,
    required this.accentColor,
  });
}

const List<_GuideSlide> _kGuideSlides = [
  _GuideSlide(
    audience: 'Congregación y Culto',
    title: 'Más de 2.990 cantos siempre contigo',
    description:
        'Accede al repertorio oficial de la IUMP al instante, 100% disponible sin conexión a internet durante el servicio.',
    bullets: [
      'Búsqueda inteligente: encuentra cantos por número, título, frases de la letra o temática con IA (ej: "fe en la prueba", "Pedro en el mar").',
      'Himnario Oficial IUMP, Alabanzas Especiales y Coros de Avivamiento completos y disponibles offline en la app móvil.',
      'Historial Inteligente en Inicio: retoma al instante los cantos entonados en el culto con el tono musical que utilizaste.',
      'Favoritos sincronizados: guarda y organiza tus himnos y alabanzas predilectos con un solo toque.',
    ],
    icon: Icons.auto_awesome_rounded,
    accentColor: Color(0xFF38BDF8),
  ),
  _GuideSlide(
    audience: 'Lectura y Audio en el Culto',
    title: 'Modo Atril y Reproductor de Audio',
    description:
        'Diseñado para ministrar en el púlpito o ensayar en casa con lectura cómoda y pistas demostrativas.',
    bullets: [
      'Navegación fluida y Fijar canto: desliza para cambiar de canto o bloquea el gesto táctil en el púlpito para evitar toques accidentales.',
      'Modo Atril / Culto: lectura a pantalla completa sin distracciones, con autoscroll manos libres (0.2x a 2.0x), brillo y tamaño de letra memorizados.',
      'Audios demostrativos y YouTube: escucha la melodía oficial o pistas vinculadas directamente desde cada canto para aprender o ensayar.',
      'Mini-Reproductor flotante: continúa escuchando el audio mientras navegas por el catálogo o buscas el siguiente canto.',
    ],
    icon: Icons.menu_book_rounded,
    accentColor: Color(0xFF818CF8),
  ),
  _GuideSlide(
    audience: 'Músicos, Coro y Directores',
    title: 'Partituras HD, Acordes y Diagramas',
    description:
        'Herramientas musicales completas para ensayar, transportar tonalidades y visualizar partituras oficiales.',
    bullets: [
      'Visor de Partituras HD: previsualización nítida con zoom por pellizco, doble toque y navegación por páginas.',
      'Diagramas de Acordes completos: toca cualquier acorde en la letra —incluidos acordes compuestos con bajo invertido como FA#7/LA#— para ver su posición exacta.',
      'Guitarra dinámica y Piano de 2 octavas: visualiza cejillas y digitaciones en guitarra o inversiones reales en piano con la nota del bajo resaltada.',
      'Transposición y Metrónomo: transporta tonos en semitonos (+/-) al vuelo (incluso bajos compuestos) y ensaya con pulso visual y auditivo.',
    ],
    icon: Icons.queue_music_rounded,
    accentColor: Color(0xFF10B981),
  ),
  _GuideSlide(
    audience: 'Compartir e Imprimir',
    title: 'Partituras y PDF en Formato Carta',
    description:
        'Comparte partituras e imprime programas de culto con diagramación profesional optimizada para impresoras.',
    bullets: [
      'Compartir Partituras al instante: botón nativo optimizado para enviar la música por WhatsApp, AirDrop o correo en Android e iPadOS.',
      'Formato Carta (Letter) automático: documentos PDF ajustados a las dimensiones estándar de papel sin cortes de márgenes.',
      'Exportación versátil: genera PDF con acordes para los instrumentistas o en formato "Solo Letra" para la congregación.',
      'Impresión de programas completos: imprime repertorios enteros desde Listas con opción de 1 o 2 cantos por hoja.',
    ],
    icon: Icons.picture_as_pdf_rounded,
    accentColor: Color(0xFFF43F5E),
  ),
  _GuideSlide(
    audience: 'Músicos y Alabanza en Vivo',
    title: 'Culto en Vivo y Modo Director QR',
    description:
        'Sincroniza a los instrumentistas, coro y congregación para cantar en perfecta armonía durante el servicio.',
    bullets: [
      'Modo Director con Código QR: genera una sala en vivo para que el coro y los músicos se sincronicen al instante desde el altar.',
      'Sincronización en tiempo real: los dispositivos conectados siguen automáticamente el cambio de cantos y el avance de estrofas.',
      'Listas de Culto (Setlists): organiza el programa completo de alabanzas del domingo, expórtalo a PDF o respáldalo en la nube.',
      'Himnario Web Oficial: accede desde cualquier computador o iPhone en himnario-vito-2026.web.app sin instalar nada.',
    ],
    icon: Icons.qr_code_scanner_rounded,
    accentColor: Color(0xFFEAB308),
  ),
  _GuideSlide(
    audience: 'Multimedia y Pantallas Gigantes',
    title: 'Las 2 Formas de Proyectar (PC vs TV)',
    description:
        'Proyecta las letras en el templo con dos métodos adaptados al equipamiento de tu congregación.',
    bullets: [
      'Modo 1 · Proyector Directo (PC/Mac/HDMI/OBS): abre el canto en la Web, elige "Modo Proyector (PC/Mac)" y pulsa "Despegar Proyector" para mover una ventana 100% limpia a la segunda pantalla.',
      'Atajos de teclado en cabina: avanza o retrocede estrofas con las flechas (← → ↑ ↓), Espacio o RePág/AvPág, y presiona Esc para salir.',
      'Modo 2 · Control Remoto (Smart TV sin cables): abre himnario-vito-2026.web.app/tv en la pantalla, ingresa el código de 4 dígitos en tu celular y dirige desde cualquier lugar del templo.',
      'Pantalla Negra (Blank) en 1 toque: oculta la letra al instante durante la oración o la predicación sin apagar el proyector.',
    ],
    icon: Icons.tv_rounded,
    accentColor: Color(0xFF0EA5E9),
  ),
  _GuideSlide(
    audience: 'Inteligencia Artificial · Ortografía',
    title: 'Cómo funciona el Corrector IA',
    description:
        'Pule tildes, mayúsculas y puntuación de cualquier canto respetando fielmente la letra original y los acordes.',
    bullets: [
      'Motor híbrido (IA + Offline): la IA en servidor oficial (Gemini) analiza el contexto completo bajo reglas RAE y criterio bíblico Reina-Valera 1960, reforzada por un motor local offline.',
      'Precisión litúrgica: aplica tildes verbales y diacríticas, mayúsculas en nombres de Dios/Deidad, minúsculas en pronombres y puntuación poética sin cortar ideas.',
      'Acordes y estructura intactos: nunca borra ni mueve acordes ([SOL], [FA#7/LA#]), conserva etiquetas (CORO:, PUENTE:, RECITADO:, 1.) y no inventa ni altera la letra.',
      'Vista previa obligatoria: antes de guardar, siempre ves la comparación exacta de cambios para decidir si aceptarlos o descartarlos.',
    ],
    icon: Icons.spellcheck_rounded,
    accentColor: Color(0xFF8B5CF6),
  ),
  _GuideSlide(
    audience: 'Inteligencia Artificial · Sugerencias',
    title: 'Cómo sugerir nuevos cantos con IA',
    description:
        'Ayuda a enriquecer el himnario oficial: la IA te facilita buscar o digitalizar la letra y el equipo editorial la revisa.',
    bullets: [
      'Búsqueda Online con IA: si buscas un canto que aún no está en el himnario, la IA lo localiza en internet (con filtro automático que bloquea canciones seculares) para proponerlo en segundos.',
      'Escáner Inteligente con IA: fotografía un himnario físico o papel impreso y la IA transcribe el título y las estrofas limpias automáticamente.',
      'Revisión editorial y acordes oficiales: puedes pulir la ortografía con IA antes de enviar; luego el equipo administrador revisa (Antes vs. Después) y añade los acordes oficiales para mantener calidad musical.',
      'Seguimiento transparente: consulta si tu aporte está Pendiente, Aprobado o Publicado en "Herramientas > Mis Sugerencias al Catálogo".',
    ],
    icon: Icons.auto_fix_high_rounded,
    accentColor: Color(0xFFA855F7),
  ),
];

const _GuideSlide _kAdminMetricsSlide = _GuideSlide(
  audience: 'Administración y Liderazgo',
  title: 'Panel Ejecutivo, Auditoría y Blindaje',
  description:
      'Control integral del himnario con trazabilidad por administrador, protección anti-sabotaje y métricas en vivo.',
  bullets: [
    'Perfiles independientes con PIN y Trazabilidad: cada administrador firma revisiones y cambios sincronizados al instante en todos los dispositivos.',
    'Protección Anti-Sabotaje en 3 capas: Bitácora inmutable con opción "Ver versión anterior / Revertir", Papelera de reciclaje y Respaldo diario automático (03:00 AM) en bóveda privada.',
    'Aviso / Banner Global inteligente: publica comunicados discretos en Inicio, descartables con ✕, con filtro por versión de app y vencimiento automático.',
    'Métricas en Vivo y Panel de Escritorio: pulso de instalaciones, retención congregacional, adopción de versiones y tablero Bento de 2 columnas en PC/Mac e iPad.',
  ],
  icon: Icons.analytics_rounded,
  accentColor: Color(0xFF06B6D4),
);

class FeatureGuideScreen extends ConsumerStatefulWidget {
  final bool isOnboarding;

  const FeatureGuideScreen({
    super.key,
    this.isOnboarding = false,
  });

  @override
  ConsumerState<FeatureGuideScreen> createState() => _FeatureGuideScreenState();
}

class _FeatureGuideScreenState extends ConsumerState<FeatureGuideScreen> {
  final PageController _pageController = PageController();
  int _currentPage = 0;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _finishGuide() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kFeatureGuideSeenKey, true);
    } catch (_) {}

    if (!mounted) return;
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      if (widget.isOnboarding) {
        router.go('/home');
      } else if (router.canPop()) {
        router.pop();
      } else {
        router.go('/tools');
      }
      return;
    }
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isAdmin = ref.watch(adminModeProvider);
    final slides = [
      ..._kGuideSlides,
      if (isAdmin) _kAdminMetricsSlide,
    ];
    final activeSlide = slides[_currentPage.clamp(0, slides.length - 1)];
    final isLastPage = _currentPage >= slides.length - 1;

    return Scaffold(
      body: Stack(
        children: [
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: isDark
                    ? const [Color(0xFF0F172A), Color(0xFF020617)]
                    : const [Color(0xFFF8FAFC), Color(0xFFF1F5F9)],
              ),
            ),
          ),
          Positioned(
            top: -100,
            right: -90,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 350),
              width: 300,
              height: 300,
              decoration: BoxDecoration(
                color: activeSlide.accentColor.withValues(alpha: isDark ? 0.18 : 0.12),
                shape: BoxShape.circle,
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 780),
                child: Column(
                  children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 16, 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Guía rápida',
                        style: GoogleFonts.outfit(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white70 : Colors.black54,
                        ),
                      ),
                      TextButton(
                        onPressed: _finishGuide,
                        child: Text(
                          widget.isOnboarding ? 'Omitir' : 'Cerrar',
                          style: GoogleFonts.outfit(
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    controller: _pageController,
                    itemCount: slides.length,
                    onPageChanged: (index) {
                      setState(() => _currentPage = index);
                    },
                    itemBuilder: (context, index) {
                      final slide = slides[index];
                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Center(
                              child: Container(
                                width: 92,
                                height: 92,
                                decoration: BoxDecoration(
                                  color: slide.accentColor.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(28),
                                  border: Border.all(
                                    color: slide.accentColor.withValues(alpha: 0.35),
                                  ),
                                ),
                                child: Icon(
                                  slide.icon,
                                  size: 46,
                                  color: slide.accentColor,
                                ),
                              ),
                            ),
                            const SizedBox(height: 24),
                            Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 5),
                                decoration: BoxDecoration(
                                  color: slide.accentColor.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  slide.audience.toUpperCase(),
                                  style: GoogleFonts.outfit(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1.1,
                                    color: slide.accentColor,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Center(
                              child: Text(
                                slide.title,
                                textAlign: TextAlign.center,
                                style: GoogleFonts.outfit(
                                  fontSize: 25,
                                  fontWeight: FontWeight.bold,
                                  height: 1.18,
                                  color: isDark ? Colors.white : Colors.black87,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Center(
                              child: Text(
                                slide.description,
                                textAlign: TextAlign.center,
                                style: GoogleFonts.nunito(
                                  fontSize: 15,
                                  height: 1.45,
                                  color: isDark ? Colors.white70 : Colors.black54,
                                ),
                              ),
                            ),
                            const SizedBox(height: 24),
                            Container(
                              padding: const EdgeInsets.all(18),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.05)
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.1)
                                      : Colors.black.withValues(alpha: 0.06),
                                ),
                              ),
                              child: Column(
                                children: slide.bullets
                                    .map(
                                      (bullet) => Padding(
                                        padding:
                                            const EdgeInsets.symmetric(vertical: 7),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Icon(
                                              Icons.check_circle_rounded,
                                              size: 19,
                                              color: slide.accentColor,
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Text(
                                                bullet,
                                                style: GoogleFonts.nunito(
                                                  fontSize: 14.5,
                                                  height: 1.38,
                                                  color: isDark
                                                      ? Colors.white.withValues(alpha: 0.9)
                                                      : Colors.black87,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(
                          slides.length,
                          (index) => AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            width: _currentPage == index ? 24 : 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: _currentPage == index
                                  ? activeSlide.accentColor
                                  : (isDark ? Colors.white24 : Colors.black26),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          if (_currentPage > 0) ...[
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () {
                                  _pageController.previousPage(
                                    duration: const Duration(milliseconds: 280),
                                    curve: Curves.easeOutCubic,
                                  );
                                },
                                style: OutlinedButton.styleFrom(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 14),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                child: const Text('Anterior'),
                              ),
                            ),
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                            flex: 2,
                            child: ElevatedButton(
                              onPressed: () {
                                if (isLastPage) {
                                  _finishGuide();
                                } else {
                                  _pageController.nextPage(
                                    duration: const Duration(milliseconds: 280),
                                    curve: Curves.easeOutCubic,
                                  );
                                }
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: activeSlide.accentColor,
                                foregroundColor: Colors.black,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: Text(
                                isLastPage
                                    ? (widget.isOnboarding
                                        ? '¡Listo, empezar!'
                                        : 'Entendido')
                                    : 'Siguiente',
                                style: GoogleFonts.outfit(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15.5,
                                ),
                              ),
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
            ),
          ),
        ],
      ),
    );
  }
}
