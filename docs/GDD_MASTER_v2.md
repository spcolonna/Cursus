# VIA IMPERIA — GDD Maestro v2.0

**Documento vivo.** Describe (A) el juego que existe hoy en el código, y (B) la dirección aprobada hacia donde lo llevamos. Nada especulativo: lo que no está aprobado va al Apéndice como backlog. Reemplaza como guía de trabajo al `The_Messenger_GDD_v1.docx` (que queda como archivo histórico de la visión original).

Última actualización: 2026-07-27.

---

## 1. Visión y pilares

**Via Imperia es el juego que vive en tu día.** Encarnás a un mensajero en la Roma del 50 a.C. Tus misiones transcurren en **tiempo real de reloj**: aceptás una entrega de 2 horas y tu mensajero viaja esas 2 horas, aunque cierres la app. En el camino pasan cosas — patrullas, tormentas, bandidos — y cada una te pide una decisión de 1 minuto que puede salvar o arruinar la entrega.

No competimos por horas de atención: competimos por **momentos**. El jugador ideal abre el juego 3-4 veces al día, 1-3 minutos por vez, y entre sesiones el juego sigue "pasando" — eso genera anticipación, no ansiedad.

### Pilares (en orden de prioridad)

1. **Decisiones, no reflejos.** Todo el gameplay es elegir entre 2-3 opciones con riesgo, costo de tiempo y requisitos de habilidad. Nunca hay ejecución de destreza.
2. **El tiempo real es LA mecánica.** La espera es contenido: mientras no jugás, tu mensajero viaja. El juego te busca a vos (notificaciones), no al revés. *(Implementado: avisos locales de evento y de entrega, con silencio nocturno y opt-out por tipo.)*
3. **Sesiones de 1-3 minutos, 3-4 al día.** Ninguna acción del jugador debe requerir más de 3 minutos de atención continua.
4. **Sabor histórico auténtico, tono liviano.** Roma real (rutas, nombres, oficios) contada con humor y personajes memorables, no lección de historia.

### Target

Jugador **casual, 25-45 años**, que juega en huecos del día (viaje, almuerzo, antes de dormir). Tolera esperas largas si le avisan cuando pasa algo. F2P con IAP y rewarded ads; nunca pay-to-win destructivo: pagar acelera y profundiza, no reemplaza jugar.

### Fantasía central

"Soy un correo de confianza en un mundo peligroso. Cada paquete que entrego intacto y a tiempo construye mi leyenda."

---

## 2. Estado real del código (qué ES el juego hoy)

Flutter, arquitectura limpia (`domain/` → `infrastructure/` → `presentation/` con Riverpod y go_router). **Todo local**: persistencia en SharedPreferences, sin backend, sin Firebase. Login dummy (`test@test.com`/`1234` hardcodeado). Contenido 100% hardcodeado en `lib/data/game_content.dart`.

### 2.1 Loop core (implementado y funcional)

1. En el Home elegís una ruta disponible según tu rank y la aceptás.
2. Corre un **timer real** (`MissionProgressNotifier`, tick de 1s). El progreso es `tiempo transcurrido / duración`.
3. Los eventos se distribuyen en slots a lo largo de la duración. Cuando un evento llega, **el progreso se congela** hasta que lo resuelvas. Si no lo resolvés en 60 minutos, el mensajero actúa por instinto: elige la opción más segura que puede usar y tira los dados con ella, igual que si la hubiera elegido el jugador pero sin ganar XP. Puede salir bien, parcial o mal (salud, tiempo y paquete incluidos): ignorar un evento nunca conviene más que contestarlo. El tiempo detenido nunca supera esa ventana, y toda la misión se corre en el tiempo, así que esperar no infla la duración ni la paga.
4. Cada evento ofrece 2-3 opciones con `riskLevel` (1-5), `timeCostMinutes` y `requiredSkills` (gating: sin el nivel de skill, la opción no está disponible).
5. **Fórmula de resolución** (`OutcomeRoller.roll` en `lib/domain/usecases/usecases.dart`; constantes compartidas con el pronóstico en `skill_tree.dart`):
   `score = 40 + habilidad + perks − riesgo − fatiga + azar`
   - **Habilidad** (`skillScore`): 15 por nivel hasta un nivel por encima del que pide la opción, y +2 por cada nivel extra. Ej.: en una opción que pide 3, nivel 3 = 45, nivel 4 = 60, nivel 10 = 72. Una opción **sin habilidad** suma +15 ("Sentido común"), como un nivel 1.
   - **Riesgo efectivo** (`riskPenalty`): 0 / 8 / 16 / 24 / **40 / 56** para riesgo 0-5.
   - **Fatiga:** −7 si ≥40, −15 si ≥70 (Supervivencia 9/10 la atenúa un 25%/50%).
   - **Heridas** (`healthPenaltyFor`): −5 con salud <50, −12 con salud <25. Curarse y descansar antes de salir importa. Maxeado malherido en riesgo 5 (pide 2): éxito ~58% → ~34%, sigue pudiendo salir bien y mal.
   - **Azar del camino:** uniforme de −25 a +24.
   - Éxito ≥55 · parcial ≥30 · fallo <30.
   Casos borde (éxito/parcial/fallo %, fatiga baja, opción que pide 3): nivel 3 riesgo 5 → 5/41/54 · nivel 5 → 32/42/25 · nivel 10 → 49/41/10 · Combate 10 → 66/24/10. Sin habilidad: riesgo 0 → 52/48/0, riesgo 1 → 37/63/0.
   **Opción segura** (`kSafeRiskMax` = 1 en `forecast.dart`): una opción de riesgo nominal 0-1 nunca falla; lo peor es un parcial, también cansado y en el tutorial (el desglose muestra "Camino seguro"). Lo que se presenta como fácil tiene que serlo; el costo es que paga medio éxito en la nota y −5 de salud.
   Resultado: éxito / parcial / fallo. Afecta salud, llegada (el costo de tiempo **demora** la llegada y corre los eventos que faltan; se topa en un cuarto de la duración de la ruta y el fallo cuesta el doble, así que un rodeo de 6 h no hunde una ruta de 45 min) y estado del paquete: cada golpe lo baja un escalón (intacto → mojado → dañado → comprometido → perdido, `packageAfterEvent`) y un éxito no lo repara; si el mensajero llega a 0 de salud en el camino, el mensaje se pierde. Combate 8 protege el paquete; en el tutorial nada se pierde. Cada evento resuelto suma **+8 de fatiga** y **+25 XP a la skill usada**; una opción sin habilidad da **+10 XP a la skill más baja** (`kFreeOptionXp`), para que jugar seguro no deje al mensajero estancado en nivel 1.
   **Tiradas críticas** (d100 aparte, `mishapPercent` / `kLuckyBreakPercent` en `forecast.dart`): *Imprevisto* = fallo seguro el 5% de las veces en riesgo nominal 4 y el 10% en riesgo 5 (los perks de Sigilo no lo anulan); *Golpe de suerte* = éxito seguro el 5% de las veces en cualquier opción. Garantizan que el maxeado pueda fallar y que una opción sin oficio pueda salir bien. Ambos aparecen en el desglose de la tirada y entran en el pronóstico.
