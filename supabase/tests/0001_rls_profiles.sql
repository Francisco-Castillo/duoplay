-- Pruebas de seguridad de la etapa 1: catálogos y perfiles.
-- Requiere migraciones 0001 y 0002 y el seed 0001 ya ejecutados. Sigue siendo válida tras 0003: sus
-- inventarios se limitan a las tablas de esta etapa (el inventario completo está en 0003_couples_schema_rls.sql).
--
-- CÓMO EJECUTAR: pegar el archivo COMPLETO en el SQL Editor (rol postgres) y ejecutarlo una vez.
-- Es una única sentencia DO que simula roles con SET LOCAL ROLE y claims de JWT.
-- TERMINA SIEMPRE CON UN "ERROR" A PROPÓSITO: eso garantiza que todo se revierta y no quede ningún
-- dato de prueba. Qué leer:
--   · "RESULTADO OK: ..." seguido de la lista  → todas las pruebas pasaron.
--   · "FALLÓ: <prueba> | esperado ... | obtenido ..." → esa prueba falló (y se revirtió todo).
--
-- Convención de resultados: 'ERR:<sqlstate>:<mensaje>' cuando la sentencia falla; si no, el valor.
--   42501 "permission denied for table"   → falló la capa de PRIVILEGIOS (grants/columnas)
--   42501 "violates row-level security"   → falló la capa de RLS (políticas)
--   "0" filas afectadas                   → RLS ocultó la fila (sin error)

do $test$
declare
  v_a      uuid := gen_random_uuid();   -- usuario A
  v_b      uuid := gen_random_uuid();   -- usuario B
  v_c      uuid := gen_random_uuid();   -- usuario C (sin metadatos)
  v_role   text;
  v_report text := '';

  -- Ejecuta p_sql (que debe devolver un único valor) con el rol y el usuario indicados.
  c_q constant text := $fn$
    create function pg_temp.q(p_role text, p_uid uuid, p_sql text) returns text
    language plpgsql as $body$
    declare v text;
    begin
      perform set_config('request.jwt.claims',
        case when p_uid is null then '' else json_build_object('sub', p_uid, 'role', p_role)::text end, true);
      perform set_config('request.jwt.claim.sub', coalesce(p_uid::text, ''), true);
      execute format('set local role %I', p_role);
      begin
        execute p_sql into v;
        reset role;
        return coalesce(v, 'NULL');
      exception when others then
        reset role;
        return 'ERR:' || sqlstate || ':' || sqlerrm;
      end;
    end $body$;
  $fn$;

  -- Compara el resultado con una expresión regular; si no coincide, aborta con el detalle.
  c_expect constant text := $fn$
    create function pg_temp.expect(p_name text, p_actual text, p_pattern text) returns text
    language plpgsql as $body$
    begin
      if p_actual ~ p_pattern then
        return '  ok  ' || p_name;
      end if;
      raise exception 'FALLÓ: % | esperado /%/ | obtenido: %', p_name, p_pattern, p_actual;
    end $body$;
  $fn$;
