-- Pruebas de seguridad de la etapa 3 (incremento 2): esquema de parejas, integridad y aislamiento RLS.
-- Requiere migraciones 0001, 0002 y 0003 y el seed 0001 ya ejecutados.
--
-- CÓMO EJECUTAR: pegar el archivo COMPLETO en el SQL Editor (rol postgres) y ejecutarlo una vez.
-- Igual que la prueba de la etapa 1: una única sentencia DO que simula roles y TERMINA SIEMPRE CON UN
-- "ERROR" A PROPÓSITO para revertir todo.
--   · "RESULTADO OK: ..." seguido de la lista  → todas las pruebas pasaron.
--   · "FALLÓ: <prueba> | esperado ... | obtenido ..." → esa prueba falló.
--
-- Convención: 'ERR:<sqlstate>:<mensaje>' cuando la sentencia falla; si no, el valor.
--   42501 "permission denied"       → falló la capa de PRIVILEGIOS
--   42501 "row-level security"      → falló la capa de RLS (solo en INSERT / WITH CHECK)
--   0 filas / count 0               → RLS ocultó las filas, sin error
--   55000                           → una regla de integridad (trigger) rechazó la operación
--   23514 al confirmar              → el trigger diferido de consistencia rechazó el estado
--
-- Las inserciones de preparación se hacen como postgres, escribiendo directamente en las tablas:
-- las funciones de negocio (crear, unirse, archivar) llegan en 0004 y tienen sus propias pruebas.

