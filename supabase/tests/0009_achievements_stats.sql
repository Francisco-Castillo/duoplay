-- Pruebas de logros y estadísticas (etapa 6, incremento 1).
-- Requiere migraciones 0001 a 0009 y los seeds 0001 a 0005 ya ejecutados.
--
-- CÓMO EJECUTAR: pegar el archivo COMPLETO en el SQL Editor (rol postgres) y ejecutarlo una vez.
-- Una única sentencia DO que simula roles y TERMINA SIEMPRE CON UN "ERROR" A PROPÓSITO para revertir todo.
--   · "RESULTADO OK: ..." seguido de la lista  → todas las pruebas pasaron.
--   · "FALLÓ: <prueba> | esperado ... | obtenido ..." → esa prueba falló.
-- Las llamadas simultáneas (desbloqueo único) las cubre supabase/tests/concurrency/ (PostgreSQL local).

do $test$
declare
  v_a uuid := gen_random_uuid();   -- A y B forman la pareja 1
  v_b uuid := gen_random_uuid();
  v_c uuid := gen_random_uuid();   -- C nunca tiene pareja
  v_d uuid := gen_random_uuid();   -- D y E forman la pareja 2
  v_e uuid := gen_random_uuid();
  v_code text;
  v_s text;
  v_s2 text;
  v_s3 text;
  v_pos int;
  v_couple1 uuid;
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

  c_field constant text := $fn$
    create function pg_temp.field(p_uid uuid, p_code text, p_field text) returns text
    language plpgsql as $body$
    begin
      return pg_temp.q('authenticated', p_uid, format($sql$select (select a->>%L from jsonb_array_elements(public.get_achievements()->'achievements') a where a->>'code' = %L)$sql$, p_field, p_code));
    end $body$;
  $fn$;

  c_stat constant text := $fn$
    create function pg_temp.stat(p_uid uuid, p_scope text, p_key text) returns text
    language plpgsql as $body$
    begin
      return pg_temp.q('authenticated', p_uid, format($sql$select public.get_stats()->%L->>%L$sql$, p_scope, p_key));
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
  execute c_field;
  execute c_stat;
  execute c_expect;

  insert into auth.users (id, aud, role, email, raw_user_meta_data)
  select u, 'authenticated', 'authenticated', 'ac-test-' || n || '@example.invalid', jsonb_build_object('display_name', 'Usuario ' || n)
    from (values (v_a, 'a'), (v_b, 'b'), (v_c, 'c'), (v_d, 'd'), (v_e, 'e')) t (u, n);
  update public.profiles set country_code = 'AR', native_language = 'es' where id in (v_a, v_b, v_c, v_d, v_e);

  v_code := pg_temp.q('authenticated', v_a, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_b, format($q$select public.join_couple(%L)::text$q$, v_code));
  v_code := pg_temp.q('authenticated', v_d, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_e, format($q$select public.join_couple(%L)::text$q$, v_code));
  select couple_id into v_couple1 from public.couple_members where user_id = v_a;

  -- ==========================================================================================
  v_report := v_report || E'\n[1] Acceso\n';
  v_report := v_report || pg_temp.expect('anon no puede ejecutar get_stats ni get_achievements',
    pg_temp.q('anon', null, 'select public.get_stats()::text') || pg_temp.q('anon', null, 'select public.get_achievements()::text'),
    '^ERR:42501:permission denied for function get_statsERR:42501:permission denied for function get_achievements$') || E'\n';
  v_report := v_report || pg_temp.expect('sin identidad: not_authenticated',
    pg_temp.q('authenticated', null, 'select public.get_stats()::text') || pg_temp.q('authenticated', null, 'select public.get_achievements()::text'),
    '^(ERR:28000:not_authenticated){2}$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[2] Catálogo\n';
  v_report := v_report || pg_temp.expect('14 logros activos: 8 individuales y 6 de pareja',
    (select string_agg(scope || ':' || n, ',' order by scope) from (select scope, count(*) n from public.achievements where is_active group by scope) t), '^couple:6,individual:8$') || E'\n';
  v_report := v_report || pg_temp.expect('todos tienen título y descripción en es y pl',
    (select count(*)::text from public.achievements where title_es <> '' and title_pl <> '' and description_es <> '' and description_pl <> ''), '^14$') || E'\n';
  v_report := v_report || pg_temp.expect('una métrica de pareja no puede ser de un logro individual (ni al revés) ni haber métricas inventadas',
    pg_temp.q('postgres', null, $q$insert into public.achievements (code, scope, metric, threshold, sort_order, title_es, title_pl, description_es, description_pl) values ('x-1', 'individual', 'shared_challenges', 1, 1, 'x', 'x', 'x', 'x')$q$)
    || pg_temp.q('postgres', null, $q$insert into public.achievements (code, scope, metric, threshold, sort_order, title_es, title_pl, description_es, description_pl) values ('x-2', 'couple', 'games_completed', 1, 1, 'x', 'x', 'x', 'x')$q$)
    || pg_temp.q('postgres', null, $q$insert into public.achievements (code, scope, metric, threshold, sort_order, title_es, title_pl, description_es, description_pl) values ('x-3', 'individual', 'inventada', 1, 1, 'x', 'x', 'x', 'x')$q$)
    || pg_temp.q('postgres', null, $q$insert into public.achievements (code, scope, metric, threshold, sort_order, title_es, title_pl, description_es, description_pl) values ('X Y', 'individual', 'games_completed', 1, 1, 'x', 'x', 'x', 'x')$q$),
    '^(ERR:23514:.*){4}$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[3] Sin pareja: solo logros individuales, todo en cero\n';
  v_report := v_report || pg_temp.expect('C (sin pareja) ve 8 logros, ninguno desbloqueado y ninguna novedad',
    pg_temp.q('authenticated', v_c, $q$select (public.get_achievements()->>'total') || '/' || (public.get_achievements()->>'unlocked_count') || '/' || (public.get_achievements()->'newly')::text$q$), '^8/0/\[\]$') || E'\n';
  v_report := v_report || pg_temp.expect('estadísticas personales en cero y sin estadísticas de pareja',
    pg_temp.stat(v_c, 'personal', 'challenges_completed') || pg_temp.stat(v_c, 'personal', 'games_completed') || pg_temp.stat(v_c, 'personal', 'culture_correct')
    || pg_temp.q('authenticated', v_c, $q$select (public.get_stats()->'couple')::text$q$), '^000null$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[4] Retos: desbloqueo individual y de pareja\n';
  perform pg_temp.q('authenticated', v_a, $q$select public.get_today_challenge()::text$q$);
  perform pg_temp.q('authenticated', v_a, $q$select public.complete_today_challenge()::text$q$);
  v_report := v_report || pg_temp.expect('A completa el reto: se desbloquea "challenges-1" como novedad',
    pg_temp.q('authenticated', v_a, $q$select (public.get_achievements()->'newly')::text$q$), '^\["challenges-1"\]$') || E'\n';
  v_report := v_report || pg_temp.expect('una segunda llamada no repite la novedad y conserva la fecha',
    pg_temp.q('authenticated', v_a, $q$select (public.get_achievements()->'newly')::text$q$)
    || (select (count(*) = 1 and bool_and(unlocked_at < now() + interval '1 second'))::text from public.achievement_unlocks where achievement_code = 'challenges-1' and user_id = v_a), '^\[\]true$') || E'\n';
  v_report := v_report || pg_temp.expect('B todavía no completó: nada desbloqueado para B ni para la pareja',
    pg_temp.field(v_b, 'challenges-1', 'unlocked') || pg_temp.field(v_b, 'shared-challenges-1', 'unlocked'), '^falsefalse$') || E'\n';
  perform pg_temp.q('authenticated', v_b, $q$select public.complete_today_challenge()::text$q$);
  v_report := v_report || pg_temp.expect('B completa: desbloquea el suyo y el de pareja "shared-challenges-1"',
    pg_temp.q('authenticated', v_b, $q$select (public.get_achievements()->'newly')::text$q$), '^\["challenges-1", "shared-challenges-1"\]$') || E'\n';
  v_report := v_report || pg_temp.expect('A ve el logro de pareja ya desbloqueado, pero no como novedad suya',
    pg_temp.q('authenticated', v_a, $q$select (public.get_achievements()->'newly')::text$q$) || pg_temp.field(v_a, 'shared-challenges-1', 'unlocked'), '^\[\]true$') || E'\n';
  v_report := v_report || pg_temp.expect('el progreso se informa (1 de 5 en retos compartidos y en retos propios)',
    pg_temp.field(v_a, 'shared-challenges-5', 'progress') || pg_temp.field(v_a, 'challenges-5', 'progress'), '^11$') || E'\n';
  v_report := v_report || pg_temp.expect('un logro de pareja se desbloquea una sola vez para la pareja; el individual, una por persona',
    (select count(*)::text from public.achievement_unlocks where achievement_code = 'shared-challenges-1' and couple_id = v_couple1)
    || (select count(*)::text from public.achievement_unlocks where achievement_code = 'challenges-1' and user_id in (v_a, v_b)), '^12$') || E'\n';
  v_report := v_report || pg_temp.expect('estadísticas: 1 reto propio y 1 reto compartido',
    pg_temp.stat(v_a, 'personal', 'challenges_completed') || pg_temp.stat(v_a, 'couple', 'shared_challenges'), '^11$') || E'\n';
  v_report := v_report || pg_temp.expect('los logros no dan XP: get_progress sigue sumando solo retos y partidas',
    pg_temp.q('authenticated', v_a, $q$select ((public.get_progress()->>'my_xp')::int = (select coalesce(sum(xp_awarded), 0) from public.challenge_completions where user_id = auth.uid()))::text$q$), '^true$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[5] Partidas: preguntas de pareja a su ritmo y en vivo\n';
  v_s := pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('couple-questions', 'async')).id::text$q$);
  for i in 1..5 loop
    perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, %s::smallint, 'a')::text$q$, v_s, i));
    perform pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, %s::smallint, 'b')::text$q$, v_s, i));
  end loop;
  v_report := v_report || pg_temp.expect('al completar la primera partida: games-1, answers-1 y couple-games-1',
    pg_temp.q('authenticated', v_a, $q$select (public.get_achievements()->'newly')::text$q$), '^\["answers-1", "couple-games-1", "games-1"\]$') || E'\n';
  v_report := v_report || pg_temp.expect('estadísticas: 1 partida, 5 respuestas escritas, partida de pareja contada',
    pg_temp.stat(v_a, 'personal', 'games_completed') || pg_temp.stat(v_a, 'personal', 'answers_written') || pg_temp.stat(v_a, 'couple', 'couple_games_async'), '^151$') || E'\n';
  v_report := v_report || pg_temp.expect('con una sola modalidad completada "both-modes" sigue pendiente (1 de 2)',
    pg_temp.field(v_a, 'both-modes', 'unlocked') || pg_temp.field(v_a, 'both-modes', 'progress'), '^false1$') || E'\n';
  v_s := pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('couple-questions', 'simultaneous', 60)).id::text$q$);
  perform pg_temp.q('authenticated', v_b, format($q$select public.mark_ready(%L)::text$q$, v_s));
  for i in 1..5 loop
    perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, %s::smallint, 'a')::text$q$, v_s, i));
    perform pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, %s::smallint, 'b')::text$q$, v_s, i));
    perform pg_temp.q('authenticated', v_a, format($q$select public.mark_ready(%L)::text$q$, v_s));
    perform pg_temp.q('authenticated', v_b, format($q$select public.mark_ready(%L)::text$q$, v_s));
  end loop;
  v_report := v_report || pg_temp.expect('completar una partida en vivo desbloquea "both-modes"',
    pg_temp.q('authenticated', v_b, $q$select (public.get_achievements()->'newly')::text$q$), '"both-modes"') || E'\n';
  v_report := v_report || pg_temp.expect('estadísticas de pareja: 2 partidas (1 a su ritmo y 1 en vivo)',
    pg_temp.stat(v_a, 'couple', 'couple_games_completed') || pg_temp.stat(v_a, 'couple', 'couple_games_async') || pg_temp.stat(v_a, 'couple', 'couple_games_simultaneous'), '^211$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[6] Cultura: solo cuentan partidas completadas (no se filtra la clave)\n';
  v_s := pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('culture-quiz', 'async')).id::text$q$);
  for i in 1..3 loop
    select k.correct_position into v_pos from public.session_questions sq join public.question_keys k on k.question_id = sq.question_id where sq.session_id::text = v_s and sq.position = i;
    perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, %s::smallint, %L)::text$q$, v_s, i, v_pos::text));
  end loop;
  v_report := v_report || pg_temp.expect('con la partida en curso, ni los aciertos ni las respuestas de Cultura se cuentan',
    pg_temp.stat(v_a, 'personal', 'culture_correct') || pg_temp.stat(v_a, 'personal', 'culture_answered') || pg_temp.stat(v_a, 'couple', 'couple_culture_correct'), '^000$') || E'\n';
  for i in 1..5 loop
    select k.correct_position into v_pos from public.session_questions sq join public.question_keys k on k.question_id = sq.question_id where sq.session_id::text = v_s and sq.position = i;
    if i > 3 then
      perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, %s::smallint, %L)::text$q$, v_s, i, v_pos::text));
    end if;
    perform pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, %s::smallint, %L)::text$q$, v_s, i, ((v_pos % 4) + 1)::text));
  end loop;
  v_report := v_report || pg_temp.expect('completada: A acertó 5 de 5 y B 0 de 5; la pareja suma 5 de 10',
    pg_temp.stat(v_a, 'personal', 'culture_correct') || pg_temp.stat(v_b, 'personal', 'culture_correct') || pg_temp.stat(v_a, 'personal', 'culture_answered')
    || '/' || pg_temp.stat(v_a, 'couple', 'couple_culture_correct') || pg_temp.stat(v_a, 'couple', 'couple_culture_answered'), '^505/510$') || E'\n';
  v_s2 := pg_temp.q('authenticated', v_a, $q$select (public.start_game_session('culture-quiz', 'async')).id::text$q$);
  for i in 1..5 loop
    select k.correct_position into v_pos from public.session_questions sq join public.question_keys k on k.question_id = sq.question_id where sq.session_id::text = v_s2 and sq.position = i;
    perform pg_temp.q('authenticated', v_a, format($q$select public.submit_answer(%L, %s::smallint, %L)::text$q$, v_s2, i, v_pos::text));
    perform pg_temp.q('authenticated', v_b, format($q$select public.submit_answer(%L, %s::smallint, %L)::text$q$, v_s2, i, v_pos::text));
  end loop;
  v_report := v_report || pg_temp.expect('con 10 aciertos propios (5 + 5) se desbloquea "culture-10" para A',
    (pg_temp.q('authenticated', v_a, $q$select (public.get_achievements()->'newly')::text$q$) ~ 'culture-10')::text, '^true$') || E'\n';
  v_report := v_report || pg_temp.expect('B tiene 5 aciertos: "culture-10" sigue pendiente (5 de 10); la pareja suma 15 de 20',
    pg_temp.field(v_b, 'culture-10', 'unlocked') || pg_temp.field(v_b, 'culture-10', 'progress') || '/' || pg_temp.stat(v_a, 'couple', 'couple_culture_correct'), '^false5/15$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[7] Visibilidad (RLS)\n';
  v_report := v_report || pg_temp.expect('A ve sus logros individuales y los de pareja; B ve los individuales de A (pareja vigente)',
    pg_temp.q('authenticated', v_a, format($q$select (count(*) > 0)::text from public.achievement_unlocks where user_id = %L$q$, v_a))
    || pg_temp.q('authenticated', v_b, format($q$select (count(*) > 0)::text from public.achievement_unlocks where user_id = %L$q$, v_a))
    || pg_temp.q('authenticated', v_b, format($q$select (count(*) > 0)::text from public.achievement_unlocks where couple_id = %L$q$, v_couple1)), '^truetruetrue$') || E'\n';
  v_report := v_report || pg_temp.expect('otra pareja y una persona sin pareja no ven nada de A ni de su pareja',
    pg_temp.q('authenticated', v_d, format($q$select count(*)::text from public.achievement_unlocks where user_id in (%L, %L) or couple_id = %L$q$, v_a, v_b, v_couple1))
    || pg_temp.q('authenticated', v_c, format($q$select count(*)::text from public.achievement_unlocks where user_id in (%L, %L) or couple_id = %L$q$, v_a, v_b, v_couple1)), '^00$') || E'\n';
  v_report := v_report || pg_temp.expect('cada quien solo ve los de su propio entorno: D no ve nada si no desbloqueó',
    pg_temp.q('authenticated', v_d, 'select count(*)::text from public.achievement_unlocks'), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('el catálogo es legible con sesión pero no para anon',
    pg_temp.q('authenticated', v_c, 'select count(*)::text from public.achievements') || pg_temp.q('anon', null, 'select count(*)::text from public.achievements'),
    '^14ERR:42501:permission denied for table achievements$') || E'\n';
  v_report := v_report || pg_temp.expect('los clientes no pueden escribir: solo SELECT sobre las dos tablas',
    pg_temp.q('authenticated', v_a, $q$insert into public.achievement_unlocks (achievement_code, scope, user_id) values ('games-5', 'individual', auth.uid())$q$)
    || pg_temp.q('authenticated', v_a, $q$update public.achievements set threshold = 1$q$)
    || pg_temp.q('authenticated', v_a, $q$delete from public.achievement_unlocks$q$), '^(ERR:42501:permission denied for table achievement(s|_unlocks)){3}$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[8] Guardas de integridad (incluso para el rol postgres)\n';
  v_report := v_report || pg_temp.expect('un desbloqueo no se modifica ni se borra',
    pg_temp.q('postgres', null, $q$update public.achievement_unlocks set unlocked_at = now() - interval '1 day'$q$)
    || pg_temp.q('postgres', null, $q$delete from public.achievement_unlocks$q$), '^(ERR:55000:Un logro desbloqueado no se modifica ni se borra){2}$') || E'\n';
  v_report := v_report || pg_temp.expect('no se desbloquea dos veces el mismo logro',
    pg_temp.q('postgres', null, format($q$insert into public.achievement_unlocks (achievement_code, scope, user_id) values ('challenges-1', 'individual', %L)$q$, v_a)), '^ERR:23505:') || E'\n';
  v_report := v_report || pg_temp.expect('el tipo del desbloqueo debe coincidir con el del logro; el dueño debe coincidir con el tipo',
    pg_temp.q('postgres', null, format($q$insert into public.achievement_unlocks (achievement_code, scope, user_id) values ('both-modes', 'individual', %L)$q$, v_c))
    || pg_temp.q('postgres', null, format($q$insert into public.achievement_unlocks (achievement_code, scope, user_id, couple_id) values ('games-5', 'individual', %L, %L)$q$, v_c, v_couple1))
    || pg_temp.q('postgres', null, format($q$insert into public.achievement_unlocks (achievement_code, scope, user_id) values ('games-5', 'couple', %L)$q$, v_c)),
    '^(ERR:(55000|23514):.*){3}$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[9] Pareja archivada\n';
  perform pg_temp.q('authenticated', v_a, 'select public.leave_couple()');
  v_report := v_report || pg_temp.expect('tras archivar: no se desbloquean logros de la pareja archivada',
    pg_temp.q('postgres', null, format($q$insert into public.achievement_unlocks (achievement_code, scope, couple_id) values ('couple-games-5', 'couple', %L)$q$, v_couple1)), '^ERR:55000:Solo una pareja activa') || E'\n';
  v_report := v_report || pg_temp.expect('los logros de pareja siguen legibles para los dos como historial, pero ya no se ven los individuales de quien fue pareja',
    pg_temp.q('authenticated', v_b, format($q$select (count(*) > 0)::text from public.achievement_unlocks where couple_id = %L$q$, v_couple1))
    || pg_temp.q('authenticated', v_b, format($q$select count(*)::text from public.achievement_unlocks where user_id = %L$q$, v_a)), '^true0$') || E'\n';
  v_report := v_report || pg_temp.expect('sin pareja activa: solo los 8 individuales, que se conservan, y sin estadísticas de pareja',
    pg_temp.q('authenticated', v_a, $q$select (public.get_achievements()->>'total') || '/' || (public.get_stats()->'couple')::text$q$)
    || pg_temp.q('authenticated', v_a, $q$select ((public.get_achievements()->>'unlocked_count')::int > 0)::text$q$), '^8/nulltrue$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[10] Inventario\n';
  v_report := v_report || pg_temp.expect('get_stats y get_achievements: SECURITY DEFINER, search_path vacío, solo authenticated',
    (select string_agg(proname || ':' || prosecdef || ':' || coalesce(proconfig @> array['search_path=""'], false) || ':' || has_function_privilege('authenticated', oid, 'EXECUTE') || ':' || has_function_privilege('anon', oid, 'EXECUTE')
                       || ':' || (select coalesce(bool_or(a.grantee = 0), false) from aclexplode(proacl) a), ' ' order by proname)
       from pg_proc where pronamespace = 'public'::regnamespace and proname in ('get_stats', 'get_achievements')),
    '^get_achievements:true:true:true:false:false get_stats:true:true:true:false:false$') || E'\n';
  v_report := v_report || pg_temp.expect('ninguna recibe un identificador de usuario',
    (select count(*)::text from pg_proc where pronamespace = 'public'::regnamespace and proname in ('get_stats', 'get_achievements') and pronargs <> 0), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('las funciones internas no son accesibles para clientes',
    (select count(*)::text from pg_proc where pronamespace = 'private'::regnamespace and proname in ('user_metrics', 'couple_metrics', 'active_couple_of')
        and (has_function_privilege('authenticated', oid, 'EXECUTE') or has_function_privilege('anon', oid, 'EXECUTE'))), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('RLS activada y solo SELECT para clientes en las dos tablas',
    (select count(*)::text from pg_class where oid in ('public.achievements'::regclass, 'public.achievement_unlocks'::regclass) and relrowsecurity)
    || (select string_agg(distinct privilege_type, ',') from information_schema.role_table_grants where table_schema = 'public'
          and table_name in ('achievements', 'achievement_unlocks') and grantee in ('anon', 'authenticated', 'PUBLIC') and grantee <> 'anon'), '^2SELECT$') || E'\n';

  raise exception E'RESULTADO OK: todas las pruebas pasaron (los datos de prueba se revirtieron; este error es intencional).\n%', v_report;
end
$test$;
