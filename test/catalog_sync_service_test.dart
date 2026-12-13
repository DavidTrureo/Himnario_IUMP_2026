import 'package:flutter_test/flutter_test.dart';
import 'package:himnario_iump/core/services/catalog_sync_service.dart';

void main() {
  CatalogSyncMeta buildMeta({
    int revision = 1000,
    int snapshotRevision = 900,
    Map<String, CatalogCollectionMeta>? collections,
    List<CatalogChangeOp> recentOps = const [],
  }) {
    return CatalogSyncMeta(
      revision: revision,
      snapshotRevision: snapshotRevision,
      snapshotPaths: const {
        'iump': 'catalog_snapshots/iump_latest.json',
        'especiales': 'catalog_snapshots/especiales_latest.json',
        'coros': 'catalog_snapshots/coros_latest.json',
      },
      collections: collections ??
          {
            'iump': CatalogCollectionMeta(
              revision: revision,
              snapshotRevision: snapshotRevision,
              count: 405,
            ),
            'especiales': CatalogCollectionMeta(
              revision: revision,
              snapshotRevision: snapshotRevision,
              count: 1705,
            ),
            'coros': CatalogCollectionMeta(
              revision: revision,
              snapshotRevision: snapshotRevision,
              count: 890,
            ),
          },
      recentOps: recentOps,
    );
  }

  group('planCatalogSyncAction (motor de ahorro 99.8% lecturas Firestore)', () {
    test('sin documento remoto catalog_sync usa fallback seguro fullFirestoreFetch', () {
      final plan = planCatalogSyncAction(
        collection: 'iump',
        localRevision: 0,
        remoteMeta: null,
      );
      expect(plan.strategy, CatalogSyncStrategy.fullFirestoreFetch);
    });

    test('caché local al día produce upToDate (0 lecturas adicionales)', () {
      final meta = buildMeta(revision: 1500, snapshotRevision: 1000);
      final plan = planCatalogSyncAction(
        collection: 'especiales',
        localRevision: 1500,
        remoteMeta: meta,
      );
      expect(plan.strategy, CatalogSyncStrategy.upToDate);
      expect(plan.upsertIds, isEmpty);
      expect(plan.deleteIds, isEmpty);
    });

    test('instalación nueva (localRevision == 0) descarga snapshot Storage + deltas posteriores', () {
      final meta = buildMeta(
        revision: 1050,
        snapshotRevision: 1000,
        recentOps: const [
          CatalogChangeOp(rev: 1010, col: 'especiales', id: 42, op: 'upsert'),
          CatalogChangeOp(rev: 1020, col: 'especiales', id: 99, op: 'delete'),
          CatalogChangeOp(rev: 1030, col: 'iump', id: 7, op: 'upsert'),
        ],
      );

      final plan = planCatalogSyncAction(
        collection: 'especiales',
        localRevision: 0,
        remoteMeta: meta,
      );

      expect(plan.strategy, CatalogSyncStrategy.downloadSnapshot);
      expect(plan.snapshotPath, 'catalog_snapshots/especiales_latest.json');
      expect(plan.upsertIds, [42]);
      expect(plan.deleteIds, [99]);
      expect(plan.targetRevision, 1050);
    });

    test('caché reciente aplica incrementalDelta colapsando múltiples cambios del mismo ID', () {
      final meta = buildMeta(
        revision: 1060,
        snapshotRevision: 1000,
        recentOps: const [
          CatalogChangeOp(rev: 1010, col: 'iump', id: 12, op: 'upsert'),
          CatalogChangeOp(rev: 1020, col: 'iump', id: 12, op: 'delete'), // editado y luego borrado -> delete
          CatalogChangeOp(rev: 1030, col: 'iump', id: 25, op: 'delete'),
          CatalogChangeOp(rev: 1040, col: 'iump', id: 25, op: 'upsert'), // borrado y restaurado -> upsert
          CatalogChangeOp(rev: 1050, col: 'iump', id: 88, op: 'upsert'),
          CatalogChangeOp(rev: 1060, col: 'coros', id: 5, op: 'upsert'), // otra colección -> ignorar
        ],
      );

      final plan = planCatalogSyncAction(
        collection: 'iump',
        localRevision: 1005,
        remoteMeta: meta,
      );

      expect(plan.strategy, CatalogSyncStrategy.incrementalDelta);
      expect(plan.upsertIds, [25, 88]);
      expect(plan.deleteIds, [12]);
      expect(plan.targetRevision, 1060);
    });

    test('caché más antiguo que el último snapshot diario descarga snapshot Storage (0 lecturas base)', () {
      final meta = buildMeta(
        revision: 2050,
        snapshotRevision: 2000,
        recentOps: const [
          CatalogChangeOp(rev: 2020, col: 'coros', id: 15, op: 'upsert'),
        ],
      );

      final plan = planCatalogSyncAction(
        collection: 'coros',
        localRevision: 1500,
        remoteMeta: meta,
      );

      expect(plan.strategy, CatalogSyncStrategy.downloadSnapshot);
      expect(plan.upsertIds, [15]);
      expect(plan.deleteIds, isEmpty);
    });

    test('si la ventana de recentOps (>=80) se llenó y dejó atrás localRevision, descarga snapshot seguro', () {
      final ops = List.generate(
        80,
        (i) => CatalogChangeOp(
          rev: 1100 + i,
          col: 'especiales',
          id: i + 1,
          op: 'upsert',
        ),
      );
      final meta = buildMeta(
        revision: 1179,
        snapshotRevision: 1000,
        recentOps: ops,
      );

      final plan = planCatalogSyncAction(
        collection: 'especiales',
        localRevision: 1050, // menor que el oldestOp (1100)
        remoteMeta: meta,
      );

      expect(plan.strategy, CatalogSyncStrategy.downloadSnapshot);
    });

    test('CatalogSyncMeta.fromMap deserializa y ordena recentOps correctamente', () {
      final meta = CatalogSyncMeta.fromMap({
        'revision': 2000,
        'snapshotRevision': 1800,
        'snapshotPaths': {
          'iump': 'catalog_snapshots/iump_latest.json',
        },
        'collections': {
          'iump': {'revision': 2000, 'snapshotRevision': 1800, 'count': 405},
        },
        'recentOps': [
          {'rev': 1950, 'col': 'iump', 'id': 10, 'op': 'upsert'},
          {'rev': 1900, 'col': 'iump', 'id': 3, 'op': 'delete'},
        ],
      });

      expect(meta.collectionRevision('iump'), 2000);
      expect(meta.collectionSnapshotRevision('iump'), 1800);
      expect(meta.recentOps.map((e) => e.rev).toList(), [1900, 1950]);
    });
  });
}
