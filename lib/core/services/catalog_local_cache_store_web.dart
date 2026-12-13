import 'dart:js_interop';
import 'package:flutter/foundation.dart';

const String _cacheName = 'himnario_catalog_cache_v1';

@JS('caches')
external _JSCacheStorage? get _caches;

extension type _JSCacheStorage(JSObject _) implements JSObject {
  external JSPromise<_JSCache> open(JSString cacheName);
}

extension type _JSCache(JSObject _) implements JSObject {
  external JSPromise<_JSResponse?> match(JSString request);
  external JSPromise<JSAny?> put(JSString request, _JSResponse response);
  external JSPromise<JSBoolean> delete(JSString request);
}

@JS('Response')
extension type _JSResponse._(JSObject _) implements JSObject {
  external factory _JSResponse(JSString body);
  external JSPromise<JSString> text();
}

String _cacheKeyUrl(String collection) {
  final safe = collection.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
  return '/__himnario_catalog_cache__/$safe.json';
}

Future<String?> readCatalogCacheRaw(String collection) async {
  try {
    final storage = _caches;
    if (storage == null) return null;
    final cache = await storage.open(_cacheName.toJS).toDart;
    final match = await cache.match(_cacheKeyUrl(collection).toJS).toDart;
    if (match == null) return null;
    final text = (await match.text().toDart).toDart;
    return text.isEmpty ? null : text;
  } catch (e) {
    debugPrint('>>> [CatalogCache Web] Error leyendo caché ($collection): $e');
    return null;
  }
}

Future<void> writeCatalogCacheRaw(String collection, String rawJson) async {
  try {
    final storage = _caches;
    if (storage == null) return;
    final cache = await storage.open(_cacheName.toJS).toDart;
    final response = _JSResponse(rawJson.toJS);
    await cache.put(_cacheKeyUrl(collection).toJS, response).toDart;
  } catch (e) {
    debugPrint('>>> [CatalogCache Web] Error guardando caché ($collection): $e');
  }
}

Future<void> clearCatalogCache(String collection) async {
  try {
    final storage = _caches;
    if (storage == null) return;
    final cache = await storage.open(_cacheName.toJS).toDart;
    await cache.delete(_cacheKeyUrl(collection).toJS).toDart;
  } catch (e) {
    debugPrint('>>> [CatalogCache Web] Error limpiando caché ($collection): $e');
  }
}
