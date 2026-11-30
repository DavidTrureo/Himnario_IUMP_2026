import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:himnario_iump/features/hymns/domain/hymn.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Hymn Audit Model Tests', () {
    test('Hymn serialization and copyWith correctly preserves reviewedBy, lastEditedBy, lastEditedAt', () {
      final now = DateTime.now().toIso8601String();
      final hymn = Hymn(
        id: 1,
        title: 'CANTAD ALEGRES A DIOS',
        toneNote: 'SOL',
        beats: '4',
        timeSignature: '4/4',
        lyrics: 'Cantad alegres a Dios habitantes de toda la tierra...',
        collection: 'iump',
        reviewedAt: now,
        reviewedBy: 'David',
        lastEditedBy: 'David',
        lastEditedAt: now,
      );

      expect(hymn.reviewedBy, 'David');
      expect(hymn.lastEditedBy, 'David');
      expect(hymn.lastEditedAt, now);
      expect(hymn.isReviewed, isTrue);

      final json = hymn.toJson();
      expect(json['reviewedBy'], 'David');
      expect(json['lastEditedBy'], 'David');
      expect(json['lastEditedAt'], now);

      final fromJson = Hymn.fromJson(json, 'iump');
      expect(fromJson.reviewedBy, 'David');
      expect(fromJson.lastEditedBy, 'David');
      expect(fromJson.lastEditedAt, now);

      // Probamos copyWith para María Paz
      final updated = hymn.copyWith(
        reviewedBy: 'María Paz',
        lastEditedBy: 'María Paz',
      );
      expect(updated.reviewedBy, 'María Paz');
      expect(updated.lastEditedBy, 'María Paz');

      // Probamos clearReviewedAt / clearReviewedBy
      final cleared = updated.copyWith(
        clearReviewedAt: true,
      );
      expect(cleared.reviewedAt, isNull);
      expect(cleared.reviewedBy, isNull);
      expect(cleared.isReviewed, isFalse);
    });
  });

  group('Admin Name and Preference Tests', () {
    test('CurrentAdminNameNotifier correctly updates and saves active admin name', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(currentAdminNameProvider.notifier);
      
      await notifier.setName('David');
      expect(container.read(currentAdminNameProvider), 'David');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('admin_active_name'), 'David');

      await notifier.setName('María Paz');
      expect(container.read(currentAdminNameProvider), 'María Paz');
      expect(prefs.getString('admin_active_name'), 'María Paz');

      await notifier.setName(null);
      expect(container.read(currentAdminNameProvider), isNull);
      expect(prefs.getString('admin_active_name'), isNull);
    });
  });
}