6. Al llegar al 100%, botón **"ENTREGAR MENSAJE"** (no autocompleta). Nota final = `30% tiempo + 35% paquete + 35% decisiones` (en decisiones un parcial vale medio éxito, `kPartialDecisionWeight`) → **S/A/B/C/F** → paga **98/72/55/42/12 Denarios × factor de la ruta** (§6.2) y −10 de fatiga. El puntaje de tiempo mide los minutos que costaron las decisiones (`timeScoreFor`: sin retraso = 100, 25% de retraso = 50, piso 20); cuánto tarda el jugador en tocar ENTREGAR no cuenta.
   **Paquete perdido = misión fallida:** nota F, 0 Denarios, y el patrón de la ruta resta 3 de reputación (`kLostPackageRepPenalty`, sin tope diario). El mensajero igual llega a destino.
7. **Billetera común:** Denarios, Aureos y Sellos viven en el mensajero principal. La paga de cualquier mensajero va ahí, y de ahí salen las compras de la tienda y "adelantar". En la tienda se elige a qué mensajero se le aplica el efecto.

### 2.2 Contenido actual

- **Tutorial (Phase 0):** las "4 pruebas de Varus" — misiones de 1/5/15/30 min con 8 eventos con prosa específica escrita a mano (éxito/parcial/fallo). Funciona como tutorial encubierto y está bien logrado.
- **Misiones reales (Phase 1):** solo 3 rutas — Roma→Ostia (2h), Roma→Capua (8h), Roma→Lugdunum (72h, requiere rank 2).
- **Eventos reales:** pool de 5 (patrulla, tormenta, puente caído, bandidos, tropiezo). **No tienen prosa propia**: usan 3 textos genéricos random (`_genericSuccess/Partial/Fail`). Se nota y empobrece la narrativa.
- **NPCs:** Varus (superior), Lucius (tabernero), Senador Claudius, centuriones, porteros.

### 2.3 Sistemas de soporte

- **Skills:** 5 ramas (Velocidad, Sigilo, Combate, Supervivencia, Contactos), niveles 1-5, XP creciente (100/125/175/250). Sin nombres de habilidad ni perks: son solo un número que gatea opciones y suma al score.
- **Rank:** derivado de la suma de niveles de skill → títulos Correo / Mensajero / Courier / Maestro / Leyenda. Gatea rutas.
- **Fatiga:** 0-100. +8 por evento, −10 por entrega, **−5 por hora sin misión** (una noche de 8 h saca 40; `kRestRecoveryPerHour`, `Messenger.recoverWhileResting`), y el descanso de tienda (80) la limpia al instante. Penaliza el score de eventos (−7 desde 40, −15 desde 70).
- **Salud:** 0-100. −5 por parcial, −20 por fallo. Sin misión sube **+5 por hora** (con la misma cuenta que la fatiga). Llegar con 0 deja al mensajero **herido**: no sale hasta curarse en la tienda (pociones 50/120) o descansar hasta 50 de salud (~10 h, `kInjuryRecoveredHealth`).
- **Multi-mensajero:** hasta 4 mensajeros con misiones paralelas. Slots 2/3/4 cuestan **20/50/100 Aureos** (requiere tutorial completo).
- **Economía:** se arranca con **200 Denarios y 5 Aureos**. Tienda (`shop_screen.dart`, catálogo `shopCatalogue`): pociones (50/120 Denarios), descanso (80), manuales de skill (200/500/1.200/2.500 según el nivel; no se venden en nivel 5), Sandalias de Mercurio −20% tiempo (3 Aureos), Mapa del explorador revela evento (5 Aureos). "Adelantar" la misión cuesta 2 Denarios/minuto (clamp 10-1.200).
- **Perfil:** skills con barras de XP + historial de últimas 10 misiones con nota.
- **Día/noche:** el fondo del Home cambia según la hora real del dispositivo, y el cielo de cada escenario de evento también. Detalle ambiental muy alineado con el pilar 2.

### 2.4 Lo que el GDD v1 prometía: estado

