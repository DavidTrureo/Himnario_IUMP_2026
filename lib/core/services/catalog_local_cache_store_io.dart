import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

String _safeCollectionName(String collection) =>
    collection.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');

Future<File?> _cacheFile(String collection) async {
  try {
    final dir = await getApplicationDocumentsDirectory();
    final safe = _safeCollectionName(collection);
    if (safe.isEmpty) return null;
    return File('${dir.path}/catalog_cache_$safe.json');
  } catch (e) {
    debugPrint('>>> [CatalogCache IO] No se pudo obtener directorio local: $e');
    return null;
  }
}

Future<String?> readCatalogCacheRaw(String collection) async {
  try {
    final file = await _cacheFile(collection);
    if (file == null || !await file.exists()) return null;
    final content = await file.readAsString();
    return content.isEmpty ? null : content;
  } catch (e) {
    debugPrint('>>> [CatalogCache IO] Error leyendo caché ($collection): $e');
    return null;
  }
}

Future<void> writeCatalogCacheRaw(String collection, String rawJson) async {
  try {
    final file = await _cacheFile(collection);
    if (file == null) return;
    final tmpFile = File('${file.path}.tmp');
    await tmpFile.writeAsString(rawJson, flush: true);
    await tmpFile.rename(file.path);
  } catch (e) {
    debugPrint('>>> [CatalogCache IO] Error guardando caché ($collection): $e');
  }
}

Future<void> clearCatalogCache(String collection) async {
  try {
    final file = await _cacheFile(collection);
    if (file != null && await file.exists()) {
      await file.delete();
    }
  } catch (e) {
    debugPrint('>>> [CatalogCache IO] Error limpiando caché ($collection): $e');
  }
}
