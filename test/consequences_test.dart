// Consecuencias de cómo se hace una entrega: la salud pesa en la tirada, el
// paquete se degrada hasta perderse y la nota deja huella en la historia.

import 'package:flutter_test/flutter_test.dart';
import 'package:the_messenger/data/static_game_content.dart';
import 'package:the_messenger/data/story_content.dart';
import 'package:the_messenger/domain/entities/entities.dart';
import 'package:the_messenger/domain/entities/skill_tree.dart';
import 'package:the_messenger/domain/entities/world.dart';
import 'package:the_messenger/domain/repositories/repositories.dart';
import 'package:the_messenger/domain/usecases/forecast.dart';
import 'package:the_messenger/domain/usecases/usecases.dart';

const _content = StaticGameContent();

Messenger _messenger({int health = 100, int fatigue = 0, int skill = 1}) =>
    Messenger(
      id: 'm1',
      name: 'Test',
      gender: MessengerGender.male,
      health: health,
      fatigue: fatigue,
      status: MessengerStatus.idle,
      skills: {for (final s in SkillType.values) s: skill},
      skillXp: const {},
      completedMissionIds: const [],
      tutorialPhase: 1,
      tutorialMissionIndex: 0,
      tutorialComplete: true,
    );

Mission _mission(String routeId,
    {String? arcId,
    PackageState package = PackageState.intact,
    List<MissionEvent> events = const []}) {
  final now = DateTime.now();
  return Mission(
    id: 'mission_$routeId',
    routeId: routeId,
    messengerId: 'm1',
    origin: 'Roma',
    destination: 'Capua',
    packageDescription: 'p',
    lore: 'l',
    narrativeIntro: null,
    isTutorial: false,
    tutorialIndex: -1,
    startedAt: now.subtract(const Duration(hours: 2)),
    deadlineAt: now,
    progressPct: 1,
    status: MissionStatus.active,
    packageState: package,
    arcId: arcId,
    events: events,
  );
}

Future<MissionCompletion> _complete(Mission mission, _World world,
    {Messenger? messenger}) async {
  final missions = _Missions()..active.add(mission);
  final done = await CompleteMissionUseCase(
          missions, _Messengers(messenger ?? _messenger()), world, _content)
      .execute('m1');
  return done!;
}

