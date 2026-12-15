import 'dart:async';
import 'dart:ui';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';

import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:audio_session/audio_session.dart';

import 'firebase_options.dart';
import 'core/theme/app_theme.dart';
import 'core/routing/app_router.dart';
import 'core/services/app_telemetry_service.dart';

import 'package:google_fonts/google_fonts.dart';
import 'features/hymns/domain/hymn.dart';

import 'package:flutter_web_plugins/url_strategy.dart';

/// Inicializa servicios secundarios en paralelo tras levantar la interfaz
/// para evitar pantallas oscuras bloqueadas antes del Splash.
Future<void> _bootstrapBackgroundServices() async {
  // 1. App Check (Play Integrity / App Attest / reCAPTCHA)
  unawaited(() async {
    try {
      await FirebaseAppCheck.instance.activate(
        providerAndroid: kDebugMode
            ? const AndroidDebugProvider()
            : const AndroidPlayIntegrityProvider(),
        providerApple: kDebugMode
            ? const AppleDebugProvider()
            : const AppleAppAttestProvider(),
        // reCAPTCHA v3 site key para la web
        providerWeb: ReCaptchaV3Provider('6LeCoostAAAAADjlTZgUZk3KXlf0neU9S-FV3so5'),
      );
    } catch (e) {
      debugPrint('Error inicializando Firebase App Check: $e');
    }
  }());

  // 2. Mensajería FCM y telemetría de dispositivo
  unawaited(() async {
    try {
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      messaging.getToken().then((token) {
        debugPrint('FCM Token: $token');
        unawaited(AppTelemetryService.syncDeviceRegistration(fcmToken: token));
      }).catchError((e) {
        debugPrint('Error getting FCM token: $e');
        unawaited(AppTelemetryService.syncDeviceRegistration());
      });
      messaging.onTokenRefresh.listen((token) {
        unawaited(AppTelemetryService.syncDeviceRegistration(fcmToken: token));
      });
    } catch (e) {
      debugPrint('Error initializing Firebase Messaging: $e');
      unawaited(AppTelemetryService.syncDeviceRegistration());
    }
  }());

  // 3. Analytics y sincronización base de dispositivo
  unawaited(AppTelemetryService.initAnalyticsSilently());
  unawaited(AppTelemetryService.syncDeviceRegistration());

  // 4. Wakelock (evita apagado de pantalla durante el culto)
  try {
    WakelockPlus.enable();
  } catch (e) {
    debugPrint('Wakelock no soportado: $e');
  }

  // 5. Sesión de audio musical
  unawaited(() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
    } catch (e) {
      debugPrint('Error configurando AudioSession: $e');
    }
  }());
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  usePathUrlStrategy();

  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarContrastEnforced: false,
    ),
  );
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));

  try {
    ErrorWidget.builder = (FlutterErrorDetails details) {
      return Material(
        type: MaterialType.transparency,
        child: Container(
          padding: const EdgeInsets.all(24),
          alignment: Alignment.center,
          color: const Color(0xFF0F172A),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.health_and_safety_rounded, size: 54, color: Colors.indigoAccent),
              const SizedBox(height: 14),
              const Text(
                'Protección Anti-Caídas Activa',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
              ),
              const SizedBox(height: 8),
              const Text(
                'Se ha aislado un detalle visual temporal para prevenir que la aplicación se cierre.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Colors.white70),
              ),
            ],
          ),
        ),
      );
    };

    // Disparamos la precarga de cantos en paralelo mientras Firebase inicializa
    unawaited(Hymn.ensureAssetsPreloaded());

    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );

    // Pass all uncaught "fatal" errors from the framework to Crashlytics
    FlutterError.onError = (errorDetails) {
      FirebaseCrashlytics.instance.recordFlutterFatalError(errorDetails);
    };

    // Pass all uncaught asynchronous errors that aren't handled by the Flutter framework to Crashlytics
    PlatformDispatcher.instance.onError = (error, stack) {
      FirebaseCrashlytics.instance.recordError(error, stack, fatal: false);
      return true;
    };

    if (kIsWeb) {
      // En Web y Smart TV, la persistencia IndexedDB causa bloqueos de I/O y latencia.
      // La caché en memoria permite transmisión directa ultrarrápida por WebSockets.
      FirebaseFirestore.instance.settings = const Settings(
        persistenceEnabled: false,
      );
    } else {
      FirebaseFirestore.instance.settings = const Settings(
        persistenceEnabled: true,
        cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
      );
    }

    // Lanzamos los servicios no bloqueantes en paralelo y pintamos el Splash al instante
    unawaited(_bootstrapBackgroundServices());

    runApp(
      const ProviderScope(
        child: MyApp(),
      ),
    );
  } catch (e, stackTrace) {
    runApp(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.error_outline, color: Colors.red, size: 60),
                  const SizedBox(height: 20),
                  const Text('Error Crítico al Iniciar', style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 20),
                  Text(e.toString(), style: const TextStyle(color: Colors.redAccent, fontSize: 16)),
                  const SizedBox(height: 10),
                  Text(stackTrace.toString(), style: const TextStyle(color: Colors.white54, fontSize: 12)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Himnario IUMP',
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: ThemeMode.dark,
      routerConfig: appRouter,
      scrollBehavior: const AppScrollBehavior(),
      debugShowCheckedModeBanner: false,
    );
  }
}
