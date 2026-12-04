import '../entities/economy.dart';
import 'dart:math';
import '../entities/domain_strings.dart';
import '../entities/entities.dart';
import '../entities/guild.dart';
import '../entities/skill_tree.dart';
import '../entities/world.dart';
import '../entities/content.dart';
import '../entities/notifications.dart';
import '../entities/progression.dart';
import 'event_selection.dart';
import 'forecast.dart';
import '../repositories/content_catalog.dart';
import '../repositories/repositories.dart';
import '../entities/game_clock.dart';

// ─── Sign In ──────────────────────────────────────────────────────────────────
class SignInUseCase {
  final AuthRepository _auth;
  SignInUseCase(this._auth);

  /// Modo invitado inmediato (GDD §7). Auth real llega con Firebase (Fase 4).
  Future<({User user, bool isFirstLogin})> executeAsGuest({
    String displayName = 'Mensajero',
  }) async {
    final user = await _auth.signIn(name: displayName.trim().isEmpty
        ? 'Mensajero'
        : displayName.trim());
    final isFirst = await _auth.isFirstLogin();
    return (user: user, isFirstLogin: isFirst);
  }
}

// ─── Home State ───────────────────────────────────────────────────────────────
// Un slot por mensajero — cada uno puede tener su propia misión activa
class MessengerSlot {
  final Messenger messenger;
  final Mission? activeMission;
  final MissionEvent? pendingEvent;
  final TutorialMission? nextTutorial;
  final List<GameRoute> availableRoutes;

  const MessengerSlot({
    required this.messenger,
    this.activeMission,
    this.pendingEvent,
    this.nextTutorial,
    this.availableRoutes = const [],
  });
}

/// Lo que toca jugar en la historia: el arco, su capítulo y el rango que pide.
class StoryStep {
  final StoryArcDef arc;
  final StoryMissionConfig chapter;
  final int requiredRank;
  /// Capítulo de un arco que se vuelve a recorrer (ver [ArcReplay]).
  final bool isReplay;
  const StoryStep(this.arc, this.chapter, this.requiredRank,
      {this.isReplay = false});
}

/// Próximo capítulo de la historia según el mundo, o null si no queda
/// ninguno abierto. Los arcos se juegan en orden: uno que pide otro arco
/// terminado espera a que se cierre.
StoryStep? nextStoryStep(GameContentCatalog content, WorldState world) {
  // Un recorrido en curso va primero: el jugador lo eligió.
  if (world.replay case final r?) {
    final arc = content.arcs.where((a) => a.id == r.arcId).firstOrNull;
    final chapter = arc == null
        ? null
        : content.storyMissionFor(
            arc.id, r.stage, world.viewFor(arc.id).flags);
    if (arc != null && chapter != null) {
      return StoryStep(arc, chapter, 0, isReplay: true);
    }
  }
  for (final arc in content.arcs) {
    if (world.arcCompleted(arc.id)) continue;
    if (arc.requiredArc != null && !world.arcCompleted(arc.requiredArc!)) {
      continue;
    }
    final stage = world.arcProgress[arc.id] ?? 0;
    if (stage >= arc.stageCount) continue;
    final chapter = content.storyMissionFor(arc.id, stage, world.flags);
    if (chapter == null) continue;
    return StoryStep(arc, chapter, max(arc.minRank, chapter.minRank));
  }
  return null;
}

class HomeState {
  final List<MessengerSlot> slots;
  // Próximo capítulo de historia disponible (lo juega el mensajero principal).
  final StoryMissionConfig? nextStoryMission;
  /// Título del arco de [nextStoryMission].
  final String? storyArcTitle;
  /// Capítulo que sigue pero pide más rango: el Home lo muestra cerrado,
  /// para que el jugador sepa que la historia sigue y qué le falta.
  final StoryStep? lockedStory;
  /// [nextStoryMission] es de un arco que se vuelve a recorrer.
  final bool storyIsReplay;
  /// Eventos que se resolvieron solos mientras el jugador no estaba mirando.
  /// El Home tiene que avisarlo: pasó algo y no fue decisión suya.
  final List<AutoResolvedEvent> autoResolved;
  /// Lo que recuperaron descansando los mensajeros libres desde la última vez.
  final List<RestRecovery> rested;

  const HomeState({
    required this.slots,
    this.nextStoryMission,
    this.storyArcTitle,
    this.lockedStory,
    this.storyIsReplay = false,
    this.autoResolved = const [],
    this.rested = const [],
  });

  // Retrocompat — primer mensajero
  Messenger? get messenger => slots.isEmpty ? null : slots.first.messenger;
  Mission? get activeMission => slots.isEmpty ? null : slots.first.activeMission;
  MissionEvent? get pendingEvent => slots.isEmpty ? null : slots.first.pendingEvent;
  TutorialMission? get nextTutorial => slots.isEmpty ? null : slots.first.nextTutorial;
  List<GameRoute> get availableRoutes => slots.isEmpty ? [] : slots.first.availableRoutes;

  /// Slot del mensajero [messengerId]; sin id (o si ya no existe), el principal.
  MessengerSlot? slotFor(String? messengerId) {
    if (slots.isEmpty) return null;
    return slots.where((s) => s.messenger.id == messengerId).firstOrNull ??
        slots.first;
  }

  bool get tutorialDone => messenger?.tutorialComplete ?? false;

  // ¿Se puede desbloquear un nuevo slot?
  bool get canUnlockNextSlot {
    final primaryDone = messenger?.tutorialComplete ?? false;
    final nextSlot = slots.length;
    final required = messengerSlotRequiredTutorials[nextSlot] ?? 999;
    return primaryDone &&
        (messenger?.tutorialMissionIndex ?? 0) >= required &&
        messengerSlotCosts.containsKey(nextSlot);
  }

  int get nextSlotCost => messengerSlotCosts[slots.length] ?? 999;
}

/// Un evento que se resolvió por instinto: el jugador no llegó a decidir.
class AutoResolvedEvent {
  final String messengerName;
  final String eventTitle;
  final String chosenOptionText;
  const AutoResolvedEvent({
    required this.messengerName,
    required this.eventTitle,
    required this.chosenOptionText,
  });
}

// ─── Get Home State ───────────────────────────────────────────────────────────
class GetHomeStateUseCase {
  final MessengerRepository _messenger;
  final MissionRepository _mission;
  final WorldRepository _world;
  final GameContentCatalog _content;
  GetHomeStateUseCase(
      this._messenger, this._mission, this._world, this._content);

  /// Solo lee. [autoResolved] y [rested] son lo que devolvieron
  /// [AutoResolveExpiredEventsUseCase] y [RecoverRestingUseCase] justo antes,
  /// para avisarle al jugador.
  Future<HomeState> execute(
      {List<AutoResolvedEvent> autoResolved = const [],
      List<RestRecovery> rested = const []}) async {
    final messengers = await _messenger.getAllMessengers();
    if (messengers.isEmpty) {
      return const HomeState(slots: []);
    }
    final world = await _world.getState();

    final activeMissions = await _mission.getAllActiveMissions();

    final slots = <MessengerSlot>[];

    for (final m in messengers) {
      final activeMission = activeMissions
          .where((x) => x.messengerId == m.id)
          .firstOrNull;

      List<GameRoute> availableRoutes = [];
      TutorialMission? nextTutorial;

      if (activeMission == null) {
        if (!m.tutorialComplete) {
          final idx = m.tutorialMissionIndex;
          final tutorials = _content.tutorialMissions;
          if (idx < tutorials.length) {
            nextTutorial = tutorials[idx];
          }
        } else {
          availableRoutes = [
            for (final r in await _mission.getAvailableRoutes(m.rank, world))
              r.patron != null &&
                      hasFactionPerk(_content.factionUnlocks, world,
                          FactionPerk.patronPay,
                          faction: r.patron)
                  ? r.copyWith(payBonus: kPatronPayBonus)
                  : r
          ];
        }
      }

      slots.add(MessengerSlot(
        messenger: m,
        activeMission: activeMission,
        pendingEvent: activeMission?.pendingEvent,
        nextTutorial: nextTutorial,
        availableRoutes: availableRoutes,
      ));
    }

    // Historia: próximo capítulo, si el mensajero principal está libre.
    StoryStep? step;
    final primary = messengers.first;
    final primaryBusy =
        activeMissions.any((x) => x.messengerId == primary.id);
    if (primary.tutorialComplete && !primaryBusy) {
      step = nextStoryStep(_content, world);
    }
    final open = step != null && primary.rank >= step.requiredRank;
    // El primer capítulo de todos no se anuncia cerrado: recién salido del
    // tutorial, el jugador tiene que aprender las rutas primero.
    final teaser = step != null &&
        !open &&
        (step.chapter.stage > 0 || step.arc.requiredArc != null);

    return HomeState(
      slots: slots,
      nextStoryMission: open ? step.chapter : null,
      storyArcTitle: step?.arc.title,
      lockedStory: teaser ? step : null,
      storyIsReplay: open && step.isReplay,
      autoResolved: autoResolved,
      rested: rested,
    );
  }
}

// ─── Reparación de arcos ──────────────────────────────────────────────────────
// Partidas viejas: si el evento que decidía el camino se auto-resolvió antes
// de que la auto-resolución aplicara flags, el arco quedó sin flag de camino.
// El catálogo cae en la variante por defecto; acá se deja el mundo coherente
// con esa variante (flag puesto y una línea de diario).
class RepairArcStateUseCase {
  final WorldRepository _world;
  final GameContentCatalog _content;
  RepairArcStateUseCase(this._world, this._content);

