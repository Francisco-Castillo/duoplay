-- 0002: privilegios mínimos y políticas RLS para languages, countries y profiles.
-- Requiere 0001. Ejecutar completa, una sola vez, en el SQL Editor (rol postgres).
--
-- Dos capas independientes, ambas obligatorias:
--   1) PRIVILEGIOS (GRANT/REVOKE): qué operaciones y qué COLUMNAS puede usar un rol. Si falta el
--      privilegio, la sentencia falla con "permission denied" (SQLSTATE 42501).
--   2) RLS (políticas): qué FILAS ve o modifica cada rol. Una fila fuera de política NO produce error
--      en SELECT/UPDATE/DELETE (simplemente no existe para ese rol: 0 filas); en INSERT o en
--      WITH CHECK sí falla con "violates row-level security policy".
-- Las pruebas de supabase/tests/ verifican cada capa por separado.

alter table public.languages enable row level security;
alter table public.countries enable row level security;
alter table public.profiles  enable row level security;

-- Supabase otorga por defecto todos los privilegios a anon y authenticated sobre las tablas nuevas
-- de public. Se parte de cero y se concede solo lo necesario.
revoke all on table public.languages, public.countries, public.profiles from anon, authenticated;

-- ---------------------------------------------------------------------------------------------
-- Catálogos: lectura pública (necesaria antes de iniciar sesión, p. ej. para el registro), sin
-- ninguna escritura desde clientes. Los catálogos solo los modifica postgres (migraciones y seed).
-- ---------------------------------------------------------------------------------------------
grant select on public.languages, public.countries to anon, authenticated;

create policy languages_read on public.languages
  for select to anon, authenticated
  using (true);

create policy countries_read on public.countries
  for select to anon, authenticated
  using (true);

-- ---------------------------------------------------------------------------------------------
-- Perfiles: completamente inaccesibles para anon (sin privilegios ni políticas).
-- authenticated: lee y edita solo su propia fila, y solo las columnas editables.
-- ---------------------------------------------------------------------------------------------
grant select on public.profiles to authenticated;

-- Capa de columnas: id, created_at y updated_at quedan fuera. No se otorga INSERT ni DELETE: el
-- perfil lo crea el trigger de alta y su eliminación se diseñará en una etapa posterior.
grant update (display_name, avatar_key, country_code, ui_language, native_language, learning_language, timezone)
  on public.profiles to authenticated;

-- Capa de filas. (select auth.uid()) se evalúa una vez por consulta y no por fila.
create policy profiles_select_own on public.profiles
  for select to authenticated
  using (id = (select auth.uid()));

-- USING: solo puede modificar filas que ya son suyas. WITH CHECK: la fila resultante también debe serlo.
create policy profiles_update_own on public.profiles
  for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));
