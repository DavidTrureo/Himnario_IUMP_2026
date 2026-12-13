import 'catalog_local_cache_store_stub.dart'
    if (dart.library.io) 'catalog_local_cache_store_io.dart'
    if (dart.library.js_interop) 'catalog_local_cache_store_web.dart' as impl;

/// Almacenamiento persistente local del catálogo de himnos por colección.
/// - En Android / iOS / macOS usa archivos JSON compactos en el directorio de documentos.
/// - En Web usa la Cache API asíncrona del navegador (`window.caches`, sin ocupar localStorage).
class CatalogLocalCacheStore {
  static Future<String?> readRaw(String collection) =>
      impl.readCatalogCacheRaw(collection);

  static Future<void> writeRaw(String collection, String rawJson) =>
      impl.writeCatalogCacheRaw(collection, rawJson);

  static Future<void> clear(String collection) =>
      impl.clearCatalogCache(collection);
}
