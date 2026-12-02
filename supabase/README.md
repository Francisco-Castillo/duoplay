# Supabase: migraciones, seed y pruebas

Sin CLI: los archivos se versionan aquí y se ejecutan **completos** en el SQL Editor del panel de Supabase (rol `postgres`), en este orden:

| Orden | Archivo | Qué hace | Repetible |
|---|---|---|---|
| 1 | `migrations/0001_catalogs_and_profiles.sql` | Tablas, validaciones y triggers | No (una sola vez) |
| 2 | `migrations/0002_grants_and_rls.sql` | Privilegios y políticas RLS | No (una sola vez) |
| 3 | `seed/0001_catalogs.sql` | Idiomas y países iniciales | Sí (idempotente) |
| 4 | `tests/0001_rls_profiles.sql` | Pruebas de seguridad | Sí |

Las migraciones numeradas no se editan una vez aplicadas: cualquier cambio va en una migración nueva.

## Pruebas

`tests/*.sql` termina **siempre** con un error intencional que revierte los datos de prueba. Un `RESULTADO OK: …` indica que todo pasó; `FALLÓ: …` indica la prueba que falló. Los mensajes esperados están en inglés, como en Supabase.

## Reglas para migraciones futuras

- Toda tabla de `public` activa RLS en su propia migración (una prueba lo verifica).
- Supabase otorga privilegios amplios a `anon` y `authenticated` sobre las tablas nuevas: se revocan y se concede solo lo necesario.
- Funciones internas en el esquema `private`; las `SECURITY DEFINER` fijan `search_path = ''`, no reciben `user_id` y retiran `EXECUTE` a `public`.
- Ningún secreto en estos archivos.
