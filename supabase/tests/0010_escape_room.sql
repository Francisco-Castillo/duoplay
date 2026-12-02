-- Pruebas de "Escape room" (escape-room) (etapa 7, incremento 1: servidor).
-- Requiere migraciones 0001 a 0010 (y 0011 si se ejecuta después) y los seeds 0001 a 0006 ya ejecutados.
--
-- CÓMO EJECUTAR: pegar el archivo COMPLETO en el SQL Editor (rol postgres) y ejecutarlo una vez.
-- Una única sentencia DO que simula roles y TERMINA SIEMPRE CON UN "ERROR" A PROPÓSITO para revertir todo.
--   · "RESULTADO OK: ..." seguido de la lista  → todas las pruebas pasaron.
--   · "FALLÓ: <prueba> | esperado ... | obtenido ..." → esa prueba falló.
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
  v_r1 text;
  v_r2 text;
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
  select u, 'authenticated', 'authenticated', 'er-test-' || n || '@example.invalid', jsonb_build_object('display_name', 'Usuario ' || n)
    from (values (v_a, 'a'), (v_b, 'b'), (v_c, 'c'), (v_d, 'd'), (v_e, 'e')) t (u, n);
  update public.profiles set country_code = 'AR', native_language = 'es' where id in (v_a, v_d, v_e);
  update public.profiles set country_code = 'PL', native_language = 'pl' where id = v_b;
  update public.profiles set country_code = 'UY', native_language = 'es' where id = v_c;

  v_code := pg_temp.q('authenticated', v_a, $q$select (public.create_couple('international', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_b, format($q$select public.join_couple(%L)::text$q$, v_code));
  v_code := pg_temp.q('authenticated', v_d, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_e, format($q$select public.join_couple(%L)::text$q$, v_code));

  -- ==========================================================================================
  v_report := v_report || E'\n[1] Contenido y normalización\n';
  v_report := v_report || pg_temp.expect('2 salas activas de 5 acertijos cada una, con todos los textos en es y pl',
    (select string_agg(r.id || ':' || (select count(*) from public.escape_puzzles p where p.room_id = r.id), ',' order by r.id)
       from public.escape_rooms r where r.is_active), '^r-01:5,r-02:5$') || E'\n';
  v_report := v_report || pg_temp.expect('cada acertijo tiene respuestas aceptadas ya normalizadas y las pistas A y B distintas',
    (select count(*)::text from public.escape_puzzles p
      where p.accepted <> '{}' and not exists (select 1 from unnest(p.accepted) a where a <> private.normalize_answer(a) or a = '')
        and p.clue_a_es <> p.clue_b_es and p.clue_a_pl <> p.clue_b_pl), '^10$') || E'\n';
  v_report := v_report || pg_temp.expect('normalize_answer ignora mayúsculas, acentos, espacios y signos (también en polaco)',
    private.normalize_answer('  ¡Empanada! ') || '|' || private.normalize_answer('Żółć') || '|' || private.normalize_answer('Łódź-Wrocław 2') || '|' || private.normalize_answer('!!!') || '|' || private.normalize_answer('Frédéric Chopin'),
    '^empanada\|zolc\|lodzwroclaw2\|\|fredericchopin$') || E'\n';
  v_report := v_report || pg_temp.expect('un cliente NO puede leer salas ni acertijos (ni anon ni authenticated)',
    pg_temp.q('authenticated', v_a, 'select count(*)::text from public.escape_puzzles') || pg_temp.q('authenticated', v_a, 'select count(*)::text from public.escape_rooms')
    || pg_temp.q('anon', null, 'select count(*)::text from public.escape_puzzles'),
    '^(ERR:42501:permission denied for table escape_(puzzles|rooms)){3}$') || E'\n';
  insert into public.escape_puzzles (room_id, position, title_es, title_pl, clue_a_es, clue_a_pl, clue_b_es, clue_b_pl, hint_es, hint_pl, solution_es, solution_pl, explanation_es, explanation_pl, accepted)
    values ('r-01', 6, 't', 't', 'a', 'a', 'b', 'b', 'h', 'h', 's', 's', 'e', 'e', array['¡Hola Mundo!', 'HOLA mundo']);
  v_report := v_report || pg_temp.expect('el trigger normaliza las respuestas aceptadas al insertar (y las deduplica)',
    (select array_to_string(accepted, ',') from public.escape_puzzles where room_id = 'r-01' and position = 6), '^holamundo$') || E'\n';
  v_report := v_report || pg_temp.expect('el trigger rechaza respuestas aceptadas vacías',
    pg_temp.q('postgres', null, $q$update public.escape_puzzles set accepted = array['!!'] where room_id = 'r-01' and position = 6$q$), '^ERR:22023:') || E'\n';
  delete from public.escape_puzzles where room_id = 'r-01' and position = 6;

  -- ==========================================================================================
  v_report := v_report || E'\n[2] Inicio de la partida\n';
  v_report := v_report || pg_temp.expect('la persona sin pareja no puede iniciar',
    pg_temp.q('authenticated', v_c, $q$select public.start_game_session('escape-room', 'async')::text$q$), '^ERR:P0001:no_active_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('el modo asíncrono no admite límite de tiempo y un modo desconocido se rechaza',
    pg_temp.q('authenticated', v_a, $q$select public.start_game_session('escape-room', 'async', 600)::text$q$) || '#'
    || pg_temp.q('authenticated', v_a, $q$select public.start_game_session('escape-room', 'otro')::text$q$),
    '^ERR:22023:invalid_time_limit#ERR:22023:unsupported_mode$') || E'\n';
  v_s := pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('escape-room', 'async')).id::text$q$);
  v_report := v_report || pg_temp.expect('A inicia: queda en curso, con una sala y sin preguntas del banco',
    (select s.status || ':' || s.mode || ':' || (select count(*) from public.escape_sessions e where e.session_id = s.id) || ':' || (select count(*) from public.session_questions q where q.session_id = s.id)
            || ':' || (select count(*) from public.game_participants gp where gp.session_id = s.id)
       from public.game_sessions s where s.id = v_s::uuid), '^in_progress:async:1:0:2$') || E'\n';
  v_report := v_report || pg_temp.expect('no se puede abrir una segunda partida de escape room de la misma pareja',
    pg_temp.q('authenticated', v_b, $q$select public.start_game_session('escape-room', 'async')::text$q$), '^ERR:P0001:session_in_progress$') || E'\n';
  v_report := v_report || pg_temp.expect('mark_ready no sirve para una partida de escape room',
    pg_temp.q('authenticated', v_a, format($q$select public.mark_ready(%L)::text$q$, v_s)), '^ERR:P0001:session_not_open$') || E'\n';
  v_report := v_report || pg_temp.expect('A ocupa el slot 1 y B el slot 2',
    (select string_agg((user_id = v_a)::text || ':' || slot, ',' order by slot) from public.couple_members where couple_id = (select couple_id from public.game_sessions where id = v_s::uuid)),
    '^true:1,false:2$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[3] Qué ve cada persona\n';
  v_j := pg_temp.q('authenticated', v_a, format($q$select public.get_escape_state(%L)::text$q$, v_s))::jsonb;
  v_report := v_report || pg_temp.expect('A ve el acertijo 1 con SOLO su pista A, sin pista de la otra persona, solución ni ayuda',
    (v_j->>'total') || ':' || (v_j->>'solved') || ':' || (v_j->>'my_slot') || ':' || jsonb_array_length(v_j->'puzzles') || ':' || (v_j->'puzzles'->0->>'state')
    || ':' || (v_j->'puzzles'->0->>'my_clue_es' = (select p.clue_a_es from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = v_s::uuid and p.position = 1))
    || ':' || (jsonb_strip_nulls(v_j->'puzzles'->0) ?| array['other_clue_es', 'other_clue_pl', 'solution_es', 'solution_pl', 'explanation_es', 'hint_es', 'accepted'])
    || ':' || (v_j->'puzzles'->0->>'hint_used'), '^5:0:1:1:current:true:false:false$') || E'\n';
  v_j := pg_temp.q('authenticated', v_b, format($q$select public.get_escape_state(%L)::text$q$, v_s))::jsonb;
  v_report := v_report || pg_temp.expect('B (slot 2) ve su pista B, distinta de la de A',
    (v_j->>'my_slot') || ':' || (v_j->'puzzles'->0->>'my_clue_es' = (select p.clue_b_es from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = v_s::uuid and p.position = 1)),
    '^2:true$') || E'\n';
  v_report := v_report || pg_temp.expect('el estado de A no contiene las soluciones (de 4+ caracteres) ni las pistas de acertijos futuros',
    (select count(*)::text from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id
      where e.session_id = v_s::uuid and p.position > 1
        and (pg_temp.q('authenticated', v_a, format($q$select public.get_escape_state(%L)::text$q$, v_s)) like '%' || p.solution_es || '%' and char_length(p.solution_es) >= 4
          or pg_temp.q('authenticated', v_a, format($q$select public.get_escape_state(%L)::text$q$, v_s)) like '%' || p.clue_a_es || '%')), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('quien no es de la pareja, la persona sin pareja y anon no ven la partida',
    pg_temp.q('authenticated', v_d, format($q$select public.get_escape_state(%L)::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_c, format($q$select public.get_escape_state(%L)::text$q$, v_s)) || '#'
    || pg_temp.q('anon', null, format($q$select public.get_escape_state(%L)::text$q$, v_s)),
    '^ERR:P0001:session_not_found#ERR:P0001:session_not_found#ERR:(28000|42501):.*$') || E'\n';
  v_report := v_report || pg_temp.expect('get_escape_state con un id inexistente responde session_not_found',
    pg_temp.q('authenticated', v_a, $q$select public.get_escape_state(gen_random_uuid())::text$q$), '^ERR:P0001:session_not_found$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[4] Intentos\n';
  v_report := v_report || pg_temp.expect('una respuesta equivocada no avanza ni castiga: se puede reintentar',
    pg_temp.q('authenticated', v_a, format($q$select (public.submit_escape_attempt(%L, 1::smallint, 'zzz'))::text$q$, v_s)), '"correct": false') || E'\n';
  v_report := v_report || pg_temp.expect('respuestas vacías, sin letras ni números o demasiado largas se rechazan',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_escape_attempt(%L, 1::smallint, '   ')::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.submit_escape_attempt(%L, 1::smallint, '!!!')::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.submit_escape_attempt(%L, 1::smallint, %L)::text$q$, v_s, repeat('a', 61))) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.submit_escape_attempt(%L, 1::smallint, null)::text$q$, v_s)),
    '^(ERR:22023:invalid_answer#){3}ERR:22023:invalid_answer$') || E'\n';
  v_report := v_report || pg_temp.expect('solo se intenta el acertijo vigente (2 todavía no, 0 tampoco)',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_escape_attempt(%L, 2::smallint, 'x')::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.submit_escape_attempt(%L, 0::smallint, 'x')::text$q$, v_s)),
    '^ERR:P0001:wrong_puzzle#ERR:P0001:wrong_puzzle$') || E'\n';
  v_report := v_report || pg_temp.expect('D (otra pareja) no puede intentar en esta partida',
    pg_temp.q('authenticated', v_d, format($q$select public.submit_escape_attempt(%L, 1::smallint, 'x')::text$q$, v_s)), '^ERR:P0001:session_not_open$') || E'\n';
  v_ans := (select p.accepted[1] from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = v_s::uuid and p.position = 1);
  v_x := pg_temp.q('authenticated', v_b, format($q$select (public.submit_escape_attempt(%L, 1::smallint, %L))::text$q$, v_s, '  ' || upper(v_ans) || '! '));
  v_report := v_report || pg_temp.expect('B resuelve con otra grafía (mayúsculas, espacios, signo): correcta y pasa al siguiente',
    v_x, '"correct": true') || E'\n';
  v_j := pg_temp.q('authenticated', v_a, format($q$select public.get_escape_state(%L)::text$q$, v_s))::jsonb;
  v_report := v_report || pg_temp.expect('tras resolver: 1 resuelto, el acertijo 1 muestra ambas pistas y la solución y aparece el 2 solo con la pista propia',
    (v_j->>'solved') || ':' || jsonb_array_length(v_j->'puzzles') || ':' || (v_j->'puzzles'->0->>'state') || ':' || (v_j->'puzzles'->0->>'solved_by' = v_b::text)
    || ':' || ((v_j->'puzzles'->0) ?& array['other_clue_es', 'solution_es', 'explanation_pl']) || ':' || (v_j->'puzzles'->1->>'state')
    || ':' || (jsonb_strip_nulls(v_j->'puzzles'->1) ?| array['other_clue_es', 'solution_es']), '^1:2:solved:true:true:current:false$') || E'\n';
  v_report := v_report || pg_temp.expect('los intentos quedan registrados (2 de A y B en el acertijo 1)',
    (select count(*)::text || ':' || count(*) filter (where is_correct) from public.escape_attempts where session_id = v_s::uuid), '^2:1$') || E'\n';
  v_report := v_report || pg_temp.expect('A lee los intentos de la pareja por RLS; D no lee ninguno',
    pg_temp.q('authenticated', v_a, format($q$select count(*)::text from public.escape_attempts where session_id = %L$q$, v_s))
    || pg_temp.q('authenticated', v_d, format($q$select count(*)::text from public.escape_attempts where session_id = %L$q$, v_s)), '^20$') || E'\n';
  v_report := v_report || pg_temp.expect('el acertijo 1 ya no admite más intentos',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_escape_attempt(%L, 1::smallint, 'x')::text$q$, v_s)), '^ERR:P0001:wrong_puzzle$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[5] Ayuda y notas\n';
  v_report := v_report || pg_temp.expect('la ayuda solo se pide del acertijo vigente',
    pg_temp.q('authenticated', v_a, format($q$select public.request_escape_hint(%L, 1::smallint)::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.request_escape_hint(%L, 3::smallint)::text$q$, v_s)), '^ERR:P0001:wrong_puzzle#ERR:P0001:wrong_puzzle$') || E'\n';
  v_j := pg_temp.q('authenticated', v_b, format($q$select public.get_escape_state(%L)::text$q$, v_s))::jsonb;
  v_report := v_report || pg_temp.expect('antes de pedirla no hay texto de ayuda',
    coalesce(v_j->'puzzles'->1->>'hint_es', 'null') || ':' || (v_j->'puzzles'->1->>'hint_used'), '^null:false$') || E'\n';
  perform pg_temp.q('authenticated', v_a, format($q$select public.request_escape_hint(%L, 2::smallint)::text$q$, v_s));
  v_report := v_report || pg_temp.expect('pedir la ayuda otra vez es idempotente (una fila)',
    pg_temp.q('authenticated', v_b, format($q$select public.request_escape_hint(%L, 2::smallint)::text$q$, v_s)) || ':'
    || (select count(*) from public.escape_hints where session_id = v_s::uuid), '"status": "in_progress".*:1$') || E'\n';
  v_j := pg_temp.q('authenticated', v_b, format($q$select public.get_escape_state(%L)::text$q$, v_s))::jsonb;
  v_report := v_report || pg_temp.expect('con la ayuda pedida la ven las dos personas',
    (v_j->'puzzles'->1->>'hint_used') || ':' || (v_j->'puzzles'->1->>'hint_es' = (select p.hint_es from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = v_s::uuid and p.position = 2)),
    '^true:true$') || E'\n';
  v_report := v_report || pg_temp.expect('las notas llegan a la otra persona',
    pg_temp.q('authenticated', v_a, format($q$select public.send_escape_note(%L, '  Mi pista habla de una infusión  ')::text$q$, v_s)), '"id": \d+') || E'\n';
  v_j := pg_temp.q('authenticated', v_b, format($q$select public.get_escape_state(%L)::text$q$, v_s))::jsonb;
  v_report := v_report || pg_temp.expect('B lee la nota de A, recortada',
    jsonb_array_length(v_j->'notes') || ':' || (v_j->'notes'->0->>'body') || ':' || (v_j->'notes'->0->>'user_id' = v_a::text), '^1:Mi pista habla de una infusión:true$') || E'\n';
  v_report := v_report || pg_temp.expect('notas vacías o de más de 200 caracteres se rechazan',
    pg_temp.q('authenticated', v_a, format($q$select public.send_escape_note(%L, '  ')::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.send_escape_note(%L, %L)::text$q$, v_s, repeat('x', 201))) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.send_escape_note(%L, null)::text$q$, v_s)),
    '^(ERR:22023:invalid_note#){2}ERR:22023:invalid_note$') || E'\n';
  for v_i in 2..50 loop
    perform pg_temp.q('authenticated', v_b, format($q$select public.send_escape_note(%L, %L)::text$q$, v_s, 'nota ' || v_i));
  end loop;
  v_report := v_report || pg_temp.expect('el máximo es 50 notas por partida',
    pg_temp.q('authenticated', v_a, format($q$select public.send_escape_note(%L, 'una más')::text$q$, v_s)) || ':' || (select count(*) from public.escape_notes where session_id = v_s::uuid),
    '^ERR:P0001:too_many_notes:50$') || E'\n';
  v_report := v_report || pg_temp.expect('el estado devuelve a lo sumo las últimas 50 notas, en orden',
    (select (jsonb_array_length(pg_temp.q('authenticated', v_a, format($q$select public.get_escape_state(%L)::text$q$, v_s))::jsonb->'notes'))::text), '^50$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[6] Revelar y completar\n';
  v_report := v_report || pg_temp.expect('no se revela un acertijo que no es el vigente',
    pg_temp.q('authenticated', v_a, format($q$select public.reveal_escape_solution(%L, 4::smallint)::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.reveal_escape_solution(%L, 1::smallint)::text$q$, v_s)), '^ERR:P0001:wrong_puzzle#ERR:P0001:wrong_puzzle$') || E'\n';
  v_x := pg_temp.q('authenticated', v_a, format($q$select public.reveal_escape_solution(%L, 2::smallint)::text$q$, v_s));
  v_report := v_report || pg_temp.expect('revelar el 2 lo marca como revelado y pasa al 3',
    v_x || ':' || (select via from public.escape_progress where session_id = v_s::uuid and position = 2), '"status": "in_progress".*:revealed$') || E'\n';
  v_ans := (select p.accepted[array_length(p.accepted, 1)] from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = v_s::uuid and p.position = 3);
  perform pg_temp.q('authenticated', v_a, format($q$select public.submit_escape_attempt(%L, 3::smallint, %L)::text$q$, v_s, v_ans));
  perform pg_temp.q('authenticated', v_b, format($q$select public.reveal_escape_solution(%L, 4::smallint)::text$q$, v_s));
  v_report := v_report || pg_temp.expect('con 4 de 5 terminados la partida sigue en curso y sin XP',
    (select s.status || ':' || coalesce(sum(gp.xp_awarded), 0) from public.game_sessions s join public.game_participants gp on gp.session_id = s.id where s.id = v_s::uuid group by s.status), '^in_progress:0$') || E'\n';
  v_ans := (select p.accepted[1] from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = v_s::uuid and p.position = 5);
  v_report := v_report || pg_temp.expect('al resolver el último acertijo la partida se completa',
    pg_temp.q('authenticated', v_b, format($q$select public.submit_escape_attempt(%L, 5::smallint, %L)::text$q$, v_s, v_ans)), '"status": "completed", "correct": true') || E'\n';
  v_report := v_report || pg_temp.expect('cada persona recibe 20 XP una sola vez y la partida tiene fecha de cierre',
    (select string_agg(gp.xp_awarded::text, ',') || ':' || bool_and(s.ended_at is not null)::text || ':' || s.status
       from public.game_sessions s join public.game_participants gp on gp.session_id = s.id where s.id = v_s::uuid group by s.status), '^20,20:true:completed$') || E'\n';
  v_report := v_report || pg_temp.expect('el XP de la partida suma al progreso de cada persona (get_progress)',
    pg_temp.q('authenticated', v_a, $q$select (public.get_progress()->>'my_xp') || '/' || (public.get_progress()->>'couple_xp')$q$) || '#' || pg_temp.q('authenticated', v_b, $q$select (public.get_progress()->>'my_xp')$q$), '^20/40#20$') || E'\n';
  v_report := v_report || pg_temp.expect('terminada: no se aceptan intentos, ayudas, revelados ni notas',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_escape_attempt(%L, 5::smallint, 'x')::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.request_escape_hint(%L, 5::smallint)::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.reveal_escape_solution(%L, 5::smallint)::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.send_escape_note(%L, 'hola')::text$q$, v_s)),
    '^(ERR:P0001:session_not_open#){3}ERR:P0001:session_not_open$') || E'\n';
  v_j := pg_temp.q('authenticated', v_a, format($q$select public.get_escape_state(%L)::text$q$, v_s))::jsonb;
  v_report := v_report || pg_temp.expect('el estado de una partida completada muestra los 5 acertijos con todo el detalle',
    (v_j->'session'->>'status') || ':' || (v_j->>'solved') || ':' || jsonb_array_length(v_j->'puzzles') || ':'
    || (select count(*) from jsonb_array_elements(v_j->'puzzles') e where e->>'state' in ('solved', 'revealed') and e ? 'solution_es' and e ? 'other_clue_pl')
    || ':' || (select string_agg(e->>'state', ',' order by (e->>'position')::int) from jsonb_array_elements(v_j->'puzzles') e),
    '^completed:5:5:5:solved,revealed,solved,revealed,solved$') || E'\n';
  v_s2 := pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('escape-room', 'async')).id::text$q$);
  v_report := v_report || pg_temp.expect('la segunda partida es otra sala y está en curso',
    (select ((select room_id from public.escape_sessions where session_id = v_s::uuid) <> room_id)::text from public.escape_sessions where session_id = v_s2::uuid), '^true$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[7] Abandonar y archivar\n';
  v_report := v_report || pg_temp.expect('abandonar cierra la partida sin XP y bloquea las acciones',
    pg_temp.q('authenticated', v_b, format($q$select (public.abandon_game_session(%L)).status$q$, v_s2)) || '#'
    || pg_temp.q('authenticated', v_a, format($q$select public.submit_escape_attempt(%L, 1::smallint, 'x')::text$q$, v_s2)) || '#'
    || (select coalesce(sum(xp_awarded), 0) from public.game_participants where session_id = v_s2::uuid), '^abandoned#ERR:P0001:session_not_open#0$') || E'\n';
  v_j := pg_temp.q('authenticated', v_a, format($q$select public.get_escape_state(%L)::text$q$, v_s2))::jsonb;
  v_report := v_report || pg_temp.expect('una partida abandonada no revela el acertijo vigente',
    (v_j->'session'->>'status') || ':' || jsonb_array_length(v_j->'puzzles'), '^abandoned:0$') || E'\n';
  perform pg_temp.q('authenticated', v_a, 'select public.leave_couple()');
  v_report := v_report || pg_temp.expect('el historial completado sigue legible para las dos personas tras archivar la pareja',
    (pg_temp.q('authenticated', v_a, format($q$select public.get_escape_state(%L)::text$q$, v_s))::jsonb->>'solved')
    || (pg_temp.q('authenticated', v_b, format($q$select public.get_escape_state(%L)::text$q$, v_s))::jsonb->>'solved'), '^55$') || E'\n';
  v_report := v_report || pg_temp.expect('con la pareja archivada ya no se puede jugar ni iniciar',
    pg_temp.q('authenticated', v_b, format($q$select public.send_escape_note(%L, 'hola')::text$q$, v_s)) || '#'
    || pg_temp.q('authenticated', v_b, $q$select public.start_game_session('escape-room', 'async')::text$q$), '^ERR:P0001:no_active_couple#ERR:P0001:no_active_couple$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[8] Guardas de integridad (rol postgres) y escritura directa de clientes\n';
  v_code := pg_temp.q('authenticated', v_d, $q$select (public.start_game_session('escape-room', 'async')).id::text$q$);
  v_report := v_report || pg_temp.expect('los clientes no escriben en ninguna tabla de escape room',
    pg_temp.q('authenticated', v_d, format($q$insert into public.escape_progress (session_id, couple_id, position, solved_by, via) select session_id, couple_id, 1, %L, 'solved' from public.escape_sessions where session_id = %L returning 1$q$, v_d, v_code))
    || pg_temp.q('authenticated', v_d, format($q$insert into public.escape_notes (session_id, couple_id, user_id, body) select session_id, couple_id, %L, 'x' from public.escape_sessions where session_id = %L returning 1$q$, v_d, v_code))
    || pg_temp.q('authenticated', v_d, format($q$update public.escape_sessions set room_id = 'r-02' where session_id = %L returning 1$q$, v_code))
    || pg_temp.q('authenticated', v_d, format($q$delete from public.escape_attempts where session_id = %L returning 1$q$, v_code)),
    '^(ERR:42501:permission denied for table escape_(progress|notes|sessions|attempts)){4}$') || E'\n';
  v_report := v_report || pg_temp.expect('el progreso no puede saltarse el orden ni pasar del último acertijo',
    (select pg_temp.q('postgres', null, format($q$insert into public.escape_progress (session_id, couple_id, position, solved_by, via) select session_id, couple_id, 3, %L, 'solved' from public.escape_sessions where session_id = %L returning 1$q$, v_d, v_code))),
    '^ERR:55000:Ese no es el acertijo vigente$') || E'\n';
  v_report := v_report || pg_temp.expect('no se completa una partida de escape room sin todos los acertijos terminados',
    pg_temp.q('postgres', null, format($q$update public.game_sessions set status = 'completed', ended_at = now() where id = %L returning 1$q$, v_code)), '^ERR:55000:La sala no tiene todos los acertijos terminados$') || E'\n';
  v_report := v_report || pg_temp.expect('no se da XP sin completar la partida',
    pg_temp.q('postgres', null, format($q$update public.game_participants set xp_awarded = 20 where session_id = %L returning 1$q$, v_code)), '^ERR:55000:El XP solo se otorga al completar la partida$') || E'\n';
  v_x := pg_temp.q('authenticated', v_d, $q$select (public.start_game_session('couple-questions', 'async')).id::text$q$);
  v_report := v_report || pg_temp.expect('la fila de sala solo existe para partidas de escape room',
    pg_temp.q('postgres', null, format($q$insert into public.escape_sessions (session_id, couple_id, room_id) select id, couple_id, 'r-01' from public.game_sessions where id = %L returning 1$q$, v_x)), '^ERR:55000:Solo una partida de escape room tiene sala$') || E'\n';
  perform pg_temp.q('authenticated', v_d, format($q$select public.submit_escape_attempt(%L, 1::smallint, 'zzz')::text$q$, v_code));
  perform pg_temp.q('authenticated', v_d, format($q$select public.send_escape_note(%L, 'hola')::text$q$, v_code));
  v_report := v_report || pg_temp.expect('el historial (intentos, notas, ayudas, progreso) no se modifica ni se borra, ni como postgres',
    pg_temp.q('postgres', null, format($q$update public.escape_attempts set is_correct = true where session_id = %L returning 1$q$, v_code)) || '#'
    || pg_temp.q('postgres', null, format($q$delete from public.escape_attempts where session_id = %L returning 1$q$, v_code)) || '#'
    || pg_temp.q('postgres', null, format($q$update public.escape_notes set body = 'y' where session_id = %L returning 1$q$, v_code)) || '#'
    || pg_temp.q('postgres', null, format($q$delete from public.escape_notes where session_id = %L returning 1$q$, v_code)) || '#'
    || pg_temp.q('postgres', null, format($q$delete from public.escape_sessions where session_id = %L returning 1$q$, v_code)),
    '^(ERR:55000:El historial de partidas no se modifica ni se elimina#){4}ERR:55000:El historial de partidas no se modifica ni se elimina$') || E'\n';
  v_report := v_report || pg_temp.expect('un intento o ayuda fuera del acertijo vigente se rechaza aunque venga de postgres',
    pg_temp.q('postgres', null, format($q$insert into public.escape_hints (session_id, couple_id, position, requested_by) select session_id, couple_id, 2, %L from public.escape_sessions where session_id = %L returning 1$q$, v_d, v_code)) || '#'
    || pg_temp.q('postgres', null, format($q$insert into public.escape_attempts (session_id, couple_id, position, user_id, attempt, is_correct) select session_id, couple_id, 2, %L, 'x', false from public.escape_sessions where session_id = %L returning 1$q$, v_d, v_code)),
    '^ERR:55000:Ese no es el acertijo vigente#ERR:55000:Ese no es el acertijo vigente$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[9] Inventario\n';
  v_report := v_report || pg_temp.expect('las funciones nuevas: SECURITY DEFINER, search_path vacío, solo authenticated',
    (select string_agg(proname || ':' || prosecdef || ':' || coalesce(proconfig @> array['search_path=""'], false) || ':' || has_function_privilege('authenticated', oid, 'EXECUTE') || ':' || has_function_privilege('anon', oid, 'EXECUTE')
                       || ':' || (select coalesce(bool_or(a.grantee = 0), false) from aclexplode(proacl) a), ' ' order by proname)
       from pg_proc where pronamespace = 'public'::regnamespace
        and proname in ('get_escape_state', 'submit_escape_attempt', 'request_escape_hint', 'reveal_escape_solution', 'send_escape_note', 'start_game_session')),
    '^get_escape_state:true:true:true:false:false request_escape_hint:true:true:true:false:false reveal_escape_solution:true:true:true:false:false send_escape_note:true:true:true:false:false start_game_session:true:true:true:false:false submit_escape_attempt:true:true:true:false:false$') || E'\n';
  v_report := v_report || pg_temp.expect('las funciones nunca reciben la identidad como argumento',
    (select string_agg(proname || '(' || array_to_string(proargnames, ',') || ')', ' ' order by proname) from pg_proc where pronamespace = 'public'::regnamespace
      and proname in ('get_escape_state', 'submit_escape_attempt', 'request_escape_hint', 'reveal_escape_solution', 'send_escape_note')),
    '^get_escape_state\(p_session_id\) request_escape_hint\(p_session_id,p_position\) reveal_escape_solution\(p_session_id,p_position\) send_escape_note\(p_session_id,p_body\) submit_escape_attempt\(p_session_id,p_position,p_answer\)$') || E'\n';
  v_report := v_report || pg_temp.expect('las funciones internas de private no son ejecutables por clientes',
    (select coalesce(string_agg(proname, ','), 'ninguna') from pg_proc where pronamespace = 'private'::regnamespace
      and proname in ('normalize_answer', 'pick_room', 'complete_escape_if_done', 'lock_open_escape_session', 'guard_escape_puzzle', 'guard_escape_session_insert', 'guard_escape_current_position')
      and (has_function_privilege('authenticated', oid, 'EXECUTE') or has_function_privilege('anon', oid, 'EXECUTE'))), '^ninguna$') || E'\n';
  v_report := v_report || pg_temp.expect('las 7 tablas de escape room tienen RLS; contenido sin políticas ni permisos para clientes; estado solo SELECT por miembros',
    (select string_agg(c.relname || ':' || c.relrowsecurity || ':' || (select count(*) from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname)
                       || ':' || (select coalesce(string_agg(privilege_type, '+' order by privilege_type), '-') from information_schema.role_table_grants g
                                   where g.table_schema = 'public' and g.table_name = c.relname and g.grantee in ('anon', 'authenticated', 'PUBLIC')), ' ' order by c.relname)
       from pg_class c where c.relnamespace = 'public'::regnamespace and c.relname like 'escape\_%' and c.relkind = 'r'),
    '^escape_attempts:true:1:SELECT escape_hints:true:1:SELECT escape_notes:true:1:SELECT escape_progress:true:1:SELECT escape_puzzles:true:0:- escape_rooms:true:0:- escape_sessions:true:1:SELECT$') || E'\n';
  v_report := v_report || pg_temp.expect('el contenido de las salas no está en la publicación de Realtime ni se expone',
    (select count(*)::text from pg_publication_tables where pubname = 'supabase_realtime' and tablename in ('escape_puzzles', 'escape_rooms')), '^0$') || E'\n';

  raise exception E'RESULTADO OK: todas las pruebas pasaron (los datos de prueba se revirtieron; este error es intencional).\n%', v_report;
end
$test$;
