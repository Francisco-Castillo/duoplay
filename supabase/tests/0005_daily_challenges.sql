-- Pruebas de los retos diarios (etapa 4, incremento 2).
-- Requiere migraciones 0001 a 0005 y los seeds 0001 y 0002 ya ejecutados.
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
  v_first text;
  v_second text;
  v_reward int;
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
  select u, 'authenticated', 'authenticated', 'ch-test-' || n || '@example.invalid', jsonb_build_object('display_name', 'Usuario ' || n)
    from (values (v_a, 'a'), (v_b, 'b'), (v_c, 'c'), (v_d, 'd'), (v_e, 'e')) t (u, n);
  update public.profiles set country_code = 'AR', native_language = 'es' where id in (v_a, v_b, v_c, v_d, v_e);

  -- Pareja 1 (A + B) y pareja 2 (D + E), ambas activas, en zona UTC.
  v_code := pg_temp.q('authenticated', v_a, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_b, format($q$select public.join_couple(%L)::text$q$, v_code));
  v_code := pg_temp.q('authenticated', v_d, $q$select (public.create_couple('national', 'UTC')).invite_code$q$);
  perform pg_temp.q('authenticated', v_e, format($q$select public.join_couple(%L)::text$q$, v_code));
  select couple_id into v_couple1 from public.couple_members where user_id = v_a;

  -- ==========================================================================================
  v_report := v_report || E'\n[1] Acceso\n';
  v_report := v_report || pg_temp.expect('anon no puede ejecutar las funciones',
    pg_temp.q('anon', null, 'select public.get_today_challenge()::text') || pg_temp.q('anon', null, 'select public.complete_today_challenge()::text') || pg_temp.q('anon', null, 'select public.get_progress()::text'),
    '^ERR:42501:permission denied for function get_today_challengeERR:42501:permission denied for function complete_today_challengeERR:42501:permission denied for function get_progress$') || E'\n';
  v_report := v_report || pg_temp.expect('sin identidad: not_authenticated',
    pg_temp.q('authenticated', null, 'select public.get_today_challenge()::text'), '^ERR:28000:not_authenticated$') || E'\n';
  v_report := v_report || pg_temp.expect('sin pareja activa: no_active_couple (get y complete)',
    pg_temp.q('authenticated', v_c, 'select public.get_today_challenge()::text') || pg_temp.q('authenticated', v_c, 'select public.complete_today_challenge()::text'),
    '^ERR:P0001:no_active_coupleERR:P0001:no_active_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('sin pareja: get_progress da XP individual 0 y pareja nula',
    pg_temp.q('authenticated', v_c, 'select public.get_progress()::text'), '"couple_xp": null') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[2] Los clientes no escriben directamente\n';
  v_report := v_report || pg_temp.expect('authenticated no puede insertar en challenges',
    pg_temp.q('authenticated', v_a, $q$insert into public.challenges (id, category, xp_reward, title_es, title_pl, body_es, body_pl) values ('x-01','culture',1,'a','a','a','a')$q$), '^ERR:42501:') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated no puede insertar, actualizar ni borrar retos de pareja',
    pg_temp.q('authenticated', v_a, format($q$insert into public.couple_challenges (couple_id, challenge_id, local_date, expires_at) values (%L, 'culture-01', current_date, now() + interval '1 day')$q$, v_couple1))
    || pg_temp.q('authenticated', v_a, $q$update public.couple_challenges set bonus_xp = 999$q$)
    || pg_temp.q('authenticated', v_a, $q$delete from public.couple_challenges$q$),
    '^ERR:42501:.*ERR:42501:.*ERR:42501:') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated no puede escribir completaciones',
    pg_temp.q('authenticated', v_a, $q$insert into public.challenge_completions (couple_challenge_id, couple_id, user_id, xp_awarded) values (gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), 9999)$q$)
    || pg_temp.q('authenticated', v_a, $q$update public.challenge_completions set xp_awarded = 9999$q$),
    '^ERR:42501:.*ERR:42501:') || E'\n';
  v_report := v_report || pg_temp.expect('anon no lee ninguna tabla de retos',
    pg_temp.q('anon', null, 'select count(*)::text from public.challenges'), '^ERR:42501:') || E'\n';
  v_report := v_report || pg_temp.expect('el catálogo es legible con sesión (15 retos del seed)',
    pg_temp.q('authenticated', v_c, 'select count(*)::text from public.challenges'), '^15$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[3] get_today_challenge: asignación idempotente y compartida\n';
  v_first := pg_temp.q('authenticated', v_a, $q$select public.get_today_challenge()->>'id'$q$);
  v_report := v_report || pg_temp.expect('A recibe un reto', v_first, '^[0-9a-f-]{36}$') || E'\n';
  v_second := pg_temp.q('authenticated', v_b, $q$select public.get_today_challenge()->>'id'$q$);
  v_report := v_report || pg_temp.expect('B recibe el MISMO reto', v_second, '^' || v_first || '$') || E'\n';
  v_x := pg_temp.q('authenticated', v_a, $q$select public.get_today_challenge()->>'id'$q$);
  v_report := v_report || pg_temp.expect('llamar de nuevo no crea otro (1 fila)',
    v_x || (select count(*)::text from public.couple_challenges where couple_id = v_couple1), '^' || v_first || '1$') || E'\n';
  v_report := v_report || pg_temp.expect('el reto vence en el futuro, en una medianoche UTC, y no tiene bono ni completaciones',
    (select (cc.expires_at > now() and cc.expires_at <= now() + interval '1 day' and (cc.expires_at at time zone 'UTC')::time = '00:00' and cc.bonus_xp is null
             and not exists (select 1 from public.challenge_completions where couple_challenge_id = cc.id))::text
       from public.couple_challenges cc where cc.couple_id = v_couple1), '^true$') || E'\n';
  v_report := v_report || pg_temp.expect('incluye textos en es y pl, categoría y recompensa',
    pg_temp.q('authenticated', v_a, $q$select (public.get_today_challenge()->'challenge')::text$q$), '"title_es".*"title_pl"|"title_pl".*"title_es"') || E'\n';
  v_x := pg_temp.q('authenticated', v_d, $q$select public.get_today_challenge()->>'id'$q$);
  v_report := v_report || pg_temp.expect('la otra pareja recibe su propio reto (otra fila)',
    (select (count(*) = 2 and count(distinct id) = 2)::text from public.couple_challenges), '^true$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[4] complete_today_challenge: XP individual, idempotencia y bono compartido\n';
  select ch.xp_reward into v_reward from public.couple_challenges cc join public.challenges ch on ch.id = cc.challenge_id where cc.couple_id = v_couple1;
  v_report := v_report || pg_temp.expect('A completa: 1 completación con la recompensa del reto',
    pg_temp.q('authenticated', v_a, $q$select jsonb_array_length(public.complete_today_challenge()->'completions')::text$q$), '^1$') || E'\n';
  v_report := v_report || pg_temp.expect('completar dos veces no duplica ni suma',
    pg_temp.q('authenticated', v_a, $q$select jsonb_array_length(public.complete_today_challenge()->'completions')::text$q$), '^1$') || E'\n';
  v_report := v_report || pg_temp.expect('con uno solo no hay bono; XP individual = recompensa',
    (select (bonus_xp is null)::text from public.couple_challenges where couple_id = v_couple1)
    || pg_temp.q('authenticated', v_a, $q$select (public.get_progress()->>'my_xp')$q$), '^true' || v_reward || '$') || E'\n';
  v_x := pg_temp.q('authenticated', v_b, $q$select jsonb_array_length(public.complete_today_challenge()->'completions')::text$q$);
  v_report := v_report || pg_temp.expect('B completa: 2 completaciones y bono = la mitad de la recompensa',
    v_x || (select bonus_xp::text from public.couple_challenges where couple_id = v_couple1), '^2' || (v_reward / 2) || '$') || E'\n';
  v_report := v_report || pg_temp.expect('XP de la pareja = ambos + bono; el individual de B no incluye el bono',
    pg_temp.q('authenticated', v_b, $q$select (public.get_progress()->>'couple_xp')$q$) || '/' || pg_temp.q('authenticated', v_b, $q$select (public.get_progress()->>'my_xp')$q$),
    '^' || (2 * v_reward + v_reward / 2) || '/' || v_reward || '$') || E'\n';
  perform pg_temp.q('authenticated', v_a, 'select public.complete_today_challenge()::text');
  v_report := v_report || pg_temp.expect('una tercera llamada no cambia el bono ni las completaciones',
    (select bonus_xp::text || '/' || (select count(*) from public.challenge_completions where couple_id = v_couple1) from public.couple_challenges where couple_id = v_couple1),
    '^' || (v_reward / 2) || '/2$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[5] Aislamiento entre parejas\n';
  v_report := v_report || pg_temp.expect('A ve solo los retos y completaciones de su pareja',
    pg_temp.q('authenticated', v_a, 'select count(*)::text from public.couple_challenges') || pg_temp.q('authenticated', v_a, 'select count(*)::text from public.challenge_completions'), '^12$') || E'\n';
  v_report := v_report || pg_temp.expect('D (otra pareja, sin completar) no ve ninguna completación',
    pg_temp.q('authenticated', v_d, 'select count(*)::text from public.challenge_completions'), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('C (sin pareja) no ve nada',
    pg_temp.q('authenticated', v_c, 'select count(*)::text from public.couple_challenges'), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('el XP de D es el suyo, no el de la otra pareja',
    pg_temp.q('authenticated', v_d, $q$select (public.get_progress()->>'my_xp') || '/' || (public.get_progress()->>'couple_xp')$q$), '^0/0$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[6] Zona horaria y vencimiento\n';
  perform pg_temp.q('authenticated', v_a, $q$select public.update_couple_timezone('Pacific/Kiritimati')::text$q$);
  v_x := pg_temp.q('authenticated', v_b, $q$select public.get_today_challenge()->>'id'$q$);
  v_report := v_report || pg_temp.expect('cambiar la zona horaria no altera ni duplica el reto vigente',
    v_x || (select count(*)::text from public.couple_challenges where couple_id = v_couple1), '^' || v_first || '1$') || E'\n';
  -- Se envejece el reto (los guardas de historial se desactivan solo dentro de esta prueba, que se revierte).
  alter table public.couple_challenges disable trigger user;
  update public.couple_challenges set created_at = now() - interval '2 days', expires_at = now() - interval '1 day' where couple_id = v_couple1;
  alter table public.couple_challenges enable trigger user;
  v_report := v_report || pg_temp.expect('con el reto vencido no se puede completar',
    pg_temp.q('authenticated', v_a, 'select public.complete_today_challenge()::text'), '^ERR:P0001:no_active_challenge$') || E'\n';
  v_second := pg_temp.q('authenticated', v_a, $q$select public.get_today_challenge()->>'id'$q$);
  v_report := v_report || pg_temp.expect('al abrir el día siguiente se asigna uno nuevo y distinto',
    (select (count(*) = 2 and count(distinct challenge_id) = 2)::text from public.couple_challenges where couple_id = v_couple1), '^true$') || E'\n';
  v_report := v_report || pg_temp.expect('no hay castigo: el XP anterior se conserva',
    pg_temp.q('authenticated', v_a, $q$select (public.get_progress()->>'my_xp')$q$), '^' || v_reward || '$') || E'\n';
  v_report := v_report || pg_temp.expect('el nuevo reto vence tras la medianoche local de Kiritimati (UTC+14)',
    (select ((cc.expires_at at time zone 'Pacific/Kiritimati')::time = '00:00' and cc.expires_at > now())::text
       from public.couple_challenges cc where cc.id::text = v_second), '^true$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[7] Pareja archivada: historial de solo lectura\n';
  perform pg_temp.q('authenticated', v_a, 'select public.leave_couple()');
  v_report := v_report || pg_temp.expect('tras archivar no se obtiene ni se completa un reto',
    pg_temp.q('authenticated', v_b, 'select public.get_today_challenge()::text') || pg_temp.q('authenticated', v_b, 'select public.complete_today_challenge()::text'),
    '^ERR:P0001:no_active_coupleERR:P0001:no_active_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('el historial sigue siendo legible para los dos',
    pg_temp.q('authenticated', v_b, 'select count(*)::text from public.couple_challenges') || pg_temp.q('authenticated', v_a, 'select count(*)::text from public.challenge_completions'), '^22$') || E'\n';
  v_report := v_report || pg_temp.expect('el XP individual se conserva tras archivar; el de pareja deja de existir',
    pg_temp.q('authenticated', v_b, $q$select (public.get_progress()->>'my_xp') || '/' || coalesce(public.get_progress()->>'couple_xp', 'null')$q$), '^' || v_reward || '/null$') || E'\n';
  v_report := v_report || pg_temp.expect('un reto no se asigna a una pareja archivada (ni con acceso directo)',
    (select pg_temp.q('postgres', null, format($q$insert into public.couple_challenges (couple_id, challenge_id, local_date, expires_at) values (%L, 'culture-01', current_date, now() + interval '1 day')$q$, v_couple1))), '^ERR:55000:') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[8] Guardas de integridad (incluso para el rol postgres)\n';
  v_report := v_report || pg_temp.expect('una completación no se modifica ni se borra',
    pg_temp.q('postgres', null, 'update public.challenge_completions set xp_awarded = 1') || pg_temp.q('postgres', null, 'delete from public.challenge_completions'),
    '^ERR:55000:.*ERR:55000:') || E'\n';
  v_report := v_report || pg_temp.expect('un reto asignado no se borra ni cambia de fecha o reto',
    pg_temp.q('postgres', null, 'delete from public.couple_challenges') || pg_temp.q('postgres', null, $q$update public.couple_challenges set challenge_id = 'culture-02'$q$),
    '^ERR:55000:.*ERR:55000:') || E'\n';
  v_report := v_report || pg_temp.expect('el bono ya otorgado no se modifica',
    pg_temp.q('postgres', null, 'update public.couple_challenges set bonus_xp = 99 where bonus_xp is not null'), '^ERR:55000:') || E'\n';
  v_report := v_report || pg_temp.expect('no se registra una completación de alguien ajeno a la pareja',
    pg_temp.q('postgres', null, format($q$insert into public.challenge_completions (couple_challenge_id, couple_id, user_id, xp_awarded) select id, couple_id, %L, 5 from public.couple_challenges limit 1$q$, v_c)),
    '^ERR:23503:') || E'\n';
  v_report := v_report || pg_temp.expect('categoría y recompensa inválidas se rechazan',
    pg_temp.q('postgres', null, $q$insert into public.challenges (id, category, xp_reward, title_es, title_pl, body_es, body_pl) values ('zz-01','otra',5,'a','a','a','a')$q$)
    || pg_temp.q('postgres', null, $q$insert into public.challenges (id, category, xp_reward, title_es, title_pl, body_es, body_pl) values ('zz-02','culture',0,'a','a','a','a')$q$),
    '^ERR:23514:.*ERR:23514:') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[9] Inventario\n';
  v_report := v_report || pg_temp.expect('las tres funciones nuevas: SECURITY DEFINER, search_path vacío, solo authenticated, sin parámetros de identidad',
    (select string_agg(proname || ':' || prosecdef || ':' || coalesce(proconfig @> array['search_path=""'], false) || ':' || has_function_privilege('authenticated', oid, 'EXECUTE') || ':' || has_function_privilege('anon', oid, 'EXECUTE')
                       || ':' || (select coalesce(bool_or(a.grantee = 0), false) from aclexplode(proacl) a) || ':' || coalesce(array_to_string(proargnames, ','), ''), ' ' order by proname)
       from pg_proc where pronamespace = 'public'::regnamespace and proname in ('get_today_challenge', 'complete_today_challenge', 'get_progress')),
    '^complete_today_challenge:true:true:true:false:false: get_progress:true:true:true:false:false: get_today_challenge:true:true:true:false:false:$') || E'\n';
  v_report := v_report || pg_temp.expect('las tres tablas nuevas tienen RLS y solo una política de lectura cada una',
    (select string_agg(c.relname || ':' || c.relrowsecurity || ':' || (select count(*) from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname and p.cmd = 'SELECT') || ':' || (select count(*) from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname), ' ' order by c.relname)
       from pg_class c where c.relnamespace = 'public'::regnamespace and c.relname in ('challenges', 'couple_challenges', 'challenge_completions')),
    '^challenge_completions:true:1:1 challenges:true:1:1 couple_challenges:true:1:1$') || E'\n';
  v_report := v_report || pg_temp.expect('los clientes solo tienen SELECT sobre las tablas nuevas',
    (select count(*)::text from information_schema.role_table_grants where table_schema = 'public' and table_name in ('challenges', 'couple_challenges', 'challenge_completions')
        and grantee in ('anon', 'authenticated', 'PUBLIC') and privilege_type <> 'SELECT'), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('el seed tiene 5 retos por categoría',
    (select string_agg(category || ':' || n, ',' order by category) from (select category, count(*) n from public.challenges where is_active group by category) t), '^connection:5,culture:5,language:5$') || E'\n';

  raise exception E'RESULTADO OK: todas las pruebas pasaron (los datos de prueba se revirtieron; este error es intencional).\n%', v_report;
end
$test$;
