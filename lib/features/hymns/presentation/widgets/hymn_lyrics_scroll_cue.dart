import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Resultado calculado del estado de desplazamiento real respecto al final de la letra.
class LyricsScrollCueMetrics {
  /// `true` si el canto completo supera el área visible (requiere scroll para leerse entero).
  final bool hasOverflow;

  /// `true` si todavía queda letra oculta por debajo del área visible actual.
  final bool hasMoreBelow;

  /// Fracción visible/leída de la letra entre 0.0 y 1.0 (para la línea superior de progreso).
  final double progress;

  const LyricsScrollCueMetrics({
    required this.hasOverflow,
    required this.hasMoreBelow,
    required this.progress,
  });

  static const LyricsScrollCueMetrics empty = LyricsScrollCueMetrics(
    hasOverflow: false,
    hasMoreBelow: false,
    progress: 1.0,
  );

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is LyricsScrollCueMetrics &&
        other.hasOverflow == hasOverflow &&
        other.hasMoreBelow == hasMoreBelow &&
        (other.progress - progress).abs() < 0.005;
  }

  @override
  int get hashCode => Object.hash(
        hasOverflow,
        hasMoreBelow,
        (progress * 200).round(),
      );
}

/// Calcula con precisión si queda letra por debajo del borde visible real,
/// ignorando el espacio de relleno inferior (navegador de cantos / espaciadores).
LyricsScrollCueMetrics computeLyricsScrollCueMetrics({
  required double endMarkerBottomInViewport,
  required double visibleBottomY,
  required double scrollOffset,
  double tolerance = 14.0,
}) {
  if (visibleBottomY <= 0) return LyricsScrollCueMetrics.empty;

  final totalLyricsBottom = endMarkerBottomInViewport + scrollOffset;
  final hasOverflow = totalLyricsBottom > visibleBottomY + tolerance;
  if (!hasOverflow) {
    return LyricsScrollCueMetrics.empty;
  }

  final hasMoreBelow = endMarkerBottomInViewport > visibleBottomY + tolerance;
  final progress = totalLyricsBottom > 0
      ? ((visibleBottomY + scrollOffset) / totalLyricsBottom).clamp(0.08, 1.0)
      : 1.0;

  return LyricsScrollCueMetrics(
    hasOverflow: true,
    hasMoreBelow: hasMoreBelow,
    progress: hasMoreBelow ? progress.clamp(0.08, 0.98) : 1.0,
  );
}

/// Sello editorial minimalista que marca el final real de la letra del canto.
/// Permite reconocer al instante que el canto efectivamente terminó (evita el "falso fondo").
class HymnEndMarker extends StatelessWidget {
  final bool isDark;
  final Color accentColor;