| Sistema | Estado |
|---|---|
| **Notificaciones locales** | ✅ Implementadas (`flutter_local_notifications`): aviso de evento y de entrega, programadas al aceptar la misión y reprogramadas al resolver/adelantar. Permiso con contexto narrativo, silencio 22-08, opt-out por tipo en Ajustes y panel de diagnóstico. FCM sigue pendiente (necesita backend). |
| **IAP real** | ✅ En código (`IapService`): precio localizado de la tienda, estados (acreditada, pendiente, cancelada, fallida) y crédito sin duplicar por transacción (`PurchaseLedger`). Falta cargar los productos en App Store Connect y Play Console. Sin validación de recibos en servidor (necesita Blaze). Ver docs/MONETIZACION.md. |
| Auto-resolución de eventos | ✅ A los 60 min sin respuesta: opción de menor riesgo con la misma tirada que el jugador (sin XP), narrativa propia y aviso en el Home de lo que pasó mientras no estabas. |
| Recompensas diarias / misiones diarias / eventos | ✅ Paga del gremio (login con racha de 7 días), 3 contratos diarios y encargos semanales por facción. ❌ Eventos de temporada (live-ops, Fase 4). |
| Árbol de habilidades visual con perks nombrados | ✅ 5 caminos × 10 nodos con nombre, efecto numérico y comparación "ahora → próximo nivel" leída de `SkillPerks`. |
| Ads | ✅ AdMob rewarded con consentimiento UMP, un solo lugar: "Ver anuncio · −30 min" en la misión (tope diario por Remote Config). Usa ids de prueba hasta crear la cuenta de AdMob. |
| Reputación con efecto jugable | ✅ Escalones por facción que abren rutas, la tarifa +10% y títulos (§4.6). |
| Épocas 2-6, cartas, gremios sociales, Battle Pass | ❌ (backlog, ver Apéndice) |
| Auth real | ✅ Cuenta anónima de Firebase; Google/Apple en código, apagados hasta configurar la consola (docs/CUENTAS.md). |
| Backend | Parcial: Firebase Spark (Analytics, Crashlytics, Remote Config, Firestore). La partida vive en SharedPreferences; el guardado en la nube está apagado (`kCloudSaveReady = false`). Sin Cloud Functions. |

### 2.5 Deuda y basura conocida

- ~~`lib/presentation/widgets/[Interface]` (clave WireGuard) y `Untitled-4.json`~~ — ya no están en el repo. Si la clave privada estuvo versionada, rotarla igual en el servidor: borrar el archivo no la desactiva.
- ~~Fondos PNG de 8-9 MB c/u sin optimizar~~ — resuelto: ilustraciones en JPG de 300-430 KB.
- ~~Emojis sueltos en splash y perfil~~ — resuelto: la UI usa solo íconos Material.

---

## 3. Narrativa y contenido — dirección

**Tono:** Roma vívida y peligrosa, contada con picardía. Los NPCs recurrentes (Varus, Lucius, Claudius) son el hilo emocional: el jugador construye una relación con ellos misión a misión.

**Dirección aprobada:**

1. **Prosa específica por opción.** ✅ Hecho: todos los eventos del pool real y de historia tienen textos propios de éxito/parcial/fallo por opción. Hay tests que lo verifican, más reglas de calidad: ninguna opción normal repite perfil (riesgo + costo + skill) dentro del mismo evento, y todo evento del pool común ofrece una salida prudente y una peligrosa.
2. **Ampliar a ~15 rutas y ~20 eventos** dentro de la época romana, con variedad de duraciones (30 min a 72h) para que siempre haya una misión que encaje en el momento del día del jugador.
3. **Migrar el contenido de `game_content.dart` a JSON data-driven** (assets versionados). Beneficios: escribir contenido sin recompilar, preparar contenido remoto (Fase 4) y habilitar futuras épocas como "packs de datos".
4. **Arcos de personaje:** ✅ Hecho. Cadenas de 5 capítulos con continuidad que se desbloquean por rank. La historia como zanahoria de progresión.

### 3.1 Arcos

| Arco | Se abre con | Capítulos | Finales y lo que abre cada uno |
|---|---|---|---|
| **La Sombra del Senado** (Claudius) | tutorial terminado y rango 2 | 5 | **Varus:** correo exprés y cambiar contratos sin esperar la reputación del Gremio. **Claudius:** ruta a su villa de Tibur. **Bajos Fondos:** Ruta Nocturna. |
| **La Taberna del Buey** (Lucius) | cualquier final del arco 1 y rango 3; los capítulos IV y V piden rango 4 | 5 (el I tiene una entrada por cada final del arco 1) | **Familia:** el Buey pasa a ser posta, con −10 de fatiga al llegar por la Appia. **Legión:** +3 Legiones y ruta militar a Capua. **Libro:** +3 Bajos Fondos y Mapa del contrabandista en la tienda (200 Denarios). |

- **Capítulo cerrado por rango.** Si el próximo capítulo pide más rango, el Home lo muestra cerrado con el rango que falta: la historia también es una razón para subir.
- **Opciones secretas.** Las decisiones de los capítulos I y II del arco 1 vuelven en los III-V (`told_varus`, `kept_secret`, `sold_look_claudius`, `refused_northman`). En el arco 2, haber ayudado a un desertor del camino, el veto de Claudius y la frialdad de Varus abren opciones propias.
- **Ningún premio de final suma al score** (cap de +25%). Abren rutas, cambian la fatiga o venden información.

### 3.2 Lo que hiciste vuelve

Los eventos de cada misión los elige `pickEventsForMission` (`domain/usecases/event_selection.dart`), ya no un sorteo plano:

- **Consecuencias.** 9 eventos que solo salen si el jugador hizo algo antes (huir de los bandidos, dejar al viajero herido, vender un vistazo del sello, ayudar al correo rival, a la nena perdida, escuchar a la sibila, irse del templo acusado, denunciar al contrabandista o llevarle carga). Pueden salir en cualquier ruta real, pesan triple en el sorteo, salen una sola vez por partida y como mucho una por misión.
- **Sin repetir.** Los últimos 6 eventos que salieron quedan afuera mientras haya otros en el pool.
- **Opciones de facción.** Algunos eventos comunes tienen una opción que pide reputación (salvoconducto de la legión, la seña de la Subura, el nombre de una casa patricia, el aviso del Gremio). Se ve cerrada, con el motivo, hasta que la facción te respeta.
- **Cómo llegó el mensaje.** En los capítulos de historia, la nota pesa (`deliveryPerformance` en `world.dart`): S/A = impecable (+1 Gremio), B = correcta (nada), C/F = mala (−1 Gremio), paquete perdido = fallida (−3 Gremio y el capítulo no da su reputación positiva). Queda la marca `perf_<arco>_<capítulo>_<good|poor|failed>`, quien encargó el capítulo reacciona (Claudius, Lucius, Aufidio; `StoryArcDef.reactions*`) y va al diario. Al cerrar el arco, un epílogo dice si fuiste de fiar (sin tropiezos y 3+ impecables) o poco fiable (2+ malas o perdidas). El arco nunca se traba: una entrega fallida igual avanza el capítulo.
- **Ningún flag sin consumidor.** Cada flag que otorga una decisión abre un evento, una opción, un capítulo, una ruta, una posta o un ítem. Un test lo verifica.

