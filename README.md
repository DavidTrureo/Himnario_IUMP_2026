<div align="center">

<img src="assets/images/church_logo_v3.png" alt="Logo IUMP" width="120"/>

# 📖 Himnario Digital IUMP

### Plataforma Litúrgica y Musical Oficial — Iglesia Unida Metodista Pentecostal

[![Versión](https://img.shields.io/badge/Versi%C3%B3n-1.0.91%2B129-0EA5E9?style=for-the-badge)](pubspec.yaml)
[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?style=for-the-badge&logo=flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-3.13-0175C2?style=for-the-badge&logo=dart&logoColor=white)](https://dart.dev)
[![Firebase](https://img.shields.io/badge/Firebase-Firestore%20%7C%20Functions%20%7C%20Storage%20%7C%20Hosting-FFCA28?style=for-the-badge&logo=firebase&logoColor=black)](https://firebase.google.com)
[![Node.js](https://img.shields.io/badge/Functions-Node.js%2022%20(Gen%202)-339933?style=for-the-badge&logo=node.js&logoColor=white)](functions/package.json)
[![Riverpod](https://img.shields.io/badge/Estado-Riverpod%203-00B4D8?style=for-the-badge)](https://riverpod.dev)
[![Plataformas](https://img.shields.io/badge/Android%20%7C%20iOS%20%7C%20iPadOS%20%7C%20Web%20PWA-10B981?style=for-the-badge)](https://himnario-vito-2026.web.app)
[![License](https://img.shields.io/badge/Licencia-Privado-red?style=for-the-badge)]()

> Plataforma multiplataforma (**Android en Google Play, iOS/iPadOS y Web PWA**) diseñada para la congregación, músicos, coro y equipo multimedia de la IUMP. Reúne **más de 2.990 cantos** con funcionamiento offline, motor de sincronización incremental de bajo costo (1 lectura Firestore por sesión), motor armónico de acordes y diagramas interactivos, partituras HD, audio global, proyección para templos, suite de Inteligencia Artificial en servidor y panel de administración auditado con blindaje anti-sabotaje.

🌐 **Portal Web:** [himnario-vito-2026.web.app](https://himnario-vito-2026.web.app) · 📺 **Receptor Smart TV:** [himnario-vito-2026.web.app/tv](https://himnario-vito-2026.web.app/tv) · 📱 **Google Play:** [`org.iump.himnario2026`](https://play.google.com/store/apps/details?id=org.iump.himnario2026)

</div>

---

## 📋 Tabla de Contenidos

- [Características Principales](#-características-principales)
- [Sincronización Incremental y Caché Local (Costo $0)](#-sincronización-incremental-y-caché-local-costo-0)
- [Inteligencia Artificial (Cloud Functions Gen 2)](#-inteligencia-artificial-cloud-functions-gen-2)
- [Proyección en Templos y Culto en Vivo](#-proyección-en-templos-y-culto-en-vivo)
- [Panel Ejecutivo, Auditoría y Blindaje Anti-Sabotaje](#️-panel-ejecutivo-auditoría-y-blindaje-anti-sabotaje)
- [Arquitectura, Rutas y Seguridad](#️-arquitectura-rutas-y-seguridad)
- [Tecnologías Utilizadas](#️-tecnologías-utilizadas)
- [Estructura del Proyecto](#-estructura-del-proyecto)
- [Instalación, Configuración y Despliegue](#️-instalación-configuración-y-despliegue)
- [Pruebas Automatizadas](#-pruebas-automatizadas)
- [Desarrollador](#-desarrollador)

---

## ✨ Características Principales

### 🎵 Catálogo Completo, Búsqueda y Lectura sin "Falso Fondo"
- **Tres colecciones oficiales (+2.990 cantos):** Himnario Oficial IUMP, Alabanzas Especiales y Coros de Avivamiento, con arranque instantáneo desde caché local y operación offline completa en dispositivos móviles.
- **Búsqueda inteligente + semántica:** busca por número, título, fragmentos de letra o temática bíblica usando índice vectorial local (`assets/json/hymn_embeddings.bin`) combinado con IA.
- **Lectura anti "falso fondo" (`HymnLyricsScrollCue`):**
  - **Píldora flotante tocable `"Continúa abajo"`** que mide geométricamente el final real de la letra (nunca aparece por error en cantos cortos) y desplaza suavemente al siguiente bloque con un toque.
  - **Línea superior de progreso (`2.5px`)** y **degradado inferior sutil** que desaparecen automáticamente al llegar al final.
  - **Sello editorial `✦ FIN DEL CANTO ✦`** justo al término de la última estrofa/coro.
- **Modo Atril / Culto:** lectura a pantalla completa sin distracciones, bloqueo táctil (*Fijar canto*), autoscroll regulable (`0.2x` a `2.0x`), brillo y tamaño de letra memorizados.
- **Sincronización personal en la nube (`CloudUserSyncService`):** favoritos, historial inteligente (recordando la tonalidad usada) y repertorios de culto sincronizados por cuenta autenticada.

### 🎸 Motor Armónico, Acordes y Partituras HD
- **Transposición al vuelo:** transporte en semitonos (`+/-`) con soporte completo para **acordes simples y compuestos con bajo invertido** (ej. `FA#7/LA#`, `DOmaj7/SOL`, `REm7(b5)`), en notación latina (`DO RE MI`) o americana (`C D E`).
- **Diagramas interactivos de Guitarra y Piano:** al tocar cualquier acorde en la letra se despliega su digitación en **guitarra** (diccionario curado + solucionador algorítmico universal con cejillas dinámicas) y **piano de 2 octavas** con inversiones reales y nota del bajo destacada.
- **Constructor visual de acordes:** 25 cualidades armónicas y los 12 bajos cromáticos para edición editorial.
- **Visor de Partituras Oficiales HD:** zoom por pellizco/doble toque, paginación y botón nativo para compartir por WhatsApp, AirDrop o correo.
- **Metrónomo visual y auditivo:** sintetizador propio (`metronome_audio_synth`) compatible con móvil y Web.

### 📄 Exportación e Impresión PDF (Formato Carta)
- Generación de PDF en tamaño **Carta (Letter)** en formato **Con Acordes** (instrumentistas) o **Solo Letra** (congregación).
- Exportación e impresión de **Listas de Culto (Setlists)** completas con opción de **1 o 2 cantos por hoja** y respaldo portable (`SetlistBackupService`).

### 🎧 Audio Demostrativo y Mini-Reproductor Global
- Reproducción de pistas oficiales desde **Firebase Cloud Storage** y enlaces de **YouTube** (`GlobalAudioService`).
- **Mini-Reproductor flotante persistente (`GlobalMiniPlayer`):** permite seguir escuchando mientras navegas el catálogo, con corrección automática de duración VBR en iOS/iPadOS.
- Grabación de audio demostrativo comprimido (**AAC Mono 64 kbps**) y administración directa de pistas desde el editor.

### 📥 Sugerencias de la Congregación y Guías Integradas
- Cualquier hermano puede sugerir cantos nuevos o correcciones (manualmente, mediante **Búsqueda Online con IA** o fotografiando un cancionero con el **Escáner Inteligente IA**).
- **Seguimiento en vivo:** consulta el estado (*Pendiente / Aprobado / Publicado*) en **Herramientas > Mis Sugerencias al Catálogo** (`SuggestionTrackingService`).
- **Guías integradas actualizadas:** *Guía Rápida de Funciones* (8 láminas públicas + 1 ejecutiva de administración) y *Guía: Las 2 Formas de Proyectar* unificada (`projection_guide_sheet.dart`).

---

## ⚡ Sincronización Incremental y Caché Local (Costo $0)

Para mantener el proyecto dentro de la capa **Always Free de Firebase** incluso con miles de usuarios simultáneos, el catálogo implementa una arquitectura de **sincronización incremental en 3 niveles** ([`CatalogSyncService`](lib/core/services/catalog_sync_service.dart) + [`CatalogLocalCacheStore`](lib/core/services/catalog_local_cache_store.dart)):

1. **Caché local persistente al arrancar (`0` lecturas Firestore):**
   - **Android / iOS / macOS:** archivos JSON compactos en el directorio de documentos de la app (`catalog_cache_{col}.json`) con escritura atómica.
   - **Web PWA:** Cache API asíncrona del navegador (`window.caches`, vía `dart:js_interop` compatible con Wasm), sin ocupar el límite de 5 MB de `localStorage`.
2. **Documento centinela único (`app_config/catalog_sync` — `1` lectura compartida):**
   - Las 3 colecciones (`iump`, `especiales`, `coros`) comparten un único stream `catalogSyncMetaProvider`.
   - Si la revisión local coincide con la remota → **0 lecturas adicionales**.
3. **Deltas en tiempo real (`recentOps`) + Snapshots comprimidos en Cloud Storage:**
   - Cuando un administrador crea, edita, revisa, mueve, elimina o restaura un canto, se registra un delta puntual en `app_config/catalog_sync` y los demás dispositivos descargan **únicamente ese documento** (1 lectura en vez de ~3.000).
   - Para instalaciones nuevas o dispositivos que estuvieron desconectados durante muchos cambios, la app descarga los **snapshots gzip públicos** (`catalog_snapshots/{iump,especiales,coros}_latest.json`, ~818 KB totales en Cloud Storage = **0 lecturas Firestore**) y aplica solo los deltas posteriores.
   - Si un snapshot no estuviera disponible temporalmente, cae en un fallback seguro de una sola consulta `.get()`.

---

## 🤖 Inteligencia Artificial (Cloud Functions Gen 2)

Todas las operaciones de IA y respaldos corren en **Firebase Cloud Functions Gen 2 (Node.js 22)** en [`functions/index.js`](functions/index.js), manteniendo las claves de **Google Gemini** exclusivamente en el servidor:

| Cloud Function | Tipo | Propósito |
|----------------|------|-----------|
| `searchHymnsWithAi` | `onCall` | Búsqueda temática bíblica combinada con embeddings vectoriales locales (`hymn_embeddings.bin`). |
| `correctGrammarWithAi` | `onCall` | **Corrector híbrido en 2 etapas:** Gemini aplica normas **RAE + criterio bíblico Reina-Valera 1960** (tildes diacríticas/verbales, mayúsculas de Deidad, minúsculas en pronombres/naturaleza, puntuación poética ligera) + motor local offline (`SpanishGrammarCorrector`). Conserva intactos `[ACORDES]`, etiquetas (`CORO:`, `PUENTE:`, `RECITADO:`, `1.`) y muestra vista previa antes de guardar. |
| `searchOnlineHymnWithAi` | `onCall` | Busca letras oficiales de cantos cristianos que aún no están en el catálogo, con filtro automático contra música secular. |
| `scanHymnWithAi` | `onCall` | OCR inteligente para transcribir título y estrofas desde fotografías de himnarios físicos o impresos. |
| `checkInactiveDeviceUninstalls` | `onCall` | Auditoría técnica de tokens FCM inactivos / bajas reales para métricas de retención (solo Admin). |
| `scheduledCatalogBackup` | `onSchedule` | Corre cada madrugada (**03:00 AM `America/Santiago`**): guarda respaldo privado en `backups/catalog/` (retención 30 días), regenera los 3 snapshots públicos gzip (`catalog_snapshots/*_latest.json`) y actualiza `app_config/catalog_sync`. |
| `runManualCatalogBackup` | `onCall` | Ejecuta respaldo completo + actualización inmediata de snapshots (solo Admin). |
| `listCatalogBackups` | `onCall` | Lista respaldos almacenados en la bóveda privada (solo Admin). |
| `inspectCloudBackupMissingHymns` | `onCall` | Compara un respaldo privado contra producción para detectar cantos eliminados (solo Super-Admin). |
| `restoreHymnsFromCloudBackup` | `onCall` | Restaura uno o todos los cantos faltantes con trazabilidad en `audit_logs` y propagación inmediata en `catalog_sync` (solo Super-Admin). |
| `scheduledDatabaseCleanup` | `onSchedule` | Autolimpieza semanal (**domingos 04:00 AM `America/Santiago`**): elimina registros efímeros vencidos (`rate_limits`, `tv_rooms` > 48h, `live_sessions` / `live_worship_rooms` antiguas) y archivos en prefijos temporales, sin tocar cantos, partituras (`sheet_music/`), audios (`audios/`) ni respaldos. |
| `runManualDatabaseCleanup` | `onCall` | Ejecuta la autolimpieza segura bajo demanda (solo Admin). |

---

## 📺 Proyección en Templos y Culto en Vivo

- **Modo 1 · Proyector Directo (PC / Mac / HDMI / OBS):**
  - Abre un canto en [himnario-vito-2026.web.app](https://himnario-vito-2026.web.app), selecciona *"Modo Proyector (PC/Mac)"* y pulsa **"Despegar Proyector"** para abrir una ventana 100% limpia (`DetachedProjectorScreen` sincronizada vía `BroadcastChannel`) en la segunda pantalla HDMI.
  - Control con **atajos de teclado** (`←` `→` `↑` `↓`, `Espacio`, `RePág`/`AvPág` y `Esc`), temas visuales, tamaño de fuente y **Pantalla Negra (`Blank`)** en 1 toque.
- **Modo 2 · Control Remoto en Vivo (Smart TV / Nube):**
  - Abre [`/tv`](https://himnario-vito-2026.web.app/tv) (`HymnTvReceiverScreen`) en el televisor para obtener un **Código de Sala de 4 dígitos** y dirígelo sin cables desde tu celular o iPad (`TvRemoteControlScreen`).
- **Modo Director con Código QR (`live_worship`):**
  - Crea una sala en vivo (`LiveWorshipScreen` + `QrScannerScreen`) para que coro e instrumentistas sigan al instante el cambio de cantos y estrofas desde el altar.

---

## 🛡️ Panel Ejecutivo, Auditoría y Blindaje Anti-Sabotaje

- **Diseño Bento Responsivo:** el Panel de Control ([`AdminDashboardScreen`](lib/features/hymns/presentation/admin_dashboard_screen.dart)) y la consola de Bitácora/Papelera/Nube ([`AdminAuditTrashScreen`](lib/features/hymns/presentation/admin_audit_trash_screen.dart)) se adaptan automáticamente a **2 columnas en escritorio / iPad horizontal** y a 1 columna en teléfonos.
- **Perfiles Independientes con PIN y Trazabilidad:** acceso diferenciado por administrador con registro exacto de autor y fecha de cada revisión o edición, sincronizado en vivo en todos los dispositivos.
- **Sistema Anti-Sabotaje en 3 Capas:**
  1. **Bitácora Inmutable (`audit_logs`):** protegida en `firestore.rules` (solo creación validada; prohibido editar o borrar) con botón **"Ver versión anterior / Revertir"** en cada edición.
  2. **Papelera de Reciclaje (`deleted_hymns`):** archiva el canto completo (letra, acordes, audio y partituras) antes de borrarlo; solo un **Super-Administrador** puede purgar definitivamente.
  3. **Bóveda Privada de Respaldos (`backups/**`):** inaccesible desde clientes (`storage.rules`: `allow read, write: if false`), gestionada exclusivamente por Cloud Functions con retención circular de 30 días.
- **Aviso / Banner Global Inteligente (`app_config/global_banner`):** visible solo en Inicio (no requiere permisos de notificaciones push), descartable con memoria (`✕`), filtro semántico por versión de app (`< minAppVersion`), vencimiento automático y supresión de enlaces de Play Store en Web/iOS.
- **Métricas y Telemetría (`AdminDevicesScreen`):** instalaciones activas, distribución Android / iOS-iPad / Web, tasa de retención congregacional, adopción de versiones y detector de cantos duplicados (`DuplicatePairsDialog`).

---

## 🏛️ Arquitectura, Rutas y Seguridad

### Arquitectura
Modular orientada a **features** con **Riverpod 3** (`AsyncNotifier`, `Notifier`, `StreamProvider`), **GoRouter 17** para navegación declarativa/deep-links y helpers multiplataforma mediante imports condicionales (`dart.library.io` / `dart.library.js_interop`).

### Rutas Principales (`lib/core/routing/app_router.dart`)
| Ruta | Destino |
|------|---------|
| `/home`, `/setlists`, `/favorites`, `/tools` | Shell principal con barra flotante móvil / NavigationRail en tablet-escritorio y `GlobalMiniPlayer`. |
| `/hymn/:collection/:id`, `/canto/:collection/:id` | Deep-links universales de cantos (compartibles por WhatsApp y Web). |
| `/projector-view/:collection/:id` | Ventana despegada limpia para segunda pantalla HDMI / OBS. |
| `/tv`, `/remote` | Receptor Smart TV (código 4 dígitos) y control remoto inalámbrico. |
| `/culto-en-vivo/:sessionId`, `/scan-qr` | Sala sincronizada Modo Director y escáner QR. |
| `/scanner`, `/add-hymn`, `/my-suggestions` | Escáner IA, aporte de cantos y seguimiento de sugerencias. |
| `/guide`, `/tools/church` | Guía Rápida de Funciones e información institucional IUMP. |
| `/admin-dashboard`, `/admin-suggestions`, `/admin-devices`, `/admin-audit-trash` | Consolas exclusivas de Administración, Sugerencias, Dispositivos y Bitácora/Papelera/Nube. |

### Seguridad y Blindaje Anti-Abuso
- **`firestore.rules`:** roles estrictos `isAdmin()` e `isSuperAdmin()`, validación de esquema y límites de tamaño en `cantos_sugeridos`, `device_installs`, `user_sync/{uid}`, `live_sessions`, `live_worship_rooms` y `tv_rooms` (con borrado restringido a administradores), bloqueo de nuevas escrituras en `setlists` legacy, cierre total para clientes de `ai_bible_cache_v2` y `rate_limits`, inmutabilidad total de `audit_logs` y protección de `deleted_hymns`.
- **`storage.rules`:** bóveda `backups/**` bloqueada para clientes (`if false`), lectura pública para audios, partituras y `catalog_snapshots/**`, escritura restringida a administradores autenticados.
- **Protección Anti-Flood / Anti-Scripts en Cloud Functions (`functions/index.js`):** limitador de tasa en dos capas (ventana instantánea en memoria por instancia + ventana distribuida en Firestore `rate_limits`) para frenar ráfagas y bots en los endpoints públicos de IA (`searchHymnsWithAi`, `scanHymnWithAi`, `searchOnlineHymnWithAi`, `correctGrammarWithAi`), además de validación estricta de entradas y `maxInstances`.
- **Cabeceras HTTP de Seguridad en Hosting (`firebase.json`):** `X-Content-Type-Options: nosniff`, `X-Frame-Options: SAMEORIGIN`, `Referrer-Policy`, `Permissions-Policy` y `Strict-Transport-Security`.
- **Firebase App Check + Crashlytics + Analytics:** protección contra abuso de APIs (Play Integrity, App Attest y reCAPTCHA v3) y monitoreo en producción.

---

## 🛠️ Tecnologías Utilizadas

| Categoría | Tecnología | Uso |
|-----------|------------|-----|
| **SDK & Lenguaje** | Flutter 3.x · Dart `^3.13.7` | Android, iOS/iPadOS y Web PWA |
| **Estado & Rutas** | `flutter_riverpod ^3.3.2` · `go_router ^17.3.0` | Estado reactivo, streams compartidos y deep-links |
| **Cloud & Backend** | `firebase_core`, `cloud_firestore`, `firebase_storage`, `firebase_auth`, `cloud_functions` (Node.js 22 Gen 2), **Firebase Hosting**, **Cloud Scheduler** | Catálogo, sincronización incremental, hosting PWA, seguridad y respaldos diarios programados |
| **Inteligencia Artificial** | **Google Gemini API** (`gemini-flash` / `flash-lite`), índice vectorial local (`hymn_embeddings.bin`) | Búsqueda bíblica/semántica, OCR de partituras, búsqueda online y corrector RAE |
| **Seguridad & Telemetría** | `firebase_app_check`, `firebase_crashlytics`, `firebase_analytics`, `firebase_messaging`, `rate_limits` | Blindaje (Play Integrity, App Attest, reCAPTCHA v3), anti-flood, estabilidad y métricas |
| **Almacenamiento & Red** | `shared_preferences`, `path_provider`, `http`, Web Cache API (`dart:js_interop`), `BroadcastChannel` | Caché local persistente IO/Web (Wasm), preferencias, sincronización de proyector y llamadas HTTP |
| **Audio & Video** | `just_audio`, `audio_session`, `record`, `youtube_player_flutter`, `youtube_explode_dart` | Mini-reproductor global, grabación AAC y pistas YouTube |
| **PDF, QR & Utilidades** | `pdf`, `printing`, `qr_flutter`, `mobile_scanner`, `share_plus`, `wakelock_plus`, `file_picker`, `image_picker`, `url_launcher`, `permission_handler`, `package_info_plus` | Partituras/repertorios Carta PDF, Modo Director QR, permisos y gestión multimedia |
| **UI & Tipografía** | `google_fonts` (Outfit, Nunito, Playfair Display), `flutter_animate`, `font_awesome_flutter`, `cupertino_icons` | Interfaz moderna claro/oscuro legible en púlpito y pantallas |
| **Pruebas & Calidad** | `flutter_test`, `flutter_lints`, `flutter_launcher_icons`, `eslint` | Pruebas unitarias/widgets, análisis estático Dart/JS e iconos nativos |

---

## 📁 Estructura del Proyecto

```text
Proyecto_Himnario/
├── android/                        # Proyecto nativo Android (Gradle / Google Play AAB)
├── ios/                            # Proyecto nativo iOS / iPadOS (Xcode)
├── web/                            # Portal Web PWA (index.html, manifest.json, iconos)
├── functions/                      # Firebase Cloud Functions Gen 2 (Node.js 22)
│   ├── index.js                    # IA Gemini + respaldos diarios + snapshots + recuperación
│   ├── package.json
│   └── README.md                   # Documentación técnica dedicada del backend
├── assets/
│   ├── audio/                      # Sonido de inicio (`splash_chime.mp3`)
│   ├── images/                     # Escudos y logos oficiales IUMP
│   └── json/                       # Catálogos offline (hymns, special_hymns, coros) + embeddings
├── lib/
│   ├── core/
│   │   ├── routing/                # `app_router.dart` (GoRouter + deep-links + /tv)
│   │   ├── services/               # Sync incremental, caché local IO/Web, IA, Audio, Auditoría, Banner, Acordes, PDF, Telemetría
│   │   ├── theme/                  # `app_theme.dart` (claro / oscuro)
│   │   ├── utils/                  # `web_window_helper` (BroadcastChannel), formatters
│   │   └── widgets/                # `MainLayoutScreen`, `GlobalMiniPlayer`, `GlobalAnnouncementBanner`, iconos musicales
│   ├── features/
│   │   ├── favorites/              # Favoritos sincronizados
│   │   ├── history/                # Historial reciente con tonalidad recordada
│   │   ├── home/                   # Inicio, Herramientas, Guía Rápida, Nuestra Iglesia, Splash
│   │   ├── hymns/                  # Catálogo, Detalle + `HymnLyricsScrollCue`, Acordes, Partituras, Proyector, Escáner y Consolas Admin
│   │   ├── live_worship/           # Culto en Vivo y Modo Director QR
│   │   └── setlists/               # Listas de Culto, PDF y respaldo
│   ├── firebase_options.dart       # Configuración Firebase por plataforma
│   └── main.dart                   # Inicialización Firebase, App Check, Crashlytics y AudioSession
├── bin/                            # Scripts CLI Dart de mantenimiento y procesamiento IA
├── scripts/                        # Utilidades Python/Dart de mantenimiento y embeddings del catálogo
├── test/                           # Suite de pruebas unitarias y de widgets (16 archivos)
├── firestore.rules                 # Reglas de seguridad Firestore
├── firestore.indexes.json          # Índices compuestos Firestore
├── storage.rules                   # Reglas de seguridad Firebase Storage
├── firebase.json                   # Configuración de Hosting, Functions y Firestore
├── pubspec.yaml                    # Dependencias y versión (`1.0.91+129`)
└── README.md                       # Documentación del repositorio
```

---

## ⚙️ Instalación, Configuración y Despliegue

### Prerrequisitos
- **Flutter SDK** `3.x` y **Dart SDK** `^3.13.7`
- **Node.js 22** (para `functions/`) y **Firebase CLI**
- **Android Studio / JDK** (Android) y **macOS + Xcode** (iOS/iPadOS)

### Ejecución Local
```bash
git clone https://github.com/DavidTrureo/Himnario_IUMP_2026.git
cd Himnario_IUMP_2026
flutter pub get
flutter run
```

### Secretos y Configuración Firebase
> [!IMPORTANT]
> La clave de **Google Gemini** y las credenciales sensibles viven únicamente en los secretos del backend de **Cloud Functions** (`functions/.env` / Secret Manager) y **no** se incluyen en el repositorio. Los archivos de plataforma (`google-services.json`, `GoogleService-Info.plist`) se generan con `flutterfire configure`.

### Compilación y Despliegue en Producción
```bash
# Android APK / App Bundle (Google Play)
flutter build apk --release
flutter build appbundle --release

# iOS / iPadOS (macOS + Xcode)
flutter build ios --release

# Web PWA + Firebase Hosting
flutter build web --release
firebase deploy --only hosting

# Cloud Functions y Reglas de Seguridad
firebase deploy --only functions,firestore:rules,storage:rules
```

---

## 🧪 Pruebas Automatizadas

El proyecto incluye pruebas unitarias y de widgets en `test/` cubriendo los motores críticos:
- [`catalog_sync_service_test.dart`](test/catalog_sync_service_test.dart) — Motor de sincronización incremental, colapso de deltas y snapshots Storage.
- [`hymn_lyrics_scroll_cue_test.dart`](test/hymn_lyrics_scroll_cue_test.dart) — Detección geométrica de "falso fondo", píldora `"Continúa abajo"` y sello `"FIN DEL CANTO"`.
- [`hymn_audit_service_test.dart`](test/hymn_audit_service_test.dart), [`admin_profiles_audit_test.dart`](test/admin_profiles_audit_test.dart) y [`admin_auth_security_test.dart`](test/admin_auth_security_test.dart) — Auditoría inmutable, perfiles admin, autenticación server-side y validación contra `firestore.rules`.
- [`admin_catalog_navigation_ux_test.dart`](test/admin_catalog_navigation_ux_test.dart) — Flujos de navegación y UX en el panel de administración.
- [`global_banner_service_test.dart`](test/global_banner_service_test.dart) — Filtro semántico de versiones, caducidad y supresión de Play Store en Web/iOS.
- [`chord_diagram_slash_test.dart`](test/chord_diagram_slash_test.dart), [`chord_block_parser_test.dart`](test/chord_block_parser_test.dart) y [`normalize_chords_test.dart`](test/normalize_chords_test.dart) — Motor armónico, acordes compuestos e inversiones.
- [`global_audio_duration_test.dart`](test/global_audio_duration_test.dart) — Corrección de duración VBR MP3 en iOS/iPadOS.
- [`telemetry_and_guide_test.dart`](test/telemetry_and_guide_test.dart), [`device_analytics_and_id_test.dart`](test/device_analytics_and_id_test.dart), [`home_search_bar_test.dart`](test/home_search_bar_test.dart), [`test_pdf.dart`](test/test_pdf.dart) y [`widget_test.dart`](test/widget_test.dart).

```bash
flutter test
```

---

## 👨‍💻 Desarrollador

<div align="center">

**David Josué Trureo Ahumada**  
*Analista Programador — Desarrollador Full-Stack & Mobile*

[![LinkedIn](https://img.shields.io/badge/LinkedIn-david--trureo--ahumada-0077B5?style=for-the-badge&logo=linkedin&logoColor=white)](https://www.linkedin.com/in/david-trureo-ahumada/)
[![GitHub](https://img.shields.io/badge/GitHub-DavidTrureo-181717?style=for-the-badge&logo=github&logoColor=white)](https://github.com/DavidTrureo)

*Instituto Profesional Duoc UC — Analista Programador | 2026*

</div>

---

<div align="center">

**© 2026 — Iglesia Unida Metodista Pentecostal (IUMP). Todos los derechos reservados.**  
*Aplicación desarrollada con ❤️ para el servicio de la congregación.*

</div>