  const HymnEndMarker({
    super.key,
    required this.isDark,
    required this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final lineColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.10);
    final labelColor = isDark
        ? Colors.white.withValues(alpha: 0.42)
        : Colors.black.withValues(alpha: 0.38);

    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Expanded(
            child: Container(
              height: 1,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Colors.transparent, lineColor],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  size: 11,
                  color: accentColor.withValues(alpha: isDark ? 0.55 : 0.5),
                ),
                const SizedBox(width: 6),
                Text(
                  'FIN DEL CANTO',
                  style: GoogleFonts.outfit(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.8,
                    color: labelColor,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.auto_awesome_rounded,
                  size: 11,
                  color: accentColor.withValues(alpha: isDark ? 0.55 : 0.5),
                ),
              ],
            ),
          ),
          Expanded(
            child: Container(
              height: 1,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [lineColor, Colors.transparent],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Envuelve la vista scrollable de la letra para mostrar tres señales elegantes y no invasivas
/// cuando todavía existen más estrofas hacia abajo:
/// 1. Línea superior finísima (2.5px) de progreso de lectura.
/// 2. Degradado inferior sutil de continuidad (se desvanece al llegar al final).
/// 3. Píldora flotante tocable "Continúa abajo" que avanza suavemente al siguiente bloque.
class HymnLyricsScrollCue extends StatefulWidget {
  final ScrollController controller;
  final bool isDark;
  final Color accentColor;
  final double bottomObstructionHeight;
  final bool hideFloatingPill;
  final Widget Function(GlobalKey endMarkerKey) childBuilder;

  const HymnLyricsScrollCue({
    super.key,
    required this.controller,
    required this.isDark,
    required this.accentColor,
    required this.bottomObstructionHeight,
    required this.hideFloatingPill,
    required this.childBuilder,
  });

  @override
  State<HymnLyricsScrollCue> createState() => _HymnLyricsScrollCueState();
}

class _HymnLyricsScrollCueState extends State<HymnLyricsScrollCue>
    with SingleTickerProviderStateMixin {
  final GlobalKey _viewportKey = GlobalKey();
  final GlobalKey _endMarkerKey = GlobalKey();
  final ValueNotifier<LyricsScrollCueMetrics> _metricsNotifier =
      ValueNotifier<LyricsScrollCueMetrics>(LyricsScrollCueMetrics.empty);

  late final AnimationController _nudgeController;
  late final Animation<double> _nudgeOffset;
  bool _hasPlayedEntranceNudge = false;
  bool _measureScheduled = false;

  @override
  void initState() {
    super.initState();
    _nudgeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _nudgeOffset = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 3.5).chain(CurveTween(curve: Curves.easeInOut)), weight: 25),
      TweenSequenceItem(tween: Tween(begin: 3.5, end: 0.0).chain(CurveTween(curve: Curves.easeInOut)), weight: 25),
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 3.0).chain(CurveTween(curve: Curves.easeInOut)), weight: 25),
      TweenSequenceItem(tween: Tween(begin: 3.0, end: 0.0).chain(CurveTween(curve: Curves.easeInOut)), weight: 25),
    ]).animate(_nudgeController);

    widget.controller.addListener(_onScrollChanged);
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(covariant HymnLyricsScrollCue oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onScrollChanged);
      widget.controller.addListener(_onScrollChanged);
      _hasPlayedEntranceNudge = false;
    }
    _scheduleMeasure();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScrollChanged);
    _nudgeController.dispose();
    _metricsNotifier.dispose();
    super.dispose();
  }

  void _onScrollChanged() {
    _measureNow();
  }

  void _scheduleMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      _measureNow();
    });
  }

  void _measureNow() {
    if (!mounted) return;
    final viewportObj = _viewportKey.currentContext?.findRenderObject();
    final endMarkerObj = _endMarkerKey.currentContext?.findRenderObject();
    if (viewportObj is! RenderBox ||
        !viewportObj.hasSize ||
        endMarkerObj is! RenderBox ||
        !endMarkerObj.hasSize) {
      return;
    }

    final viewportHeight = viewportObj.size.height;
    final minBottomY = viewportHeight < 80.0 ? viewportHeight : 80.0;
    final visibleBottomY = (viewportHeight - widget.bottomObstructionHeight)
        .clamp(minBottomY, viewportHeight);
    final endMarkerBottomInViewport = endMarkerObj
        .localToGlobal(
          Offset(0, endMarkerObj.size.height),
          ancestor: viewportObj,
        )
        .dy;
    final scrollOffset = widget.controller.hasClients
        ? widget.controller.offset
        : 0.0;

    final next = computeLyricsScrollCueMetrics(
      endMarkerBottomInViewport: endMarkerBottomInViewport,
      visibleBottomY: visibleBottomY,
      scrollOffset: scrollOffset,
    );

    if (next != _metricsNotifier.value) {
      _metricsNotifier.value = next;
    }

    if (next.hasMoreBelow && !_hasPlayedEntranceNudge && !widget.hideFloatingPill) {
      _hasPlayedEntranceNudge = true;
      _nudgeController.forward(from: 0.0);
    }
  }

  Future<void> _scrollDownOneScreen() async {
    if (!widget.controller.hasClients) return;
    final viewportObj = _viewportKey.currentContext?.findRenderObject();
    final viewportHeight = (viewportObj is RenderBox && viewportObj.hasSize)
        ? viewportObj.size.height
        : 500.0;
    final visibleHeight = (viewportHeight - widget.bottomObstructionHeight)
        .clamp(160.0, viewportHeight);
    final step = visibleHeight * 0.68;
    final target = (widget.controller.offset + step).clamp(
      0.0,
      widget.controller.position.maxScrollExtent,
    );

    await widget.controller.animateTo(
      target,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final fadeBaseColor = widget.isDark
        ? const Color(0xFF020617)
        : const Color(0xFFF1F5F9);
    final pillBottom = widget.bottomObstructionHeight + 10.0;

    return Stack(
      key: _viewportKey,
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            _scheduleMeasure();
            return false;
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: (_) {
              _measureNow();
              return false;
            },
            child: widget.childBuilder(_endMarkerKey),
          ),
        ),

        // 1. Línea superior finísima de progreso de lectura (solo en cantos que superan 1 pantalla)
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: ValueListenableBuilder<LyricsScrollCueMetrics>(
              valueListenable: _metricsNotifier,
              builder: (context, metrics, _) {
                return AnimatedOpacity(
                  opacity: metrics.hasOverflow ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 220),
                  child: Container(
                    height: 2.5,
                    color: widget.isDark
                        ? Colors.white.withValues(alpha: 0.06)
                        : Colors.black.withValues(alpha: 0.05),
                    alignment: Alignment.centerLeft,
                    child: AnimatedFractionallySizedBox(
                      duration: const Duration(milliseconds: 120),
                      curve: Curves.easeOut,
                      widthFactor: metrics.progress.clamp(0.0, 1.0),
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: const BorderRadius.horizontal(
                            right: Radius.circular(4),
                          ),
                          gradient: LinearGradient(
                            colors: [
                              widget.accentColor,
                              widget.isDark
                                  ? const Color(0xFF38BDF8)
                                  : const Color(0xFF0284C7),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),

        // 2. Degradado inferior sutil de continuidad (indica que el texto continúa debajo)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: IgnorePointer(
            child: ValueListenableBuilder<LyricsScrollCueMetrics>(
              valueListenable: _metricsNotifier,
              builder: (context, metrics, _) {
                final showFade = metrics.hasMoreBelow && !widget.hideFloatingPill;
                return AnimatedOpacity(
                  opacity: showFade ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 260),
                  child: Container(
                    height: widget.bottomObstructionHeight + 56.0,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.55, 1.0],
                        colors: [
                          fadeBaseColor.withValues(alpha: 0.0),
                          fadeBaseColor.withValues(alpha: widget.isDark ? 0.58 : 0.52),
                          fadeBaseColor.withValues(alpha: widget.isDark ? 0.90 : 0.86),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),

        // 3. Píldora flotante tocable "Continúa abajo"
        ValueListenableBuilder<LyricsScrollCueMetrics>(
          valueListenable: _metricsNotifier,
          builder: (context, metrics, _) {
            final showPill = metrics.hasMoreBelow && !widget.hideFloatingPill;
            return Positioned(
              left: 0,
              right: 0,
              bottom: pillBottom,
              child: IgnorePointer(
                ignoring: !showPill,
                child: Center(
                  child: AnimatedOpacity(
                    opacity: showPill ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    child: AnimatedSlide(
                      offset: showPill ? Offset.zero : const Offset(0, 0.35),
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: _scrollDownOneScreen,
                          borderRadius: BorderRadius.circular(24),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 7.5,
                            ),
                            decoration: BoxDecoration(
                              color: widget.isDark
                                  ? const Color(0xFF0F172A).withValues(alpha: 0.90)
                                  : Colors.white.withValues(alpha: 0.94),
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(
                                color: widget.accentColor.withValues(
                                  alpha: widget.isDark ? 0.45 : 0.35,
                                ),
                                width: 1.2,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha: widget.isDark ? 0.38 : 0.10,
                                  ),
                                  blurRadius: 14,
                                  offset: const Offset(0, 4),
                                ),
                                BoxShadow(
                                  color: widget.accentColor.withValues(
                                    alpha: widget.isDark ? 0.14 : 0.08,
                                  ),
                                  blurRadius: 10,
                                  spreadRadius: 0.5,
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AnimatedBuilder(
                                  animation: _nudgeOffset,
                                  builder: (context, child) {
                                    return Transform.translate(
                                      offset: Offset(0, _nudgeOffset.value),
                                      child: child,
                                    );
                                  },
                                  child: Icon(
                                    Icons.keyboard_double_arrow_down_rounded,
                                    size: 16,
                                    color: widget.isDark
                                        ? const Color(0xFF38BDF8)
                                        : widget.accentColor,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Continúa abajo',
                                  style: GoogleFonts.outfit(
                                    fontSize: 12.2,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.2,
                                    color: widget.isDark
                                        ? Colors.white.withValues(alpha: 0.92)
                                        : const Color(0xFF0F172A),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
