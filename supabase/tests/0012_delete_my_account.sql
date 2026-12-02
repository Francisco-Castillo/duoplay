-- Pruebas de delete_my_account (lápida anonimizada) (etapa 8, incremento 1: servidor).
-- Requiere migraciones 0001 a 0012 y los seeds 0001 a 0006 ya ejecutados.
--
-- CÓMO EJECUTAR: pegar el archivo COMPLETO en el SQL Editor (rol postgres) y ejecutarlo una vez.
-- Una única sentencia DO que simula roles y TERMINA SIEMPRE CON UN "ERROR" A PROPÓSITO para revertir todo.
--   · "RESULTADO OK: ..." seguido de la lista  → todas las pruebas pasaron.
--   · "FALLÓ: <prueba> | esperado ... | obtenido: ..." → esa prueba falló.
-- IMPORTANTE: esta prueba elimina usuarios de auth.users dentro de la transacción (se revierte al final). Si falla por
-- falta de permiso sobre auth.users, delete_my_account() no puede borrar al usuario de Auth en este proyecto.

do $test$
declare
  v_a uuid := gen_random_uuid();   -- A y B forman la pareja 1 (A elimina su cuenta)
  v_b uuid := gen_random_uuid();
  v_c uuid := gen_random_uuid();   -- C crea una pareja que queda pendiente
  v_d uuid := gen_random_uuid();   -- D nunca tiene pareja
  v_e uuid := gen_random_uuid();   -- E y F forman la pareja 2 (E elimina con una partida abierta)
  v_f uuid := gen_random_uuid();
  v_code text;
  v_couple1 uuid;
  v_s text;
  v_x text;
  v_n1 int;
  v_n2 int;
  v_unlocks1 int;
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

  insert into auth.users (id, aud, role, email, raw_user_meta_data)
  select u, 'authenticated', 'authenticated', 'da-test-' || n || '@example.invalid', jsonb_build_object('display_name', 'Usuario ' || n)
    from (values (v_a, 'a'), (v_b, 'b'), (v_c, 'c'), (v_d, 'd'), (v_e, 'e'), (v_f, 'f')) t (u, n);
  update public.profiles set country_code = 'AR', native_language = 'es', learning_language = 'pl', avatar_key = 'fox' where id in (v_a, v_b, v_c, v_d, v_e, v_f);

  v_code := pg_temp.q('authenticated', v_a, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_b, format($q$select public.join_couple(%L)::text$q$, v_code));
  select couple_id into v_couple1 from public.couple_members where user_id = v_a;
  v_code := pg_temp.q('authenticated', v_e, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_f, format($q$select public.join_couple(%L)::text$q$, v_code));

  -- Actividad de A y B: reto del día, partida de cultura con respuestas, intentos de unión.
  perform pg_temp.q('authenticated', v_a, 'select public.get_today_challenge()::text');
  perform pg_temp.q('authenticated', v_a, 'select public.complete_today_challenge()::text');
  perform pg_temp.q('authenticated', v_a, 'select public.get_achievements()::text');
  v_s := pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('culture-quiz', 'async')).id::text$q$);
  perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, '1')::text$q$, v_s));
  perform pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, 1::smallint, '2')::text$q$, v_s));
  insert into public.join_attempts (user_id) values (v_a), (v_a), (v_b);
  select count(*) into v_n1 from public.question_answers where session_id = v_s::uuid;
  select count(*) into v_unlocks1 from public.achievement_unlocks where user_id = v_a;

  -- ==========================================================================================
  v_report := v_report || E'\n[1] Pareja activa: A elimina su cuenta\n';
  v_report := v_report || pg_temp.expect('antes de eliminar: A tiene datos personales, perfil vigente y usuario de Auth',
    (select (p.display_name = 'Usuario a' and p.country_code = 'AR' and p.avatar_key = 'fox' and p.deleted_at is null)::text from public.profiles p where p.id = v_a)
    || (select count(*)::text from auth.users where id = v_a), '^true1$') || E'\n';
  v_x := pg_temp.q('authenticated', v_a, 'select public.delete_my_account()::text');
  v_report := v_report || pg_temp.expect('delete_my_account devuelve que la pareja fue archivada', v_x, '^\{"couple": "archived"\}$') || E'\n';
  v_report := v_report || pg_temp.expect('el perfil queda como lápida anonimizada (sin nombre, avatar, país ni idiomas; UTC; deleted_at)',
    (select (p.display_name = '—' and p.avatar_key is null and p.country_code is null and p.native_language is null and p.learning_language is null
             and p.timezone = 'UTC' and p.deleted_at is not null)::text from public.profiles p where p.id = v_a), '^true$') || E'\n';
  v_report := v_report || pg_temp.expect('el usuario de Auth ya no existe',
    (select count(*)::text from auth.users where id = v_a), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('sus intentos de unión se borraron y los de B no',
    (select count(*) filter (where user_id = v_a)::text || ':' || count(*) filter (where user_id = v_b)::text from public.join_attempts), '^0:1$') || E'\n';
  v_report := v_report || pg_temp.expect('la pareja queda archivada, con A y B fuera de ella',
    (select (c.ended_at is not null and c.ended_by = v_a)::text || ':' || (select count(*) from public.couple_members m where m.couple_id = c.id and m.left_at is null)
       from public.couples c where c.id = v_couple1), '^true:0$') || E'\n';
  select count(*) into v_n2 from public.question_answers where session_id = v_s::uuid;
  v_report := v_report || pg_temp.expect('el historial se conserva intacto: las respuestas de las dos personas siguen ahí y las FK se cumplen',
    v_n1 || ':' || v_n2 || ':' || (select count(*) from public.question_answers where session_id = v_s::uuid and user_id = v_a)
    || ':' || (select count(*) from public.achievement_unlocks where user_id = v_a) || ':' || v_unlocks1, '^2:2:1:(\d+):\1$') || E'\n';
  v_report := v_report || pg_temp.expect('B conserva el acceso al historial de esa pareja, pero ya no ve el perfil de A',
    pg_temp.q('authenticated', v_b, 'select count(*)::text from public.game_sessions') || pg_temp.q('authenticated', v_b, format($q$select count(*)::text from public.profiles where id = %L$q$, v_a)), '^10$') || E'\n';
  v_report := v_report || pg_temp.expect('B queda libre: puede crear una pareja nueva',
    pg_temp.q('authenticated', v_b, $q$select (public.create_couple('national', 'UTC')).kind$q$), '^national$') || E'\n';
  v_report := v_report || pg_temp.expect('eliminar otra vez recibe not_authenticated (la cuenta ya no existe)',
    pg_temp.q('authenticated', v_a, 'select public.delete_my_account()::text'), '^ERR:28000:not_authenticated$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[2] Un token vigente de una cuenta eliminada no sirve para nada\n';
  v_report := v_report || pg_temp.expect('toda función pública rechaza a la persona eliminada con not_authenticated (salvo la hora del servidor)',
    (select coalesce(string_agg(f.sql, ' | '), 'ninguna') from (values
      ('get_today_challenge()'), ('complete_today_challenge()'), ('get_progress()'), ('get_stats()'), ('get_achievements()'),
      ('start_game_session(''culture-quiz'', ''async'')'), ('submit_answer(gen_random_uuid(), 1::smallint, ''1'')'), ('abandon_game_session(gen_random_uuid())'),
      ('mark_ready(gen_random_uuid())'), ('get_culture_results(gen_random_uuid())'), ('get_escape_state(gen_random_uuid())'),
      ('submit_escape_attempt(gen_random_uuid(), 1::smallint, ''x'')'), ('request_escape_hint(gen_random_uuid(), 1::smallint)'),
      ('reveal_escape_solution(gen_random_uuid(), 1::smallint)'), ('send_escape_note(gen_random_uuid(), ''x'')'),
      ('create_couple(''national'', ''UTC'')'), ('join_couple(''AAAAAAAA'')'), ('leave_couple()'), ('regenerate_invite()'),
      ('update_couple_timezone(''UTC'')'), ('delete_my_account()')) f (sql)
     where pg_temp.q('authenticated', v_a, 'select public.' || f.sql || '::text') !~ '^ERR:28000:not_authenticated'), '^ninguna$') || E'\n';
  v_report := v_report || pg_temp.expect('esa lista cubre todas las funciones públicas que un cliente puede ejecutar (control para funciones futuras)',
    (select string_agg(proname, ',' order by proname) from pg_proc where pronamespace = 'public'::regnamespace and has_function_privilege('authenticated', oid, 'EXECUTE')
        and proname not in ('get_server_time')),
    '^abandon_game_session,complete_today_challenge,create_couple,delete_my_account,get_achievements,get_culture_results,get_escape_state,get_progress,get_stats,get_today_challenge,join_couple,leave_couple,mark_ready,regenerate_invite,request_escape_hint,reveal_escape_solution,send_escape_note,start_game_session,submit_answer,submit_escape_attempt,update_couple_timezone$') || E'\n';
  v_report := v_report || pg_temp.expect('con ese token tampoco se lee el historial de la pareja ni se modifica la lápida',
    pg_temp.q('authenticated', v_a, 'select count(*)::text from public.game_sessions') || '#'
    || pg_temp.q('authenticated', v_a, 'select count(*)::text from public.question_answers') || '#'
    || pg_temp.q('authenticated', v_a, format($q$update public.profiles set display_name = 'Volví' where id = %L returning 1$q$, v_a)),
    '^0#0#ERR:55000:Un perfil eliminado es de solo lectura$') || E'\n';
  v_report := v_report || pg_temp.expect('ni siquiera el rol postgres puede modificar o revivir una lápida',
    pg_temp.q('postgres', null, format($q$update public.profiles set deleted_at = null where id = %L returning 1$q$, v_a)) || '#'
    || pg_temp.q('postgres', null, format($q$update public.profiles set display_name = 'x' where id = %L returning 1$q$, v_a)),
    '^(ERR:55000:Un perfil eliminado es de solo lectura#)ERR:55000:Un perfil eliminado es de solo lectura$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[3] Pareja pendiente y persona sin pareja\n';
  v_code := pg_temp.q('authenticated', v_c, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  v_x := pg_temp.q('authenticated', v_c, 'select public.delete_my_account()::text');
  v_report := v_report || pg_temp.expect('C (pareja pendiente) elimina: la pareja se cancela y no queda ningún rastro de ella',
    v_x || ':' || (select count(*) from public.couples where created_by = v_c)
    || ':' || (select count(*) from public.couple_members where user_id = v_c), '^\{"couple": "cancelled"\}:0:0$') || E'\n';
  v_report := v_report || pg_temp.expect('el código de invitación de una pareja cancelada ya no sirve',
    pg_temp.q('authenticated', v_d, format($q$select public.join_couple(%L)::text$q$, v_code)), '"reason": "invalid_code"') || E'\n';
  v_x := pg_temp.q('authenticated', v_d, 'select public.delete_my_account()::text');
  v_report := v_report || pg_temp.expect('D (sin pareja) elimina: devuelve none y queda anonimizada',
    v_x || ':' || (select (display_name = '—' and deleted_at is not null)::text from public.profiles where id = v_d)
    || ':' || (select count(*) from auth.users where id in (v_c, v_d)), '^\{"couple": "none"\}:true:0$') || E'\n';
  v_report := v_report || pg_temp.expect('anon no puede ejecutar delete_my_account',
    pg_temp.q('anon', null, 'select public.delete_my_account()::text'), '^ERR:42501:') || E'\n';
  v_report := v_report || pg_temp.expect('sin sesión (token sin sub) tampoco',
    pg_temp.q('authenticated', null, 'select public.delete_my_account()::text'), '^ERR:28000:not_authenticated$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[4] Con una partida abierta, la otra persona queda libre\n';
  v_s := pg_temp.q('authenticated', v_e, $q$select (public.start_game_session('culture-quiz', 'async')).id::text$q$);
  perform pg_temp.q('authenticated', v_e, format($q$select public.submit_answer(%L, 1::smallint, '1')::text$q$, v_s));
  v_report := v_report || pg_temp.expect('E elimina con una partida en curso: pareja archivada',
    pg_temp.q('authenticated', v_e, 'select public.delete_my_account()::text'), '^\{"couple": "archived"\}$') || E'\n';
  v_report := v_report || pg_temp.expect('F ya no puede jugar esa partida (sin pareja activa), pero conserva su historial y puede formar otra pareja',
    pg_temp.q('authenticated', v_f, format($q$select public.submit_answer(%L, 2::smallint, '1')::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_f, 'select count(*)::text from public.game_sessions') || '#'
    || pg_temp.q('authenticated', v_f, $q$select (public.create_couple('international', 'UTC')).kind$q$), '^ERR:P0001:no_active_couple#1#international$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[5] Inventario\n';
  v_report := v_report || pg_temp.expect('delete_my_account y las funciones reemplazadas: SECURITY DEFINER, search_path vacío, solo authenticated',
    (select string_agg(proname || ':' || prosecdef || ':' || coalesce(proconfig @> array['search_path=""'], false) || ':' || has_function_privilege('authenticated', oid, 'EXECUTE') || ':' || has_function_privilege('anon', oid, 'EXECUTE')
                       || ':' || (select coalesce(bool_or(a.grantee = 0), false) from aclexplode(proacl) a), ' ' order by proname)
       from pg_proc where pronamespace = 'public'::regnamespace and proname in ('delete_my_account', 'get_culture_results', 'get_escape_state')),
    '^delete_my_account:true:true:true:false:false get_culture_results:true:true:true:false:false get_escape_state:true:true:true:false:false$') || E'\n';
  v_report := v_report || pg_temp.expect('delete_my_account no recibe argumentos: la identidad sale solo de la sesión',
    (select pronargs::text from pg_proc where pronamespace = 'public'::regnamespace and proname = 'delete_my_account'), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('el guarda de perfiles eliminados existe y las FK hacia profiles siguen siendo las conocidas',
    (select count(*)::text from pg_trigger where tgrelid = 'public.profiles'::regclass and tgname = 'profiles_guard_deleted' and not tgisinternal)
    || ':' || (select count(*)::text from pg_constraint where contype = 'f' and confrelid = 'public.profiles'::regclass), '^1:6$') || E'\n';

  raise exception E'RESULTADO OK: todas las pruebas pasaron (los datos de prueba se revirtieron; este error es intencional).\n%', v_report;
end
$test$;
