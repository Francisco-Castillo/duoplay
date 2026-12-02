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
- Lectura del perfil de la pareja (etapa 3).
