<div align="center">

<img src="assets/images/church_logo_v3.png" alt="Logo IUMP" width="120"/>

# 📖 Himnario Digital IUMP

### Plataforma Multiplataforma Oficial — Iglesia Unida Metodista Pentecostal

[![Versión](https://img.shields.io/badge/Versi%C3%B3n-1.0.86%2B124-0EA5E9?style=for-the-badge)](pubspec.yaml)
[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?style=for-the-badge&logo=flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-3.x-0175C2?style=for-the-badge&logo=dart&logoColor=white)](https://dart.dev)
[![Firebase](https://img.shields.io/badge/Firebase-Firestore%20%7C%20Functions%20%7C%20Storage%20%7C%20Hosting-FFCA28?style=for-the-badge&logo=firebase&logoColor=black)](https://firebase.google.com)
[![Riverpod](https://img.shields.io/badge/Estado-Riverpod%203-00B4D8?style=for-the-badge)](https://riverpod.dev)
[![Plataformas](https://img.shields.io/badge/Android%20%7C%20iOS%20%7C%20iPadOS%20%7C%20Web-10B981?style=for-the-badge)](https://himnario-vito-2026.web.app)
[![License](https://img.shields.io/badge/Licencia-Privado-red?style=for-the-badge)]()

> Plataforma litúrgica y musical multiplataforma (**Android, iOS/iPadOS y Web PWA**) para la congregación IUMP. Reúne **más de 2.990 cantos** con funcionamiento 100% offline en móviles, motor armónico de acordes y diagramas, partituras HD, audio demostrativo, proyección para templos, asistencia de Inteligencia Artificial en servidor y un panel de administración auditado con blindaje anti-sabotaje.

🌐 **Portal Web Oficial:** [himnario-vito-2026.web.app](https://himnario-vito-2026.web.app)

</div>

---

## 📋 Tabla de Contenidos

- [Características Principales](#-características-principales)
- [Inteligencia Artificial (Backend Seguro)](#-inteligencia-artificial-backend-seguro)
- [Proyección en Templos y Culto en Vivo](#-proyección-en-templos-y-culto-en-vivo)
- [Panel Ejecutivo, Auditoría y Blindaje Anti-Sabotaje](#-panel-ejecutivo-auditoría-y-blindaje-anti-sabotaje)
- [Arquitectura del Proyecto](#️-arquitectura-del-proyecto)
- [Tecnologías Utilizadas](#️-tecnologías-utilizadas)
- [Estructura de Carpetas](#-estructura-de-carpetas)
- [Configuración, Seguridad y Despliegue](#️-configuración-seguridad-y-despliegue)
- [Pruebas Automatizadas](#-pruebas-automatizadas)
- [Desarrollador](#-desarrollador)

---

## ✨ Características Principales

### 🎵 Catálogo Completo y Offline (+2.990 Cantos)
- **Tres colecciones oficiales:** Himnario Oficial IUMP, Alabanzas Especiales y Coros de Avivamiento, con más de **2.990 cantos** disponibles 100% sin conexión en Android e iOS/iPadOS y sincronizados en tiempo real con Firestore.
- **Búsqueda instantánea y semántica:** búsqueda por número, título, fragmentos de letra o temática bíblica asistida por embeddings locales e IA.
- **Historial Inteligente y Favoritos:** retoma los últimos cantos entonados recordando la tonalidad utilizada y sincroniza favoritos en la nube.
- **Modo Atril / Lectura en el Púlpito:** pantalla completa sin distracciones, bloqueo táctil (*Fijar canto*), brillo/tamaño de fuente memorizados y *autoscroll* regulable (`0.2x` a `2.0x`).

### 🎸 Motor Armónico, Acordes y Partituras HD
- **Acordes integrados y transposición al vuelo:** transporte en semitonos (`+/-`) con soporte completo para **acordes simples y compuestos con bajo invertido** (ej. `FA#7/LA#`, `DOmaj7/SOL`, `REm7(b5)`).
- **Diagramas interactivos de Guitarra y Piano:** al tocar cualquier acorde en la letra se muestra su digitación exacta en **guitarra** (motor curado + solucionador algorítmico universal con cejillas dinámicas) y **piano de 2 octavas** con inversiones reales y nota del bajo resaltada.
- **Constructor visual de acordes:** soporta 25 cualidades armónicas y los 12 bajos cromáticos para edición editorial precisa.
- **Visor de Partituras Oficiales HD:** zoom interactivo por pellizco/doble toque, paginación y botón nativo para compartir por WhatsApp, AirDrop o correo.
- **Metrónomo visual y auditivo** integrado para ensayo de coro e instrumentistas.

### 📄 Exportación e Impresión PDF (Formato Carta)
- Generación de PDF en tamaño **Carta (Letter)** sin cortes de márgenes, tanto en versión **Con Acordes** para músicos como **Solo Letra** para la congregación.
- Impresión y exportación de **Listas de Culto (Setlists)** completas con opción de **1 o 2 cantos por hoja** y respaldo en la nube.

### 🎧 Audio Demostrativo y Mini-Reproductor Global
- Reproducción de audios oficiales en **Firebase Cloud Storage** y pistas enlazadas de **YouTube**.
- **Mini-Reproductor flotante persistente** que permite seguir escuchando mientras se navega el himnario, con corrección automática de duración VBR en iOS/iPadOS.
- Grabación de audio demostrativo comprimido (**AAC Mono 64 kbps**) y gestión directa desde el editor administrativo.

### 📥 Sugerencias de la Congregación
- Cualquier hermano puede proponer nuevos cantos o correcciones (buscando con IA en línea, fotografiando un cancionero con el Escáner IA o escribiéndolo manualmente).
- **Seguimiento en vivo:** el usuario puede revisar el estado de sus envíos (*Pendiente / Aprobado / Publicado*) en **Herramientas > Mis Sugerencias al Catálogo**.
- Los administradores revisan la bandeja con comparador **Antes vs. Después**, agregan acordes oficiales y publican al catálogo en un toque.

---

## 🤖 Inteligencia Artificial (Backend Seguro)

Toda la Inteligencia Artificial opera de forma segura a través de **Firebase Cloud Functions (Gen 2)** utilizando **Google Gemini**, sin exponer claves API en el cliente:

| Función | Cloud Function | Cómo funciona |
|---------|----------------|---------------|
| **Búsqueda Temática Bíblica** | `searchHymnsWithAi` | Combina recuperación semántica local (`hymn_embeddings.bin`) con Gemini para encontrar cantos por tema o pasaje (ej. *"fe en la prueba"*, *"Pedro caminando sobre el mar"*). |
| **Corrector Ortográfico Híbrido** | `correctGrammarWithAi` | **Sistema en 2 etapas:** primero Gemini revisa el contexto completo bajo reglas **RAE y criterio bíblico Reina-Valera 1960** (tildes diacríticas y verbales, mayúsculas de Deidad, minúsculas en pronombres/elementos naturales y puntuación poética ligera), y luego pasa por el motor local offline (`SpanishGrammarCorrector`). **Protege intactos** los acordes `[SOL]`, etiquetas (`CORO:`, `PUENTE:`, `RECITADO:`, `1.`) y no altera la letra; siempre muestra vista previa comparativa antes de guardar. |
| **Búsqueda Online para Sugerencias** | `searchOnlineHymnWithAi` | Si un canto no existe en el himnario, la IA busca su letra oficial en internet aplicando un **filtro temático automático** que rechaza música secular/no cristiana. |
| **Escáner Inteligente (OCR)** | `scanHymnWithAi` | Transcribe título y estrofas limpias a partir de una fotografía de un himnario físico o papel impreso. |

---

## 📺 Proyección en Templos y Culto en Vivo

El sistema ofrece **2 formas oficiales de proyectar** en el templo (además del **Modo Director con Código QR** para sincronizar coro y músicos):

1. **Modo 1 · Proyector Directo (PC / Mac / HDMI / OBS):**
   - Desde [himnario-vito-2026.web.app](https://himnario-vito-2026.web.app) entra a cualquier canto, selecciona *"Modo Proyector (PC/Mac)"* y pulsa **"Despegar Proyector"** para abrir una ventana 100% limpia (sin barras ni botones) en la segunda pantalla HDMI.
   - Control con **atajos de teclado** (`←` `→` `↑` `↓`, `Espacio`, `RePág`/`AvPág` para estrofas, `Esc` para salir), ajuste de fuente/temas y **Pantalla Negra (`Blank`)** en 1 toque.
2. **Modo 2 · Control Remoto en Vivo (Smart TV sin cables):**
   - En el televisor o pantalla del templo abre `https://himnario-vito-2026.web.app/tv` para obtener un **Código de Sala de 4 dígitos**.
   - Desde tu celular o iPad selecciona *"Control Remoto (Smart TV)"*, ingresa el código y dirige estrofas, cantos y Pantalla Negra caminando libremente por el templo.

---

## 🛡️ Panel Ejecutivo, Auditoría y Blindaje Anti-Sabotaje

- **Diseño Bento Responsivo:** el Panel de Control Oficial (`AdminDashboardScreen`) y la consola de Bitácora/Papelera/Respaldos (`AdminAuditTrashScreen`) se adaptan automáticamente a **2 columnas en PC/Mac e iPad horizontal** y a 1 columna en teléfonos.
- **Perfiles Independientes con PIN y Trazabilidad:** acceso diferenciado por administrador con registro exacto de quién auditó o modificó cada canto y cuándo, sincronizando al instante el distintivo verde *"Revisado"* en todos los dispositivos.
- **Sistema Anti-Sabotaje en 3 Capas:**
  1. **Bitácora Inmutable (`audit_logs`):** protegida por `firestore.rules` (solo creación, sin edición ni borrado) con botón *"Ver versión anterior / Revertir"* en cada edición.
  2. **Papelera de Reciclaje (`deleted_hymns`):** cada canto eliminado se archiva completo (letra, acordes, audio y partituras) para restauración en 1 toque; el vaciado permanente está restringido al Super-Administrador.
  3. **Bóveda de Respaldo Diario Automático (03:00 AM Chile):** Cloud Function programada (`scheduledCatalogBackup`) que guarda cada madrugada una copia completa en `backups/**` de Cloud Storage (inaccesible desde clientes, retención de 30 días), con inspección y recuperación selectiva de cantos faltantes (`inspectCloudBackupMissingHymns` / `restoreHymnsFromCloudBackup`).
- **Aviso / Banner Global Inteligente (`app_config/global_banner`):** comunicados discretos únicamente en Inicio, descartables con memoria (`✕`), filtro semántico por versión de app, vencimiento automático y supresión de enlaces de Play Store en Web/iOS.
- **Telemetría y Métricas en Vivo:** instalaciones activas, distribución de plataformas (Android / iOS-iPad / Web), adopción de versiones y monitoreo de cuotas Always Free de Firebase.

---

## 🏛️ Arquitectura del Proyecto

Arquitectura modular orientada a **features** con gestión de estado reactiva mediante **Riverpod 3** (`flutter_riverpod ^3.3`) y navegación declarativa con **GoRouter 17**:

- **Presentación:** pantallas responsivas (móvil, tablet y escritorio Web) con widgets reutilizables y temas claro/oscuro.
- **Servicios Core:** capa desacoplada para audio global, transposición armónica, corrector ortográfico híbrido, auditoría/respaldos, telemetría, PDF, sincronización en vivo y banners globales.
- **Backend Serverless:** Cloud Functions (Node.js / Gen 2) en `functions/index.js` + reglas estrictas en `firestore.rules` y `storage.rules` + **Firebase App Check**.

---

## 🛠️ Tecnologías Utilizadas

| Categoría | Tecnología | Uso |
|-----------|------------|-----|
| **Lenguaje & SDK** | Dart 3 / Flutter 3 | App nativa Android, iOS/iPadOS y Web PWA |
| **Estado** | `flutter_riverpod ^3.3` | Gestión de estado reactivo y asíncrono |
| **Navegación** | `go_router ^17.3` | Rutas declarativas, deep links y modo `/tv` |
| **Base de datos** | Cloud Firestore (`cloud_firestore ^7.1`) | Catálogo en tiempo real, bitácora, papelera y salas en vivo |
| **Backend & IA** | Cloud Functions (`cloud_functions ^7.0`) + Google Gemini | Búsqueda IA, OCR, búsqueda online, corrector RAE y respaldos programados |
| **Almacenamiento** | Firebase Storage (`firebase_storage ^14.0`) | Audios demostrativos, partituras HD y bóveda privada `backups/**` |
| **Hosting Web** | Firebase Hosting | Portal Web PWA (`himnario-vito-2026.web.app`) y receptor `/tv` |
| **Seguridad & Telemetría** | Firebase Auth, App Check, Crashlytics, Analytics, FCM | Autenticación, protección anti-abuso y monitoreo |
| **Audio & Video** | `just_audio`, `audio_session`, `record`, `youtube_player_flutter` | Reproductor global, grabación AAC y pistas de YouTube |
| **PDF & QR** | `pdf`, `printing`, `qr_flutter`, `mobile_scanner`, `share_plus` | Partituras/repertorios Carta PDF y Modo Director QR |
| **Tipografía & UI** | `google_fonts` (Outfit, Nunito, Playfair Display), `flutter_animate` | Interfaz moderna y legible en púlpito y pantallas |

---

## 📁 Estructura de Carpetas

```text
Proyecto_Himnario/
├── android/                        # Configuración nativa Android (Gradle / Google Play)
├── ios/                            # Configuración nativa iOS / iPadOS (Xcode)
├── web/                            # Portal Web PWA (index.html, manifest.json, iconos)
├── functions/                      # Firebase Cloud Functions Gen 2 (IA + respaldos diarios)
│   └── index.js
├── assets/
│   ├── audio/                      # Efectos locales (chime de inicio)
│   ├── images/                     # Escudos y logos oficiales IUMP
│   └── json/                       # Catálogos offline (hymns, special_hymns, coros) + embeddings
├── lib/
│   ├── core/
│   │   ├── routing/                # Configuración GoRouter (incluye /tv, /guide, /admin-*)
│   │   ├── services/               # IA, Audio, Auditoría, Banner, Acordes, PDF, Telemetría, Sync
│   │   ├── theme/                  # Tema claro / oscuro
│   │   ├── utils/                  # Helpers multiplataforma (ventana despegada Web/stub)
│   │   └── widgets/                # Mini-reproductor global, banner global, iconos musicales
│   ├── features/
│   │   ├── favorites/              # Favoritos sincronizados
│   │   ├── home/                   # Inicio, Herramientas, Guía Rápida, Nuestra Iglesia
│   │   ├── hymns/                  # Catálogo, Detalle, Proyector, Acordes, Escáner y Paneles Admin
│   │   └── setlists/               # Listas de Culto, PDF y respaldo
│   ├── firebase_options.dart       # Configuración Firebase (excluida de secretos sensibles)
│   └── main.dart                   # Punto de entrada
├── scripts/                        # Utilidades de sincronización y mantenimiento del catálogo
├── test/                           # Pruebas unitarias (acordes, audio, auditoría, banner)
├── firestore.rules                 # Reglas de seguridad Firestore (bitácora inmutable + papelera)
├── firestore.indexes.json          # Índices compuestos de Firestore
├── storage.rules                   # Reglas de seguridad Storage (bóveda backups/** bloqueada)
├── pubspec.yaml                    # Dependencias y versión (1.0.86+124)
└── README.md                       # Documentación del proyecto
```

---

## ⚙️ Configuración, Seguridad y Despliegue

### Prerrequisitos
- **Flutter SDK** `3.x` y **Dart SDK** `^3.13`
- **Firebase CLI** y proyecto Firebase configurado (`Firestore`, `Storage`, `Auth`, `Functions`, `Hosting`, `App Check`)
- **Android Studio / JDK** (para Android) y **macOS + Xcode** (para iOS/iPadOS)

### Instalación Local
```bash
git clone https://github.com/DavidTrureo/Himnario_IUMP_2026.git
cd Himnario_IUMP_2026
flutter pub get
flutter run
```

### Variables y Secretos
> [!IMPORTANT]
> Las claves de servicio y la **API Key de Gemini** viven exclusivamente en los secretos del backend de **Firebase Cloud Functions** (`functions/.env` / Secret Manager) y **no** se suben al repositorio. Los archivos locales de plataforma (`google-services.json`, `GoogleService-Info.plist`) se configuran mediante `flutterfire configure`.

### Compilación y Despliegue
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

El repositorio incluye pruebas unitarias para los motores críticos (diagramas de acordes y bajos compuestos, duración de audio VBR, auditoría/reversión y lógica del banner global):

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
