import 'dart:ui';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../hymns/presentation/hymn_scanner_screen.dart';

import 'package:url_launcher/url_launcher.dart';

import '../../hymns/presentation/hymn_list_screen.dart';
import '../../hymns/domain/hymn.dart';
import '../../favorites/domain/favorites_notifier.dart';
import '../../setlists/presentation/setlists_provider.dart';
import '../../hymns/presentation/admin_suggestions_screen.dart';
import '../../../core/widgets/app_music_icons.dart';
import '../../history/presentation/recent_hymns_provider.dart';
import '../../history/presentation/widgets/recent_hymns_section.dart';
import '../../../core/services/cloud_user_sync_service.dart';
import '../../../core/widgets/global_announcement_banner.dart';

class AdminTapCountNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void increment() => state++;
  void reset() => state = 0;
}

final adminTapCountProvider = NotifierProvider<AdminTapCountNotifier, int>(() {
  return AdminTapCountNotifier();
});


final pendingSuggestionsProvider = StreamProvider.autoDispose<int>((ref) {
  if (Firebase.apps.isEmpty || !ref.watch(adminModeProvider)) {
    return Stream.value(0);
  }
  return FirebaseFirestore.instance
      .collection('cantos_sugeridos')
      .where('status', isEqualTo: 'pending')
      .snapshots()
      .map((snap) => snap.docs.length);
});

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (Firebase.apps.isNotEmpty) {
        CloudUserSyncService.initialize(ref);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final iumpCount = ref.watch(hymnsProvider('iump')).when(
      data: (list) => list.length.toString(),
      loading: () => '...',
      error: (e, s) => '490',
    );
    final especialesCount = ref.watch(hymnsProvider('especiales')).when(
      data: (list) => list.length.toString(),
      loading: () => '...',
      error: (e, s) => '870',
    );
    final corosCount = ref.watch(hymnsProvider('coros')).when(
      data: (list) => list.length.toString(),
      loading: () => '...',
      error: (e, s) => '109',
    );
    final favoritesCount = ref.watch(favoritesProvider).length.toString();
    final acordesCount = ref.watch(allHymnsGlobalProvider).when(
      data: (list) => list.where((h) => h.lyrics.contains('[')).length.toString(),
      loading: () => '...',
      error: (e, s) => '0',
    );
    final setlistsCount = ref.watch(setlistsProvider).when(
      data: (list) => list.length.toString(),
      loading: () => '...',
      error: (e, s) => '0',
    );
    final pendingSuggestionsCount = ref.watch(pendingSuggestionsProvider).value ?? 0;

    return Scaffold(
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
          
          // Capa decorativa suave (sin BackdropFilter para no bloquear GPU en Web)
          Positioned.fill(
            child: Container(
              color: Colors.transparent,
            ),
          ),
          
          // Contenido principal
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header (Título e icono)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20.0, 24.0, 20.0, 16.0),
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: () {
                          final count = ref.read(adminTapCountProvider);
                          if (count < 4) {
                            ref.read(adminTapCountProvider.notifier).increment();
                          } else {
                            ref.read(adminTapCountProvider.notifier).reset();
                            _showAdminPasswordPrompt(context, ref);
                          }
                        },
                        child: Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: isDark 
                              ? Colors.white.withValues(alpha: 0.04) 
                              : theme.colorScheme.primary.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: isDark 
                                ? Colors.white.withValues(alpha: 0.08) 
                                : theme.colorScheme.primary.withValues(alpha: 0.12),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.03),
                                blurRadius: 10,
                              )
                            ]
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(17),
                            child: Image.asset(
                              'assets/images/church_logo_clean.png',
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                      ).animate().scale(duration: 400.ms, curve: Curves.easeOutBack),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Himnos & Alabanzas',
                              style: GoogleFonts.outfit(
                                fontSize: 21,
                                fontWeight: FontWeight.bold,
                                color: isDark ? Colors.white : theme.colorScheme.primary,
                                letterSpacing: 0.3,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              'Iglesia Primera San Bernardo',
                              style: GoogleFonts.nunito(
                                fontSize: 13,
                                color: isDark ? Colors.white60 : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.3,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      if (ref.watch(adminModeProvider)) ...[
                        const SizedBox(width: 8),
                        InkWell(
                          onTap: () => context.push('/admin-dashboard'),
                          borderRadius: BorderRadius.circular(16),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.amber.withValues(alpha: isDark ? 0.2 : 0.15),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: Colors.amber, width: 1.2),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.shield_rounded, color: Colors.amber, size: 15),
                                const SizedBox(width: 4),
                                Text(
                                  ref.watch(currentAdminNameProvider) ?? 'Admin',
                                  style: GoogleFonts.outfit(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.amber,
                                  ),
                                ),
                                if (pendingSuggestionsCount > 0) ...[
                                  const SizedBox(width: 5),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEF4444),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      '$pendingSuggestionsCount',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w900,
                                        height: 1.1,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ).animate().shake(delay: 200.ms),
                      ],

                    ],
                  ),
                ),
                
                // Buscador Rápido (sin Hero en StatefulShellRoute para que nunca quede oculto)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24.0, 12.0, 24.0, 24.0),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Container(
                        decoration: BoxDecoration(
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.03),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: TextField(
                          readOnly: true,
                          onTap: () {
                            ref.read(showFavoritesProvider.notifier).setFavorites(false);
                            ref.read(searchQueryProvider.notifier).updateQuery('');
                            ref.read(activeCollectionProvider.notifier).setCollection('all');
                            ref.read(activeCategoryProvider.notifier).setCategory('Todos');
                            context.push('/home/hymns', extra: {'autoFocusSearch': true});
                          },
                          decoration: InputDecoration(
                            hintText: 'Buscar por título, letra o número...',
                            hintStyle: GoogleFonts.nunito(
                              color: isDark ? Colors.white38 : Colors.black38,
                              fontSize: 15,
                            ),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              color: isDark ? Colors.white60 : theme.colorScheme.primary.withValues(alpha: 0.6),
                            ),
                            filled: true,
                            fillColor: isDark 
                              ? Colors.white.withValues(alpha: 0.04) 
                              : Colors.white.withValues(alpha: 0.85),
                            contentPadding: const EdgeInsets.symmetric(vertical: 14.0),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(18.0),
                              borderSide: BorderSide(
                                color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.05),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(18.0),
                              borderSide: BorderSide(
                                color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.05),
                              ),
                            ),
                          ),
                        ),
                    ),
                  ),
                ),

                // Lista de Opciones
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 28.0),
                    decoration: BoxDecoration(
                      color: isDark 
                        ? const Color(0xFF0B1329).withValues(alpha: 0.5) 
                        : Colors.white.withValues(alpha: 0.6),
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(36),
                        topRight: Radius.circular(36),
                      ),
                      border: Border.all(
                        color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.01),
                        width: 1.5,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(36),
                        topRight: Radius.circular(36),
                      ),
                      child: ListView(
                        padding: const EdgeInsets.only(bottom: 120),
                        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                        children: [
                          const GlobalAnnouncementBanner(),
                          if (ref.watch(recentHymnsWithHymnProvider).isNotEmpty) ...[
                            const RecentHymnsSection(),
                            const SizedBox(height: 20),
                          ],
                          _buildMenuItem(
                            context,
                            ref: ref,
                            title: 'Himnario IUMP',
                            subtitle: 'Alabanzas congregacionales',
                            icon: Icons.auto_stories_rounded,
                            iconColor: const Color(0xFF3B82F6),
                            collection: 'iump',
                            counter: iumpCount,
                          ),
                          const SizedBox(height: 16),
                          _buildMenuItem(
                            context,
                            ref: ref,
                            title: 'Alabanzas Especiales',
                            subtitle: 'Oportunidades, Coro Instrumental y Niños',
                            icon: Icons.music_note_rounded,
                            iconColor: const Color(0xFF8B5CF6),
                            collection: 'especiales',
                            counter: especialesCount,
                          ),
                          const SizedBox(height: 16),
                          _buildMenuItem(
                            context,
                            ref: ref,
                            title: 'Coros de Avivamiento',
                            subtitle: 'Coros alegres y de adoración',
                            icon: Icons.favorite_rounded,
                            iconColor: const Color(0xFF10B981),
                            collection: 'coros',
                            counter: corosCount,
                          ),

                          const SizedBox(height: 16),
                          _buildMenuItem(
                            context,
                            ref: ref,
                            title: 'Acordes & Guías',
                            subtitle: 'Cifrado musical para instrumentos',
                            icon: Icons.queue_music_rounded,
                            iconColor: const Color(0xFFF59E0B),
                            collection: 'acordes',
                            counter: acordesCount,
                          ),

                        ],
                      ),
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

  Widget _buildMenuItem(
    BuildContext context, {
    required WidgetRef ref,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color iconColor,
    String? collection,
    bool isFavoritesOnly = false,
    bool isSetlists = false,
    bool isComingSoon = false,
    bool isAbout = false,
    bool isScanner = false,
    bool isQrScanner = false,
    bool isAdminSuggestions = false,
    String? counter,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.08 : 0.02),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Container(
          decoration: BoxDecoration(
            color: isDark
              ? (kIsWeb
                  ? const Color(0xFF1E293B).withValues(alpha: 0.92)
                  : const Color(0xFF162032))
              : (kIsWeb
                  ? Colors.white.withValues(alpha: 0.95)
                  : Colors.white.withValues(alpha: 0.75)),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: isDark
                ? const Color(0xFF2A374D).withValues(alpha: 0.7)
                : Colors.white.withValues(alpha: 0.5),
              width: 1.2,
            ),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: isComingSoon 
                ? () => _showComingSoon(context)
                : isScanner
                  ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HymnScannerScreen()))
                  : () {
                      if (isSetlists) {
                        context.push('/setlists');
                        return;
                      }
                      if (isFavoritesOnly) {
                        ref.read(showFavoritesProvider.notifier).setFavorites(true);
                      } else {
                        ref.read(activeCollectionProvider.notifier).setCollection(collection!);
                        ref.read(showFavoritesProvider.notifier).setFavorites(false);
                      }
                      ref.read(searchQueryProvider.notifier).updateQuery('');
                      ref.read(activeCategoryProvider.notifier).setCategory('Todos');
                      context.push('/home/hymns');
                    },
              borderRadius: BorderRadius.circular(24),
              splashColor: iconColor.withValues(alpha: 0.1),
              highlightColor: iconColor.withValues(alpha: 0.05),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Row(
                  children: [
                    // Icono con gradiente de fondo
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            iconColor.withValues(alpha: isDark ? 0.25 : 0.15),
                            iconColor.withValues(alpha: isDark ? 0.08 : 0.04),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: iconColor.withValues(alpha: isDark ? 0.2 : 0.15),
                          width: 1,
                          ),
                        ),
                        child: Icon(icon, color: iconColor, size: 26),
                      ),
                      const SizedBox(width: 16),
                      // Textos del Menú
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: GoogleFonts.outfit(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                                color: theme.colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              subtitle,
                              style: GoogleFonts.nunito(
                                fontSize: 13,
                                color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Contador de cantos (Pill badge)
                      if (counter != null) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: iconColor.withValues(alpha: isDark ? 0.15 : 0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: iconColor.withValues(alpha: isDark ? 0.25 : 0.15),
                              width: 1,
                            ),
                          ),
                          child: Text(
                            counter,
                            style: GoogleFonts.outfit(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: isDark ? iconColor.withValues(alpha: 0.9) : iconColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      // Flecha indicadora
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.03),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.arrow_forward_ios_rounded, 
                          color: isDark ? Colors.white38 : Colors.black26, 
                          size: 12
                        ),
                      ),
                   ],
                 ),
               ),
             ),
           ),
         ),
       ),
     );
  }

  void _showComingSoon(BuildContext context) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.info_outline, color: Colors.white),
            const SizedBox(width: 10),
            Text(
              'Próximamente disponible en futuras versiones.',
              style: GoogleFonts.nunito(fontWeight: FontWeight.w600),
            ),
          ],
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        backgroundColor: const Color(0xFF1E293B),
      ),
    );
  }

  void _showAdminPasswordPrompt(BuildContext context, WidgetRef ref) {
    final adminMode = ref.read(adminModeProvider);
    final activeAdminName = ref.read(currentAdminNameProvider) ?? 'Administrador';
    if (adminMode) {
      showDialog(
        context: context,
        builder: (context) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
            title: Row(
              children: [
                const Icon(Icons.shield_rounded, color: Colors.amber, size: 24),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Sesión Activa: $activeAdminName',
                    style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18),
                  ),
                ),
              ],
            ),
            content: Text(
              'Actualmente tienes sesión iniciada como $activeAdminName.\n\n¿Deseas cerrar sesión para cambiar de perfil de administración o continuar trabajando?',
              style: GoogleFonts.nunito(fontSize: 15),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text('Continuar', style: GoogleFonts.nunito()),
              ),
              ElevatedButton.icon(
                icon: const Icon(Icons.logout_rounded, size: 16),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFEF4444),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () async {
                  await ref.read(adminModeProvider.notifier).deactivate();
                  if (!context.mounted) return;
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Sesión de administrador cerrada', style: GoogleFonts.nunito()),
                      behavior: SnackBarBehavior.floating,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  );
                },
                label: Text('Cerrar Sesión', style: GoogleFonts.nunito(fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      );
      return;
    }

    showDialog(
      context: context,
      builder: (context) => const _AdminLoginDialog(),
    );
  }

  void _showMissionInfoDialog(BuildContext context, bool isDark, ThemeData theme) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
          contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Logotipos (Iglesia Local a la izquierda, Misión a la derecha)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Logo de la Iglesia Local (A la izquierda)
                  Container(
                    padding: const EdgeInsets.all(12),
                    height: 130,
                    width: 130,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.05),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: ClipOval(
                      child: Image.asset(
                        'assets/images/church_logo_clean.png',
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  // Logo de la Misión (A la derecha)
                  Container(
                    padding: const EdgeInsets.all(12),
                    height: 130,
                    width: 130,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.05),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: ClipOval(
                      child: Image.asset(
                        'assets/images/mission_logo_v3.png',
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              // Nombres
              Text(
                'Iglesia Unida\nMetodista Pentecostal',
                textAlign: TextAlign.center,
                style: GoogleFonts.outfit(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : theme.colorScheme.primary,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Iglesia Primera San Bernardo',
                textAlign: TextAlign.center,
                style: GoogleFonts.outfit(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.grey[800],
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Nuestra congregación local es miembro activo de esta honorable misión nacional, consagrados a la adoración y evangelización.',
                textAlign: TextAlign.center,
                style: GoogleFonts.nunito(
                  fontSize: 14,
                  color: isDark ? Colors.white70 : Colors.grey[700],
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 24),
              // Botón Canal de YouTube
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFFF0000), // Rojo YouTube
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(50),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  elevation: 2,
                ),
                icon: const Icon(Icons.play_circle_fill_rounded, size: 22),
                label: Text(
                  'Ver Canal de YouTube',
                  style: GoogleFonts.nunito(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
                onPressed: () async {
                  final url = Uri.parse('https://www.youtube.com/@primeradesanbernardo');
                  try {
                    final launched = await launchUrl(url, mode: LaunchMode.externalApplication);
                    if (!launched) {
                      await launchUrl(url, mode: LaunchMode.platformDefault);
                    }
                  } catch (e) {
                    await launchUrl(url, mode: LaunchMode.platformDefault);
                  }
                },
              ),
              const Divider(height: 32),
              Text(
                'Desarrollado por David Trureo Ahumada',
                style: GoogleFonts.outfit(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white70 : Colors.grey[800],
                ),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(
                  'Cerrar',
                  style: GoogleFonts.nunito(
                    color: isDark ? Colors.white60 : Colors.grey[600],
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _AdminLoginDialog extends ConsumerStatefulWidget {
  const _AdminLoginDialog();

  @override
  ConsumerState<_AdminLoginDialog> createState() => _AdminLoginDialogState();
}

class _AdminLoginDialogState extends ConsumerState<_AdminLoginDialog> {
  String? _selectedProfileId; // 'david', 'mariapaz', 'master'
  final _inputController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _isLoading = false;
  String? _errorMessage;
  bool _obscureText = true;

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_formKey.currentState != null && !_formKey.currentState!.validate()) return;
    
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final input = _inputController.text.trim();
    bool success = false;
    String profileName = '';

    if (_selectedProfileId == 'david') {
      profileName = 'David';
      success = await ref.read(adminModeProvider.notifier).verifyAndActivateProfile(
        profileId: 'david',
        pinOrPassword: input,
      );
    } else if (_selectedProfileId == 'mariapaz') {
      profileName = 'María Paz';
      success = await ref.read(adminModeProvider.notifier).verifyAndActivateProfile(
        profileId: 'mariapaz',
        pinOrPassword: input,
      );
    } else {
      profileName = 'Administrador General';
      success = await ref.read(adminModeProvider.notifier).verifyAndActivate(input);
    }

    if (!mounted) return;

    if (success) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle_rounded, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '¡Bienvenido(a), $profileName! Sesión de administración activa.',
                  style: GoogleFonts.nunito(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
    } else {
      setState(() {
        _isLoading = false;
        _errorMessage = _selectedProfileId == 'master'
            ? 'Contraseña maestra incorrecta.'
            : 'PIN o contraseña incorrecta para $profileName.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context);

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
      contentPadding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: isDark ? 0.2 : 0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.shield_rounded, color: Colors.amber, size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _selectedProfileId == null
                      ? 'Acceso Administrador'
                      : (_selectedProfileId == 'david'
                          ? 'Perfil: David'
                          : (_selectedProfileId == 'mariapaz'
                              ? 'Perfil: María Paz'
                              : 'Contraseña Maestra')),
                  style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18),
                ),
                Text(
                  _selectedProfileId == null
                      ? 'Selecciona tu cuenta de auditoría'
                      : 'Ingresa tu clave de acceso',
                  style: GoogleFonts.nunito(
                    fontSize: 12,
                    color: isDark ? Colors.white60 : Colors.grey[600],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      content: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: _selectedProfileId == null
            ? _buildProfileSelector(isDark, theme)
            : _buildPinInputForm(isDark, theme),
      ),
    );
  }

  Widget _buildProfileSelector(bool isDark, ThemeData theme) {
    return Column(
      key: const ValueKey('selector_step'),
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 12),
        // Perfil David
        _buildProfileTile(
          name: 'David',
          role: 'Administrador General',
          icon: Icons.security_rounded,
          accentColor: const Color(0xFF2563EB),
          isDark: isDark,
          onTap: () {
            setState(() {
              _selectedProfileId = 'david';
              _errorMessage = null;
              _inputController.clear();
            });
          },
        ),
        const SizedBox(height: 12),
        // Perfil María Paz
        _buildProfileTile(
          name: 'María Paz',
          role: 'Administradora / Auditora',
          icon: Icons.verified_user_rounded,
          accentColor: const Color(0xFF9333EA),
          isDark: isDark,
          onTap: () {
            setState(() {
              _selectedProfileId = 'mariapaz';
              _errorMessage = null;
              _inputController.clear();
            });
          },
        ),
        const SizedBox(height: 16),
        // Opción contraseña general
        TextButton.icon(
          onPressed: () {
            setState(() {
              _selectedProfileId = 'master';
              _errorMessage = null;
              _inputController.clear();
            });
          },
          icon: const Icon(Icons.key_rounded, size: 16),
          label: Text(
            'Ingresar con contraseña general',
            style: GoogleFonts.nunito(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('Cancelar', style: GoogleFonts.nunito()),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildProfileTile({
    required String name,
    required String role,
    required IconData icon,
    required Color accentColor,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: accentColor.withValues(alpha: isDark ? 0.12 : 0.08),
          border: Border.all(
            color: accentColor.withValues(alpha: isDark ? 0.35 : 0.25),
            width: 1.2,
          ),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: accentColor.withValues(alpha: isDark ? 0.25 : 0.2),
              child: Icon(icon, color: accentColor, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: GoogleFonts.outfit(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  Text(
                    role,
                    style: GoogleFonts.nunito(
                      fontSize: 12,
                      color: isDark ? Colors.white60 : Colors.grey[600],
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: accentColor),
          ],
        ),
      ),
    );
  }

  Widget _buildPinInputForm(bool isDark, ThemeData theme) {
    final isDavid = _selectedProfileId == 'david';
    final isMariaPaz = _selectedProfileId == 'mariapaz';
    final profileColor = isDavid
        ? const Color(0xFF2563EB)
        : (isMariaPaz ? const Color(0xFF9333EA) : Colors.amber.shade800);

    return Form(
      key: _formKey,
      child: Column(
        key: const ValueKey('input_step'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 12),
          Text(
            isDavid
                ? 'Ingresa tu PIN (1946) o tu contraseña de administrador:'
                : (isMariaPaz
                    ? 'Ingresa tu PIN (0502) o tu contraseña de auditora:'
                    : 'Ingresa la contraseña maestra:'),
            style: GoogleFonts.nunito(
              fontSize: 14,
              color: isDark ? Colors.white70 : Colors.grey[700],
            ),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _inputController,
            obscureText: _obscureText,
            autofocus: true,
            keyboardType: (_selectedProfileId != 'master') ? TextInputType.text : TextInputType.text,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: (_selectedProfileId != 'master') ? 'PIN o Contraseña' : 'Contraseña',
              labelStyle: GoogleFonts.nunito(),
              prefixIcon: Icon(Icons.lock_outline_rounded, color: profileColor),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscureText ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                  size: 20,
                ),
                onPressed: () => setState(() => _obscureText = !_obscureText),
              ),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: profileColor, width: 2),
              ),
            ),
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Ingresa tu clave' : null,
          ),
          if (_errorMessage != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFEF4444).withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline_rounded, color: Color(0xFFEF4444), size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _errorMessage!,
                      style: GoogleFonts.nunito(
                        color: const Color(0xFFEF4444),
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _isLoading
                    ? null
                    : () {
                        setState(() {
                          _selectedProfileId = null;
                          _errorMessage = null;
                          _inputController.clear();
                        });
                      },
                child: Text('Volver', style: GoogleFonts.nunito()),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: profileColor,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                ),
                onPressed: _isLoading ? null : _submit,
                child: _isLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text(
                        'Ingresar',
                        style: GoogleFonts.nunito(fontWeight: FontWeight.bold),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}


