-- Pruebas de las funciones de parejas (etapa 3, incremento 3).
-- Requiere migraciones 0001 a 0004 y el seed 0001 ya ejecutados.
--
-- CÓMO EJECUTAR: pegar el archivo COMPLETO en el SQL Editor (rol postgres) y ejecutarlo una vez.
-- Igual que las otras pruebas: una única sentencia DO que simula roles y TERMINA SIEMPRE CON UN "ERROR"
-- A PROPÓSITO para revertir todo.
--   · "RESULTADO OK: ..." seguido de la lista  → todas las pruebas pasaron.
--   · "FALLÓ: <prueba> | esperado ... | obtenido ..." → esa prueba falló.
--
-- Las carreras entre sesiones simultáneas NO se pueden probar en un único script: las cubre
-- supabase/tests/concurrency/ (se ejecuta en un PostgreSQL local, no en Supabase).

do $test$
declare
  v_a uuid := gen_random_uuid();   -- A y D forman la pareja 1
  v_b uuid := gen_random_uuid();
  v_c uuid := gen_random_uuid();   -- C nunca tiene pareja
  v_d uuid := gen_random_uuid();
  v_e uuid := gen_random_uuid();
  v_f uuid := gen_random_uuid();   -- F tiene el perfil incompleto
  v_code1 text;
  v_code2 text;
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
  select u, 'authenticated', 'authenticated', 'fn-test-' || n || '@example.invalid', jsonb_build_object('display_name', 'Usuario ' || n)
    from (values (v_a, 'a'), (v_b, 'b'), (v_c, 'c'), (v_d, 'd'), (v_e, 'e'), (v_f, 'f')) t (u, n);
  -- Perfil completo para todos menos F.
  update public.profiles set country_code = 'AR', native_language = 'es' where id in (v_a, v_b, v_c, v_d, v_e);

  -- ==========================================================================================
  v_report := v_report || E'\n[1] Acceso a las funciones\n';
  v_report := v_report || pg_temp.expect('anon no puede ejecutar create_couple',
    pg_temp.q('anon', null, $q$select public.create_couple('national', 'UTC')::text$q$), '^ERR:42501:permission denied for function create_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('anon no puede ejecutar join_couple',
    pg_temp.q('anon', null, $q$select public.join_couple('ABCDEFGH')::text$q$), '^ERR:42501:permission denied for function join_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('anon no puede ejecutar leave_couple',
    pg_temp.q('anon', null, 'select public.leave_couple()'), '^ERR:42501:permission denied for function leave_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('anon no puede ejecutar regenerate_invite ni update_couple_timezone',
    pg_temp.q('anon', null, 'select public.regenerate_invite()::text') || pg_temp.q('anon', null, $q$select public.update_couple_timezone('UTC')::text$q$),
    '^ERR:42501:permission denied for function regenerate_invite' || 'ERR:42501:permission denied for function update_couple_timezone$') || E'\n';
  v_report := v_report || pg_temp.expect('authenticated sin identidad (sin sub en el JWT) es rechazado',
    pg_temp.q('authenticated', null, $q$select public.create_couple('national', 'UTC')::text$q$), '^ERR:28000:not_authenticated$') || E'\n';
  v_report := v_report || pg_temp.expect('un identificador inexistente es rechazado',
    pg_temp.q('authenticated', gen_random_uuid(), 'select public.leave_couple()'), '^ERR:28000:not_authenticated$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[2] create_couple\n';
  v_report := v_report || pg_temp.expect('perfil incompleto: no puede crear',
    pg_temp.q('authenticated', v_f, $q$select public.create_couple('national', 'UTC')::text$q$), '^ERR:P0001:profile_incomplete$') || E'\n';
  v_report := v_report || pg_temp.expect('tipo inválido',
    pg_temp.q('authenticated', v_c, $q$select public.create_couple('x', 'UTC')::text$q$), '^ERR:22023:invalid_kind$') || E'\n';
  v_report := v_report || pg_temp.expect('tipo nulo',
    pg_temp.q('authenticated', v_c, $q$select public.create_couple(null, 'UTC')::text$q$), '^ERR:22023:invalid_kind$') || E'\n';
  v_report := v_report || pg_temp.expect('zona horaria inválida',
    pg_temp.q('authenticated', v_c, $q$select public.create_couple('national', 'Marte/Olimpo')::text$q$), '^ERR:22023:invalid_timezone$') || E'\n';
  v_report := v_report || pg_temp.expect('zona horaria nula',
    pg_temp.q('authenticated', v_c, $q$select public.create_couple('national', null)::text$q$), '^ERR:22023:invalid_timezone$') || E'\n';
  v_report := v_report || pg_temp.expect('los rechazos no dejaron parejas creadas',
    (select count(*)::text from public.couples where created_by in (v_c, v_f)), '^0$') || E'\n';

  v_report := v_report || pg_temp.expect('A crea una pareja internacional',
    pg_temp.q('authenticated', v_a, $q$select (c.kind || '|' || c.timezone || '|' || c.created_by::text || '|' || (c.activated_at is null)::text) from public.create_couple('international', 'America/Argentina/Buenos_Aires') c$q$),
    '^international\|America/Argentina/Buenos_Aires\|' || v_a::text || '\|true$') || E'\n';
  select id, invite_code into v_couple1, v_code1 from public.couples where created_by = v_a;
  v_report := v_report || pg_temp.expect('el código tiene el formato esperado (8 caracteres, alfabeto sin ambiguos)',
    v_code1, '^[ABCDEFGHJKMNPQRSTUVWXYZ2-9]{8}$') || E'\n';
  v_report := v_report || pg_temp.expect('el código vence en 7 días',
    (select (invite_expires_at between now() + interval '6 days 23 hours' and now() + interval '7 days 1 hour')::text from public.couples where id = v_couple1), '^true$') || E'\n';
  v_report := v_report || pg_temp.expect('A queda como integrante 1, vigente',
    (select slot || '|' || (left_at is null)::text from public.couple_members where couple_id = v_couple1 and user_id = v_a), '^1\|true$') || E'\n';
  v_report := v_report || pg_temp.expect('A no puede crear una segunda pareja',
    pg_temp.q('authenticated', v_a, $q$select public.create_couple('national', 'UTC')::text$q$), '^ERR:P0001:already_in_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('A ve su pareja pendiente y su código por RLS',
    pg_temp.q('authenticated', v_a, 'select invite_code from public.couples'), '^' || v_code1 || '$') || E'\n';
  v_report := v_report || pg_temp.expect('nadie más ve el código (C no ve parejas)',
    pg_temp.q('authenticated', v_c, 'select count(*)::text from public.couples'), '^0$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[3] join_couple: rechazos, intentos fallidos y límite\n';
  v_report := v_report || pg_temp.expect('perfil incompleto: no puede unirse (y no cuenta como intento)',
    pg_temp.q('authenticated', v_f, format($q$select public.join_couple(%L)::text$q$, v_code1)), '"reason": "profile_incomplete"') || E'\n';
  v_report := v_report || pg_temp.expect('A no puede unirse a su propia pareja con su propio código',
    pg_temp.q('authenticated', v_a, format($q$select public.join_couple(%L)::text$q$, v_code1)), '"reason": "already_in_couple"') || E'\n';
  v_report := v_report || pg_temp.expect('código inexistente: invalid_code',
    pg_temp.q('authenticated', v_d, $q$select public.join_couple('ZZZZZZZZ')::text$q$), '^\{"ok": false, "reason": "invalid_code"\}$') || E'\n';
  v_report := v_report || pg_temp.expect('el intento fallido PERSISTE tras la llamada (no se revierte)',
    (select count(*)::text from public.join_attempts where user_id = v_d), '^1$') || E'\n';
  v_report := v_report || pg_temp.expect('código mal formado: mismo motivo y también cuenta',
    pg_temp.q('authenticated', v_d, $q$select public.join_couple('abc')::text$q$), '^\{"ok": false, "reason": "invalid_code"\}$') || E'\n';
  v_report := v_report || pg_temp.expect('código nulo: mismo motivo y también cuenta',
    pg_temp.q('authenticated', v_d, 'select public.join_couple(null)::text'), '^\{"ok": false, "reason": "invalid_code"\}$') || E'\n';
  update public.couples set invite_expires_at = now() - interval '1 day' where id = v_couple1;
  v_report := v_report || pg_temp.expect('código vencido: el mismo motivo que uno inexistente',
    pg_temp.q('authenticated', v_d, format($q$select public.join_couple(%L)::text$q$, v_code1)), '^\{"ok": false, "reason": "invalid_code"\}$') || E'\n';
  v_report := v_report || pg_temp.expect('4 intentos fallidos registrados',
    (select count(*)::text from public.join_attempts where user_id = v_d), '^4$') || E'\n';

  v_report := v_report || pg_temp.expect('regenerate_invite: A obtiene un código nuevo vigente',
    pg_temp.q('authenticated', v_a, 'select (invite_code <> ''' || v_code1 || ''' and invite_expires_at > now() + interval ''6 days'')::text from public.regenerate_invite()'), '^true$') || E'\n';
  select invite_code into v_code2 from public.couples where id = v_couple1;
  v_report := v_report || pg_temp.expect('el código anterior deja de servir (5.º intento fallido)',
    pg_temp.q('authenticated', v_d, format($q$select public.join_couple(%L)::text$q$, v_code1)), '"reason": "invalid_code"') || E'\n';
  v_report := v_report || pg_temp.expect('con 5 fallidos, D queda limitado',
    pg_temp.q('authenticated', v_d, format($q$select public.join_couple(%L)::text$q$, v_code2)), '^\{"ok": false, "reason": "rate_limited"\}$') || E'\n';
  v_report := v_report || pg_temp.expect('el límite bloquea incluso el código CORRECTO: D no entró',
    (select count(*)::text from public.couple_members where couple_id = v_couple1), '^1$') || E'\n';
  v_report := v_report || pg_temp.expect('estar limitado no suma más intentos',
    (select count(*)::text from public.join_attempts where user_id = v_d), '^5$') || E'\n';
  v_report := v_report || pg_temp.expect('el límite es por persona: E (sin intentos) puede equivocarse sin verse limitada',
    pg_temp.q('authenticated', v_e, $q$select public.join_couple('ZZZZZZZZ')::text$q$), '"reason": "invalid_code"') || E'\n';

  update public.join_attempts set attempted_at = now() - interval '14 minutes' where user_id = v_d;
  v_report := v_report || pg_temp.expect('a los 14 minutos los 5 fallidos aún cuentan: sigue limitado',
    pg_temp.q('authenticated', v_d, format($q$select public.join_couple(%L)::text$q$, v_code2)), '"reason": "rate_limited"') || E'\n';
  update public.join_attempts set attempted_at = now() - interval '16 minutes' where user_id = v_d;
  v_report := v_report || pg_temp.expect('pasados 15 minutos, D puede intentar de nuevo; el código se acepta en minúsculas y con guion',
    pg_temp.q('authenticated', v_d, format($q$select public.join_couple(%L)::text$q$, lower(substr(v_code2, 1, 4) || '-' || substr(v_code2, 5)))),
    '^\{"ok": true, "couple_id": "' || v_couple1::text || '"\}$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[4] Efectos de unirse\n';
  v_report := v_report || pg_temp.expect('la pareja queda activa y sin código',
    (select (activated_at is not null)::text || '|' || (invite_code is null)::text || '|' || (invite_expires_at is null)::text || '|' || (ended_at is null)::text from public.couples where id = v_couple1),
    '^true\|true\|true\|true$') || E'\n';
  v_report := v_report || pg_temp.expect('A es el integrante 1 y D el 2, ambos vigentes',
    (select string_agg(user_id::text || ':' || slot, ',' order by slot) from public.couple_members where couple_id = v_couple1 and left_at is null),
    '^' || v_a::text || ':1,' || v_d::text || ':2$') || E'\n';
  v_report := v_report || pg_temp.expect('el tipo y el creador no cambiaron',
    (select kind || '|' || created_by::text from public.couples where id = v_couple1), '^international\|' || v_a::text || '$') || E'\n';
  v_report := v_report || pg_temp.expect('el código usado ya no sirve para un tercero (E)',
    pg_temp.q('authenticated', v_e, format($q$select public.join_couple(%L)::text$q$, v_code2)), '"reason": "invalid_code"') || E'\n';
  v_report := v_report || pg_temp.expect('quien ya está en pareja no puede unirse a otra',
    pg_temp.q('authenticated', v_d, $q$select public.join_couple('ZZZZZZZZ')::text$q$), '"reason": "already_in_couple"') || E'\n';
  v_report := v_report || pg_temp.expect('D ve la pareja y el perfil de A',
    pg_temp.q('authenticated', v_d, $q$select (select count(*) from public.couples)::text || '|' || (select count(*) from public.profiles)$q$), '^1\|2$') || E'\n';
  v_report := v_report || pg_temp.expect('E sigue sin ver nada de la pareja',
    pg_temp.q('authenticated', v_e, 'select count(*)::text from public.couple_members'), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('regenerate_invite: ya no hay pareja pendiente (A)',
    pg_temp.q('authenticated', v_a, 'select public.regenerate_invite()::text'), '^ERR:P0001:no_pending_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('regenerate_invite: tampoco para D',
    pg_temp.q('authenticated', v_d, 'select public.regenerate_invite()::text'), '^ERR:P0001:no_pending_couple$') || E'\n';

  insert into public.join_attempts (user_id, attempted_at) values (v_e, now() - interval '2 days');
  perform pg_temp.q('authenticated', v_e, $q$select public.join_couple('ZZZZZZZZ')::text$q$);
  v_report := v_report || pg_temp.expect('los intentos de más de 1 día se limpian solos',
    (select count(*)::text from public.join_attempts where user_id = v_e and attempted_at < now() - interval '1 hour'), '^0$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[5] update_couple_timezone\n';
  v_report := v_report || pg_temp.expect('A cambia la zona horaria de la pareja activa',
    pg_temp.q('authenticated', v_a, $q$select timezone from public.update_couple_timezone('Europe/Warsaw')$q$), '^Europe/Warsaw$') || E'\n';
  v_report := v_report || pg_temp.expect('D (la otra integrante) también puede cambiarla',
    pg_temp.q('authenticated', v_d, $q$select timezone from public.update_couple_timezone('America/Argentina/Buenos_Aires')$q$), '^America/Argentina/Buenos_Aires$') || E'\n';
  v_report := v_report || pg_temp.expect('el cambio no altera la historia (activated_at, tipo)',
    (select (activated_at <= now())::text || '|' || kind from public.couples where id = v_couple1), '^true\|international$') || E'\n';
  v_report := v_report || pg_temp.expect('zona horaria inválida',
    pg_temp.q('authenticated', v_a, $q$select timezone from public.update_couple_timezone('Marte/Olimpo')$q$), '^ERR:22023:invalid_timezone$') || E'\n';
  v_report := v_report || pg_temp.expect('E, sin pareja, no puede cambiar la de otros',
    pg_temp.q('authenticated', v_e, $q$select timezone from public.update_couple_timezone('UTC')$q$), '^ERR:P0001:no_active_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('la pareja de A y D conserva su zona tras los intentos ajenos',
    (select timezone from public.couples where id = v_couple1), '^America/Argentina/Buenos_Aires$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[6] leave_couple: cancelar una pareja pendiente\n';
  perform pg_temp.q('authenticated', v_e, $q$select public.create_couple('national', 'UTC')::text$q$);
  v_report := v_report || pg_temp.expect('E, con pareja pendiente, no puede cambiar zona horaria',
    pg_temp.q('authenticated', v_e, $q$select timezone from public.update_couple_timezone('UTC')$q$), '^ERR:P0001:no_active_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('E cancela su pareja pendiente',
    pg_temp.q('authenticated', v_e, 'select public.leave_couple()'), '^cancelled$') || E'\n';
  v_report := v_report || pg_temp.expect('se borraron la pareja y su integrante (no hay historial que conservar)',
    (select (select count(*) from public.couples where created_by = v_e)::text || '|' || (select count(*) from public.couple_members where user_id = v_e)), '^0\|0$') || E'\n';
  v_report := v_report || pg_temp.expect('cancelar de nuevo: no hay pareja',
    pg_temp.q('authenticated', v_e, 'select public.leave_couple()'), '^ERR:P0001:no_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('C (sin pareja) no puede archivar nada ni afecta a otros',
    pg_temp.q('authenticated', v_c, 'select public.leave_couple()'), '^ERR:P0001:no_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('la pareja de A y D sigue activa tras todo lo ajeno',
    (select (ended_at is null)::text from public.couples where id = v_couple1), '^true$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[7] leave_couple: archivar una pareja activa y empezar de nuevo\n';
  v_report := v_report || pg_temp.expect('A archiva',
    pg_temp.q('authenticated', v_a, 'select public.leave_couple()'), '^archived$') || E'\n';
  v_report := v_report || pg_temp.expect('quedó archivada: ended_by = A y ambos integrantes con left_at = ended_at',
    (select (c.ended_by = v_a)::text || '|' || (select count(*) from public.couple_members m where m.couple_id = c.id and m.left_at = c.ended_at)
       from public.couples c where c.id = v_couple1), '^true\|2$') || E'\n';
  v_report := v_report || pg_temp.expect('D no puede archivar una pareja ya archivada',
    pg_temp.q('authenticated', v_d, 'select public.leave_couple()'), '^ERR:P0001:no_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('la pareja archivada no admite cambiar la zona horaria',
    pg_temp.q('authenticated', v_d, $q$select timezone from public.update_couple_timezone('UTC')$q$), '^ERR:P0001:no_active_couple$') || E'\n';
  v_report := v_report || pg_temp.expect('D conserva la lectura de la pareja archivada',
    pg_temp.q('authenticated', v_d, 'select count(*)::text from public.couples'), '^1$') || E'\n';
  v_report := v_report || pg_temp.expect('A, libre, crea una pareja nueva',
    pg_temp.q('authenticated', v_a, $q$select kind from public.create_couple('national', 'America/Argentina/Buenos_Aires')$q$), '^national$') || E'\n';
  select invite_code into v_code1 from public.couples where created_by = v_a and activated_at is null;
  v_report := v_report || pg_temp.expect('B se une a la pareja nueva de A',
    pg_temp.q('authenticated', v_b, format($q$select public.join_couple(%L)::text$q$, v_code1)), '"ok": true') || E'\n';
  v_report := v_report || pg_temp.expect('D, libre, también puede crear la suya',
    pg_temp.q('authenticated', v_d, $q$select kind from public.create_couple('international', 'Europe/Warsaw')$q$), '^international$') || E'\n';
  v_report := v_report || pg_temp.expect('A conserva ambas parejas en su historial, una sola vigente',
    (select count(*)::text || '|' || count(*) filter (where left_at is null) from public.couple_members where user_id = v_a), '^2\|1$') || E'\n';
  v_report := v_report || pg_temp.expect('B (pareja nueva) no ve a D ni la pareja pendiente de D',
    pg_temp.q('authenticated', v_b, $q$select (select count(*) from public.couples)::text || '|' || (select count(*) from public.profiles)$q$), '^1\|2$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[8] Generador de códigos\n';
  select string_agg(private.generate_invite_code(), ',') into v_x from generate_series(1, 30000);
  v_report := v_report || pg_temp.expect('30000 códigos generados: todos válidos',
    (select count(*)::text from unnest(string_to_array(v_x, ',')) c where c ~ '^[ABCDEFGHJKMNPQRSTUVWXYZ2-9]{8}$'), '^30000$') || E'\n';
  v_report := v_report || pg_temp.expect('aparecen los 31 caracteres del alfabeto (ninguno queda fuera)',
    (select count(distinct ch)::text from unnest(string_to_array(v_x, ',')) c cross join regexp_split_to_table(c, '') ch), '^31$') || E'\n';
  v_report := v_report || pg_temp.expect('los caracteres ambiguos nunca aparecen',
    (select count(*)::text from unnest(string_to_array(v_x, ',')) c where c ~ '[01OIL]'), '^0$') || E'\n';
  -- Sin sesgo, cada carácter aparece ≈ 7742 veces (σ ≈ 88). Un módulo sin descartar bytes ≥ 248 daría
  -- ≈ +12,5 % a 8 de los caracteres, muy por encima de este margen del 6 %.
  v_report := v_report || pg_temp.expect('distribución uniforme: ningún carácter se aparta más del 6 % del promedio',
    (select (max(n) < 1.06 * (240000.0 / 31) and min(n) > 0.94 * (240000.0 / 31))::text
       from (select ch, count(*) n from unnest(string_to_array(v_x, ',')) c cross join regexp_split_to_table(c, '') ch group by ch) d), '^true$') || E'\n';

  -- ==========================================================================================
  v_report := v_report || E'\n[9] Inventario de funciones\n';
  v_report := v_report || pg_temp.expect('funciones de public = exactamente las cinco esperadas',
    (select string_agg(proname, ',' order by proname) from pg_proc where pronamespace = 'public'::regnamespace and proname not in ('get_today_challenge', 'complete_today_challenge', 'get_progress', 'start_game_session', 'submit_answer', 'abandon_game_session', 'mark_ready', 'get_server_time', 'get_culture_results', 'delete_my_account', 'get_escape_state', 'submit_escape_attempt', 'request_escape_hint', 'reveal_escape_solution', 'send_escape_note', 'get_stats', 'get_achievements')),
    '^create_couple,join_couple,leave_couple,regenerate_invite,update_couple_timezone$') || E'\n';
  v_report := v_report || pg_temp.expect('todas SECURITY DEFINER',
    (select count(*)::text from pg_proc where pronamespace = 'public'::regnamespace and proname not in ('get_today_challenge', 'complete_today_challenge', 'get_progress', 'start_game_session', 'submit_answer', 'abandon_game_session', 'mark_ready', 'get_server_time', 'get_culture_results', 'delete_my_account', 'get_escape_state', 'submit_escape_attempt', 'request_escape_hint', 'reveal_escape_solution', 'send_escape_note', 'get_stats', 'get_achievements') and not prosecdef), '^0$') || E'\n';
  v_report := v_report || pg_temp.expect('ejecutables por authenticated y por nadie más (ni anon, ni PUBLIC)',
    (select string_agg(proname || ':' || has_function_privilege('authenticated', oid, 'EXECUTE') || ':' || has_function_privilege('anon', oid, 'EXECUTE')
                       || ':' || (select coalesce(bool_or(a.grantee = 0), false) from aclexplode(proacl) a), ',' order by proname)
       from pg_proc where pronamespace = 'public'::regnamespace and proname not in ('get_today_challenge', 'complete_today_challenge', 'get_progress', 'start_game_session', 'submit_answer', 'abandon_game_session', 'mark_ready', 'get_server_time', 'get_culture_results', 'delete_my_account', 'get_escape_state', 'submit_escape_attempt', 'request_escape_hint', 'reveal_escape_solution', 'send_escape_note', 'get_stats', 'get_achievements')),
    '^create_couple:true:false:false,join_couple:true:false:false,leave_couple:true:false:false,regenerate_invite:true:false:false,update_couple_timezone:true:false:false$') || E'\n';
  v_report := v_report || pg_temp.expect('ninguna recibe un identificador de usuario: los parámetros son solo los datos de la operación',
    (select string_agg(proname || '(' || coalesce(array_to_string(proargnames, ','), '') || ')', ' ' order by proname)
       from pg_proc where pronamespace = 'public'::regnamespace and proname not in ('get_today_challenge', 'complete_today_challenge', 'get_progress', 'start_game_session', 'submit_answer', 'abandon_game_session', 'mark_ready', 'get_server_time', 'get_culture_results', 'delete_my_account', 'get_escape_state', 'submit_escape_attempt', 'request_escape_hint', 'reveal_escape_solution', 'send_escape_note', 'get_stats', 'get_achievements')),
    '^create_couple\(p_kind,p_timezone\) join_couple\(p_code\) leave_couple\(\) regenerate_invite\(\) update_couple_timezone\(p_timezone\)$') || E'\n';
  v_report := v_report || pg_temp.expect('todas fijan search_path vacío',
    (select count(*)::text from pg_proc where pronamespace = 'public'::regnamespace and proname not in ('get_today_challenge', 'complete_today_challenge', 'get_progress', 'start_game_session', 'submit_answer', 'abandon_game_session', 'mark_ready', 'get_server_time', 'get_culture_results', 'delete_my_account', 'get_escape_state', 'submit_escape_attempt', 'request_escape_hint', 'reveal_escape_solution', 'send_escape_note', 'get_stats', 'get_achievements') and not coalesce(proconfig @> array['search_path=""'], false)), '^0$') || E'\n';

  raise exception E'RESULTADO OK: todas las pruebas pasaron (los datos de prueba se revirtieron; este error es intencional).\n%', v_report;
end
$test$;
