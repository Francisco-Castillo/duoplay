# Modelo de datos implementado (etapa 1)

Fuente de verdad: `supabase/migrations/`. Este documento resume lo aplicado en el proyecto `duoplay-dev`.

## Tablas

| Tabla | Columnas | Reglas |
|---|---|---|
| `languages` | `code` (PK, 2–3 letras minúsculas), `is_ui_supported` | Catálogo. `es` y `pl` tienen interfaz; `en` y `de` solo sirven como idioma nativo o de aprendizaje |
| `countries` | `code` (PK, ISO alfa-2), `default_locale` → `languages`, `default_timezone` | Catálogo. La zona es solo una sugerencia y debe ser IANA válida (trigger). Países iniciales: AR, PL, ES, MX, UY, CL, DE, GB, US |
| `profiles` | `id` (PK → `auth.users`), `display_name` (1–40, sin espacios en los extremos), `avatar_key` (formato `^[a-z0-9_-]{1,32}$`), `country_code`, `ui_language` (debe ser `is_ui_supported`), `native_language`, `learning_language`, `timezone` (IANA válida), `created_at`, `updated_at` | Sin XP ni nivel. Perfil creado por trigger al registrarse un usuario |

Agregar un país o idioma es insertar una fila: ninguna lógica del frontend depende de códigos concretos.

## Permisos (dos capas independientes)

| Rol | `languages`, `countries` | `profiles` |
|---|---|---|
| `anon` | SELECT | Sin acceso |
| `authenticated` | SELECT | SELECT y UPDATE solo de su propia fila (RLS); UPDATE solo en 7 columnas (privilegios por columna); sin INSERT ni DELETE |

Políticas: `languages_read`, `countries_read`, `profiles_select_own`, `profiles_update_own`. Una prueba exige que no existan otras.

## Funciones internas (esquema `private`, sin acceso de clientes)

`is_valid_timezone`, `validate_country`, `validate_profile`, `touch_updated_at`, `handle_new_user` (saneamiento de metadatos de registro: nunca hace fallar el alta).

## Pendiente de diseño

- **Eliminación y anonimización de cuentas.** `profiles.id` usa `ON DELETE CASCADE` de forma provisoria. Se resolverá junto con parejas, partidas e historial, sin definir aún una política de retención.

## Retos diarios (etapa 4, migración 0005)

| Tabla | Contenido | Reglas |
|---|---|---|
| `challenges` | Catálogo: `id` (`categoría-NN`), `category` (`connection`, `culture`, `language`), `xp_reward` (1–100), `is_active`, `title_es/pl`, `body_es/pl` | Solo lectura para `authenticated`. Un reto se retira con `is_active = false`, nunca se borra |
| `couple_challenges` | Reto asignado a una pareja: `couple_id`, `challenge_id`, `local_date`, `created_at`, `expires_at`, `bonus_xp` | Solo lectura para integrantes (también de parejas archivadas). Solo parejas activas reciben retos. Inmutable salvo `bonus_xp` (una vez). No se borra |
| `challenge_completions` | `couple_challenge_id`, `couple_id`, `user_id`, `completed_at`, `xp_awarded` | Una por persona y reto. FK compuestas: solo integrantes de esa pareja. No se modifica ni se borra |

**Funciones** (únicas vías de escritura, identidad desde `auth.uid()`, solo `authenticated`):
`get_today_challenge()` asigna (idempotente) o devuelve el reto vigente; `complete_today_challenge()` registra la completación y el bono; `get_progress()` devuelve `{my_xp, couple_xp}`.

**Reglas:**
- Un reto por pareja y día. El día es el de `couples.timezone`; `expires_at` es la medianoche local de ese momento. Cambiar la zona horaria no altera el reto vigente. `local_date` no es única (un mismo día local puede repetirse tras cambiar de zona).
- Asignación determinista por pareja y fecha, evitando los últimos 7 retos de la pareja. Sin cron: el día se abre cuando alguien lo consulta.
- Completar es confirmación manual. Cada persona recibe `xp_reward`; cuando completan las dos, la pareja suma un bono de `xp_reward / 2` (entero).
- XP: única fuente de verdad = lo registrado. Individual = suma de `xp_awarded` de la persona (incluye parejas archivadas, sin el bono). Pareja = `xp_awarded` de ambas + bonos; deja de existir al archivarse.
- Sin rachas ni castigos: un reto vencido solo deja de estar disponible.
- El nivel se calcula en el cliente con `levelProgress()` (100 XP por nivel, regla provisoria).

## Partidas y "Preguntas de pareja" (etapa 5, migración 0006)

La base de partidas es **genérica** (sirve a todos los juegos y a ambos modos); lo específico de este juego va en tablas `question_*`.

