# Notas de estado — Via Imperia

Punto de partida para un chat nuevo. Los números de diseño viven en `docs/GDD_MASTER_v2.md`; esto es solo estado y pendientes.

## Balance (2026-11-23)

- Resolución: `OutcomeRoller.roll` (`usecases.dart`) con helpers en `skill_tree.dart`. Azar ±25, umbrales 55/30, sin habilidad +15 ("Sentido común").
- Economía (2026-11-24): factor de ruta `0,6 + 0,12·log2(h+1) + 0,15·peligro` (0,7-1,5). Paga por nota 98/72/55/42/12 desde 2026-11-27 (ver abajo); día completo ~350 al arrancar → ~435 avanzado (objetivo 435). La tienda de recuperación consume ~20-45/día por el descanso pasivo. Sellos ~1,06-1,29/día (camino a 10 en ~6 semanas). Aureos ~1,43/día (2.º anuncio del día = 1 Aureo, máx. 1).
- Descanso pasivo (`Messenger.recoverWhileResting`, se aplica al cargar Home): sin misión −5 fatiga y +5 salud por hora; el herido vuelve a salir con 50 de salud (~10 h).

## Consecuencias de las entregas (2026-12-04)

Fases 1, 2 y 4 del plan hechas (detalle en GDD §2.1 y §3.2, tests en `test/consequences_test.dart`):
- Salud <50 resta 5 a la tirada, <25 resta 12 (`healthPenaltyFor`); el pronóstico avisa "herido"/"malherido".
- Paquete: un escalón por golpe hasta perdido; salud 0 en el camino = perdido. Perdido = F, 0 de paga, −3 con el patrón de la ruta. Chip en la pantalla del evento y aviso en el resultado.
- Historia: marca `perf_<arco>_<cap>_<good|poor|failed>`, ±Gremio, reacción del personaje (2 frases por caso y arco) y epílogo de arco fiable/poco fiable.
- Pendiente del plan: fase 3 (plazos reales con bonus/castigo y eventos de consecuencia por llegar tarde), fase 5 (riesgo que escala con ruta y capítulo), fase 6 (estabilidad del imperio). Las marcas `perf_*` todavía no eligen variantes de capítulo: se pueden usar en `requiredFlag` de eventos/capítulos nuevos.
- Sin simular todavía el impacto en la economía: con la espiral salud→fallo, el novato que sale golpeado pierde más paquetes. Re-simular antes del lanzamiento.

## Pendientes

- Balance: "1 evento cada 8 h" auditado en las 25 rutas (2026-11-24): todas cumplen, hueco máximo 7,2 h (real_03); lo traba `content_validator_test.dart`. El simulador no vive en el repo: se rearma como test temporal (OutcomeRoller + allRealMissions/allRealEvents, 3 sesiones/día).

- Balance aplicado (2026-11-27) tras la simulación de 8 semanas (200 jugadores por perfil, 3 sesiones/día):
  - **Trampa de entrenamiento resuelta:** la opción sin habilidad da 10 XP a la skill más baja (`kFreeOptionXp`, `freeOptionXpSkill`). Antes, quien elegía siempre lo más seguro seguía en nivel 1 a las 8 semanas; ahora llega a rango 3 en la semana 2-3.
  - **Parcial = medio éxito** en "Decisiones" (`kPartialDecisionWeight`, `decisionScoreFor`). Para compensar, la paga por nota bajó a 98/72/55/42/12. Día completo: ~350 al arrancar, ~435 avanzado. Notas en nivel 1: S 26 · A 23 · B 22 · C 24 · F 4 %.
  - El anuncio de −30 min ya no se ofrece en el tutorial ni con menos de 30 min para llegar.
  - **Opción segura** (`kSafeRiskMax` = 1, `optionCannotFail` en `forecast.dart`): riesgo nominal 0-1 nunca falla, lo peor es parcial (factor "Camino seguro"). Afecta 114 opciones y a la auto-resolución. Re-simulado: misiones ~180 → ~260/día, día ~360 → ~440; F en nivel 1 = 0 %. El "prudente" cobra ~170/día de misiones: lo seguro no domina.
  - **Adelantar vs anuncio** (auditado 2026-11-27, sin cambios): a 2 Denarios/min, el anuncio de −30 min vale ~60 Denarios (~14 % del día). Adelantar una ruta entera solo empata en real_04 (30 min) con nota S; desde 45 min siempre cuesta más que la paga. No hay bucle de ganancia y el anuncio no queda canibalizado.
  - El simulador no vive en el repo; se rearma como test temporal.

