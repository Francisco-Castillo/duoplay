# Supabase: migraciones, seed y pruebas

Sin CLI: los archivos se versionan aquí y se ejecutan **completos** en el SQL Editor del panel de Supabase (rol `postgres`), en este orden:

| Orden | Archivo | Qué hace | Repetible |
|---|---|---|---|
| 1 | `migrations/0001_catalogs_and_profiles.sql` | Tablas, validaciones y triggers | No (una sola vez) |
| 2 | `migrations/0002_grants_and_rls.sql` | Privilegios y políticas RLS | No (una sola vez) |
| 3 | `seed/0001_catalogs.sql` | Idiomas y países iniciales | Sí (idempotente) |
| 4 | `tests/0001_rls_profiles.sql` | Pruebas de seguridad (etapa 1) | Sí |
| 5 | `migrations/0003_couples_schema_and_rls.sql` | Parejas: tablas, integridad, RLS; prepara la eliminación de cuentas | No (una sola vez) |
| 6 | `tests/0003_couples_schema_rls.sql` | Pruebas de parejas y aislamiento (etapa 3) | Sí |
| 7 | `migrations/0004_couple_functions.sql` | Funciones de parejas: create_couple, join_couple, regenerate_invite, update_couple_timezone, leave_couple | No (una sola vez) |
| 8 | `tests/0004_couples_functions.sql` | Pruebas de las funciones | Sí |
| 9 | `migrations/0005_daily_challenges.sql` | Retos diarios: tablas `challenges`, `couple_challenges`, `challenge_completions`, RLS y funciones `get_today_challenge`, `complete_today_challenge`, `get_progress` | No (una sola vez) |
| 10 | `seed/0002_challenges.sql` | 15 retos iniciales (5 por categoría, es y pl) | Sí (idempotente) |
| 11 | `tests/0005_daily_challenges.sql` | Pruebas de retos, XP, RLS y guardas de historial | Sí |
| 12 | `migrations/0006_couple_questions_game.sql` | Partidas (`game_sessions`, `game_participants`) y "Preguntas de pareja" (`question_bank`, `session_questions`, `question_answers`), funciones `start_game_session`, `submit_answer`, `abandon_game_session`; `get_progress` suma el XP de los juegos | No (una sola vez) |
| 13 | `seed/0003_question_bank.sql` | 24 preguntas iniciales (es y pl) | Sí (idempotente) |
| 14 | `tests/0006_couple_questions_game.sql` | Pruebas del juego: RLS y visibilidad de respuestas, XP, abandono, guardas | Sí |
| 15 | `migrations/0007_simultaneous_mode.sql` | Modo simultáneo: sala de espera, rondas con límite de tiempo, `mark_ready`, `get_server_time`, `start_game_session` con límite, visibilidad por ronda (`policy_helpers.can_see_answer`) y publicación Realtime | No (una sola vez) |
| 16 | `tests/0007_simultaneous_mode.sql` | Pruebas del modo simultáneo: ciclo completo, tiempo, visibilidad de respuestas, XP, guardas | Sí |
| 17 | `migrations/0008_culture_quiz.sql` | Juego "Cultura": `question_options`, `question_keys` (privada), país y formato en `question_bank`, `get_culture_results`; `start_game_session`, `submit_answer` y `pick_questions` aceptan el nuevo juego | No (una sola vez) |
| 18 | `seed/0004_culture_questions.sql` | 30 preguntas de cultura (15 AR, 15 PL) con opciones, respuesta correcta y explicación (es y pl) | Sí (idempotente) |
| 19 | `tests/0008_culture_quiz.sql` | Pruebas de Cultura: claves protegidas, selección por países, respuesta correcta según modo, XP, archivada | Sí |
| 20 | `migrations/0009_achievements_stats.sql` | Logros (`achievements`, `achievement_unlocks`) y estadísticas: funciones `get_achievements` y `get_stats` | No (una sola vez) |
| 21 | `seed/0005_achievements.sql` | 14 logros iniciales (8 individuales y 6 de pareja, es y pl) | Sí (idempotente) |
| 22 | `tests/0009_achievements_stats.sql` | Pruebas de logros: desbloqueo, progreso, estadísticas, RLS, guardas, archivada | Sí |
| 23 | `migrations/0010_escape_room.sql` | Juego "Escape room" (cooperativo, asíncrono): salas y acertijos (privados), estado de la partida, `get_escape_state`, `submit_escape_attempt`, `request_escape_hint`, `reveal_escape_solution`, `send_escape_note`; reemplaza `start_game_session` y el guarda de `game_sessions` | No (una sola vez) |
| 24 | `seed/0006_escape_rooms.sql` | 2 salas de 5 acertijos (es y pl), con pistas A/B, ayuda, solución y respuestas aceptadas | Sí (una sola vez; repetirla falla por clave duplicada) |
| 25 | `tests/0010_escape_room.sql` | Pruebas de escape room: contenido protegido, qué ve cada persona, intentos, ayuda, notas, completar, guardas, archivada | Sí |
| 26 | `migrations/0011_escape_room_simultaneous.sql` | Escape room simultáneo: sala de espera, "listo" y tiempo objetivo suave; reemplaza `start_game_session`, `mark_ready` y `get_escape_state`; amplía el tope de `time_limit_seconds` a 3600 s | No (una sola vez) |
| 27 | `tests/0011_escape_room_simultaneous.sql` | Pruebas del escape room simultáneo: rangos de tiempo, sala de espera sin acertijos, inicio, meta vencida sin consecuencias, cancelar, guardas | Sí |
| 28 | `migrations/0012_delete_my_account.sql` | `delete_my_account()` (lápida anonimizada: archiva o cancela la pareja, anonimiza el perfil y borra el usuario de Auth); guarda de perfiles eliminados; las políticas y las funciones de lectura de historial rechazan a una cuenta eliminada | No (una sola vez) |
| 29 | `tests/0012_delete_my_account.sql` | Pruebas de eliminación: con pareja activa, pendiente y sin pareja, historial intacto, token vigente inútil, lápida de solo lectura. **Borra usuarios de `auth.users` dentro de la transacción (se revierte)**: confirma que el permiso existe en tu proyecto | Sí |

