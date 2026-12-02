-- 0004: operaciones de parejas (únicas vías de escritura): create_couple, join_couple,
-- regenerate_invite, update_couple_timezone y leave_couple.
-- Requiere 0003. Ejecutar completa, una sola vez, en el SQL Editor (rol postgres).
--
-- Reglas comunes (todas las funciones públicas):
--   · SECURITY DEFINER con search_path vacío y nombres calificados.
--   · La identidad sale SOLO de auth.uid(): ninguna recibe un identificador de usuario.
--   · EXECUTE solo para authenticated (se retira a PUBLIC y anon).
--   · Orden de bloqueos fijo: primero la fila del perfil propio, después la fila de la pareja. Al
--     bloquear el perfil, las operaciones de una misma persona se serializan entre sí (dos pestañas o
--     un script no pueden saltarse el límite de intentos ni crear dos parejas a la vez).
--   · Errores esperados de negocio: excepción con un código estable en el mensaje (el cliente lo traduce).
--     Excepción: join_couple DEVUELVE el motivo en lugar de lanzarlo, porque una excepción revertiría el
--     registro del intento fallido y el límite contra fuerza bruta no funcionaría.

-- ---------------------------------------------------------------------------------------------
-- Funciones internas
-- ---------------------------------------------------------------------------------------------

-- Código de invitación: 8 caracteres de un alfabeto de 31 sin ambiguos (≈ 39,6 bits). Usa bytes del
-- generador criptográfico de PostgreSQL (gen_random_uuid) y descarta los bytes ≥ 248 para que cada
-- carácter sea equiprobable (sin sesgo de módulo). Los bytes 6 y 8 de un UUID v4 tienen bits fijos y no se usan.
create function private.generate_invite_code()
returns text
language plpgsql
volatile
set search_path = ''
as $$
declare
  c_alphabet constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  v_code  text := '';
  v_bytes bytea;
  v_byte  int;
begin
  while pg_catalog.length(v_code) < 8 loop
    v_bytes := pg_catalog.decode(pg_catalog.replace(pg_catalog.gen_random_uuid()::text, '-', ''), 'hex');
    for i in 0..15 loop
      continue when i in (6, 8);
      v_byte := pg_catalog.get_byte(v_bytes, i);
      if v_byte < 248 then
        v_code := v_code || pg_catalog.substr(c_alphabet, (v_byte % 31) + 1, 1);
        exit when pg_catalog.length(v_code) = 8;
      end if;
    end loop;
  end loop;
  return v_code;
end;
$$;

-- Identifica a la persona que llama y bloquea su fila de perfil hasta el fin de la transacción.
create function private.lock_own_profile()
returns public.profiles
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.profiles;
begin
  if (select auth.uid()) is null then
    raise exception 'not_authenticated' using errcode = '28000';
  end if;
  select * into v_profile from public.profiles where id = (select auth.uid()) for update;
  if not found or v_profile.deleted_at is not null then
    raise exception 'not_authenticated' using errcode = '28000';
  end if;
  return v_profile;
end;
$$;

-- Perfil completo: nombre, país e idioma nativo (la misma regla que el cliente).
create function private.profile_is_complete(p_profile public.profiles)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_profile.display_name is not null and p_profile.country_code is not null and p_profile.native_language is not null;
$$;

revoke all on function private.generate_invite_code()                    from public, anon, authenticated;
revoke all on function private.lock_own_profile()                        from public, anon, authenticated;
revoke all on function private.profile_is_complete(public.profiles)      from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------
-- create_couple: crea una pareja pendiente con la persona como integrante 1.
-- Errores: not_authenticated, profile_incomplete, invalid_kind, invalid_timezone, already_in_couple.
-- ---------------------------------------------------------------------------------------------
create function public.create_couple(p_kind text, p_timezone text)
returns public.couples
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile  public.profiles := private.lock_own_profile();
  v_couple   public.couples;
  v_attempts int := 0;
