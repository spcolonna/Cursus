// lib/infrastructure/notifications/notification_service.dart
//
// Implementación de NotificationScheduler con flutter_local_notifications.
// Sin backend: todo son avisos locales programados en el dispositivo.
//
// Restricción dura de iOS: una app puede tener como máximo 64 notificaciones
// locales pendientes; las que pasan de ahí se descartan en silencio. Por eso
// programamos solo los DOS próximos eventos de cada misión más la entrega, y
// reprogramamos cada vez que el reloj de la misión se mueve.

import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui' show Locale;

import 'package:flutter/services.dart' show MethodChannel;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../domain/entities/entities.dart';
import '../../domain/entities/notifications.dart';
import '../../domain/repositories/repositories.dart';
import '../../domain/entities/game_clock.dart';
import '../../domain/entities/content_l10n.dart';
import '../../l10n/app_localizations.dart';

const _prefsKey = 'notification_prefs_v1';
const _registryKey = 'notification_registry_v1';

/// Cuántos eventos futuros de una misma misión se programan por adelantado.
const _eventsAheadPerMission = 2;

/// Ícono monocromo de la barra de estado de Android (res/drawable).
const _androidSmallIcon = 'ic_stat_cursus';

/// Número del ícono de la app en iOS (AppDelegate.swift).
const _badgeChannel = MethodChannel('cursus/badge');

// v2: el canal suena con el motivo de Cursus. Android fija el sonido al
// crear el canal, así que cambiarlo exige un id nuevo (y borrar el viejo).
const _channelId = 'cursus_road_v2';
const _legacyChannelIds = ['the_messenger_road'];

/// El motivo como sonido de aviso (sale de tool/gen_sfx.py): en Android es
/// res/raw/cursus_motif.wav; en iOS, cursus_motif.caf en el bundle.
const notificationSoundAndroid = 'cursus_motif';
const notificationSoundIos = 'cursus_motif.caf';
/// Los textos de los avisos, en el idioma activo (no hay BuildContext).
AppLocalizations get _l => lookupAppLocalizations(Locale(ContentL10n.lang));

class LocalNotificationService implements NotificationScheduler {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _ready = false;

  void Function(String payload)? _onTap;

  @override
  set onTap(void Function(String payload)? handler) => _onTap = handler;

  /// missionId -> ids de notificación programados para esa misión.
  /// Se persiste porque hay que poder cancelarlos en un arranque posterior.
  Map<String, List<int>> _registry = {};

