-- Pruebas de "Cultura" (culture-quiz) (etapa 5, incremento 3).
-- Requiere migraciones 0001 a 0008 y los seeds 0001 a 0004 ya ejecutados.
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
  v_f uuid := gen_random_uuid();   -- F y G forman la pareja 3 (país sin preguntas)
  v_g uuid := gen_random_uuid();
  v_code text;
  v_couple1 uuid;
  v_s text;
  v_s2 text;
  v_s3 text;
  v_pos int;
  v_wrong int;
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
  select u, 'authenticated', 'authenticated', 'cq-test-' || n || '@example.invalid', jsonb_build_object('display_name', 'Usuario ' || n)
    from (values (v_a, 'a'), (v_b, 'b'), (v_c, 'c'), (v_d, 'd'), (v_e, 'e'), (v_f, 'f'), (v_g, 'g')) t (u, n);
  update public.profiles set country_code = 'AR', native_language = 'es' where id in (v_a, v_d, v_e);
  update public.profiles set country_code = 'PL', native_language = 'pl' where id = v_b;
  update public.profiles set country_code = 'UY', native_language = 'es' where id in (v_c, v_f, v_g);

  v_code := pg_temp.q('authenticated', v_a, $q$select (public.create_couple('international', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_b, format($q$select public.join_couple(%L)::text$q$, v_code));
  v_code := pg_temp.q('authenticated', v_d, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_e, format($q$select public.join_couple(%L)::text$q$, v_code));
  v_code := pg_temp.q('authenticated', v_f, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_g, format($q$select public.join_couple(%L)::text$q$, v_code));

  -- ==========================================================================================
  v_report := v_report || E'\n[1] Contenido y claves protegidas\n';
  v_report := v_report || pg_temp.expect('30 preguntas de cultura activas: 15 de AR y 15 de PL',
    (select string_agg(country_code || ':' || n, ',' order by country_code) from (select country_code, count(*) n from public.question_bank where game_type = 'culture-quiz' and is_active group by 1) t), '^AR:15,PL:15$') || E'\n';
  v_report := v_report || pg_temp.expect('cada pregunta tiene 4 opciones con texto en es y pl y exactamente una clave válida',
    (select count(*)::text from public.question_bank qb
      where qb.game_type = 'culture-quiz'
        and (select count(*) from public.question_options o where o.question_id = qb.id and o.text_es <> '' and o.text_pl <> '') = 4
        and (select count(*) from public.question_keys k where k.question_id = qb.id and k.explanation_es <> '' and k.explanation_pl <> '') = 1
        and exists (select 1 from public.question_keys k join public.question_options o on o.question_id = k.question_id and o.position = k.correct_position where k.question_id = qb.id)), '^30$') || E'\n';
  v_report := v_report || pg_temp.expect('las claves correctas no están todas en la misma posición',
    (select (count(distinct correct_position) >= 3)::text from public.question_keys), '^true$') || E'\n';
  v_report := v_report || pg_temp.expect('un cliente NO puede leer las claves (ni anon ni authenticated)',
    pg_temp.q('authenticated', v_a, 'select count(*)::text from public.question_keys') || pg_temp.q('anon', null, 'select count(*)::text from public.question_keys'),
    '^(ERR:42501:permission denied for table question_keys){2}$') || E'\n';
  v_report := v_report || pg_temp.expect('con sesión se leen las preguntas de cultura y sus opciones; anon no lee las opciones',
    pg_temp.q('authenticated', v_a, $q$select count(*)::text from public.question_bank where game_type = 'culture-quiz'$q$)
    || pg_temp.q('authenticated', v_a, 'select count(*)::text from public.question_options')
    || pg_temp.q('anon', null, 'select count(*)::text from public.question_options'), '^30120ERR:42501:permission denied for table question_options$') || E'\n';
  v_report := v_report || pg_temp.expect('los clientes no pueden escribir en las opciones ni en las claves',
    pg_temp.q('authenticated', v_a, $q$update public.question_options set text_es = 'x'$q$)
    || pg_temp.q('authenticated', v_a, $q$delete from public.question_keys$q$), '^(ERR:42501:permission denied for table question_(options|keys)){2}$') || E'\n';
  v_report := v_report || pg_temp.expect('forma del banco: cultura es de opción múltiple; pareja es abierta y sin país; el prefijo del id coincide',
    pg_temp.q('postgres', null, $q$insert into public.question_bank (id, text_es, text_pl, game_type, kind) values ('c-990', 'x', 'x', 'culture-quiz', 'open')$q$)
    || pg_temp.q('postgres', null, $q$insert into public.question_bank (id, text_es, text_pl, country_code) values ('q-990', 'x', 'x', 'AR')$q$)
    || pg_temp.q('postgres', null, $q$insert into public.question_bank (id, text_es, text_pl) values ('c-991', 'x', 'x')$q$)
    || pg_temp.q('postgres', null, $q$insert into public.question_options (question_id, position, text_es, text_pl) values ('c-001', 5, 'x', 'x')$q$)
    || pg_temp.q('postgres', null, $q$insert into public.question_bank (id, text_es, text_pl, game_type, kind, country_code) values ('c-992', 'x', 'x', 'culture-quiz', 'choice', 'ZZ')$q$),
    '^(ERR:(23514|23503):.*){5}$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[2] Acceso a get_culture_results\n';
  v_report := v_report || pg_temp.expect('anon no puede ejecutarla',
    pg_temp.q('anon', null, 'select public.get_culture_results(gen_random_uuid())::text'), '^ERR:42501:permission denied for function get_culture_results$') || E'\n';
  v_report := v_report || pg_temp.expect('sin identidad: not_authenticated',
    pg_temp.q('authenticated', null, 'select public.get_culture_results(gen_random_uuid())::text'), '^ERR:28000:not_authenticated$') || E'\n';
  v_report := v_report || pg_temp.expect('una partida que no existe: session_not_found',
    pg_temp.q('authenticated', v_a, 'select public.get_culture_results(gen_random_uuid())::text'), '^ERR:P0001:session_not_found$') || E'\n';
  v_report := v_report || pg_temp.expect('juegos no soportados siguen rechazados',
    pg_temp.q('authenticated', v_a, $q$select public.start_game_session('otro-juego', 'async')::text$q$), '^ERR:22023:unsupported_game$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[3] Selección de preguntas según los países de la pareja\n';
  v_s := pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('culture-quiz', 'async')).id::text$q$);
  v_report := v_report || pg_temp.expect('pareja internacional (AR + PL): 5 preguntas de los dos países, balanceadas',
    (select count(distinct qb.country_code)::text || '/' || count(*)::text from public.session_questions sq join public.question_bank qb on qb.id = sq.question_id where sq.session_id::text = v_s), '^2/5$') || E'\n';
  v_report := v_report || pg_temp.expect('la diferencia entre países es de a lo sumo 1 pregunta',
    (select (max(n) - min(n))::text from (select count(*) n from public.session_questions sq join public.question_bank qb on qb.id = sq.question_id where sq.session_id::text = v_s group by qb.country_code) t), '^[01]$') || E'\n';
  v_s2 := pg_temp.q('authenticated', v_d, $q$select (public.start_game_session('culture-quiz', 'async')).id::text$q$);
  v_report := v_report || pg_temp.expect('pareja nacional (AR + AR): las 5 son de Argentina',
    (select string_agg(distinct qb.country_code, ',') || '/' || count(*) from public.session_questions sq join public.question_bank qb on qb.id = sq.question_id where sq.session_id::text = v_s2), '^AR/5$') || E'\n';
  v_s3 := pg_temp.q('authenticated', v_f, $q$select (public.start_game_session('culture-quiz', 'async')).id::text$q$);
  v_report := v_report || pg_temp.expect('pareja de un país sin preguntas (UY): se completa con otros países',
    (select count(distinct qb.country_code)::text || '/' || count(*) from public.session_questions sq join public.question_bank qb on qb.id = sq.question_id where sq.session_id::text = v_s3), '^2/5$') || E'\n';
  v_x := pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('couple-questions', 'async')).id::text$q$);
  v_report := v_report || pg_temp.expect('el juego de cultura y el de pareja pueden estar abiertos a la vez; no se mezclan preguntas',
    (select (count(*) = 5 and bool_and(qb.game_type = 'couple-questions' and qb.country_code is null))::text
       from public.session_questions sq join public.question_bank qb on qb.id = sq.question_id where sq.session_id::text = v_x), '^true$') || E'\n';
  v_report := v_report || pg_temp.expect('mientras haya una partida de cultura abierta no se abre otra de cultura',
    pg_temp.q('authenticated', v_b, $q$select public.start_game_session('culture-quiz', 'async')::text$q$), '^ERR:P0001:session_in_progress$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[4] Modo asíncrono: responder y ver la respuesta correcta\n';
  v_report := v_report || pg_temp.expect('antes de responder no se revela ninguna respuesta',
    pg_temp.q('authenticated', v_a, format($q$select jsonb_array_length(public.get_culture_results(%L)->'questions')::text$q$, v_s)), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('una opción que no existe se rechaza (fuera de rango, texto, vacío)',
    pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, '5')::text$q$, v_s))
    || pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, 'abc')::text$q$, v_s))
    || pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, '0')::text$q$, v_s)),
    '^(ERR:22023:invalid_option){3}$') || E'\n';
  v_report := v_report || pg_temp.expect('el guarda también rechaza una opción inválida insertada directamente',
    pg_temp.q('postgres', null, format($q$insert into public.question_answers (session_id, couple_id, position, user_id, answer) select id, couple_id, 1, %L, '9' from public.game_sessions where id = %L$q$, v_a, v_s)), '^ERR:55000:') || E'\n';
  select k.correct_position into v_pos from public.session_questions sq join public.question_keys k on k.question_id = sq.question_id where sq.session_id::text = v_s and sq.position = 1;
  v_wrong := (v_pos % 4) + 1;
  perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, 1::smallint, %L)::text$q$, v_s, v_pos::text));
  v_report := v_report || pg_temp.expect('A respondió la pregunta 1: ve su clave y explicación',
    pg_temp.q('authenticated', v_a, format($q$select (public.get_culture_results(%L)->'questions'->0->>'correct_position') || '/' || (length(public.get_culture_results(%L)->'questions'->0->>'explanation_es') > 0)::text$q$, v_s, v_s)), '^' || v_pos || '/true$') || E'\n';
  v_report := v_report || pg_temp.expect('B todavía no respondió: no ve la clave de esa pregunta',
    pg_temp.q('authenticated', v_b, format($q$select jsonb_array_length(public.get_culture_results(%L)->'questions')::text$q$, v_s)), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('la clave de una pregunta sin responder no se entrega aunque se la pida por otras vías',
    pg_temp.q('authenticated', v_a, format($q$select (public.get_culture_results(%L)::text ~ '"position": 2')::text$q$, v_s)), '^false$') || E'\n';
  perform pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, 1::smallint, %L)::text$q$, v_s, v_wrong::text));
  v_report := v_report || pg_temp.expect('con las dos respuestas: acierta solo A; totales 1 de 2',
    pg_temp.q('authenticated', v_b, format($q$select (public.get_culture_results(%L)->>'correct_total') || '/' || (public.get_culture_results(%L)->>'answers_total') || '/' || (public.get_culture_results(%L)->'questions'->0->'correct_user_ids')::text$q$, v_s, v_s, v_s)),
    '^1/2/\["' || v_a || '"\]$') || E'\n';
  v_report := v_report || pg_temp.expect('otra pareja no puede pedir los resultados de esta partida',
    pg_temp.q('authenticated', v_d, format($q$select public.get_culture_results(%L)::text$q$, v_s)), '^ERR:P0001:session_not_found$') || E'\n';
  v_report := v_report || pg_temp.expect('la persona sin pareja tampoco',
    pg_temp.q('authenticated', v_c, format($q$select public.get_culture_results(%L)::text$q$, v_s)), '^ERR:P0001:session_not_found$') || E'\n';
  for i in 2..5 loop
    select k.correct_position into v_pos from public.session_questions sq join public.question_keys k on k.question_id = sq.question_id where sq.session_id::text = v_s and sq.position = i;
    perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, %s::smallint, %L)::text$q$, v_s, i, v_pos::text));
    perform pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, %s::smallint, %L)::text$q$, v_s, i, ((v_pos % 4) + 1)::text));
  end loop;
  v_report := v_report || pg_temp.expect('al responder las dos todas las preguntas se completa, con 20 XP para cada una',
    (select s.status || '/' || (select string_agg(xp_awarded::text, ',') from public.game_participants where session_id = s.id) from public.game_sessions s where s.id::text = v_s), '^completed/20,20$') || E'\n';
  v_report := v_report || pg_temp.expect('completada: se revelan las 5; A acertó las 5 y B ninguna (5 de 10)',
    pg_temp.q('authenticated', v_b, format($q$select jsonb_array_length(public.get_culture_results(%L)->'questions') || '/' || (public.get_culture_results(%L)->>'correct_total') || '/' || (public.get_culture_results(%L)->>'answers_total')$q$, v_s, v_s, v_s)), '^5/5/10$') || E'\n';
  v_report := v_report || pg_temp.expect('XP individual 20 y de la pareja 40',
    pg_temp.q('authenticated', v_a, $q$select (public.get_progress()->>'my_xp') || '/' || (public.get_progress()->>'couple_xp')$q$), '^20/40$') || E'\n';
  v_s3 := pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('culture-quiz', 'async')).id::text$q$);
  v_report := v_report || pg_temp.expect('una segunda partida no repite las preguntas de la anterior',
    (select count(*)::text from public.session_questions a join public.session_questions b on b.question_id = a.question_id where a.session_id::text = v_s and b.session_id::text = v_s3), '^0$') || E'\n';
  perform pg_temp.q('authenticated', v_a, format($q$select public.abandon_game_session(%L)::text$q$, v_s3));

  -- ==========================================================================================
  v_report := v_report || E'\n[5] Modo simultáneo: la clave se ve al cerrar la ronda\n';
  v_s := v_s2;
  perform pg_temp.q('authenticated', v_d, format($q$select public.abandon_game_session(%L)::text$q$, v_s));
  v_s := pg_temp.q('authenticated', v_d, $q$select (public.start_game_session('culture-quiz', 'simultaneous', 60)).id::text$q$);
  perform pg_temp.q('authenticated', v_e, format($q$select public.mark_ready(%L)::text$q$, v_s));
  select k.correct_position into v_pos from public.session_questions sq join public.question_keys k on k.question_id = sq.question_id where sq.session_id::text = v_s and sq.position = 1;
  perform pg_temp.q('authenticated', v_d, format($q$select public.submit_answer(%L, 1::smallint, %L)::text$q$, v_s, v_pos::text));
  v_report := v_report || pg_temp.expect('con la ronda abierta D no ve la clave ni siquiera de lo que ya respondió',
    pg_temp.q('authenticated', v_d, format($q$select jsonb_array_length(public.get_culture_results(%L)->'questions')::text$q$, v_s)), '^0$') || E'\n';
  perform pg_temp.q('authenticated', v_e, format($q$select public.submit_answer(%L, 1::smallint, %L)::text$q$, v_s, ((v_pos % 4) + 1)::text));
  v_report := v_report || pg_temp.expect('ronda cerrada: los dos ven la clave de la ronda 1 y solo esa',
    pg_temp.q('authenticated', v_d, format($q$select jsonb_array_length(public.get_culture_results(%L)->'questions') || '/' || (public.get_culture_results(%L)->>'correct_total')$q$, v_s, v_s))
    || pg_temp.q('authenticated', v_e, format($q$select jsonb_array_length(public.get_culture_results(%L)->'questions')::text$q$, v_s)), '^1/11$') || E'\n';
  perform pg_temp.q('authenticated', v_d, format($q$select public.mark_ready(%L)::text$q$, v_s));
  perform pg_temp.q('authenticated', v_e, format($q$select public.mark_ready(%L)::text$q$, v_s));
  select k.correct_position into v_pos from public.session_questions sq join public.question_keys k on k.question_id = sq.question_id where sq.session_id::text = v_s and sq.position = 2;
  perform pg_temp.q('authenticated', v_e, format($q$select public.submit_answer(%L, 2::smallint, %L)::text$q$, v_s, v_pos::text));
  v_report := v_report || pg_temp.expect('en la ronda 2 abierta solo se ve la clave de la ronda 1',
    pg_temp.q('authenticated', v_e, format($q$select jsonb_array_length(public.get_culture_results(%L)->'questions')::text$q$, v_s)), '^1$') || E'\n';
  alter table public.game_sessions disable trigger user;
  update public.game_sessions set round_deadline = clock_timestamp() - interval '10 seconds' where id::text = v_s;
  alter table public.game_sessions enable trigger user;
  v_report := v_report || pg_temp.expect('vencido el plazo la ronda 2 cierra: se ve su clave aunque D no respondió',
    pg_temp.q('authenticated', v_d, format($q$select jsonb_array_length(public.get_culture_results(%L)->'questions') || '/' || (public.get_culture_results(%L)->>'answers_total')$q$, v_s, v_s)), '^2/3$') || E'\n';
  perform pg_temp.q('authenticated', v_d, format($q$select public.abandon_game_session(%L)::text$q$, v_s));

  -- ==========================================================================================
  v_report := v_report || E'\n[6] Pareja archivada\n';
  select id::text into v_s2 from public.game_sessions where created_by = v_a and game_type = 'culture-quiz' and status = 'completed';
  perform pg_temp.q('authenticated', v_a, 'select public.leave_couple()');
  v_report := v_report || pg_temp.expect('el historial de una partida completada sigue legible para los dos tras archivar',
    pg_temp.q('authenticated', v_a, format($q$select jsonb_array_length(public.get_culture_results(%L)->'questions')::text$q$, v_s2))
    || pg_temp.q('authenticated', v_b, format($q$select jsonb_array_length(public.get_culture_results(%L)->'questions')::text$q$, v_s2)), '^55$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[7] Inventario\n';
  v_report := v_report || pg_temp.expect('get_culture_results y las funciones recreadas: SECURITY DEFINER, search_path vacío, solo authenticated',
    (select string_agg(proname || ':' || prosecdef || ':' || coalesce(proconfig @> array['search_path=""'], false) || ':' || has_function_privilege('authenticated', oid, 'EXECUTE') || ':' || has_function_privilege('anon', oid, 'EXECUTE')
                       || ':' || (select coalesce(bool_or(a.grantee = 0), false) from aclexplode(proacl) a), ' ' order by proname)
       from pg_proc where pronamespace = 'public'::regnamespace and proname in ('get_culture_results', 'start_game_session', 'submit_answer')),
    '^get_culture_results:true:true:true:false:false start_game_session:true:true:true:false:false submit_answer:true:true:true:false:false$') || E'\n';
  v_report := v_report || pg_temp.expect('get_culture_results solo recibe el id de la partida',
    (select array_to_string(proargnames, ',') from pg_proc where pronamespace = 'public'::regnamespace and proname = 'get_culture_results'), '^p_session_id$') || E'\n';
  v_report := v_report || pg_temp.expect('question_keys: RLS activada, sin políticas y sin ningún permiso para clientes',
    (select c.relrowsecurity::text from pg_class c where c.oid = 'public.question_keys'::regclass)
    || (select count(*)::text from pg_policies where schemaname = 'public' and tablename = 'question_keys')
    || (select count(*)::text from information_schema.role_table_grants where table_schema = 'public' and table_name = 'question_keys' and grantee in ('anon', 'authenticated', 'PUBLIC')), '^true00$') || E'\n';
  v_report := v_report || pg_temp.expect('question_options: RLS activada y solo SELECT para clientes',
    (select c.relrowsecurity::text from pg_class c where c.oid = 'public.question_options'::regclass)
    || (select string_agg(distinct privilege_type, ',') from information_schema.role_table_grants where table_schema = 'public' and table_name = 'question_options' and grantee in ('anon', 'authenticated', 'PUBLIC') and grantee <> 'anon'), '^trueSELECT$') || E'\n';

  raise exception E'RESULTADO OK: todas las pruebas pasaron (los datos de prueba se revirtieron; este error es intencional).\n%', v_report;
end
$test$;