begin
  execute c_q;
  execute c_expect;

  -- ------------------------------------------------------------------------------------------
  -- Preparación (como postgres): tres usuarios de Auth. El trigger crea sus perfiles.
  -- ------------------------------------------------------------------------------------------
  insert into auth.users (id, aud, role, email, raw_user_meta_data) values
    (v_a, 'authenticated', 'authenticated', 'rls-test-a@example.invalid',
       '{"display_name":"  Ana  ","ui_language":"pl"}'),
    (v_b, 'authenticated', 'authenticated', 'rls-test-b@example.invalid',
       jsonb_build_object('display_name', repeat('x', 100), 'ui_language', 'xx')),
    (v_c, 'authenticated', 'authenticated', 'rls-test-c@example.invalid', '{}');

  -- ==========================================================================================
  v_report := v_report || E'\n[1] Alta automática de perfiles (trigger) y saneamiento de metadatos\n';
  v_report := v_report || pg_temp.expect('metadatos válidos: nombre recortado e idioma pl',
    (select display_name || '|' || ui_language from public.profiles where id = v_a), '^Ana\|pl$') || E'\n';
  v_report := v_report || pg_temp.expect('nombre demasiado largo e idioma inválido: usa valores seguros y NO falla el registro',
    (select display_name || '|' || ui_language from public.profiles where id = v_b), '^user-[0-9a-f]{8}\|es$') || E'\n';
  v_report := v_report || pg_temp.expect('sin metadatos: valores seguros',
    (select display_name || '|' || ui_language from public.profiles where id = v_c), '^user-[0-9a-f]{8}\|es$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[2] Catálogos: lectura pública, sin escritura\n';
  foreach v_role in array array['anon', 'authenticated'] loop
    v_report := v_report || pg_temp.expect(v_role || ' lee languages',
      pg_temp.q(v_role, null, 'select count(*)::text from public.languages'), '^[1-9]') || E'\n';
    v_report := v_report || pg_temp.expect(v_role || ' lee countries',
      pg_temp.q(v_role, null, 'select count(*)::text from public.countries'), '^[1-9]') || E'\n';

    v_report := v_report || pg_temp.expect(v_role || ' NO inserta en languages',
      pg_temp.q(v_role, null, $q$with i as (insert into public.languages (code) values ('zz') returning 1) select count(*)::text from i$q$),
      '^ERR:42501:permission denied for table languages') || E'\n';
    v_report := v_report || pg_temp.expect(v_role || ' NO modifica languages',
      pg_temp.q(v_role, null, $q$with u as (update public.languages set is_ui_supported = true returning 1) select count(*)::text from u$q$),
      '^ERR:42501:permission denied for table languages') || E'\n';
    v_report := v_report || pg_temp.expect(v_role || ' NO borra languages',
      pg_temp.q(v_role, null, $q$with d as (delete from public.languages returning 1) select count(*)::text from d$q$),
      '^ERR:42501:permission denied for table languages') || E'\n';

    v_report := v_report || pg_temp.expect(v_role || ' NO inserta en countries',
      pg_temp.q(v_role, null, $q$with i as (insert into public.countries (code, default_locale, default_timezone) values ('ZZ','es','UTC') returning 1) select count(*)::text from i$q$),
      '^ERR:42501:permission denied for table countries') || E'\n';
    v_report := v_report || pg_temp.expect(v_role || ' NO modifica countries',
      pg_temp.q(v_role, null, $q$with u as (update public.countries set default_timezone = 'UTC' returning 1) select count(*)::text from u$q$),
      '^ERR:42501:permission denied for table countries') || E'\n';
    v_report := v_report || pg_temp.expect(v_role || ' NO borra countries',
      pg_temp.q(v_role, null, $q$with d as (delete from public.countries returning 1) select count(*)::text from d$q$),
      '^ERR:42501:permission denied for table countries') || E'\n';
  end loop;

  -- ==========================================================================================
  v_report := v_report || E'\n[3] Perfiles: anon no tiene ningún acceso\n';
  v_report := v_report || pg_temp.expect('anon NO lee profiles',
    pg_temp.q('anon', null, 'select count(*)::text from public.profiles'),
    '^ERR:42501:permission denied for table profiles') || E'\n';
  v_report := v_report || pg_temp.expect('anon NO inserta en profiles',
    pg_temp.q('anon', null, format($q$with i as (insert into public.profiles (id, display_name) values (%L, 'X') returning 1) select count(*)::text from i$q$, gen_random_uuid())),
    '^ERR:42501:permission denied for table profiles') || E'\n';
  v_report := v_report || pg_temp.expect('anon NO modifica profiles',
    pg_temp.q('anon', null, $q$with u as (update public.profiles set display_name = 'X' returning 1) select count(*)::text from u$q$),
    '^ERR:42501:permission denied for table profiles') || E'\n';
  v_report := v_report || pg_temp.expect('anon NO borra profiles',
    pg_temp.q('anon', null, $q$with d as (delete from public.profiles returning 1) select count(*)::text from d$q$),
    '^ERR:42501:permission denied for table profiles') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[4] Perfiles: cada usuario lee solo lo suyo (capa RLS en SELECT)\n';
  v_report := v_report || pg_temp.expect('A ve exactamente 1 perfil (el suyo)',
    pg_temp.q('authenticated', v_a, 'select count(*)::text from public.profiles'), '^1$') || E'\n';
  v_report := v_report || pg_temp.expect('A lee su propio perfil',
    pg_temp.q('authenticated', v_a, format('select display_name from public.profiles where id = %L', v_a)), '^Ana$') || E'\n';
  v_report := v_report || pg_temp.expect('A NO ve el perfil de B (0 filas, sin error)',
    pg_temp.q('authenticated', v_a, format('select count(*)::text from public.profiles where id = %L', v_b)), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('B tampoco ve el perfil de A',
    pg_temp.q('authenticated', v_b, format('select count(*)::text from public.profiles where id = %L', v_a)), '^0$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[5] Perfiles: modificación del propio perfil\n';
  v_report := v_report || pg_temp.expect('A actualiza todas las columnas editables de su fila (1 fila)',
    pg_temp.q('authenticated', v_a, format($q$with u as (
        update public.profiles set display_name = 'Ana Z', avatar_key = 'fox_1', country_code = 'PL',
          ui_language = 'es', native_language = 'pl', learning_language = 'es', timezone = 'Europe/Warsaw'
        where id = %L returning 1) select count(*)::text from u$q$, v_a)), '^1$') || E'\n';
  v_report := v_report || pg_temp.expect('el cambio quedó guardado',
    (select display_name || '|' || country_code || '|' || timezone from public.profiles where id = v_a),
    '^Ana Z\|PL\|Europe/Warsaw$') || E'\n';
  v_report := v_report || pg_temp.expect('updated_at avanzó automáticamente',
    (select (updated_at > created_at)::text from public.profiles where id = v_a), '^true$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[6] Capa RLS aislada: A no puede tocar la fila de B (columna permitida)\n';
  v_report := v_report || pg_temp.expect('A actualiza display_name de B: 0 filas (RLS), sin error',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set display_name = 'Hackeado' where id = %L returning 1) select count(*)::text from u$q$, v_b)),
    '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('el perfil de B no cambió',
    (select (display_name like 'user-%')::text from public.profiles where id = v_b), '^true$') || E'\n';
  v_report := v_report || pg_temp.expect('A NO borra el perfil de B (sin privilegio DELETE)',
    pg_temp.q('authenticated', v_a, format($q$with d as (delete from public.profiles where id = %L returning 1) select count(*)::text from d$q$, v_b)),
    '^ERR:42501:permission denied for table profiles') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[7] Capa de columnas aislada: columnas protegidas, incluso sobre la PROPIA fila\n';
  v_report := v_report || pg_temp.expect('A NO cambia su id',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set id = gen_random_uuid() where id = %L returning 1) select count(*)::text from u$q$, v_a)),
    '^ERR:42501:permission denied for table profiles') || E'\n';
  v_report := v_report || pg_temp.expect('A NO cambia created_at',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set created_at = now() where id = %L returning 1) select count(*)::text from u$q$, v_a)),
    '^ERR:42501:permission denied for table profiles') || E'\n';
  v_report := v_report || pg_temp.expect('A NO cambia updated_at',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set updated_at = now() where id = %L returning 1) select count(*)::text from u$q$, v_a)),
    '^ERR:42501:permission denied for table profiles') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[8] No se pueden insertar ni eliminar perfiles directamente\n';
  v_report := v_report || pg_temp.expect('A NO inserta un perfil (propio ni ajeno)',
    pg_temp.q('authenticated', v_a, format($q$with i as (insert into public.profiles (id, display_name) values (%L, 'X') returning 1) select count(*)::text from i$q$, gen_random_uuid())),
    '^ERR:42501:permission denied for table profiles') || E'\n';
  v_report := v_report || pg_temp.expect('A NO borra su propio perfil',
    pg_temp.q('authenticated', v_a, format($q$with d as (delete from public.profiles where id = %L returning 1) select count(*)::text from d$q$, v_a)),
    '^ERR:42501:permission denied for table profiles') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[9] Validaciones de datos (sobre la propia fila de A)\n';
  v_report := v_report || pg_temp.expect('zona horaria inexistente rechazada',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set timezone = 'Marte/Olimpo' where id = %L returning 1) select count(*)::text from u$q$, v_a)),
    '^ERR:22023:Zona horaria inválida') || E'\n';
  v_report := v_report || pg_temp.expect('idioma de interfaz no soportado (en) rechazado',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set ui_language = 'en' where id = %L returning 1) select count(*)::text from u$q$, v_a)),
    '^ERR:22023:Idioma de interfaz no soportado') || E'\n';
  v_report := v_report || pg_temp.expect('idioma de interfaz inexistente rechazado',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set ui_language = 'xx' where id = %L returning 1) select count(*)::text from u$q$, v_a)),
    '^ERR:22023') || E'\n';
  v_report := v_report || pg_temp.expect('avatar_key con formato inválido rechazado',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set avatar_key = 'Mal Formato!' where id = %L returning 1) select count(*)::text from u$q$, v_a)),
    '^ERR:23514') || E'\n';
  v_report := v_report || pg_temp.expect('display_name vacío rechazado',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set display_name = '' where id = %L returning 1) select count(*)::text from u$q$, v_a)),
    '^ERR:23514') || E'\n';
  v_report := v_report || pg_temp.expect('display_name de 41 caracteres rechazado',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set display_name = repeat('x', 41) where id = %L returning 1) select count(*)::text from u$q$, v_a)),
    '^ERR:23514') || E'\n';
  v_report := v_report || pg_temp.expect('display_name con espacios en los extremos rechazado',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set display_name = ' Ana ' where id = %L returning 1) select count(*)::text from u$q$, v_a)),
    '^ERR:23514') || E'\n';
  v_report := v_report || pg_temp.expect('país inexistente rechazado',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set country_code = 'ZZ' where id = %L returning 1) select count(*)::text from u$q$, v_a)),
    '^ERR:23503') || E'\n';
  v_report := v_report || pg_temp.expect('idioma nativo inexistente rechazado',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set native_language = 'xx' where id = %L returning 1) select count(*)::text from u$q$, v_a)),
    '^ERR:23503') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[10] La política WITH CHECK funciona por sí sola (se abre temporalmente el privilegio sobre id)\n';
  -- Solo dentro de esta transacción de prueba, que se revierte. Demuestra que, aunque la capa de
  -- columnas fallara, la política RLS seguiría impidiendo que A reasigne su fila a otro id.
  grant update (id) on public.profiles to authenticated;
  v_report := v_report || pg_temp.expect('con id editable, la política WITH CHECK igual bloquea el cambio',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set id = %L where id = %L returning 1) select count(*)::text from u$q$, v_b, v_a)),
    '^ERR:42501:new row violates row-level security policy') || E'\n';
  revoke update (id) on public.profiles from authenticated;

  -- ==========================================================================================
  v_report := v_report || E'\n[11] Inventario estructural de privilegios y políticas\n';
  v_report := v_report || pg_temp.expect('todas las tablas de public tienen RLS activada',
    (select coalesce(string_agg(c.relname, ',' order by c.relname), 'ninguna')
       from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relkind in ('r', 'p') and not c.relrowsecurity), '^ninguna$') || E'\n';
  v_report := v_report || pg_temp.expect('anon: único privilegio de tabla es SELECT sobre los 2 catálogos',
    (select coalesce(string_agg(format('%s:%s', c.relname, p), ',' order by c.relname, p), 'ninguno')
       from pg_class c join pg_namespace n on n.oid = c.relnamespace
       cross join unnest(array['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p
      where n.nspname = 'public' and c.relkind in ('r', 'p') and has_table_privilege('anon', c.oid, p)),
    '^countries:SELECT,languages:SELECT$') || E'\n';
  v_report := v_report || pg_temp.expect('anon: sin privilegios de columna sobre profiles',
    (select has_any_column_privilege('anon', 'public.profiles', 'SELECT,INSERT,UPDATE,REFERENCES')::text), '^false$') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated: privilegios de tabla = SELECT en los 3 (ninguno de escritura)',
    (select coalesce(string_agg(format('%s:%s', c.relname, p), ',' order by c.relname, p), 'ninguno')
       from pg_class c join pg_namespace n on n.oid = c.relnamespace
       cross join unnest(array['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p
      where n.nspname = 'public' and c.relname in ('countries', 'languages', 'profiles')
        and c.relkind in ('r', 'p') and has_table_privilege('authenticated', c.oid, p)),
    '^countries:SELECT,languages:SELECT,profiles:SELECT$') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated: columnas de profiles que puede actualizar (exactamente las editables)',
    (select coalesce(string_agg(attname, ',' order by attname), 'ninguna') from pg_attribute
      where attrelid = 'public.profiles'::regclass and attnum > 0 and not attisdropped
        and has_column_privilege('authenticated', attrelid, attnum, 'UPDATE')),
    '^avatar_key,country_code,display_name,learning_language,native_language,timezone,ui_language$') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated: ninguna columna con privilegio INSERT',
    (select coalesce(string_agg(attname, ',' order by attname), 'ninguna') from pg_attribute
      where attrelid = 'public.profiles'::regclass and attnum > 0 and not attisdropped
        and has_column_privilege('authenticated', attrelid, attnum, 'INSERT')), '^ninguna$') || E'\n';
  v_report := v_report || pg_temp.expect('políticas existentes = exactamente las esperadas',
    (select string_agg(format('%s.%s:%s', tablename, policyname, cmd), ',' order by tablename, policyname)
       from pg_policies where schemaname = 'public'
        and tablename in ('countries', 'languages', 'profiles') and policyname <> 'profiles_select_partner'),
    '^countries\.countries_read:SELECT,languages\.languages_read:SELECT,profiles\.profiles_select_own:SELECT,profiles\.profiles_update_own:UPDATE$') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated no puede ejecutar funciones del esquema private',
    (select coalesce(string_agg(p.proname, ',' order by p.proname), 'ninguna')
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and has_function_privilege('authenticated', p.oid, 'EXECUTE')), '^ninguna$') || E'\n';
  v_report := v_report || pg_temp.expect('anon y authenticated no tienen USAGE sobre el esquema private',
    (has_schema_privilege('anon', 'private', 'USAGE') or has_schema_privilege('authenticated', 'private', 'USAGE'))::text, '^false$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[12] Datos de catálogo (requiere el seed)\n';
  v_report := v_report || pg_temp.expect('países iniciales',
    (select string_agg(code, ',' order by code) from public.countries), '^AR,CL,DE,ES,GB,MX,PL,US,UY$') || E'\n';
  v_report := v_report || pg_temp.expect('idiomas iniciales; solo es y pl con interfaz',
    (select string_agg(code || ':' || is_ui_supported::int, ',' order by code) from public.languages),
    '^de:0,en:0,es:1,pl:1$') || E'\n';
  v_report := v_report || pg_temp.expect('todas las zonas horarias de países son válidas',
    (select count(*)::text from public.countries where not private.is_valid_timezone(default_timezone)), '^0$') || E'\n';

  -- Siempre aborta: revierte los usuarios y perfiles de prueba y el GRANT temporal.
  raise exception E'RESULTADO OK: todas las pruebas pasaron (los datos de prueba se revirtieron; este error es intencional).\n%', v_report;
end
$test$;