| Tabla | Contenido | Reglas |
|---|---|---|
| `game_sessions` | `couple_id`, `game_type`, `mode` (`async` / `simultaneous`), `status` (`in_progress`, `completed`, `abandoned`), `created_by`, `ended_at` | Índice único parcial: una partida en curso por pareja y juego. Nace en curso, solo en parejas activas; pasa a completada o abandonada una vez. No se borra |
| `game_participants` | `session_id`, `couple_id`, `user_id`, `xp_awarded` | Las dos personas de la pareja. El XP se fija una sola vez y solo al completar |
| `question_bank` | Catálogo: `id` (`q-NNN`), `text_es`, `text_pl`, `is_active` | Lectura para `authenticated`. Una pregunta se retira con `is_active = false` |
| `session_questions` | Las 5 preguntas de la partida y su `position` | Inmutable |
| `question_answers` | `session_id`, `position`, `user_id`, `answer` (1–500, sin espacios en los extremos) | Una por persona y pregunta; inmutable. FK compuestas: solo participantes |

**Funciones** (únicas vías de escritura, identidad desde `auth.uid()`): `start_game_session(game_type, mode)`, `submit_answer(session_id, position, answer)`, `abandon_game_session(session_id)`. `get_progress()` (reemplazada) suma también el XP de los juegos.

**Reglas:**
- Solo `couple-questions` se puede iniciar, en modo `async` o `simultaneous` (ver la sección siguiente).
- 5 preguntas por partida, elegidas de forma determinista por pareja y número de partida, evitando las 20 más recientes de esa pareja.
- **Visibilidad (RLS):** de `question_answers` ves las tuyas y, de la otra persona, solo las de preguntas que ya respondiste (`policy_helpers.has_answered` en 0006; reemplazada por `can_see_answer` en 0007). Quien no es de la pareja no ve nada.
- Al responder las dos personas todas las preguntas, la partida se completa y cada una recibe 20 XP. Sin XP parcial. Abandonar no tiene penalización ni XP. Un trigger impide completar una partida sin todas las respuestas.
- Una pareja archivada conserva sus partidas como historial de solo lectura. El XP individual se conserva; el de la pareja deja de existir.

## Modo simultáneo de "Preguntas de pareja" (etapa 5, incremento 2, migración 0007)

Las mismas 5 preguntas, jugadas a la vez, pregunta por pregunta.

- **Estados:** `game_sessions.status` pasa a `lobby` (sala de espera) → `in_progress` → `completed` / `abandoned`. Una sola partida abierta (sala o en curso) por pareja y juego.
- **Columnas nuevas en `game_sessions`:** `time_limit_seconds` (15–600 o `null` = sin límite), `started_at`, `current_round`, `round_deadline`. En `game_participants`: `ready_for` (1 = listo para empezar; `r + 1` = listo para seguir tras la ronda `r`).
- **Funciones:** `start_game_session(game_type, mode, time_limit_seconds default null)` (la sala nace con quien invita ya lista), `mark_ready(session_id)` (empieza la partida o avanza de ronda cuando ambas personas están listas; en la última ronda completa y da 20 XP a cada una), `get_server_time()` (para la cuenta regresiva). `submit_answer` y `abandon_game_session` se adaptan al modo. Errores nuevos: `wrong_round`, `round_closed`, `round_not_closed`, `invalid_time_limit`.
- **Cierre de ronda:** cuando ambas respondieron o pasó `round_deadline` + 3 s de tolerancia. Se evalúa de forma perezosa al leer o escribir (sin cron). Una pregunta sin responder por falta de tiempo se salta sin penalización; el XP final es 20 para cada una aunque alguien haya agotado el tiempo.
- **Visibilidad (RLS):** `policy_helpers.can_see_answer`: ves tus respuestas; las de la otra persona, solo cuando la partida está completada, o (en simultáneo) la ronda ya cerró o es pasada, o (en asíncrono) ya respondiste esa pregunta.
- **Realtime:** `game_sessions`, `game_participants` y `question_answers` se añaden a la publicación `supabase_realtime`. El cliente usa los avisos solo como señal de "vuelve a leer"; la lectura (con RLS) es la fuente de verdad. Hay lectura periódica de respaldo cada 10 s.

## Juego "Cultura" (etapa 5, incremento 3, migración 0008)

Cinco preguntas de opción múltiple sobre la cultura de los países de la pareja. Reutiliza las partidas, los dos modos, el XP y Realtime; solo cambia el contenido y la corrección.

