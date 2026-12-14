import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'global_banner_service.dart';

class PlayUpdateStatus {
  final bool supported;
  final bool updateAvailable;
  final bool downloaded;
  final bool immediateAllowed;
  final bool flexibleAllowed;
  final int? availableVersionCode;
  final String? errorMessage;

  const PlayUpdateStatus({
    required this.supported,
    required this.updateAvailable,
    required this.downloaded,
    required this.immediateAllowed,
    required this.flexibleAllowed,
    this.availableVersionCode,
    this.errorMessage,
  });

  static const PlayUpdateStatus unsupported = PlayUpdateStatus(
    supported: false,
    updateAvailable: false,
    downloaded: false,
    immediateAllowed: false,
    flexibleAllowed: false,
  );
}

/// Servicio oficial de actualizaciones directas dentro de la app (Google Play In-App Updates).
/// - En Android instalado desde Google Play descarga e instala la actualización sin salir de la app.
/// - Si el dispositivo no soporta Play Core (ej. APK manual), hace fallback automático a Google Play.
class AppUpdateService {
  static const MethodChannel _channel = MethodChannel('org.iump.himnario2026/app_update');
  static bool _listenerInitialized = false;
  static VoidCallback? _onDownloadedCallback;

  static bool get isAndroidNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void _ensureListener() {
    if (_listenerInitialized || !isAndroidNative) return;
    _listenerInitialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onUpdateDownloaded') {
        _onDownloadedCallback?.call();
      }
    });
  }

  /// Consulta silenciosamente a Google Play si existe una versión más nueva disponible.
  static Future<PlayUpdateStatus> checkForPlayUpdate() async {
    if (!isAndroidNative) return PlayUpdateStatus.unsupported;
    _ensureListener();
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('checkForUpdate');
      if (raw == null) return PlayUpdateStatus.unsupported;
      return PlayUpdateStatus(
        supported: true,
        updateAvailable: raw['updateAvailable'] == true,
        downloaded: raw['downloaded'] == true,
        immediateAllowed: raw['immediateAllowed'] == true,
        flexibleAllowed: raw['flexibleAllowed'] == true,
        availableVersionCode: (raw['availableVersionCode'] as num?)?.toInt(),
      );
    } catch (e) {
      debugPrint('>>> [AppUpdateService] checkForUpdate no disponible: $e');
      return PlayUpdateStatus(
        supported: true,
        updateAvailable: false,
        downloaded: false,
        immediateAllowed: false,
        flexibleAllowed: false,
        errorMessage: e.toString(),
      );
    }
  }

  /// Inicia la actualización directa dentro de la app (Android) con fallback seguro a Play Store.
  static Future<void> triggerDirectUpdate(
    BuildContext context, {
    String? fallbackUrl,
    bool showUpToDateMessage = false,
  }) async {
    final playUrl = (fallbackUrl != null && fallbackUrl.trim().isNotEmpty)
        ? fallbackUrl.trim()
        : GlobalBannerService.playStoreUrl;

    if (kIsWeb) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'La versión Web se actualiza automáticamente. Recarga el navegador si deseas refrescar.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    if (!isAndroidNative) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'En iOS/iPadOS la app se actualiza desde el perfil de compilación oficial.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    _ensureListener();
    final status = await checkForPlayUpdate();

    // 1. Si ya se terminó de descargar en segundo plano, aplicar y reiniciar ahora
    if (status.downloaded) {
      try {
        await _channel.invokeMethod('completeFlexibleUpdate');
        return;
      } catch (_) {}
    }

    // 2. Si Google Play reporta nueva versión, iniciar flujo directo dentro de la app
    if (status.updateAvailable) {
      if (status.immediateAllowed) {
        try {
          final outcome = await _channel.invokeMethod<String>('startImmediateUpdate');
          if (outcome == 'ok' || outcome == 'canceled') {
            return;
          }
        } catch (e) {
          debugPrint('>>> [AppUpdateService] startImmediateUpdate falló: $e');
        }
      }

      if (status.flexibleAllowed) {
        try {
          _onDownloadedCallback = () {
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Text('¡Actualización lista! Toca para reiniciar y aplicarla.'),
                backgroundColor: const Color(0xFF059669),
                duration: const Duration(seconds: 12),
                behavior: SnackBarBehavior.floating,
                action: SnackBarAction(
                  label: 'Reiniciar',
                  textColor: Colors.white,
                  onPressed: () {
                    _channel.invokeMethod('completeFlexibleUpdate');
                  },
                ),
              ),
            );
          };
          final outcome = await _channel.invokeMethod<String>('startFlexibleUpdate');
          if (outcome == 'ok' || outcome == 'canceled') {
            return;
          }
        } catch (e) {
          debugPrint('>>> [AppUpdateService] startFlexibleUpdate falló: $e');
        }
      }
    }

    // 3. Si Play Core respondió sin error que ya está al día y el usuario lo pidió desde Herramientas
    if (status.errorMessage == null && !status.updateAvailable && showUpToDateMessage) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('¡Excelente! Ya tienes la última versión oficial instalada.'),
            backgroundColor: Color(0xFF059669),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    // 4. Fallback seguro: abrir la ficha oficial en Google Play (ej. si se instaló vía APK)
    final uri = Uri.tryParse(playUrl);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}

/// Provider que verifica silenciosamente en Android si Google Play tiene una actualización pendiente.
final playUpdateStatusProvider = FutureProvider<PlayUpdateStatus>((ref) async {
  return AppUpdateService.checkForPlayUpdate();
});
