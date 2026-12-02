-- 0001: catálogos (languages, countries) y perfiles (profiles).
-- Esta migración solo define estructura, validaciones y triggers. Los permisos y las políticas RLS
-- están en 0002; hasta aplicarla, no ejecutes la app contra este proyecto.
-- Ejecutar completa, una sola vez, en el SQL Editor de Supabase (rol postgres).

-- Esquema privado para funciones internas. No está expuesto por la Data API (PostgREST expone solo
-- public) y ningún rol cliente recibe USAGE sobre él.
create schema if not exists private;

-- ---------------------------------------------------------------------------------------------
-- Catálogos. Son datos: agregar un país o un idioma es un INSERT, sin tocar código.
-- ---------------------------------------------------------------------------------------------
create table public.languages (
  code            text    primary key check (code ~ '^[a-z]{2,3}$'),
  is_ui_supported boolean not null default false
);

create table public.countries (
  code             text primary key check (code ~ '^[A-Z]{2}$'),
  default_locale   text not null references public.languages (code),
  default_timezone text not null
);

comment on column public.countries.default_timezone is
  'Zona IANA sugerida al elegir país. Es solo una sugerencia: cada persona y cada pareja eligen la suya.';

-- ---------------------------------------------------------------------------------------------
-- Perfiles. Sin xp ni level: la XP tendrá una única fuente de verdad en otra etapa.
-- ---------------------------------------------------------------------------------------------
-- La FK usa ON DELETE CASCADE de forma PROVISORIA: hoy nada depende de los perfiles. El diseño de
-- eliminación y anonimización de cuentas se resolverá junto con parejas, partidas e historial, y
-- reemplazará esta regla.
create table public.profiles (
  id                uuid        primary key references auth.users (id) on delete cascade,
  display_name      text        not null
                      check (char_length(display_name) between 1 and 40 and display_name = btrim(display_name)),
  avatar_key        text        check (avatar_key ~ '^[a-z0-9_-]{1,32}$'),
  country_code      text        references public.countries (code),
  ui_language       text        not null default 'es' references public.languages (code),
  native_language   text        references public.languages (code),
  learning_language text        references public.languages (code),
  timezone          text        not null default 'UTC',
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);

-- ---------------------------------------------------------------------------------------------
-- Funciones internas (esquema private)
-- ---------------------------------------------------------------------------------------------

create function private.is_valid_timezone(p_timezone text)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (select 1 from pg_catalog.pg_timezone_names where name = p_timezone);
$$;

-- Un CHECK no puede consultar otras tablas ni pg_timezone_names, por eso estas validaciones son
-- triggers. Son SECURITY DEFINER para no exigir al rol que escribe privilegios sobre el esquema
-- private ni sobre languages; solo leen y no aceptan parámetros.
create function private.validate_country()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.is_valid_timezone(new.default_timezone) then
    raise exception 'Zona horaria inválida: %', new.default_timezone using errcode = '22023';
  end if;
  return new;
end;
$$;

create function private.validate_profile()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.is_valid_timezone(new.timezone) then
    raise exception 'Zona horaria inválida: %', new.timezone using errcode = '22023';
  end if;
  if not exists (select 1 from public.languages where code = new.ui_language and is_ui_supported) then
    raise exception 'Idioma de interfaz no soportado: %', new.ui_language using errcode = '22023';
  end if;
  return new;
end;
$$;

-- clock_timestamp() y no now(): now() es constante dentro de una transacción.
create function private.touch_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := pg_catalog.clock_timestamp();
  return new;
end;
$$;

-- Alta automática del perfil al crearse un usuario en Auth. Los metadatos del registro los controla
-- el cliente, así que se sanean: si no son válidos se usan valores seguros y el registro NO falla.
-- 'es' es el idioma por defecto de la aplicación.
create function private.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_name text := btrim(coalesce(new.raw_user_meta_data ->> 'display_name', ''));
  v_ui   text := coalesce(new.raw_user_meta_data ->> 'ui_language', '');
begin
  if char_length(v_name) not between 1 and 40 then
    v_name := 'user-' || left(replace(new.id::text, '-', ''), 8);
  end if;
  if not exists (select 1 from public.languages where code = v_ui and is_ui_supported) then
    v_ui := 'es';
  end if;
  insert into public.profiles (id, display_name, ui_language) values (new.id, v_name, v_ui);
  return new;
end;
$$;

-- Las funciones nacen con EXECUTE para PUBLIC: se retira. Los triggers no lo necesitan.
revoke all on function private.is_valid_timezone(text) from public, anon, authenticated;
revoke all on function private.validate_country()      from public, anon, authenticated;
revoke all on function private.validate_profile()      from public, anon, authenticated;
revoke all on function private.touch_updated_at()      from public, anon, authenticated;
revoke all on function private.handle_new_user()       from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------------------------
create trigger countries_validate
  before insert or update on public.countries
  for each row execute function private.validate_country();

create trigger profiles_validate
  before insert or update on public.profiles
  for each row execute function private.validate_profile();

create trigger profiles_touch_updated_at
  before update on public.profiles
  for each row execute function private.touch_updated_at();

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function private.handle_new_user();