Épocas 2+ (Medieval, Napoleónica, etc.): backlog explícito. No se diseña ni se implementa nada de eso hasta que la época romana esté completa y retenga.

---

## 4. El hook casual: "El correo te espera"

Diseño del ciclo de 3-4 sesiones diarias. La materia prima ya existe (timers reales); falta cerrar el circuito.

### 4.1 Notificaciones (prerrequisito de todo)

Locales primero (`flutter_local_notifications`), FCM cuando haya backend. Triggers, en orden de valor:

1. **"Marco · rumbo a Ostia"** — llegó un evento (el disparador n.º 1 de sesión): quién, hacia dónde, qué pasó y cuánto queda para decidir. Recordatorio 15 min antes de la auto-resolución si sigue sin resolver. Agrupados por mensajero; el ícono de la app muestra cuántas decisiones esperan.
2. **"📦 Tu entrega está lista"** — misión al 100%, esperando el botón ENTREGAR.
3. **"💤 Tu mensajero está ocioso"** — sin misión activa hace más de 2h (solo horario diurno).
4. **"📜 El tablón del gremio renueva a medianoche"** — contratos diarios incompletos (una sola, ~20:00 local).

Reglas: máximo 4/día sin contar las decisiones (con varios mensajeros el cupo las dejaba sin aviso), nunca entre 22:00 y 8:00 (salvo la de evento si el jugador inició una misión nocturna), opt-out granular en ajustes. El pedido de permiso se hace **con contexto narrativo** (ver §7).

### 4.2 Auto-resolución de eventos

Si un evento no se responde en **60 minutos**, se auto-resuelve con la opción de menor riesgo que el mensajero puede usar, con la misma tirada que el jugador pero sin XP (ver §2.1); si esa opción es de riesgo 0-1, no puede fallar. Presión suave: responder a tiempo siempre es mejor, pero dormirse no destruye la misión. La pantalla de resultado deja claro qué pasó ("Actuaste por instinto…").

### 4.3 Contratos del día (misiones diarias)

Tablón del gremio con **3 contratos diarios** (reset a medianoche local), elegidos de un pool. Ejemplos: "Entregá 2 paquetes", "Resolvé 3 eventos sin fallar", "Usá una opción de Sigilo", "Entregá con nota A o mejor". Recompensas: Denarios (50-150) y el tercer contrato del día otorga **1 Sello del Gremio** (ver §5).

### 4.4 Paga del gremio (login diario)

Racha de 7 días, escalada y cíclica: 30 → 50 → 70 → 100 Denarios → 1 Aureo → 150 Denarios → **2 Aureos + 1 Sello** (día 7). Se pierde la racha al faltar un día. Diálogo al abrir la app.

### 4.5 El día del jugador objetivo

- **Mañana (2-3 min):** cobrar paga del gremio, ver contratos, lanzar misiones en los slots (una corta de 2h + una larga overnight si tiene 2 mensajeros).
- **2-3 toques durante el día (1-2 min c/u):** push de evento → decidir → cerrar.
- **Noche (3 min):** entregar, cobrar, completar contratos, lanzar la misión de 8-72h para dormir.

Con slots llenos y contratos hechos, no hay nada más que "hacer" — y está bien: el juego respeta el tiempo del casual.

### 4.6 Facciones: la reputación abre puertas

Cuatro facciones (Gremio, Legiones, Bajos Fondos, Patricios) con escalones fijos: **Enemigo < −39 · Sospechoso · Desconocido · Conocido ≥ 10 · Respetado ≥ 30 · Leyenda ≥ 60**. Cada ruta real tiene un **patrón**; entregarle con nota B o mejor suma **+1 (+2 con S), una vez por día y por facción** (`WorldState.patronDays`). También suman los encargos semanales y las decisiones del camino.

Lo que abre cada escalón (`data/faction_content.dart`). **Ningún favor suma al score de una decisión** (cap +25%):

| Facción | Conocido | Respetado | Leyenda |
|---|---|---|---|
| Gremio (arranca en 10) | — | Cambiar 1 contrato por día · Correo exprés a Neapolis (rango 2) | Tarifa +10% · título |
| Legiones | Tarifa +10% en sus rutas | Brundisium por la Via Appia (**rango 4**, 36 h) | título |
| Bajos Fondos | Tarifa +10% | Neapolis por mar, de noche (rango 3) | título |
| Patricios | Tarifa +10% | Massilia por mar (**rango 5**, 42 h) | título |

Subir de escalón se anota en el diario y se celebra con una cinta (espera a que termine cualquier aviso de cobro). El perfil (pestaña Mundo) muestra cuánto falta y el próximo favor; tocando una facción se ve la escalera completa.

### 4.7 Encargos semanales

Tres pedidos de gente con nombre (Varus, Décimo, Marco, Sexto, Fulvia, Rufo, Atia, Cornelia) que duran de lunes a domingo (semana ISO), en el tablón del gremio arriba de los contratos. Uno es **siempre** el de Varus: primera nota S de la semana → **1 Sello** (la "nota S semanal" de §6.1). Los otros dos salen de un pool de 11, deterministas por semana, pagan **75-100 Denarios + reputación** y dejan una entrada en el diario al cobrarlos. Metas: entregas, notas A/S, rutas de una facción, rutas de 8 h o más, eventos resueltos o exitosos. Lo no cobrado se pierde el lunes.