  @override
  Future<void> init() async {
    if (_ready) return;

    tzdata.initializeTimeZones();
    try {
      final info = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(info.identifier));
    } catch (_) {
      // Si el dispositivo no responde, UTC es mejor que no programar nada.
      tz.setLocalLocation(tz.getLocation('UTC'));
    }

    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings(_androidSmallIcon),
        iOS: DarwinInitializationSettings(
          // El permiso se pide después, con contexto narrativo (GDD §7).
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload != null) _onTap?.call(payload);
      },
    );

    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) {
      for (final id in _legacyChannelIds) {
        await android.deleteNotificationChannel(channelId: id);
      }
      await android.createNotificationChannel(AndroidNotificationChannel(
        _channelId,
        _l.notifChannelName,
        description: _l.notifChannelDescription,
        importance: Importance.high,
        playSound: true,
        sound: const RawResourceAndroidNotificationSound(notificationSoundAndroid),
      ));
    }

    await _loadRegistry();
    _ready = true;
  }

  /// Exacto si Android lo permite (SCHEDULE_EXACT_ALARM, que desde Android 14
  /// viene apagado); si no, inexacto: el aviso puede correrse unos minutos.
  /// No pedimos el permiso: obliga a ir a Ajustes del sistema, y Play solo
  /// acepta USE_EXACT_ALARM en apps de alarma o calendario.
  Future<AndroidScheduleMode> _scheduleMode() async {
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    final exact = await android?.canScheduleExactNotifications() ?? false;
    return exact
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
  }

  // ─── Permiso ───────────────────────────────────────────────────────────────

  @override
  Future<NotificationPermission> permissionStatus() async {
    await init();
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) {
      final enabled = await android.areNotificationsEnabled();
      return enabled == true
          ? NotificationPermission.granted
          : NotificationPermission.denied;
    }
    // iOS no expone el estado sin pedirlo: lo recordamos nosotros.
    final prefs = await SharedPreferences.getInstance();
    final asked = prefs.getBool('${_prefsKey}_asked') ?? false;
    if (!asked) return NotificationPermission.notRequested;
    return (prefs.getBool('${_prefsKey}_granted') ?? false)
        ? NotificationPermission.granted
        : NotificationPermission.denied;
  }

  @override
  Future<bool> requestPermission() async {
    await init();
    var granted = false;

    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    if (ios != null) {
      granted =
          await ios.requestPermissions(alert: true, badge: true, sound: true) ??
              false;
    }

    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) {
      granted = await android.requestNotificationsPermission() ?? false;
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('${_prefsKey}_asked', true);
    await prefs.setBool('${_prefsKey}_granted', granted);
    return granted;
  }

  // ─── Preferencias ──────────────────────────────────────────────────────────

  @override
  Future<NotificationPrefs> getPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null) return const NotificationPrefs();
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return NotificationPrefs(
        enabled: json['enabled'] as bool? ?? true,
        muted: ((json['muted'] as List?) ?? [])
            .map((i) => NotificationKind.values[i as int])
            .toSet(),
      );
    } catch (_) {
      return const NotificationPrefs();
    }
  }

  @override
  Future<void> savePrefs(NotificationPrefs value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode({
        'enabled': value.enabled,
        'muted': value.muted.map((k) => k.index).toList(),
      }),
    );
    // Apagar el interruptor tiene que apagar lo ya programado.
    if (!value.enabled) await cancelAll();
  }

  // ─── Programación ──────────────────────────────────────────────────────────

  @override
  Future<void> syncMission(Mission mission,
      {required String messengerName,
      Map<String, int> badges = const {}}) async {
    await init();
    await cancelMission(mission.id);

    final prefs = await getPrefs();
    if (!prefs.enabled) return;
    if (await permissionStatus() != NotificationPermission.granted) return;

    final now = GameClock.now();
    final ids = <int>[];

    // Los próximos eventos, en orden y acotados: iOS no aguanta más. Cada
    // uno con su recordatorio antes de resolverse solo; el evento que ya
    // está esperando solo necesita el recordatorio.
    if (prefs.allows(NotificationKind.event)) {
      final place = ContentL10n.place(mission.destination);
      final payload = 'event:${mission.id}:${mission.messengerId}';
      final upcoming =
          mission.upcomingEventsAt(now).take(_eventsAheadPerMission);

      for (final event in upcoming) {
        final id = await _schedule(
          kind: NotificationKind.event,
          when: event.triggersAt,
          title: _l.notifEventTitle(messengerName, place),
          body: _l.notifEventBody(event.title,
              event.deadlineAt.difference(event.triggersAt).inMinutes),
          payload: payload,
          group: mission.messengerId,
          badge: badges[event.id],
        );
        if (id != null) ids.add(id);
      }

      final blocking = mission.blockingEventAt(now);
      for (final event in [if (blocking != null) blocking, ...upcoming]) {
        final id = await _schedule(
          kind: NotificationKind.event,
          when: event.deadlineAt
              .subtract(const Duration(minutes: kEventReminderMinutes)),
          title: _l.notifEventReminderTitle(messengerName),
          body: _l.notifEventReminderBody(event.title, kEventReminderMinutes),
          payload: '$payload:remind',
          group: mission.messengerId,
        );
        if (id != null) ids.add(id);
      }
    }

    // La entrega: cuando el viaje termina y falta apretar el botón. Con
    // eventos pendientes, a la llegada más tardía (nunca antes de poder
    // entregar); al resolverlos se reprograma.
    final arrival = mission.latestArrival();
    if (prefs.allows(NotificationKind.delivery) && arrival.isAfter(now)) {
      final id = await _schedule(
        kind: NotificationKind.delivery,
        when: arrival,
        title: _l.notifDeliveryTitle,
        body: _l.notifDeliveryBody(
            messengerName, ContentL10n.place(mission.destination)),
        payload: 'delivery:${mission.id}:${mission.messengerId}',
        group: mission.messengerId,
      );
      if (id != null) ids.add(id);
    }

    if (ids.isNotEmpty) {
      _registry[mission.id] = ids;
      await _saveRegistry();
    }
  }

  @override
  Future<void> cancelMission(String missionId) async {
    await init();
    final ids = _registry.remove(missionId);
    if (ids == null) return;
    for (final id in ids) {
      await _plugin.cancel(id: id);
    }
    await _saveRegistry();
  }

  @override
  Future<void> keepOnlyMissions(Set<String> activeMissionIds) async {
    await init();
    final stale =
        _registry.keys.where((id) => !activeMissionIds.contains(id)).toList();
    for (final id in stale) {
      await cancelMission(id);
    }
  }

  @override
  Future<void> syncReminders(
      {String? idleMessengerName, required bool contractsPending}) async {
    await init();
    await _plugin.cancel(id: _idleId);
    await _plugin.cancel(id: _contractsId);

    final prefs = await getPrefs();
    if (!prefs.enabled) return;
    if (await permissionStatus() != NotificationPermission.granted) return;

    final now = GameClock.now();
    if (idleMessengerName != null && prefs.allows(NotificationKind.idle)) {
      await _schedule(
        kind: NotificationKind.idle,
        when: idleReminderAt(now),
        title: _l.notifIdleTitle,
        body: _l.notifIdleBody(idleMessengerName),
        payload: 'idle',
        fixedId: _idleId,
      );
    }
    if (prefs.allows(NotificationKind.contracts)) {
      await _schedule(
        kind: NotificationKind.contracts,
        when: contractsReminderAt(now, pendingToday: contractsPending),
        title: _l.notifContractsTitle,
        body: _l.notifContractsBody,
        payload: 'contracts',
        fixedId: _contractsId,
      );
    }
  }

  @override
  Future<void> setBadge(int count) async {
    // En Android el lanzador pone su propio punto con los avisos visibles.
    if (!Platform.isIOS) return;
    try {
      await _badgeChannel.invokeMethod<void>('set', count);
    } catch (_) {
      // Sin el canal nativo (otra plataforma, tests) no hay número.
    }
  }

  @override
  Future<String?> launchPayload() async {
    await init();
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp != true) return null;
    return details!.notificationResponse?.payload;
  }

  @override
  Future<void> cancelAll() async {
    await init();
    await _plugin.cancelAll();
    _registry = {};
    await _saveRegistry();
  }

  @override
  Future<List<ScheduledNotification>> pending() async {
    await init();
    final requests = await _plugin.pendingNotificationRequests();
    return requests
        .map((r) => ScheduledNotification(
              id: r.id,
              title: r.title ?? '',
              body: r.body ?? '',
              // El plugin no devuelve el horario: lo guardamos en el payload.
              at: _timeFromPayload(r.payload) ?? DateTime.now(),
              kind: _kindFromPayload(r.payload),
            ))
        .toList()
      ..sort((a, b) => a.at.compareTo(b.at));
  }

  @override
  Future<void> fireTestNotification(
      {Duration delay = const Duration(seconds: 10)}) async {
    await init();
    await _plugin.zonedSchedule(
      id: _testId,
      title: _l.notifTestTitle,
      body: _l.notifTestBody,
      scheduledDate: tz.TZDateTime.now(tz.local).add(delay),
      notificationDetails: _details(NotificationKind.event),
      androidScheduleMode: await _scheduleMode(),
      payload: 'test|${DateTime.now().add(delay).toIso8601String()}',
    );
  }

  // ─── Interno ───────────────────────────────────────────────────────────────

  static const _testId = 999000;
  // Ids fijos: hay como mucho un recordatorio de cada tipo pendiente.
  static const _idleId = 999001;
  static const _contractsId = 999002;

  /// Programa un aviso y devuelve su id, o null si no correspondía.
  Future<int?> _schedule({
    required NotificationKind kind,
    required DateTime when,
    required String title,
    required String body,
    required String payload,
    int? fixedId,
    String? group,
    int? badge,
  }) async {
    final at = applyQuietHours(when, kind);
    if (!at.isAfter(GameClock.now())) return null;

    // Tope global: por debajo del límite de iOS y del cupo diario del GDD
    // (que no cuenta las decisiones).
    final already = await _plugin.pendingNotificationRequests();
    if (already.length >= kMaxPendingNotifications) return null;
    if (kind.countsTowardDailyCap &&
        await _countForDay(at) >= kMaxNotificationsPerDay) {
      return null;
    }

    final id = fixedId ?? _idFor(payload, at);
    await _plugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      // El sistema dispara con el reloj del teléfono: pasamos la hora del
      // juego a la del dispositivo.
      scheduledDate: tz.TZDateTime.from(GameClock.toDevice(at), tz.local),
      notificationDetails: _details(kind, group: group, badge: badge),
      androidScheduleMode: await _scheduleMode(),
      payload: '$payload|${at.toIso8601String()}',
    );
    return id;
  }

  /// [group] junta los avisos de un mismo mensajero; [badge] es el número
  /// que queda en el ícono de la app en iOS (null = no lo toca).
  NotificationDetails _details(NotificationKind kind,
          {String? group, int? badge}) =>
      NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _l.notifChannelName,
          channelDescription: _l.notifChannelDescription,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
          icon: _androidSmallIcon,
          groupKey: group == null ? null : 'cursus.messenger.$group',
          sound: const RawResourceAndroidNotificationSound(notificationSoundAndroid),
        ),
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
          sound: notificationSoundIos,
          badgeNumber: badge,
          threadIdentifier: group == null ? kind.name : 'messenger-$group',
        ),
      );

  /// Cuántos avisos del cupo diario ya hay programados para el día de [day].
  Future<int> _countForDay(DateTime day) async {
    final requests = await _plugin.pendingNotificationRequests();
    var count = 0;
    for (final r in requests) {
      if (!_kindFromPayload(r.payload).countsTowardDailyCap) continue;
      final at = _timeFromPayload(r.payload);
      if (at == null) continue;
      if (at.year == day.year && at.month == day.month && at.day == day.day) {
        count++;
      }
    }
    return count;
  }

  /// Id de 31 bits a partir del payload y el horario. Object.hash no es
  /// estable entre arranques: los ids se recuerdan en el registro persistido.
  int _idFor(String payload, DateTime at) =>
      Object.hash(payload, at.millisecondsSinceEpoch).abs() % 0x7FFFFFFF;

  static DateTime? _timeFromPayload(String? payload) {
    if (payload == null || !payload.contains('|')) return null;
    return DateTime.tryParse(payload.split('|').last);
  }

  static NotificationKind _kindFromPayload(String? payload) {
    final head = payload?.split(RegExp('[:|]')).first ?? '';
    return switch (head) {
      'delivery' => NotificationKind.delivery,
      'idle' => NotificationKind.idle,
      'contracts' => NotificationKind.contracts,
      _ => NotificationKind.event,
    };
  }

  Future<void> _loadRegistry() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_registryKey);
    if (raw == null) return;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      _registry = {
        for (final e in json.entries)
          e.key: (e.value as List).map((i) => i as int).toList()
      };
    } catch (_) {
      _registry = {};
    }
  }

  Future<void> _saveRegistry() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_registryKey, jsonEncode(_registry));
  }
}
