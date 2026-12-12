import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/services/hymn_audit_service.dart';
import '../domain/hymn.dart';

class AdminAuditTrashScreen extends ConsumerStatefulWidget {
  final int initialTab;

  const AdminAuditTrashScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<AdminAuditTrashScreen> createState() =>
      _AdminAuditTrashScreenState();
}

class _AdminAuditTrashScreenState extends ConsumerState<AdminAuditTrashScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  String _logFilter = 'all'; // all | update | delete | review | David | María Paz

  bool _loadingBackups = false;
  bool _runningBackupNow = false;
  String? _backupsError;
  List<CloudBackupSummary> _cloudBackups = const [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
    _tabController.addListener(() {
      if (_tabController.index == 2 && _cloudBackups.isEmpty && !_loadingBackups) {
        _loadCloudBackups();
      }
    });
    if (widget.initialTab == 2) {
      _loadCloudBackups();
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  String _formatDateTime(DateTime? dt) {
    if (dt == null) return 'Sincronizando...';
    final local = dt.toLocal();
    const months = [
      'ene', 'feb', 'mar', 'abr', 'may', 'jun',
      'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
    ];
    final day = local.day.toString().padLeft(2, '0');
    final mon = months[(local.month - 1).clamp(0, 11)];
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$day $mon ${local.year} · $hh:$mm';
  }

  String _formatIso(String iso) {
    final dt = DateTime.tryParse(iso);
    return dt != null ? _formatDateTime(dt) : iso;
  }

  String _collectionLabel(String col) {
    switch (col) {
      case 'iump':
        return 'IUMP';
      case 'coros':
        return 'Coro';
      default:
        return 'Especial';
    }
  }

  Color _collectionColor(String col) {
    switch (col) {
      case 'iump':
        return const Color(0xFF0EA5E9);
      case 'coros':
        return const Color(0xFF10B981);
      default:
        return const Color(0xFFA855F7);
    }
  }

  Future<void> _loadCloudBackups() async {
    setState(() {
      _loadingBackups = true;
      _backupsError = null;
    });
    try {
      final list = await HymnAuditService.listCloudBackups();
      if (!mounted) return;
      setState(() {
        _cloudBackups = list;
        _loadingBackups = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingBackups = false;
        _backupsError = 'No se pudieron cargar los respaldos en la nube: $e';
      });
    }
  }

  Future<void> _triggerManualBackup() async {
    if (_runningBackupNow) return;
    setState(() => _runningBackupNow = true);
    try {
      final created = await HymnAuditService.runManualCloudBackup();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Respaldo guardado en Cloud Storage: ${created.totalHymns} cantos (${(created.sizeBytes / 1024).toStringAsFixed(0)} KB).',
          ),
          backgroundColor: const Color(0xFF10B981),
          behavior: SnackBarBehavior.floating,
        ),
      );
      await _loadCloudBackups();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error creando respaldo en la nube: $e'),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _runningBackupNow = false);
    }
  }

  Future<void> _confirmRestoreFromTrash(DeletedHymnRecord record) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Restaurar canto eliminado',
          style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
        ),
        content: Text(
          'Se restaurará "${record.title}" en ${_collectionLabel(record.originalCollection)} (#${record.originalId}) con toda su letra, acordes, tono, audio y partituras.',
          style: GoogleFonts.nunito(fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.restore_rounded, size: 18),
            label: const Text('Restaurar'),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      final actor = ref.read(currentAdminNameProvider) ?? 'Admin';
      await HymnAuditService.restoreDeletedHymn(record, actorName: actor);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Canto "${record.title}" restaurado con éxito.'),
          backgroundColor: const Color(0xFF10B981),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error al restaurar: $e'),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _confirmPurgeTrash(DeletedHymnRecord record) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Eliminar definitivamente de Papelera',
          style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: Colors.redAccent),
        ),
        content: Text(
          'Se borrará "${record.title}" de la Papelera de Firestore. Aún permanecerá en los respaldos diarios de Cloud Storage hasta su rotación de 30 días.',
          style: GoogleFonts.nunito(fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            child: const Text('Eliminar de Papelera'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await HymnAuditService.purgeDeletedHymn(record.docId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Registro eliminado de la Papelera.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Solo el Super-Administrador puede vaciar la papelera: $e'),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _showAuditRevertDialog(AuditLogEntry entry) async {
    final prev = entry.previousSnapshot;
    if (prev == null) return;
    final prevTitle = (prev['title'] ?? entry.hymnTitle).toString();
    final prevTone = (prev['tone'] ?? prev['toneNote'] ?? '').toString();
    final prevLyrics = (prev['lyrics'] ?? '').toString();
    final scrollController = ScrollController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final maxLyricsHeight =
            (MediaQuery.of(ctx).size.height * 0.48).clamp(200.0, 480.0);

        return AlertDialog(
          title: Text(
            'Versión anterior del canto',
            style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Estado guardado justo ANTES de que ${entry.actorName} realizara: "${entry.summary}".',
                  style: GoogleFonts.nunito(fontSize: 13),
                ),
                const SizedBox(height: 12),
                Text(
                  prevTitle,
                  style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                if (prevTone.isNotEmpty)
                  Text(
                    'Tono: $prevTone',
                    style: GoogleFonts.outfit(fontSize: 12, color: const Color(0xFF0EA5E9)),
                  ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxLyricsHeight),
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Scrollbar(
                      controller: scrollController,
                      thumbVisibility: true,
                      child: SingleChildScrollView(
                        controller: scrollController,
                        padding: const EdgeInsets.fromLTRB(12, 10, 14, 12),
                        physics: const AlwaysScrollableScrollPhysics(),
                        child: SelectableText(
                          prevLyrics.isEmpty ? '(Sin letra guardada)' : prevLyrics,
                          style: GoogleFonts.nunito(fontSize: 12.5, height: 1.4),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cerrar'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.settings_backup_restore_rounded, size: 18),
              label: const Text('Revertir a esta versión'),
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0EA5E9)),
            ),
          ],
        );
      },
    );
    scrollController.dispose();
    if (confirmed != true) return;

    try {
      final actor = ref.read(currentAdminNameProvider) ?? 'Admin';
      await HymnAuditService.revertFromAuditLog(entry, actorName: actor);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Canto "$prevTitle" revertido a su versión anterior.'),
          backgroundColor: const Color(0xFF10B981),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error al revertir: $e'),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _inspectCloudBackup(CloudBackupSummary backup) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    try {
      final missing = await HymnAuditService.inspectCloudBackupMissing(backup.fileName);
      if (!mounted) return;
      Navigator.pop(context); // cerrar spinner

      if (missing.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '¡Catálogo íntegro! No falta ningún canto respecto a ${backup.fileName}.',
            ),
            backgroundColor: const Color(0xFF10B981),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            '${missing.length} canto(s) borrados detectados',
            style: GoogleFonts.outfit(fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: 440,
            height: 360,
            child: ListView.separated(
              itemCount: missing.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, idx) {
                final m = missing[idx];
                return ListTile(
                  dense: true,
                  title: Text(
                    m.title,
                    style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13.5),
                  ),
                  subtitle: Text(
                    '${_collectionLabel(m.collection)} #${m.id}${m.tone.isNotEmpty ? ' · ${m.tone}' : ''}',
                    style: GoogleFonts.nunito(fontSize: 12),
                  ),
                  trailing: TextButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _restoreSingleFromCloudBackup(backup.fileName, m);
                    },
                    icon: const Icon(Icons.restore_rounded, size: 16),
                    label: const Text('Restaurar'),
                  ),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cerrar'),
            ),
            FilledButton.icon(
              onPressed: () async {
                Navigator.pop(ctx);
                await _restoreAllFromCloudBackup(backup.fileName);
              },
              icon: const Icon(Icons.cloud_done_rounded, size: 18),
              label: Text('Restaurar los ${missing.length}'),
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error inspeccionando respaldo: $e'),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _restoreSingleFromCloudBackup(
    String fileName,
    MissingBackupHymn item,
  ) async {
    try {
      await HymnAuditService.restoreFromCloudBackup(
        fileName: fileName,
        collection: item.collection,
        docId: item.docId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Restaurado "${item.title}" desde Cloud Storage.'),
          backgroundColor: const Color(0xFF10B981),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error al restaurar desde respaldo: $e'),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _restoreAllFromCloudBackup(String fileName) async {
    try {
      final count = await HymnAuditService.restoreFromCloudBackup(
        fileName: fileName,
        restoreAllMissing: true,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Se restauraron $count cantos faltantes desde $fileName.'),
          backgroundColor: const Color(0xFF10B981),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error al restaurar respaldo masivo: $e'),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isSuperAdmin = HymnAuditService.isCurrentUserSuperAdmin();

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0B1120) : const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
        elevation: 0,
        title: Text(
          'Bitácora, Papelera y Respaldos',
          style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        bottom: TabBar(
          controller: _tabController,
          labelStyle: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 12.5),
          indicatorColor: const Color(0xFF0EA5E9),
          tabs: const [
            Tab(icon: Icon(Icons.delete_sweep_rounded, size: 19), text: 'Papelera'),
            Tab(icon: Icon(Icons.history_edu_rounded, size: 19), text: 'Bitácora'),
            Tab(icon: Icon(Icons.cloud_done_rounded, size: 19), text: 'Nube'),
          ],
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: TabBarView(
            controller: _tabController,
            children: [
              _buildTrashTab(isDark, isSuperAdmin),
              _buildAuditLogTab(isDark),
              _buildCloudBackupsTab(isDark, isSuperAdmin),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResponsiveCardList<T>({
    required List<T> items,
    required Widget Function(T item) cardBuilder,
    double spacing = 12,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 900;
        final pad = EdgeInsets.symmetric(
          horizontal: isDesktop ? 28 : 16,
          vertical: 16,
        );

        if (!isDesktop) {
          return ListView.separated(
            padding: pad,
            itemCount: items.length,
            separatorBuilder: (_, _) => SizedBox(height: spacing),
            itemBuilder: (_, index) => cardBuilder(items[index]),
          );
        }

        final rowCount = (items.length / 2).ceil();
        return ListView.separated(
          padding: pad,
          itemCount: rowCount,
          separatorBuilder: (_, _) => SizedBox(height: spacing),
          itemBuilder: (_, rowIndex) {
            final leftIndex = rowIndex * 2;
            final rightIndex = leftIndex + 1;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: cardBuilder(items[leftIndex])),
                SizedBox(width: spacing + 2),
                Expanded(
                  child: rightIndex < items.length
                      ? cardBuilder(items[rightIndex])
                      : const SizedBox.shrink(),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildTrashTab(bool isDark, bool isSuperAdmin) {
    return StreamBuilder<List<DeletedHymnRecord>>(
      stream: HymnAuditService.watchDeletedHymns(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'Error cargando papelera: ${snapshot.error}',
                textAlign: TextAlign.center,
                style: GoogleFonts.nunito(color: Colors.redAccent),
              ),
            ),
          );
        }

        final items = snapshot.data ?? const [];
        if (items.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.verified_user_rounded,
                    size: 56,
                    color: const Color(0xFF10B981).withValues(alpha: 0.7),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Papelera vacía',
                    style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Cada vez que un administrador elimine un canto, se archivará aquí automáticamente con su letra, acordes, audio y partituras para restaurarlo en 1 toque.',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.nunito(
                      fontSize: 13.5,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return _buildResponsiveCardList<DeletedHymnRecord>(
          items: items,
          spacing: 12,
          cardBuilder: (record) {
            final colColor = _collectionColor(record.originalCollection);
            final hasAudio = (record.hymnData['audioUrl'] ?? '').toString().trim().isNotEmpty;
            final sheetsCount = (record.hymnData['sheetMusicUrls'] is List)
                ? (record.hymnData['sheetMusicUrls'] as List).length
                : 0;

            return Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1E293B) : Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: Colors.redAccent.withValues(alpha: isDark ? 0.25 : 0.2),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: colColor.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${_collectionLabel(record.originalCollection)} #${record.originalId}',
                          style: GoogleFonts.outfit(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: colColor,
                          ),
                        ),
                      ),
                      const Spacer(),
                      if (hasAudio)
                        const Padding(
                          padding: EdgeInsets.only(right: 6),
                          child: Icon(Icons.headphones_rounded, size: 16, color: Color(0xFF0EA5E9)),
                        ),
                      if (sheetsCount > 0)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.library_music_rounded, size: 15, color: Color(0xFFA855F7)),
                            const SizedBox(width: 2),
                            Text(
                              '$sheetsCount',
                              style: GoogleFonts.outfit(fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    record.title,
                    style: GoogleFonts.outfit(fontSize: 15.5, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Eliminado por ${record.deletedBy} · ${_formatDateTime(record.deletedAt)}',
                    style: GoogleFonts.nunito(
                      fontSize: 12.5,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                  if (record.reason != null && record.reason!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Motivo: ${record.reason}',
                      style: GoogleFonts.nunito(
                        fontSize: 12,
                        fontStyle: FontStyle.italic,
                        color: isDark ? Colors.white70 : Colors.black87,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => _confirmRestoreFromTrash(record),
                          icon: const Icon(Icons.restore_rounded, size: 17),
                          label: const Text('Restaurar canto'),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF10B981),
                          ),
                        ),
                      ),
                      if (isSuperAdmin) ...[
                        const SizedBox(width: 8),
                        IconButton(
                          onPressed: () => _confirmPurgeTrash(record),
                          icon: const Icon(Icons.delete_forever_rounded, color: Colors.redAccent),
                          tooltip: 'Vaciar de Papelera (Solo Super-Admin)',
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildAuditLogTab(bool isDark) {
    return Column(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final isDesktop = constraints.maxWidth >= 900;
            return Align(
              alignment: Alignment.centerLeft,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.fromLTRB(
                  isDesktop ? 28 : 16,
                  14,
                  isDesktop ? 28 : 16,
                  6,
                ),
                child: Row(
                  children: [
                    for (final opt in const [
                      ('all', 'Todos'),
                      ('update', 'Editados'),
                      ('delete', 'Eliminados'),
                      ('review', 'Revisiones'),
                      ('David', 'David'),
                      ('María Paz', 'María Paz'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(opt.$2),
                          selected: _logFilter == opt.$1,
                          onSelected: (_) => setState(() => _logFilter = opt.$1),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
        Expanded(
          child: StreamBuilder<List<AuditLogEntry>>(
            stream: HymnAuditService.watchAuditLogs(),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Error cargando bitácora: ${snapshot.error}',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.nunito(color: Colors.redAccent),
                    ),
                  ),
                );
              }

              final all = snapshot.data ?? const [];
              final filtered = all.where((e) {
                if (_logFilter == 'all') return true;
                if (_logFilter == 'David' || _logFilter == 'María Paz') {
                  return e.actorName.toLowerCase() == _logFilter.toLowerCase();
                }
                return e.action == _logFilter;
              }).toList();

              if (filtered.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Text(
                      'Aún no hay eventos registrados para este filtro. Cada creación, edición, revisión, movimiento o eliminación quedará sellada aquí de forma inmutable.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.nunito(
                        fontSize: 13.5,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ),
                );
              }

              return _buildResponsiveCardList<AuditLogEntry>(
                items: filtered,
                spacing: 10,
                cardBuilder: (entry) {
                  final (icon, color, label) = _actionMeta(entry.action);

                  return Container(
                    padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1E293B) : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.08)
                            : Colors.black.withValues(alpha: 0.06),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: color.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Icon(icon, size: 16, color: color),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${entry.actorName} · $label',
                                style: GoogleFonts.outfit(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: color,
                                ),
                              ),
                            ),
                            Text(
                              _formatDateTime(entry.timestamp),
                              style: GoogleFonts.nunito(
                                fontSize: 11.5,
                                color: isDark ? Colors.white54 : Colors.black45,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${entry.hymnTitle} (${_collectionLabel(entry.collection)} #${entry.hymnId})',
                          style: GoogleFonts.outfit(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          entry.summary,
                          style: GoogleFonts.nunito(
                            fontSize: 12.5,
                            color: isDark ? Colors.white70 : Colors.black87,
                          ),
                        ),
                        if (entry.previousSnapshot != null) ...[
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: OutlinedButton.icon(
                              onPressed: () => _showAuditRevertDialog(entry),
                              icon: const Icon(Icons.history_rounded, size: 16),
                              label: const Text('Ver versión anterior / Revertir'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildCloudBackupsTab(bool isDark, bool isSuperAdmin) {
    final summaryCard = Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFF0EA5E9).withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.shield_rounded, color: Color(0xFF0EA5E9), size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Respaldo Diario Automático (03:00 AM)',
                  style: GoogleFonts.outfit(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Cada madrugada Google Cloud guarda una copia completa de los 3 catálogos en una bóveda privada de Cloud Storage (retención de 30 días) inaccesible desde clientes para blindaje anti-sabotaje.',
            style: GoogleFonts.nunito(
              fontSize: 13,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _runningBackupNow ? null : _triggerManualBackup,
              icon: _runningBackupNow
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.cloud_upload_rounded, size: 18),
              label: Text(
                _runningBackupNow
                    ? 'Generando respaldo en la nube...'
                    : 'Crear Respaldo en la Nube Ahora',
              ),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0EA5E9),
              ),
            ),
          ),
        ],
      ),
    );

    final backupItems = <Widget>[
      if (_loadingBackups)
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (_backupsError != null)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            _backupsError!,
            style: GoogleFonts.nunito(color: Colors.redAccent),
          ),
        )
      else if (_cloudBackups.isEmpty)
        Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Aún no hay archivos de respaldo listados. Toca "Crear Respaldo en la Nube Ahora" para generar tu primera copia inmediata.',
            textAlign: TextAlign.center,
            style: GoogleFonts.nunito(
              color: isDark ? Colors.white60 : Colors.black54,
            ),
          ),
        )
      else
        ..._cloudBackups.map((b) {
          final kb = (b.sizeBytes / 1024).toStringAsFixed(0);
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.black.withValues(alpha: 0.06),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.inventory_2_rounded, color: Color(0xFF10B981), size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        b.fileName,
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.bold,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                    Text(
                      '$kb KB',
                      style: GoogleFonts.outfit(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF0EA5E9),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${_formatIso(b.createdAt)} · ${b.totalHymns} cantos · ${b.trigger == 'manual' ? 'Manual (${b.triggeredBy})' : 'Automático diario'}',
                  style: GoogleFonts.nunito(
                    fontSize: 12,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
                if (isSuperAdmin) ...[
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      onPressed: () => _inspectCloudBackup(b),
                      icon: const Icon(Icons.manage_search_rounded, size: 17),
                      label: const Text('Buscar y recuperar cantos borrados'),
                    ),
                  ),
                ],
              ],
            ),
          );
        }),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 900;

        if (isDesktop) {
          return RefreshIndicator(
            onRefresh: _loadCloudBackups,
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 2,
                      child: summaryCard,
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      flex: 3,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: backupItems,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        }

        return RefreshIndicator(
          onRefresh: _loadCloudBackups,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              summaryCard,
              const SizedBox(height: 16),
              ...backupItems,
            ],
          ),
        );
      },
    );
  }

  (IconData, Color, String) _actionMeta(String action) {
    switch (action) {
      case 'create':
        return (Icons.add_circle_rounded, const Color(0xFF10B981), 'Creó canto');
      case 'delete':
        return (Icons.delete_rounded, Colors.redAccent, 'Eliminó canto');
      case 'review':
        return (Icons.verified_rounded, const Color(0xFF14B8A6), 'Revisión');
      case 'move':
        return (Icons.drive_file_move_rounded, const Color(0xFFA855F7), 'Movió canto');
      case 'restore':
        return (Icons.restore_rounded, const Color(0xFF06B6D4), 'Restauró canto');
      default:
        return (Icons.edit_rounded, const Color(0xFF3B82F6), 'Editó canto');
    }
  }
}