---

## 5. Árbol de habilidades: "Caminos del Mensajero"

La mejora de progresión central. Convierte las 5 skills numéricas en **5 caminos visuales con habilidades nombradas**, extendidos de nivel 5 a **nivel 10**.

### 5.1 Estructura

Una pantalla nueva (pestaña o desde el perfil): 5 columnas/caminos — **Velocidad, Sigilo, Combate, Supervivencia, Contactos** — de 10 nodos cada uno. Cada nodo = un nivel con **nombre y efecto visible** (recuperando el espíritu del GDD v1: "Paso firme", "Invisible", "Nadar"…).

### 5.2 Efectos: incidencia real sin romper el sistema

- **Niveles 1-5 (base):** gatean opciones de evento y suman al score según `skillScore` (§2.1): 15 por nivel hasta un nivel por encima de lo que pide la opción, +2 por nivel extra. El árbol muestra el aporte contra la opción más exigente (pide 3): +15/30/45/60/62.
- **Niveles 6-10 (élite):** suman +2 por nivel al score y cada uno otorga un **perk pasivo** (implementado en `SkillPerks`, `skill_tree.dart`):

| Camino | Nv. 6 | Nv. 7 | Nv. 8 | Nv. 9 | Nv. 10 |
|---|---|---|---|---|---|
| Velocidad | −2% duración | −3% | −5% | −6% | −8% y las notas S pagan +25 Denarios |
| Sigilo | Opciones de Sigilo exigen 1 nivel menos | +4 al score | +3 (total +7) | +3 (total +10) | −1 de riesgo efectivo |
| Combate | +3 al score | +3 (total +6) | Los fallos no dañan el paquete | +4 (total +10) | Los fallos cuestan la mitad de salud |
| Supervivencia | Fatiga por evento 8→6 | Parciales −3 de salud en vez de −5 | Fatiga por evento 6→4 | Penalización por fatiga −25% | Penalización por fatiga −50% |
| Contactos | Paga +5% | +8% | +12% | +16% | +20% |

Los perks de score/riesgo solo aplican cuando la opción usa esa habilidad. Recorte de 2026-11-23: Velocidad 10 daba ≈ +32% de Denarios por hora (era −12%) y Supervivencia 10 anulaba toda la fatiga; Sigilo daba +25 y −2 de riesgo, más que la banda de azar entera.

**Legibilidad (implementado):** la pantalla del árbol lee `SkillPerks` y muestra el efecto con números — "Suma a tus tiradas +45", "Duración de las misiones −7%" — más un bloque "qué ganás" con el antes → después de cada nivel y el costo en Sellos de todos los nodos élite, no solo el próximo.

**Regla dura de balance:** el poder total combinado de un camino al máximo ≤ **+25%** de efectividad. Los perks nunca eliminan la decisión (no hay "auto-ganar eventos") ni rompen el gating: hacen mejores las opciones que el jugador ya elige.

### 5.3 Costos y el gate premium

- **Niveles 1-5:** XP con curva creciente (100/125/175/250, 650 en total) o manuales de tienda (200/500/1.200/2.500 Denarios). Si no alcanzan los Denarios, el manual se paga con Aureos (10/15/25/40): es el atajo comprable. Curva, precio de adelantar y precio en Aureos se ajustan por Remote Config (`economy_*`), sin publicar.
- **Monetización (2026-10-22):** todo el juego se puede jugar gratis, sin arcos bloqueados. Pagar ahorra semanas de grind, nunca reemplaza jugar. Si el juego rinde, la versión paga (USD 1,99) quita anuncios y mantiene los packs de Aureos.
- **Niveles 6-10:** XP **+ Sellos del Gremio**, escalado geométrico: **2 / 4 / 8 / 14 / 22 Sellos** (50 Sellos por camino completo; 250 los cinco).

**Sellos del Gremio** (recurso de élite, nuevo):
- Faucets gratis: 3.er contrato diario (1), día 7 de racha (1), primera nota S de la semana (1). → **~1-2/día jugando bien, ~8-10/semana.**
- Tienda: **1 Sello = 15 Aureos** (pack 10 Sellos = 120 Aureos).
- Resultado: nivel 10 de UN camino ≈ **5-7 semanas de juego constante**, o ~USD 15-20 comprando Aureos. Los 5 caminos al máximo: proyecto de meses o gasto de ballena. Exactamente el perfil pedido: el tope es realmente difícil gratis o se paga.

### 5.4 Riesgo y mitigación

El árbol no debe trivializar los eventos: con cap +25% y la fórmula actual, un jugador maxeado sigue pudiendo fallar opciones de riesgo 4-5. Lo garantiza el *Imprevisto* (§2.1): 5% de fallo seguro en riesgo 4 y 10% en riesgo 5, sin importar el nivel.

---

## 6. Economía

### 6.1 Roles de moneda (una moneda, un trabajo)

| Moneda | Rol | Se gana | Se gasta |
|---|---|---|---|
| **Denarios** | Operación diaria | Misiones (8-165 según nota y ruta), contratos, racha, logros (una vez) | Pociones, descanso, manuales 1-5, adelantar misión |
| **Aureos** | Premium (única comprable con dinero) | IAP, gotas F2P (racha) — los logros **nunca** dan Aureos | Slots de mensajero (20/50/100), boosts, Sellos |
| **Sellos del Gremio** | Progresión de élite | Contratos, racha día 7, nota S semanal | Exclusivamente niveles 6-10 del árbol |

### 6.2 Presupuesto diario del jugador activo (objetivo)

Jugador que hace 3 sesiones, completa 2-3 misiones y los 3 contratos:

