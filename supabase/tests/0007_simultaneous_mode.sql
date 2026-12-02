-- Pruebas del modo simultáneo de "Preguntas de pareja" (etapa 5, incremento 2).
-- Requiere migraciones 0001 a 0007 y los seeds 0001 a 0003 ya ejecutados.
--
-- CÓMO EJECUTAR: pegar el archivo COMPLETO en el SQL Editor (rol postgres) y ejecutarlo una vez.
-- Una única sentencia DO que simula roles y TERMINA SIEMPRE CON UN "ERROR" A PROPÓSITO para revertir todo.
--   · "RESULTADO OK: ..." seguido de la lista  → todas las pruebas pasaron.
--   · "FALLÓ: <prueba> | esperado ... | obtenido ..." → esa prueba falló.
-- Las carreras entre sesiones simultáneas las cubre supabase/tests/concurrency/ (PostgreSQL local).
-- El paso del tiempo se simula moviendo round_deadline (con los guardas desactivados solo dentro de la prueba,
-- que se revierte). La entrega real de avisos de Realtime no se puede probar aquí (se verifica en Supabase).

do $test$
declare
  v_a uuid := gen_random_uuid();   -- A y B forman la pareja 1
  v_b uuid := gen_random_uuid();
  v_c uuid := gen_random_uuid();   -- C nunca tiene pareja
  v_d uuid := gen_random_uuid();   -- D y E forman la pareja 2
  v_e uuid := gen_random_uuid();
  v_code text;
  v_couple1 uuid;
  v_s text;
  v_s2 text;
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
  select u, 'authenticated', 'authenticated', 'sm-test-' || n || '@example.invalid', jsonb_build_object('display_name', 'Usuario ' || n)
    from (values (v_a, 'a'), (v_b, 'b'), (v_c, 'c'), (v_d, 'd'), (v_e, 'e')) t (u, n);
  update public.profiles set country_code = 'AR', native_language = 'es' where id in (v_a, v_b, v_c, v_d, v_e);

  v_code := pg_temp.q('authenticated', v_a, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_b, format($q$select public.join_couple(%L)::text$q$, v_code));
  v_code := pg_temp.q('authenticated', v_d, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_e, format($q$select public.join_couple(%L)::text$q$, v_code));
  select couple_id into v_couple1 from public.couple_members where user_id = v_a;

  -- ==========================================================================================
  v_report := v_report || E'\n[1] Acceso\n';
  v_report := v_report || pg_temp.expect('anon no puede ejecutar mark_ready, get_server_time ni iniciar una partida',
    pg_temp.q('anon', null, 'select public.mark_ready(gen_random_uuid())::text') || pg_temp.q('anon', null, 'select public.get_server_time()::text')
    || pg_temp.q('anon', null, $q$select public.start_game_session('couple-questions', 'simultaneous', 60)::text$q$),
    '^ERR:42501:permission denied for function mark_readyERR:42501:permission denied for function get_server_timeERR:42501:permission denied for function start_game_session$') || E'\n';
  v_report := v_report || pg_temp.expect('sin identidad: not_authenticated',
    pg_temp.q('authenticated', null, 'select public.mark_ready(gen_random_uuid())::text'), '^ERR:28000:not_authenticated$') || E'\n';
  v_report := v_report || pg_temp.expect('sin pareja activa: no_active_couple',
    pg_temp.q('authenticated', v_c, 'select public.mark_ready(gen_random_uuid())::text'), '^ERR:P0001:no_active_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('get_server_time devuelve la hora del servidor a cualquier sesión',
    pg_temp.q('authenticated', v_c, $q$select (abs(extract(epoch from (public.get_server_time() - clock_timestamp()))) < 5)::text$q$), '^true$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[2] start_game_session en modo simultáneo\n';
  v_report := v_report || pg_temp.expect('límites de tiempo inválidos (menos de 15, más de 600, o en una asíncrona)',
    pg_temp.q('authenticated', v_a, $q$select public.start_game_session('couple-questions', 'simultaneous', 10)::text$q$)
    || pg_temp.q('authenticated', v_a, $q$select public.start_game_session('couple-questions', 'simultaneous', 601)::text$q$)
    || pg_temp.q('authenticated', v_a, $q$select public.start_game_session('couple-questions', 'async', 60)::text$q$),
    '^(ERR:22023:invalid_time_limit){3}$') || E'\n';
  v_s := pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('couple-questions', 'simultaneous', 60)).id::text$q$);
  v_report := v_report || pg_temp.expect('A crea una sala de espera', v_s, '^[0-9a-f-]{36}$') || E'\n';
  v_report := v_report || pg_temp.expect('queda en lobby, simultánea, con límite de 60 s, 5 preguntas y sin ronda',
    (select s.status || '/' || s.mode || '/' || s.time_limit_seconds || '/' || (select count(*) from public.session_questions where session_id = s.id) || '/' || (s.current_round is null)::text || '/' || (s.round_deadline is null)::text || '/' || (s.started_at is null)::text
       from public.game_sessions s where s.id::text = v_s), '^lobby/simultaneous/60/5/true/true/true$') || E'\n';
  v_report := v_report || pg_temp.expect('quien invita queda lista (1) y la otra persona no (0)',
    (select string_agg(case when user_id = v_a then 'a' else 'b' end || ready_for, ',' order by user_id = v_a desc) from public.game_participants where session_id::text = v_s), '^a1,b0$') || E'\n';
  v_report := v_report || pg_temp.expect('mientras haya una sala abierta no se crea otra (ni asíncrona)',
    pg_temp.q('authenticated', v_b, $q$select public.start_game_session('couple-questions', 'async')::text$q$)
    || pg_temp.q('authenticated', v_b, $q$select public.start_game_session('couple-questions', 'simultaneous', 60)::text$q$), '^(ERR:P0001:session_in_progress){2}$') || E'\n';
  v_report := v_report || pg_temp.expect('B ve la invitación (la sala y su estado "listo")',
    pg_temp.q('authenticated', v_b, format($q$select s.status || '/' || (select count(*) from public.game_participants where session_id = s.id and ready_for = 1) from public.game_sessions s where s.id = %L$q$, v_s)), '^lobby/1$') || E'\n';
  v_report := v_report || pg_temp.expect('la otra pareja no ve la invitación',
    pg_temp.q('authenticated', v_d, format($q$select count(*)::text from public.game_sessions where id = %L$q$, v_s)), '^0$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[3] Sala de espera y estado "listo"\n';
  v_report := v_report || pg_temp.expect('no se responde desde la sala de espera',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, 'x')::text$q$, v_s)), '^ERR:P0001:session_not_open$') || E'\n';
  v_report := v_report || pg_temp.expect('otra pareja no puede marcar listo ni cancelar',
    pg_temp.q('authenticated', v_d, format($q$select public.mark_ready(%L)::text$q$, v_s)) || pg_temp.q('authenticated', v_d, format($q$select public.abandon_game_session(%L)::text$q$, v_s)), '^(ERR:P0001:session_not_open){2}$') || E'\n';
  v_x := pg_temp.q('authenticated', v_a, format($q$select public.mark_ready(%L)::text$q$, v_s));
  v_report := v_report || pg_temp.expect('A marca listo otra vez: idempotente, sigue en lobby', v_x, '"status": "lobby"') || E'\n';
  v_report := v_report || pg_temp.expect('B sigue sin estar listo',
    (select ready_for::text from public.game_participants where session_id::text = v_s and user_id = v_b), '^0$') || E'\n';
  v_x := pg_temp.q('authenticated', v_b, format($q$select public.mark_ready(%L)::text$q$, v_s));
  v_report := v_report || pg_temp.expect('con las dos listas empieza la ronda 1', v_x, '"status": "in_progress".*"current_round": 1|"current_round": 1.*"status": "in_progress"') || E'\n';
  v_report := v_report || pg_temp.expect('el plazo es de unos 60 s desde ahora y se fijó started_at',
    (select (round_deadline > clock_timestamp() + interval '55 seconds' and round_deadline < clock_timestamp() + interval '65 seconds' and started_at is not null)::text
       from public.game_sessions where id::text = v_s), '^true$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[4] Ronda 1: responder, cerrar, revelar y continuar\n';
  v_report := v_report || pg_temp.expect('solo se responde la pregunta de la ronda actual',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 2::smallint, 'x')::text$q$, v_s)), '^ERR:P0001:wrong_round$') || E'\n';
  perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, 'A r1')::text$q$, v_s));
  v_report := v_report || pg_temp.expect('con la ronda abierta B no ve la respuesta de A',
    pg_temp.q('authenticated', v_b, format($q$select count(*)::text from public.question_answers where session_id = %L$q$, v_s)), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('no se puede continuar con la ronda abierta',
    pg_temp.q('authenticated', v_a, format($q$select public.mark_ready(%L)::text$q$, v_s)), '^ERR:P0001:round_not_closed$') || E'\n';
  v_report := v_report || pg_temp.expect('A no puede responder dos veces',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, 'otra')::text$q$, v_s)), '^ERR:P0001:already_answered$') || E'\n';
  perform pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, 1::smallint, 'B r1')::text$q$, v_s));
  v_report := v_report || pg_temp.expect('con las dos respuestas la ronda cierra y los dos ven las dos respuestas',
    pg_temp.q('authenticated', v_a, format($q$select count(*)::text from public.question_answers where session_id = %L$q$, v_s))
    || pg_temp.q('authenticated', v_b, format($q$select count(*)::text from public.question_answers where session_id = %L$q$, v_s)), '^22$') || E'\n';
  v_report := v_report || pg_temp.expect('cerrada la ronda ya no se responde',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, 'tarde')::text$q$, v_s)), '^ERR:P0001:round_closed$') || E'\n';
  v_x := pg_temp.q('authenticated', v_a, format($q$select public.mark_ready(%L)::text$q$, v_s));
  v_report := v_report || pg_temp.expect('A continúa: la ronda sigue siendo la 1 hasta que continúe B', v_x, '"current_round": 1') || E'\n';
  v_x := pg_temp.q('authenticated', v_b, format($q$select public.mark_ready(%L)::text$q$, v_s));
  v_report := v_report || pg_temp.expect('B continúa: empieza la ronda 2', v_x, '"current_round": 2') || E'\n';
  v_report := v_report || pg_temp.expect('en la ronda 2 el plazo se reinicia (unos 60 s)',
    (select (round_deadline > clock_timestamp() + interval '55 seconds')::text from public.game_sessions where id::text = v_s), '^true$') || E'\n';
  v_report := v_report || pg_temp.expect('las respuestas de una ronda pasada siguen visibles para los dos',
    pg_temp.q('authenticated', v_a, format($q$select count(*)::text from public.question_answers where session_id = %L and position = 1$q$, v_s))
    || pg_temp.q('authenticated', v_b, format($q$select count(*)::text from public.question_answers where session_id = %L and position = 1$q$, v_s)), '^22$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[5] Tiempo vencido (sin castigo)\n';
  perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 2::smallint, 'A r2')::text$q$, v_s));
  alter table public.game_sessions disable trigger user;
  update public.game_sessions set round_deadline = clock_timestamp() - interval '10 seconds' where id::text = v_s;
  alter table public.game_sessions enable trigger user;
  v_report := v_report || pg_temp.expect('vencido el plazo, B ve la respuesta de A aunque no respondió',
    pg_temp.q('authenticated', v_b, format($q$select count(*)::text from public.question_answers where session_id = %L and position = 2$q$, v_s)), '^1$') || E'\n';
  v_report := v_report || pg_temp.expect('vencido el plazo, B ya no puede responder',
    pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, 2::smallint, 'tarde')::text$q$, v_s)), '^ERR:P0001:round_closed$') || E'\n';
  perform pg_temp.q('authenticated', v_a, format($q$select public.mark_ready(%L)::text$q$, v_s));
  v_x := pg_temp.q('authenticated', v_b, format($q$select public.mark_ready(%L)::text$q$, v_s));
  v_report := v_report || pg_temp.expect('las dos continúan: ronda 3 aunque B no respondió la 2', v_x, '"current_round": 3') || E'\n';

  alter table public.game_sessions disable trigger user;
  update public.game_sessions set round_deadline = clock_timestamp() - interval '1 second' where id::text = v_s;
  alter table public.game_sessions enable trigger user;
  perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 3::smallint, 'A r3')::text$q$, v_s));
  v_report := v_report || pg_temp.expect('dentro de los 3 s de tolerancia la ronda aún no cerró: no se ve la respuesta ajena ni se continúa',
    pg_temp.q('authenticated', v_b, format($q$select count(*)::text from public.question_answers where session_id = %L and position = 3$q$, v_s))
    || pg_temp.q('authenticated', v_b, format($q$select public.mark_ready(%L)::text$q$, v_s)), '^0ERR:P0001:round_not_closed$') || E'\n';
  v_x := pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, 3::smallint, 'B r3')::text$q$, v_s));
  v_report := v_report || pg_temp.expect('dentro de la tolerancia B todavía puede responder', v_x, '"status": "in_progress"') || E'\n';
  perform pg_temp.q('authenticated', v_a, format($q$select public.mark_ready(%L)::text$q$, v_s));
  perform pg_temp.q('authenticated', v_b, format($q$select public.mark_ready(%L)::text$q$, v_s));

  -- ==========================================================================================
  v_report := v_report || E'\n[6] Completar la partida simultánea\n';
  for i in 4..5 loop
    perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, %s::smallint, 'A r%s')::text$q$, v_s, i, i));
    perform pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, %s::smallint, 'B r%s')::text$q$, v_s, i, i));
    perform pg_temp.q('authenticated', v_a, format($q$select public.mark_ready(%L)::text$q$, v_s));
    if i = 4 then
      perform pg_temp.q('authenticated', v_b, format($q$select public.mark_ready(%L)::text$q$, v_s));
    end if;
  end loop;
  v_report := v_report || pg_temp.expect('en la última ronda, con una sola persona lista, sigue en curso y sin XP',
    (select s.status || '/' || s.current_round || '/' || (select sum(xp_awarded) from public.game_participants where session_id = s.id) from public.game_sessions s where s.id::text = v_s), '^in_progress/5/0$') || E'\n';
  v_x := pg_temp.q('authenticated', v_b, format($q$select public.mark_ready(%L)::text$q$, v_s));
  v_report := v_report || pg_temp.expect('con las dos listas la partida se completa', v_x, '"status": "completed"') || E'\n';
  v_report := v_report || pg_temp.expect('queda completada con fecha de cierre y 20 XP para cada una (aunque B no respondió la ronda 2)',
    (select s.status || '/' || (s.ended_at is not null)::text || '/' || (select string_agg(xp_awarded::text, ',') from public.game_participants where session_id = s.id) from public.game_sessions s where s.id::text = v_s), '^completed/true/20,20$') || E'\n';
  v_report := v_report || pg_temp.expect('XP individual 20 y de la pareja 40',
    pg_temp.q('authenticated', v_b, $q$select (public.get_progress()->>'my_xp') || '/' || (public.get_progress()->>'couple_xp')$q$), '^20/40$') || E'\n';
  v_report := v_report || pg_temp.expect('completada, los dos ven todas las respuestas (9: B no respondió la ronda 2)',
    pg_temp.q('authenticated', v_a, format($q$select count(*)::text from public.question_answers where session_id = %L$q$, v_s))
    || pg_temp.q('authenticated', v_b, format($q$select count(*)::text from public.question_answers where session_id = %L$q$, v_s)), '^99$') || E'\n';
  v_report := v_report || pg_temp.expect('una partida completada no admite más acciones',
    pg_temp.q('authenticated', v_a, format($q$select public.mark_ready(%L)::text$q$, v_s)) || pg_temp.q('authenticated', v_a, format($q$select public.abandon_game_session(%L)::text$q$, v_s)),
    '^(ERR:P0001:session_not_open){2}$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[7] Sin límite de tiempo, cancelar la sala y abandonar en curso\n';
  v_s2 := pg_temp.q('authenticated', v_d, $q$select (public.start_game_session('couple-questions', 'simultaneous')).id::text$q$);
  perform pg_temp.q('authenticated', v_e, format($q$select public.mark_ready(%L)::text$q$, v_s2));
  v_report := v_report || pg_temp.expect('sin límite: la ronda no tiene plazo y no vence nunca',
    (select (status = 'in_progress' and current_round = 1 and round_deadline is null and time_limit_seconds is null)::text from public.game_sessions where id::text = v_s2), '^true$') || E'\n';
  perform pg_temp.q('authenticated', v_d, format($q$select public.submit_answer(%L, 1::smallint, 'D')::text$q$, v_s2));
  v_report := v_report || pg_temp.expect('con la ronda abierta y sin plazo, E no ve la respuesta de D ni se continúa',
    pg_temp.q('authenticated', v_e, format($q$select count(*)::text from public.question_answers where session_id = %L$q$, v_s2)) || pg_temp.q('authenticated', v_d, format($q$select public.mark_ready(%L)::text$q$, v_s2)),
    '^0ERR:P0001:round_not_closed$') || E'\n';
  v_x := pg_temp.q('authenticated', v_e, format($q$select (public.abandon_game_session(%L)).status$q$, v_s2));
  v_report := v_report || pg_temp.expect('E abandona la partida en curso: sin XP ni penalización', v_x, '^abandoned$') || E'\n';
  v_report := v_report || pg_temp.expect('una partida abandonada no se responde ni se continúa',
    pg_temp.q('authenticated', v_d, format($q$select public.submit_answer(%L, 1::smallint, 'x')::text$q$, v_s2)) || pg_temp.q('authenticated', v_d, format($q$select public.mark_ready(%L)::text$q$, v_s2)),
    '^(ERR:P0001:session_not_open){2}$') || E'\n';
  v_report := v_report || pg_temp.expect('D de nuevo: invita y E cancela la sala de espera',
    pg_temp.q('authenticated', v_e, format($q$select (public.abandon_game_session(%L)).status$q$, (pg_temp.q('authenticated', v_d, $q$select (public.start_game_session('couple-questions', 'simultaneous', 30)).id::text$q$)))), '^abandoned$') || E'\n';
  v_report := v_report || pg_temp.expect('una sala asíncrona no admite mark_ready',
    pg_temp.q('authenticated', v_e, format($q$select public.mark_ready(%L)::text$q$, (pg_temp.q('authenticated', v_d, $q$select (public.start_game_session('couple-questions', 'async')).id::text$q$)))), '^ERR:P0001:session_not_open$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[8] Guardas de integridad (incluso para el rol postgres)\n';
  perform pg_temp.q('authenticated', v_a, $q$select public.start_game_session('couple-questions', 'simultaneous', 120)::text$q$);
  select id::text into v_s from public.game_sessions where couple_id = v_couple1 and status = 'lobby';
  v_report := v_report || pg_temp.expect('una sala no se completa ni empieza sin las dos listas',
    pg_temp.q('postgres', null, format($q$update public.game_sessions set status = 'completed', ended_at = now() where id = %L$q$, v_s))
    || pg_temp.q('postgres', null, format($q$update public.game_sessions set status = 'in_progress', started_at = now(), current_round = 1 where id = %L$q$, v_s)), '^(ERR:55000:.*){2}$') || E'\n';
  v_report := v_report || pg_temp.expect('el límite de tiempo y el modo no cambian',
    pg_temp.q('postgres', null, format($q$update public.game_sessions set time_limit_seconds = 999 where id = %L$q$, v_s))
    || pg_temp.q('postgres', null, format($q$update public.game_sessions set mode = 'async' where id = %L$q$, v_s)), '^(ERR:55000:.*){2}$') || E'\n';
  v_report := v_report || pg_temp.expect('una sala no tiene ronda ni plazo',
    pg_temp.q('postgres', null, format($q$update public.game_sessions set current_round = 1 where id = %L$q$, v_s)), '^ERR:55000:') || E'\n';
  v_report := v_report || pg_temp.expect('ready_for no baja y no se otorga XP en una sala',
    pg_temp.q('postgres', null, format($q$update public.game_participants set ready_for = 0 where session_id = %L and ready_for = 1$q$, v_s))
    || pg_temp.q('postgres', null, format($q$update public.game_participants set xp_awarded = 5 where session_id = %L$q$, v_s)), '^(ERR:55000:.*){2}$') || E'\n';
  v_report := v_report || pg_temp.expect('no se inserta una respuesta en una sala de espera',
    pg_temp.q('postgres', null, format($q$insert into public.question_answers (session_id, couple_id, position, user_id, answer) values (%L, %L, 1, %L, 'x')$q$, v_s, v_couple1, v_a)), '^ERR:55000:') || E'\n';
  perform pg_temp.q('authenticated', v_b, format($q$select public.mark_ready(%L)::text$q$, v_s));
  v_report := v_report || pg_temp.expect('la ronda no salta ni avanza sin las dos listas; no se responde una pregunta que no es de la ronda',
    pg_temp.q('postgres', null, format($q$update public.game_sessions set current_round = 3 where id = %L$q$, v_s))
    || pg_temp.q('postgres', null, format($q$update public.game_sessions set current_round = 2 where id = %L$q$, v_s))
    || pg_temp.q('postgres', null, format($q$insert into public.question_answers (session_id, couple_id, position, user_id, answer) values (%L, %L, 4, %L, 'x')$q$, v_s, v_couple1, v_a)),
    '^(ERR:55000:.*){3}$') || E'\n';
  v_report := v_report || pg_temp.expect('no se completa una simultánea antes de la última ronda',
    pg_temp.q('postgres', null, format($q$update public.game_sessions set status = 'completed', ended_at = now() where id = %L$q$, v_s)), '^ERR:55000:') || E'\n';
  v_report := v_report || pg_temp.expect('una partida asíncrona no puede tener límite ni nacer en lobby; una simultánea no nace en curso',
    pg_temp.q('postgres', null, format($q$insert into public.game_sessions (couple_id, game_type, mode, status, created_by, ended_at, time_limit_seconds) values (%L, 'couple-questions', 'async', 'abandoned', %L, now(), 30)$q$, v_couple1, v_a))
    || pg_temp.q('postgres', null, format($q$insert into public.game_sessions (couple_id, game_type, mode, status, created_by) values (%L, 'couple-questions', 'async', 'lobby', %L)$q$, v_couple1, v_a))
    || pg_temp.q('postgres', null, format($q$insert into public.game_sessions (couple_id, game_type, mode, status, created_by) values (%L, 'couple-questions', 'simultaneous', 'in_progress', %L)$q$, v_couple1, v_a)),
    '^(ERR:(23514|55000):.*){3}$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[9] Pareja archivada\n';
  perform pg_temp.q('authenticated', v_a, 'select public.leave_couple()');
  v_report := v_report || pg_temp.expect('tras archivar no se marca listo, ni se inicia, ni se abandona',
    pg_temp.q('authenticated', v_b, format($q$select public.mark_ready(%L)::text$q$, v_s))
    || pg_temp.q('authenticated', v_b, $q$select public.start_game_session('couple-questions', 'simultaneous', 60)::text$q$)
    || pg_temp.q('authenticated', v_b, format($q$select public.abandon_game_session(%L)::text$q$, v_s)), '^(ERR:P0001:no_active_couple){3}$') || E'\n';
  v_report := v_report || pg_temp.expect('el historial (la partida completada) sigue legible para los dos, con todas sus respuestas',
    pg_temp.q('authenticated', v_a, 'select count(*)::text from public.question_answers') || pg_temp.q('authenticated', v_b, 'select count(*)::text from public.question_answers'), '^(\d+)\1$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[10] Inventario\n';
  v_report := v_report || pg_temp.expect('las funciones nuevas o recreadas: SECURITY DEFINER, search_path vacío, solo authenticated',
    (select string_agg(proname || ':' || prosecdef || ':' || coalesce(proconfig @> array['search_path=""'], false) || ':' || has_function_privilege('authenticated', oid, 'EXECUTE') || ':' || has_function_privilege('anon', oid, 'EXECUTE')
                       || ':' || (select coalesce(bool_or(a.grantee = 0), false) from aclexplode(proacl) a), ' ' order by proname)
       from pg_proc where pronamespace = 'public'::regnamespace and proname in ('start_game_session', 'mark_ready', 'get_server_time', 'submit_answer', 'abandon_game_session')),
    '^abandon_game_session:true:true:true:false:false get_server_time:true:true:true:false:false mark_ready:true:true:true:false:false start_game_session:true:true:true:false:false submit_answer:true:true:true:false:false$') || E'\n';
  v_report := v_report || pg_temp.expect('ninguna recibe un identificador de usuario',
    (select string_agg(proname || '(' || coalesce(array_to_string(proargnames, ','), '') || ')', ' ' order by proname)
       from pg_proc where pronamespace = 'public'::regnamespace and proname in ('start_game_session', 'mark_ready', 'get_server_time')),
    '^get_server_time\(\) mark_ready\(p_session_id\) start_game_session\(p_game_type,p_mode,p_time_limit_seconds\)$') || E'\n';
  v_report := v_report || pg_temp.expect('solo existe la firma nueva de start_game_session',
    (select count(*)::text from pg_proc where pronamespace = 'public'::regnamespace and proname = 'start_game_session'), '^1$') || E'\n';
  v_report := v_report || pg_temp.expect('question_answers: una sola política (lectura) y has_answered ya no existe',
    (select count(*)::text from pg_policies where schemaname = 'public' and tablename = 'question_answers')
    || (select count(*)::text from pg_proc where pronamespace = 'policy_helpers'::regnamespace and proname = 'has_answered'), '^10$') || E'\n';
  v_report := v_report || pg_temp.expect('las tablas del juego están en la publicación de Realtime (si el servidor la tiene)',
    (select case when not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then 'sin-realtime'
                 else (select string_agg(tablename, ',' order by tablename) from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename in ('game_sessions', 'game_participants', 'question_answers')) end),
    '^(sin-realtime|game_participants,game_sessions,question_answers)$') || E'\n';
  v_report := v_report || pg_temp.expect('los clientes siguen sin escribir: solo SELECT sobre las tablas del juego',
    (select count(*)::text from information_schema.role_table_grants where table_schema = 'public'
        and table_name in ('game_sessions', 'game_participants', 'question_bank', 'session_questions', 'question_answers')
        and grantee in ('anon', 'authenticated', 'PUBLIC') and privilege_type <> 'SELECT'), '^0$') || E'\n';

  raise exception E'RESULTADO OK: todas las pruebas pasaron (los datos de prueba se revirtieron; este error es intencional).\n%', v_report;
end
$test$;
