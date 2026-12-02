-- 0003: parejas (couples, couple_members, join_attempts), reglas de integridad, privilegios y RLS.
-- Requiere 0001 y 0002. Ejecutar completa, una sola vez, en el SQL Editor (rol postgres).
--
-- Esta migración NO crea funciones invocables por clientes: las operaciones (crear, unirse, archivar...)
-- llegan en 0004. Hasta entonces los clientes solo pueden LEER sus propias parejas; no pueden escribir nada.
--
-- Estado de una pareja (derivado, no almacenado):
--   pendiente : activated_at IS NULL            (un integrante, con código de invitación vigente)
--   activa    : activated_at NOT NULL y ended_at IS NULL (dos integrantes, sin código)
--   archivada : ended_at NOT NULL               (dos integrantes con left_at; solo lectura)
-- Cancelar una pareja pendiente la BORRA (no hay datos compartidos); una activada nunca se borra.

-- ---------------------------------------------------------------------------------------------
-- 1. Diseño de eliminación de cuentas ("lápida anonimizada"): preparación del esquema
-- ---------------------------------------------------------------------------------------------
-- profiles.id deja de referenciar auth.users. Esa FK con ON DELETE CASCADE (provisoria desde 0001)
-- borraría el perfil, y con él el historial del otro integrante de la pareja. El perfil de alta lo sigue
-- creando el trigger on_auth_user_created. delete_my_account() llegará en un incremento posterior:
-- anonimizará el perfil (deleted_at) y recién entonces borrará el usuario de Auth.
alter table public.profiles drop constraint profiles_id_fkey;
alter table public.profiles add column deleted_at timestamptz;

comment on column public.profiles.deleted_at is
  'Marca de cuenta eliminada: el perfil queda como lápida anonimizada para conservar el historial de la pareja.';

-- ---------------------------------------------------------------------------------------------
-- 2. Tablas
-- ---------------------------------------------------------------------------------------------
create table public.couples (
  id                uuid        primary key default gen_random_uuid(),
  kind              text        not null check (kind in ('national', 'international')),
  timezone          text        not null,
  created_by        uuid        not null references public.profiles (id),
  created_at        timestamptz not null default now(),
  activated_at      timestamptz,
  ended_at          timestamptz,
  ended_by          uuid        references public.profiles (id),
  invite_code       text        unique,
  invite_expires_at timestamptz,

  -- Alfabeto de 31 caracteres sin ambiguos (sin 0, O, 1, I, L): 8 caracteres ≈ 39,6 bits.
  constraint couples_invite_code_format check (invite_code ~ '^[ABCDEFGHJKMNPQRSTUVWXYZ2-9]{8}$'),
  -- Código e vencimiento existen juntos y solo mientras la pareja está pendiente.
  constraint couples_invite_only_while_pending check (
    (activated_at is null and invite_code is not null and invite_expires_at is not null)
    or (activated_at is not null and invite_code is null and invite_expires_at is null)
  ),
  -- Solo una pareja activada puede archivarse; quién y cuándo van juntos.
  constraint couples_end_requires_activation check (ended_at is null or activated_at is not null),
  constraint couples_end_after_activation check (ended_at is null or ended_at >= activated_at),
  constraint couples_ended_by_with_ended_at check ((ended_at is null) = (ended_by is null))
);

create table public.couple_members (
  couple_id uuid        not null references public.couples (id),
  user_id   uuid        not null references public.profiles (id),
  -- Máximo dos integrantes, de forma declarativa: solo existen los slots 1 y 2, y no se repiten.
  slot      smallint    not null check (slot in (1, 2)),
  joined_at timestamptz not null default now(),
  left_at   timestamptz,
  primary key (couple_id, user_id),
  constraint couple_members_slot_unique unique (couple_id, slot),
  constraint couple_members_left_after_joined check (left_at is null or left_at >= joined_at)
);

-- Una sola pareja vigente por persona (dos filas con left_at NULL para el mismo usuario no pueden existir).
create unique index couple_members_one_current_couple on public.couple_members (user_id) where left_at is null;

-- Registro de intentos fallidos de unión (límite contra fuerza bruta, usado por join_couple en 0004).
-- Sin ningún privilegio para clientes: solo lo usan funciones SECURITY DEFINER.
create table public.join_attempts (
  id           uuid        primary key default gen_random_uuid(),
  user_id      uuid        not null references public.profiles (id),
  attempted_at timestamptz not null default now()
);
create index join_attempts_user_recent on public.join_attempts (user_id, attempted_at desc);

