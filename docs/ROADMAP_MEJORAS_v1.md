# CURSUS — Roadmap de mejoras v1

Complementa al [GDD_MASTER_v2.md](GDD_MASTER_v2.md). Fases ordenadas por dependencia: cada una desbloquea la siguiente. Estimaciones para un dev solo, tiempo parcial.

---

## Fase 0 — Saneamiento y quick wins (≈1 semana)

*Arregla la primera impresión y elimina riesgos. No depende de nada.*

| # | Tarea | Detalle |
|---|---|---|
| 0.1 | **Borrar clave VPN del repo** | Eliminar `lib/presentation/widgets/[Interface]` (config WireGuard con PrivateKey real). **Rotar esa clave en el servidor VPN** — considerarla comprometida. Si el proyecto pasa a git, verificar que no quede en el historial. |
| 0.2 | Borrar `lib/presentation/widgets/Untitled-4.json` | 71 KB de datos de otro proyecto (ClashOfWarriors), sin uso. |
| 0.3 | **Fix de legibilidad** | `app_theme.dart`: `textMuted #665544` → tono legible sobre navy (≥4.5:1, ej. `#9A8F7A` o más claro). Quitar `opacity 0.5` de los hints (usar `textSecondary`). Revisar botones "Cancelar" de diálogos. |
| 0.4 | ~~Comprimir fondos~~ ✅ | Los PNG de 8-9 MB ya no existen: el cielo y los escenarios se dibujan por código y las ilustraciones son JPG calidad 82 (`tool/process_art.py`), de 300-430 KB cada uno. `assets/art` pesa 15 MB en total (auditado 2026-11-27). |
| 0.5 | ~~Unificar iconografía~~ ✅ | Ya no quedan emojis en `lib/presentation` ni en los ARB: todo son íconos Material (auditado 2026-11-27). |
| 0.6 | Publicar GDD | Este par de documentos + nota en README. ✔ hecho en esta pasada. |

## Fase 1 — El hook: que el juego te busque (≈2-3 semanas)

*Pilar 2. **Fase cerrada** (auditada 2026-11-27): 1.1-1.3 hechos el 2026-07-27; 1.4-1.6 ya estaban en código.*

| # | Tarea | Detalle |
|---|---|---|
| 1.1 | ✅ **Notificaciones locales** | `flutter_local_notifications`. Programar al aceptar misión: una por cada `triggersAt` de evento + una al deadline ("entrega lista"). Reprogramar en cada resolución (los eventos corren el deadline). Triggers extra: ocioso >2h, contratos por vencer. Reglas: máx 4/día, silencio 22-08h, opt-out en ajustes. |
| 1.2 | ✅ Permiso con contexto narrativo | Pedir permiso tras aceptar la primera misión real, con viñeta de Varus (GDD §7). |
| 1.3 | ✅ **Auto-resolución de eventos** | 60 min sin respuesta → opción de menor riesgo, resultado parcial fijo, narrativa propia ("actuaste por instinto"). Evita misiones congeladas para siempre. |
| 1.4 | ✅ **Contratos del día** | Tablón del gremio: 3 diarias de un pool (~10 plantillas), reset a medianoche. Recompensas Denarios + 1 Sello en la 3.ª. Persistencia local. *Hecho: 11 plantillas en 3 pools (`guild.dart`), el 3.º siempre da 1 Sello, más un cambio de contrato gratis por día.* |
| 1.5 | ✅ **Paga del gremio** | Login diario con racha de 7 días (30→…→2 Aureos + 1 Sello), diálogo al abrir. *Hecho: `dailyPaySchedule`; el día 7 suma 100 Denarios. Perder un día vuelve al día 1.* |
| 1.6 | ✅ Introducir **Sellos del Gremio** | Campo nuevo en `Messenger`, faucets de 1.4/1.5, aún sin sink (el sink llega con el árbol en Fase 3). Mostrar en perfil. *Hecho: se ven en el encabezado del Home, la tienda y el árbol; no en la pantalla de perfil (no hace falta: el Home los muestra siempre).* |

**Criterio de salida:** un jugador que instala el lunes recibe pushes útiles toda la semana y tiene motivo para abrir la app cada día (contratos + racha).

## Fase 2 — Contenido y narrativa (≈3-4 semanas)

