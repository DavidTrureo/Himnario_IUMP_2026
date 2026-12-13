import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'catalog_local_cache_store.dart';

/// Operación puntual registrada en `app_config/catalog_sync.recentOps`.
class CatalogChangeOp {
  final int rev;
  final String col;
  final int id;
  final String op; // 'upsert' | 'delete'

  const CatalogChangeOp({
    required this.rev,
    required this.col,
    required this.id,
    required this.op,
  });

  bool get isDelete => op == 'delete';

  factory CatalogChangeOp.fromMap(Map<String, dynamic> map) {
    return CatalogChangeOp(
      rev: (map['rev'] as num?)?.toInt() ?? 0,
      col: (map['col'] ?? '').toString().trim(),
      id: (map['id'] as num?)?.toInt() ?? int.tryParse('${map['id']}') ?? 0,
      op: (map['op'] ?? 'upsert').toString().trim(),
    );
  }

  Map<String, dynamic> toMap() => {
        'rev': rev,
        'col': col,
        'id': id,
        'op': op,
      };
}

class CatalogCollectionMeta {
  final int revision;
  final int snapshotRevision;
  final int count;

  const CatalogCollectionMeta({
    required this.revision,
    required this.snapshotRevision,
    required this.count,
  });

  factory CatalogCollectionMeta.fromMap(Map<String, dynamic> map) {
    return CatalogCollectionMeta(
      revision: (map['revision'] as num?)?.toInt() ?? 0,
      snapshotRevision: (map['snapshotRevision'] as num?)?.toInt() ?? 0,
      count: (map['count'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Metadatos globales del documento centinela `app_config/catalog_sync` (1 lectura por sesión).
class CatalogSyncMeta {
  final int revision;
  final int snapshotRevision;
  final Map<String, String> snapshotPaths;
  final Map<String, CatalogCollectionMeta> collections;
  final List<CatalogChangeOp> recentOps;

  const CatalogSyncMeta({
    required this.revision,
    required this.snapshotRevision,
    required this.snapshotPaths,
    required this.collections,
    required this.recentOps,
  });

  int collectionRevision(String collection) =>
      collections[collection]?.revision ?? revision;

  int collectionSnapshotRevision(String collection) {
    final colSnap = collections[collection]?.snapshotRevision ?? 0;
    return colSnap > 0 ? colSnap : snapshotRevision;
  }

  String snapshotPathFor(String collection) =>
      snapshotPaths[collection] ?? 'catalog_snapshots/${collection}_latest.json';

  factory CatalogSyncMeta.fromMap(Map<String, dynamic> map) {
    final rawPaths = map['snapshotPaths'];
    final paths = <String, String>{};
    if (rawPaths is Map) {
      rawPaths.forEach((k, v) {
        if (k != null && v != null) {
          paths[k.toString()] = v.toString();
        }
      });
    }

    final rawCols = map['collections'];
    final cols = <String, CatalogCollectionMeta>{};
    if (rawCols is Map) {
      rawCols.forEach((k, v) {
        if (k != null && v is Map) {
          cols[k.toString()] = CatalogCollectionMeta.fromMap(
            Map<String, dynamic>.from(v),
          );
        }
      });
    }

    final rawOps = map['recentOps'];
    final ops = <CatalogChangeOp>[];
    if (rawOps is List) {
      for (final item in rawOps) {
        if (item is Map) {
          final parsed = CatalogChangeOp.fromMap(Map<String, dynamic>.from(item));
          if (parsed.rev > 0 && parsed.col.isNotEmpty && parsed.id > 0) {
            ops.add(parsed);
          }
        }
      }
    }
    ops.sort((a, b) => a.rev.compareTo(b.rev));

    return CatalogSyncMeta(
      revision: (map['revision'] as num?)?.toInt() ?? 0,
      snapshotRevision: (map['snapshotRevision'] as num?)?.toInt() ?? 0,
      snapshotPaths: paths,
      collections: cols,
      recentOps: ops,
    );
  }
}

enum CatalogSyncStrategy {
  /// El caché local ya está en la última revisión (0 lecturas adicionales).
  upToDate,

  /// Solo hay que bajar/borrar los IDs exactos cambiados recientemente (1 lectura por canto editado).
  incrementalDelta,

  /// Descargar el snapshot JSON comprimido desde Cloud Storage (0 lecturas Firestore) + deltas posteriores.
  downloadSnapshot,

  /// Fallback de seguridad si aún no existe `app_config/catalog_sync` ni snapshots.
  fullFirestoreFetch,
}

class CatalogSyncPlan {
  final CatalogSyncStrategy strategy;
  final int targetRevision;
  final String? snapshotPath;
  final int snapshotRevision;
  final List<int> upsertIds;
  final List<int> deleteIds;

  const CatalogSyncPlan({
    required this.strategy,
    required this.targetRevision,
    this.snapshotPath,
    this.snapshotRevision = 0,
    this.upsertIds = const [],
    this.deleteIds = const [],
  });
}

class CachedCatalogCollection {
  final int revision;
  final List<Map<String, dynamic>> hymns;

  const CachedCatalogCollection({
    required this.revision,
    required this.hymns,
  });
}

/// Motor puro y determinista de decisión de sincronización (100% testeable).
CatalogSyncPlan planCatalogSyncAction({
  required String collection,
  required int localRevision,
  required CatalogSyncMeta? remoteMeta,
  int maxRetainedOps = 80,
}) {
  if (remoteMeta == null) {
    return const CatalogSyncPlan(
      strategy: CatalogSyncStrategy.fullFirestoreFetch,
      targetRevision: 0,
    );
  }

  final remoteColRev = remoteMeta.collectionRevision(collection);
  final colSnapRev = remoteMeta.collectionSnapshotRevision(collection);
  final snapPath = remoteMeta.snapshotPathFor(collection);

  if (remoteColRev <= 0) {
    return const CatalogSyncPlan(
      strategy: CatalogSyncStrategy.fullFirestoreFetch,
      targetRevision: 0,
    );
  }

  if (localRevision >= remoteColRev) {
    return CatalogSyncPlan(
      strategy: CatalogSyncStrategy.upToDate,
      targetRevision: remoteColRev,
    );
  }

  // Determinar si todas las operaciones desde `localRevision` están íntegras en `recentOps`
  final oldestGlobalOpRev =
      remoteMeta.recentOps.isNotEmpty ? remoteMeta.recentOps.first.rev : 0;
  final opsWindowComplete =
      remoteMeta.recentOps.length < maxRetainedOps || localRevision >= oldestGlobalOpRev;

  final canUseDelta =
      localRevision > 0 && localRevision >= colSnapRev && opsWindowComplete;

  if (canUseDelta) {
    final (upserts, deletes) = _collapseOpsAfter(
      remoteMeta.recentOps,
      collection: collection,
      afterRevision: localRevision,
    );

    if (upserts.isEmpty && deletes.isEmpty) {
      return CatalogSyncPlan(
        strategy: CatalogSyncStrategy.upToDate,
        targetRevision: remoteColRev,
      );
    }

    return CatalogSyncPlan(
      strategy: CatalogSyncStrategy.incrementalDelta,
      targetRevision: remoteColRev,
      upsertIds: upserts,
      deleteIds: deletes,
    );
  }

  // Si existe snapshot publicado en Cloud Storage, descargarlo (0 lecturas Firestore)
  // y aplicar únicamente los cambios posteriores a `colSnapRev`.
  if (colSnapRev > 0 && snapPath.isNotEmpty) {
    final (trailingUpserts, trailingDeletes) = _collapseOpsAfter(
      remoteMeta.recentOps,
      collection: collection,
      afterRevision: colSnapRev,
    );
    return CatalogSyncPlan(
      strategy: CatalogSyncStrategy.downloadSnapshot,
      targetRevision: remoteColRev,
      snapshotPath: snapPath,
      snapshotRevision: colSnapRev,
      upsertIds: trailingUpserts,
      deleteIds: trailingDeletes,
    );
  }

  return CatalogSyncPlan(
    strategy: CatalogSyncStrategy.fullFirestoreFetch,
    targetRevision: remoteColRev,
  );
}

(List<int>, List<int>) _collapseOpsAfter(
  List<CatalogChangeOp> ops, {
  required String collection,
  required int afterRevision,
}) {
  final latestById = <int, CatalogChangeOp>{};
  for (final op in ops) {
    if (op.col != collection) continue;
    if (op.rev <= afterRevision) continue;
    final prev = latestById[op.id];
    if (prev == null || op.rev >= prev.rev) {
      latestById[op.id] = op;
    }
  }

  final upserts = <int>[];
  final deletes = <int>[];
  for (final entry in latestById.entries) {
    if (entry.value.isDelete) {
      deletes.add(entry.key);
    } else {
      upserts.add(entry.key);
    }
  }
  upserts.sort();
  deletes.sort();
  return (upserts, deletes);
}

/// Servicio central de caché local + sincronización incremental del catálogo (1 lectura Firestore/sesión).
class CatalogSyncService {
  static const String syncCollection = 'app_config';
  static const String syncDocId = 'catalog_sync';
  static const int maxRecentOps = 80;

  /// Revisiones recién escritas por este propio dispositivo (evita re-descargar su propia edición).
  static final Set<int> _locallyAuthoredRevisions = <int>{};

  static bool isLocallyAuthoredRevision(int revision) =>
      _locallyAuthoredRevisions.contains(revision);

  /// Lee el caché persistente local (disco en móvil / IndexedDB en Web).
  static Future<CachedCatalogCollection?> readLocalCache(String collection) async {
    try {
      final raw = await CatalogLocalCacheStore.readRaw(collection);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final rev = (decoded['revision'] as num?)?.toInt() ?? 0;
      final rawHymns = decoded['hymns'];
      if (rawHymns is! List || rawHymns.isEmpty) return null;

      final hymns = <Map<String, dynamic>>[];
      for (final item in rawHymns) {
        if (item is Map) {
          hymns.add(Map<String, dynamic>.from(item));
        }
      }
      if (hymns.isEmpty) return null;
      return CachedCatalogCollection(revision: rev, hymns: hymns);
    } catch (e) {
      debugPrint('>>> [CatalogSync] Error decodificando caché local ($collection): $e');
      return null;
    }
  }

  /// Guarda la lista oficial de cantos y su revisión en el caché local persistente.
  static Future<void> writeLocalCache({
    required String collection,
    required int revision,
    required List<Map<String, dynamic>> hymns,
  }) async {
    try {
      final encoded = jsonEncode({
        'collection': collection,
        'revision': revision,
        'hymns': hymns,
      });
      await CatalogLocalCacheStore.writeRaw(collection, encoded);
    } catch (e) {
      debugPrint('>>> [CatalogSync] Error escribiendo caché local ($collection): $e');
    }
  }

  /// Descarga el snapshot JSON comprimido de una colección desde Cloud Storage (0 lecturas Firestore).
  static Future<CachedCatalogCollection?> downloadStorageSnapshot({
    required String collection,
    required String snapshotPath,
  }) async {
    try {
      final ref = FirebaseStorage.instance.ref(snapshotPath);
      String rawJson;
      if (kIsWeb) {
        // En Web usar getDownloadURL + http.get aprovecha directamente la caché HTTP del navegador y CORS.
        final url = await ref.getDownloadURL();
        final response = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 25));
        if (response.statusCode != 200) {
          throw Exception('HTTP ${response.statusCode}');
        }
        rawJson = utf8.decode(response.bodyBytes);
      } else {
        final bytes = await ref
            .getData(15 * 1024 * 1024)
            .timeout(const Duration(seconds: 25));
        if (bytes == null || bytes.isEmpty) return null;
        rawJson = utf8.decode(bytes);
      }

      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return null;
      final rev = (decoded['revision'] as num?)?.toInt() ?? 0;
      final rawHymns = decoded['hymns'];
      if (rawHymns is! List || rawHymns.isEmpty) return null;

      final hymns = <Map<String, dynamic>>[];
      for (final item in rawHymns) {
        if (item is Map) {
          hymns.add(Map<String, dynamic>.from(item));
        }
      }
      if (hymns.isEmpty) return null;
      return CachedCatalogCollection(revision: rev, hymns: hymns);
    } catch (e) {
      debugPrint('>>> [CatalogSync] Error descargando snapshot ($snapshotPath): $e');
      return null;
    }
  }

  /// Obtiene documentos puntuales por ID desde Firestore (1 lectura por canto modificado).
  static Future<Map<int, Map<String, dynamic>>> fetchHymnsByIds({
    required String collection,
    required List<int> ids,
  }) async {
    if (ids.isEmpty || Firebase.apps.isEmpty) return const {};
    final db = FirebaseFirestore.instance;
    final results = <int, Map<String, dynamic>>{};

    // Ejecutar en lotes paralelos de hasta 10 para velocidad sin saturar conexiones
    for (var i = 0; i < ids.length; i += 10) {
      final batch = ids.sublist(i, (i + 10).clamp(0, ids.length));
      final docs = await Future.wait(
        batch.map((id) => db.collection(collection).doc(id.toString()).get()),
      );
      for (var j = 0; j < batch.length; j++) {
        final snap = docs[j];
        if (snap.exists && snap.data() != null) {
          final data = Map<String, dynamic>.from(snap.data()!);
          data['id'] ??= batch[j];
          data['collection'] ??= collection;
          results[batch[j]] = data;
        }
      }
    }
    return results;
  }

  /// Notifica a `app_config/catalog_sync` que un administrador creó, editó, revisó o eliminó un canto.
  /// Devuelve la nueva revisión asignada (o `null` si falló sin conexión).
  static Future<int?> recordCatalogChange({
    required String collection,
    required int hymnId,
    required String op, // 'upsert' | 'delete'
  }) {
    return recordCatalogChanges([
      CatalogChangeOp(rev: 0, col: collection, id: hymnId, op: op),
    ]);
  }

  /// Notifica un lote de cambios (por ejemplo, al mover un canto entre colecciones) en una sola transacción.
  static Future<int?> recordCatalogChanges(List<CatalogChangeOp> changes) async {
    if (changes.isEmpty || Firebase.apps.isEmpty) return null;
    try {
      final db = FirebaseFirestore.instance;
      final syncRef = db.collection(syncCollection).doc(syncDocId);
      final nowIso = DateTime.now().toIso8601String();

      final assignedRev = await db.runTransaction<int>((tx) async {
        final snap = await tx.get(syncRef);
        final existing = snap.exists && snap.data() != null
            ? Map<String, dynamic>.from(snap.data()!)
            : <String, dynamic>{};

        final existingCols = existing['collections'] is Map
            ? Map<String, dynamic>.from(existing['collections'] as Map)
            : <String, dynamic>{};
        final existingOps = existing['recentOps'] is List
            ? List<dynamic>.from(existing['recentOps'] as List)
            : <dynamic>[];

        final prevRev = (existing['revision'] as num?)?.toInt() ?? 0;
        final globalSnapRev = (existing['snapshotRevision'] as num?)?.toInt() ?? 0;
        var nextRev = DateTime.now().millisecondsSinceEpoch;
        if (nextRev <= prevRev) nextRev = prevRev + 1;

        for (final change in changes) {
          final rev = nextRev;
          nextRev += 1;
          existingOps.add({
            'rev': rev,
            'col': change.col,
            'id': change.id,
            'op': change.isDelete ? 'delete' : 'upsert',
          });

          final prevColMap = existingCols[change.col] is Map
              ? Map<String, dynamic>.from(existingCols[change.col] as Map)
              : <String, dynamic>{};
          final prevColSnapRev =
              (prevColMap['snapshotRevision'] as num?)?.toInt() ?? globalSnapRev;
          existingCols[change.col] = {
            'revision': rev,
            'snapshotRevision': prevColSnapRev,
            'count': (prevColMap['count'] as num?)?.toInt() ?? 0,
          };
        }

        final finalRev = nextRev - 1;
        final trimmedOps = existingOps.length > maxRecentOps
            ? existingOps.sublist(existingOps.length - maxRecentOps)
            : existingOps;

        tx.set(
          syncRef,
          {
            'schemaVersion': '1.0',
            'revision': finalRev,
            'updatedAt': nowIso,
            'collections': existingCols,
            'recentOps': trimmedOps,
          },
          SetOptions(merge: true),
        );
        return finalRev;
      });

      _locallyAuthoredRevisions.add(assignedRev);
      if (_locallyAuthoredRevisions.length > 30) {
        _locallyAuthoredRevisions.remove(_locallyAuthoredRevisions.first);
      }
      return assignedRev;
    } catch (e) {
      debugPrint('>>> [CatalogSync] No se pudo actualizar catalog_sync: $e');
      return null;
    }
  }
}

/// Stream compartido único hacia `app_config/catalog_sync` (1 sola lectura Firestore para los 3 catálogos).
final catalogSyncMetaProvider = StreamProvider<CatalogSyncMeta?>((ref) {
  if (Firebase.apps.isEmpty) {
    return Stream.value(null);
  }
  return FirebaseFirestore.instance
      .collection(CatalogSyncService.syncCollection)
      .doc(CatalogSyncService.syncDocId)
      .snapshots()
      .map((doc) {
        if (!doc.exists || doc.data() == null) return null;
        return CatalogSyncMeta.fromMap(doc.data()!);
      });
});
