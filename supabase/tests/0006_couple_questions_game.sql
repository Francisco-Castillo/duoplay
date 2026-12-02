-- Pruebas de "Preguntas de pareja" y la base de partidas (etapa 5, incremento 1).
-- Requiere migraciones 0001 a 0006 y los seeds 0001 a 0003 ya ejecutados.
--
-- CÓMO EJECUTAR: pegar el archivo COMPLETO en el SQL Editor (rol postgres) y ejecutarlo una vez.
-- Una única sentencia DO que simula roles y TERMINA SIEMPRE CON UN "ERROR" A PROPÓSITO para revertir todo.
--   · "RESULTADO OK: ..." seguido de la lista  → todas las pruebas pasaron.
--   · "FALLÓ: <prueba> | esperado ... | obtenido ..." → esa prueba falló.
-- Las carreras entre sesiones simultáneas las cubre supabase/tests/concurrency/ (PostgreSQL local).

do $test$
declare
  v_a uuid := gen_random_uuid();   -- A y B forman la pareja 1
  v_b uuid := gen_random_uuid();
  v_c uuid := gen_random_uuid();   -- C nunca tiene pareja
  v_d uuid := gen_random_uuid();   -- D y E forman la pareja 2
  v_e uuid := gen_random_uuid();
  v_code text;
  v_couple1 uuid;
  v_s1 text;
  v_s2 text;
  v_s3 text;
  v_x text;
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
  select u, 'authenticated', 'authenticated', 'gm-test-' || n || '@example.invalid', jsonb_build_object('display_name', 'Usuario ' || n)
    from (values (v_a, 'a'), (v_b, 'b'), (v_c, 'c'), (v_d, 'd'), (v_e, 'e')) t (u, n);
  update public.profiles set country_code = 'AR', native_language = 'es' where id in (v_a, v_b, v_c, v_d, v_e);

  v_code := pg_temp.q('authenticated', v_a, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_b, format($q$select public.join_couple(%L)::text$q$, v_code));
  v_code := pg_temp.q('authenticated', v_d, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_e, format($q$select public.join_couple(%L)::text$q$, v_code));
  select couple_id into v_couple1 from public.couple_members where user_id = v_a;

  -- ==========================================================================================
  v_report := v_report || E'\n[1] Acceso\n';
  v_report := v_report || pg_temp.expect('anon no puede ejecutar las funciones',
    pg_temp.q('anon', null, $q$select public.start_game_session('couple-questions', 'async')::text$q$)
    || pg_temp.q('anon', null, $q$select public.submit_answer(gen_random_uuid(), 1::smallint, 'x')::text$q$)
    || pg_temp.q('anon', null, 'select public.abandon_game_session(gen_random_uuid())::text'),
    '^ERR:42501:permission denied for function start_game_sessionERR:42501:permission denied for function submit_answerERR:42501:permission denied for function abandon_game_session$') || E'\n';
  v_report := v_report || pg_temp.expect('sin identidad: not_authenticated',
    pg_temp.q('authenticated', null, $q$select public.start_game_session('couple-questions', 'async')::text$q$), '^ERR:28000:not_authenticated$') || E'\n';
  v_report := v_report || pg_temp.expect('sin pareja activa: no_active_couple (start, submit y abandon)',
    pg_temp.q('authenticated', v_c, $q$select public.start_game_session('couple-questions', 'async')::text$q$)
    || pg_temp.q('authenticated', v_c, $q$select public.submit_answer(gen_random_uuid(), 1::smallint, 'x')::text$q$)
    || pg_temp.q('authenticated', v_c, 'select public.abandon_game_session(gen_random_uuid())::text'),
    '^(ERR:P0001:no_active_couple){3}$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[2] Los clientes no escriben directamente\n';
  v_report := v_report || pg_temp.expect('authenticated no puede borrar en ninguna tabla de partidas ni modificar partidas',
    pg_temp.q('authenticated', v_a, 'delete from public.game_sessions') || pg_temp.q('authenticated', v_a, 'delete from public.game_participants')
    || pg_temp.q('authenticated', v_a, 'delete from public.question_bank') || pg_temp.q('authenticated', v_a, 'delete from public.session_questions')
    || pg_temp.q('authenticated', v_a, 'delete from public.question_answers') || pg_temp.q('authenticated', v_a, 'update public.game_sessions set created_at = now()'),
    '^(ERR:42501:permission denied for table [a-z_]+){6}$') || E'\n';
  v_report := v_report || pg_temp.expect('no se puede insertar directamente (ni una partida ni una respuesta)',
    pg_temp.q('authenticated', v_a, format($q$insert into public.game_sessions (couple_id, game_type, mode, created_by) values (%L, 'couple-questions', 'async', %L)$q$, v_couple1, v_a))
    || pg_temp.q('authenticated', v_a, $q$insert into public.question_answers (session_id, couple_id, position, user_id, answer) values (gen_random_uuid(), gen_random_uuid(), 1, gen_random_uuid(), 'x')$q$),
    '^(ERR:42501:permission denied for table [a-z_]+){2}$') || E'\n';
  v_report := v_report || pg_temp.expect('anon no lee las tablas de partidas',
    pg_temp.q('anon', null, 'select count(*)::text from public.question_bank') || pg_temp.q('anon', null, 'select count(*)::text from public.game_sessions'),
    '^(ERR:42501:permission denied for table [a-z_]+){2}$') || E'\n';
  v_report := v_report || pg_temp.expect('el banco de preguntas es legible con sesión (24 de pareja del seed)',
    pg_temp.q('authenticated', v_c, 'select count(*)::text from public.question_bank where game_type = ''couple-questions'''), '^24$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[3] start_game_session\n';
  v_report := v_report || pg_temp.expect('juego y modo no soportados',
    pg_temp.q('authenticated', v_a, $q$select public.start_game_session('otro-juego', 'async')::text$q$)
    || pg_temp.q('authenticated', v_a, $q$select public.start_game_session('couple-questions', 'turnos')::text$q$)
    || pg_temp.q('authenticated', v_a, $q$select public.start_game_session(null, null)::text$q$),
    '^ERR:22023:unsupported_gameERR:22023:unsupported_modeERR:22023:unsupported_game$') || E'\n';
  v_s1 := pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('couple-questions', 'async')).id::text$q$);
  v_report := v_report || pg_temp.expect('A inicia una partida', v_s1, '^[0-9a-f-]{36}$') || E'\n';
  v_report := v_report || pg_temp.expect('la partida tiene 5 preguntas, 2 participantes y está en curso, modo asíncrono',
    (select (select count(*) from public.session_questions where session_id = s.id)::text || '/' || (select count(*) from public.game_participants where session_id = s.id)::text || '/' || s.status || '/' || s.mode
       from public.game_sessions s where s.id::text = v_s1), '^5/2/in_progress/async$') || E'\n';
  v_report := v_report || pg_temp.expect('los dos participantes son A y B, sin XP todavía',
    (select string_agg(user_id::text || ':' || xp_awarded, ',' order by user_id) from public.game_participants where session_id::text = v_s1),
    '^' || (select string_agg(u::text || ':0', ',' order by u) from unnest(array[v_a, v_b]) u) || '$') || E'\n';
  v_report := v_report || pg_temp.expect('B no puede iniciar otra mientras haya una en curso',
    pg_temp.q('authenticated', v_b, $q$select public.start_game_session('couple-questions', 'async')::text$q$), '^ERR:P0001:session_in_progress$') || E'\n';
  v_report := v_report || pg_temp.expect('la otra pareja inicia la suya sin problema',
    pg_temp.q('authenticated', v_d, $q$select (public.start_game_session('couple-questions', 'async')).id::text$q$), '^[0-9a-f-]{36}$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[4] submit_answer: validaciones\n';
  v_report := v_report || pg_temp.expect('respuesta vacía, de solo espacios o nula',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, '')::text$q$, v_s1))
    || pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, '   ')::text$q$, v_s1))
    || pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, null)::text$q$, v_s1)),
    '^(ERR:22023:invalid_answer){3}$') || E'\n';
  v_report := v_report || pg_temp.expect('respuesta de más de 500 caracteres',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, repeat('x', 501))::text$q$, v_s1)), '^ERR:22023:invalid_answer$') || E'\n';
  v_report := v_report || pg_temp.expect('pregunta inexistente en la partida',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 9::smallint, 'hola')::text$q$, v_s1)), '^ERR:P0001:question_not_found$') || E'\n';
  v_report := v_report || pg_temp.expect('una partida inexistente o de otra pareja no se puede responder',
    pg_temp.q('authenticated', v_d, format($q$select public.submit_answer(%L, 1::smallint, 'hola')::text$q$, v_s1))
    || pg_temp.q('authenticated', v_a, $q$select public.submit_answer(gen_random_uuid(), 1::smallint, 'hola')::text$q$),
    '^(ERR:P0001:session_not_open){2}$') || E'\n';
  v_report := v_report || pg_temp.expect('nada de lo rechazado quedó guardado',
    (select count(*)::text from public.question_answers where session_id::text = v_s1), '^0$') || E'\n';
  perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, '  hola mundo  ')::text$q$, v_s1));
  v_report := v_report || pg_temp.expect('la respuesta se guarda sin espacios en los extremos',
    (select answer from public.question_answers where session_id::text = v_s1 and user_id = v_a and position = 1), '^hola mundo$') || E'\n';
  v_report := v_report || pg_temp.expect('una respuesta no se modifica: ya respondida',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, 'otra cosa')::text$q$, v_s1)), '^ERR:P0001:already_answered$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[5] Visibilidad de respuestas (RLS)\n';
  v_report := v_report || pg_temp.expect('A ve su propia respuesta',
    pg_temp.q('authenticated', v_a, format($q$select count(*)::text from public.question_answers where session_id = %L$q$, v_s1)), '^1$') || E'\n';
  v_report := v_report || pg_temp.expect('B NO ve la respuesta de A a una pregunta que todavía no respondió',
    pg_temp.q('authenticated', v_b, format($q$select count(*)::text from public.question_answers where session_id = %L$q$, v_s1)), '^0$') || E'\n';
  perform pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, 2::smallint, 'respuesta de B')::text$q$, v_s1));
  v_report := v_report || pg_temp.expect('B respondió otra pregunta: sigue sin ver la respuesta de A a la 1',
    pg_temp.q('authenticated', v_b, format($q$select string_agg(position::text, ',' order by position) from public.question_answers where session_id = %L$q$, v_s1)), '^2$') || E'\n';
  perform pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, 1::smallint, 'respuesta de B a la 1')::text$q$, v_s1));
  v_report := v_report || pg_temp.expect('B respondió la 1: ahora ve la de A (y la suya)',
    pg_temp.q('authenticated', v_b, format($q$select count(*)::text from public.question_answers where session_id = %L and position = 1$q$, v_s1)), '^2$') || E'\n';
  v_report := v_report || pg_temp.expect('A ve las dos respuestas a la 1 (ya respondió) pero ninguna a la 2 de B (todavía no la respondió)',
    pg_temp.q('authenticated', v_a, format($q$select string_agg(position::text, ',' order by position) from public.question_answers where session_id = %L$q$, v_s1)), '^1,1$') || E'\n';
  v_report := v_report || pg_temp.expect('la otra pareja y quien no tiene pareja no ven nada de esta partida',
    pg_temp.q('authenticated', v_d, format($q$select count(*)::text from public.question_answers where session_id = %L$q$, v_s1))
    || pg_temp.q('authenticated', v_c, format($q$select count(*)::text from public.question_answers where session_id = %L$q$, v_s1))
    || pg_temp.q('authenticated', v_d, format($q$select count(*)::text from public.session_questions where session_id = %L$q$, v_s1))
    || pg_temp.q('authenticated', v_c, format($q$select count(*)::text from public.game_sessions where id = %L$q$, v_s1)), '^0000$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[6] Completar la partida: XP una sola vez\n';
  for i in 3..5 loop
    perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, %s::smallint, 'A %s')::text$q$, v_s1, i, i));
    perform pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, %s::smallint, 'B %s')::text$q$, v_s1, i, i));
  end loop;
  v_report := v_report || pg_temp.expect('con una pregunta de A pendiente (la 2), la partida sigue en curso y sin XP',
    (select s.status || '/' || (select sum(xp_awarded) from public.game_participants where session_id = s.id) from public.game_sessions s where s.id::text = v_s1), '^in_progress/0$') || E'\n';
  v_x := pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 2::smallint, 'A 2')::text$q$, v_s1));
  v_report := v_report || pg_temp.expect('la última respuesta completa la partida', v_x, '"status": "completed"') || E'\n';
  v_report := v_report || pg_temp.expect('queda completada, con fecha de cierre y 20 XP para cada persona',
    (select s.status || '/' || (s.ended_at is not null)::text || '/' || (select string_agg(xp_awarded::text, ',') from public.game_participants where session_id = s.id)
       from public.game_sessions s where s.id::text = v_s1), '^completed/true/20,20$') || E'\n';
  v_report := v_report || pg_temp.expect('XP individual 20 y de la pareja 40 (los juegos suman en get_progress)',
    pg_temp.q('authenticated', v_a, $q$select (public.get_progress()->>'my_xp') || '/' || (public.get_progress()->>'couple_xp')$q$), '^20/40$') || E'\n';
  v_report := v_report || pg_temp.expect('completada la partida, los dos ven las 10 respuestas',
    pg_temp.q('authenticated', v_a, format($q$select count(*)::text from public.question_answers where session_id = %L$q$, v_s1))
    || pg_temp.q('authenticated', v_b, format($q$select count(*)::text from public.question_answers where session_id = %L$q$, v_s1)), '^1010$') || E'\n';
  v_report := v_report || pg_temp.expect('una partida completada no se puede responder ni abandonar',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, 'tarde')::text$q$, v_s1))
    || pg_temp.q('authenticated', v_a, format($q$select public.abandon_game_session(%L)::text$q$, v_s1)), '^(ERR:P0001:session_not_open){2}$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[7] Nueva partida, abandono y sin repeticiones\n';
  v_s2 := pg_temp.q('authenticated', v_b, $q$select (public.start_game_session('couple-questions', 'async')).id::text$q$);
  v_report := v_report || pg_temp.expect('tras completar se puede iniciar otra', v_s2, '^[0-9a-f-]{36}$') || E'\n';
  v_report := v_report || pg_temp.expect('la nueva partida no repite ninguna pregunta de la anterior',
    (select count(*)::text from public.session_questions n join public.session_questions o on o.question_id = n.question_id
      where n.session_id::text = v_s2 and o.session_id::text = v_s1), '^0$') || E'\n';
  perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, 'a medias')::text$q$, v_s2));
  v_report := v_report || pg_temp.expect('otra pareja no puede abandonar esta partida',
    pg_temp.q('authenticated', v_d, format($q$select public.abandon_game_session(%L)::text$q$, v_s2)), '^ERR:P0001:session_not_open$') || E'\n';
  v_x := pg_temp.q('authenticated', v_b, format($q$select (public.abandon_game_session(%L)).status$q$, v_s2));
  v_report := v_report || pg_temp.expect('B abandona la partida de A y B: queda abandonada', v_x, '^abandoned$') || E'\n';
  v_x := pg_temp.q('authenticated', v_a, $q$select (public.get_progress()->>'my_xp') || '/' || (public.get_progress()->>'couple_xp')$q$);
  v_report := v_report || pg_temp.expect('abandonar no da XP ni penaliza (siguen 20/40) y fija la fecha de cierre',
    v_x || (select '/' || (ended_at is not null)::text from public.game_sessions where id::text = v_s2), '^20/40/true$') || E'\n';
  v_report := v_report || pg_temp.expect('una partida abandonada no se responde ni se vuelve a abandonar',
    pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, 2::smallint, 'tarde')::text$q$, v_s2))
    || pg_temp.q('authenticated', v_b, format($q$select public.abandon_game_session(%L)::text$q$, v_s2)), '^(ERR:P0001:session_not_open){2}$') || E'\n';
  v_report := v_report || pg_temp.expect('de una partida abandonada, A conserva lo suyo y B no ve la respuesta a una pregunta que no respondió',
    pg_temp.q('authenticated', v_a, format($q$select count(*)::text from public.question_answers where session_id = %L$q$, v_s2))
    || pg_temp.q('authenticated', v_b, format($q$select count(*)::text from public.question_answers where session_id = %L$q$, v_s2)), '^10$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[8] Guardas de integridad (incluso para el rol postgres)\n';
  v_s3 := pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('couple-questions', 'async')).id::text$q$);
  v_report := v_report || pg_temp.expect('una respuesta no se modifica ni se borra',
    pg_temp.q('postgres', null, $q$update public.question_answers set answer = 'x'$q$) || pg_temp.q('postgres', null, 'delete from public.question_answers'), '^(ERR:55000:.*){2}$') || E'\n';
  v_report := v_report || pg_temp.expect('una partida y sus preguntas no se borran',
    pg_temp.q('postgres', null, 'delete from public.game_sessions') || pg_temp.q('postgres', null, 'delete from public.session_questions') || pg_temp.q('postgres', null, 'delete from public.game_participants'),
    '^(ERR:55000:.*){3}$') || E'\n';
  v_report := v_report || pg_temp.expect('una partida terminada no cambia de estado',
    pg_temp.q('postgres', null, format($q$update public.game_sessions set status = 'abandoned', ended_at = now() where id = %L$q$, v_s1)), '^ERR:55000:') || E'\n';
  v_report := v_report || pg_temp.expect('no se puede completar sin todas las respuestas',
    pg_temp.q('postgres', null, format($q$update public.game_sessions set status = 'completed', ended_at = now() where id = %L$q$, v_s3)), '^ERR:55000:.*todas las respuestas') || E'\n';
  v_report := v_report || pg_temp.expect('el XP no se otorga con la partida en curso',
    pg_temp.q('postgres', null, format($q$update public.game_participants set xp_awarded = 5 where session_id = %L$q$, v_s3)), '^ERR:55000:') || E'\n';
  v_report := v_report || pg_temp.expect('el XP ya otorgado no se modifica',
    pg_temp.q('postgres', null, format($q$update public.game_participants set xp_awarded = 99 where session_id = %L$q$, v_s1)), '^ERR:55000:') || E'\n';
  v_report := v_report || pg_temp.expect('no hay dos partidas en curso del mismo juego en una pareja',
    pg_temp.q('postgres', null, format($q$insert into public.game_sessions (couple_id, game_type, mode, created_by) values (%L, 'couple-questions', 'async', %L)$q$, v_couple1, v_a)), '^ERR:23505:') || E'\n';
  v_report := v_report || pg_temp.expect('no se registra una respuesta de alguien que no juega esa partida',
    pg_temp.q('postgres', null, format($q$insert into public.question_answers (session_id, couple_id, position, user_id, answer) values (%L, %L, 1, %L, 'x')$q$, v_s3, v_couple1, v_c)), '^ERR:23503:') || E'\n';
  v_report := v_report || pg_temp.expect('una partida siempre nace en curso',
    pg_temp.q('postgres', null, format($q$insert into public.game_sessions (couple_id, game_type, mode, status, created_by, ended_at) values (%L, 'couple-questions', 'async', 'abandoned', %L, now())$q$, v_couple1, v_a)), '^ERR:55000:') || E'\n';
  v_report := v_report || pg_temp.expect('modos y juegos inválidos se rechazan',
    pg_temp.q('postgres', null, format($q$insert into public.game_sessions (couple_id, game_type, mode, created_by) values (%L, 'Mal Juego', 'async', %L)$q$, v_couple1, v_a))
    || pg_temp.q('postgres', null, format($q$insert into public.game_sessions (couple_id, game_type, mode, created_by) values (%L, 'couple-questions', 'turnos', %L)$q$, v_couple1, v_a)),
    '^(ERR:23514:.*){2}$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[9] Pareja archivada: historial de solo lectura\n';
  perform pg_temp.q('authenticated', v_a, 'select public.leave_couple()');
  v_report := v_report || pg_temp.expect('tras archivar no se inicia, responde ni abandona',
    pg_temp.q('authenticated', v_b, $q$select public.start_game_session('couple-questions', 'async')::text$q$)
    || pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, 1::smallint, 'tarde')::text$q$, v_s3))
    || pg_temp.q('authenticated', v_b, format($q$select public.abandon_game_session(%L)::text$q$, v_s3)), '^(ERR:P0001:no_active_couple){3}$') || E'\n';
  v_report := v_report || pg_temp.expect('ni siquiera con acceso directo se agrega una respuesta a la partida en curso de una pareja archivada',
    pg_temp.q('postgres', null, format($q$insert into public.question_answers (session_id, couple_id, position, user_id, answer) values (%L, %L, 1, %L, 'x')$q$, v_s3, v_couple1, v_b)), '^ERR:55000:') || E'\n';
  v_report := v_report || pg_temp.expect('el historial sigue siendo legible para los dos (3 partidas)',
    pg_temp.q('authenticated', v_a, 'select count(*)::text from public.game_sessions') || pg_temp.q('authenticated', v_b, 'select count(*)::text from public.game_sessions'), '^33$') || E'\n';
  v_report := v_report || pg_temp.expect('el XP individual se conserva tras archivar; el de pareja deja de existir',
    pg_temp.q('authenticated', v_b, $q$select (public.get_progress()->>'my_xp') || '/' || coalesce(public.get_progress()->>'couple_xp', 'null')$q$), '^20/null$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[10] Inventario\n';
  v_report := v_report || pg_temp.expect('las tres funciones nuevas: SECURITY DEFINER, search_path vacío, solo authenticated',
    (select string_agg(proname || ':' || prosecdef || ':' || coalesce(proconfig @> array['search_path=""'], false) || ':' || has_function_privilege('authenticated', oid, 'EXECUTE') || ':' || has_function_privilege('anon', oid, 'EXECUTE')
                       || ':' || (select coalesce(bool_or(a.grantee = 0), false) from aclexplode(proacl) a), ' ' order by proname)
       from pg_proc where pronamespace = 'public'::regnamespace and proname in ('start_game_session', 'submit_answer', 'abandon_game_session')),
    '^abandon_game_session:true:true:true:false:false start_game_session:true:true:true:false:false submit_answer:true:true:true:false:false$') || E'\n';
  v_report := v_report || pg_temp.expect('ninguna recibe un identificador de usuario; los parámetros son solo los datos de la operación',
    (select string_agg(proname || '(' || coalesce(array_to_string(proargnames, ','), '') || ')', ' ' order by proname)
       from pg_proc where pronamespace = 'public'::regnamespace and proname in ('start_game_session', 'submit_answer', 'abandon_game_session')),
    '^abandon_game_session\(p_session_id\) start_game_session\(p_game_type,p_mode,p_time_limit_seconds\) submit_answer\(p_session_id,p_position,p_answer\)$') || E'\n';
  v_report := v_report || pg_temp.expect('las cinco tablas nuevas tienen RLS y exactamente una política (de lectura)',
    (select string_agg(c.relname || ':' || c.relrowsecurity || ':' || (select count(*) from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname and p.cmd = 'SELECT') || ':' || (select count(*) from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname), ' ' order by c.relname)
       from pg_class c where c.relnamespace = 'public'::regnamespace and c.relname in ('game_sessions', 'game_participants', 'question_bank', 'session_questions', 'question_answers')),
    '^game_participants:true:1:1 game_sessions:true:1:1 question_answers:true:1:1 question_bank:true:1:1 session_questions:true:1:1$') || E'\n';
  v_report := v_report || pg_temp.expect('los clientes solo tienen SELECT sobre las tablas nuevas',
    (select count(*)::text from information_schema.role_table_grants where table_schema = 'public'
        and table_name in ('game_sessions', 'game_participants', 'question_bank', 'session_questions', 'question_answers')
        and grantee in ('anon', 'authenticated', 'PUBLIC') and privilege_type <> 'SELECT'), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('get_progress sigue ejecutable solo por authenticated',
    (select has_function_privilege('authenticated', 'public.get_progress()', 'EXECUTE')::text || has_function_privilege('anon', 'public.get_progress()', 'EXECUTE')::text), '^truefalse$') || E'\n';
  v_report := v_report || pg_temp.expect('el banco tiene 24 preguntas activas con texto en es y pl',
    (select count(*)::text from public.question_bank where game_type = 'couple-questions' and is_active and text_es <> '' and text_pl <> ''), '^24$') || E'\n';

  raise exception E'RESULTADO OK: todas las pruebas pasaron (los datos de prueba se revirtieron; este error es intencional).\n%', v_report;
end
$test$;