Las migraciones numeradas no se editan una vez aplicadas: cualquier cambio va en una migración nueva.

## Pruebas

`tests/*.sql` termina **siempre** con un error intencional que revierte los datos de prueba. Un `RESULTADO OK: …` indica que todo pasó; `FALLÓ: …` indica la prueba que falló. Los mensajes esperados están en inglés, como en Supabase.

## Reglas para migraciones futuras

- Toda tabla de `public` activa RLS en su propia migración (una prueba lo verifica).
- Supabase otorga privilegios amplios a `anon` y `authenticated` sobre las tablas nuevas: se revocan y se concede solo lo necesario.
- Funciones internas en el esquema `private`; las `SECURITY DEFINER` fijan `search_path = ''`, no reciben `user_id` y retiran `EXECUTE` a `public`.
- Ningún secreto en estos archivos.

## Pruebas de concurrencia (solo local)

`tests/concurrency/run.sh` lanza sesiones simultáneas reales contra un **PostgreSQL local descartable** (no se ejecuta en
Supabase): crea su propia base con un stub mínimo de Supabase, aplica las migraciones y la elimina al terminar.
Cubre las carreras que un script SQL único no puede reproducir (mismo código usado a la vez, doble creación,
fuerza bruta en paralelo, cancelar frente a unirse, archivar simultáneo, abrir y completar el reto del día a la vez, iniciar una partida y enviar la última respuesta a la vez; en escape room, resolver el mismo acertijo y el último acertijo a la vez, y en modo simultáneo, "listo" a la vez, unirse frente a cancelar y el último acertijo; eliminar la cuenta dos veces a la vez y frente a una acción de la pareja; en modo simultáneo: ambos listos, ambos responden, ambos continúan, terminar la última ronda y continuar frente a abandonar; en Cultura: la última respuesta a la vez; en logros: pedir los logros a la vez).

    PGHOST=127.0.0.1 PGPORT=5544 PGUSER=postgres supabase/tests/concurrency/run.sh
