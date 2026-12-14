import 'dart:convert';
import 'dart:ui' as dart_ui;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';

import '../domain/hymn.dart';
import 'hymn_list_screen.dart';
import '../../../core/services/global_banner_service.dart';

FirebaseFirestore? _safeFirestore() {
  try {
    if (Firebase.apps.isNotEmpty) {
      return FirebaseFirestore.instance;
    }
  } catch (_) {}
  return null;
}

class AdminDashboardScreen extends ConsumerStatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  ConsumerState<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends ConsumerState<AdminDashboardScreen> {
  String _appVersion = 'Cargando...';

  @override
  void initState() {
    super.initState();
    _loadAppVersion();
  }

  Future<void> _loadAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() {
        _appVersion = info.buildNumber.isNotEmpty
            ? '${info.version} (build ${info.buildNumber})'
            : info.version;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _appVersion = '1.0.87+125';
      });
    }
  }

  Future<void> _exportCatalogBackup(BuildContext context, List<Hymn> hymns) async {
    try {
      final catalogData = hymns.map((h) => h.toJson()).toList();
      final now = DateTime.now();
      final dateStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final jsonString = const JsonEncoder.withIndent('  ').convert({
        'version': '1.0',
        'exportDate': now.toIso8601String(),
        'totalHymns': hymns.length,
        'hymns': catalogData,
      });

      final bytes = utf8.encode(jsonString);
      final fileName = 'respaldo_himnario_$dateStr.json';

      final xFile = XFile.fromData(
        Uint8List.fromList(bytes),
        name: fileName,
        mimeType: 'application/json',
      );

      final box = context.findRenderObject() as RenderBox?;
      final originRect = box != null ? (box.localToGlobal(Offset.zero) & box.size) : null;

      await Share.shareXFiles(
        [xFile],
        text: 'Respaldo Completo Oficial del Himnario ($dateStr) - ${hymns.length} cantos',
        subject: 'Respaldo Himnario $dateStr',
        sharePositionOrigin: originRect,
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al exportar respaldo: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _confirmLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text(
            'Cerrar sesión de Administrador',
            style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
          ),
          content: Text(
            '¿Deseas salir del Modo Administrador? Las opciones de gestión quedarán ocultas hasta que vuelvas a iniciar sesión.',
            style: GoogleFonts.nunito(fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.redAccent,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Cerrar sesión'),
            ),
          ],
        );
      },
    );

    if (confirmed == true && mounted) {
      await ref.read(adminModeProvider.notifier).deactivate();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sesión de Administrador cerrada correctamente.'),
          backgroundColor: Colors.indigo,
        ),
      );
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/home');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = ref.watch(adminModeProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final iumpList = ref.watch(hymnsProvider('iump')).value ?? [];
    final espList = ref.watch(hymnsProvider('especiales')).value ?? [];
    final corosList = ref.watch(hymnsProvider('coros')).value ?? [];
    final allHymns = ref.watch(allHymnsGlobalProvider).value ?? [];
    final acordesCount = allHymns.where((h) => h.lyrics.contains('[')).length;
    final totalHymns = iumpList.length + espList.length + corosList.length;

    // Métricas de Auditoría y Revisión de Cantos
    final reviewedCount = allHymns.where((h) => h.isReviewed).length;
    final pendingCount = allHymns.length - reviewedCount;
    final reviewProgress = allHymns.isNotEmpty ? (reviewedCount / allHymns.length) : 0.0;
    final davidReviewedCount = allHymns.where((h) => h.isReviewed && h.reviewedBy?.toLowerCase() == 'david').length;
    final mariaPazReviewedCount = allHymns.where((h) => h.isReviewed && (h.reviewedBy?.toLowerCase().contains('maría') == true || h.reviewedBy?.toLowerCase().contains('maria') == true)).length;

    // Métricas de Almacenamiento y Formatos
    final cloudStorageAudios = allHymns.where((h) => h.audioUrl.isNotEmpty && !h.audioUrl.contains('youtube') && !h.audioUrl.contains('youtu.be')).length;
    final youtubeAudios = allHymns.where((h) => h.audioUrl.contains('youtube') || h.audioUrl.contains('youtu.be')).length;
    final sheetMusicCount = allHymns.fold<int>(0, (acc, h) => acc + h.sheetMusicUrls.length);

    // Estimación técnica para Plan Spark (100% Gratis $0.00):
    // Firestore: ~2.5 KB por documento
    final firestoreUsedMB = (allHymns.length * 2.5) / 1024.0;
    final firestoreFreeMB = (1024.0 - firestoreUsedMB).clamp(0.0, 1024.0);
    // Cloud Storage: audios directos (~1.3 MB) + PDFs partituras (~0.4 MB)
    final storageUsedMB = (cloudStorageAudios * 1.3) + (sheetMusicCount * 0.4);
    final storageFreeMB = (5120.0 - storageUsedMB).clamp(0.0, 5120.0);

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.shield_rounded, color: Colors.amber, size: 22),
            const SizedBox(width: 8),
            Text(
              'Panel de Control Oficial',
              style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 19),
            ),
          ],
        ),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          if (isAdmin)
            IconButton(
              tooltip: 'Cerrar sesión de Administrador',
              icon: const Icon(Icons.logout_rounded, color: Colors.redAccent),
              onPressed: _confirmLogout,
            ),
        ],
        flexibleSpace: ClipRect(
          child: BackdropFilter(
            filter: dart_ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            child: Container(
              color: isDark
                  ? Colors.black.withValues(alpha: 0.35)
                  : Colors.white.withValues(alpha: 0.4),
            ),
          ),
        ),
      ),
      extendBodyBehindAppBar: true,
      body: Stack(
        children: [
          // Auroras decorativas doradas / cian
          Positioned(
            top: -120,
            right: -80,
            child: Container(
              width: 320,
              height: 320,
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: isDark ? 0.16 : 0.10),
                shape: BoxShape.circle,
              ),
            ),
          ),
          Positioned(
            bottom: -100,
            left: -80,
            child: Container(
              width: 280,
              height: 280,
              decoration: BoxDecoration(
                color: const Color(0xFF0EA5E9).withValues(alpha: isDark ? 0.14 : 0.08),
                shape: BoxShape.circle,
              ),
            ),
          ),
          SafeArea(
            child: !isAdmin
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.lock_rounded, size: 54, color: Colors.amber),
                          const SizedBox(height: 16),
                          Text(
                            'Acceso Restringido',
                            style: GoogleFonts.outfit(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Inicia sesión con la cuenta oficial admin@himnario.com para acceder al Centro de Control.',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.nunito(
                              fontSize: 14,
                              color: isDark ? Colors.white70 : Colors.black54,
                            ),
                          ),
                          const SizedBox(height: 20),
                          ElevatedButton.icon(
                            onPressed: () {
                              if (context.canPop()) {
                                context.pop();
                              } else {
                                context.go('/home');
                              }
                            },
                            icon: const Icon(Icons.arrow_back_rounded),
                            label: const Text('Volver al Inicio'),
                          ),
                        ],
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, viewportConstraints) {
                      final isDesktop = viewportConstraints.maxWidth >= 960;
                      final horizontalPad = isDesktop ? 32.0 : 18.0;

                      Widget sectionBlock(String title, Widget child) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              style: GoogleFonts.outfit(
                                fontSize: isDesktop ? 16.5 : 17,
                                fontWeight: FontWeight.bold,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                            const SizedBox(height: 12),
                            child,
                          ],
                        );
                      }

                      void openAuditFilter(String reviewFilter) {
                        ref.read(fromAdminNavigationProvider.notifier).setFromAdmin(true);
                        ref.read(activeCollectionProvider.notifier).setCollection('all');
                        ref.read(showFavoritesProvider.notifier).setFavorites(false);
                        ref.read(searchQueryProvider.notifier).updateQuery('');
                        ref.read(activeCategoryProvider.notifier).setCategory('Todos');
                        ref.read(adminReviewFilterProvider.notifier).setFilter(reviewFilter);
                        context.go('/home/hymns');
                      }

                      final auditBlock = sectionBlock(
                        'Auditoría y Verificación de Cantos',
                        _AuditProgressSection(
                          isDark: isDark,
                          reviewedCount: reviewedCount,
                          pendingCount: pendingCount,
                          totalCount: allHymns.length,
                          progress: reviewProgress,
                          davidCount: davidReviewedCount,
                          mariaPazCount: mariaPazReviewedCount,
                          onSelectFilter: openAuditFilter,
                        ),
                      );

                      final storageBlock = sectionBlock(
                        'Capacidad y Almacenamiento en la Nube',
                        _StorageCapacitySection(
                          isDark: isDark,
                          firestoreUsedMB: firestoreUsedMB,
                          firestoreFreeMB: firestoreFreeMB,
                          storageUsedMB: storageUsedMB,
                          storageFreeMB: storageFreeMB,
                          cloudStorageAudios: cloudStorageAudios,
                          youtubeAudios: youtubeAudios,
                          sheetMusicCount: sheetMusicCount,
                          totalHymns: allHymns.length,
                        ),
                      );

                      final backupsBlock = sectionBlock(
                        'Seguridad y Copias de Seguridad',
                        _BackupsSecuritySection(
                          isDark: isDark,
                          totalHymns: allHymns.length,
                          onExportBackup: () => _exportCatalogBackup(context, allHymns),
                        ),
                      );

                      final bannerBlock = sectionBlock(
                        'Comunicación y Aviso Global',
                        _GlobalBannerControlSection(isDark: isDark),
                      );

                      final contentBlock = sectionBlock(
                        'Gestión de Contenido y Cantos',
                        _ContentManagementSection(
                          isDark: isDark,
                          acordesCount: acordesCount,
                          totalHymns: totalHymns,
                        ),
                      );

                      final devicesBlock = sectionBlock(
                        'Dispositivos e Infraestructura',
                        _DevicesManagementSection(isDark: isDark),
                      );

                      return Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: isDesktop ? 1380 : 960,
                          ),
                          child: ListView(
                            padding: EdgeInsets.fromLTRB(
                              horizontalPad,
                              14,
                              horizontalPad,
                              40,
                            ),
                            children: [
                              // Encabezado + Estado del Plan (lado a lado en escritorio)
                              if (isDesktop)
                                IntrinsicHeight(
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        flex: 2,
                                        child: _AdminHeaderCard(
                                          isDark: isDark,
                                          appVersion: _appVersion,
                                        ),
                                      ),
                                      const SizedBox(width: 20),
                                      Expanded(
                                        flex: 3,
                                        child: _FreePlanSparkBanner(isDark: isDark),
                                      ),
                                    ],
                                  ),
                                )
                              else ...[
                                _AdminHeaderCard(
                                  isDark: isDark,
                                  appVersion: _appVersion,
                                ),
                                const SizedBox(height: 16),
                                _FreePlanSparkBanner(isDark: isDark),
                              ],
                              const SizedBox(height: 22),

                              // KPIs en Vivo (ancho completo: 4 columnas en escritorio, 2 en móvil)
                              sectionBlock(
                                'Pulso del Himnario en Tiempo Real',
                                _LiveKpiGrid(
                                  isDark: isDark,
                                  totalHymns: totalHymns,
                                  iumpCount: iumpList.length,
                                  espCount: espList.length,
                                  corosCount: corosList.length,
                                  acordesCount: acordesCount,
                                ),
                              ),
                              const SizedBox(height: 24),

                              // Tablero Bento de 2 columnas en Escritorio / iPad horizontal
                              if (isDesktop)
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          auditBlock,
                                          const SizedBox(height: 24),
                                          backupsBlock,
                                          const SizedBox(height: 24),
                                          devicesBlock,
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 24),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.stretch,
                                        children: [
                                          storageBlock,
                                          const SizedBox(height: 24),
                                          bannerBlock,
                                          const SizedBox(height: 24),
                                          contentBlock,
                                        ],
                                      ),
                                    ),
                                  ],
                                )
                              else ...[
                                auditBlock,
                                const SizedBox(height: 22),
                                storageBlock,
                                const SizedBox(height: 22),
                                backupsBlock,
                                const SizedBox(height: 22),
                                bannerBlock,
                                const SizedBox(height: 22),
                                contentBlock,
                                const SizedBox(height: 22),
                                devicesBlock,
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _AdminHeaderCard extends ConsumerWidget {
  final bool isDark;
  final String appVersion;

  const _AdminHeaderCard({
    required this.isDark,
    required this.appVersion,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeAdminName = ref.watch(currentAdminNameProvider) ?? 'Administrador';
    final currentUser = Firebase.apps.isNotEmpty ? FirebaseAuth.instance.currentUser : null;
    final isDavid = activeAdminName == 'David';
    final isMariaPaz = activeAdminName == 'María Paz';
    final accentColor = isDavid
        ? const Color(0xFF2563EB)
        : (isMariaPaz ? const Color(0xFF9333EA) : const Color(0xFFF59E0B));
    final role = isDavid
        ? 'Administrador General'
        : (isMariaPaz ? 'Administradora / Auditora' : 'Administrador Oficial');
    final email = currentUser?.email ?? (isDavid ? 'david@himnario.com' : (isMariaPaz ? 'mariapaz@himnario.com' : 'admin@himnario.com'));

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [const Color(0xFF1E293B), const Color(0xFF0F172A)]
              : [Colors.white, const Color(0xFFF1F5F9)],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.35),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: accentColor.withValues(alpha: 0.08),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isDavid
                  ? Icons.admin_panel_settings_rounded
                  : (isMariaPaz ? Icons.verified_user_rounded : Icons.shield_rounded),
              color: accentColor,
              size: 32,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        activeAdminName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.outfit(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        'ACTIVO',
                        style: GoogleFonts.outfit(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF10B981),
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  role,
                  style: GoogleFonts.nunito(
                    fontSize: 13,
                    color: accentColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  email,
                  style: GoogleFonts.nunito(
                    fontSize: 12,
                    color: isDark ? Colors.white70 : Colors.black54,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Versión de la app: $appVersion',
                  style: GoogleFonts.nunito(
                    fontSize: 11,
                    color: isDark ? Colors.white54 : Colors.black45,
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

class _LiveKpiGrid extends ConsumerWidget {
  final bool isDark;
  final int totalHymns;
  final int iumpCount;
  final int espCount;
  final int corosCount;
  final int acordesCount;

  const _LiveKpiGrid({
    required this.isDark,
    required this.totalHymns,
    required this.iumpCount,
    required this.espCount,
    required this.corosCount,
    required this.acordesCount,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final firestore = _safeFirestore();
    final installsRef = firestore?.collection('device_installs');
    final now = DateTime.now();
    final cutoff = Timestamp.fromDate(now.subtract(const Duration(days: 30)));
    final weekCutoff = Timestamp.fromDate(now.subtract(const Duration(days: 7)));
    final weeklyNewUsersFuture = installsRef
        ?.where('firstSeenAt', isGreaterThanOrEqualTo: weekCutoff)
        .count()
        .get();

    return FutureBuilder<AggregateQuerySnapshot>(
      future: weeklyNewUsersFuture,
      builder: (context, weeklySnap) {
        final weeklyNewCount = weeklySnap.hasData ? (weeklySnap.data!.count ?? 0) : 0;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 600;
                final isDesktop = constraints.maxWidth >= 960;
                return GridView(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: isWide ? 4 : 2,
                    crossAxisSpacing: isDesktop ? 16 : 12,
                    mainAxisSpacing: isDesktop ? 16 : 12,
                    mainAxisExtent: isDesktop ? 138 : (isWide ? 134 : 132),
                  ),
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    // KPI 1: Sugerencias Pendientes
                    StreamBuilder<QuerySnapshot>(
                      stream: firestore
                          ?.collection('cantos_sugeridos')
                          .where('status', isEqualTo: 'pending')
                          .snapshots(),
                      builder: (context, snapshot) {
                        final count = snapshot.hasData ? snapshot.data!.docs.length : 0;
                        return _KpiCard(
                          isDark: isDark,
                          title: 'Sugerencias IA',
                          value: count.toString(),
                          subtitle: count == 0 ? 'Al día (0 pendientes)' : 'Requieren revisión',
                          icon: Icons.mark_email_unread_rounded,
                          color: count > 0 ? const Color(0xFFF59E0B) : const Color(0xFF10B981),
                          onTap: () => context.push('/admin-suggestions'),
                        );
                      },
                    ),

                    // KPI 2: Dispositivos Instalados
                    FutureBuilder<AggregateQuerySnapshot>(
                      future: installsRef?.count().get(),
                      builder: (context, snapshot) {
                        final count = snapshot.hasData ? snapshot.data!.count ?? 0 : 0;
                        return _KpiCard(
                          isDark: isDark,
                          title: 'Instalaciones',
                          value: count.toString(),
                          subtitle: weeklyNewCount > 0
                              ? '+$weeklyNewCount esta semana'
                              : 'Dispositivos registrados',
                          icon: Icons.devices_rounded,
                          color: const Color(0xFF0EA5E9),
                          onTap: () => context.push('/admin-devices?filter=all'),
                        );
                      },
                    ),

                    // KPI 3: Activos en 30 días
                    FutureBuilder<AggregateQuerySnapshot>(
                      future: installsRef
                          ?.where('installStatus', isEqualTo: 'active')
                          .where('lastSeenAt', isGreaterThanOrEqualTo: cutoff)
                          .count()
                          .get(),
                      builder: (context, snapshot) {
                        final count = snapshot.hasData ? snapshot.data!.count ?? 0 : 0;
                        return _KpiCard(
                          isDark: isDark,
                          title: 'Activos (30d)',
                          value: count.toString(),
                          subtitle: 'Uso reciente en el mes',
                          icon: Icons.bolt_rounded,
                          color: const Color(0xFF10B981),
                          onTap: () => context.push('/admin-devices?filter=active'),
                        );
                      },
                    ),

                    // KPI 4: Total de Cantos en Base de Datos (Auditoría Ejecutiva)
                    _KpiCard(
                      isDark: isDark,
                      title: 'Repertorio Total',
                      value: totalHymns > 0 ? totalHymns.toString() : '2.989',
                      subtitle: 'IUMP + Especiales + Coros',
                      icon: Icons.library_music_rounded,
                      color: const Color(0xFF8B5CF6),
                      onTap: () => _showCatalogBreakdownSheet(
                        context: context,
                        ref: ref,
                        isDark: isDark,
                        totalHymns: totalHymns,
                        iumpCount: iumpCount,
                        espCount: espCount,
                        corosCount: corosCount,
                        acordesCount: acordesCount,
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            _WeeklyNewUsersBanner(
              isDark: isDark,
              weeklyNewCount: weeklyNewCount,
              isLoading: weeklySnap.connectionState == ConnectionState.waiting && !weeklySnap.hasData,
              onTap: () => context.push('/admin-devices?filter=all'),
            ),
          ],
        );
      },
    );
  }
}

class _WeeklyNewUsersBanner extends StatelessWidget {
  final bool isDark;
  final int weeklyNewCount;
  final bool isLoading;
  final VoidCallback onTap;

  const _WeeklyNewUsersBanner({
    required this.isDark,
    required this.weeklyNewCount,
    required this.isLoading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final hasGrowth = weeklyNewCount > 0;
    final accent = hasGrowth ? const Color(0xFF10B981) : const Color(0xFF0EA5E9);
    final headline = isLoading
        ? 'Calculando nuevos usuarios de esta semana...'
        : (weeklyNewCount == 1
            ? 'Esta semana se sumó 1 nuevo usuario'
            : 'Esta semana se sumaron $weeklyNewCount nuevos usuarios');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: isDark
                  ? [
                      accent.withValues(alpha: hasGrowth ? 0.16 : 0.08),
                      const Color(0xFF1E293B).withValues(alpha: 0.72),
                    ]
                  : [
                      accent.withValues(alpha: hasGrowth ? 0.12 : 0.06),
                      Colors.white,
                    ],
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: accent.withValues(alpha: isDark ? 0.34 : 0.25),
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  hasGrowth ? Icons.trending_up_rounded : Icons.group_add_rounded,
                  color: accent,
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      headline,
                      style: GoogleFonts.outfit(
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    Text(
                      'Nuevas instalaciones registradas en los últimos 7 días',
                      style: GoogleFonts.nunito(
                        fontSize: 11.5,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
              if (!isLoading && hasGrowth) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '+$weeklyNewCount',
                    style: GoogleFonts.outfit(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 6),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: isDark ? Colors.white38 : Colors.black38,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  final bool isDark;
  final String title;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _KpiCard({
    required this.isDark,
    required this.title,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.1)
                : Colors.black.withValues(alpha: 0.06),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, color: color, size: 18),
                ),
                Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 11,
                  color: isDark ? Colors.white30 : Colors.black26,
                ),
              ],
            ),
            const Spacer(),
            Text(
              value,
              style: GoogleFonts.outfit(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : Colors.black87,
                height: 1.1,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.outfit(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.nunito(
                fontSize: 11,
                color: isDark ? Colors.white54 : Colors.black45,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

void _showCatalogBreakdownSheet({
  required BuildContext context,
  required WidgetRef ref,
  required bool isDark,
  required int totalHymns,
  required int iumpCount,
  required int espCount,
  required int corosCount,
  required int acordesCount,
}) {
  showModalBottomSheet(
    context: context,
    backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    isScrollControlled: true,
    builder: (ctx) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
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
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF8B5CF6).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.library_music_rounded, color: Color(0xFF8B5CF6), size: 26),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Desglose del Catálogo Oficial',
                          style: GoogleFonts.outfit(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                        Text(
                          '$totalHymns cantos en el repertorio activo',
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
              Text(
                'Colecciones en la Base de Datos',
                style: GoogleFonts.outfit(
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
              const SizedBox(height: 10),
              _CollectionBreakdownTile(
                icon: Icons.menu_book_rounded,
                iconColor: const Color(0xFF38BDF8),
                title: 'Himnos Oficiales IUMP',
                count: iumpCount,
                isDark: isDark,
                onExplore: () {
                  Navigator.pop(ctx);
                  ref.read(fromAdminNavigationProvider.notifier).setFromAdmin(true);
                  ref.read(activeCollectionProvider.notifier).setCollection('iump');
                  ref.read(showFavoritesProvider.notifier).setFavorites(false);
                  ref.read(searchQueryProvider.notifier).updateQuery('');
                  ref.read(activeCategoryProvider.notifier).setCategory('Todos');
                  context.go('/home/hymns');
                },
              ),
              const SizedBox(height: 8),
              _CollectionBreakdownTile(
                icon: Icons.auto_awesome_rounded,
                iconColor: const Color(0xFFF59E0B),
                title: 'Cantos Especiales',
                count: espCount,
                isDark: isDark,
                onExplore: () {
                  Navigator.pop(ctx);
                  ref.read(fromAdminNavigationProvider.notifier).setFromAdmin(true);
                  ref.read(activeCollectionProvider.notifier).setCollection('especiales');
                  ref.read(showFavoritesProvider.notifier).setFavorites(false);
                  ref.read(searchQueryProvider.notifier).updateQuery('');
                  ref.read(activeCategoryProvider.notifier).setCategory('Todos');
                  context.go('/home/hymns');
                },
              ),
              const SizedBox(height: 8),
              _CollectionBreakdownTile(
                icon: Icons.local_fire_department_rounded,
                iconColor: const Color(0xFFEF4444),
                title: 'Coros Pentecostales y Adoración',
                count: corosCount,
                isDark: isDark,
                onExplore: () {
                  Navigator.pop(ctx);
                  ref.read(fromAdminNavigationProvider.notifier).setFromAdmin(true);
                  ref.read(activeCollectionProvider.notifier).setCollection('coros');
                  ref.read(showFavoritesProvider.notifier).setFavorites(false);
                  ref.read(searchQueryProvider.notifier).updateQuery('');
                  ref.read(activeCategoryProvider.notifier).setCategory('Todos');
                  context.go('/home/hymns');
                },
              ),
              const SizedBox(height: 16),
              Text(
                'Auditoría Musical de Acordes',
                style: GoogleFonts.outfit(
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white.withValues(alpha: 0.05) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.music_note_rounded, color: Color(0xFF10B981), size: 24),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$acordesCount cantos con acordes musicales',
                            style: GoogleFonts.outfit(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                          Text(
                            '${totalHymns - acordesCount} cantos pendientes de cifrar',
                            style: GoogleFonts.nunito(
                              fontSize: 12,
                              color: isDark ? Colors.white54 : Colors.black45,
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        ref.read(fromAdminNavigationProvider.notifier).setFromAdmin(true);
                        ref.read(activeCollectionProvider.notifier).setCollection('acordes');
                        ref.read(showFavoritesProvider.notifier).setFavorites(false);
                        ref.read(searchQueryProvider.notifier).updateQuery('');
                        ref.read(activeCategoryProvider.notifier).setCategory('Todos');
                        context.go('/home/hymns');
                      },
                      child: const Text('Ver acordes'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF8B5CF6),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    ref.read(fromAdminNavigationProvider.notifier).setFromAdmin(true);
                    ref.read(activeCollectionProvider.notifier).setCollection('all');
                    ref.read(showFavoritesProvider.notifier).setFavorites(false);
                    ref.read(searchQueryProvider.notifier).updateQuery('');
                    ref.read(activeCategoryProvider.notifier).setCategory('Todos');
                    context.go('/home/hymns');
                  },
                  icon: const Icon(Icons.format_list_bulleted_rounded),
                  label: const Text('Explorar Catálogo Completo'),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _CollectionBreakdownTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final int count;
  final bool isDark;
  final VoidCallback onExplore;

  const _CollectionBreakdownTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.count,
    required this.isDark,
    required this.onExplore,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.05),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: iconColor, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.outfit(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                Text(
                  '$count cantos disponibles',
                  style: GoogleFonts.nunito(
                    fontSize: 11.5,
                    color: isDark ? Colors.white54 : Colors.black45,
                  ),
                ),
              ],
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: iconColor.withValues(alpha: 0.15),
              foregroundColor: iconColor,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: const Size(0, 32),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
            ),
            onPressed: onExplore,
            child: const Text('Explorar', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}

class _ContentManagementSection extends ConsumerWidget {
  final bool isDark;
  final int acordesCount;
  final int totalHymns;

  const _ContentManagementSection({
    required this.isDark,
    required this.acordesCount,
    required this.totalHymns,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Material(
      color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: isDark ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.06),
        ),
      ),
      child: Column(
        children: [
          // 1. Revisión de sugerencias pendientes
          StreamBuilder<QuerySnapshot>(
            stream: _safeFirestore()
                ?.collection('cantos_sugeridos')
                .where('status', isEqualTo: 'pending')
                .snapshots(),
            builder: (context, snapshot) {
              final count = snapshot.hasData ? snapshot.data!.docs.length : 0;
              return _ActionListTile(
                icon: Icons.rule_rounded,
                iconColor: const Color(0xFFF59E0B),
                title: 'Aprobar o Descartar Sugerencias',
                subtitle: count == 0
                    ? 'No hay cantos pendientes en la cola'
                    : '$count sugerencia(s) esperando revisión oficial',
                badgeText: count > 0 ? '$count NUEVAS' : null,
                onTap: () => context.push('/admin-suggestions'),
              );
            },
          ),
          const Divider(height: 1),

          // 2. Digitalizar canto nuevo con Escáner IA
          _ActionListTile(
            icon: Icons.document_scanner_rounded,
            iconColor: const Color(0xFF8B5CF6),
            title: 'Digitalizar Canto con Escáner IA',
            subtitle: 'Toma una foto de un papel o cancionero y publícalo oficial',
            onTap: () => context.push('/scanner'),
          ),
          const Divider(height: 1),

          // 3. Auditoría de Acordes y Cifrados
          _ActionListTile(
            icon: Icons.music_note_rounded,
            iconColor: const Color(0xFF10B981),
            title: 'Auditoría de Acordes Musicales',
            subtitle: '$acordesCount de $totalHymns cantos ya cuentan con acordes',
            onTap: () {
              ref.read(fromAdminNavigationProvider.notifier).setFromAdmin(true);
              ref.read(activeCollectionProvider.notifier).setCollection('acordes');
              ref.read(showFavoritesProvider.notifier).setFavorites(false);
              ref.read(searchQueryProvider.notifier).updateQuery('');
              ref.read(activeCategoryProvider.notifier).setCategory('Todos');
              context.go('/home/hymns');
            },
          ),
          const Divider(height: 1),

          // 4. Navegación y Edición del Catálogo Oficial
          _ActionListTile(
            icon: Icons.format_list_bulleted_rounded,
            iconColor: const Color(0xFF0EA5E9),
            title: 'Explorador y Edición del Catálogo',
            subtitle: 'Revisa y edita títulos, letras o acordes directamente',
            onTap: () {
              ref.read(fromAdminNavigationProvider.notifier).setFromAdmin(true);
              ref.read(activeCollectionProvider.notifier).setCollection('all');
              ref.read(showFavoritesProvider.notifier).setFavorites(false);
              ref.read(searchQueryProvider.notifier).updateQuery('');
              ref.read(activeCategoryProvider.notifier).setCategory('Todos');
              context.go('/home/hymns');
            },
          ),
        ],
      ),
    );
  }
}

class _DevicesManagementSection extends StatelessWidget {
  final bool isDark;

  const _DevicesManagementSection({required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: isDark ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.06),
        ),
      ),
      child: Column(
        children: [
          _ActionListTile(
            icon: Icons.phone_android_rounded,
            iconColor: const Color(0xFF0EA5E9),
            title: 'Detalle de Dispositivos e Instalaciones',
            subtitle: 'Desglose por plataforma (Android / iOS / Web) y versiones',
            onTap: () => context.push('/admin-devices?filter=all'),
          ),
          const Divider(height: 1),
          _ActionListTile(
            icon: Icons.phonelink_erase_rounded,
            iconColor: const Color(0xFFEF4444),
            title: 'Chequeo de Bajas y Desinstalaciones FCM',
            subtitle: 'Verificación silenciosa sin enviar notificaciones',
            onTap: () => context.push('/admin-devices?filter=uninstalled'),
          ),
        ],
      ),
    );
  }
}

class _ActionListTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String? badgeText;
  final VoidCallback onTap;

  const _ActionListTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    this.badgeText,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: iconColor.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(icon, color: iconColor, size: 24),
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.outfit(
                fontSize: 15.5,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
          ),
          if (badgeText != null) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                badgeText!,
                style: GoogleFonts.outfit(
                  fontSize: 10.5,
                  fontWeight: FontWeight.bold,
                  color: Colors.black,
                ),
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(
        subtitle,
        style: GoogleFonts.nunito(
          fontSize: 12.5,
          color: isDark ? Colors.white60 : Colors.black54,
        ),
      ),
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: isDark ? Colors.white30 : Colors.black26,
      ),
      onTap: onTap,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// COMPONENTES DE CAPACIDAD, MONITOREO Y RESPALDOS
// ─────────────────────────────────────────────────────────────────────────────

class _FreePlanSparkBanner extends StatelessWidget {
  final bool isDark;
  const _FreePlanSparkBanner({required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF1E293B), const Color(0xFF0F172A)]
              : [const Color(0xFFF0FDF4), const Color(0xFFDCFCE7)],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFF10B981).withValues(alpha: isDark ? 0.4 : 0.5),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF10B981).withValues(alpha: isDark ? 0.12 : 0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.18),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.credit_card_rounded, color: Color(0xFF10B981), size: 24),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Plan Blaze • Capa Gratuita Activa',
                            style: GoogleFonts.outfit(
                              fontSize: 15.5,
                              fontWeight: FontWeight.bold,
                              color: isDark ? const Color(0xFF6EE7B7) : const Color(0xFF065F46),
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            r'$0.00 / mes actual',
                            style: GoogleFonts.outfit(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Tu proyecto tiene facturación vinculada (Plan Blaze obligatorio para Cloud Functions). Tu consumo actual está 100% dentro de la cuota Always Free de Google Cloud.',
                      style: GoogleFonts.nunito(
                        fontSize: 12.5,
                        color: isDark ? Colors.white70 : const Color(0xFF047857),
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: isDark ? 0.12 : 0.10),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.amber.withValues(alpha: 0.35)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded, color: Colors.amber.shade700, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    r'Al tener tarjeta vinculada en Plan Blaze, exceder los 5 GB en Storage o 1 GB en Firestore generaría cobros. Monitorea los indicadores de abajo para asegurar que tu factura siempre permanezca en $0.00 CLP.',
                    style: GoogleFonts.nunito(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.amber.shade200 : Colors.amber.shade900,
                      height: 1.3,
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

class _AuditProgressSection extends StatelessWidget {
  final bool isDark;
  final int reviewedCount;
  final int pendingCount;
  final int totalCount;
  final double progress;
  final int davidCount;
  final int mariaPazCount;
  final void Function(String reviewFilter) onSelectFilter;

  const _AuditProgressSection({
    required this.isDark,
    required this.reviewedCount,
    required this.pendingCount,
    required this.totalCount,
    required this.progress,
    required this.davidCount,
    required this.mariaPazCount,
    required this.onSelectFilter,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.fact_check_rounded, color: Color(0xFF10B981), size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Progreso de Revisión de Cantos',
                      style: GoogleFonts.outfit(
                        fontSize: 15.5,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    Text(
                      'Cada corrección efectiva registra su fecha de auditoría',
                      style: GoogleFonts.nunito(
                        fontSize: 12,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${(progress * 100).toStringAsFixed(1)}%',
                  style: GoogleFonts.outfit(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: const Color(0xFF10B981),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              minHeight: 8,
              backgroundColor: isDark ? Colors.white10 : Colors.black12,
              valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF10B981)),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => onSelectFilter('reviewed'),
                    borderRadius: BorderRadius.circular(14),
                    child: Ink(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.28)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 16),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Revisados',
                                  style: GoogleFonts.nunito(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: isDark ? Colors.white70 : Colors.black54,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 16,
                                color: const Color(0xFF10B981).withValues(alpha: 0.7),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '$reviewedCount cantos',
                            style: GoogleFonts.outfit(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                              color: const Color(0xFF10B981),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => onSelectFilter('pending'),
                    borderRadius: BorderRadius.circular(14),
                    child: Ink(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white.withValues(alpha: 0.04) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.amber.withValues(alpha: 0.32)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.pending_actions_rounded, color: Colors.amber.shade700, size: 16),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Pendientes',
                                  style: GoogleFonts.nunito(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: isDark ? Colors.white70 : Colors.black54,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 16,
                                color: Colors.amber.shade700.withValues(alpha: 0.75),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '$pendingCount cantos',
                            style: GoogleFonts.outfit(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                              color: Colors.amber.shade700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (davidCount > 0 || mariaPazCount > 0) ...[
            const SizedBox(height: 12),
            Container(
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.05),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () => onSelectFilter('david'),
                        borderRadius: const BorderRadius.horizontal(left: Radius.circular(14)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 13,
                                backgroundColor: const Color(0xFF2563EB).withValues(alpha: 0.2),
                                child: const Icon(Icons.person_rounded, size: 14, color: Color(0xFF2563EB)),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'David',
                                      style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13),
                                    ),
                                    Text(
                                      '$davidCount cantos',
                                      style: GoogleFonts.nunito(
                                        fontSize: 11,
                                        color: const Color(0xFF2563EB),
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 16,
                                color: const Color(0xFF2563EB).withValues(alpha: 0.7),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Container(height: 28, width: 1, color: isDark ? Colors.white12 : Colors.black12),
                  Expanded(
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () => onSelectFilter('mariapaz'),
                        borderRadius: const BorderRadius.horizontal(right: Radius.circular(14)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 13,
                                backgroundColor: const Color(0xFF9333EA).withValues(alpha: 0.2),
                                child: const Icon(Icons.verified_user_rounded, size: 14, color: Color(0xFF9333EA)),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'María Paz',
                                      style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13),
                                    ),
                                    Text(
                                      '$mariaPazCount cantos',
                                      style: GoogleFonts.nunito(
                                        fontSize: 11,
                                        color: const Color(0xFF9333EA),
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 16,
                                color: const Color(0xFF9333EA).withValues(alpha: 0.7),
                              ),
                            ],
                          ),
                        ),
                      ),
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
}

class _StorageCapacitySection extends StatelessWidget {
  final bool isDark;
  final double firestoreUsedMB;
  final double firestoreFreeMB;
  final double storageUsedMB;
  final double storageFreeMB;
  final int cloudStorageAudios;
  final int youtubeAudios;
  final int sheetMusicCount;
  final int totalHymns;

  const _StorageCapacitySection({
    required this.isDark,
    required this.firestoreUsedMB,
    required this.firestoreFreeMB,
    required this.storageUsedMB,
    required this.storageFreeMB,
    required this.cloudStorageAudios,
    required this.youtubeAudios,
    required this.sheetMusicCount,
    required this.totalHymns,
  });

  @override
  Widget build(BuildContext context) {
    final firestorePct = (firestoreUsedMB / 1024.0).clamp(0.0, 1.0);
    final storagePct = (storageUsedMB / 5120.0).clamp(0.0, 1.0);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Medidor 1: Base de Datos de Cantos (Cloud Firestore)
          _buildMeterCard(
            title: 'Base de Datos de Letras y Acordes (Firestore)',
            subtitle: '$totalHymns documentos sincronizados en tiempo real',
            icon: Icons.storage_rounded,
            iconColor: const Color(0xFFF59E0B),
            usedText: '${firestoreUsedMB.toStringAsFixed(1)} MB',
            totalText: '1.024 MB (1 GB Gratuito)',
            freeText: '${firestoreFreeMB.toStringAsFixed(0)} MB disponibles (99.3% libre)',
            percent: firestorePct,
            progressColor: const Color(0xFF10B981),
            tip: 'Los cantos en texto ocupan ~2.5 KB cada uno. Puedes almacenar más de 400.000 cantos sin superar el límite gratuito.',
          ),
          const SizedBox(height: 18),
          const Divider(height: 1),
          const SizedBox(height: 18),

          // Medidor 2: Almacenamiento de Archivos (Cloud Storage)
          _buildMeterCard(
            title: 'Almacenamiento de Archivos (Cloud Storage)',
            subtitle: 'Audios directos y partituras en PDF oficiales',
            icon: Icons.cloud_done_rounded,
            iconColor: const Color(0xFF0EA5E9),
            usedText: '~${storageUsedMB.toStringAsFixed(1)} MB',
            totalText: '5.120 MB (5 GB Gratuitos)',
            freeText: '~${storageFreeMB.toStringAsFixed(0)} MB disponibles (${((1.0 - storagePct) * 100).toStringAsFixed(1)}% libre)',
            percent: storagePct,
            progressColor: const Color(0xFF0EA5E9),
            tip: 'Los enlaces de YouTube no consumen espacio de tu almacenamiento y tienen ancho de banda ilimitado.',
          ),
          const SizedBox(height: 14),

          // Chips de Desglose de Contenido
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildMetricChip(
                icon: Icons.graphic_eq_rounded,
                label: '$cloudStorageAudios audios en Storage (~${(cloudStorageAudios * 1.3).toStringAsFixed(0)} MB)',
                color: const Color(0xFF0EA5E9),
              ),
              _buildMetricChip(
                icon: Icons.play_circle_filled_rounded,
                label: '$youtubeAudios en YouTube (0 MB - Ilimitado)',
                color: Colors.redAccent,
              ),
              _buildMetricChip(
                icon: Icons.library_music_rounded,
                label: '$sheetMusicCount partituras PDF (~${(sheetMusicCount * 0.4).toStringAsFixed(0)} MB)',
                color: const Color(0xFF8B5CF6),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Recomendaciones para Administradores
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? Colors.amber.withValues(alpha: 0.08) : const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.amber.withValues(alpha: 0.3)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.lightbulb_rounded, color: Colors.amber.shade700, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r'Recomendación para mantener $0.00 mensual:',
                        style: GoogleFonts.outfit(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.amber.shade200 : Colors.amber.shade900,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '• Al estar en Plan Blaze, Google solo factura lo que exceda los 5 GB gratuitos. Mantenerte dentro de los indicadores garantiza \$0.00.\n• Para colecciones masivas de audios (> 1 GB), enlazar a YouTube evita saturar el almacenamiento (0 MB consumidos).\n• Si subes audios directos a Storage, comprímelos a AAC/M4A a 64 kbps (~1.2 MB por tema). ¡Esto te permite albergar hasta 3.500 cantos completos 100% gratis!',
                        style: GoogleFonts.nunito(
                          fontSize: 12,
                          color: isDark ? Colors.white70 : Colors.black87,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMeterCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color iconColor,
    required String usedText,
    required String totalText,
    required String freeText,
    required double percent,
    required Color progressColor,
    required String tip,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: iconColor, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.outfit(
                      fontSize: 14.5,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: GoogleFonts.nunito(
                      fontSize: 12,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              usedText,
              style: GoogleFonts.outfit(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: progressColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: percent,
            minHeight: 8,
            backgroundColor: isDark ? Colors.white10 : Colors.black12,
            valueColor: AlwaysStoppedAnimation<Color>(progressColor),
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            runSpacing: 2,
            children: [
              Text(
                freeText,
                style: GoogleFonts.nunito(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFF10B981),
                ),
              ),
              Text(
                totalText,
                style: GoogleFonts.nunito(
                  fontSize: 11.5,
                  color: isDark ? Colors.white54 : Colors.black45,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMetricChip({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.12 : 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: GoogleFonts.nunito(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
        ],
      ),
    );
  }
}

class _BackupsSecuritySection extends StatelessWidget {
  final bool isDark;
  final int totalHymns;
  final VoidCallback onExportBackup;

  const _BackupsSecuritySection({
    required this.isDark,
    required this.totalHymns,
    required this.onExportBackup,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF6366F1).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.security_rounded, color: Color(0xFF6366F1), size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Protección y Respaldos ante Errores',
                      style: GoogleFonts.outfit(
                        fontSize: 15.5,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    Text(
                      '¿Qué pasa si un administrador borra algo por error?',
                      style: GoogleFonts.nunito(
                        fontSize: 12,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF6366F1).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '4 Capas Activas',
                  style: GoogleFonts.outfit(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: const Color(0xFF6366F1),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Las 4 Capas de Seguridad
          _buildBackupTier(
            num: '1',
            title: 'Papelera y Bitácora Inmutable (Anti-Sabotaje)',
            desc: 'Cada edición, revisión o borrado queda registrado con autor, fecha y copia previa. Ningún administrador puede alterar ni borrar el historial de logs.',
            icon: Icons.history_edu_rounded,
            color: const Color(0xFF10B981),
          ),
          const SizedBox(height: 10),
          _buildBackupTier(
            num: '2',
            title: 'Respaldo Automático Diario en Cloud Storage (03:00 AM)',
            desc: 'Google Cloud guarda cada madrugada una copia completa en una bóveda privada fuera de Firestore (30 días de retención) para recuperar cantos en 1 clic.',
            icon: Icons.cloud_sync_rounded,
            color: const Color(0xFF0EA5E9),
          ),
          const SizedBox(height: 10),
          _buildBackupTier(
            num: '3',
            title: 'Snapshot Local y Versionado en GitHub',
            desc: 'Copia empotrada en la app (assets/json/) y respaldo histórico completo del código y catálogo en repositorio privado.',
            icon: Icons.history_rounded,
            color: const Color(0xFFF59E0B),
          ),
          const SizedBox(height: 10),
          _buildBackupTier(
            num: '4',
            title: 'Copia Manual en 1 Clic (Exportar JSON)',
            desc: 'Descarga un archivo JSON instantáneo con los $totalHymns cantos para guardarlo en tu Google Drive, PC o enviarlo por WhatsApp.',
            icon: Icons.download_for_offline_rounded,
            color: const Color(0xFF6366F1),
          ),
          const SizedBox(height: 16),

          // Acceso directo a Bitácora Inmutable, Papelera y Respaldos en la Nube
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => context.push('/admin-audit-trash'),
              icon: const Icon(Icons.restore_from_trash_rounded, size: 20),
              label: Text(
                'Abrir Bitácora, Papelera y Respaldos en la Nube',
                style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13.5),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0EA5E9),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                elevation: 3,
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Botón de Exportación de Respaldo
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: onExportBackup,
              icon: const Icon(Icons.download_rounded, size: 20),
              label: Text(
                'Exportar Respaldo Completo ($totalHymns cantos en JSON)',
                style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13.5),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF6366F1),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                elevation: 3,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBackupTier({
    required String num,
    required String title,
    required String desc,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.05),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: Text(
              num,
              style: GoogleFonts.outfit(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.outfit(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  desc,
                  style: GoogleFonts.nunito(
                    fontSize: 11.5,
                    color: isDark ? Colors.white60 : Colors.black54,
                    height: 1.3,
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

class _GlobalBannerControlSection extends ConsumerWidget {
  final bool isDark;

  const _GlobalBannerControlSection({required this.isDark});

  String _formatDate(DateTime? dt) {
    if (dt == null) return 'Sin vencimiento';
    final l = dt.toLocal();
    final d = l.day.toString().padLeft(2, '0');
    final m = l.month.toString().padLeft(2, '0');
    final hh = l.hour.toString().padLeft(2, '0');
    final mm = l.minute.toString().padLeft(2, '0');
    return '$d/$m/${l.year} $hh:$mm';
  }

  Future<void> _openBannerEditorModal(
    BuildContext context,
    WidgetRef ref,
    GlobalBannerConfig? existing,
  ) async {
    final currentVersion =
        ref.read(currentAppVersionProvider).asData?.value ?? '';
    String selectedType = existing?.type ?? 'update';
    int selectedDays = 3;

    final titleCtrl = TextEditingController(
      text: existing?.active == true
          ? existing!.title
          : 'Nueva versión disponible',
    );
    final msgCtrl = TextEditingController(
      text: existing?.active == true
          ? existing!.message
          : 'Actualiza el Himnario en Google Play para disfrutar las últimas mejoras en acordes y estabilidad.',
    );
    final minVersionCtrl = TextEditingController(
      text: existing?.active == true
          ? (existing!.minAppVersion ?? '')
          : currentVersion,
    );
    final urlCtrl = TextEditingController(
      text: existing?.active == true
          ? (existing!.actionUrl ?? '')
          : GlobalBannerService.playStoreUrl,
    );
    final actionLabelCtrl = TextEditingController(
      text: existing?.active == true
          ? (existing!.actionLabel ?? '')
          : 'Actualizar',
    );

    bool saving = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
            return Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 24 + bottomInset),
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
                    const SizedBox(height: 14),
                    Text(
                      'Publicar Aviso Global en Inicio',
                      style: GoogleFonts.outfit(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Aparece solo en Inicio, es descartable con ✕ y se vence automáticamente para nunca molestar en el culto.',
                      style: GoogleFonts.nunito(
                        fontSize: 12.5,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Tipo de aviso:',
                      style: GoogleFonts.outfit(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('Actualización Play'),
                          selected: selectedType == 'update',
                          onSelected: (_) => setModalState(() {
                            selectedType = 'update';
                            if (titleCtrl.text.trim().isEmpty ||
                                titleCtrl.text == 'Aviso de la Iglesia' ||
                                titleCtrl.text == 'Novedades del Himnario') {
                              titleCtrl.text = 'Nueva versión disponible';
                            }
                            urlCtrl.text = GlobalBannerService.playStoreUrl;
                            actionLabelCtrl.text = 'Actualizar';
                            if (minVersionCtrl.text.trim().isEmpty) {
                              minVersionCtrl.text = currentVersion;
                            }
                          }),
                        ),
                        ChoiceChip(
                          label: const Text('Informativo'),
                          selected: selectedType == 'info',
                          onSelected: (_) => setModalState(() {
                            selectedType = 'info';
                            if (titleCtrl.text == 'Nueva versión disponible' ||
                                titleCtrl.text == 'Aviso de la Iglesia') {
                              titleCtrl.text = 'Novedades del Himnario';
                            }
                            urlCtrl.clear();
                            actionLabelCtrl.clear();
                            minVersionCtrl.clear();
                          }),
                        ),
                        ChoiceChip(
                          label: const Text('Evento / Culto'),
                          selected: selectedType == 'event',
                          onSelected: (_) => setModalState(() {
                            selectedType = 'event';
                            if (titleCtrl.text == 'Nueva versión disponible' ||
                                titleCtrl.text == 'Novedades del Himnario') {
                              titleCtrl.text = 'Aviso de la Iglesia';
                            }
                            urlCtrl.clear();
                            actionLabelCtrl.clear();
                            minVersionCtrl.clear();
                          }),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: titleCtrl,
                      maxLength: 70,
                      decoration: const InputDecoration(
                        labelText: 'Título corto',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: msgCtrl,
                      maxLength: 220,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Mensaje del aviso',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    if (selectedType == 'update') ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: minVersionCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Solo mostrar a versiones menores que (ej. 1.0.84)',
                          helperText: 'Quienes ya tengan esta versión o superior NO verán el aviso.',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: urlCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Enlace del botón (Google Play)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Text(
                      'Caducidad automática:',
                      style: GoogleFonts.outfit(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final opt in const [
                          (1, '24 horas'),
                          (3, '3 días'),
                          (7, '7 días'),
                          (14, '14 días'),
                        ])
                          ChoiceChip(
                            label: Text(opt.$2),
                            selected: selectedDays == opt.$1,
                            onSelected: (_) =>
                                setModalState(() => selectedDays = opt.$1),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: saving
                            ? null
                            : () async {
                                if (titleCtrl.text.trim().isEmpty &&
                                    msgCtrl.text.trim().isEmpty) {
                                  return;
                                }
                                setModalState(() => saving = true);
                                try {
                                  final actor =
                                      ref.read(currentAdminNameProvider) ?? 'Admin';
                                  await GlobalBannerService.publishBanner(
                                    title: titleCtrl.text,
                                    message: msgCtrl.text,
                                    type: selectedType,
                                    actorName: actor,
                                    minAppVersion: minVersionCtrl.text,
                                    actionUrl: urlCtrl.text,
                                    actionLabel: actionLabelCtrl.text,
                                    duration: Duration(days: selectedDays),
                                  );
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Aviso global publicado en Inicio (descartable y con vencimiento automático).',
                                        ),
                                        backgroundColor: Color(0xFF10B981),
                                        behavior: SnackBarBehavior.floating,
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  setModalState(() => saving = false);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text('Error al publicar aviso: $e'),
                                        backgroundColor: Colors.redAccent,
                                        behavior: SnackBarBehavior.floating,
                                      ),
                                    );
                                  }
                                }
                              },
                        icon: saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.campaign_rounded, size: 19),
                        label: Text(
                          saving ? 'Publicando...' : 'Publicar Aviso Global',
                          style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF0EA5E9),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    titleCtrl.dispose();
    msgCtrl.dispose();
    minVersionCtrl.dispose();
    urlCtrl.dispose();
    actionLabelCtrl.dispose();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final banner = ref.watch(globalBannerProvider).asData?.value;
    final now = DateTime.now();
    final isEffectivelyActive = banner != null &&
        banner.active &&
        (banner.expiresAt == null || now.isBefore(banner.expiresAt!));

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isEffectivelyActive
              ? const Color(0xFF10B981).withValues(alpha: 0.4)
              : (isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.06)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF0EA5E9).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.campaign_rounded,
                  color: Color(0xFF0EA5E9),
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Banner / Aviso Global en Inicio',
                      style: GoogleFonts.outfit(
                        fontSize: 15.5,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    Text(
                      'Sutil, descartable con ✕ y con filtro de versión',
                      style: GoogleFonts.nunito(
                        fontSize: 12,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                decoration: BoxDecoration(
                  color: (isEffectivelyActive ? const Color(0xFF10B981) : Colors.grey)
                      .withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  isEffectivelyActive ? 'ACTIVO' : 'APAGADO',
                  style: GoogleFonts.outfit(
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                    color: isEffectivelyActive
                        ? const Color(0xFF10B981)
                        : (isDark ? Colors.white54 : Colors.black45),
                  ),
                ),
              ),
            ],
          ),
          if (isEffectivelyActive) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.04)
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    banner.title.isNotEmpty ? banner.title : '(Sin título)',
                    style: GoogleFonts.outfit(
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                    ),
                  ),
                  if (banner.message.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      banner.message,
                      style: GoogleFonts.nunito(
                        fontSize: 12.5,
                        color: isDark ? Colors.white70 : Colors.black87,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    'Vence: ${_formatDate(banner.expiresAt)}${banner.minAppVersion != null ? ' · Solo < v${banner.minAppVersion}' : ''}',
                    style: GoogleFonts.nunito(
                      fontSize: 11.5,
                      color: isDark ? Colors.white54 : Colors.black45,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => _openBannerEditorModal(context, ref, banner),
                  icon: const Icon(Icons.edit_notifications_rounded, size: 18),
                  label: Text(
                    isEffectivelyActive ? 'Editar Aviso' : 'Crear Aviso Global',
                    style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0EA5E9),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
              if (isEffectivelyActive) ...[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    final actor = ref.read(currentAdminNameProvider) ?? 'Admin';
                    await GlobalBannerService.deactivateBanner(actorName: actor);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Aviso global apagado para todos los usuarios.'),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.visibility_off_rounded, size: 17),
                  label: const Text('Apagar'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.redAccent,
                    side: const BorderSide(color: Colors.redAccent),
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