- **`question_bank`** gana `game_type` (`couple-questions` / `culture-quiz`), `kind` (`open` / `choice`) y `country_code` (de qué país trata la pregunta; FK a `countries`). Los ids de cultura son `c-NNN`; los de pareja siguen siendo `q-NNN`.
- **`question_options`**: 4 opciones por pregunta (`position` 1 a 4, texto es y pl). Lectura para `authenticated`.
- **`question_keys`** (**privada**): `correct_position` y la explicación (es y pl). RLS activada, sin políticas y sin ningún permiso para clientes: solo la lee `get_culture_results`.
- **La respuesta** de una pregunta de opción múltiple se guarda en `question_answers.answer` como el número de la opción (`"1"` a `"4"`). `submit_answer` (error `invalid_option`) y un guarda de la base comprueban que sea una opción de esa pregunta.
- **Selección de las 5 preguntas** (`private.pick_questions`): parejas internacionales alternan los países de ambas personas; nacionales usan solo su país; si a esos países les faltan preguntas, se completa con otros. Se evitan las 20 más recientes de ese juego. Agregar un país es agregar preguntas con su `country_code`.
- **`get_culture_results(session_id)`** devuelve `{questions: [{position, correct_position, explanation_es, explanation_pl, correct_user_ids}], correct_total, answers_total}` solo de las preguntas ya resueltas para quien la llama: en asíncrono, las que ya respondió; en simultáneo, las rondas cerradas o pasadas; con la partida completada, todas. Es de solo lectura y sirve también a parejas archivadas.
- **XP:** 20 por persona al completar, igual que "Preguntas de pareja". No hay XP por acierto; el resultado compartido ("acertaron X de Y") es informativo.
- Una pareja puede tener abiertas a la vez una partida de cada juego.
- `guard_game_session_update` (0007) solo permitía completar partidas de `couple-questions`; 0008 lo generaliza a todos los juegos.

## Logros y estadísticas (etapa 6, incremento 1, migración 0009)

- **`achievements`** (catálogo, datos): `code`, `scope` (`individual` / `couple`), `metric`, `threshold`, textos es y pl. Agregar un logro es un INSERT con una métrica existente. Una restricción liga cada métrica a su tipo.
  - Métricas individuales: `challenges_completed`, `games_completed`, `answers_written`, `culture_correct`.
  - Métricas de pareja: `shared_challenges`, `couple_games_completed`, `couple_culture_correct`, `games_both_modes`.
- **`achievement_unlocks`**: quién lo desbloqueó (`user_id` o `couple_id`, uno solo según el tipo) y `unlocked_at`. Inmutable (un trigger impide modificar y borrar), con índices únicos: un logro se desbloquea una sola vez por persona o por pareja, aunque dos llamadas coincidan. Los logros **no dan XP**: el XP mantiene una sola fuente (`get_progress`).
- **`get_achievements()`** calcula las métricas desde los datos reales, desbloquea lo que corresponda (idempotente) y devuelve el estado de cada logro activo (`progress`, `unlocked`, `unlocked_at`, `newly_unlocked`) y la lista `newly`. Los logros de pareja solo aparecen con pareja activa. El desbloqueo es perezoso: ocurre al llamarla, no dentro de las funciones de retos ni de juegos.
- **`get_stats()`** devuelve `{personal, couple}` (`couple` es null sin pareja activa). Solo lectura.
- **Cultura:** las estadísticas cuentan solo partidas **completadas**: de lo contrario el número de aciertos revelaría la respuesta correcta de preguntas aún sin revelar.
- **Visibilidad (RLS):** los logros individuales los ven la persona y su pareja vigente; los de pareja, quienes la integran (también archivada: es historial). Los clientes solo tienen SELECT.
- **Sin rachas, vencimientos ni ranking entre las dos personas.**
- **Para `delete_my_account()`:** `achievement_unlocks.user_id` es una FK nueva hacia `profiles` que esa función deberá tratar (la prueba 0003 lo controla).

## Escape room (etapa 7, incremento 1, migración 0010)

Juego cooperativo `escape-room`. Modo asíncrono desde 0010; modo simultáneo desde 0011 (ver abajo).