  /// Devuelve true si tuvo que reparar algo.
  Future<bool> execute() async {
    var world = await _world.getState();
    var repaired = false;
    for (final arc in _content.arcs) {
      if (world.arcCompleted(arc.id)) continue;
      final stage = world.arcProgress[arc.id] ?? 0;
      // Solo los arcos en curso: uno sin empezar todavía no tiene camino.
      if (stage == 0 || stage >= arc.stageCount) continue;

      final chapter = _content.storyMissionFor(arc.id, stage, world.flags);
      final missing = chapter?.requiredFlag;
      if (missing == null || world.hasFlag(missing)) continue;

      world = world.applyChoiceEffects(
        setFlags: [missing],
        journalNote: ds('ui.journal.arc_repaired'),
      );
      repaired = true;
    }
    if (repaired) await _world.saveState(world);
    return repaired;
  }
}

// ─── Volver a recorrer un arco ───────────────────────────────────────────────
// Un arco terminado se puede jugar de nuevo para buscar otro final. Corre
// aparte de la partida (ver [ArcReplay]): la partida no cambia, y un final
// nuevo suma a la galería, a los logros y abre su premio.

/// ¿Se puede empezar a recorrer [arcId] ahora? Hace falta haberlo terminado,
/// no tener otro recorrido abierto ni un capítulo de historia en viaje.
bool canStartArcReplay(
        WorldState world, String arcId, List<Mission> activeMissions) =>
    world.arcCompleted(arcId) &&
    world.replay == null &&
    !activeMissions.any((m) => m.arcId != null);

class StartArcReplayUseCase {
  final WorldRepository _world;
  final MissionRepository _mission;
  final GameContentCatalog _content;
  StartArcReplayUseCase(this._world, this._mission, this._content);

  Future<void> execute(String arcId) async {
    final world = await _world.getState();
    final active = await _mission.getAllActiveMissions();
    if (!canStartArcReplay(world, arcId, active)) {
      throw Exception(ds('ui.error.replay_unavailable'));
    }
    await _world.saveState(world.copyWith(
      replay: ArcReplay(
        arcId: arcId,
        hidden: world.flags.intersection(_content.arcFlags(arcId)),
      ),
    ));
  }
}

/// Deja el recorrido sin terminar. No se puede con un capítulo en viaje.
class AbandonArcReplayUseCase {
  final WorldRepository _world;
  final MissionRepository _mission;
  AbandonArcReplayUseCase(this._world, this._mission);

  Future<void> execute() async {
    final world = await _world.getState();
    final arcId = world.replay?.arcId;
    if (arcId == null) return;
    final active = await _mission.getAllActiveMissions();
    if (active.any((m) => m.arcId == arcId)) {
      throw Exception(ds('ui.error.replay_in_progress'));
    }
    await _world.saveState(world.copyWith(clearReplay: true));
  }
}

// ─── Auto-resolución ─────────────────────────────────────────────────────────
// Eventos cuya ventana de decisión venció se resuelven solos con la opción más
// segura, tirando los dados como si el jugador la hubiera elegido. Evita misiones congeladas para siempre si el
// jugador no abre la app. Escribe en disco: se corre antes de leer el Home.
/// Avance de la misión según los eventos resueltos (10-90; 90 sin eventos).
/// Lo usan la respuesta del jugador y el instinto: los dos mueven la barra.
int eventProgressPct(List<MissionEvent> events) {
  if (events.isEmpty) return 90;
  final resolved = events.where((e) => e.status == EventStatus.resolved).length;
  return ((resolved / events.length) * 85).round().clamp(10, 90);
}

class AutoResolveExpiredEventsUseCase {
  final MessengerRepository _messenger;
  final MissionRepository _mission;
  final WorldRepository _world;
  final OutcomeRoller _roller;
  AutoResolveExpiredEventsUseCase(this._messenger, this._mission, this._world,
      {Random? rng})
      : _roller = OutcomeRoller(rng ?? Random());

  Future<List<AutoResolvedEvent>> execute({DateTime? now}) async {
    final report = <AutoResolvedEvent>[];
    final missions = await _mission.getAllActiveMissions();
    if (missions.isEmpty) return report;
    final messengers = await _messenger.getAllMessengers();
    for (final mission in missions) {
      // Se relee por misión: la anterior pudo haber dejado flags nuevos.
      final world = await _world.getState();
      await _autoResolveExpired(
          mission, messengers, world, now ?? GameClock.now(), report);
    }
    return report;
  }

  /// Resuelve automáticamente los eventos con ventana de decisión vencida
  /// (no aplica a tutoriales: sus ventanas son de minutos y son guiados).
  /// Aplica los efectos narrativos de la opción elegida (rep/flags/diario):
  /// sin ellos, un evento de historia auto-resuelto trababa el arco.
  Future<Mission> _autoResolveExpired(Mission mission,
      List<Messenger> messengers, WorldState world, DateTime now,
      [List<AutoResolvedEvent>? report]) async {
    if (mission.isTutorial) return mission;
    var messenger =
        messengers.where((m) => m.id == mission.messengerId).firstOrNull;

    var current = mission;
    var changed = false;

    while (true) {
      final expired = current.events
          .where((e) => e.isUnresolved && now.isAfter(e.deadlineAt))
          .firstOrNull;
      if (expired == null) break;

      // La opción más segura entre las que el mensajero puede usar.
      final usable = expired.options
          .where((o) =>
              optionVisible(o, world.viewFor(mission.arcId)) &&
              meetsOptionRequirements(o, messenger,
                  world: world.viewFor(mission.arcId)))
          .toList()
        ..sort((a, b) => a.riskLevel.compareTo(b.riskLevel));
      final option = usable.isNotEmpty ? usable.first : expired.options.first;

      // El instinto tira los mismos dados que el jugador (sin XP): ignorar
      // un evento no puede convenir más que contestarlo.
      final frozenAt = current.frozenBy(expired, expired.deadlineAt);
      final raw = _roller
          .roll(option, messenger, false,
              routeMinutes: plannedRouteMinutes(frozenAt))
          .outcome;
      final worstPackage = packageAfterEvent(
        frozenAt.packageState,
        hit: raw.packageState != PackageState.intact,
        healthAfter: messenger == null
            ? 100
            : (messenger.health + raw.healthDelta).clamp(0, 100),
        isTutorial: frozenAt.isTutorial,
      );
      final outcome = EventOutcome(
        type: raw.type,
        narrative: ds('ui.instinct.narrative.${raw.type.name}',
            {'option': option.text.toLowerCase()}),
        healthDelta: raw.healthDelta,
        timeDeltaMinutes: raw.timeDeltaMinutes,
        packageState: worstPackage,
        chosenOptionText: ds('ui.instinct.option', {'option': option.text}),
      );

      // El instinto actúa al vencer la ventana: hasta ahí estuvo detenido.
      // Primero se congela (corre los eventos siguientes) y recién después
      // se marca resuelto, sobre la lista ya corrida.
      final frozen = frozenAt;
      final events = frozen.events.map((e) {
        if (e.id == expired.id) {
          return e.copyWith(status: EventStatus.resolved, outcome: outcome);
        }
        return e;
      }).toList();
      current = frozen
          .copyWith(
            packageState: worstPackage,
            events: events,
            progressPct: eventProgressPct(events),
          )
          .delayedBy(outcome.timeDeltaMinutes);
      changed = true;
      report?.add(AutoResolvedEvent(
        messengerName: messenger?.name ?? ds('ui.messenger.yours'),
        eventTitle: expired.title,
        chosenOptionText: option.text,
      ));

      if (option.repDelta != null ||
          option.setFlags != null ||
          option.journalNote != null) {
        world = world.applyChoiceEffectsFor(
          mission.arcId,
          repDelta: option.repDelta,
          setFlags: option.setFlags,
          journalNote: option.journalNote == null
              ? null
              : ds('ui.instinct.journal', {'note': option.journalNote!}),
        );
        await _world.saveState(world);
      }

      if (messenger != null) {
        messenger = messenger.copyWith(
          health: (messenger.health + outcome.healthDelta).clamp(0, 100),
          fatigue: (messenger.fatigue + SkillPerks.fatiguePerEvent(messenger))
              .clamp(0, 100),
        );
        await _messenger.saveMessenger(messenger);
      }
    }

    if (changed) await _mission.saveMission(current);
    return current;
  }
}

// ─── Accept Tutorial Mission ──────────────────────────────────────────────────
class AcceptTutorialUseCase {
  final MissionRepository _mission;
  final MessengerRepository _messenger;
  AcceptTutorialUseCase(this._mission, this._messenger);

  Future<Mission> execute(int tutorialIndex, {String? messengerId}) async {
    final messengers = await _messenger.getAllMessengers();
    final messenger = messengerId != null
        ? messengers.firstWhere((m) => m.id == messengerId)
        : messengers.first;
    if (messenger.status == MessengerStatus.injured || messenger.health <= 0) {
      throw Exception(ds('ui.error.injured'));
    }
    // Un doble toque no puede dejar dos misiones para el mismo mensajero.
    if (messenger.status != MessengerStatus.idle ||
        await _mission.getActiveMissionFor(messenger.id) != null) {
      throw Exception(ds('ui.error.messenger_busy'));
    }
    final mission = await _mission.createTutorialMission(tutorialIndex, messenger.id);
    await _messenger.saveMessenger(messenger.copyWith(
        status: MessengerStatus.onMission, clearRestingSince: true));
    return mission;
  }
}

