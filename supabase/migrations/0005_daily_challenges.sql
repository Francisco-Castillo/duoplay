-- 0005: retos diarios (challenges, couple_challenges, challenge_completions) y sus funciones.
-- Requiere 0001 a 0004. Ejecutar completa, una sola vez, en el SQL Editor (rol postgres).
--
-- Reglas de negocio:
--   · Un reto por día y por pareja. El "día" es el de la zona horaria de la pareja.
--   · Se asigna al abrirse el día por primera vez (get_today_challenge), de forma idempotente y sin cron.
--     Elección determinista por pareja y fecha, evitando los últimos 7 retos de esa pareja.
--   · Cada integrante completa por su cuenta (confirmación manual) y recibe xp_reward. Cuando completan
--     los dos, la pareja suma además un bono compartido (la mitad de xp_reward).
--   · Un reto asignado dura hasta la medianoche local calculada al asignarlo (expires_at). Cambiar la zona
--     horaria no lo altera ni lo duplica: el reto vigente se mantiene hasta que vence.
--   · No hay rachas ni castigos: un reto vencido simplemente deja de estar disponible.
--   · XP = suma de lo registrado (única fuente de verdad, sin columna en profiles):
--       individual = suma de xp_awarded de la persona; pareja = xp_awarded de ambos + bonos.
--   · Estado derivado (no almacenado): pendiente (0 completaciones), completado por uno, completado por ambos.
--   · Las parejas archivadas conservan sus retos y XP como historial de solo lectura.

-- ---------------------------------------------------------------------------------------------
-- Tablas
-- ---------------------------------------------------------------------------------------------
create table public.challenges (
  id         text        primary key check (id ~ '^[a-z]+-[0-9]{2,3}$'),
  category   text        not null check (category in ('connection', 'culture', 'language')),
  xp_reward  int         not null check (xp_reward between 1 and 100),
  is_active  boolean     not null default true,
  title_es   text        not null check (char_length(title_es) between 1 and 80),
  title_pl   text        not null check (char_length(title_pl) between 1 and 80),
  body_es    text        not null check (char_length(body_es) between 1 and 500),
  body_pl    text        not null check (char_length(body_pl) between 1 and 500),
  created_at timestamptz not null default now()
);

create table public.couple_challenges (
  id           uuid        primary key default gen_random_uuid(),
  couple_id    uuid        not null references public.couples (id),
  challenge_id text        not null references public.challenges (id),
  local_date   date        not null,
  created_at   timestamptz not null default now(),
  expires_at   timestamptz not null,
  bonus_xp     int         check (bonus_xp is null or bonus_xp >= 0),
  constraint couple_challenges_expires_after_created check (expires_at > created_at),
  constraint couple_challenges_id_couple_unique unique (id, couple_id)
);
-- local_date NO es única: si la pareja cambia de zona horaria, un mismo día local puede repetirse.
-- La unicidad "un reto vigente a la vez" la garantiza el bloqueo de la fila de la pareja en las funciones.
create index couple_challenges_recent on public.couple_challenges (couple_id, created_at desc);

create table public.challenge_completions (
  couple_challenge_id uuid        not null,
  couple_id           uuid        not null,
  user_id             uuid        not null,
  completed_at        timestamptz not null default now(),
  xp_awarded          int         not null check (xp_awarded >= 0),
  primary key (couple_challenge_id, user_id),
  -- Solo integrantes de esa pareja, y solo sobre un reto de esa misma pareja.
  constraint completions_couple_challenge_fk foreign key (couple_challenge_id, couple_id)
    references public.couple_challenges (id, couple_id),
  constraint completions_member_fk foreign key (couple_id, user_id)
    references public.couple_members (couple_id, user_id)
);
create index challenge_completions_user on public.challenge_completions (user_id);

-- ---------------------------------------------------------------------------------------------
-- Reglas que un CHECK no puede expresar
-- ---------------------------------------------------------------------------------------------
-- Solo una pareja activa recibe retos.
create function private.guard_couple_challenge_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.couples where id = new.couple_id and activated_at is not null and ended_at is null) then
    raise exception 'Solo una pareja activa recibe retos' using errcode = '55000';
  end if;
  return new;
end;
$$;

-- El historial no se reescribe: de un reto solo puede fijarse bonus_xp, una vez.
create function private.guard_couple_challenge_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.id is distinct from old.id or new.couple_id is distinct from old.couple_id
     or new.challenge_id is distinct from old.challenge_id or new.local_date is distinct from old.local_date
     or new.created_at is distinct from old.created_at or new.expires_at is distinct from old.expires_at then
    raise exception 'Columna inmutable de couple_challenges' using errcode = '55000';
  end if;
  if old.bonus_xp is not null and new.bonus_xp is distinct from old.bonus_xp then
    raise exception 'El bono ya fue otorgado' using errcode = '55000';
  end if;
  return new;