-- ---------------------------------------------------------------------------------------------
-- 3. Reglas que un CHECK no puede expresar (triggers en el esquema private, sin acceso de clientes)
-- ---------------------------------------------------------------------------------------------
create function private.validate_couple()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.is_valid_timezone(new.timezone) then
    raise exception 'Zona horaria inválida: %', new.timezone using errcode = '22023';
  end if;
  return new;
end;
$$;

-- Una pareja archivada es de solo lectura; id, tipo, creador y fecha de creación nunca cambian; la
-- activación y el archivado no se deshacen.
create function private.guard_couple_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.ended_at is not null then
    raise exception 'Una pareja archivada es de solo lectura' using errcode = '55000';
  end if;
  if new.id is distinct from old.id or new.kind is distinct from old.kind
     or new.created_by is distinct from old.created_by or new.created_at is distinct from old.created_at then
    raise exception 'Columna inmutable de couples' using errcode = '55000';
  end if;
  if old.activated_at is not null and new.activated_at is distinct from old.activated_at then
    raise exception 'La activación de una pareja no se modifica' using errcode = '55000';
  end if;
  return new;
end;
$$;

-- El historial no se borra: solo una pareja que nunca se activó (pendiente) puede eliminarse.
create function private.guard_couple_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.activated_at is not null then
    raise exception 'Una pareja activada no se elimina; se archiva' using errcode = '55000';
  end if;
  return old;
end;
$$;

-- Los integrantes solo se agregan mientras la pareja está pendiente: tras la activación el conjunto
-- queda cerrado para siempre.
create function private.guard_member_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.couples where id = new.couple_id and activated_at is null and ended_at is null) then
    raise exception 'No se pueden agregar integrantes a esta pareja' using errcode = '55000';
  end if;
  return new;
end;
$$;

-- Identidad e ingreso inmutables; left_at se fija una sola vez.
create function private.guard_member_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.couple_id is distinct from old.couple_id or new.user_id is distinct from old.user_id
     or new.slot is distinct from old.slot or new.joined_at is distinct from old.joined_at then
    raise exception 'Columna inmutable de couple_members' using errcode = '55000';
  end if;
  if old.left_at is not null and new.left_at is distinct from old.left_at then
    raise exception 'left_at ya fue establecido' using errcode = '55000';
  end if;
  return new;
end;
$$;

-- Los integrantes de una pareja activada no se borran; los de una pendiente sí (al cancelarla).
create function private.guard_member_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from public.couples where id = old.couple_id and activated_at is not null) then
    raise exception 'Los integrantes de una pareja activada no se eliminan' using errcode = '55000';
  end if;
  return old;
end;
$$;

