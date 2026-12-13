import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'catalog_sync_service.dart';

class AuditLogEntry {
  final String docId;
  final String action; // create | update | review | move | delete | restore
  final String collection; // iump | especiales | coros
  final int hymnId;
  final String hymnTitle;
  final String actorName;
  final String actorEmail;
  final String summary;
  final DateTime? timestamp;
  final Map<String, dynamic>? previousSnapshot;
  final String? targetCollection;
  final int? targetHymnId;

  const AuditLogEntry({
    required this.docId,
    required this.action,
    required this.collection,
    required this.hymnId,
    required this.hymnTitle,
    required this.actorName,
    required this.actorEmail,
    required this.summary,
    this.timestamp,
    this.previousSnapshot,
    this.targetCollection,
    this.targetHymnId,
  });

  factory AuditLogEntry.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? const <String, dynamic>{};
    DateTime? ts;
    final rawTs = data['timestamp'];
    if (rawTs is Timestamp) {
      ts = rawTs.toDate();
    } else if (rawTs is String) {
      ts = DateTime.tryParse(rawTs);
    }

    Map<String, dynamic>? prev;
    if (data['previousSnapshot'] is Map) {
      prev = Map<String, dynamic>.from(data['previousSnapshot'] as Map);
    }

    return AuditLogEntry(
      docId: doc.id,
      action: (data['action'] ?? 'update').toString(),
      collection: (data['collection'] ?? 'especiales').toString(),
      hymnId: (data['hymnId'] is num) ? (data['hymnId'] as num).toInt() : 0,
      hymnTitle: (data['hymnTitle'] ?? 'Sin título').toString(),
      actorName: (data['actorName'] ?? 'Admin').toString(),
      actorEmail: (data['actorEmail'] ?? '').toString(),
      summary: (data['summary'] ?? '').toString(),
      timestamp: ts,
      previousSnapshot: prev,
      targetCollection: data['targetCollection'] as String?,
      targetHymnId:
          (data['targetHymnId'] is num) ? (data['targetHymnId'] as num).toInt() : null,
    );
  }
}

class DeletedHymnRecord {
  final String docId;
  final String originalCollection;
  final int originalId;
  final String title;
  final String deletedBy;
  final String deletedByEmail;
  final DateTime? deletedAt;
  final String? reason;
  final Map<String, dynamic> hymnData;

  const DeletedHymnRecord({
    required this.docId,
    required this.originalCollection,
    required this.originalId,
    required this.title,
    required this.deletedBy,
    required this.deletedByEmail,
    required this.hymnData,
    this.deletedAt,
    this.reason,
  });

  factory DeletedHymnRecord.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? const <String, dynamic>{};
    DateTime? ts;
    final rawTs = data['deletedAt'];
    if (rawTs is Timestamp) {
      ts = rawTs.toDate();
    } else if (rawTs is String) {
      ts = DateTime.tryParse(rawTs);
    }

    final hymnMap = data['hymnData'] is Map
        ? Map<String, dynamic>.from(data['hymnData'] as Map)
        : <String, dynamic>{};

    return DeletedHymnRecord(
      docId: doc.id,
      originalCollection: (data['originalCollection'] ?? 'especiales').toString(),
      originalId: (data['originalId'] is num) ? (data['originalId'] as num).toInt() : 0,
      title: (data['title'] ?? 'Sin título').toString(),
      deletedBy: (data['deletedBy'] ?? 'Admin').toString(),
      deletedByEmail: (data['deletedByEmail'] ?? '').toString(),
      deletedAt: ts,
      reason: data['reason'] as String?,
      hymnData: hymnMap,
    );
  }
}

class CloudBackupSummary {
  final String fileName;
  final String createdAt;
  final int sizeBytes;
  final int totalHymns;
  final String trigger;
  final String triggeredBy;

  const CloudBackupSummary({
    required this.fileName,
    required this.createdAt,
    required this.sizeBytes,
    required this.totalHymns,
    required this.trigger,
    required this.triggeredBy,
  });

  factory CloudBackupSummary.fromMap(Map<String, dynamic> map) {
    return CloudBackupSummary(
      fileName: (map['fileName'] ?? '').toString(),
      createdAt: (map['createdAt'] ?? '').toString(),
      sizeBytes: (map['sizeBytes'] is num) ? (map['sizeBytes'] as num).toInt() : 0,
      totalHymns: (map['totalHymns'] is num) ? (map['totalHymns'] as num).toInt() : 0,
      trigger: (map['trigger'] ?? 'scheduled').toString(),
      triggeredBy: (map['triggeredBy'] ?? 'sistema').toString(),
    );
  }
}

