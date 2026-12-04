// lib/domain/usecases/forecast.dart
//
// Pronóstico de una opción de evento: qué tan bien le puede ir al jugador
// ANTES de decidir, y por qué.
//
// Regla de diseño (GDD): nada de porcentajes. El jugador recibe una banda
// cualitativa y una línea en su idioma. Pero la banda sale de la MISMA
// aritmética que usa ResolveEventUseCase._calculateOutcome — si alguien toca
// la fórmula y no toca esto, el test `forecast coincide con la fórmula` falla.

import '../entities/domain_strings.dart';
import '../entities/entities.dart';
import '../entities/skill_tree.dart';

/// Qué tan probable es que salga bien. Cinco bandas, de mejor a peor.
enum ForecastBand { assured, favourable, uncertain, risky, reckless }

extension ForecastBandX on ForecastBand {
  String get label => ds('ui.forecast.band.$name');
}

class OptionForecast {
  final ForecastBand band;

  /// La razón principal, contada como la contaría un mensajero.
  final String reason;

  /// Parte determinística del score (todo menos el azar del camino).
  final int baseScore;

  /// Riesgo ya descontado por perks de Sigilo.
  final int effectiveRisk;

  const OptionForecast({
    required this.band,
    required this.reason,
    required this.baseScore,
    required this.effectiveRisk,
  });
}

// El azar del camino: uniforme en [kLuckMin, kLuckMax] (skill_tree.dart).
const int _successThreshold = 55;
const int _partialThreshold = 30;

// ── Tiradas críticas ─────────────────────────────────────────────────────────
// Se tira un d100 aparte del azar del camino. Garantizan las dos puntas del
// diseño: el maxeado puede fallar en riesgo 4-5 (CLAUDE.md, invariante 7) y
// una opción sin oficio puede salir bien. Usan el riesgo NOMINAL: los perks
// de Sigilo no anulan el imprevisto.

/// % de "Imprevisto" (fallo seguro) según el riesgo nominal de la opción.
int mishapPercent(int nominalRisk) => switch (nominalRisk) {
      >= 5 => 10,
      4 => 5,
      _ => 0,
    };

/// Riesgo nominal hasta el cual una opción no puede fallar: lo peor que sale
/// es un parcial. Lo que se presenta como "fácil" tiene que serlo, también
/// cansado y en el tutorial. Usa el riesgo NOMINAL: los perks de Sigilo no
/// vuelven segura una opción peligrosa.
const int kSafeRiskMax = 1;

/// Si [nominalRisk] garantiza al menos un parcial.
bool optionCannotFail(int nominalRisk) => nominalRisk <= kSafeRiskMax;

/// % de "Golpe de suerte" (éxito seguro), igual para toda opción.
const int kLuckyBreakPercent = 5;

/// Probabilidad de éxito (0..1) dado el score sin azar.
double _successChance(int baseScore) =>
    _chanceAtLeast(baseScore, _successThreshold);

/// Probabilidad (0..1) de que base + azar llegue a [threshold].
double _chanceAtLeast(int baseScore, int threshold) {
  final needed = threshold - baseScore;
  if (needed <= kLuckMin) return 1.0;
  if (needed > kLuckMax) return 0.0;
  const total = kLuckMax - kLuckMin + 1;
  return (kLuckMax - needed + 1) / total;
}