// ─── Accept Real Mission ──────────────────────────────────────────────────────
class AcceptMissionUseCase {
  final MissionRepository _mission;
  final MessengerRepository _messenger;
  // Con el mundo y el catálogo, los eventos se eligen con
  // [pickEventsForMission]; sin ellos, el repositorio sortea del pool.
  final WorldRepository? _world;
  final GameContentCatalog? _content;
  final Random _rng;
  AcceptMissionUseCase(this._mission, this._messenger,
      {WorldRepository? world, GameContentCatalog? content, Random? rng})
      : _world = world,
        _content = content,
        _rng = rng ?? Random();

  Future<Mission> execute(GameRoute route, {String? messengerId}) async {
    final messengers = await _messenger.getAllMessengers();
    final messenger = messengerId != null
        ? messengers.firstWhere((m) => m.id == messengerId)
        : messengers.first;
    if (messenger.status == MessengerStatus.injured || messenger.health <= 0) {
      throw Exception(ds('ui.error.injured'));
    }
    if (messenger.status != MessengerStatus.idle ||
        await _mission.getActiveMissionFor(messenger.id) != null) {
      throw Exception(ds('ui.error.messenger_busy'));
    }

    // Consumir boosts comprados en la tienda para esta misión.
    final boosts = Set<String>.from(messenger.activeBoosts);
    // Sandalias de Mercurio (-20%) + perk de Velocidad 6-10 (hasta -8%).
    var durationFactor = SkillPerks.missionDurationFactor(messenger);
    if (boosts.remove('boost_speed')) durationFactor *= 0.8;
    var effectiveRoute = route;
    if (durationFactor < 1.0) {
      effectiveRoute = route.copyWith(
          durationMinutes: (route.durationMinutes * durationFactor).round());
    }
    final revealEvents = boosts.remove('boost_events'); // Mapa del explorador

    // Qué eventos salen: el pool de la ruta más las consecuencias de lo que
    // el jugador hizo antes.
    List<String>? eventIds;
    final world = await _world?.getState();
    final cfg = _content?.routeById(route.id);
    if (world != null && cfg != null) {
      final content = _content!;
      final count = cfg.minEvents +
          _rng.nextInt((cfg.maxEvents - cfg.minEvents + 1).clamp(1, 10));
      final picked = pickEventsForMission(
        pool: [
          for (final id in cfg.eventPoolIds)
            if (content.eventById(id) case final e?) e,
          ...content.consequenceEvents,
        ],
        count: count,
        world: world,
        rng: _rng,
      );
      eventIds = [for (final e in picked) e.id];
      await _world!.saveState(world.recordEvents(eventIds,
          once: [for (final e in picked) if (e.once) e.id]));
    }

    // La paga se fija con la ruta NOMINAL: ir más rápido no cobra menos.
    final mission = await _mission.createMission(
      effectiveRoute, messenger.id,
      revealEvents: revealEvents,
      eventIds: eventIds,
      payFactor:
          routePayFactor(route.durationMinutes, route.danger) * route.payBonus);
    await _messenger.saveMessenger(messenger.copyWith(
      status: MessengerStatus.onMission,
      activeBoosts: boosts,
      clearRestingSince: true,
    ));
    return mission;
  }
}

// ─── Accept Story Mission ─────────────────────────────────────────────────────
// El capítulo lo juega el mensajero principal.
class AcceptStoryMissionUseCase {
  final MissionRepository _mission;
  final MessengerRepository _messenger;
  final GameContentCatalog _content;
  AcceptStoryMissionUseCase(this._mission, this._messenger, this._content);

  Future<Mission> execute(StoryMissionConfig config) async {
    final messenger = (await _messenger.getAllMessengers()).first;
    final arc = _content.arcs.where((a) => a.id == config.arcId).firstOrNull;
    final rank = max(arc?.minRank ?? 0, config.minRank);
    if (messenger.rank < rank) {
      throw Exception(ds('ui.error.chapter_rank', {'rank': rank}));
    }
    if (messenger.status == MessengerStatus.injured || messenger.health <= 0) {
      throw Exception(ds('ui.error.injured'));
    }
    if (messenger.status != MessengerStatus.idle) {
      throw Exception(ds('ui.error.primary_busy'));
    }
    final events = [
      for (final id in config.fixedEventIds)
        if (_content.eventById(id) case final e?) e,
    ];
    final mission =
        await _mission.createStoryMission(config, messenger.id, events);
    await _messenger
        .saveMessenger(messenger.copyWith(
        status: MessengerStatus.onMission, clearRestingSince: true));
    return mission;
  }
}

// ─── Apply Shop Item ──────────────────────────────────────────────────────────
/// Skill que sube cada manual de la tienda.
SkillType? manualSkillFor(String itemId) => switch (itemId) {
      'skill_speed_1' => SkillType.speed,
      'skill_stealth_1' => SkillType.stealth,
      'skill_combat_1' => SkillType.combat,
      'skill_survival_1' => SkillType.survival,
      'skill_contacts_1' => SkillType.contacts,
      _ => null,
    };

/// Precio en Denarios del manual que sube una skill desde [currentLevel]
/// (GDD §5: 200 / 500 / 1.200 / 2.500). null = ya está en el nivel máximo.
int? manualPriceFor(int currentLevel) => kManualDenarios[currentLevel];

/// El mismo manual pagado con Aureos (ajustable en remoto).
int? manualAureosPriceFor(int currentLevel) =>
    EconomyTuning.current.manualAureosFor(currentLevel);

/// Compra con moneda blanda: cobra de la billetera común (la del principal)
/// y aplica el efecto al mensajero [targetId].
class ApplyShopItemUseCase {
  final MessengerRepository _messenger;
  ApplyShopItemUseCase(this._messenger);

  Future<Messenger> execute({
    required String targetId,
    required String itemId,
    int denariosCost = 0,
    int aureosCost = 0,
    bool payWithAureos = false,
  }) async {
    final all = await _messenger.getAllMessengers();
    var payer = all.first;
    var target = all.firstWhere((m) => m.id == targetId);

    final manualSkill = manualSkillFor(itemId);
    if (manualSkill != null) {
      final level = target.skillLevel(manualSkill);
      final price = payWithAureos
          ? manualAureosPriceFor(level)
          : manualPriceFor(level);
      if (price == null) {
        throw Exception(ds('ui.error.manual_maxed', {
          'name': target.name,
          'skill': manualSkill.label,
          'level': kMaxSkillLevel,
        }));
      }
      // El precio lo pone el dominio, no la pantalla.
      if (payWithAureos) {
        denariosCost = 0;
        aureosCost = price;
      } else {
        denariosCost = price;
        aureosCost = 0;
      }
    }
    if (payer.denarios < denariosCost) {
      throw Exception(ds('ui.error.no_denarios',
          {'cost': denariosCost, 'have': payer.denarios}));
    }
    if (payer.aureos < aureosCost) {
      throw Exception(ds('ui.error.no_aureos',
          {'cost': aureosCost, 'have': payer.aureos}));
    }
    payer = payer.copyWith(
      denarios: payer.denarios - denariosCost,
      aureos: payer.aureos - aureosCost,
    );
    if (target.id == payer.id) target = payer;

    Messenger updated = switch (itemId) {
      'boost_health_small' =>
        target.copyWith(health: (target.health + 30).clamp(0, 100)),
      'boost_health_full' => target.copyWith(health: 100),
      'boost_fatigue' => target.copyWith(fatigue: 0),
      // Boosts persistentes: se consumen al aceptar la próxima misión.
      'boost_speed' || 'boost_events' =>
        target.copyWith(activeBoosts: {...target.activeBoosts, itemId}),
      // El mapa del mercado negro es el mismo mapa, pagado en Denarios.
      'boost_events_black' =>
        target.copyWith(activeBoosts: {...target.activeBoosts, 'boost_events'}),
      // Los Sellos son de la billetera común.
      'seal_single' => target.copyWith(seals: target.seals + 1),
      'seal_pack_10' => target.copyWith(seals: target.seals + 10),
      _ when manualSkill != null => target.raiseSkill(manualSkill),
      _ => target,
    };
    if (itemId.startsWith('seal_') && target.id != payer.id) {
      payer = payer.copyWith(
          seals: payer.seals + (itemId == 'seal_pack_10' ? 10 : 1));
      updated = target;
    }

    // Curarse saca al mensajero del estado "herido".
    if (updated.status == MessengerStatus.injured && updated.health > 0) {
      updated = updated.copyWith(status: MessengerStatus.idle);
    }

    if (updated.id != payer.id) await _messenger.saveMessenger(payer);
    await _messenger.saveMessenger(updated);
    return updated;
  }
}

// ─── Compras con dinero real ──────────────────────────────────────────────────
/// Lo que entrega cada producto de la tienda real. Vive en el dominio para que
/// lo acrediten por igual la compra confirmada por la tienda y el sandbox.
class PurchaseReward {
  final int aureos;
  final int denarios;
  final int seals;
  final bool fullRest;     // salud 100 y fatiga 0
  final bool extraSlot;    // abre el 2.º mensajero gratis
  final int skillPicks;    // niveles de skill a elección

  const PurchaseReward({
    this.aureos = 0,
    this.denarios = 0,
    this.seals = 0,
    this.fullRest = false,
    this.extraSlot = false,
    this.skillPicks = 0,
  });
}

PurchaseReward? purchaseRewardFor(String shopItemId) => switch (shopItemId) {
      'aureos_small' => const PurchaseReward(aureos: 50),
      'aureos_medium' => const PurchaseReward(aureos: 120),
      'aureos_large' => const PurchaseReward(aureos: 300),
      'aureos_mega' => const PurchaseReward(aureos: 800, denarios: 500),
      'bundle_starter' => const PurchaseReward(
          aureos: 30, seals: 2, fullRest: true, extraSlot: true),
      'bundle_warrior' => const PurchaseReward(aureos: 50, skillPicks: 2),
      _ => null,
    };