class MissingBackupHymn {
  final String collection;
  final String docId;
  final int id;
  final String title;
  final String tone;
  final bool hasAudio;
  final int sheetMusicCount;

  const MissingBackupHymn({
    required this.collection,
    required this.docId,
    required this.id,
    required this.title,
    required this.tone,
    required this.hasAudio,
    required this.sheetMusicCount,
  });

  factory MissingBackupHymn.fromMap(Map<String, dynamic> map) {
    return MissingBackupHymn(
      collection: (map['collection'] ?? '').toString(),
      docId: (map['docId'] ?? '').toString(),
      id: (map['id'] is num) ? (map['id'] as num).toInt() : 0,
      title: (map['title'] ?? 'Sin título').toString(),
      tone: (map['tone'] ?? '').toString(),
      hasAudio: map['hasAudio'] == true,
      sheetMusicCount:
          (map['sheetMusicCount'] is num) ? (map['sheetMusicCount'] as num).toInt() : 0,
    );
  }
}

/// Servicio central de bitácora inmutable (`audit_logs`), papelera de reciclaje
/// (`deleted_hymns`) y recuperación desde respaldos automáticos en Cloud Storage.
class HymnAuditService {
  static const String auditLogsCollection = 'audit_logs';
  static const String deletedHymnsCollection = 'deleted_hymns';

  static const Set<String> _validCollections = {'iump', 'especiales', 'coros'};
  static const Set<String> _validActions = {
    'create',
    'update',
    'review',
    'move',
    'delete',
    'restore',
  };
  static const Set<String> superAdminEmails = {
    'admin@himnario.com',
    'david@himnario.com',
  };

  static bool isCurrentUserSuperAdmin() {
    if (Firebase.apps.isEmpty) return false;
    final email = FirebaseAuth.instance.currentUser?.email?.trim().toLowerCase() ?? '';
    return superAdminEmails.contains(email);
  }

  static String _resolveActorEmail() {
    if (Firebase.apps.isEmpty) return 'admin@himnario.com';
    return FirebaseAuth.instance.currentUser?.email?.trim().toLowerCase() ??
        'admin@himnario.com';
  }