- **Contenido (privado, sin permisos para clientes):** `escape_rooms` (título e introducción es/pl) y `escape_puzzles` (por sala, `position`; pistas A y B, ayuda, solución, explicación y `accepted`, las respuestas aceptadas). Un trigger normaliza `accepted` con `private.normalize_answer` (minúsculas, sin acentos —también polacos— ni signos ni espacios) y rechaza respuestas vacías. Agregar una sala es un INSERT.
- **Estado (SELECT para miembros de la pareja por RLS; escritura solo por funciones):** `escape_sessions` (partida ↔ sala), `escape_progress` (acertijo terminado, `via` = `solved` / `revealed`), `escape_hints` (ayuda pedida; el texto sale de `escape_puzzles`), `escape_attempts` y `escape_notes`. Historial inmutable: update y delete bloqueados por trigger, incluso para `postgres`.
- **Orden y reparto de pistas:** los acertijos se resuelven en orden (un trigger impide progreso, ayuda o intentos fuera del acertijo vigente). La pista A es de quien ocupa el `slot` 1 de la pareja y la B del `slot` 2. Nadie ve la pista de la otra persona hasta terminar el acertijo.
- **`get_escape_state(session)`** es lo único que entrega contenido: acertijos terminados con todo el detalle, el vigente con solo la pista propia (y la ayuda si fue pedida) y nada de los futuros. Una partida abandonada no revela el vigente. Sirve también al historial.
- **Acciones:** `submit_escape_attempt` (sin límite de intentos ni castigo), `request_escape_hint` (una por acertijo, idempotente), `reveal_escape_solution` (avanza sin castigo) y `send_escape_note` (hasta 50 de 200 caracteres). Errores propios: `session_not_open`, `wrong_puzzle`, `invalid_answer`, `invalid_note`, `too_many_notes`, `no_rooms_available`.
- **Completar:** al terminar el último acertijo (resuelto o revelado) la partida se completa y cada persona recibe 20 XP, como en los otros juegos; el guarda de `game_sessions` exige todos los acertijos terminados. La sala se elige por pareja: la menos jugada, con orden estable.
- **Concurrencia:** todas las acciones bloquean perfil → pareja → partida; una segunda llamada sobre un acertijo ya terminado recibe `wrong_puzzle` (o `session_not_open` si la partida se completó).
- **Realtime:** `escape_progress`, `escape_hints`, `escape_attempts` y `escape_notes` se publican (condicional); el contenido no.
- **Pendiente:** revisión nativa de los textos del seed.

### Escape room simultáneo (etapa 7, incremento 3, migración 0011)

- **Invitar y unirse:** `start_game_session('escape-room', 'simultaneous', tiempo)` deja la sala en `lobby` con quien invita lista; la otra persona se une con `mark_ready`. Con las dos listas pasa a `in_progress` (`started_at`, `current_round = 1`). Cualquiera puede cancelar con `abandon_game_session`, sin XP.
- **Sin acertijos en la sala de espera:** `get_escape_state` devuelve cero acertijos mientras la sala está en `lobby`; intentos, ayuda, revelar y notas responden `session_not_open`.
- **Tiempo objetivo suave:** `time_limit_seconds` es una meta para toda la sala (300 a 3600 s; en los juegos de preguntas sigue siendo por pregunta, 15 a 600 s) y `round_deadline` guarda la meta (`goal_at` en el estado). Vencerla no cierra la sala ni quita XP: solo lo muestra la pantalla. Sin tiempo, `goal_at` es nulo.
- **Sin rondas:** `mark_ready` responde `session_not_open` para una sala de escape ya empezada; la ronda no avanza (el guarda lo impide).
- **Jugar y completar:** idéntico al modo asíncrono (mismo bloqueo perfil → pareja → partida); 20 XP por persona al terminar.

## Eliminación de cuenta (etapa 8, incremento 1, migración 0012)

`delete_my_account()` (sin argumentos; la identidad sale de `auth.uid()`; irreversible) aplica el diseño de "lápida anonimizada" previsto en 0003:

- **Pareja:** pendiente → se cancela (se borra); activa → se archiva, como `leave_couple`. La otra persona queda libre y conserva el historial.
- **Perfil:** queda como lápida de solo lectura: `display_name = '—'` (la interfaz mostrará "cuenta eliminada" por i18n), sin avatar, país ni idiomas, zona UTC y `deleted_at`. Las FK hacia `profiles` (`couple_members`, `couples.created_by/ended_by`, `game_sessions.created_by`, `achievement_unlocks`, `join_attempts` y las de participantes y respuestas) se siguen cumpliendo, así que nada se rompe.
- **Se borran:** los `join_attempts` de la persona y su usuario de `auth.users` (el correo queda libre y las sesiones caen).
- **Contenido compartido conservado:** respuestas, notas, intentos de escape room y logros quedan atribuidos a la lápida. Es parte del historial inmutable de la pareja y, sin nombre ni cuenta, no identifica a nadie. Borrar ese texto libre exigiría una excepción en los guardas de inmutabilidad y se descartó.
- **Un token vigente no sirve:** hasta que expire (hasta una hora), toda función pública responde `not_authenticated` a un perfil eliminado, `is_couple_member` (las políticas de lectura) lo ignora, `get_culture_results` y `get_escape_state` también lo rechazan, y un guarda impide modificar una lápida (ni el rol `postgres` puede revivirla). La prueba 0012 comprueba que la lista de funciones públicas esté cubierta: una función nueva obliga a revisarla.
- **Archivar no muestra nombres:** tras archivar, nadie ve el perfil del otro (`is_current_partner`), así que ninguna pantalla muestra hoy la lápida. Una futura pantalla de historial mostrará "cuenta eliminada" por i18n.
- **Qué no incluye:** exportar los datos antes de borrar (portabilidad).