/// Calcula el pronóstico de [option] para [messenger].
/// Debe reflejar exactamente los sumandos de `_calculateOutcome`.
OptionForecast forecastFor(EventOption option, Messenger? messenger) {
  var score = 40;
  if (option.requiredSkills.isEmpty) score += kNoSkillBonus;

  // Habilidades exigidas por la opción.
  var lowestSkillLevel = 99;
  SkillType? weakestSkill;
  SkillType? strongestSkill;
  var highestSkillLevel = 0;
  for (final entry in option.requiredSkills.entries) {
    final level = messenger?.skillLevel(entry.key) ?? 1;
    score += skillScore(level, entry.value);
    if (level < lowestSkillLevel) {
      lowestSkillLevel = level;
      weakestSkill = entry.key;
    }
    if (level > highestSkillLevel) {
      highestSkillLevel = level;
      strongestSkill = entry.key;
    }
  }

  final usedSkill = option.requiredSkills.keys.firstOrNull;
  var perkBonus = 0;
  if (messenger != null) {
    perkBonus = SkillPerks.scoreBonus(usedSkill, messenger);
    score += perkBonus;
  }

  final effectiveRisk = messenger == null
      ? option.riskLevel
      : (option.riskLevel - SkillPerks.riskReduction(usedSkill, messenger))
          .clamp(0, 5);
  score -= riskPenalty(effectiveRisk);

  final fatigue = messenger?.fatigue ?? 0;
  final fatiguePenalty = fatiguePenaltyFor(messenger);
  score -= fatiguePenalty;
  final healthPenalty = healthPenaltyFor(messenger);
  score -= healthPenalty;

  final mishap = mishapPercent(option.riskLevel) / 100;
  const lucky = kLuckyBreakPercent / 100;
  // Un parcial vale medio éxito: sales del paso, con algún costo. Sin esto,
  // una opción prudente sin habilidad (casi siempre parcial) se pintaba
  // como "tirarse al vacío".
  final success = _successChance(score);
  final partial = (optionCannotFail(option.riskLevel)
          ? 1.0
          : _chanceAtLeast(score, _partialThreshold)) -
      success;
  final chance = lucky + (1 - mishap - lucky) * (success + partial * 0.5);
  final band = switch (chance) {
    >= 0.85 => ForecastBand.assured,
    >= 0.60 => ForecastBand.favourable,
    >= 0.35 => ForecastBand.uncertain,
    >= 0.10 => ForecastBand.risky,
    _ => ForecastBand.reckless,
  };

  return OptionForecast(
    band: band,
    baseScore: score,
    effectiveRisk: effectiveRisk,
    reason: _reason(
      band: band,
      option: option,
      effectiveRisk: effectiveRisk,
      fatigue: fatigue,
      fatiguePenalty: fatiguePenalty,
      healthPenalty: healthPenalty,
      perkBonus: perkBonus,
      weakestSkill: weakestSkill,
      lowestSkillLevel: lowestSkillLevel == 99 ? 0 : lowestSkillLevel,
      strongestSkill: strongestSkill,
      highestSkillLevel: highestSkillLevel,
    ),
  );
}

/// La línea que lee el jugador. Se elige el factor que más pesa, para que
/// aprenda qué mirar: primero lo que puede cambiar (fatiga, habilidad),
/// después el riesgo propio de la opción.
String _reason({
  required ForecastBand band,
  required EventOption option,
  required int effectiveRisk,
  required int fatigue,
  required int fatiguePenalty,
  required int healthPenalty,
  required int perkBonus,
  required SkillType? weakestSkill,
  required int lowestSkillLevel,
  required SkillType? strongestSkill,
  required int highestSkillLevel,
}) {
  // La fatiga es lo primero que hay que decir: es lo que el jugador puede
  // arreglar hoy mismo (descanso, poción).
  // Agotado se avisa siempre; cansado, solo si ya pinta mal.
  if (fatiguePenalty > 0 && fatigue >= 70) {
    return ds('ui.forecast.exhausted');
  }
  // Malherido pesa más que cansado: se avisa siempre.
  if (healthPenalty >= 12) return ds('ui.forecast.badly_hurt');
  if (fatiguePenalty > 0 && band.index >= ForecastBand.uncertain.index) {
    return ds('ui.forecast.tired');
  }
  if (healthPenalty > 0 && band.index >= ForecastBand.uncertain.index) {
    return ds('ui.forecast.hurt');
  }

  // Sin habilidad de por medio: solo pesa el riesgo del camino.
  if (option.requiredSkills.isEmpty) {
    return ds('ui.forecast.noskill.${band.name}');
  }

  if (perkBonus > 0 && band.index <= ForecastBand.favourable.index) {
    return ds('ui.forecast.perk',
        {'skill': strongestSkill?.label ?? ds('ui.forecast.craft')});
  }

  final args = {
    'skill': weakestSkill?.label ?? ds('ui.forecast.your_craft'),
    'level': lowestSkillLevel,
  };
  return switch (band) {
    ForecastBand.uncertain => effectiveRisk >= 4
        ? ds('ui.forecast.skill.uncertain_danger', args)
        : ds('ui.forecast.skill.uncertain', args),
    _ => ds('ui.forecast.skill.${band.name}', args),
  };
}