/// Los niveles de skill a elección se guardan como boosts con prefijo
/// [kSkillPickPrefix], uno por nivel. `iap_skill_pick_2` es el formato de la
/// versión 1.0.0+2 y vale por dos.
const kSkillPickPrefix = 'iap_skill_pick';
const _kLegacySkillPick2 = 'iap_skill_pick_2';

int skillPicksOf(Messenger m) => m.activeBoosts
    .where((b) => b.startsWith(kSkillPickPrefix))
    .fold(0, (n, b) => n + (b == _kLegacySkillPick2 ? 2 : 1));

class CreditPurchaseUseCase {
  final MessengerRepository _messenger;
  CreditPurchaseUseCase(this._messenger);

  /// Acredita [shopItemId] al mensajero principal. Devuelve null si el
  /// producto no existe.
  Future<PurchaseReward?> execute(String shopItemId) async {
    final reward = purchaseRewardFor(shopItemId);
    if (reward == null) return null;
    final all = await _messenger.getAllMessengers();
    if (all.isEmpty) return null;
    var primary = all.first;

    final stamp = DateTime.now().microsecondsSinceEpoch;
    primary = primary.copyWith(
      aureos: primary.aureos + reward.aureos,
      denarios: primary.denarios + reward.denarios,
      seals: primary.seals + reward.seals,
      health: reward.fullRest ? 100 : null,
      fatigue: reward.fullRest ? 0 : null,
      activeBoosts: {
        ...primary.activeBoosts,
        for (var i = 0; i < reward.skillPicks; i++)
          '$kSkillPickPrefix:$stamp:$i',
      },
      status: reward.fullRest && primary.status == MessengerStatus.injured
          ? MessengerStatus.idle
          : null,
    );
    await _messenger.saveMessenger(primary);

    if (reward.extraSlot && all.length < 2) {
      // unlockSlot cobra el slot: se le devuelve lo cobrado al principal.
      final cost = messengerSlotCosts[1] ?? 0;
      final funded = primary.copyWith(aureos: primary.aureos + cost);
      await _messenger.unlockSlot(
        payer: funded,
        newName: ds('ui.messenger.second_name'),
        gender: primary.gender,
        slotIndex: 1,
      );
    }
    return reward;
  }
}

/// Usa un nivel a elección (Pack del Guerrero) en [skill].
class UseSkillPickUseCase {
  final MessengerRepository _messenger;
  UseSkillPickUseCase(this._messenger);

  Future<Messenger> execute({
    required String messengerId,
    required SkillType skill,
  }) async {
    final all = await _messenger.getAllMessengers();
    // Los niveles los compra (y guarda) el principal; se aplican a cualquiera.
    var owner = all.first;
    if (skillPicksOf(owner) <= 0) {
      throw Exception(ds('ui.error.no_skill_picks'));
    }
    final boosts = Set<String>.from(owner.activeBoosts);
    final pick = boosts.firstWhere((b) => b.startsWith(kSkillPickPrefix));
    boosts.remove(pick);
    if (pick == _kLegacySkillPick2) boosts.add('$kSkillPickPrefix:legacy');
    owner = owner.copyWith(activeBoosts: boosts);

    var target =
        owner.id == messengerId ? owner : all.firstWhere((m) => m.id == messengerId);
    if (target.skillLevel(skill) >= kMaxSkillLevel) {
      throw Exception(
          ds('ui.error.skill_pick_maxed', {'level': kMaxSkillLevel}));
    }
    target = target.raiseSkill(skill);
    if (target.id == owner.id) {
      await _messenger.saveMessenger(target);
    } else {
      await _messenger.saveMessenger(owner);
      await _messenger.saveMessenger(target);
    }
    return target;
  }
}

// ─── Premio de "Primeros pasos" ──────────────────────────────────────────────
const int kChecklistRewardAureos = 3;
const int kChecklistRewardSeals = 1;

/// Acredita el premio del checklist en la billetera común (el principal).
class ClaimChecklistRewardUseCase {
  final MessengerRepository _messenger;
  ClaimChecklistRewardUseCase(this._messenger);

  Future<bool> execute() async {
    final messengers = await _messenger.getAllMessengers();
    if (messengers.isEmpty) return false;
    final m = messengers.first;
    await _messenger.saveMessenger(m.copyWith(
      aureos: m.aureos + kChecklistRewardAureos,
      seals: m.seals + kChecklistRewardSeals,
    ));
    return true;
  }
}

// ─── Aureo por anuncios ──────────────────────────────────────────────────────
// 1 Aureo cada 2 anuncios vistos en el día, con tope de 1 por día (GDD §6.4).
// Es la canilla gratuita de Aureos que acerca el presupuesto a ~1,5 por día.
const int kAdsPerAureo = 2;
const int kMaxAdAureosPerDay = 1;

/// El anuncio número [adsToday] del día da un Aureo.
bool adEarnsAureo(int adsToday) =>
    adsToday > 0 &&
    adsToday % kAdsPerAureo == 0 &&
    adsToday ~/ kAdsPerAureo <= kMaxAdAureosPerDay;

/// Lo que recuperó un mensajero descansando, para avisarlo en el Home.
class RestRecovery {
  final String messengerName;
  final int health;
  final int fatigue;
  /// Estaba herido y ya puede volver al camino.
  final bool healed;
  const RestRecovery({
    required this.messengerName,
    required this.health,
    required this.fatigue,
    this.healed = false,
  });

  /// Suma dos descansos del mismo mensajero (dos recargas seguidas).
  RestRecovery plus(RestRecovery o) => RestRecovery(
        messengerName: messengerName,
        health: health + o.health,
        fatigue: fatigue + o.fatigue,
        healed: healed || o.healed,
      );
}

/// Puntos (salud + fatiga) desde los que el descanso se avisa: menos es
/// ruido de una recarga del Home, no "volviste y descansó".
const int kRestNoticeMinPoints = 10;

/// Aplica la recuperación pasiva (fatiga y salud) a los mensajeros sin misión.
/// Solo escribe a los que cambiaron. Devuelve lo que vale la pena avisar.
class RecoverRestingUseCase {
  final MessengerRepository _messenger;
  RecoverRestingUseCase(this._messenger);

  Future<List<RestRecovery>> execute({DateTime? now}) async {
    final at = now ?? GameClock.now();
    final notices = <RestRecovery>[];
    for (final m in await _messenger.getAllMessengers()) {
      final r = m.recoverWhileResting(at);
      if (r.fatigue != m.fatigue ||
          r.health != m.health ||
          r.status != m.status ||
          r.restingSince != m.restingSince) {
        await _messenger.saveMessenger(r);
      }
      final health = r.health - m.health;
      final fatigue = m.fatigue - r.fatigue;
      final healed = m.status == MessengerStatus.injured &&
          r.status != MessengerStatus.injured;
      if (healed || health + fatigue >= kRestNoticeMinPoints) {
        notices.add(RestRecovery(
            messengerName: m.name,
            health: health,
            fatigue: fatigue,
            healed: healed));
      }
    }
    return notices;
  }
}

/// Acredita el Aureo del anuncio en la billetera común (el principal).
class GrantAdAureoUseCase {
  final MessengerRepository _messenger;
  GrantAdAureoUseCase(this._messenger);

  /// Devuelve si se acreditó el Aureo.
  Future<bool> execute(int adsToday) async {
    if (!adEarnsAureo(adsToday)) return false;
    final messengers = await _messenger.getAllMessengers();
    if (messengers.isEmpty) return false;
    final m = messengers.first;
    await _messenger.saveMessenger(m.copyWith(aureos: m.aureos + 1));
    return true;
  }
}

// ─── Skip to next event ───────────────────────────────────────────────────────
// Cuesta denarios. El costo escala con el tiempo que se ahorra.
class SkipToNextEventUseCase {
  final MissionRepository _mission;
  final MessengerRepository _messenger;
  SkipToNextEventUseCase(this._mission, this._messenger);

  // Calcular cuánto cuesta adelantar (preview sin ejecutar)
  static int costFor(Mission mission, {DateTime? now}) {
    final at = now ?? GameClock.now();
    final minutesAhead = mission.minutesToNextStopAt(at);
    // Sin eventos por delante y ya en destino: no hay nada que cobrar.
    if (minutesAhead <= 0 && mission.nextUpcomingEventAt(at) == null) return 0;
    // Denarios por minuto adelantado (ajustable en remoto), mínimo 10,
    // máximo 1200: los tramos largos no pueden salir más baratos que los
    // anuncios ni los Aureos.
    return (minutesAhead * EconomyTuning.current.skipDenariosPerMinute)
        .clamp(10, 1200);
  }

  Future<({Mission mission, int cost})> execute({
    required Mission mission,
    required String messengerId,
  }) async {
    final cost = costFor(mission);
    final messengers = await _messenger.getAllMessengers();
    // La billetera es una sola: paga el principal, sea cual sea el mensajero.
    final payer = messengers.first;

    if (payer.denarios < cost) {
      throw Exception(ds('ui.error.no_denarios',
          {'cost': cost, 'have': payer.denarios}));
    }

    final updatedMission = mission.fastForward(GameClock.now());
    await _mission.saveMission(updatedMission);
    await _messenger.saveMessenger(payer.copyWith(
      denarios: payer.denarios - cost,
    ));

    return (mission: updatedMission, cost: cost);
  }
}

// ─── Adelantar por anuncio ───────────────────────────────────────────────────
// Premio del rewarded ad (GDD §6.4): adelanta hasta [minutes] sin saltear el
// próximo evento ni pasarse de la llegada.
class AdvanceMissionUseCase {
  final MissionRepository _mission;
  AdvanceMissionUseCase(this._mission);