  static String _clampString(String value, int maxLen, {String fallback = 'Sin datos'}) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return fallback;
    return trimmed.length > maxLen ? trimmed.substring(0, maxLen) : trimmed;
  }

  /// Limpia un mapa de snapshot para que sea 100% serializable en Firestore
  static Map<String, dynamic>? sanitizeSnapshot(Map<String, dynamic>? raw) {
    if (raw == null || raw.isEmpty) return null;
    final out = <String, dynamic>{};
    raw.forEach((key, value) {
      if (value is Timestamp) {
        out[key] = value.toDate().toIso8601String();
      } else if (value is DateTime) {
        out[key] = value.toIso8601String();
      } else if (value is List) {
        out[key] = value.map((e) => e is Timestamp ? e.toDate().toIso8601String() : e).toList();
      } else if (value is Map || value is String || value is num || value is bool || value == null) {
        out[key] = value;
      } else {
        out[key] = value.toString();
      }
    });
    return out;
  }

  /// Construye un payload estrictamente validado para `audit_logs/{logId}`.
  static Map<String, Object?> buildAuditLogPayload({
    required String action,
    required String collection,
    required int hymnId,
    required String hymnTitle,
    required String actorName,
    required String actorEmail,
    required String summary,
    Map<String, dynamic>? previousSnapshot,
    String? targetCollection,
    int? targetHymnId,
  }) {
    final safeAction = _validActions.contains(action) ? action : 'update';
    final safeCol = _validCollections.contains(collection) ? collection : 'especiales';

    final payload = <String, Object?>{
      'action': safeAction,
      'collection': safeCol,
      'hymnId': hymnId,
      'hymnTitle': _clampString(hymnTitle, 300, fallback: 'Sin título'),
      'actorName': _clampString(actorName, 100, fallback: 'Admin'),
      'actorEmail': _clampString(actorEmail, 200, fallback: 'admin@himnario.com'),
      'summary': _clampString(summary, 500, fallback: safeAction),
      'timestamp': FieldValue.serverTimestamp(),
      'previousSnapshot': sanitizeSnapshot(previousSnapshot),
    };

    if (targetCollection != null && _validCollections.contains(targetCollection)) {
      payload['targetCollection'] = targetCollection;
    }
    if (targetHymnId != null) {
      payload['targetHymnId'] = targetHymnId;
    }

    return payload;
  }

  /// Registra un evento inmutable en `audit_logs`. Nunca bloquea ni lanza hacia la UI.
  static Future<void> recordAction({
    required String action,
    required String collection,
    required int hymnId,
    required String hymnTitle,
    required String actorName,
    required String summary,
    Map<String, dynamic>? previousSnapshot,
    String? targetCollection,
    int? targetHymnId,
  }) async {
    if (Firebase.apps.isEmpty) return;
    try {
      final email = _resolveActorEmail();
      final payload = buildAuditLogPayload(
        action: action,
        collection: collection,
        hymnId: hymnId,
        hymnTitle: hymnTitle,
        actorName: actorName,
        actorEmail: email,
        summary: summary,
        previousSnapshot: previousSnapshot,
        targetCollection: targetCollection,
        targetHymnId: targetHymnId,
      );
      await FirebaseFirestore.instance.collection(auditLogsCollection).add(payload);
    } catch (e) {
      debugPrint('>>> [AuditLog] Advertencia registrando log ($action): $e');
    }
  }

  /// Archiva una copia íntegra de un canto en la papelera `deleted_hymns` ANTES de borrarlo.
  static Future<void> archiveDeletedHymn({
    required String collection,
    required int hymnId,
    required String title,
    required Map<String, dynamic> hymnData,
    required String deletedBy,
    String? reason,
  }) async {
    if (Firebase.apps.isEmpty) return;
    final safeCol = _validCollections.contains(collection) ? collection : 'especiales';
    final email = _resolveActorEmail();
    final safeData = sanitizeSnapshot(hymnData) ?? <String, dynamic>{'id': hymnId, 'title': title};

    final payload = <String, Object?>{
      'originalCollection': safeCol,
      'originalId': hymnId,
      'title': _clampString(title, 300, fallback: 'Sin título'),
      'deletedBy': _clampString(deletedBy, 100, fallback: 'Admin'),
      'deletedByEmail': _clampString(email, 200, fallback: 'admin@himnario.com'),
      'deletedAt': FieldValue.serverTimestamp(),
      'hymnData': safeData,
      'reason': reason != null && reason.trim().isNotEmpty
          ? _clampString(reason, 500)
          : null,
    };

    await FirebaseFirestore.instance.collection(deletedHymnsCollection).add(payload);
  }

  /// Restaura un canto desde la papelera `deleted_hymns` hacia su colección original
  /// y registra la restauración en `audit_logs`.
  static Future<void> restoreDeletedHymn(
    DeletedHymnRecord record, {
    required String actorName,
  }) async {
    final db = FirebaseFirestore.instance;
    final restoredData = Map<String, dynamic>.from(record.hymnData);
    restoredData['id'] = record.originalId;
    restoredData['collection'] = record.originalCollection;
    restoredData['lastEditedBy'] = actorName;
    restoredData['lastEditedAt'] = DateTime.now().toIso8601String();

    await db
        .collection(record.originalCollection)
        .doc(record.originalId.toString())
        .set(restoredData);

    await CatalogSyncService.recordCatalogChange(
      collection: record.originalCollection,
      hymnId: record.originalId,
      op: 'upsert',
    );

    await recordAction(
      action: 'restore',
      collection: record.originalCollection,
      hymnId: record.originalId,
      hymnTitle: record.title,
      actorName: actorName,
      summary: 'Restauró canto desde Papelera (eliminado previamente por ${record.deletedBy})',
    );

    // Solo Super-Admin tiene permiso en Firestore Rules para sacar de papelera tras restaurar
    if (isCurrentUserSuperAdmin()) {
      await db.collection(deletedHymnsCollection).doc(record.docId).delete();
    }
  }

  /// Revierte un canto a su estado exacto anterior guardado en `previousSnapshot` de un log.
  static Future<void> revertFromAuditLog(
    AuditLogEntry entry, {
    required String actorName,
  }) async {
    final prev = entry.previousSnapshot;
    if (prev == null || prev.isEmpty) {
      throw StateError('Este registro no tiene una versión anterior restaurable.');
    }

    final db = FirebaseFirestore.instance;
    final restoredData = Map<String, dynamic>.from(prev);
    restoredData['id'] = entry.hymnId;
    restoredData['collection'] = entry.collection;
    restoredData['lastEditedBy'] = actorName;
    restoredData['lastEditedAt'] = DateTime.now().toIso8601String();

    await db
        .collection(entry.collection)
        .doc(entry.hymnId.toString())
        .set(restoredData);

    await CatalogSyncService.recordCatalogChange(
      collection: entry.collection,
      hymnId: entry.hymnId,
      op: 'upsert',
    );

    await recordAction(
      action: 'restore',
      collection: entry.collection,
      hymnId: entry.hymnId,
      hymnTitle: (restoredData['title'] ?? entry.hymnTitle).toString(),
      actorName: actorName,
      summary: 'Revirtió canto a versión previa antes del cambio de ${entry.actorName}',
    );
  }

  /// Vacía definitivamente un elemento de la papelera (solo Super-Admin).
  static Future<void> purgeDeletedHymn(String trashDocId) async {
    await FirebaseFirestore.instance
        .collection(deletedHymnsCollection)
        .doc(trashDocId)
        .delete();
  }

  /// Stream en tiempo real de la bitácora inmutable de auditoría.
  static Stream<List<AuditLogEntry>> watchAuditLogs({int limit = 150}) {
    return FirebaseFirestore.instance
        .collection(auditLogsCollection)
        .orderBy('timestamp', descending: true)
        .limit(limit)
        .snapshots()
        .map((snap) => snap.docs.map(AuditLogEntry.fromDoc).toList());
  }

  /// Stream en tiempo real de la papelera de cantos eliminados.
  static Stream<List<DeletedHymnRecord>> watchDeletedHymns({int limit = 100}) {
    return FirebaseFirestore.instance
        .collection(deletedHymnsCollection)
        .orderBy('deletedAt', descending: true)
        .limit(limit)
        .snapshots()
        .map((snap) => snap.docs.map(DeletedHymnRecord.fromDoc).toList());
  }

  /// Ejecuta un respaldo inmediato del catálogo en Google Cloud Storage.
  static Future<CloudBackupSummary> runManualCloudBackup() async {
    final callable = FirebaseFunctions.instance.httpsCallable('runManualCatalogBackup');
    final result = await callable.call();
    final data = Map<String, dynamic>.from(result.data as Map);
    return CloudBackupSummary.fromMap(data);
  }

  /// Lista los respaldos automáticos y manuales almacenados en Cloud Storage.
  static Future<List<CloudBackupSummary>> listCloudBackups() async {
    final callable = FirebaseFunctions.instance.httpsCallable('listCatalogBackups');
    final result = await callable.call();
    final data = Map<String, dynamic>.from(result.data as Map);
    final rawList = (data['backups'] as List?) ?? const [];
    return rawList
        .whereType<Map>()
        .map((m) => CloudBackupSummary.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  /// Compara un respaldo en Cloud Storage contra Firestore actual y devuelve los cantos borrados.
  static Future<List<MissingBackupHymn>> inspectCloudBackupMissing(String fileName) async {
    final callable =
        FirebaseFunctions.instance.httpsCallable('inspectCloudBackupMissingHymns');
    final result = await callable.call({'fileName': fileName});
    final data = Map<String, dynamic>.from(result.data as Map);
    final rawList = (data['missing'] as List?) ?? const [];
    return rawList
        .whereType<Map>()
        .map((m) => MissingBackupHymn.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  /// Restaura uno o todos los cantos borrados directamente desde Cloud Storage (solo Super-Admin).
  static Future<int> restoreFromCloudBackup({
    required String fileName,
    bool restoreAllMissing = false,
    String? collection,
    String? docId,
  }) async {
    final callable =
        FirebaseFunctions.instance.httpsCallable('restoreHymnsFromCloudBackup');
    final result = await callable.call({
      'fileName': fileName,
      'restoreAllMissing': restoreAllMissing,
      if (collection != null) 'collection': collection,
      if (docId != null) 'docId': docId,
    });
    final data = Map<String, dynamic>.from(result.data as Map);
    return (data['restoredCount'] is num) ? (data['restoredCount'] as num).toInt() : 0;
  }
}