- El botón de ruta del herido muestra "Herido: descansa ~X h o cúrate" (`Messenger.injuryRestLeft`). La recuperación del libre se avisa en la tarjeta "Pasó mientras no estabas" del Home (`RestRecovery`, desde 10 puntos o al curarse). El aviso se acumula entre recargas del Home (`HomeNotifier._awayEvents/_awayRested`) y se borra al pasar a segundo plano.

- Avisos de decisión (2026-11-30): título "Mensajero · rumbo a X", recordatorio 15 min antes de la auto-resolución, fuera del cupo de 4/día, agrupados por mensajero, número en el ícono de iOS (canal `cursus/badge`), ícono monocromo en Android (`ic_stat_cursus`). La pantalla de decisión muestra retrato, nombre y destino.
- Decisiones al empezar (2026-12-01): con todo en nivel 1, 9 de 33 eventos de las rutas de rango 1 dejaban una sola opción (Bandidos, ninguna), igual que 2 consecuencias y 5 eventos de capítulos iniciales. Se bajó a nivel 1 la opción de nivel 2 con menor riesgo en esos 16 (17 opciones). `test/early_choices_test.dart` exige ≥2 opciones a nivel 1 en rutas de rango 1, consecuencias y primer capítulo de cada arco.
- Falta de Aureos → tienda (2026-12-01): contratar sin Aureos (o comprar en la tienda algo en Aureos) abre los packs con el que alcanza marcado (`aureosPackFor`, `/shop?aureos=N`), cuánto falta y "Volver" cuando ya alcanza. Evento `shop_nudge`. Los Denarios siguen con aviso (no se venden sueltos).
- Retratos de mensajeros (2026-11-30): `MessengerAvatar` usa `assets/art/messengers/<m|f>_<slot>.jpg` si está, con fíbula de rango, herido y agotado encima; si no, el dibujado. **Falta generar los 8** (sección 3 de pendientes de `docs/CHATGPT_PROMPTS.md`, el único archivo de prompts desde 2026-12-04; ahí está el estado verificado: faltan 10 imágenes).

## Tienda iOS (auditado 2026-11-27)

Bundle `com.oraki.cursus` (Team RZGQPAGH53), como los otros juegos de Oraki. Al abrir: splash nativo de Oraki → `BrandIntroGate` (1,9 s, copiada de Grand Dojo) → splash del juego.

Ya cumple: cifrado declarado, PrivacyInfo, sin tracking/ATT, sin login obligatorio, compra a 1 toque (pestaña Tienda), sin placeholders, debug tapado con `kDebugMode` (incluido el panel de avisos de Ajustes), build con `tool/build_ipa.sh`.
Falta antes de enviar:
1. IDs reales de AdMob: `GADApplicationIdentifier` en `ios/Runner/Info.plist` es el de prueba (el script frena hasta cambiarlo).
2. Starter Pack: se vende como consumible pero da un slot permanente (`usecases.dart` `purchaseRewardFor`). Pasarlo a no consumible + botón "Restaurar compras", o quitarle el slot.
3. `site/*.html` dice `CONTACTO@COMPLETAR`; publicar con un contacto real y cargar la URL de soporte.
4. Subir `+build` en `pubspec.yaml` (está en 1.0.0+5, TestFlight 2026-12-04).
5. App universal: probar en iPad y sacar capturas de 13", o pasar a solo iPhone.
6. Firebase: el bundle pasó a `com.oraki.cursus` (2026-11-27). Registrar la app iOS y Android con ese bundle en cursus-dev y cursus-prod y reemplazar `ios/config/{dev,prod}/GoogleService-Info.plist` y `android/app/src/{debug,profile,release}/google-services.json`. Hasta entonces el build de Android falla (google-services no encuentra el paquete) y en iOS Firebase queda con el bundle viejo.
7. Notas para el revisor (los 6 puntos de `~/.claude/lecciones-app-store.md` §1.2) y video en iPhone real.

