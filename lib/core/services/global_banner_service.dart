import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GlobalBannerConfig {
  final String id;
  final bool active;
  final String title;
  final String message;
  final String type; // info | update | event
  final String? minAppVersion;
  final String? actionUrl;
  final String? actionLabel;
  final DateTime? expiresAt;
  final String? updatedBy;
  final DateTime? updatedAt;

  const GlobalBannerConfig({
    required this.id,
    required this.active,
    required this.title,
    required this.message,
    this.type = 'info',
    this.minAppVersion,
    this.actionUrl,
    this.actionLabel,
    this.expiresAt,
    this.updatedBy,
    this.updatedAt,
  });

  factory GlobalBannerConfig.fromMap(Map<String, dynamic> data) {
    DateTime? parseDate(dynamic raw) {
      if (raw is Timestamp) return raw.toDate();
      if (raw is String && raw.trim().isNotEmpty) return DateTime.tryParse(raw.trim());
      return null;
    }

    String? optStr(dynamic raw) {
      final s = (raw ?? '').toString().trim();
      return s.isEmpty ? null : s;
    }

    return GlobalBannerConfig(
      id: (data['id'] ?? '').toString().trim(),
      active: data['active'] == true,
      title: (data['title'] ?? '').toString().trim(),
      message: (data['message'] ?? '').toString().trim(),
      type: (data['type'] ?? 'info').toString().trim(),
      minAppVersion: optStr(data['minAppVersion']),
      actionUrl: optStr(data['actionUrl']),
      actionLabel: optStr(data['actionLabel']),
      expiresAt: parseDate(data['expiresAt']),
      updatedBy: optStr(data['updatedBy']),
      updatedAt: parseDate(data['updatedAt']),
    );
  }
}

/// Servicio del Banner / Aviso Global inteligente (`app_config/global_banner`).
/// Cumple las 5 reglas UX/UI: solo en Inicio, descartable con memoria, filtro inteligente
/// de versión para actualizaciones, caducidad automática y diseño compacto no invasivo.
class GlobalBannerService {
  static const String collectionName = 'app_config';
  static const String docId = 'global_banner';
  static const String playStoreUrl =
      'https://play.google.com/store/apps/details?id=org.iump.himnario2026';
  static const String prefDismissedIdKey = 'dismissed_global_banner_id_v1';

  /// Compara versiones semánticas (ej. `1.0.82` < `1.0.83` => true).
  /// Ignora sufijos de build (`+121`).
  static bool isVersionOlderThan(String currentVersion, String targetMinVersion) {
    List<int> parseParts(String raw) {
      final core = raw.trim().split('+').first.split('-').first;
      return core
          .split('.')
          .map((p) => int.tryParse(p.trim()) ?? 0)
          .toList();
    }

    final curr = parseParts(currentVersion);
    final req = parseParts(targetMinVersion);
    if (curr.isEmpty || req.isEmpty) return false;

    final maxLen = curr.length > req.length ? curr.length : req.length;
    for (int i = 0; i < maxLen; i++) {
      final c = i < curr.length ? curr[i] : 0;
      final r = i < req.length ? req[i] : 0;
      if (c < r) return true;
      if (c > r) return false;
    }
    return false;
  }

  /// Determina de forma pura si el banner debe mostrarse al usuario actual.
  static bool shouldShowBanner({
    required GlobalBannerConfig? banner,
    required String? dismissedBannerId,
    required String currentAppVersion,
    required DateTime now,
    required bool isWeb,
    required TargetPlatform platform,
  }) {
    if (banner == null || !banner.active) return false;
    if (banner.id.isEmpty || (banner.title.isEmpty && banner.message.isEmpty)) {
      return false;
    }
    if (dismissedBannerId != null && dismissedBannerId == banner.id) {
      return false;
    }
    if (banner.expiresAt != null && now.isAfter(banner.expiresAt!)) {
      return false;
    }

    // Si es un aviso de actualización apuntando a Google Play, no molestar a usuarios Web/iOS
    final isPlayStoreUpdate = banner.type == 'update' &&
        (banner.actionUrl ?? '').toLowerCase().contains('play.google.com');
    if (isPlayStoreUpdate && (isWeb || platform != TargetPlatform.android)) {
      return false;
    }

    // Si tiene versión mínima objetivo, ocultar automáticamente a quienes ya están al día
    final minVer = banner.minAppVersion;
    if (minVer != null && minVer.isNotEmpty && currentAppVersion.isNotEmpty) {
      if (!isVersionOlderThan(currentAppVersion, minVer)) {
        return false;
      }
    }

    return true;
  }

  /// Publica o actualiza el aviso global en Firestore (solo Administradores).
  static Future<void> publishBanner({
    required String title,
    required String message,
    required String type,
    required String actorName,
    String? minAppVersion,
    String? actionUrl,
    String? actionLabel,
    Duration duration = const Duration(days: 3),
  }) async {
    final now = DateTime.now();
    final expiresAt = now.add(duration);
    final bannerId = 'banner_${now.millisecondsSinceEpoch}';

    await FirebaseFirestore.instance.collection(collectionName).doc(docId).set({
      'id': bannerId,
      'active': true,
      'title': title.trim(),
      'message': message.trim(),
      'type': type,
      'minAppVersion': (minAppVersion ?? '').trim(),
      'actionUrl': (actionUrl ?? '').trim(),
      'actionLabel': (actionLabel ?? '').trim(),
      'expiresAt': Timestamp.fromDate(expiresAt),
      'updatedBy': actorName.trim().isEmpty ? 'Admin' : actorName.trim(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Apaga el aviso global inmediatamente para todos los usuarios.
  static Future<void> deactivateBanner({required String actorName}) async {
    await FirebaseFirestore.instance.collection(collectionName).doc(docId).set({
      'active': false,
      'updatedBy': actorName.trim().isEmpty ? 'Admin' : actorName.trim(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// Stream en tiempo real del documento único `app_config/global_banner`.
  static Stream<GlobalBannerConfig?> watchBanner() {
    if (Firebase.apps.isEmpty) return Stream.value(null);
    return FirebaseFirestore.instance
        .collection(collectionName)
        .doc(docId)
        .snapshots()
        .map((snap) {
          if (!snap.exists || snap.data() == null) return null;
          return GlobalBannerConfig.fromMap(snap.data()!);
        })
        .handleError((e) {
          debugPrint('>>> [GlobalBanner] Error silencioso leyendo banner: $e');
        });
  }
}

final globalBannerProvider = StreamProvider<GlobalBannerConfig?>((ref) {
  return GlobalBannerService.watchBanner();
});

final currentAppVersionProvider = FutureProvider<String>((ref) async {
  try {
    final info = await PackageInfo.fromPlatform();
    return info.version;
  } catch (_) {
    return '';
  }
});

class DismissedBannerIdNotifier extends Notifier<String?> {
  @override
  String? build() {
    _load();
    return null;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(GlobalBannerService.prefDismissedIdKey);
      if (saved != null && saved.isNotEmpty) {
        state = saved;
      }
    } catch (_) {}
  }

  Future<void> dismiss(String bannerId) async {
    state = bannerId;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(GlobalBannerService.prefDismissedIdKey, bannerId);
    } catch (_) {}
  }
}

final dismissedBannerIdProvider =
    NotifierProvider<DismissedBannerIdNotifier, String?>(
  DismissedBannerIdNotifier.new,
);