end;
$$;

create function private.guard_challenge_history_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'El historial de retos no se elimina' using errcode = '55000';
end;
$$;

-- Una completación solo se registra sobre un reto vigente de una pareja activa, y nunca se modifica.
create function private.guard_completion_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.couple_challenges cc
      join public.couples c on c.id = cc.couple_id
     where cc.id = new.couple_challenge_id and c.ended_at is null and cc.expires_at > pg_catalog.clock_timestamp()
  ) then
    raise exception 'El reto no está vigente' using errcode = '55000';
  end if;
  return new;
end;
$$;

create function private.guard_completion_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'Una completación no se modifica' using errcode = '55000';
end;
$$;

revoke all on function private.guard_couple_challenge_insert()  from public, anon, authenticated;
revoke all on function private.guard_couple_challenge_update()  from public, anon, authenticated;
revoke all on function private.guard_challenge_history_delete() from public, anon, authenticated;
revoke all on function private.guard_completion_insert()        from public, anon, authenticated;
revoke all on function private.guard_completion_update()        from public, anon, authenticated;

create trigger couple_challenges_guard_insert before insert on public.couple_challenges
  for each row execute function private.guard_couple_challenge_insert();
create trigger couple_challenges_guard_update before update on public.couple_challenges
  for each row execute function private.guard_couple_challenge_update();
create trigger couple_challenges_guard_delete before delete on public.couple_challenges
  for each row execute function private.guard_challenge_history_delete();
create trigger challenge_completions_guard_insert before insert on public.challenge_completions
  for each row execute function private.guard_completion_insert();
create trigger challenge_completions_guard_update before update on public.challenge_completions
  for each row execute function private.guard_completion_update();
create trigger challenge_completions_guard_delete before delete on public.challenge_completions
  for each row execute function private.guard_challenge_history_delete();

-- ---------------------------------------------------------------------------------------------
-- Privilegios y RLS: los clientes solo LEEN; toda escritura pasa por las funciones de abajo.
-- ---------------------------------------------------------------------------------------------
alter table public.challenges            enable row level security;
alter table public.couple_challenges     enable row level security;
alter table public.challenge_completions enable row level security;

revoke all on table public.challenges, public.couple_challenges, public.challenge_completions from anon, authenticated;
grant select on public.challenges, public.couple_challenges, public.challenge_completions to authenticated;

-- El catálogo no tiene secretos (los retos no tienen respuesta verificable): lo lee quien tenga sesión.
create policy challenges_select_authenticated on public.challenges
  for select to authenticated using (true);
-- Retos y completaciones de toda pareja de la que eres o fuiste integrante (historial incluido).
create policy couple_challenges_select_member on public.couple_challenges
  for select to authenticated using (policy_helpers.is_couple_member(couple_id));
create policy challenge_completions_select_member on public.challenge_completions
  for select to authenticated using (policy_helpers.is_couple_member(couple_id));

-- ---------------------------------------------------------------------------------------------
-- Funciones internas
-- ---------------------------------------------------------------------------------------------
-- Pareja activa de la persona (el perfil ya autenticado y bloqueado por lock_own_profile), con su fila
-- bloqueada hasta el fin de la transacción.
create function private.lock_active_couple(p_profile public.profiles)
returns public.couples
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_couple public.couples;
begin
  select c.* into v_couple
    from public.couples c
    join public.couple_members m on m.couple_id = c.id
   where m.user_id = p_profile.id and m.left_at is null
     and c.activated_at is not null and c.ended_at is null
     for update of c;
  if not found then
    raise exception 'no_active_couple';
  end if;
  return v_couple;
end;
$$;

-- Reto vigente (no vencido) de una pareja, o NULL.
create function private.current_couple_challenge(p_couple_id uuid)
returns public.couple_challenges
language sql
stable
security definer
set search_path = ''
as $$
  select cc.* from public.couple_challenges cc
   where cc.couple_id = p_couple_id and cc.expires_at > pg_catalog.clock_timestamp()
   order by cc.created_at desc limit 1;
$$;

-- Representación que ve el cliente: el reto de la pareja, su catálogo y las completaciones.
create function private.couple_challenge_json(p_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select pg_catalog.jsonb_build_object(
    'id', cc.id,
    'local_date', cc.local_date,
    'expires_at', cc.expires_at,
    'bonus_xp', cc.bonus_xp,
    'challenge', pg_catalog.jsonb_build_object(
      'id', ch.id, 'category', ch.category, 'xp_reward', ch.xp_reward,
      'title_es', ch.title_es, 'title_pl', ch.title_pl, 'body_es', ch.body_es, 'body_pl', ch.body_pl),
    'completions', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
               'user_id', k.user_id, 'completed_at', k.completed_at, 'xp_awarded', k.xp_awarded) order by k.completed_at)
        from public.challenge_completions k where k.couple_challenge_id = cc.id), '[]'::jsonb))
  from public.couple_challenges cc join public.challenges ch on ch.id = cc.challenge_id
  where cc.id = p_id;