do $test$
declare
  v_a  uuid := gen_random_uuid();   -- A y B forman la pareja 1 (activa)
  v_b  uuid := gen_random_uuid();
  v_c  uuid := gen_random_uuid();   -- C tiene la pareja 2 (pendiente)
  v_d  uuid := gen_random_uuid();   -- D no tiene pareja
  v_c1 uuid := gen_random_uuid();
  v_c2 uuid := gen_random_uuid();
  v_c3 uuid := gen_random_uuid();
  v_ts text;
  v_report text := '';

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

  -- Como q, pero para varias sentencias como postgres y comprobando además los triggers diferidos de
  -- consistencia (los que se evalúan al confirmar). Todo lo que haga se revierte.
  c_run constant text := $fn$
    create function pg_temp.run(p_sql text) returns text
    language plpgsql as $body$
    begin
      execute p_sql;
      set constraints all immediate;
      set constraints all deferred;
      raise exception 'ROLLBACK_OK';
    exception when others then
      if sqlerrm = 'ROLLBACK_OK' then return 'OK'; end if;
      return 'ERR:' || sqlstate || ':' || sqlerrm;
    end $body$;
  $fn$;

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
  execute c_run;
  execute c_expect;

  -- ------------------------------------------------------------------------------------------
  -- Preparación (como postgres)
  -- ------------------------------------------------------------------------------------------
  insert into auth.users (id, aud, role, email, raw_user_meta_data)
  select u, 'authenticated', 'authenticated', 'couples-test-' || n || '@example.invalid', jsonb_build_object('display_name', 'Usuario ' || n)
    from (values (v_a, 'a'), (v_b, 'b'), (v_c, 'c'), (v_d, 'd')) t (u, n);

  -- Pareja 1 (A + B): se crea pendiente, entra el segundo integrante y se activa.
  insert into public.couples (id, kind, timezone, created_by, invite_code, invite_expires_at)
    values (v_c1, 'international', 'America/Argentina/Buenos_Aires', v_a, 'ABCDEFGH', now() + interval '7 days');
  insert into public.couple_members (couple_id, user_id, slot) values (v_c1, v_a, 1), (v_c1, v_b, 2);
  update public.couples set activated_at = now(), invite_code = null, invite_expires_at = null where id = v_c1;

  -- Pareja 2: C, pendiente, con código vigente.
  insert into public.couples (id, kind, timezone, created_by, invite_code, invite_expires_at)
    values (v_c2, 'national', 'Europe/Warsaw', v_c, 'JKMNPQRS', now() + interval '7 days');
  insert into public.couple_members (couple_id, user_id, slot) values (v_c2, v_c, 1);

  set constraints all immediate;   -- el estado inicial debe ser coherente
  set constraints all deferred;

  -- ==========================================================================================
  v_report := v_report || E'\n[1] Eliminación de cuentas: preparación del esquema\n';
  v_report := v_report || pg_temp.expect('profiles ya no referencia auth.users (sin ON DELETE CASCADE)',
    (select count(*)::text from pg_constraint where conrelid = 'public.profiles'::regclass and contype = 'f' and confrelid = 'auth.users'::regclass), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('profiles tiene deleted_at, nulo por defecto',
    (select count(*)::text from information_schema.columns where table_schema = 'public' and table_name = 'profiles' and column_name = 'deleted_at' and is_nullable = 'YES' and column_default is null), '^1$') || E'\n';
  -- Regla de control: delete_my_account() (incremento posterior) debe tratar cada una de estas columnas.
  -- Si una migración futura agrega otra FK hacia profiles(id), esta prueba falla hasta que se la trate.
  v_report := v_report || pg_temp.expect('FKs hacia profiles(id) = exactamente las conocidas (regla de control de delete_my_account)',
    (select string_agg(conrelid::regclass::text || '.' || a.attname, ',' order by conrelid::regclass::text, a.attname)
       from pg_constraint c
       join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any (c.conkey)
      where c.contype = 'f' and c.confrelid = 'public.profiles'::regclass),
    '^achievement_unlocks\.user_id,couple_members\.user_id,couples\.created_by,couples\.ended_by,game_sessions\.created_by,join_attempts\.user_id$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[2] Restricciones declarativas\n';
  v_report := v_report || pg_temp.expect('tipo de pareja inválido',
    pg_temp.q('postgres', null, format($q$with i as (insert into public.couples (kind, timezone, created_by, invite_code, invite_expires_at) values ('x', 'UTC', %L, 'TTTTTTTT', now()) returning 1) select count(*)::text from i$q$, v_d)),
    '^ERR:23514:.*couples_kind_check') || E'\n';
  v_report := v_report || pg_temp.expect('zona horaria inválida',
    pg_temp.q('postgres', null, format($q$with i as (insert into public.couples (kind, timezone, created_by, invite_code, invite_expires_at) values ('national', 'Mars/Olympus', %L, 'TTTTTTTT', now()) returning 1) select count(*)::text from i$q$, v_d)),
    '^ERR:22023:Zona horaria inválida') || E'\n';
  for v_ts in select unnest(array['ABCDEFG', 'ABCDEFGHJ', 'abcdefgh', 'ABCDEFG0', 'ABCDEFGO', 'ABCDEFG1', 'ABCDEFGI', 'ABCDEFGL', 'ABCD-EFG']) loop
    v_report := v_report || pg_temp.expect('código de invitación inválido rechazado: ' || v_ts,
      pg_temp.q('postgres', null, format($q$with i as (insert into public.couples (kind, timezone, created_by, invite_code, invite_expires_at) values ('national', 'UTC', %L, %L, now()) returning 1) select count(*)::text from i$q$, v_d, v_ts)),
      '^ERR:23514:.*couples_invite_code_format') || E'\n';
  end loop;
  v_report := v_report || pg_temp.expect('el código debe ser único',
    pg_temp.q('postgres', null, format($q$with i as (insert into public.couples (kind, timezone, created_by, invite_code, invite_expires_at) values ('national', 'UTC', %L, 'JKMNPQRS', now()) returning 1) select count(*)::text from i$q$, v_d)),
    '^ERR:23505:') || E'\n';
  v_report := v_report || pg_temp.expect('pendiente sin código no es válida',
    pg_temp.q('postgres', null, format($q$with i as (insert into public.couples (kind, timezone, created_by) values ('national', 'UTC', %L) returning 1) select count(*)::text from i$q$, v_d)),
    '^ERR:23514:.*couples_invite_only_while_pending') || E'\n';
  v_report := v_report || pg_temp.expect('activada con código no es válida',
    pg_temp.q('postgres', null, format($q$update public.couples set invite_code = 'TTTTTTTT', invite_expires_at = now() where id = %L returning '1'$q$, v_c1)),
    '^ERR:23514:.*couples_invite_only_while_pending') || E'\n';
  v_report := v_report || pg_temp.expect('ended_by obligatorio junto con ended_at',
    pg_temp.q('postgres', null, format($q$update public.couples set ended_at = clock_timestamp() where id = %L returning '1'$q$, v_c1)),
    '^ERR:23514:.*couples_ended_by_with_ended_at') || E'\n';
  v_report := v_report || pg_temp.expect('no se archiva una pareja que nunca se activó',
    pg_temp.q('postgres', null, format($q$update public.couples set ended_at = clock_timestamp(), ended_by = %L where id = %L returning '1'$q$, v_c, v_c2)),
    '^ERR:23514:.*couples_end_requires_activation') || E'\n';
  v_report := v_report || pg_temp.expect('slot fuera de {1,2} (un tercer integrante es imposible por esquema)',
    pg_temp.q('postgres', null, format($q$with i as (insert into public.couple_members (couple_id, user_id, slot) values (%L, %L, 3) returning 1) select count(*)::text from i$q$, v_c2, v_d)),
    '^ERR:23514:.*couple_members_slot_check') || E'\n';
  v_report := v_report || pg_temp.expect('dos integrantes no pueden ocupar el mismo slot',
    pg_temp.q('postgres', null, format($q$with i as (insert into public.couple_members (couple_id, user_id, slot) values (%L, %L, 1) returning 1) select count(*)::text from i$q$, v_c2, v_d)),
    '^ERR:23505:.*couple_members_slot_unique') || E'\n';
  v_report := v_report || pg_temp.expect('una persona no puede estar en dos parejas vigentes a la vez',
    pg_temp.q('postgres', null, format($q$with i as (insert into public.couple_members (couple_id, user_id, slot) values (%L, %L, 2) returning 1) select count(*)::text from i$q$, v_c2, v_a)),
    '^ERR:23505:.*couple_members_one_current_couple') || E'\n';
  v_report := v_report || pg_temp.expect('la FK exige un perfil existente',
    pg_temp.q('postgres', null, format($q$with i as (insert into public.couple_members (couple_id, user_id, slot) values (%L, %L, 2) returning 1) select count(*)::text from i$q$, v_c2, gen_random_uuid())),
    '^ERR:23503:') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[3] Reglas de integridad (triggers) y consistencia al confirmar\n';
  v_report := v_report || pg_temp.expect('no se agregan integrantes a una pareja ya activada',
    pg_temp.q('postgres', null, format($q$with i as (insert into public.couple_members (couple_id, user_id, slot) values (%L, %L, 1) returning 1) select count(*)::text from i$q$, v_c1, v_d)),
    '^ERR:55000:No se pueden agregar integrantes') || E'\n';
  v_report := v_report || pg_temp.expect('una pareja activada no se borra',
    pg_temp.q('postgres', null, format($q$with d as (delete from public.couples where id = %L returning 1) select count(*)::text from d$q$, v_c1)),
    '^ERR:55000:Una pareja activada no se elimina') || E'\n';
  v_report := v_report || pg_temp.expect('los integrantes de una pareja activada no se borran',
    pg_temp.q('postgres', null, format($q$with d as (delete from public.couple_members where couple_id = %L returning 1) select count(*)::text from d$q$, v_c1)),
    '^ERR:55000:Los integrantes de una pareja activada') || E'\n';
  v_report := v_report || pg_temp.expect('el tipo de pareja es inmutable',
    pg_temp.q('postgres', null, format($q$update public.couples set kind = 'national' where id = %L returning '1'$q$, v_c1)),
    '^ERR:55000:Columna inmutable') || E'\n';
  v_report := v_report || pg_temp.expect('el creador es inmutable',
    pg_temp.q('postgres', null, format($q$update public.couples set created_by = %L where id = %L returning '1'$q$, v_d, v_c1)),
    '^ERR:55000:Columna inmutable') || E'\n';
  v_report := v_report || pg_temp.expect('la activación no se modifica',
    pg_temp.q('postgres', null, format($q$update public.couples set activated_at = now() - interval '1 day' where id = %L returning '1'$q$, v_c1)),
    '^ERR:55000:La activación') || E'\n';
  v_report := v_report || pg_temp.expect('el slot de un integrante es inmutable',
    pg_temp.q('postgres', null, format($q$update public.couple_members set slot = 2 where couple_id = %L and user_id = %L returning '1'$q$, v_c2, v_c)),
    '^ERR:55000:Columna inmutable') || E'\n';
  v_report := v_report || pg_temp.expect('el integrante de una pareja no se cambia por otra persona',
    pg_temp.q('postgres', null, format($q$update public.couple_members set user_id = %L where couple_id = %L and user_id = %L returning '1'$q$, v_d, v_c2, v_c)),
    '^ERR:55000:Columna inmutable') || E'\n';

  v_report := v_report || pg_temp.expect('pendiente sin integrante: rechazada al confirmar',
    pg_temp.run(format($q$insert into public.couples (kind, timezone, created_by, invite_code, invite_expires_at) values ('national', 'UTC', %L, 'TTTTTTTT', now())$q$, v_d)),
    '^ERR:23514:Pareja pendiente incoherente') || E'\n';
  v_report := v_report || pg_temp.expect('activar sin segundo integrante: rechazado al confirmar',
    pg_temp.run(format($q$update public.couples set activated_at = now(), invite_code = null, invite_expires_at = null where id = %L$q$, v_c2)),
    '^ERR:23514:Pareja activa incoherente') || E'\n';
  v_report := v_report || pg_temp.expect('segundo integrante sin activar la pareja: rechazado al confirmar',
    pg_temp.run(format($q$insert into public.couple_members (couple_id, user_id, slot) values (%L, %L, 2)$q$, v_c2, v_d)),
    '^ERR:23514:Pareja pendiente incoherente') || E'\n';
  v_report := v_report || pg_temp.expect('cancelar una pareja pendiente (borrar integrante y pareja) es válido',
    pg_temp.run(format($q$delete from public.couple_members where couple_id = %L; delete from public.couples where id = %L$q$, v_c2, v_c2)),
    '^OK$') || E'\n';
  v_report := v_report || pg_temp.expect('archivar solo la pareja, sin marcar a los integrantes: rechazado al confirmar',
    pg_temp.run(format($q$update public.couples set ended_at = clock_timestamp(), ended_by = %L where id = %L$q$, v_a, v_c1)),
    '^ERR:23514:Pareja archivada incoherente') || E'\n';
  v_report := v_report || pg_temp.expect('archivar marcando solo a un integrante: rechazado al confirmar',
    pg_temp.run(format($q$update public.couple_members set left_at = clock_timestamp() where couple_id = %L and user_id = %L$q$, v_c1, v_a)),
    '^ERR:23514:Pareja activa incoherente') || E'\n';
  v_report := v_report || pg_temp.expect('archivar con left_at distinto de ended_at: rechazado al confirmar',
    pg_temp.run(format($q$update public.couple_members set left_at = clock_timestamp() where couple_id = %L; update public.couples set ended_at = clock_timestamp() + interval '1 second', ended_by = %L where id = %L$q$, v_c1, v_a, v_c1)),
    '^ERR:23514:Pareja archivada incoherente') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[4] Aislamiento por RLS: parejas y integrantes\n';
  v_report := v_report || pg_temp.expect('A ve su pareja 1 y solo esa',
    pg_temp.q('authenticated', v_a, 'select string_agg(id::text, '','') from public.couples'), '^' || v_c1::text || '$') || E'\n';
  v_report := v_report || pg_temp.expect('B (la otra integrante) ve la misma pareja',
    pg_temp.q('authenticated', v_b, 'select string_agg(id::text, '','') from public.couples'), '^' || v_c1::text || '$') || E'\n';
  v_report := v_report || pg_temp.expect('C ve solo su pareja pendiente, con su código',
    pg_temp.q('authenticated', v_c, 'select id || '':'' || invite_code from public.couples'), '^' || v_c2::text || ':JKMNPQRS$') || E'\n';
  v_report := v_report || pg_temp.expect('D (sin pareja) no ve ninguna',
    pg_temp.q('authenticated', v_d, 'select count(*)::text from public.couples'), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('A no puede leer la pareja de C por id (0 filas, sin error)',
    pg_temp.q('authenticated', v_a, format('select count(*)::text from public.couples where id = %L', v_c2)), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('A no puede obtener el código de invitación de C',
    pg_temp.q('authenticated', v_a, $q$select count(*)::text from public.couples where invite_code = 'JKMNPQRS'$q$), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('A ve los 2 integrantes de su pareja',
    pg_temp.q('authenticated', v_a, 'select count(*)::text from public.couple_members'), '^2$') || E'\n';
  v_report := v_report || pg_temp.expect('C ve solo su propia fila de integrante',
    pg_temp.q('authenticated', v_c, 'select string_agg(user_id::text, '','') from public.couple_members'), '^' || v_c::text || '$') || E'\n';
  v_report := v_report || pg_temp.expect('D no ve ningún integrante',
    pg_temp.q('authenticated', v_d, 'select count(*)::text from public.couple_members'), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('anon: sin acceso a couples (privilegios)',
    pg_temp.q('anon', null, 'select count(*)::text from public.couples'), '^ERR:42501:permission denied for table couples$') || E'\n';
  v_report := v_report || pg_temp.expect('anon: sin acceso a couple_members (privilegios)',
    pg_temp.q('anon', null, 'select count(*)::text from public.couple_members'), '^ERR:42501:permission denied for table couple_members$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[5] Visibilidad de perfiles entre parejas\n';
  v_report := v_report || pg_temp.expect('A ve su perfil y el de B, y ningún otro',
    pg_temp.q('authenticated', v_a, $q$select string_agg(display_name, ',' order by display_name) from public.profiles$q$), '^Usuario a,Usuario b$') || E'\n';
  v_report := v_report || pg_temp.expect('B ve su perfil y el de A',
    pg_temp.q('authenticated', v_b, $q$select string_agg(display_name, ',' order by display_name) from public.profiles$q$), '^Usuario a,Usuario b$') || E'\n';
  v_report := v_report || pg_temp.expect('C (pareja pendiente, sin pareja aún) solo ve el suyo',
    pg_temp.q('authenticated', v_c, $q$select string_agg(display_name, ',') from public.profiles$q$), '^Usuario c$') || E'\n';
  v_report := v_report || pg_temp.expect('D solo ve el suyo; no ve a A ni a B',
    pg_temp.q('authenticated', v_d, $q$select string_agg(display_name, ',') from public.profiles$q$), '^Usuario d$') || E'\n';
  v_report := v_report || pg_temp.expect('A no puede editar el perfil de B (0 filas)',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set display_name = 'hack' where id = %L returning 1) select count(*)::text from u$q$, v_b)), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('A no puede modificar deleted_at (columna sin privilegio)',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.profiles set deleted_at = now() where id = %L returning 1) select count(*)::text from u$q$, v_a)),
    '^ERR:42501:permission denied for table profiles$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[6] Los clientes no escriben: solo lectura\n';
  v_report := v_report || pg_temp.expect('authenticated no puede insertar parejas',
    pg_temp.q('authenticated', v_d, format($q$with i as (insert into public.couples (kind, timezone, created_by, invite_code, invite_expires_at) values ('national', 'UTC', %L, 'TTTTTTTT', now()) returning 1) select count(*)::text from i$q$, v_d)),
    '^ERR:42501:permission denied for table couples$') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated no puede unirse insertando un integrante',
    pg_temp.q('authenticated', v_d, format($q$with i as (insert into public.couple_members (couple_id, user_id, slot) values (%L, %L, 2) returning 1) select count(*)::text from i$q$, v_c2, v_d)),
    '^ERR:42501:permission denied for table couple_members$') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated no puede actualizar su pareja (ni siquiera la zona horaria)',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.couples set timezone = 'UTC' where id = %L returning 1) select count(*)::text from u$q$, v_c1)),
    '^ERR:42501:permission denied for table couples$') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated no puede archivar marcando integrantes',
    pg_temp.q('authenticated', v_a, format($q$with u as (update public.couple_members set left_at = now() where couple_id = %L returning 1) select count(*)::text from u$q$, v_c1)),
    '^ERR:42501:permission denied for table couple_members$') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated no puede borrar parejas',
    pg_temp.q('authenticated', v_c, format($q$with d as (delete from public.couples where id = %L returning 1) select count(*)::text from d$q$, v_c2)),
    '^ERR:42501:permission denied for table couples$') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated no puede borrar integrantes',
    pg_temp.q('authenticated', v_c, format($q$with d as (delete from public.couple_members where couple_id = %L returning 1) select count(*)::text from d$q$, v_c2)),
    '^ERR:42501:permission denied for table couple_members$') || E'\n';
  v_report := v_report || pg_temp.expect('join_attempts: ni lectura ni escritura para authenticated',
    pg_temp.q('authenticated', v_a, 'select count(*)::text from public.join_attempts'), '^ERR:42501:permission denied for table join_attempts$') || E'\n';
  v_report := v_report || pg_temp.expect('join_attempts: ni escritura para authenticated',
    pg_temp.q('authenticated', v_a, format($q$with i as (insert into public.join_attempts (user_id) values (%L) returning 1) select count(*)::text from i$q$, v_a)),
    '^ERR:42501:permission denied for table join_attempts$') || E'\n';
  v_report := v_report || pg_temp.expect('join_attempts: anon sin acceso',
    pg_temp.q('anon', null, 'select count(*)::text from public.join_attempts'), '^ERR:42501:permission denied for table join_attempts$') || E'\n';
  v_report := v_report || pg_temp.expect('anon no puede escribir parejas',
    pg_temp.q('anon', null, format($q$with i as (insert into public.couples (kind, timezone, created_by, invite_code, invite_expires_at) values ('national', 'UTC', %L, 'TTTTTTTT', now()) returning 1) select count(*)::text from i$q$, v_d)),
    '^ERR:42501:permission denied for table couples$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[7] Ciclo de vida: archivar conserva el historial y libera a ambas personas\n';
  v_ts := clock_timestamp()::text;
  update public.couple_members set left_at = v_ts::timestamptz where couple_id = v_c1;
  update public.couples set ended_at = v_ts::timestamptz, ended_by = v_a where id = v_c1;
  set constraints all immediate;   -- pareja archivada con una marca única: coherente
  set constraints all deferred;
  v_report := v_report || '  ok  archivar con una única marca de tiempo es coherente al confirmar' || E'\n';
  v_report := v_report || pg_temp.expect('una pareja archivada es de solo lectura (ni la zona horaria)',
    pg_temp.q('postgres', null, format($q$update public.couples set timezone = 'UTC' where id = %L returning '1'$q$, v_c1)),
    '^ERR:55000:Una pareja archivada es de solo lectura') || E'\n';
  v_report := v_report || pg_temp.expect('left_at no se reabre',
    pg_temp.q('postgres', null, format($q$update public.couple_members set left_at = null where couple_id = %L and user_id = %L returning '1'$q$, v_c1, v_a)),
    '^ERR:55000:left_at ya fue establecido') || E'\n';
  v_report := v_report || pg_temp.expect('A conserva el acceso de lectura a su pareja archivada',
    pg_temp.q('authenticated', v_a, 'select count(*)::text from public.couples'), '^1$') || E'\n';
  v_report := v_report || pg_temp.expect('B también, y con sus 2 filas de integrantes',
    pg_temp.q('authenticated', v_b, 'select count(*)::text from public.couple_members'), '^2$') || E'\n';
  v_report := v_report || pg_temp.expect('D sigue sin acceso a la pareja archivada',
    pg_temp.q('authenticated', v_d, 'select count(*)::text from public.couples'), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('tras archivar, A ya no ve el perfil de B',
    pg_temp.q('authenticated', v_a, $q$select string_agg(display_name, ',') from public.profiles$q$), '^Usuario a$') || E'\n';
  v_report := v_report || pg_temp.expect('tras archivar, B ya no ve el perfil de A',
    pg_temp.q('authenticated', v_b, $q$select string_agg(display_name, ',') from public.profiles$q$), '^Usuario b$') || E'\n';

  -- A y D forman una pareja nueva: A quedó libre.
  insert into public.couples (id, kind, timezone, created_by, invite_code, invite_expires_at)
    values (v_c3, 'national', 'America/Argentina/Buenos_Aires', v_a, 'WXYZ2345', now() + interval '7 days');
  insert into public.couple_members (couple_id, user_id, slot) values (v_c3, v_a, 1), (v_c3, v_d, 2);
  update public.couples set activated_at = now(), invite_code = null, invite_expires_at = null where id = v_c3;
  set constraints all immediate;
  set constraints all deferred;
  v_report := v_report || '  ok  tras archivar, A forma una pareja nueva con D' || E'\n';
  v_report := v_report || pg_temp.expect('A ve ahora sus dos parejas (la archivada y la nueva)',
    pg_temp.q('authenticated', v_a, 'select count(*)::text from public.couples'), '^2$') || E'\n';
  v_report := v_report || pg_temp.expect('A ve el perfil de D pero no el de B',
    pg_temp.q('authenticated', v_a, $q$select string_agg(display_name, ',' order by display_name) from public.profiles$q$), '^Usuario a,Usuario d$') || E'\n';
  v_report := v_report || pg_temp.expect('B (archivada) sigue sin ver a D, ni la pareja nueva',
    pg_temp.q('authenticated', v_b, 'select count(*)::text from public.couples where id = ' || quote_literal(v_c3)), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('el historial de A conserva las 2 parejas aunque solo una sea vigente',
    (select count(*)::text from public.couple_members where user_id = v_a), '^2$') || E'\n';
  v_report := v_report || pg_temp.expect('solo una pareja vigente por persona',
    (select count(*)::text from public.couple_members where user_id = v_a and left_at is null), '^1$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[8] Funciones de apoyo de las políticas\n';
  v_report := v_report || pg_temp.expect('authenticated puede ejecutar is_couple_member (y solo informa de sí mismo)',
    pg_temp.q('authenticated', v_d, format('select policy_helpers.is_couple_member(%L)::text', v_c1)), '^false$') || E'\n';
  v_report := v_report || pg_temp.expect('is_current_partner con otra persona sin vínculo: false',
    pg_temp.q('authenticated', v_d, format('select policy_helpers.is_current_partner(%L)::text', v_b)), '^false$') || E'\n';
  v_report := v_report || pg_temp.expect('uno mismo no es su propia pareja',
    pg_temp.q('authenticated', v_a, format('select policy_helpers.is_current_partner(%L)::text', v_a)), '^false$') || E'\n';
  v_report := v_report || pg_temp.expect('anon no tiene acceso al esquema policy_helpers',
    pg_temp.q('anon', null, format('select policy_helpers.is_couple_member(%L)::text', v_c1)), '^ERR:42501:permission denied for schema policy_helpers$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[9] Inventario estructural de privilegios, políticas y funciones\n';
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
  v_report := v_report || pg_temp.expect('anon: sin privilegios de columna sobre parejas ni perfiles',
    (select bool_or(has_any_column_privilege('anon', t, 'SELECT,INSERT,UPDATE,REFERENCES'))::text
       from unnest(array['public.profiles', 'public.couples', 'public.couple_members', 'public.join_attempts']) t), '^false$') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated: privilegios de tabla = solo SELECT (en catálogos, perfiles, parejas e integrantes)',
    (select coalesce(string_agg(format('%s:%s', c.relname, p), ',' order by c.relname, p), 'ninguno')
       from pg_class c join pg_namespace n on n.oid = c.relnamespace
       cross join unnest(array['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p
      where n.nspname = 'public' and c.relkind in ('r', 'p') and has_table_privilege('authenticated', c.oid, p)
        and c.relname not in ('challenges', 'couple_challenges', 'challenge_completions', 'game_sessions', 'game_participants', 'question_bank', 'question_options', 'question_keys', 'session_questions', 'question_answers', 'achievements', 'achievement_unlocks', 'escape_rooms', 'escape_puzzles', 'escape_sessions', 'escape_progress', 'escape_hints', 'escape_attempts', 'escape_notes')),  -- 0005 y 0006 tienen su propio inventario
    '^countries:SELECT,couple_members:SELECT,couples:SELECT,languages:SELECT,profiles:SELECT$') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated: sin privilegios de columna sobre couples, couple_members ni join_attempts (salvo SELECT de tabla)',
    (select coalesce(string_agg(c.relname || '.' || a.attname, ','), 'ninguna')
       from pg_class c join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
      where c.relnamespace = 'public'::regnamespace and c.relname in ('couples', 'couple_members', 'join_attempts')
        and (has_column_privilege('authenticated', c.oid, a.attnum, 'INSERT') or has_column_privilege('authenticated', c.oid, a.attnum, 'UPDATE'))), '^ninguna$') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated: columnas actualizables de profiles = exactamente las editables (deleted_at no)',
    (select coalesce(string_agg(attname, ',' order by attname), 'ninguna') from pg_attribute
      where attrelid = 'public.profiles'::regclass and attnum > 0 and not attisdropped
        and has_column_privilege('authenticated', attrelid, attnum, 'UPDATE')),
    '^avatar_key,country_code,display_name,learning_language,native_language,timezone,ui_language$') || E'\n';
  v_report := v_report || pg_temp.expect('políticas existentes = exactamente las esperadas',
    (select string_agg(format('%s.%s:%s', tablename, policyname, cmd), ',' order by tablename, policyname)
       from pg_policies where schemaname = 'public'
        and tablename not in ('challenges', 'couple_challenges', 'challenge_completions', 'game_sessions', 'game_participants', 'question_bank', 'question_options', 'question_keys', 'session_questions', 'question_answers', 'achievements', 'achievement_unlocks', 'escape_rooms', 'escape_puzzles', 'escape_sessions', 'escape_progress', 'escape_hints', 'escape_attempts', 'escape_notes')),  -- 0005 y 0006 tienen su propio inventario
    '^countries\.countries_read:SELECT,couple_members\.couple_members_select_member:SELECT,couples\.couples_select_member:SELECT,languages\.languages_read:SELECT,profiles\.profiles_select_own:SELECT,profiles\.profiles_select_partner:SELECT,profiles\.profiles_update_own:UPDATE$') || E'\n';
  v_report := v_report || pg_temp.expect('toda política de parejas está limitada al rol authenticated',
    (select coalesce(string_agg(policyname, ','), 'ninguna') from pg_policies
      where schemaname = 'public' and tablename in ('couples', 'couple_members') and roles <> '{authenticated}'), '^ninguna$') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated no puede ejecutar funciones del esquema private',
    (select coalesce(string_agg(p.proname, ',' order by p.proname), 'ninguna')
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and has_function_privilege('authenticated', p.oid, 'EXECUTE')), '^ninguna$') || E'\n';
  v_report := v_report || pg_temp.expect('anon y authenticated no tienen USAGE sobre el esquema private',
    (has_schema_privilege('anon', 'private', 'USAGE') or has_schema_privilege('authenticated', 'private', 'USAGE'))::text, '^false$') || E'\n';
  v_report := v_report || pg_temp.expect('policy_helpers: USAGE solo para authenticated',
    (has_schema_privilege('authenticated', 'policy_helpers', 'USAGE'))::text || ',' || (has_schema_privilege('anon', 'policy_helpers', 'USAGE'))::text, '^true,false$') || E'\n';
  v_report := v_report || pg_temp.expect('policy_helpers: funciones ejecutables por authenticated y no por anon',
    (select string_agg(p.proname || ':' || has_function_privilege('authenticated', p.oid, 'EXECUTE') || ':' || has_function_privilege('anon', p.oid, 'EXECUTE'), ',' order by p.proname)
       from pg_proc p where p.pronamespace = 'policy_helpers'::regnamespace),
    '^can_see_answer:true:false,is_couple_member:true:false,is_current_partner:true:false$') || E'\n';
  v_report := v_report || pg_temp.expect('higiene: toda función de public, private y policy_helpers fija search_path vacío',
    (select coalesce(string_agg(n.nspname || '.' || p.proname, ','), 'ninguna')
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname in ('public', 'private', 'policy_helpers')
        and not coalesce(p.proconfig @> array['search_path=""'], false)), '^ninguna$') || E'\n';
  v_report := v_report || pg_temp.expect('higiene: ninguna función de estos esquemas recibe un identificador de usuario como parámetro',
    (select coalesce(string_agg(n.nspname || '.' || p.proname, ','), 'ninguna')
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname in ('public', 'private', 'policy_helpers')
        and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) a where a ~* '(user_id|uid|profile_id|member)')
        and p.proname not in ('is_current_partner')), '^ninguna$') || E'\n';  -- salvo el helper que recibe el perfil a comprobar (nunca "quién soy")
  v_report := v_report || pg_temp.expect('higiene: ninguna función en public es ejecutable por anon',
    (select coalesce(string_agg(p.proname, ','), 'ninguna') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'EXECUTE')), '^ninguna$') || E'\n';

  raise exception E'RESULTADO OK: todas las pruebas pasaron (los datos de prueba se revirtieron; este error es intencional).\n%', v_report;
end
$test$;