| Faucet | Denarios | Aureos | Sellos |
|---|---|---|---|
| Misiones (corta, media y larga, nota media A) | ~198 | — | — |
| Encargos semanales (2 de Denarios + el del Sello) | ~25 | — | ~0,14 |
| Contratos del día | ~141 | — | 1 |
| Paga del gremio (promedio) | ~75 | ~0,4 | ~0,15 |
| Rewarded ads (2+ vistas: 1 Aureo cada 2, tope 1/día) | — | ~1 | — |
| **Total/día** | **~436** | **~1,4** | **~1,1-1,3** |

Simulación de 2026-11-24 (un mensajero, 3 sesiones a las 8/13/21 h, elige la ruta mejor paga que llega antes de la próxima sesión, descanso pasivo y compra de pociones): el día completo da rango 1 ≈ 403, rango 2 ≈ 438, rango 3 ≈ 477, todas en 5 ≈ 498 (≈ 477 restando la tienda) y con un camino en 10 ≈ 529 (el extra es el perk de paga de Contactos). Antes de achatar la escala de notas y el factor de ruta, todas en 5 llegaba a ~574. Con el descanso pasivo, la tienda de recuperación consume solo ~20-45 Denarios/día (sobre todo descansos). Un 2.º mensajero duplica la paga de misiones: es el acelerador premium, fuera del presupuesto. Sellos estimados con las mismas notas: ~1,06/día en rango 1 → ~1,29 desde rango 3 (50 Sellos en 5,6-6,8 semanas, sin contar logros). Los anuncios no dan Denarios: solo adelantan 30 min y dan Aureos.

Simulación de 8 semanas (2026-11-27, 200 jugadores por perfil, 3 sesiones/día en ventanas de 5/8/11 h). Con el parcial a medio éxito, 10 XP en las opciones sin habilidad y la escala 98/72/55/42/12: paga solo de misiones ~180/día al arrancar y ~260/día avanzado, así que el día completo (contratos, paga del gremio, menos ~30 de tienda) queda en ~360 al arrancar y ~440 avanzado. En nivel 1 la nota sale S 27 · A 30 · B 30 · C 13 · F 0 % (con la opción segura). Quien elige siempre lo más seguro cobra menos (~165-175/día de misiones, nota media B-C): ir a lo seguro no es la estrategia dominante. Quien elige siempre lo más seguro llega a rango 3 en la semana 2-3; quien entrena, a rango 3 en la 2. El mejor camino llega a 10 en la semana 7.

**Paga por ruta (implementado).** Cada ruta tiene un factor que se fija al aceptar, con la duración *nominal* (un boost de velocidad no baja la paga): `factor = clamp(0,6 + 0,12·log2(horas+1) + 0,15·peligro, 0,7, 1,5)`. Con peligro 0,3: ruta de 2 h ≈ ×0,84 · 8 h ≈ ×1,03 · 1 día ≈ ×1,2 · 3 días ≈ ×1,4. Crece con el logaritmo: la ruta larga paga más en total pero menos por hora. Los capítulos de historia pagan ×1,3. La card de ruta muestra "Paga ~N" (nota A) y el resultado explica "Nota A: 72 × ruta 1,2". Lo verifica `test/progression_test.dart` (día típico 435 ±10%, hoy ~436; Aureos 1,5 ±10%, hoy ~1,43).

**Logros y títulos (implementado).** 30 logros (incluye terminar los tres arcos y encontrar 4/6/9 finales; la galería de finales permite volver a recorrer un arco sin tocar la partida) en `data/progression_content.dart` (camino, notas, gremio, oficio, historia, fortuna). Premios: Denarios de una sola vez, un título, y como mucho 1 Sello por logro con **tope de 8 Sellos en toda la partida**; nunca Aureos. Las estadísticas viven en `progression_v2`; al migrar se reconstruyen desde el historial y los logros ya cumplidos se pagan en silencio. Celebraciones: cinta de logro desde arriba y laurel a pantalla completa al subir de rango; nunca durante un evento.

**Sellos con el encargo semanal.** El Sello de "primera S de la semana" estaba en §6.1 pero no en este presupuesto: suma ~0,14/día. Con eso, nivel 10 de un camino (50 Sellos) baja de ~6 a ~5,5 semanas, todavía dentro de la meta de 5-7. La tarifa de facción (+10% en las rutas de un patrón) solo llega tras semanas de reputación y no cambia el día típico.

Sinks de referencia: curación completa 120, descanso 80, manual nivel 3 = 500 (≈ 2 días de ahorro), adelantar una misión de 2 h entera ≈ 240 (2 Denarios/min). Adelantar nunca da ganancia: la ruta de 30 min (real_04) cuesta ~60 adelantarla entera y paga 69 con S (75 con la tarifa del gremio), 50 con A y 39 con B; en promedio queda en cero. Desde 45 min, adelantar una ruta entera siempre cuesta más que su paga (auditado 2026-11-27). El Denario debe sentirse abundante para operar y justo para acelerar. Revisar estos números tras el primer playtest largo.

### 6.3 IAP (a activar con `in_app_purchase`)

El catálogo actual de la tienda ya está bien tirado, se mantiene:
- **Packs de Aureos:** $1.99→50 · $3.99→120 · $7.99→300 · $19.99→800 + 500 Denarios.
- **Starter Pack $2.99** (una compra, tras el tutorial): curación + descanso + 20 Aureos → **mejorar a:** 30 Aureos + 2.º slot de mensajero + 2 Sellos. Es el conversor principal: el 2.º mensajero es el momento "ajá" del juego paralelo.
- **Pack del Guerrero $6.99:** 2 niveles de skill + 50 Aureos.
- **Pase mensual "Ruta del César" $4.99** (Fase 4): pista gratis/premium sobre puntos de contratos completados; premium da Sellos (6-8/mes), Aureos y un título/cosmético de temporada.

Compliance: si algún paquete futuro tiene contenido aleatorio, publicar odds (política de Apple/Google).

