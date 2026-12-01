import 'package:flutter_test/flutter_test.dart';
import 'package:the_messenger/data/game_content_expansion.dart';
import 'package:the_messenger/data/static_game_content.dart';
import 'package:the_messenger/domain/entities/content.dart';

// ─── Decisiones reales desde el principio ───
// Recién salido del tutorial, el mensajero tiene todo en nivel 1. Si un
// evento le deja una sola opción, no hay decisión: se siente como tocar
// "seguir". Todo evento que puede salirle en ese momento tiene que dejarle
// al menos 2 opciones (las de nivel 2+ quedan como motivo para entrenar).

/// Opción que puede elegir un mensajero nuevo (todo en 1, sin reputación).
bool _openForNewcomer(RealOptionConfig o) =>
    o.requiredFlag == null &&
    o.minReputation == null &&
    o.requiredSkills.values.every((v) => v <= 1);

int _openCount(RealEventConfig e) =>
    e.options.where(_openForNewcomer).length;

void main() {
  const content = StaticGameContent();

  test('rutas de rango 1: cada evento deja al menos 2 opciones a nivel 1', () {
    final routes = allRealMissions.where((m) =>
        m.requiredRank <= 1 && m.requiredFlag == null && m.minReputation == 0);
    expect(routes, isNotEmpty);
    final thin = <String>[
      for (final id in {for (final r in routes) ...r.eventPoolIds})
        if (content.eventById(id) case final e?
            when e.requiredFlag == null &&
                e.minReputation == null &&
                _openCount(e) < 2)
          '$id (${_openCount(e)})'
    ];
    expect(thin, isEmpty);
  });

  test('consecuencias: al menos 2 opciones a nivel 1', () {
    final thin = [
      for (final e in content.consequenceEvents)
        if (_openCount(e) < 2) '${e.id} (${_openCount(e)})'
    ];
    expect(thin, isEmpty);
  });

  test('primer capítulo de cada arco: al menos 2 opciones a nivel 1', () {
    final thin = <String>[];
    for (final arc in content.arcs) {
      final stages = arc.id == content.mainArcId ? 2 : 1;
      for (var s = 0; s < stages; s++) {
        final ch = content.storyMissionFor(arc.id, s, const {});
        for (final id in ch?.fixedEventIds ?? const <String>[]) {
          final e = content.eventById(id)!;
          if (_openCount(e) < 2) thin.add('$id (${_openCount(e)})');
        }
      }
    }
    expect(thin, isEmpty);
  });
}