void main() {
  group('La salud pesa en la tirada', () {
    test('sano no resta; herido resta 5; malherido resta 12', () {
      expect(healthPenaltyFor(_messenger(health: 100)), 0);
      expect(healthPenaltyFor(_messenger(health: 50)), 0);
      expect(healthPenaltyFor(_messenger(health: 49)), 5);
      expect(healthPenaltyFor(_messenger(health: 25)), 5);
      expect(healthPenaltyFor(_messenger(health: 24)), 12);
    });

    test('el pronóstico lo descuenta igual que la tirada', () {
      const option = EventOption(
        id: 'o',
        text: 't',
        riskLevel: 3,
        timeCostMinutes: 0,
        requiredSkills: {SkillType.stealth: 1},
      );
      final healthy = forecastFor(option, _messenger());
      final hurt = forecastFor(option, _messenger(health: 10));
      expect(healthy.baseScore - hurt.baseScore, 12);
    });

    test('el maxeado malherido todavía puede salir bien (no hay muro)', () {
      const option = EventOption(
        id: 'o',
        text: 't',
        riskLevel: 5,
        timeCostMinutes: 0,
        requiredSkills: {SkillType.combat: 2},
      );
      final f = forecastFor(option, _messenger(health: 10, skill: 10));
      expect(f.band, isNot(ForecastBand.reckless));
    });
  });

  group('El paquete se degrada', () {
    test('cada golpe baja un escalón hasta perderse', () {
      var p = PackageState.intact;
      for (final expected in [
        PackageState.wetMinor,
        PackageState.damaged,
        PackageState.compromised,
        PackageState.lost,
        PackageState.lost,
      ]) {
        p = packageAfterEvent(p,
            hit: true, healthAfter: 80, isTutorial: false);
        expect(p, expected);
      }
    });

    test('un éxito no lo repara', () {
      expect(
          packageAfterEvent(PackageState.damaged,
              hit: false, healthAfter: 80, isTutorial: false),
          PackageState.damaged);
    });

    test('si el mensajero cae, el mensaje se pierde', () {
      expect(
          packageAfterEvent(PackageState.intact,
              hit: false, healthAfter: 0, isTutorial: false),
          PackageState.lost);
    });

    test('en el tutorial nada se pierde', () {
      expect(
          packageAfterEvent(PackageState.intact,
              hit: true, healthAfter: 0, isTutorial: true),
          PackageState.intact);
    });
  });

  group('Paquete perdido = misión fallida', () {
    test('ruta: nota F, sin paga y el patrón te lo cobra', () async {
      final world = _World(WorldState.initial());
      final route = _content.routeById('real_01')!;
      final before = world.state.repOf(route.patron!);
      final done = await _complete(
          _mission('real_01', package: PackageState.lost), world);
      expect(done.packageLost, isTrue);
      expect(done.result.grade, 'F');
      expect(done.denariosDelta, 0);
      expect(done.repDelta, {route.patron!: kLostPackageRepPenalty});
      expect(world.state.repOf(route.patron!), before + kLostPackageRepPenalty);
    });

    test('ruta: entregar bien sigue pagando', () async {
      final done =
          await _complete(_mission('real_01'), _World(WorldState.initial()));
      expect(done.packageLost, isFalse);
      expect(done.denariosDelta, greaterThan(0));
    });
  });

  group('La nota deja huella en la historia', () {
    test('entrega impecable: marca, +1 Gremio y reacción', () async {
      final world = _World(WorldState.initial());
      final guild = world.state.repOf(Faction.guild);
      final chapter = allStoryChapters.firstWhere((c) => c.id == 'claudius_1');
      final done = await _complete(
          _mission('claudius_1', arcId: kArcClaudius), world);
      expect(done.result.grade, anyOf('S', 'A'));
      expect(done.flagsSet, contains('perf_${kArcClaudius}_0_good'));
      expect(world.state.hasFlag('perf_${kArcClaudius}_0_good'), isTrue);
      expect(done.deliveryReaction, isNotNull);
      final chapterGuild = chapter.repDeltaOnComplete?[Faction.guild] ?? 0;
      expect(world.state.repOf(Faction.guild), guild + chapterGuild + 1);
    });

    test('mensaje perdido: sin agradecimientos, −3 Gremio y el arco avanza',
        () async {
      final world = _World(WorldState.initial());
      final guild = world.state.repOf(Faction.guild);
      final chapter = allStoryChapters.firstWhere((c) => c.id == 'claudius_1');
      final done = await _complete(
          _mission('claudius_1',
              arcId: kArcClaudius, package: PackageState.lost),
          world);
      expect(done.packageLost, isTrue);
      expect(done.denariosDelta, 0);
      expect(done.flagsSet, contains('perf_${kArcClaudius}_0_failed'));
      expect(done.deliveryReaction, isNotNull);
      // Nada positivo del capítulo; solo sus pérdidas y la del Gremio.
      for (final e in done.repDelta.entries) {
        if (e.key != Faction.guild) expect(e.value, lessThan(0));
      }
      final chapterGuildLoss = (chapter.repDeltaOnComplete?[Faction.guild] ?? 0)
          .clamp(-100, 0);
      expect(world.state.repOf(Faction.guild),
          guild + chapterGuildLoss + deliveryRepDelta(DeliveryPerformance.failed));
      // Consecuencia mecánica suave: el arco no se traba.
      expect(world.state.arcProgress[kArcClaudius], 1);
    });

    test('fiabilidad del arco según sus marcas', () {
      String f(int s, String p) => 'perf_${kArcClaudius}_${s}_$p';
      expect(arcReliability({f(0, 'good'), f(1, 'good'), f(2, 'good')},
          kArcClaudius), ArcReliability.reliable);
      expect(arcReliability({f(0, 'good'), f(1, 'good'), f(2, 'good'),
          f(3, 'poor')}, kArcClaudius), ArcReliability.mixed);
      expect(arcReliability({f(0, 'poor'), f(1, 'failed')}, kArcClaudius),
          ArcReliability.unreliable);
      // Las marcas de otro arco no cuentan.
      expect(arcReliability({'perf_${kArcLucius}_0_poor',
          'perf_${kArcLucius}_1_poor'}, kArcClaudius), ArcReliability.mixed);
    });

    test('cada arco tiene reacciones y epílogos', () {
      for (final arc in storyArcs) {
        for (final p in DeliveryPerformance.values) {
          if (p == DeliveryPerformance.fair) continue;
          expect(arc.reactionFor(p, 0), isNotNull, reason: '${arc.id} $p');
        }
        expect(arc.epilogueFor(ArcReliability.reliable), isNotNull);
        expect(arc.epilogueFor(ArcReliability.unreliable), isNotNull);
      }
    });
  });
}

class _Missions extends Fake implements MissionRepository {
  final active = <Mission>[];
  @override
  Future<List<Mission>> getAllActiveMissions() async => active;
  @override
  Future<void> completeMission(String missionId, MissionResult result) async =>
      active.removeWhere((m) => m.id == missionId);
}

class _Messengers extends Fake implements MessengerRepository {
  Messenger m;
  _Messengers(this.m);
  @override
  Future<List<Messenger>> getAllMessengers() async => [m];
  @override
  Future<void> saveMessenger(Messenger messenger) async => m = messenger;
}

class _World implements WorldRepository {
  WorldState state;
  _World(this.state);
  @override
  Future<WorldState> getState() async => state;
  @override
  Future<void> saveState(WorldState s) async => state = s;
}