begin
  if not private.profile_is_complete(v_profile) then
    raise exception 'profile_incomplete';
  end if;
  if p_kind is null or p_kind not in ('national', 'international') then
    raise exception 'invalid_kind' using errcode = '22023';
  end if;
  if p_timezone is null or not private.is_valid_timezone(p_timezone) then
    raise exception 'invalid_timezone' using errcode = '22023';
  end if;
  if exists (select 1 from public.couple_members where user_id = v_profile.id and left_at is null) then
    raise exception 'already_in_couple';
  end if;

  loop
    begin
      insert into public.couples (kind, timezone, created_by, invite_code, invite_expires_at)
        values (p_kind, p_timezone, v_profile.id, private.generate_invite_code(), pg_catalog.clock_timestamp() + interval '7 days')
        returning * into v_couple;
      exit;
    exception when unique_violation then  -- código repetido (improbable): se genera otro
      v_attempts := v_attempts + 1;
      if v_attempts >= 5 then raise; end if;
    end;
  end loop;

  insert into public.couple_members (couple_id, user_id, slot) values (v_couple.id, v_profile.id, 1);
  return v_couple;
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- join_couple: la persona se une con un código. Devuelve {ok: true, couple_id} o {ok: false, reason}.
-- Motivos: profile_incomplete, already_in_couple (incluye intentar usar el propio código), rate_limited, invalid_code.
-- invalid_code es el ÚNICO motivo para todo código que no sirva (inexistente, mal escrito, vencido,
-- ya usado o de una pareja cancelada): así no se revela qué códigos existen. Solo invalid_code cuenta
-- como intento fallido. Límite: 5 fallidos cada 15 minutos por persona (también bloquea el código correcto).
-- ---------------------------------------------------------------------------------------------
create function public.join_couple(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_max_failed constant int := 5;
  v_profile public.profiles := private.lock_own_profile();
  v_code    text;
  v_couple  public.couples;
  v_failed  int;
begin
  if not private.profile_is_complete(v_profile) then
    return pg_catalog.jsonb_build_object('ok', false, 'reason', 'profile_incomplete');
  end if;
  if exists (select 1 from public.couple_members where user_id = v_profile.id and left_at is null) then
    return pg_catalog.jsonb_build_object('ok', false, 'reason', 'already_in_couple');
  end if;

  delete from public.join_attempts where user_id = v_profile.id and attempted_at < pg_catalog.now() - interval '1 day';
  select count(*) into v_failed from public.join_attempts
   where user_id = v_profile.id and attempted_at > pg_catalog.clock_timestamp() - interval '15 minutes';
  if v_failed >= c_max_failed then
    return pg_catalog.jsonb_build_object('ok', false, 'reason', 'rate_limited');
  end if;

  v_code := pg_catalog.upper(pg_catalog.regexp_replace(coalesce(p_code, ''), '[\s-]', '', 'g'));
  if v_code ~ '^[ABCDEFGHJKMNPQRSTUVWXYZ2-9]{8}$' then
    -- FOR UPDATE: si dos personas usan el mismo código a la vez, la segunda espera, vuelve a evaluar la
    -- condición y ya no encuentra la pareja pendiente.
    select * into v_couple from public.couples
     where invite_code = v_code and activated_at is null and ended_at is null
       and invite_expires_at > pg_catalog.clock_timestamp()
     for update;
  end if;

  if v_couple.id is null then
    insert into public.join_attempts (user_id) values (v_profile.id);
    return pg_catalog.jsonb_build_object('ok', false, 'reason', 'invalid_code');
  end if;

  -- Primero el integrante (solo se admite mientras la pareja está pendiente) y luego la activación.
  insert into public.couple_members (couple_id, user_id, slot) values (v_couple.id, v_profile.id, 2);
  update public.couples set activated_at = pg_catalog.now(), invite_code = null, invite_expires_at = null where id = v_couple.id;
  return pg_catalog.jsonb_build_object('ok', true, 'couple_id', v_couple.id);
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- regenerate_invite: nuevo código (y 7 días más) para la pareja pendiente creada por quien llama.
-- Errores: not_authenticated, no_pending_couple.
-- ---------------------------------------------------------------------------------------------
create function public.regenerate_invite()
returns public.couples
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.profiles := private.lock_own_profile();
  v_couple  public.couples;
begin
  select c.* into v_couple
    from public.couples c
    join public.couple_members m on m.couple_id = c.id
   where m.user_id = v_profile.id and m.left_at is null
     and c.created_by = v_profile.id and c.activated_at is null and c.ended_at is null
     for update of c;
  if not found then
    raise exception 'no_pending_couple';
  end if;

  update public.couples
     set invite_code = private.generate_invite_code(), invite_expires_at = pg_catalog.clock_timestamp() + interval '7 days'
   where id = v_couple.id
   returning * into v_couple;
  return v_couple;
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- update_couple_timezone: cualquiera de los dos integrantes de una pareja ACTIVA. No toca nada histórico
-- (los retos y partidas guardarán su propia fecha). Errores: not_authenticated, invalid_timezone, no_active_couple.
-- ---------------------------------------------------------------------------------------------
create function public.update_couple_timezone(p_timezone text)
returns public.couples
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.profiles := private.lock_own_profile();
  v_couple  public.couples;
begin
  if p_timezone is null or not private.is_valid_timezone(p_timezone) then
    raise exception 'invalid_timezone' using errcode = '22023';
  end if;

  select c.* into v_couple
    from public.couples c
    join public.couple_members m on m.couple_id = c.id
   where m.user_id = v_profile.id and m.left_at is null
     and c.activated_at is not null and c.ended_at is null
     for update of c;
  if not found then
    raise exception 'no_active_couple';
  end if;

  update public.couples set timezone = p_timezone where id = v_couple.id returning * into v_couple;
  return v_couple;
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- leave_couple: una pareja pendiente se CANCELA (se borra: no hay datos compartidos); una activa se
-- ARCHIVA (se conserva el historial) y deja libres a las dos personas. Devuelve 'cancelled' o 'archived'.
-- Errores: not_authenticated, no_couple.
-- ---------------------------------------------------------------------------------------------
create function public.leave_couple()
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile   public.profiles := private.lock_own_profile();
  v_couple_id uuid;
  v_couple    public.couples;
  v_now       timestamptz;
begin
  select couple_id into v_couple_id from public.couple_members where user_id = v_profile.id and left_at is null;
  if not found then
    raise exception 'no_couple';
  end if;

  -- Con la fila bloqueada se lee el estado vigente: pudo cambiar mientras se esperaba (alguien se unió
  -- o la otra persona archivó).
  select * into v_couple from public.couples where id = v_couple_id for update;
  if v_couple.ended_at is not null then
    raise exception 'no_couple';
  end if;

  if v_couple.activated_at is null then
    delete from public.couple_members where couple_id = v_couple.id;
    delete from public.couples where id = v_couple.id;
    return 'cancelled';
  end if;

  v_now := pg_catalog.clock_timestamp();
  update public.couple_members set left_at = v_now where couple_id = v_couple.id;
  update public.couples set ended_at = v_now, ended_by = v_profile.id where id = v_couple.id;
  return 'archived';
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- Permisos: Supabase concede EXECUTE a anon y authenticated por defecto sobre funciones nuevas de public.
-- ---------------------------------------------------------------------------------------------
revoke all on function public.create_couple(text, text)       from public, anon, authenticated;
revoke all on function public.join_couple(text)               from public, anon, authenticated;
revoke all on function public.regenerate_invite()             from public, anon, authenticated;
revoke all on function public.update_couple_timezone(text)    from public, anon, authenticated;
revoke all on function public.leave_couple()                  from public, anon, authenticated;

grant execute on function public.create_couple(text, text)    to authenticated;
grant execute on function public.join_couple(text)            to authenticated;
grant execute on function public.regenerate_invite()          to authenticated;
grant execute on function public.update_couple_timezone(text) to authenticated;
grant execute on function public.leave_couple()               to authenticated;
