-- Pruebas de "Escape room" simultáneo (etapa 7, incremento 3: servidor).
-- Requiere migraciones 0001 a 0011 y los seeds 0001 a 0006 ya ejecutados.
--
-- CÓMO EJECUTAR: pegar el archivo COMPLETO en el SQL Editor (rol postgres) y ejecutarlo una vez.
-- Una única sentencia DO que simula roles y TERMINA SIEMPRE CON UN "ERROR" A PROPÓSITO para revertir todo.
--   · "RESULTADO OK: ..." seguido de la lista  → todas las pruebas pasaron.
--   · "FALLÓ: <prueba> | esperado ... | obtenido: ..." → esa prueba falló.
-- Las carreras entre sesiones simultáneas las cubre supabase/tests/concurrency/ (PostgreSQL local).

do $test$
declare
  v_a uuid := gen_random_uuid();   -- A (slot 1) y B (slot 2) forman la pareja 1
  v_b uuid := gen_random_uuid();
  v_c uuid := gen_random_uuid();   -- C nunca tiene pareja
  v_d uuid := gen_random_uuid();   -- D y E forman la pareja 2
  v_e uuid := gen_random_uuid();
  v_code text;
  v_s text;
  v_s2 text;
  v_s3 text;
  v_j jsonb;
  v_x text;
  v_ans text;
  v_i int;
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
  select u, 'authenticated', 'authenticated', 'es-test-' || n || '@example.invalid', jsonb_build_object('display_name', 'Usuario ' || n)
    from (values (v_a, 'a'), (v_b, 'b'), (v_c, 'c'), (v_d, 'd'), (v_e, 'e')) t (u, n);
  update public.profiles set country_code = 'AR', native_language = 'es' where id in (v_a, v_b, v_c, v_d, v_e);

  v_code := pg_temp.q('authenticated', v_a, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_b, format($q$select public.join_couple(%L)::text$q$, v_code));
  v_code := pg_temp.q('authenticated', v_d, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_e, format($q$select public.join_couple(%L)::text$q$, v_code));

  -- ==========================================================================================
  v_report := v_report || E'\n[1] Tiempo objetivo: rangos por juego\n';
  v_report := v_report || pg_temp.expect('en escape room el tiempo objetivo va de 300 a 3600 s; fuera de rango se rechaza',
    pg_temp.q('authenticated', v_a, $q$select public.start_game_session('escape-room', 'simultaneous', 60)::text$q$) || '#'
    || pg_temp.q('authenticated', v_a, $q$select public.start_game_session('escape-room', 'simultaneous', 299)::text$q$) || '#'
    || pg_temp.q('authenticated', v_a, $q$select public.start_game_session('escape-room', 'simultaneous', 3601)::text$q$),
    '^(ERR:22023:invalid_time_limit#){2}ERR:22023:invalid_time_limit$') || E'\n';
  v_report := v_report || pg_temp.expect('en los juegos de preguntas el tiempo por pregunta sigue siendo de 15 a 600 s',
    pg_temp.q('authenticated', v_a, $q$select public.start_game_session('culture-quiz', 'simultaneous', 1200)::text$q$) || '#'
    || pg_temp.q('authenticated', v_a, $q$select public.start_game_session('couple-questions', 'simultaneous', 1200)::text$q$) || '#'
    || pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('culture-quiz', 'simultaneous', 60)).status$q$),
    '^ERR:22023:invalid_time_limit#ERR:22023:invalid_time_limit#lobby$') || E'\n';
  perform pg_temp.q('authenticated', v_a, format($q$select public.abandon_game_session(id)::text from public.game_sessions where couple_id = (select couple_id from public.couple_members where user_id = %L and left_at is null) and game_type = 'culture-quiz' and status = 'lobby'$q$, v_a));
  v_report := v_report || pg_temp.expect('el modo asíncrono sigue sin admitir tiempo, también en escape room',
    pg_temp.q('authenticated', v_a, $q$select public.start_game_session('escape-room', 'async', 600)::text$q$), '^ERR:22023:invalid_time_limit$') || E'\n';
  v_report := v_report || pg_temp.expect('la restricción de la tabla admite hasta 3600 s y rechaza más',
    (select pg_get_constraintdef(oid) ~ '3600' from pg_constraint where conname = 'game_sessions_time_limit_seconds_check')::text, '^true$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[2] Invitación y sala de espera\n';
  v_s := pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('escape-room', 'simultaneous', 1200)).id::text$q$);
  v_report := v_report || pg_temp.expect('A invita: sala de espera simultánea de 1200 s, sin inicio ni ronda, con una sala de escape y sin preguntas',
    (select s.status || ':' || s.mode || ':' || s.time_limit_seconds || ':' || (s.started_at is null)::text || ':' || (s.current_round is null)::text
            || ':' || (select count(*) from public.escape_sessions e where e.session_id = s.id) || ':' || (select count(*) from public.session_questions q where q.session_id = s.id)
       from public.game_sessions s where s.id = v_s::uuid), '^lobby:simultaneous:1200:true:true:1:0$') || E'\n';
  v_report := v_report || pg_temp.expect('quien invita queda lista (ready_for 1) y la otra persona no',
    (select string_agg(case when gp.user_id = v_a then 'A' else 'B' end || '=' || gp.ready_for, ',' order by gp.user_id = v_a desc) from public.game_participants gp where gp.session_id = v_s::uuid), '^A=1,B=0$') || E'\n';
  v_j := pg_temp.q('authenticated', v_b, format($q$select public.get_escape_state(%L)::text$q$, v_s))::jsonb;
  v_report := v_report || pg_temp.expect('en la sala de espera el estado no muestra ningún acertijo ni sus pistas',
    (v_j->'session'->>'status') || ':' || jsonb_array_length(v_j->'puzzles') || ':' || (v_j->>'total') || ':' || (v_j->>'solved')
    || ':' || (v_j->'session'->>'time_limit_seconds') || ':' || coalesce(v_j->'session'->>'started_at', 'null') || ':' || coalesce(v_j->'session'->>'goal_at', 'null'),
    '^lobby:0:5:0:1200:null:null$') || E'\n';
  v_report := v_report || pg_temp.expect('en la sala de espera no se puede intentar, pedir ayuda, revelar ni escribir notas',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_escape_attempt(%L, 1::smallint, 'x')::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.request_escape_hint(%L, 1::smallint)::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.reveal_escape_solution(%L, 1::smallint)::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.send_escape_note(%L, 'hola')::text$q$, v_s)),
    '^(ERR:P0001:session_not_open#){3}ERR:P0001:session_not_open$') || E'\n';
  v_report := v_report || pg_temp.expect('no se abre una segunda sala de escape room mientras hay una en espera',
    pg_temp.q('authenticated', v_b, $q$select public.start_game_session('escape-room', 'async')::text$q$), '^ERR:P0001:session_in_progress$') || E'\n';
  v_report := v_report || pg_temp.expect('la persona sin pareja y la de otra pareja no pueden unirse',
    pg_temp.q('authenticated', v_c, format($q$select public.mark_ready(%L)::text$q$, v_s)) || '#' || pg_temp.q('authenticated', v_d, format($q$select public.mark_ready(%L)::text$q$, v_s)),
    '^ERR:P0001:no_active_couple#ERR:P0001:session_not_open$') || E'\n';
  v_report := v_report || pg_temp.expect('marcar listo de nuevo quien ya lo está no cambia nada (idempotente)',
    pg_temp.q('authenticated', v_a, format($q$select public.mark_ready(%L)::text$q$, v_s)), '"status": "lobby"') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[3] Empieza con las dos listas\n';
  v_x := pg_temp.q('authenticated', v_b, format($q$select public.mark_ready(%L)::text$q$, v_s));
  v_report := v_report || pg_temp.expect('B se une: la sala pasa a en curso, ronda 1',
    v_x, '"status": "in_progress".*"current_round": 1|"current_round": 1.*"status": "in_progress"') || E'\n';
  v_report := v_report || pg_temp.expect('empezó: started_at fijado y la meta es started_at + 1200 s',
    (select (s.started_at is not null and s.round_deadline = s.started_at + interval '1200 seconds')::text from public.game_sessions s where s.id = v_s::uuid), '^true$') || E'\n';
  v_j := pg_temp.q('authenticated', v_a, format($q$select public.get_escape_state(%L)::text$q$, v_s))::jsonb;
  v_report := v_report || pg_temp.expect('en curso el estado muestra el primer acertijo con solo la pista propia y los datos del tiempo',
    (v_j->'session'->>'status') || ':' || jsonb_array_length(v_j->'puzzles') || ':' || (v_j->'puzzles'->0->>'state') || ':' || (v_j->'session'->>'time_limit_seconds')
    || ':' || ((v_j->'session'->>'started_at') is not null)::text || ':' || ((v_j->'session'->>'goal_at') is not null)::text
    || ':' || (jsonb_strip_nulls(v_j->'puzzles'->0) ?| array['other_clue_es', 'solution_es']), '^in_progress:1:current:1200:true:true:false$') || E'\n';
  v_report := v_report || pg_temp.expect('mark_ready ya no sirve una vez empezada la sala (no hay rondas)',
    pg_temp.q('authenticated', v_a, format($q$select public.mark_ready(%L)::text$q$, v_s)) || '#' || pg_temp.q('authenticated', v_b, format($q$select public.mark_ready(%L)::text$q$, v_s)),
    '^ERR:P0001:session_not_open#ERR:P0001:session_not_open$') || E'\n';
  v_report := v_report || pg_temp.expect('la ronda no avanza sola: sigue en 1 aunque se resuelvan acertijos',
    (select (current_round = 1)::text from public.game_sessions where id = v_s::uuid), '^true$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[4] Jugar y completar (igual que en el modo asíncrono)\n';
  v_ans := (select p.accepted[1] from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = v_s::uuid and p.position = 1);
  v_report := v_report || pg_temp.expect('un intento correcto de B avanza al acertijo 2',
    pg_temp.q('authenticated', v_b, format($q$select public.submit_escape_attempt(%L, 1::smallint, %L)::text$q$, v_s, v_ans)), '"correct": true') || E'\n';
  perform pg_temp.q('authenticated', v_a, format($q$select public.request_escape_hint(%L, 2::smallint)::text$q$, v_s));
  perform pg_temp.q('authenticated', v_a, format($q$select public.send_escape_note(%L, 'ya casi')::text$q$, v_s));
  for v_i in 2..4 loop
    perform pg_temp.q('authenticated', v_a, format($q$select public.reveal_escape_solution(%L, %s::smallint)::text$q$, v_s, v_i));
  end loop;
  v_ans := (select p.accepted[1] from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = v_s::uuid and p.position = 5);
  v_report := v_report || pg_temp.expect('al resolver el último acertijo se completa',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_escape_attempt(%L, 5::smallint, %L)::text$q$, v_s, v_ans)), '"status": "completed"') || E'\n';
  v_report := v_report || pg_temp.expect('20 XP para cada persona, una sola vez, y fecha de cierre',
    (select string_agg(gp.xp_awarded::text, ',') || ':' || bool_and(s.ended_at is not null)::text || ':' || s.status
       from public.game_sessions s join public.game_participants gp on gp.session_id = s.id where s.id = v_s::uuid group by s.status), '^20,20:true:completed$') || E'\n';
  v_report := v_report || pg_temp.expect('el XP suma al progreso de ambas',
    pg_temp.q('authenticated', v_a, $q$select (public.get_progress()->>'my_xp')$q$) || '#' || pg_temp.q('authenticated', v_b, $q$select (public.get_progress()->>'my_xp')$q$), '^20#20$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[5] El tiempo objetivo es suave: vencido no cierra nada\n';
  v_s2 := pg_temp.q('authenticated', v_b, $q$select (public.start_game_session('escape-room', 'simultaneous', 300)).id::text$q$);
  perform pg_temp.q('authenticated', v_a, format($q$select public.mark_ready(%L)::text$q$, v_s2));
  alter table public.game_sessions disable trigger game_sessions_guard_update;
  update public.game_sessions set started_at = now() - interval '2 hours', round_deadline = now() - interval '1 hour' where id = v_s2::uuid;
  alter table public.game_sessions enable trigger game_sessions_guard_update;
  v_ans := (select p.accepted[1] from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = v_s2::uuid and p.position = 1);
  v_report := v_report || pg_temp.expect('con la meta vencida se puede seguir jugando: el intento correcto avanza',
    pg_temp.q('authenticated', v_b, format($q$select public.submit_escape_attempt(%L, 1::smallint, %L)::text$q$, v_s2, v_ans)), '"correct": true') || E'\n';
  v_j := pg_temp.q('authenticated', v_a, format($q$select public.get_escape_state(%L)::text$q$, v_s2))::jsonb;
  v_report := v_report || pg_temp.expect('el estado sigue en curso, con la meta ya pasada, y no se descuenta nada',
    (v_j->'session'->>'status') || ':' || ((v_j->'session'->>'goal_at')::timestamptz < now())::text || ':' || (v_j->>'solved'), '^in_progress:true:1$') || E'\n';
  perform pg_temp.q('authenticated', v_a, format($q$select public.abandon_game_session(%L)::text$q$, v_s2));

  -- ==========================================================================================
  v_report := v_report || E'\n[6] Cancelar la invitación y sala sin tiempo\n';
  v_s3 := pg_temp.q('authenticated', v_d, $q$select (public.start_game_session('escape-room', 'simultaneous')).id::text$q$);
  v_report := v_report || pg_temp.expect('E cancela la sala de espera: queda abandonada, sin XP',
    pg_temp.q('authenticated', v_e, format($q$select (public.abandon_game_session(%L)).status$q$, v_s3)) || ':' || (select coalesce(sum(xp_awarded), 0) from public.game_participants where session_id = v_s3::uuid), '^abandoned:0$') || E'\n';
  v_report := v_report || pg_temp.expect('una sala cancelada ya no se puede unir ni jugar',
    pg_temp.q('authenticated', v_d, format($q$select public.mark_ready(%L)::text$q$, v_s3)) || '#' || pg_temp.q('authenticated', v_d, format($q$select public.submit_escape_attempt(%L, 1::smallint, 'x')::text$q$, v_s3)),
    '^ERR:P0001:session_not_open#ERR:P0001:session_not_open$') || E'\n';
  v_s3 := pg_temp.q('authenticated', v_d, $q$select (public.start_game_session('escape-room', 'simultaneous')).id::text$q$);
  perform pg_temp.q('authenticated', v_e, format($q$select public.mark_ready(%L)::text$q$, v_s3));
  v_report := v_report || pg_temp.expect('sin tiempo objetivo: empieza sin meta (goal_at nulo)',
    (select (s.status = 'in_progress' and s.time_limit_seconds is null and s.round_deadline is null and s.started_at is not null)::text from public.game_sessions s where s.id = v_s3::uuid), '^true$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[7] Guardas de integridad (rol postgres)\n';
  v_report := v_report || pg_temp.expect('en curso la ronda no puede avanzar ni cambiar la meta',
    pg_temp.q('postgres', null, format($q$update public.game_sessions set current_round = 2 where id = %L returning 1$q$, v_s3)) || '#'
    || pg_temp.q('postgres', null, format($q$update public.game_sessions set round_deadline = now() where id = %L returning 1$q$, v_s3)),
    '^ERR:55000:La ronda solo avanza de a una#ERR:55000:El plazo solo cambia al avanzar de ronda$') || E'\n';
  v_report := v_report || pg_temp.expect('no se completa una sala simultánea sin todos los acertijos terminados',
    pg_temp.q('postgres', null, format($q$update public.game_sessions set status = 'completed', ended_at = now() where id = %L returning 1$q$, v_s3)), '^ERR:55000:La sala no tiene todos los acertijos terminados$') || E'\n';
  perform pg_temp.q('authenticated', v_d, format($q$select public.abandon_game_session(%L)::text$q$, v_s3));
  v_s3 := pg_temp.q('authenticated', v_d, $q$select (public.start_game_session('escape-room', 'simultaneous', 600)).id::text$q$);
  v_report := v_report || pg_temp.expect('una sala en espera no puede empezar sin las dos listas',
    pg_temp.q('postgres', null, format($q$update public.game_sessions set status = 'in_progress', started_at = now(), current_round = 1 where id = %L returning 1$q$, v_s3)), '^ERR:55000:Para empezar, las dos personas deben estar listas$') || E'\n';
  v_report := v_report || pg_temp.expect('el tiempo objetivo es inmutable',
    pg_temp.q('postgres', null, format($q$update public.game_sessions set time_limit_seconds = 900 where id = %L returning 1$q$, v_s3)), '^ERR:55000:Columna inmutable de game_sessions$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[8] Inventario\n';
  v_report := v_report || pg_temp.expect('las funciones recreadas: SECURITY DEFINER, search_path vacío, solo authenticated',
    (select string_agg(proname || ':' || prosecdef || ':' || coalesce(proconfig @> array['search_path=""'], false) || ':' || has_function_privilege('authenticated', oid, 'EXECUTE') || ':' || has_function_privilege('anon', oid, 'EXECUTE')
                       || ':' || (select coalesce(bool_or(a.grantee = 0), false) from aclexplode(proacl) a), ' ' order by proname)
       from pg_proc where pronamespace = 'public'::regnamespace and proname in ('get_escape_state', 'mark_ready', 'start_game_session')),
    '^get_escape_state:true:true:true:false:false mark_ready:true:true:true:false:false start_game_session:true:true:true:false:false$') || E'\n';
  v_report := v_report || pg_temp.expect('las firmas no cambiaron: nunca reciben la identidad',
    (select string_agg(proname || '(' || array_to_string(proargnames, ',') || ')', ' ' order by proname) from pg_proc where pronamespace = 'public'::regnamespace and proname in ('get_escape_state', 'mark_ready', 'start_game_session')),
    '^get_escape_state\(p_session_id\) mark_ready\(p_session_id\) start_game_session\(p_game_type,p_mode,p_time_limit_seconds\)$') || E'\n';

  raise exception E'RESULTADO OK: todas las pruebas pasaron (los datos de prueba se revirtieron; este error es intencional).\n%', v_report;
end
$test$;
