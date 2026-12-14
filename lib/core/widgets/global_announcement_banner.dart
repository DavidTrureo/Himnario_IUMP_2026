import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/app_update_service.dart';
import '../services/global_banner_service.dart';

/// Banner de aviso global sutil, compacto y descartable para la pantalla de Inicio.
/// Jamás se muestra sobre letras, acordes, partituras ni proyección.
class GlobalAnnouncementBanner extends ConsumerWidget {
  const GlobalAnnouncementBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final banner = ref.watch(globalBannerProvider).asData?.value;
    final dismissedId = ref.watch(dismissedBannerIdProvider);
    final appVersion = ref.watch(currentAppVersionProvider).asData?.value ?? '';

    final visible = GlobalBannerService.shouldShowBanner(
      banner: banner,
      dismissedBannerId: dismissedId,
      currentAppVersion: appVersion,
      now: DateTime.now(),
      isWeb: kIsWeb,
      platform: defaultTargetPlatform,
    );

    if (!visible || banner == null) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final (accentColor, iconData) = switch (banner.type) {
      'update' => (const Color(0xFF10B981), Icons.system_update_rounded),
      'event' => (const Color(0xFFF59E0B), Icons.campaign_rounded),
      _ => (const Color(0xFF0EA5E9), Icons.info_outline_rounded),
    };

    final hasAction =
        banner.actionUrl != null && banner.actionUrl!.isNotEmpty;
    final actionText = (banner.actionLabel != null && banner.actionLabel!.isNotEmpty)
        ? banner.actionLabel!
        : (banner.type == 'update' ? 'Actualizar' : 'Ver');

    return AnimatedSize(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? [
                      accentColor.withValues(alpha: 0.16),
                      const Color(0xFF1E293B).withValues(alpha: 0.92),
                    ]
                  : [
                      accentColor.withValues(alpha: 0.10),
                      Colors.white,
                    ],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: accentColor.withValues(alpha: isDark ? 0.40 : 0.30),
              width: 1.1,
            ),
            boxShadow: [
              BoxShadow(
                color: accentColor.withValues(alpha: isDark ? 0.14 : 0.08),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 1),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(iconData, color: accentColor, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (banner.title.isNotEmpty)
                      Text(
                        banner.title,
                        style: GoogleFonts.outfit(
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                    if (banner.message.isNotEmpty) ...[
                      if (banner.title.isNotEmpty) const SizedBox(height: 2),
                      Text(
                        banner.message,
                        style: GoogleFonts.nunito(
                          fontSize: 12.5,
                          height: 1.32,
                          color: isDark ? Colors.white70 : Colors.black87,
                        ),
                      ),
                    ],
                    if (hasAction) ...[
                      const SizedBox(height: 8),
                      InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () async {
                          if (banner.type == 'update' && AppUpdateService.isAndroidNative) {
                            await AppUpdateService.triggerDirectUpdate(
                              context,
                              fallbackUrl: banner.actionUrl,
                            );
                            return;
                          }
                          final uri = Uri.tryParse(banner.actionUrl!);
                          if (uri != null) {
                            await launchUrl(
                              uri,
                              mode: LaunchMode.externalApplication,
                            );
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: accentColor,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                actionText,
                                style: GoogleFonts.outfit(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                (banner.type == 'update' && AppUpdateService.isAndroidNative)
                                    ? Icons.download_rounded
                                    : Icons.open_in_new_rounded,
                                size: 13,
                                color: Colors.white,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                onPressed: () {
                  ref.read(dismissedBannerIdProvider.notifier).dismiss(banner.id);
                },
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: isDark ? Colors.white54 : Colors.black45,
                ),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                tooltip: 'Ocultar aviso',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