$$;

revoke all on function private.lock_active_couple(public.profiles) from public, anon, authenticated;
revoke all on function private.current_couple_challenge(uuid)     from public, anon, authenticated;
revoke all on function private.couple_challenge_json(uuid)        from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------
-- get_today_challenge: devuelve el reto vigente de la pareja activa; si no hay, asigna el del día.
-- Errores: not_authenticated, no_active_couple, no_challenges_available.
-- ---------------------------------------------------------------------------------------------
create function public.get_today_challenge()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile    public.profiles := private.lock_own_profile();
  v_couple     public.couples  := private.lock_active_couple(v_profile);
  v_current    public.couple_challenges := private.current_couple_challenge(v_couple.id);
  v_now        timestamptz := pg_catalog.clock_timestamp();
  v_local_date date;
  v_pick       text;
begin
  if v_current.id is not null then
    return private.couple_challenge_json(v_current.id);
  end if;

  v_local_date := (v_now at time zone v_couple.timezone)::date;

  -- Determinista por pareja y fecha; los últimos 7 retos de la pareja van al final (se repiten solo si
  -- el catálogo activo es más corto).
  select ch.id into v_pick
    from public.challenges ch
   where ch.is_active
   order by (ch.id in (select r.challenge_id from public.couple_challenges r
                        where r.couple_id = v_couple.id order by r.created_at desc limit 7)),
            pg_catalog.md5(v_couple.id::text || v_local_date::text || ch.id)
   limit 1;
  if v_pick is null then
    raise exception 'no_challenges_available';
  end if;

  insert into public.couple_challenges (couple_id, challenge_id, local_date, created_at, expires_at)
    values (v_couple.id, v_pick, v_local_date, v_now, ((v_local_date + 1)::timestamp at time zone v_couple.timezone))
    returning * into v_current;
  return private.couple_challenge_json(v_current.id);
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- complete_today_challenge: registra la completación de quien llama (idempotente) y, cuando completan
-- los dos, el bono compartido. Errores: not_authenticated, no_active_couple, no_active_challenge.
-- ---------------------------------------------------------------------------------------------
create function public.complete_today_challenge()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.profiles := private.lock_own_profile();
  v_couple  public.couples  := private.lock_active_couple(v_profile);
  v_current public.couple_challenges := private.current_couple_challenge(v_couple.id);
  v_reward  int;
begin
  if v_current.id is null then
    raise exception 'no_active_challenge';
  end if;
  select xp_reward into v_reward from public.challenges where id = v_current.challenge_id;

  insert into public.challenge_completions (couple_challenge_id, couple_id, user_id, xp_awarded)
    values (v_current.id, v_couple.id, v_profile.id, v_reward)
    on conflict (couple_challenge_id, user_id) do nothing;

  if v_current.bonus_xp is null
     and (select count(*) from public.challenge_completions where couple_challenge_id = v_current.id) = 2 then
    update public.couple_challenges set bonus_xp = v_reward / 2 where id = v_current.id;
  end if;
  return private.couple_challenge_json(v_current.id);
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- get_progress: XP individual (todas las parejas, incluidas las archivadas) y de la pareja activa
-- (xp de ambos + bonos; NULL si no hay pareja activa). Error: not_authenticated.
-- ---------------------------------------------------------------------------------------------
create function public.get_progress()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid       uuid := (select auth.uid());
  v_couple_id uuid;
begin
  if v_uid is null or not exists (select 1 from public.profiles where id = v_uid and deleted_at is null) then
    raise exception 'not_authenticated' using errcode = '28000';
  end if;
  select c.id into v_couple_id
    from public.couples c join public.couple_members m on m.couple_id = c.id
   where m.user_id = v_uid and m.left_at is null and c.activated_at is not null and c.ended_at is null;

  return pg_catalog.jsonb_build_object(
    'my_xp', (select coalesce(sum(xp_awarded), 0) from public.challenge_completions where user_id = v_uid),
    'couple_xp', case when v_couple_id is null then null else
      (select coalesce(sum(xp_awarded), 0) from public.challenge_completions where couple_id = v_couple_id)
      + (select coalesce(sum(bonus_xp), 0) from public.couple_challenges where couple_id = v_couple_id) end);
end;
$$;

revoke all on function public.get_today_challenge()      from public, anon, authenticated;
revoke all on function public.complete_today_challenge() from public, anon, authenticated;
revoke all on function public.get_progress()             from public, anon, authenticated;
grant execute on function public.get_today_challenge()      to authenticated;
grant execute on function public.complete_today_challenge() to authenticated;
grant execute on function public.get_progress()             to authenticated;