  Future<Mission?> execute(String messengerId, int minutes) async {
    if (minutes <= 0) return null;
    final mission = await _mission.getActiveMissionFor(messengerId);
    if (mission == null) return null;
    final updated =
        mission.fastForward(GameClock.now(), max: Duration(minutes: minutes));
    await _mission.saveMission(updated);
    return updated;
  }
}

// ─── Unlock Messenger Slot ────────────────────────────────────────────────────
class UnlockMessengerSlotUseCase {
  final MessengerRepository _messenger;
  UnlockMessengerSlotUseCase(this._messenger);

  Future<Messenger> execute({
    required Messenger payer,
    required String newName,
    required MessengerGender gender,
  }) async {
    final allMessengers = await _messenger.getAllMessengers();
    final nextSlot = allMessengers.length; // 0-indexed, siguiente disponible

    final requiredTutorials = messengerSlotRequiredTutorials[nextSlot] ?? 999;
    if (!payer.tutorialComplete || payer.tutorialMissionIndex < requiredTutorials) {
      throw Exception(ds('ui.error.slot_needs_trials'));
    }

    return _messenger.unlockSlot(
      payer: payer,
      newName: newName,
      gender: gender,
      slotIndex: nextSlot,
    );
  }
}

// ─── Complete Mission ─────────────────────────────────────────────────────────
// Única fuente de verdad para cerrar una misión: calcula calificación, recompensa,
// y deja al mensajero herido si llegó con la salud en 0.
/// Todo lo que dejó una entrega. Los deltas se exponen para que la UI pueda
/// mostrarlos: sin esto, el jugador nunca se entera de qué cambió.
class MissionCompletion {
  final MissionResult result;
  /// Denarios pagados por la entrega (ya con perks de Contactos/Velocidad).
  final int denariosDelta;
  /// Fatiga que se descuenta al llegar (siempre negativa o cero).
  final int fatigueDelta;
  /// XP acumulado durante el viaje, por habilidad.
  final Map<SkillType, int> xpGained;
  /// Reputación que movió el cierre del capítulo de historia.
  final Map<Faction, int> repDelta;
  /// Entrada de diario del capítulo, si la misión era de un arco.
  final String? journalEntry;
  /// Flags de historia que quedaron activados al entregar.
  final List<String> flagsSet;
  /// Título ganado si el capítulo cerró un arco.
  final String? endingTitle;
  /// Final alcanzado (`end_varus`…), para su ilustración.
  final String? endingId;
  /// El final es la primera vez que el jugador lo ve.
  final bool endingIsNew;
  /// El capítulo era de un arco que se volvía a recorrer.
  final bool isReplay;
  /// El mensajero terminó herido (salud en 0).
  final bool injured;
  /// Posta amiga que alivió la fatiga al llegar ([RestStop]).
  final String? restStop;
  /// El paquete se perdió en el camino: misión fallida, sin paga.
  final bool packageLost;
  /// Lo que dijo quien encargó el capítulo al ver cómo llegó el mensaje.
  final String? deliveryReaction;
  /// Línea final del arco según si fuiste de fiar en sus capítulos.
  final String? arcEpilogue;

  const MissionCompletion({
    required this.result,
    required this.denariosDelta,
    required this.fatigueDelta,
    required this.xpGained,
    required this.repDelta,
    required this.flagsSet,
    this.journalEntry,
    this.endingTitle,
    this.endingId,
    this.endingIsNew = false,
    this.isReplay = false,
    this.injured = false,
    this.restStop,
    this.packageLost = false,
    this.deliveryReaction,
    this.arcEpilogue,
  });
}

/// Puntaje de tiempo (0-100) según los minutos que las decisiones le
/// costaron al viaje. Cuánto tarda el jugador en tocar ENTREGAR no cuenta:
/// el juego es casual y nadie debería tener que mirar el reloj.
/// Sin retraso → 100 · 25% de retraso → 50 · piso 20.
/// Minutos que ya perdió la misión por eventos resueltos.
int _eventDelayMinutes(Mission mission) => mission.events
    .where((e) => e.status == EventStatus.resolved)
    .fold<int>(0, (sum, e) => sum + (e.outcome?.timeDeltaMinutes ?? 0));

/// Duración de la ruta sin contar lo que demoraron los eventos.
int plannedRouteMinutes(Mission mission) =>
    mission.deadlineAt.difference(mission.startedAt).inMinutes -
    _eventDelayMinutes(mission);

/// Cuánto vale un parcial en "Decisiones": medio éxito. Contarlo como un
/// fallo hundía la nota del principiante (casi la mitad de sus eventos son
/// parciales) aunque el viaje saliera razonable.
const double kPartialDecisionWeight = 0.5;

/// Puntaje de "Decisiones" (0-100) de los eventos resueltos. Sin eventos, 70.
double decisionScoreFor(Iterable<MissionEvent> resolved) {
  if (resolved.isEmpty) return 70;
  var points = 0.0;
  for (final e in resolved) {
    points += switch (e.outcome?.type) {
      OutcomeType.success => 1.0,
      OutcomeType.partial => kPartialDecisionWeight,
      _ => 0.0,
    };
  }
  return points / resolved.length * 100;
}

double timeScoreFor(Mission mission) {
  final delay = _eventDelayMinutes(mission);
  if (delay <= 0) return 100;
  final base = plannedRouteMinutes(mission);
  if (base <= 0) return 20;
  return (100 - delay / base * 200).clamp(20.0, 100.0);
}

class CompleteMissionUseCase {
  final MissionRepository _mission;
  final MessengerRepository _messenger;
  final WorldRepository _world;
  final GameContentCatalog _content;
  CompleteMissionUseCase(
      this._mission, this._messenger, this._world, this._content);