| # | Tarea | Detalle |
|---|---|---|
| 2.1 | ✅ Prosa específica por opción | Textos de éxito/parcial/fallo por opción (como el tutorial). Elimina la narrativa genérica. |
| 2.2 | ✅ +12 rutas, +15 eventos | Duraciones variadas (30 min-72h), regla "1 evento cada 8h mínimo". Incluir 1-2 arcos de personaje (cadenas de misiones de Claudius/Lucius) gateados por rank. *Hecho: 25 rutas y 60 eventos; arcos de Claudius, Lucius y la Legión gateados por rank; la regla de 8 h la traba `content_validator_test.dart`.* |
| 2.3 | **Migrar contenido a JSON** | `game_content.dart` → assets JSON versionados + loader. Prepara edición sin recompilar y contenido remoto futuro. *Pendiente: el contenido sigue en `lib/data/*.dart`; solo la traducción al inglés es JSON. Ya existe la interfaz `GameContentCatalog`.* |
| 2.4 | ✅ Tooltips de onboarding + checklist "Primeros pasos" | GDD §7. Spotlight de primera vez en Home/Evento/Tienda; checklist de 5 tareas con recompensa (3 Aureos + 1 Sello). *Hecho: `primeros_pasos.dart`. Los tips son diálogos de primera vez, no un spotlight anclado.* |

## Fase 3 — Árbol y monetización (≈4-6 semanas)

| # | Tarea | Detalle |
|---|---|---|
| 3.1 | ✅ **Árbol "Caminos del Mensajero"** | Pantalla nueva: 5 caminos × 10 nodos con nombre/efecto. Niveles 1-5 = comportamiento actual renombrado; 6-10 = perks pasivos (GDD §5.2) con costo XP + Sellos (2/4/8/14/22). Cap +25%; revisar banda de azar de `_calculateOutcome`. |
| 3.2 | ✅ **IAP real** | `in_app_purchase`: packs de Aureos existentes + Starter Pack mejorado (30 Aureos + 2.º slot + 2 Sellos). Reemplaza el paywall dummy de `shop_screen.dart:851`. Restauración de compras, recibos. *Hecho con `IapService` y un registro de transacciones contra cobros dobles. Todo se vende como consumible; `restore()` existe pero ninguna pantalla lo llama. Falta cargar los productos en las tiendas.* |
| 3.3 | **Rewarded ads** | AdMob: −30 min de viaje (cap 4/día), reintento de evento, doblar paga, contrato extra. *Parcial: solo está el −30 min de viaje (tope 4/día por Remote Config, 1 Aureo por 2 anuncios). Faltan reintento, doblar paga y contrato extra. IDs de prueba.* |
| 3.4 | ✅ Sellos en tienda | 1 Sello = 15 Aureos; pack 10 = 120. |

**Criterio de salida:** existe un ciclo económico completo (jugar → Sellos lentos / pagar → Sellos rápidos → árbol → jugar mejor) y el juego genera ingresos reales.

## Fase 4 — Backend y live-ops (continuo)

| # | Tarea | Detalle |
|---|---|---|
| 4.1 | Firebase (parcial) | Auth real (invitado/Google/Apple, adiós `test@test.com`), perfil en la nube (`firebase_repositories.dart` según el plan del README), Analytics con los KPIs del GDD §9, FCM. *Hecho: invitado anónimo, guardado en Firestore, Analytics, Crashlytics y Remote Config. Google y Apple están programados pero apagados; no hay FCM (los avisos son locales).* |
| 4.2 | Contenido remoto | Los JSON de la Fase 2 servidos/actualizados desde backend; habilita eventos de temporada sin release. |
| 4.3 | Pase mensual "Ruta del César" $4.99 | Pista gratis/premium sobre puntos de contratos. |
| 4.4 | Eventos de temporada | Semanas temáticas (ej. "Idus de Marzo": rutas especiales, paga doble de Sellos). |
| 4.5 | Época 2 (Medieval) | Solo si: 15+ rutas romanas, D7 ≥ 20%, monetización activa. |

---

## Reglas transversales

- **Ninguna feature nueva puede violar la legibilidad WCAG AA** (GDD §8) ni requerir sesiones > 3 min (pilar 3).
- Cada fase termina con un playtest propio de 3+ días con notificaciones reales antes de pasar a la siguiente.
- Actualizar el GDD_MASTER al cerrar cada fase (es un documento vivo: si el código y el GDD difieren, uno de los dos está mal).

---

## Pendiente inmediato (2026-07-27)

1. **Validar las notificaciones en el iPhone físico.** El código y la configuración nativa están; falta la prueba de campo: aceptar una misión corta, cerrar la app por completo y confirmar que llega el aviso. La pantalla de Ajustes tiene un panel de diagnóstico (permiso, cola de avisos con su hora, disparo de prueba a 10 segundos) hecho justamente para eso; solo aparece en builds de debug (`flutter run` en el iPhone).
2. ~~Comprimir los fondos PNG de 8-9 MB (tarea 0.4)~~ — hecho: ya no hay PNG pesados (ver 0.4).

> Las tareas 0.1 y 0.2 (clave de WireGuard y `Untitled-4.json`) ya no aplican: los archivos no están en el repo. **Si esa clave privada llegó a estar versionada alguna vez, sigue habiendo que rotarla en el servidor VPN** — borrar el archivo no la desactiva.