### 6.4 Rewarded ads (AdMob, a integrar)

1. **−30 min de viaje** de una misión activa (cap 4/día) — el placement estrella. No se ofrece en el tutorial ni si faltan menos de 30 min para llegar. El 2.º anuncio del día da además **1 Aureo** (`GrantAdAureoUseCase`: 1 cada 2 anuncios, tope 1 por día).
2. **Reintentar un evento fallado** (1/misión).
3. **Doblar la paga** de una entrega (1/día).
4. **+1 contrato extra** en el tablón (1/día).

Nunca ads forzados/interstitials: rompen el pilar de respeto al tiempo casual.

---

## 7. Onboarding e introducción

Lo que ya funciona y se conserva: onboarding narrativo de 5 slides, selección de personaje (género + nombre), y las **4 pruebas de Varus** como tutorial encubierto de dificultad creciente (1→30 min).

Mejoras aprobadas:

1. **Explicar el tiempo real, explícitamente.** Tras aceptar la primera misión real (2h), una viñeta de Varus: *"El camino toma lo que toma. Cerrá los ojos si querés — yo te aviso si pasa algo."* → ahí se pide el **permiso de notificaciones con contexto narrativo** (nunca en frío al abrir la app).
2. **Tooltips de primera vez** (spotlight): Home (slots y progreso), primer evento (riesgo/skills/costo de tiempo), tienda (monedas). Uno por pantalla, descartables.
3. **Checklist "Primeros pasos"** post-tutorial (5 tareas: completá tu primera ruta real, comprá un item, subí una skill, mirá el tablón, activá las notificaciones) → recompensa final 3 Aureos + 1 Sello.
4. **Reemplazar el login falso** por modo invitado inmediato (auth real recién con backend, Fase 4). Nadie debe ver `test@test.com` en producción.

---

## 8. UX/UI y legibilidad

### Identidad (se conserva)

Navy profundo + oro/pergamino, tipografías **Fredoka** (títulos) + **Nunito** (cuerpo), botones 3D con sombra dura, acento rojo solo para peligro, fondo día/noche según hora real. La identidad funciona; el problema es de contraste, no de estilo.

### Arte y sonido

Todo se ve completo sin ilustraciones: lo que no está dibujado a mano se pinta por código, y cada ilustración que se agrega reemplaza a su respaldo sin tocar código (`ArtImage`, [CHATGPT_PROMPTS.md](CHATGPT_PROMPTS.md)).

| Pieza | Por código | Ilustración opcional |
|---|---|---|
| **Mapa de la ruta** | Italia (costas, Alpes y Apeninos, Tíber y Po, vías Appia, Aurelia y Flaminia) o el plano de Roma (Tíber, muralla serviana, siete colinas). La cámara encuadra la ruta; lo recorrido va en oro y el mensajero avanza a 60 fps. Por mar, el medallón es un barco que se mece. Miniatura en cada card de ruta. | — |
| **Escenario del evento** | 10 categorías: camino, patrulla, río, tormenta, bandidos, templo, foro, posada, puerto y Subura. El cielo sigue la hora real (amanecer, día, atardecer, noche con estrellas), tres planos con parallax lento, y lluvia, antorchas, agua, humo y nubes que se apagan con movimiento reducido. | Por categoría o por evento |
| **Mensajero** | Paenula en dos tonos, correa y bolsa, fíbula que dice el rango (hierro, bronce, plata, oro, oro con laurel) y petasos que crece con el rango (sin sombrero, fieltro, banda, alas, alas de oro). La cara sigue el estado (contento, neutro, cansado, dolorido); respira y parpadea en reposo. | — |
| **Árbol de caminos** | Cinco columnas que crecen hacia arriba: niveles 1-5 como hitos de bronce, 6-10 como sellos de cera que caen al lacrarse. Tocar una columna abre su detalle. | — |
| **Insignias** | Nota como sello de cera del color de la nota; escudo por facción (tablilla sellada, águila, laurel, daga y llave). | — |
| **Capítulos, finales y NPCs** | Capítulo: el escenario de su primer evento. NPC: la inicial en un medallón. Final: nada. | Sí, por id |

**Sonido:** 17 efectos sintetizados por `tool/gen_sfx.py` (lira por Karplus-Strong, bucina, golpes de ruido, monedas). Cada momento tiene el suyo: toque, volver, interruptor, acción negada, moneda, lluvia de monedas, sello, subida de nivel, de rango, logro, encargo semanal, evento que llega, pergamino, éxito, parcial, fallo y entrega. El audio respeta el switch de silencio del iPhone y no corta la música del jugador.

**Monedas que vuelan:** cada premio lanza monedas desde el aviso hasta su contador, que salta al recibirlas.

### Reglas de legibilidad (obligatorias)

1. **Todo texto cumple WCAG AA: contraste ≥ 4.5:1** (títulos grandes ≥ 3:1) sobre su fondo real.
2. **Fix concreto:** en `lib/presentation/theme/app_theme.dart`, `textMuted = #665544` (marrón oscuro) falla sobre los fondos navy (`bgDark #0F1E36`, `bgCard #142040`, `bgCard2 #0D1830`). Reemplazar por un tono legible que mantenga la paleta cálida, p. ej. **`#9A8F7A`** (o más claro; validar contraste). Afecta `bodySmall`, labels de stats, "Nv.X" de skills y botones "Cancelar".
3. **Hints de inputs:** hoy usan `textMuted` con opacity 0.5 — doble penalización. Los hints usan `textSecondary` sin opacity.
4. `textSecondary #AA9966` queda al límite: usarlo solo en tamaños ≥ 14 y nunca sobre imágenes sin scrim (gradiente negro 60%).
5. **Iconografía:** ✅ un solo criterio, íconos del set Material ya usado en la tienda; no quedan emojis en la UI.
6. **Performance percibida:** ✅ fondos por debajo de 500 KB c/u (JPG calidad 82 desde `tool/process_art.py`; los PNG de 8-9 MB ya no están).