-- Consistencia entre una pareja y sus integrantes, comprobada AL CONFIRMAR la transacción (trigger de
-- restricción diferido), porque durante la operación las filas se escriben una por una:
--   pendiente: exactamente 1 integrante, vigente y creador de la pareja
--   activa   : exactamente 2 integrantes, ambos vigentes
--   archivada: exactamente 2 integrantes, ambos con left_at = ended_at
-- Es la red de seguridad final: aunque una función futura tenga un error, no puede confirmarse un
-- estado incoherente.
create function private.check_couple_consistency(p_couple_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_couple    public.couples;
  v_total     int;
  v_current   int;
  v_ended     int;
  v_creator   int;
begin
  select * into v_couple from public.couples where id = p_couple_id;
  if not found then
    return;  -- pareja pendiente cancelada (borrada junto con su integrante)
  end if;
  select count(*),
         count(*) filter (where left_at is null),
         count(*) filter (where left_at = v_couple.ended_at),
         count(*) filter (where user_id = v_couple.created_by)
    into v_total, v_current, v_ended, v_creator
    from public.couple_members where couple_id = p_couple_id;

  if v_couple.activated_at is null then
    if v_total <> 1 or v_current <> 1 or v_creator <> 1 then
      raise exception 'Pareja pendiente incoherente: debe tener solo a su creador como integrante vigente' using errcode = '23514';
    end if;
  elsif v_couple.ended_at is null then
    if v_total <> 2 or v_current <> 2 then
      raise exception 'Pareja activa incoherente: debe tener dos integrantes vigentes' using errcode = '23514';
    end if;
  else
    if v_total <> 2 or v_ended <> 2 then
      raise exception 'Pareja archivada incoherente: ambos integrantes deben tener left_at = ended_at' using errcode = '23514';
    end if;
  end if;
end;
$$;

create function private.check_couple_consistency_of_couple()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.check_couple_consistency(coalesce(new.id, old.id));
  return null;
end;
$$;

create function private.check_couple_consistency_of_member()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.check_couple_consistency(coalesce(new.couple_id, old.couple_id));
  return null;
end;
$$;

revoke all on function private.validate_couple()           from public, anon, authenticated;
revoke all on function private.guard_couple_update()       from public, anon, authenticated;
revoke all on function private.guard_couple_delete()       from public, anon, authenticated;
revoke all on function private.guard_member_insert()       from public, anon, authenticated;
revoke all on function private.guard_member_update()       from public, anon, authenticated;
revoke all on function private.guard_member_delete()       from public, anon, authenticated;
revoke all on function private.check_couple_consistency(uuid)       from public, anon, authenticated;
revoke all on function private.check_couple_consistency_of_couple() from public, anon, authenticated;
revoke all on function private.check_couple_consistency_of_member() from public, anon, authenticated;

create trigger couples_validate
  before insert or update on public.couples
  for each row execute function private.validate_couple();
create trigger couples_guard_update
  before update on public.couples
  for each row execute function private.guard_couple_update();
create trigger couples_guard_delete
  before delete on public.couples
  for each row execute function private.guard_couple_delete();
create trigger couple_members_guard_insert
  before insert on public.couple_members
  for each row execute function private.guard_member_insert();
create trigger couple_members_guard_update
  before update on public.couple_members
  for each row execute function private.guard_member_update();
create trigger couple_members_guard_delete
  before delete on public.couple_members
  for each row execute function private.guard_member_delete();

create constraint trigger couples_consistency
  after insert or update or delete on public.couples
  deferrable initially deferred
  for each row execute function private.check_couple_consistency_of_couple();
create constraint trigger couple_members_consistency
  after insert or update or delete on public.couple_members
  deferrable initially deferred
  for each row execute function private.check_couple_consistency_of_member();

-- ---------------------------------------------------------------------------------------------
-- 4. Funciones de apoyo para las políticas RLS
-- ---------------------------------------------------------------------------------------------
-- Las políticas se evalúan con los privilegios de quien consulta, así que sus funciones deben ser
-- ejecutables por authenticated y su esquema, accesible. Por eso NO van en private (que sigue cerrado):
-- viven en un esquema propio que la Data API no expone (solo expone public). Son SECURITY DEFINER para
-- leer couple_members sin pasar por RLS, lo que evita la recursión infinita entre políticas.
-- Reciben solo el dato a comprobar; "quién soy" sale siempre de auth.uid().
create schema policy_helpers;
revoke all on schema policy_helpers from public;
grant usage on schema policy_helpers to authenticated;

-- ¿Soy (o fui) integrante de esa pareja?
create function policy_helpers.is_couple_member(p_couple_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.couple_members
     where couple_id = p_couple_id and user_id = (select auth.uid())
  );
$$;

-- ¿Ese perfil es el de mi pareja actual? Solo cuenta mientras la pareja no esté archivada: tras
-- archivar, nadie ve el perfil del otro.
create function policy_helpers.is_current_partner(p_profile_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.couple_members me
      join public.couple_members partner on partner.couple_id = me.couple_id and partner.user_id <> me.user_id
      join public.couples c on c.id = me.couple_id
     where me.user_id = (select auth.uid())
       and partner.user_id = p_profile_id
       and c.ended_at is null
  );
$$;

revoke all on function policy_helpers.is_couple_member(uuid)    from public, anon, authenticated;
revoke all on function policy_helpers.is_current_partner(uuid)  from public, anon, authenticated;
grant execute on function policy_helpers.is_couple_member(uuid)   to authenticated;
grant execute on function policy_helpers.is_current_partner(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------
-- 5. Privilegios y RLS (dos capas, como en 0002)
-- ---------------------------------------------------------------------------------------------
alter table public.couples       enable row level security;
alter table public.couple_members enable row level security;
alter table public.join_attempts  enable row level security;

revoke all on table public.couples, public.couple_members, public.join_attempts from anon, authenticated;

-- authenticated solo LEE. Toda escritura pasa por las funciones de 0004. anon no accede a nada.
-- join_attempts: sin ningún privilegio ni política (solo funciones internas).
grant select on public.couples, public.couple_members to authenticated;

create policy couples_select_member on public.couples
  for select to authenticated
  using (policy_helpers.is_couple_member(id));

-- Ves las filas de integrantes de toda pareja de la que eres o fuiste parte (el historial incluido).
create policy couple_members_select_member on public.couple_members
  for select to authenticated
  using (policy_helpers.is_couple_member(couple_id));

-- Además del propio, el perfil de tu pareja actual (nunca el de una pareja archivada).
create policy profiles_select_partner on public.profiles
  for select to authenticated
  using (policy_helpers.is_current_partner(id));
