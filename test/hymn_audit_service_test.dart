import 'package:flutter_test/flutter_test.dart';
import 'package:himnario_iump/core/services/hymn_audit_service.dart';

void main() {
  group('HymnAuditService payload & schema validation', () {
    test('buildAuditLogPayload produces Firestore-Rules-compliant keys and bounds', () {
      final payload = HymnAuditService.buildAuditLogPayload(
        action: 'delete',
        collection: 'especiales',
        hymnId: 1128,
        hymnTitle: 'REY MESÍAS',
        actorName: 'David',
        actorEmail: 'david@himnario.com',
        summary: 'Eliminó canto por prueba',
        previousSnapshot: {'id': 1128, 'title': 'REY MESÍAS', 'lyrics': 'Letra'},
      );

      expect(payload['action'], 'delete');
      expect(payload['collection'], 'especiales');
      expect(payload['hymnId'], 1128);
      expect(payload['hymnTitle'], 'REY MESÍAS');
      expect(payload['actorName'], 'David');
      expect(payload['actorEmail'], 'david@himnario.com');
      expect(payload['summary'], 'Eliminó canto por prueba');
      expect(payload['timestamp'], isNotNull);
      expect(payload['previousSnapshot'], isA<Map<String, dynamic>>());

      // Verify only Firestore-Rules-allowed keys are present
      const allowedKeys = {
        'action',
        'collection',
        'hymnId',
        'hymnTitle',
        'actorName',
        'actorEmail',
        'summary',
        'timestamp',
        'previousSnapshot',
        'targetCollection',
        'targetHymnId',
      };
      expect(payload.keys.every(allowedKeys.contains), isTrue);
    });

    test('sanitizeSnapshot converts DateTime values to ISO strings safely', () {
      final now = DateTime.utc(2026, 12, 1, 17, 0);
      final sanitized = HymnAuditService.sanitizeSnapshot({
        'id': 42,
        'title': 'TEST',
        'updatedAt': now,
      });

      expect(sanitized, isNotNull);
      expect(sanitized!['updatedAt'], now.toIso8601String());
      expect(sanitized['id'], 42);
    });

    test('buildAuditLogPayload clamps oversized strings to Firestore Rules limits', () {
      final huge = 'A' * 1000;
      final payload = HymnAuditService.buildAuditLogPayload(
        action: 'invalid_action_fallback',
        collection: 'unknown_col',
        hymnId: 1,
        hymnTitle: huge,
        actorName: huge,
        actorEmail: 'david@himnario.com',
        summary: huge,
      );

      expect(payload['action'], 'update');
      expect(payload['collection'], 'especiales');
      expect((payload['hymnTitle'] as String).length, 300);
      expect((payload['actorName'] as String).length, 100);
      expect((payload['summary'] as String).length, 500);
    });
  });
}