---

## 9. Datos técnicos y KPIs

- **Hoy:** Flutter + Riverpod + go_router, todo local (SharedPreferences con migración de esquemas `_v2`). Sin backend.
- **Camino técnico:** la arquitectura limpia ya deja el enchufe listo — Fase 4 crea `firebase_repositories.dart` y cambia los providers (documentado en el README). Orden: notificaciones locales (sin backend) → IAP (sin backend) → Firebase (auth, perfil en la nube, contenido remoto, FCM, Analytics).
- **Analytics (v2.3):** instrumentado. 22 eventos (sesión, embudo del tutorial, loop, historia, progresión, gremio, tienda), registro local de días activos y opt-out en Ajustes. Hoy salen a consola y a un buffer que el tester copia desde Ajustes; Firebase se enchufa como un sink más. Definiciones, diccionario, embudos y umbrales de decisión: [ANALYTICS.md](ANALYTICS.md).

**KPIs objetivo (para validar el diseño):**

| Métrica | Objetivo |
|---|---|
| Retención D1 | ≥ 40% |
| Retención D7 | ≥ 20% (meta del GDD v1) |
| Retención D30 | ≥ 6% |
| Stickiness (DAU/MAU) | ≥ 20% |
| Sesiones/día (jugador activo) | ≥ 3 |
| Respuesta a push de evento en < 60 min | ≥ 50% |
| Conversión a pagador (mes 3) | 2-3% |

---

## 10. Apéndice

### Backlog heredado del GDD v1 (no ahora)

Épocas 2-6 (Medieval → Guerra Fría) con transportes y árboles propios · sistema de cartas (mazo de 10) · reputación/facciones · gremios y social · PvP de rutas · cosméticos · misiones premium. **Criterio para retomarlos:** época romana completa (15 rutas, 20 eventos) + D7 ≥ 20% + monetización activa.

### Riesgos de diseño

1. **Timers largos sin notificaciones = churn.** El jugador acepta una misión de 8h, se olvida, y al volver la encuentra congelada en un evento. Push es prerrequisito de todo lo demás; ninguna feature de retención compensa su ausencia.
2. **Auto-resolución mal calibrada** puede sentirse castigo (si es muy mala) o hacer el juego jugable-sin-jugar (si es muy buena). Parcial fijo con la opción segura es el punto de partida; ajustar con datos.
3. **Inflación de Denarios** si contratos + racha pagan de más: el "adelantar misión" (2 Denarios/min, tope 1.200) se vuelve gratis y canibaliza los ads de −30 min. Vigilar el presupuesto de §6.2.
4. **El árbol no debe trivializar los eventos** (cap +25%, el azar siempre permite fallo en riesgo alto). P2W en PvE es tolerable, pero un jugador que nunca falla se aburre y churnea.
5. **Misión "vacía"** (riesgo señalado ya en el GDD v1): una misión de 72h con pocos eventos se siente muerta. Regla: mínimo 1 evento cada 8h de misión; las misiones largas deben pagar acorde.

### Historial

- **v2.6 (2026-12-04):** las entregas tienen consecuencias. Las heridas restan a la tirada, el paquete se degrada por golpe hasta perderse (misión fallida, sin paga, −3 con el patrón) y en los capítulos de historia la nota deja marca, reputación con el Gremio, reacción del personaje y epílogo de arco (§2.1, §3.2).
- **v2.5 (2026-10-06):** profundidad narrativa (§3.1 y §3.2). Arco 2 "La Taberna del Buey" (Lucius, 5 capítulos, 14 eventos, 3 finales con premio), los tres finales del arco 1 abren algo, opciones secretas en los capítulos III-V, 9 eventos de consecuencia y opciones de facción en eventos comunes. Motor de selección de eventos con peso, memoria y eventos de una vez (con migración del mundo), historia en varios arcos y capítulo cerrado por rango en el Home.
- **v2.4 (2026-10-06):** arte y sonido (§8). Mapa de Italia y de Roma con la ruta en vivo, escenarios de evento por categoría con cielo según la hora, mensajero con capa, petasos y cara según su estado, árbol de caminos visual con sellos de cera, notas y facciones como insignias, monedas que vuelan, 17 efectos sintetizados. Los eventos guardan su id de contenido, escenario y personaje (con migración), y toda pieza acepta una ilustración que reemplaza al dibujo por código (CHATGPT_PROMPTS.md).
- **v2.3 (2026-10-06):** analytics. Diccionario de eventos y métricas de retención definidos en código, sesión con corte a los 30 min, registro local de días activos, exportación para la beta y opt-out (§9, ANALYTICS.md).
- **v2.2 (2026-10-05):** paga por ruta, 26 logros con títulos y celebraciones; reputación con escalones que abren rutas (las primeras de rango 4 y 5), tarifa de facción y cambio de contrato; encargos semanales con NPCs (§4.6-4.7).

- **v2.1 (2026-07-27):** feedback visible de todo lo que hace el jugador. Retrato del mensajero por género/slot/rango/estado en todas las pantallas; contadores de moneda animados y compartidos; pronóstico narrativo antes de decidir (con chip de riesgo, que antes no se mostraba) y desglose "por qué pasó" después; sección "lo que cambió" al entregar (reputación, diario, flags traducidos a lenguaje narrativo, título de arco, XP y fatiga); notificaciones locales completas con pantalla de Ajustes y diagnóstico; auto-resolución a los 60 min alineada al diseño; árbol con efectos numéricos.
- **v2.0 (2026-07-09):** reescritura completa desde el código real + dirección aprobada (hooks casual, árbol Caminos del Mensajero, economía de 3 recursos, guía de legibilidad). Autoría: análisis de código + diseño asistido.
- **v1.0:** `../The_Messenger_GDD_v1.docx` — visión original de 6 épocas. Archivo histórico.