  /// Cierra la misión y devuelve todo lo que cambió, no solo la nota:
  /// es lo que la pantalla de resultado necesita para contarle al jugador
  /// en qué ayudó (o no) lo que hizo.
  Future<MissionCompletion?> execute(String messengerId) async {
    final allMissions = await _mission.getAllActiveMissions();
    final mission = allMissions.where((m) => m.messengerId == messengerId).firstOrNull;
    if (mission == null) return null;
    // La pantalla puede mostrar "Entregar" con un estado viejo: el dominio
    // no entrega antes de la llegada.
    if (!mission.readyToDeliverAt(GameClock.now())) return null;

    final messengers = await _messenger.getAllMessengers();
    final messenger = messengers.where((m) => m.id == messengerId).firstOrNull;

    final timeScore = timeScoreFor(mission);
    final packageScore = switch (mission.packageState) {
      PackageState.intact      => 100.0,
      PackageState.wetMinor    => 75.0,
      PackageState.damaged     => 50.0,
      PackageState.compromised => 25.0,
      PackageState.lost        => 0.0,
    };
    final resolved = mission.events.where((e) => e.status == EventStatus.resolved);
    final decisionScore = decisionScoreFor(resolved);
    final total = timeScore * 0.30 + packageScore * 0.35 + decisionScore * 0.35;
    // Paquete perdido: la misión fracasó. No hay nota que salvar ni paga.
    final packageLost = mission.packageState == PackageState.lost;
    final grade = packageLost
        ? 'F'
        : switch (total) {
            >= 90 => 'S', >= 75 => 'A', >= 60 => 'B', >= 40 => 'C', _ => 'F',
          };
    // Paga = tabla por nota × factor de la ruta (fijado al aceptar).
    final baseReward = packageLost
        ? 0
        : (gradeBaseReward(grade) * mission.payFactor).round();
    // Perks: Contactos 6-10 (+5% a +20%) y Velocidad 10 (+25 en nota S).
    var denarioReward = baseReward;
    if (messenger != null && !packageLost) {
      denarioReward =
          (baseReward * SkillPerks.payMultiplier(messenger)).round();
      if (grade == 'S') denarioReward += SkillPerks.gradeSBonus(messenger);
    }

    final result = MissionResult(
      grade: grade, timeScore: timeScore,
      packageScore: packageScore, decisionScore: decisionScore,
      arrivedAt: GameClock.now(),
      denarios: denarioReward,
    );
    await _mission.completeMission(mission.id, result);

    // XP acumulado en el viaje: sale de los eventos ya resueltos.
    final xpGained = <SkillType, int>{};
    for (final e in resolved) {
      final skill = e.outcome?.usedSkill;
      final xp = e.outcome?.xpGained ?? 0;
      if (skill != null && xp > 0) {
        xpGained[skill] = (xpGained[skill] ?? 0) + xp;
      }
    }

    // ── Historia: avanzar el arco y aplicar el peso del capítulo.
    var repDelta = <Faction, int>{};
    var flagsSet = <String>[];
    String? journalEntry;
    String? endingTitle;
    String? endingId;
    var endingIsNew = false;
    var isReplay = false;
    String? deliveryReaction;
    String? arcEpilogue;
    final replayWorld = await _world.getState();
    if (mission.arcId != null && replayWorld.isReplaying(mission.arcId)) {
      // Recorrido de un arco ya terminado: no toca reputación ni diario, y
      // de lo que decidió el capítulo solo quedan los flags del recorrido.
      isReplay = true;
      final config = _content.storyMissionById(mission.routeId);
      final r = replayWorld.replay!;
      if (config != null) {
        endingTitle = config.endingTitle;
        endingId = config.endingId;
        var world = replayWorld;
        if (config.isFinal) {
          final key = '${config.arcId}:${config.endingId}';
          endingIsNew = !world.completedArcs.contains(key);
          // Un final nuevo abre su premio en la partida (ver story_rewards).
          world = world
              .addFlags(endingIsNew
                  ? config.setFlagsOnComplete
                      ?.where((f) => f.startsWith('ending_'))
                  : null)
              .copyWith(
                completedArcs: {...world.completedArcs, key},
                clearReplay: true,
              );
          flagsSet = [
            if (endingIsNew)
              ...?config.setFlagsOnComplete
                  ?.where((f) => f.startsWith('ending_')),
          ];
        } else {
          world = world.copyWith(
            replay: r.copyWith(
              stage: config.stage + 1,
              flags: {...r.flags, ...?config.setFlagsOnComplete},
            ),
          );
        }
        await _world.saveState(world);
      }
    } else if (mission.arcId != null) {
      final config = _content.storyMissionById(mission.routeId);
      if (config != null) {
        // Cómo llegó el mensaje pesa en la historia: queda una marca del
        // capítulo, el Gremio lo anota y quien lo encargó reacciona.
        final perf = deliveryPerformance(grade, packageLost: packageLost);
        final arc =
            _content.arcs.where((a) => a.id == config.arcId).firstOrNull;
        final chapterRep = <Faction, int>{
          for (final e in (config.repDeltaOnComplete ?? const {}).entries)
            // Con el mensaje perdido, nadie agradece nada: solo quedan las
            // pérdidas del capítulo.
            if (!packageLost || e.value < 0) e.key: e.value,
        };
        final perfRep = deliveryRepDelta(perf);
        if (perfRep != 0) {
          chapterRep[Faction.guild] = (chapterRep[Faction.guild] ?? 0) + perfRep;
        }
        chapterRep.removeWhere((_, v) => v == 0);
        final perfFlag = deliveryFlag(config.arcId, config.stage, perf);
        repDelta = chapterRep;
        flagsSet = [
          ...?config.setFlagsOnComplete,
          if (perfFlag != null) perfFlag,
        ];
        journalEntry = config.journalEntry;
        endingTitle = config.endingTitle;
        endingId = config.endingId;
        deliveryReaction = arc?.reactionFor(perf, config.stage);
        var world = await _world.getState();
        world = world
            .applyRepDeltas(chapterRep)
            .addFlags(flagsSet)
            .addJournal(config.journalEntry);
        if (deliveryReaction != null) world = world.addJournal(deliveryReaction);
        if (config.isFinal && arc != null) {
          // Al cerrar el arco, el epílogo recuerda si fuiste de fiar.
          arcEpilogue =
              arc.epilogueFor(arcReliability(world.flags, config.arcId));
          if (arcEpilogue != null) world = world.addJournal(arcEpilogue);
        }
        if (config.isFinal) {
          endingIsNew = true;
          world = world.copyWith(
            completedArcs: {
              ...world.completedArcs,
              '${config.arcId}:${config.endingId}',
            },
          );
        } else {
          world = world.copyWith(arcProgress: {
            ...world.arcProgress,
            config.arcId: config.stage + 1,
          });
        }
        await _world.saveState(world);
      }
    } else if (!mission.isTutorial) {
      // Ruta real: quien la encarga te tiene más en cuenta si llegó bien.
      final patron = _content.routeById(mission.routeId)?.patron;
      if (patron != null && packageLost) {
        // Perder el encargo cuesta reputación siempre, sin tope diario.
        final world = await _world.getState();
        await _world.saveState(
            world.applyRepDeltas({patron: kLostPackageRepPenalty}));
        repDelta = {patron: kLostPackageRepPenalty};
      } else if (patron != null) {
        final world = await _world.getState();
        final gain =
            world.applyPatronDelivery(patron, grade, dateKey(GameClock.now()));
        if (gain.gained > 0) {
          await _world.saveState(gain.world);
          repDelta = {patron: gain.gained};
        }
      }
    }

    // Posta amiga en el camino (premio de un final): se llega más entero.
    RestStop? restStop;
    if (mission.arcId == null && !mission.isTutorial) {
      final world = await _world.getState();
      restStop = _content.restStops
          .where((r) =>
              r.routeIds.contains(mission.routeId) && world.hasFlag(r.flag))
          .firstOrNull;
    }

    var fatigueDelta = 0;
    var injured = false;
    if (messenger != null) {
      final completedIds = [...messenger.completedMissionIds, mission.id];
      int nextTutIdx = messenger.tutorialMissionIndex;
      bool tutComplete = messenger.tutorialComplete;
      if (mission.isTutorial) {
        nextTutIdx = messenger.tutorialMissionIndex + 1;
        if (nextTutIdx >= _content.tutorialMissions.length) {
          tutComplete = true;
        }
      }
      // Si llegó con la salud en 0, queda herido y no podrá salir hasta curarse.
      injured = messenger.health <= 0;
      final newStatus =
          injured ? MessengerStatus.injured : MessengerStatus.idle;
      final newFatigue =
          (messenger.fatigue - 10 - (restStop?.fatigueRelief ?? 0)).clamp(0, 100);
      fatigueDelta = newFatigue - messenger.fatigue;
      await _messenger.saveMessenger(messenger.copyWith(
        status: newStatus,
        fatigue: newFatigue,
        restingSince: GameClock.now(),
        completedMissionIds: completedIds,
        tutorialMissionIndex: nextTutIdx,
        tutorialComplete: tutComplete,
      ));
      // La paga va a la billetera común, que es la del principal.
      final primary = (await _messenger.getAllMessengers()).first;
      await _messenger.saveMessenger(
          primary.copyWith(denarios: primary.denarios + denarioReward));
    }
    return MissionCompletion(
      result: result,
      denariosDelta: denarioReward,
      fatigueDelta: fatigueDelta,
      xpGained: xpGained,
      repDelta: repDelta,
      flagsSet: flagsSet,
      journalEntry: journalEntry,
      endingTitle: endingTitle,
      endingId: endingId,
      endingIsNew: endingIsNew,
      isReplay: isReplay,
      injured: injured,
      restStop: restStop?.name,
      packageLost: packageLost,
      deliveryReaction: deliveryReaction,
      arcEpilogue: arcEpilogue,
    );
  }
}

// ─── Resolve Event ────────────────────────────────────────────────────────────

/// Un sumando de la tirada de un evento. La lista completa explica el
/// resultado sin revelar la fórmula: "Sigilo Nv.3 +45 · Riesgo alto −24".
class ScoreFactor {
  final String label;
  final int value;
  const ScoreFactor({required this.label, required this.value});
}

/// Resultado de resolver un evento, con todo lo que la UI necesita para
/// explicarle al jugador qué pasó y por qué.
class EventResolution {
  final EventOutcome outcome;
  final bool missionComplete;
  final MissionResult? result;
  final List<SkillType> leveledUpSkills;
  final Map<Faction, int>? repDelta;
  /// Puntaje final de la tirada y su desglose (ver [ScoreFactor]).
  final int score;
  final int effectiveRisk;
  final List<ScoreFactor> scoreFactors;
  /// Flags de historia que activó la decisión.
  final List<String> flagsSet;
  /// Nota que quedó en el diario, si la opción dejaba una.
  final String? journalNote;
  /// El paquete empeoró en este evento (su estado nuevo está en
  /// `outcome.packageState`; `lost` es misión fallida).
  final bool packageWorsened;

  const EventResolution({
    required this.outcome,
    required this.missionComplete,
    required this.leveledUpSkills,
    required this.score,
    required this.effectiveRisk,
    required this.scoreFactors,
    required this.flagsSet,
    this.result,
    this.repDelta,
    this.journalNote,
    this.packageWorsened = false,
  });
}

class ResolveEventUseCase {
  final MissionRepository _mission;
  final MessengerRepository _messenger;
  final WorldRepository _world;
  final _rng = Random();
  late final _roller = OutcomeRoller(_rng);
  final GameContentCatalog _content;
  ResolveEventUseCase(
      this._mission, this._messenger, this._world, this._content);

