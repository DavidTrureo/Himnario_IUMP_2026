import 'package:flutter_test/flutter_test.dart';
import 'package:himnario_iump/core/services/app_telemetry_service.dart';
import 'package:himnario_iump/features/hymns/presentation/admin_devices_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppTelemetryService stable device ID deduplication', () {
    test('preserva ID existente al actualizar para no generar doble conteo', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        AppTelemetryService.keyDeviceId: 'dev_legacy_123456',
      });
      final prefs = await SharedPreferences.getInstance();

      final resolved = await AppTelemetryService.getOrCreateDeviceId(
        prefs,
        nativeIdFetcher: ({String? seedId}) async => 'and_should_not_override_existing',
      );

      expect(resolved, 'dev_legacy_123456');
    });

    test('usa el mismo ID nativo estable en reinstalaciones limpias', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefsInstall1 = await SharedPreferences.getInstance();

      final id1 = await AppTelemetryService.getOrCreateDeviceId(
        prefsInstall1,
        nativeIdFetcher: ({String? seedId}) async => 'and_a1b2c3d4e5f60718293a4b5c',
      );
      expect(id1, 'and_a1b2c3d4e5f60718293a4b5c');

      // Simular desinstalación completa (SharedPreferences vacío) + reinstalación
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefsReinstall = await SharedPreferences.getInstance();

      final id2 = await AppTelemetryService.getOrCreateDeviceId(
        prefsReinstall,
        nativeIdFetcher: ({String? seedId}) async => 'and_a1b2c3d4e5f60718293a4b5c',
      );

      expect(id2, id1);
    });

    test('cae suavemente al ID local cuando el canal nativo no está disponible (Web)', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();

      final id = await AppTelemetryService.getOrCreateDeviceId(
        prefs,
        nativeIdFetcher: ({String? seedId}) async => null,
      );

      expect(id.startsWith('dev_'), isTrue);
      expect(prefs.getString(AppTelemetryService.keyDeviceId), id);
    });
  });

  group('DeviceAnalyticsBreakdown real mobile vs Web separation', () {
    test('separa instalaciones móviles reales de sesiones Web y bajas FCM sin truncar inactivos', () {
      final now = DateTime(2026, 12, 14, 16, 0);
      final cutoff = now.subtract(const Duration(days: 30));

      final records = <Map<String, dynamic>>[
        // 2 Android activos (<30d)
        {
          'platform': 'android',
          'installStatus': 'active',
          'appVersion': '1.0.89+127',
          'lastSeenAt': now.subtract(const Duration(days: 2)),
        },
        {
          'platform': 'android',
          'installStatus': 'active',
          'appVersion': '1.0.88+126',
          'lastSeenAt': now.subtract(const Duration(days: 10)),
        },
        // 1 Android inactivo (>30d)
        {
          'platform': 'android',
          'installStatus': 'active',
          'appVersion': '1.0.80+118',
          'lastSeenAt': now.subtract(const Duration(days: 45)),
        },
        // 1 iPad activo (<30d)
        {
          'platform': 'ios',
          'installStatus': 'active',
          'appVersion': '1.0.89+127',
          'lastSeenAt': now.subtract(const Duration(hours: 3)),
        },
        // 2 Bajas confirmadas FCM (NO deben contar en App Instalada ni en Android/iOS vigentes)
        {
          'platform': 'android',
          'installStatus': 'uninstalled_fcm',
          'appVersion': '1.0.70+108',
          'lastSeenAt': now.subtract(const Duration(days: 60)),
        },
        {
          'platform': 'ios',
          'installStatus': 'uninstalled_fcm',
          'appVersion': '1.0.70+108',
          'lastSeenAt': now.subtract(const Duration(days: 40)),
        },
        // 3 sesiones Web (NO deben inflar App Instalada ni Activos móviles ni Versiones móviles)
        {
          'platform': 'web',
          'installStatus': 'active',
          'appVersion': '1.0.89+127',
          'lastSeenAt': now.subtract(const Duration(minutes: 5)),
        },
        {
          'platform': 'web',
          'installStatus': 'active',
          'appVersion': '1.0.88+126',
          'lastSeenAt': now.subtract(const Duration(days: 50)),
        },
        {
          'platform': 'web',
          'installStatus': 'active',
          'appVersion': '1.0.87+125',
          'lastSeenAt': now.subtract(const Duration(days: 1)),
        },
      ];

      final breakdown = DeviceAnalyticsBreakdown.compute(
        records,
        cutoffDate: cutoff,
      );

      expect(breakdown.mobileInstalledTotal, 4); // 2+1 Android + 1 iOS
      expect(breakdown.mobileActive30d, 3); // 2 Android + 1 iOS
      expect(breakdown.mobileInactive30d, 1); // 1 Android (>30d)
      expect(breakdown.uninstalledFcm, 2);
      expect(breakdown.androidActiveAndInactive, 3);
      expect(breakdown.iosActiveAndInactive, 1);
      expect(breakdown.webSessions, 3);
      expect(breakdown.mobileVersionBreakdown, {
        '1.0.89+127': 2,
        '1.0.88+126': 1,
        '1.0.80+118': 1,
      });
    });
  });
}
