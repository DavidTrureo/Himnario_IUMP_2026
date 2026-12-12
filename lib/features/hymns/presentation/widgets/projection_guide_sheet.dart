import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Muestra la guía unificada de "Las 2 Formas de Proyectar" (Cable HDMI/PC vs. Smart TV inalámbrico).
/// Utilizada tanto desde Herramientas como desde el menú de cada canto.
void showProjectionGuideSheet(BuildContext context) {
  final theme = Theme.of(context);
  final isDark = theme.brightness == Brightness.dark;

  showModalBottomSheet(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      return DraggableScrollableSheet(
        initialChildSize: 0.86,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (_, scrollController) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: Container(
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF0F172A) : Colors.white,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.1)
                      : Colors.black.withValues(alpha: 0.06),
                  width: 1,
                ),
              ),
              child: SafeArea(
                child: Column(
                  children: [
                    Center(
                      child: Container(
                        margin: const EdgeInsets.only(top: 12, bottom: 8),
                        width: 44,
                        height: 4,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white24 : Colors.black12,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        controller: scrollController,
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0EA5E9).withValues(alpha: 0.15),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.cast_connected_rounded,
                                  color: Color(0xFF0EA5E9),
                                  size: 24,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Las 2 Formas de Proyectar',
                                      style: GoogleFonts.outfit(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 19.5,
                                        color: isDark ? Colors.white : Colors.black87,
                                      ),
                                    ),
                                    Text(
                                      'Guía oficial para cabina multimedia o púlpito',
                                      style: GoogleFonts.nunito(
                                        fontSize: 12.5,
                                        color: isDark ? Colors.white60 : Colors.black54,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                          _ProjectionModeCard(
                            isDark: isDark,
                            badgeText: 'MODO 1 • CONEXIÓN POR CABLE',
                            badgeColor: const Color(0xFF3B82F6),
                            icon: Icons.laptop_mac_rounded,
                            title: 'Proyector Directo (PC / Mac / HDMI / OBS)',
                            description:
                                'Ideal cuando una laptop o PC en cabina está conectada físicamente por cable HDMI/VGA al proyector o transmites con OBS.',
                            steps: const [
                              'Conecta tu laptop o PC al proyector en modo "Extender pantalla" (cable HDMI o VGA).',
                              'Abre el Himnario Web en: himnario-vito-2026.web.app',
                              'Entra a cualquier canto y en el menú de 3 puntos pulsa "Modo Proyector (PC/Mac)".',
                              'Pulsa "Despegar Proyector" (icono de ventana externa en la barra superior; si tu navegador bloquea ventanas emergentes, permite pop-ups para este sitio) y arrastra la ventana limpia al proyector.',
                              'Controla las diapositivas con clic o con el teclado: flechas (← → ↑ ↓), Espacio, RePág/AvPág para avanzar estrofas, botón Pantalla Negra (Blank) para oraciones y Esc para salir.',
                            ],
                            tipText:
                                'Ventaja: Cero latencia, control rápido con teclado e independencia de internet durante el servicio.',
                          ),
                          const SizedBox(height: 18),
                          _ProjectionModeCard(
                            isDark: isDark,
                            badgeText: 'MODO 2 • CONEXIÓN INALÁMBRICA',
                            badgeColor: const Color(0xFF10B981),
                            icon: Icons.connected_tv_rounded,
                            title: 'Control Remoto en Vivo (Smart TV / Nube)',
                            description:
                                'Ideal para proyectar sin cables y cambiar estrofas desde tu celular o tablet caminando libremente por el templo.',
                            steps: const [
                              'En el televisor Smart TV o computador conectado a la pantalla abre el navegador en: himnario-vito-2026.web.app/tv (o toca "Pantalla de Proyección" en Herramientas).',
                              'En la pantalla gigante aparecerá automáticamente un Código de Sala de 4 dígitos (ej: 8492).',
                              'En tu celular o iPad, abre el canto, toca los 3 puntos y selecciona "Control Remoto (Smart TV)".',
                              'Ingresa el código de 4 dígitos y toma el control táctil en vivo: cambia estrofas, salta a otro canto o activa Pantalla Negra durante la oración.',
                            ],
                            tipText:
                                'Ventaja: Libertad total de movimiento para el pastor, director de coro o encargado multimedia sin cables.',
                          ),
                          const SizedBox(height: 22),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF0EA5E9),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              onPressed: () => Navigator.pop(ctx),
                              icon: const Icon(Icons.check_circle_rounded, size: 19),
                              label: Text(
                                'Entendido',
                                style: GoogleFonts.outfit(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15.5,
                                ),
                              ),
                            ),
                          ),
                        ],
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
  );
}

class _ProjectionModeCard extends StatelessWidget {
  final bool isDark;
  final String badgeText;
  final Color badgeColor;
  final IconData icon;
  final String title;
  final String description;
  final List<String> steps;
  final String tipText;

  const _ProjectionModeCard({
    required this.isDark,
    required this.badgeText,
    required this.badgeColor,
    required this.icon,
    required this.title,
    required this.description,
    required this.steps,
    required this.tipText,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(18),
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
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  badgeText,
                  style: GoogleFonts.outfit(
                    color: badgeColor,
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              const Spacer(),
              Icon(icon, color: badgeColor, size: 22),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            title,
            style: GoogleFonts.outfit(
              fontSize: 15.5,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            description,
            style: GoogleFonts.nunito(
              fontSize: 12.8,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
          const SizedBox(height: 12),
          ...steps.asMap().entries.map((entry) {
            final idx = entry.key + 1;
            final step = entry.value;
            return Padding(
              padding: const EdgeInsets.only(bottom: 7.5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 20,
                    height: 20,
                    margin: const EdgeInsets.only(top: 2, right: 8),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.2),
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '$idx',
                      style: GoogleFonts.outfit(
                        fontSize: 10.5,
                        fontWeight: FontWeight.bold,
                        color: badgeColor,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      step,
                      style: GoogleFonts.nunito(
                        fontSize: 12.8,
                        height: 1.38,
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.88)
                            : Colors.black87,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(Icons.lightbulb_outline_rounded, size: 16, color: badgeColor),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    tipText,
                    style: GoogleFonts.nunito(
                      fontSize: 11.8,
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
}