  Future<EventResolution> execute({
    required Mission mission,
    required MissionEvent event,
    required EventOption option,
  }) async {
    // La pantalla pudo quedar vieja (p. ej. el evento se auto-resolvió
    // mientras tanto): manda lo guardado.
    // Si la misión ya no está activa (entregada, cancelada), tampoco el
    // evento: seguir con la copia vieja la resucitaría.
    final stored = await _mission.getActiveMissionFor(mission.messengerId);
    if (stored == null || stored.id != mission.id) {
      throw Exception(ds('ui.error.event_gone'));
    }
    final current = stored.events.where((e) => e.id == event.id).firstOrNull;
    if (current == null || !current.isUnresolved) {
      throw Exception(ds('ui.error.event_gone'));
    }
    mission = stored;
    event = current;
    // El viaje estuvo detenido mientras el evento esperaba respuesta, como
    // mucho hasta que vence su ventana (lo mismo que cuenta el instinto).
    final now = GameClock.now();
    mission = mission.frozenBy(
        event, now.isBefore(event.deadlineAt) ? now : event.deadlineAt);

    final messengers = await _messenger.getAllMessengers();
    final messenger = messengers
        .where((m) => m.id == mission.messengerId)
        .firstOrNull;

    // La UI ya oculta/bloquea estas opciones; el dominio no confía en ella.
    final world = (await _world.getState()).viewFor(mission.arcId);
    if (!optionVisible(option, world) ||
        !meetsOptionRequirements(option, messenger, world: world)) {
      throw Exception(ds('ui.error.option_locked'));
    }

    final roll = _roller.roll(option, messenger, mission.isTutorial,
        routeMinutes: plannedRouteMinutes(mission));
    final raw = roll.outcome;
    // XP: a la habilidad que pide la opción; sin habilidad, una parte menor
    // a la más baja ("se aprende en el camino").
    final optionSkill = option.requiredSkills.keys.firstOrNull;
    final usedSkill = optionSkill ??
        (messenger == null ? null : freeOptionXpSkill(messenger));
    final xpPerEvent = optionSkill != null ? kXpPerEvent : kFreeOptionXp;
    // El paquete solo empeora: un éxito posterior no repara el daño previo.
    final worstPackage = packageAfterEvent(
      mission.packageState,
      hit: raw.packageState != PackageState.intact,
      healthAfter: messenger == null
          ? 100
          : (messenger.health + raw.healthDelta).clamp(0, 100),
      isTutorial: mission.isTutorial,
    );

    final outcome = EventOutcome(
      type: raw.type,
      narrative: raw.narrative,
      healthDelta: raw.healthDelta,
      timeDeltaMinutes: raw.timeDeltaMinutes,
      // Cómo quedó el paquete tras el evento (no el golpe en sí).
      packageState: worstPackage,
      chosenOptionText: option.text,
      usedSkill: usedSkill,
      xpGained: usedSkill == null ? 0 : xpPerEvent,
    );

    // ── Efectos narrativos: la decisión deja huella (con cualquier resultado)
    if (option.repDelta != null ||
        option.setFlags != null ||
        option.journalNote != null) {
      final world = await _world.getState();
      await _world.saveState(world.applyChoiceEffectsFor(
        mission.arcId,
        repDelta: option.repDelta,
        setFlags: option.setFlags,
        journalNote: option.journalNote,
      ));
    }

    var updatedEvents = mission.events.map((e) {
      if (e.id == event.id) return e.copyWith(status: EventStatus.resolved, outcome: outcome);
      return e;
    }).toList();

    // ── Evento encadenado: la decisión tiene secuela en esta misma misión.
    if (option.followUpEventId != null) {
      final followUp = _buildFollowUp(option.followUpEventId!, mission);
      if (followUp != null) updatedEvents = [...updatedEvents, followUp];
    }

    // El siguiente evento queda `pending`: aparece recién en su `triggersAt`.

    final newProgress = eventProgressPct(updatedEvents);

    final updatedMission = mission
        .copyWith(
          progressPct: newProgress,
          packageState: worstPackage,
          events: updatedEvents,
        )
        .delayedBy(outcome.timeDeltaMinutes);
    await _mission.saveMission(updatedMission);

    final leveledUpSkills = <SkillType>[];
    if (messenger != null) {
      final newHealth = (messenger.health + outcome.healthDelta).clamp(0, 100);
      final newFatigue = (messenger.fatigue +
              SkillPerks.fatiguePerEvent(messenger))
          .clamp(0, 100);
      var updated = messenger.copyWith(health: newHealth, fatigue: newFatigue);
      // XP a la skill que se usó (o a la más baja si la opción no pide).
      if (usedSkill != null) {
        final r = updated.addSkillXp(usedSkill, xpPerEvent);
        updated = r.messenger;
        leveledUpSkills.addAll(r.leveledUp);
      }
      await _messenger.saveMessenger(updated);
    }

    // Nunca auto-completar al resolver eventos.
    // La misión se completa solo cuando el jugador aprieta "Entregar mensaje".
    return EventResolution(
      outcome: outcome,
      missionComplete: false,
      result: null,
      leveledUpSkills: leveledUpSkills,
      repDelta: option.repDelta,
      score: roll.score,
      effectiveRisk: roll.effectiveRisk,
      scoreFactors: roll.factors,
      flagsSet: option.setFlags ?? const <String>[],
      journalNote: option.journalNote,
      packageWorsened: worstPackage != mission.packageState,
    );
  }

  /// Construye el evento encadenado, programado entre el momento actual y el
  /// final de la misión. Si no queda tiempo suficiente, no se encadena.
  MissionEvent? _buildFollowUp(String eventId, Mission mission) {
    final cfg = _content.eventById(eventId);
    if (cfg == null) return null;

    final now = GameClock.now();
    final remaining = mission.deadlineAt.difference(now);
    if (remaining.inMinutes < 10) return null;

    // A mitad del tiempo restante, con un mínimo de 5 minutos.
    final delayMin = (remaining.inMinutes ~/ 2).clamp(5, 24 * 60);
    final triggerAt = now.add(Duration(minutes: delayMin));
    return MissionEvent(
      id: 'followup_${DateTime.now().millisecondsSinceEpoch}',
      configId: cfg.id,
      category: cfg.category,
      npcId: cfg.npcId,
      title: cfg.title,
      description: cfg.description,
      triggersAt: triggerAt,
      deadlineAt: triggerAt.add(const Duration(minutes: kDecisionWindowMinutes)),
      status: EventStatus.pending,
      options: cfg.options.map((o) => o.toEventOption()).toList(),
    );
  }
}

// ─── Tirada de un evento ─────────────────────────────────────────────────────
/// Cómo queda el paquete después de un evento. Cada golpe lo empeora un
/// escalón (mojado → dañado → comprometido → perdido) y un éxito posterior no
/// lo repara. Si el mensajero cae en el camino (salud en 0), el mensaje se
/// pierde con él. En el tutorial nada se pierde.
PackageState packageAfterEvent(
  PackageState current, {
  required bool hit,
  required int healthAfter,
  required bool isTutorial,
}) {
  if (isTutorial) return current;
  if (healthAfter <= 0) return PackageState.lost;
  if (!hit || current == PackageState.lost) return current;
  return PackageState.values[current.index + 1];
}

// La comparten la resolución del jugador y el instinto (auto-resolución): un
// evento ignorado tira los mismos dados que uno contestado.
class OutcomeRoller {
  final Random _rng;
  OutcomeRoller(this._rng);

  ({EventOutcome outcome, int score, int effectiveRisk, List<ScoreFactor> factors})
      roll(EventOption option, Messenger? messenger, bool isTutorial,
          {int? routeMinutes}) {
    // Habilidad principal de la opción: define perks y XP.
    final usedSkill = option.requiredSkills.keys.firstOrNull;
    // Cada sumando queda registrado: el jugador tiene derecho a saber
    // por qué le fue bien o mal (se muestra en la pantalla de resultado).
    final factors = <ScoreFactor>[
      ScoreFactor(label: ds('ui.factor.craft'), value: 40),
    ];

    int score = 40;
    if (option.requiredSkills.isEmpty) {
      score += kNoSkillBonus;
      factors.add(ScoreFactor(
          label: ds('ui.factor.common_sense'), value: kNoSkillBonus));
    }
    for (final entry in option.requiredSkills.entries) {
      final level = messenger?.skillLevel(entry.key) ?? 1;
      final add = skillScore(level, entry.value);
      score += add;
      factors.add(ScoreFactor(
          label: ds('ui.factor.skill',
              {'skill': entry.key.label, 'level': level}),
          value: add));
    }
    // Perks de Sigilo/Combate: bonus plano y reducción de riesgo.
    if (messenger != null) {
      final perkBonus = SkillPerks.scoreBonus(usedSkill, messenger);
      score += perkBonus;
      if (perkBonus != 0) {
        factors.add(ScoreFactor(
            label: usedSkill == null
                ? ds('ui.factor.perks_generic')
                : ds('ui.factor.perks', {'skill': usedSkill.label}),
            value: perkBonus));
      }
    }
    final effectiveRisk = messenger == null
        ? option.riskLevel
        : (option.riskLevel - SkillPerks.riskReduction(usedSkill, messenger))
            .clamp(0, 5);
    score -= riskPenalty(effectiveRisk);
    factors.add(ScoreFactor(
        label: ds('ui.factor.risk', {'level': _riskLabel(effectiveRisk)}),
        value: -riskPenalty(effectiveRisk)));
    // La fatiga alta deteriora el desempeño (Supervivencia 9/10 la atenúa).
    final fatiguePenalty = fatiguePenaltyFor(messenger);
    if (fatiguePenalty != 0) {
      score -= fatiguePenalty;
      factors.add(ScoreFactor(
          label: ds('ui.factor.fatigue', {'value': messenger!.fatigue}),
          value: -fatiguePenalty));
    }
    // Las heridas también pesan: con poca salud se resuelve peor.
    final healthPenalty = healthPenaltyFor(messenger);
    if (healthPenalty != 0) {
      score -= healthPenalty;
      factors.add(ScoreFactor(
          label: ds('ui.factor.health', {'value': messenger!.health}),
          value: -healthPenalty));
    }
    final luck = _rng.nextInt(kLuckMax - kLuckMin + 1) + kLuckMin;
    score += luck;
    factors.add(ScoreFactor(label: ds('ui.factor.road'), value: luck));

    var type = score >= 55 ? OutcomeType.success
        : score >= 30 ? OutcomeType.partial
        : OutcomeType.fail;

    // Opción segura: el camino puede salir regular, nunca mal.
    if (type == OutcomeType.fail && optionCannotFail(option.riskLevel)) {
      factors.add(ScoreFactor(label: ds('ui.factor.safe'), value: 30 - score));
      score = 30;
      type = OutcomeType.partial;
    }

    // Tiradas críticas (ver forecast.dart). El ajuste entra al desglose para
    // que la suma de factores siga cerrando con el score.
    final crit = _rng.nextInt(100);
    if (type != OutcomeType.fail && crit < mishapPercent(option.riskLevel)) {
      factors.add(ScoreFactor(label: ds('ui.factor.mishap'), value: 29 - score));
      score = 29;
      type = OutcomeType.fail;
    } else if (type != OutcomeType.success &&
        crit >= 100 - kLuckyBreakPercent) {
      factors.add(ScoreFactor(label: ds('ui.factor.lucky'), value: 55 - score));
      score = 55;
      type = OutcomeType.success;
    }

    final narrative = switch (type) {
      OutcomeType.success => option.outcomeSuccess ?? _genericSuccess(),
      OutcomeType.partial => option.outcomePartial ?? _genericPartial(),
      OutcomeType.fail    => option.outcomeFail    ?? _genericFail(),
    };

    // Perks defensivos: Combate 8 protege el paquete al fallar,
    // Combate 10 reduce el costo de salud, Supervivencia 7 amortigua parciales.
    final partialHealth = messenger == null
        ? -5
        : SkillPerks.partialHealthDelta(messenger);
    final failHealth = messenger == null
        ? (isTutorial ? -10 : -20)
        : SkillPerks.failHealthDelta(usedSkill, messenger, isTutorial);
    final failPackage = isTutorial ||
            (messenger != null &&
                SkillPerks.combatProtectsPackage(usedSkill, messenger))
        ? PackageState.intact
        : PackageState.wetMinor;

    // El costo de tiempo escala con la ruta: un rodeo de 6 h no puede
    // hundir la nota de un trayecto de 45 min. Tope: un cuarto de la ruta
    // (el fallo cuesta el doble, así que como mucho la mitad).
    final timeCost = routeMinutes == null || routeMinutes <= 0
        ? option.timeCostMinutes
        : option.timeCostMinutes.clamp(0, (routeMinutes ~/ 4).clamp(1, 1 << 30));

    final outcome = switch (type) {
      OutcomeType.success => EventOutcome(
        type: type, narrative: narrative,
        healthDelta: 0, timeDeltaMinutes: 0, packageState: PackageState.intact,
      ),
      OutcomeType.partial => EventOutcome(
        type: type, narrative: narrative,
        healthDelta: partialHealth, timeDeltaMinutes: timeCost,
        packageState: PackageState.intact,
      ),
      OutcomeType.fail => EventOutcome(
        type: type, narrative: narrative,
        healthDelta: failHealth,
        timeDeltaMinutes: timeCost * 2,
        packageState: failPackage,
      ),
    };
    return (
      outcome: outcome,
      score: score,
      effectiveRisk: effectiveRisk,
      factors: factors,
    );
  }

