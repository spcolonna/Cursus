import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'router.dart';
import 'presentation/theme/app_theme.dart';
import 'presentation/providers/providers.dart';
import 'presentation/feedback/feedback.dart';
import 'presentation/widgets/brand_intro.dart';
import 'presentation/widgets/art_image.dart';
import 'presentation/widgets/celebration_host.dart';
import 'presentation/widgets/music_director.dart';
import 'presentation/widgets/force_update_gate.dart';
import 'presentation/widgets/widgets.dart' show TabletFrame;
import 'infrastructure/firebase/firebase_setup.dart';
import 'infrastructure/firebase/firebase_remote_flags.dart';
import 'domain/entities/economy.dart';
import 'infrastructure/time/trusted_time_service.dart';
import 'infrastructure/l10n/language_service.dart';
import 'l10n/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

/// Reloj del juego: anclado al servidor, inmune a cambiar la hora del teléfono.
final _clock = TrustedTimeService();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Crashes, analytics y ajustes remotos. Sin Firebase el juego sigue igual.
  await initFirebase();
  // Hora del juego antes de leer cualquier timer; el servidor la corrige
  // en segundo plano.
  await _clock.restore();
  unawaited(_clock.syncWithServer());

  // Las fuentes van empaquetadas: su licencia OFL tiene que figurar en la app.
  LicenseRegistry.addLicense(() async* {
    for (final family in const ['Marcellus', 'Figtree', 'Literata']) {
      final text = await rootBundle.loadString('assets/fonts/OFL-$family.txt');
      yield LicenseEntryWithLineBreaks([family], text);
    }
  });

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  final container = ProviderContainer();
  // Idioma antes de leer contenido: el de Ajustes o el del teléfono.
  final lang = resolveLanguage(
      await container.read(playerProgressProvider).language(),
      PlatformDispatcher.instance.locale);
  await applyLanguage(lang);
  container.read(languageProvider.notifier).state = lang;
  final flags = container.read(remoteFlagsSourceProvider);
  if (flags is FirebaseRemoteFlags) await flags.init();
  // La economía de la sesión queda fija desde acá (ver EconomyTuning).
  EconomyTuning.current = flags.current.economy;
  unawaited(flags.refresh());
  final scheduler = container.read(notificationSchedulerProvider);
  await scheduler.init();
  // Tocar un aviso deja la ruta pendiente; el Home la abre cuando está listo.
  void openFromNotification(String? payload) {
    final route = routeForNotification(payload);
    if (route != null) {
      container.read(pendingNotificationRouteProvider.notifier).state = route;
    }
  }

  scheduler.onTap = openFromNotification;
  openFromNotification(await scheduler.launchPayload());
  final sfx = container.read(sfxServiceProvider);
  final progress = container.read(playerProgressProvider);
  await Future.wait([sfx.init(), ArtCatalog.load()]);
  sfx.setEnabled(await progress.isSfxEnabled());
  AppFeedback.configure(sfx: sfx, haptics: await progress.isHapticsEnabled());
  final music = container.read(musicServiceProvider)
    ..setEnabled(await progress.isMusicEnabled());
  final volume = await progress.musicVolume();
  if (volume != null) music.setVolume(volume);
  AppMotion.userPrefersReduced.value = await progress.isReduceMotion();
  await container.read(iapServiceProvider).init();
  container.read(analyticsProvider).enabled =
      await progress.isAnalyticsEnabled();

  // La pantalla nativa (logo de Oraki) sigue hasta que la intro tenga el logo.
  deferFirstFrameForBrandIntro();
  runApp(UncontrolledProviderScope(
    container: container,
    child: const TheMessengerApp(),
  ));
  // Consentimiento de anuncios (puede mostrar un formulario) y SDK de AdMob,
  // con la app ya dibujada.
  WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(container.read(rewardedAdsServiceProvider).init()));
}

class TheMessengerApp extends ConsumerStatefulWidget {
  const TheMessengerApp({super.key});

  @override
  ConsumerState<TheMessengerApp> createState() => _TheMessengerAppState();
}

class _TheMessengerAppState extends ConsumerState<TheMessengerApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Sesiones para la retención: abrir y volver de segundo plano. La
    // música se calla en segundo plano (en Android seguiría sonando).
    final sessions = ref.read(trackSessionUseCaseProvider);
    final music = ref.read(musicServiceProvider);
    sessions.open();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _resyncClock();
        sessions.open();
        music.resumeFromBackground();
      },
      onPause: () {
        HomeNotifier.clearAway();
        sessions.pause();
        music.pauseForBackground();
        // Al salir, la partida sube ya (el teléfono puede cerrar la app).
        ref.read(cloudSyncProvider).flush();
      },
    );
  }

  /// Al volver, la hora del juego se reestima (el teléfono pudo dormir o
  /// cambiar de hora) y las misiones se recalculan con ella.
  Future<void> _resyncClock() async {
    await _clock.restore();
    if (mounted) _reloadTimeDependent();
    if (await _clock.syncWithServer() && mounted) _reloadTimeDependent();
  }

  // Pudo pasar la medianoche o el lunes: el tablón y los semanales cambian.
  void _reloadTimeDependent() {
    ref.invalidate(homeProvider);
    ref.invalidate(guildProvider);
    ref.invalidate(weeklyProvider);
    // La hora del teléfono que corresponde a cada aviso cambió con el reloj.
    ref.read(homeProvider.future).then(
        (_) => ref.read(homeProvider.notifier).syncAllNotifications(),
        onError: (_) {});
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Via Imperia',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.theme,
      routerConfig: appRouter,
      locale: Locale(ref.watch(languageProvider)),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // Logros y rangos nuevos se festejan sobre cualquier pantalla, y la
      // música sigue a la pantalla y a la hora.
      // La barra de estado va en tinta sobre el papel; las pantallas con
      // cielo (home, login) la cambian con su propio AnnotatedRegion.
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        // Primero la intro del estudio (Oraki Games), a pantalla completa.
        child: BrandIntroGate(
          child: TabletFrame(
            child: MusicDirector(
              router: appRouter,
              child: ForceUpdateGate(
                child: CelebrationHost(
                    router: appRouter, child: child ?? const SizedBox()),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
