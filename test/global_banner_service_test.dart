import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:himnario_iump/core/services/global_banner_service.dart';

void main() {
  group('GlobalBannerService UX rules', () {
    final now = DateTime.utc(2026, 12, 10, 17, 0);

    test('isVersionOlderThan compares semantic versions accurately', () {
      expect(GlobalBannerService.isVersionOlderThan('1.0.82', '1.0.83'), isTrue);
      expect(GlobalBannerService.isVersionOlderThan('1.0.83', '1.0.83'), isFalse);
      expect(GlobalBannerService.isVersionOlderThan('1.0.84', '1.0.83'), isFalse);
      expect(GlobalBannerService.isVersionOlderThan('1.0.83+121', '1.0.84'), isTrue);
      expect(GlobalBannerService.isVersionOlderThan('1.0.84+122', '1.0.84'), isFalse);
      expect(GlobalBannerService.isVersionOlderThan('1.1.0', '1.0.99'), isFalse);
    });

    test('hides banner when dismissed, inactive, or expired', () {
      final activeBanner = GlobalBannerConfig(
        id: 'banner_1',
        active: true,
        title: 'Aviso',
        message: 'Mensaje de prueba',
        expiresAt: now.add(const Duration(days: 2)),
      );

      // Visible by default
      expect(
        GlobalBannerService.shouldShowBanner(
          banner: activeBanner,
          dismissedBannerId: null,
          currentAppVersion: '1.0.83',
          now: now,
          isWeb: false,
          platform: TargetPlatform.android,
        ),
        isTrue,
      );

      // Hidden when user dismissed this exact ID
      expect(
        GlobalBannerService.shouldShowBanner(
          banner: activeBanner,
          dismissedBannerId: 'banner_1',
          currentAppVersion: '1.0.83',
          now: now,
          isWeb: false,
          platform: TargetPlatform.android,
        ),
        isFalse,
      );

      // Shown again when a NEW banner ID is published
      expect(
        GlobalBannerService.shouldShowBanner(
          banner: activeBanner,
          dismissedBannerId: 'banner_old',
          currentAppVersion: '1.0.83',
          now: now,
          isWeb: false,
          platform: TargetPlatform.android,
        ),
        isTrue,
      );

      // Hidden when expired
      final expiredBanner = GlobalBannerConfig(
        id: 'banner_2',
        active: true,
        title: 'Viejo',
        message: 'Ya venció',
        expiresAt: now.subtract(const Duration(minutes: 1)),
      );
      expect(
        GlobalBannerService.shouldShowBanner(
          banner: expiredBanner,
          dismissedBannerId: null,
          currentAppVersion: '1.0.83',
          now: now,
          isWeb: false,
          platform: TargetPlatform.android,
        ),
        isFalse,
      );
    });

    test('Play Store update banner only shows on outdated Android devices (never Web/iOS or up-to-date Android)', () {
      final playUpdate = GlobalBannerConfig(
        id: 'banner_upd',
        active: true,
        title: 'Nueva versión 1.0.84',
        message: 'Actualiza en Google Play',
        type: 'update',
        minAppVersion: '1.0.84',
        actionUrl: GlobalBannerService.playStoreUrl,
        actionLabel: 'Actualizar',
        expiresAt: now.add(const Duration(days: 7)),
      );

      // Outdated Android -> SHOW
      expect(
        GlobalBannerService.shouldShowBanner(
          banner: playUpdate,
          dismissedBannerId: null,
          currentAppVersion: '1.0.83',
          now: now,
          isWeb: false,
          platform: TargetPlatform.android,
        ),
        isTrue,
      );

      // Up-to-date Android -> HIDE
      expect(
        GlobalBannerService.shouldShowBanner(
          banner: playUpdate,
          dismissedBannerId: null,
          currentAppVersion: '1.0.84',
          now: now,
          isWeb: false,
          platform: TargetPlatform.android,
        ),
        isFalse,
      );

      // Web -> HIDE Play Store update nag
      expect(
        GlobalBannerService.shouldShowBanner(
          banner: playUpdate,
          dismissedBannerId: null,
          currentAppVersion: '1.0.83',
          now: now,
          isWeb: true,
          platform: TargetPlatform.macOS,
        ),
        isFalse,
      );

      // iPad/iOS -> HIDE Play Store update nag
      expect(
        GlobalBannerService.shouldShowBanner(
          banner: playUpdate,
          dismissedBannerId: null,
          currentAppVersion: '1.0.83',
          now: now,
          isWeb: false,
          platform: TargetPlatform.iOS,
        ),
        isFalse,
      );
    });
  });
}