  String _riskLabel(int risk) => switch (risk) {
        0 || 1 => ds('ui.risk.minimal'),
        2 => ds('ui.risk.low'),
        3 => ds('ui.risk.medium'),
        4 => ds('ui.risk.high'),
        _ => ds('ui.risk.extreme'),
      };

  String _genericSuccess() => ds('ui.outcome.success.${_rng.nextInt(3)}');

  String _genericPartial() => ds('ui.outcome.partial.${_rng.nextInt(3)}');

  String _genericFail() => ds('ui.outcome.fail.${_rng.nextInt(3)}');
}

// ─── Ascend Skill (Caminos del Mensajero) ─────────────────────────────────────
// Sube una skill a nivel élite (6-10) gastando Sellos del Gremio.
// Los Sellos son de la cuenta: viven en el mensajero principal, que paga
// aunque el ascendido sea otro mensajero.
class AscendSkillUseCase {
  final MessengerRepository _messenger;
  AscendSkillUseCase(this._messenger);

  Future<Messenger> execute({
    required String messengerId,
    required SkillType skill,
  }) async {
    final messengers = await _messenger.getAllMessengers();
    final target = messengers.where((m) => m.id == messengerId).firstOrNull;
    if (target == null) throw Exception(ds('ui.error.messenger_gone'));
    final payer = messengers.first;

    final current = target.skillLevel(skill);
    if (current < kMaxSkillLevel) {
      throw Exception(
          ds('ui.error.ascend_needs_xp', {'level': kMaxSkillLevel}));
    }
    if (current >= kMaxSkillLevelElite) {
      throw Exception(ds('ui.error.ascend_maxed', {'skill': skill.label}));
    }
    final cost = sealCostForLevel[current + 1] ?? 999;
    if (payer.seals < cost) {
      throw Exception(
          ds('ui.error.no_seals', {'cost': cost, 'have': payer.seals}));
    }

    if (payer.id == target.id) {
      final updated =
          target.ascendSkill(skill).copyWith(seals: payer.seals - cost);
      await _messenger.saveMessenger(updated);
      return updated;
    }
    await _messenger.saveMessenger(payer.copyWith(seals: payer.seals - cost));
    final updated = target.ascendSkill(skill);
    await _messenger.saveMessenger(updated);
    return updated;
  }
}

// ─── Guild: estado, paga diaria y contratos ───────────────────────────────────
class GetGuildStateUseCase {
  final GuildRepository _guild;
  GetGuildStateUseCase(this._guild);
  Future<GuildState> execute() => _guild.getState();
}

// Cobrar la paga diaria del gremio (login con racha de 7 días, cíclica).
class ClaimDailyPayUseCase {
  final GuildRepository _guild;
  final MessengerRepository _messenger;
  ClaimDailyPayUseCase(this._guild, this._messenger);

  Future<({DailyPayReward reward, int day})> execute() async {
    final state = await _guild.getState();
    if (!state.canClaimDailyPay) {
      throw Exception(ds('ui.error.pay_claimed'));
    }
    final day = state.nextPayDay;
    final reward = dailyPaySchedule[day - 1];

    final primary = await _messenger.getMessenger();
    if (primary != null) {
      await _messenger.saveMessenger(primary.copyWith(
        denarios: primary.denarios + reward.denarios,
        aureos: primary.aureos + reward.aureos,
        seals: primary.seals + reward.seals,
      ));
    }
    await _guild.saveState(state.copyWith(
      streakDay: day,
      lastPayDate: dateKey(GameClock.now()),
    ));
    return (reward: reward, day: day);
  }
}

// Registrar progreso de contratos (se llama al entregar o resolver eventos).
class RecordContractProgressUseCase {
  final GuildRepository _guild;
  RecordContractProgressUseCase(this._guild);

  Future<GuildState> recordDelivery(String grade) => _record((t) =>
      t.goal == ContractGoal.deliver ||
      (t.goal == ContractGoal.gradeA && (grade == 'A' || grade == 'S')));

  Future<GuildState> recordEvent({
    required OutcomeType outcome,
    SkillType? usedSkill,
  }) =>
      _record((t) =>
          t.goal == ContractGoal.resolveEvents ||
          (t.goal == ContractGoal.eventSuccesses &&
              outcome == OutcomeType.success) ||
          (t.goal == ContractGoal.useSkill && t.skill == usedSkill));

  Future<GuildState> _record(bool Function(ContractTemplate) matches) async {
    final state = await _guild.getState();
    final updated = state.contracts.map((c) {
      if (c.claimed || c.completed || !matches(c.template)) return c;
      return c.copyWith(progress: c.progress + 1);
    }).toList();
    final newState = state.copyWith(contracts: updated);
    await _guild.saveState(newState);
    return newState;
  }
}

// Cobrar la recompensa de un contrato completado.
class ClaimContractUseCase {
  final GuildRepository _guild;
  final MessengerRepository _messenger;
  ClaimContractUseCase(this._guild, this._messenger);

  Future<({GuildState state, ContractReward reward})> execute(
      String templateId) async {
    final state = await _guild.getState();
    final idx = state.contracts.indexWhere((c) => c.templateId == templateId);
    if (idx < 0) throw Exception(ds('ui.error.contract_missing'));
    final contract = state.contracts[idx];
    if (!contract.completed) throw Exception(ds('ui.error.contract_incomplete'));
    if (contract.claimed) throw Exception(ds('ui.error.contract_claimed'));

    final reward = contract.template.reward;
    final primary = await _messenger.getMessenger();
    if (primary != null) {
      await _messenger.saveMessenger(primary.copyWith(
        denarios: primary.denarios + reward.denarios,
        seals: primary.seals + reward.seals,
      ));
    }

    final updated = [...state.contracts];
    updated[idx] = contract.copyWith(claimed: true);
    final newState = state.copyWith(contracts: updated);
    await _guild.saveState(newState);
    return (state: newState, reward: reward);
  }
}
// ─── Cambiar un contrato (favor del Gremio) ──────────────────────────────────
class RerollContractUseCase {
  final GuildRepository _guild;
  final WorldRepository _world;
  final GameContentCatalog _content;
  RerollContractUseCase(this._guild, this._world, this._content);

  /// ¿Puede cambiar [templateId] ahora? (tiene el favor, no lo usó hoy y el
  /// contrato no está cobrado).
  static bool canReroll(GuildState guild, WorldState world,
          List<FactionUnlock> unlocks, DailyContract contract) =>
      !guild.rerollUsed &&
      !contract.claimed &&
      hasFactionPerk(unlocks, world, FactionPerk.contractReroll) &&
      rerollContractId(
              contract.templateId, guild.contracts.map((c) => c.templateId)) !=
          null;

  Future<GuildState> execute(String templateId) async {
    final state = await _guild.getState();
    final world = await _world.getState();
    final idx = state.contracts.indexWhere((c) => c.templateId == templateId);
    if (idx < 0) throw Exception(ds('ui.error.contract_missing'));
    if (!canReroll(state, world, _content.factionUnlocks, state.contracts[idx])) {
      throw Exception(ds('ui.error.contract_no_reroll'));
    }
    final next = rerollContractId(
        templateId, state.contracts.map((c) => c.templateId))!;
    final updated = [...state.contracts];
    updated[idx] = DailyContract(templateId: next);
    final newState = state.copyWith(contracts: updated, rerollUsed: true);
    await _guild.saveState(newState);
    return newState;
  }
}
