# ⚙️ Backend Serverless — Himnario Digital IUMP

Documentación técnica del backend de **Firebase Cloud Functions (Gen 2 · Node.js 22)** para el proyecto **`himnario-vito-2026`** (región `us-central1`).

> 📄 Para la documentación general del proyecto (frontend Flutter Android/iOS/Web, arquitectura y guía completa), consulta el [README principal](../README.md).

---

## 🧭 Responsabilidades del Backend

1. **Proxy Seguro de Inteligencia Artificial (Google Gemini):** ejecuta búsqueda temática bíblica, escáner OCR de cancioneros, búsqueda online con filtro cristiano y corrector ortográfico RAE/Reina-Valera 1960 sin exponer claves API en el cliente.
2. **Blindaje Anti-Sabotaje y Respaldo Diario:** respalda automáticamente los 3 catálogos (`iump`, `especiales`, `coros`) cada madrugada a las **03:00 AM (`America/Santiago`)** en una bóveda privada de Cloud Storage (`backups/catalog/`, retención circular de 30 días, inaccesible desde clientes) y permite inspección y recuperación selectiva.
3. **Motor de Snapshots Públicos (Ahorro 99,8% de lecturas Firestore):** cada respaldo diario o manual genera 3 snapshots gzip comprimidos en Cloud Storage (`catalog_snapshots/{iump,especiales,coros}_latest.json`, ~818 KB totales) y actualiza transaccionalmente el documento centinela `app_config/catalog_sync`.
4. **Auditoría de Telemetría FCM:** valida tokens inactivos o desinstalaciones reales para el panel de retención congregacional.

---

## 📦 Inventario de Cloud Functions (`index.js`)

| Función | Trigger | Acceso | Descripción |
|---------|---------|--------|-------------|
| `searchHymnsWithAi` | `onCall` | App / Público | Búsqueda temática bíblica combinando recuperación semántica local (embeddings) + Google Gemini. |
| `scanHymnWithAi` | `onCall` | App / Público | Transcripción OCR de título y estrofas desde fotografías de himnarios o partituras impresas (máx. 16 MB base64). |
| `searchOnlineHymnWithAi` | `onCall` | App / Público | Localiza letras de cantos cristianos ausentes en el catálogo con filtro automático contra música secular. |
| `correctGrammarWithAi` | `onCall` | App / Público | Corrige tildes, mayúsculas de Deidad y puntuación poética (norma RAE + criterio Reina-Valera 1960) preservando acordes `[SOL]` y etiquetas estructurales. |
| `checkInactiveDeviceUninstalls` | `onCall` | **Admin** | Comprueba tokens FCM expirados/desinstalados en `device_installs` para métricas precisas de bajas. |
| `scheduledCatalogBackup` | `onSchedule` (`0 3 * * *`) | Cloud Scheduler | Respaldo diario automático 03:00 AM Chile en `backups/catalog/`, publicación de `catalog_snapshots/*_latest.json` y actualización de `app_config/catalog_sync`. |
| `runManualCatalogBackup` | `onCall` | **Admin** | Dispara respaldo completo inmediato + regeneración de snapshots públicos en Cloud Storage. |
| `listCatalogBackups` | `onCall` | **Admin** | Lista los respaldos archivados en `backups/catalog/` con tamaño, fecha y conteo de cantos. |
| `inspectCloudBackupMissingHymns` | `onCall` | **Super-Admin** | Compara un respaldo privado contra Firestore activo y lista cantos eliminados recuperables. |
| `restoreHymnsFromCloudBackup` | `onCall` | **Super-Admin** | Restaura uno o todos los cantos faltantes a Firestore, registra la acción en `audit_logs` y propaga el cambio en `app_config/catalog_sync`. |

---

## 🔐 Control de Acceso y Seguridad

- **Roles validados en servidor (`assertAdminRequest` / `assertSuperAdminRequest`):**
  - **Super-Administradores:** cuentas oficiales autorizadas para inspección/restauración desde bóveda privada y purga definitiva de papelera.
  - **Administradores:** cuentas editoriales autorizadas para respaldos manuales, listado de copias y auditoría de dispositivos.
- **Límites estrictos de entrada:** validación de longitudes máximas (`query <= 500`, `title <= 300`, `lyrics <= 25.000`, `base64 <= 16 MB`) y regex estricto para nombres de archivo de respaldo (`SAFE_BACKUP_FILE_RE`) previniendo *path traversal*.
- **Separación de bóvedas en Storage (`storage.rules`):**
  - `backups/**` → **`allow read, write: if false`** (100% inaccesible desde clientes; solo Firebase Admin SDK en este backend).
  - `catalog_snapshots/**` → lectura pública (CORS `GET` habilitado) para sincronización inicial de 0 lecturas Firestore; escritura solo Admin / backend.

---

## 🔑 Variables de Entorno (`functions/.env`)

> [!IMPORTANT]
> El archivo `functions/.env` está excluido de Git (`.gitignore`) y **nunca** debe subirse al repositorio.

```env
# Clave API principal de Google Gemini exclusiva para el Himnario
GEMINI_API_KEY=tu_clave_gemini_aqui

# Opcional: pool de claves de respaldo separadas por coma para alta disponibilidad
GEMINI_API_KEYS=clave_1,clave_2
```

- **Cadena de modelos con fallback automático:** `gemini-3.1-flash-lite` → `gemini-3.5-flash-lite` → `gemini-flash-latest` → `gemini-flash-lite-latest` → `gemini-3.6-flash`.
- **Bucket de respaldos y snapshots:** `himnario-vito-2026.firebasestorage.app`.

---

## 🚀 Comandos de Mantenimiento y Despliegue

```bash
# 1. Instalar dependencias (Node.js 22)
cd functions
npm install

# 2. Verificar sintaxis antes de desplegar
node -c index.js

# 3. Desplegar todas las Cloud Functions
firebase deploy --only functions --project himnario-vito-2026

# 4. Desplegar solo funciones específicas (más rápido)
firebase deploy --only functions:scheduledCatalogBackup,functions:runManualCatalogBackup,functions:restoreHymnsFromCloudBackup --project himnario-vito-2026

# 5. Ejecutar manualmente el respaldo + regeneración de snapshots ahora mismo
gcloud scheduler jobs run firebase-schedule-scheduledCatalogBackup-us-central1 --location=us-central1 --project=himnario-vito-2026

# 6. Verificar snapshots públicos en Cloud Storage
gcloud storage ls -l gs://himnario-vito-2026.firebasestorage.app/catalog_snapshots/
```
