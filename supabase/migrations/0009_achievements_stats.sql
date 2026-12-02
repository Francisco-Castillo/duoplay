-- 0009: logros (individuales y de pareja) y estadísticas.
-- Requiere 0001 a 0008. Ejecutar completa, una sola vez, en el SQL Editor (rol postgres).
--
-- Diseño:
--   · achievements (catálogo) son DATOS: agregar un logro es un INSERT, siempre que use una métrica existente.
--   · achievement_unlocks: quién lo desbloqueó (una persona o la pareja) y cuándo. Inmutable: nada se quita ni se
--     borra jamás. Los logros NO dan XP (el XP sigue teniendo una sola fuente: get_progress).
--   · Las métricas se calculan en el servidor desde los datos reales (retos, partidas, respuestas).
--   · El desbloqueo es perezoso: get_achievements() calcula, desbloquea lo que corresponda (sin duplicados aunque se
--     llame a la vez) y devuelve el estado. No se engancha en las funciones de retos ni de juegos.
--   · Las estadísticas de "Cultura" cuentan SOLO partidas completadas: si no, el número de aciertos revelaría la
--     respuesta correcta de preguntas todavía sin revelar.
--   · Sin rachas, sin vencimientos, sin ranking entre las dos personas.
--   · Visibilidad: los logros individuales los ven la propia persona y su pareja vigente; los de pareja, quienes la
--     integran (también tras archivarla: es historial).
--
-- Métricas individuales: challenges_completed, games_completed, answers_written, culture_correct.
-- Métricas de pareja: shared_challenges, couple_games_completed, couple_culture_correct, games_both_modes.

-- ---------------------------------------------------------------------------------------------
-- Tablas
-- ---------------------------------------------------------------------------------------------
create table public.achievements (
  code           text        primary key check (code ~ '^[a-z]+(-[a-z0-9]+)*$'),
  scope          text        not null check (scope in ('individual', 'couple')),
  metric         text        not null,
  threshold      int         not null check (threshold >= 1),
  sort_order     int         not null,
  is_active      boolean     not null default true,
  title_es       text        not null check (char_length(title_es) between 1 and 60),
  title_pl       text        not null check (char_length(title_pl) between 1 and 60),
  description_es text        not null check (char_length(description_es) between 1 and 200),
  description_pl text        not null check (char_length(description_pl) between 1 and 200),
  created_at     timestamptz not null default now(),
  constraint achievements_metric_for_scope check (
    (scope = 'individual' and metric in ('challenges_completed', 'games_completed', 'answers_written', 'culture_correct'))
    or (scope = 'couple' and metric in ('shared_challenges', 'couple_games_completed', 'couple_culture_correct', 'games_both_modes'))
  )
);

create table public.achievement_unlocks (
  id               uuid        primary key default gen_random_uuid(),
  achievement_code text        not null references public.achievements (code),
  scope            text        not null check (scope in ('individual', 'couple')),
  user_id          uuid        references public.profiles (id),
  couple_id        uuid        references public.couples (id),
  unlocked_at      timestamptz not null default now(),
  constraint achievement_unlocks_owner check (
    (scope = 'individual' and user_id is not null and couple_id is null)
    or (scope = 'couple' and couple_id is not null and user_id is null)
  )
);
-- Un logro se desbloquea una sola vez por persona o por pareja (la base lo garantiza aunque dos llamadas coincidan).
create unique index achievement_unlocks_user_unique   on public.achievement_unlocks (achievement_code, user_id)   where user_id is not null;
create unique index achievement_unlocks_couple_unique on public.achievement_unlocks (achievement_code, couple_id) where couple_id is not null;
create index achievement_unlocks_user   on public.achievement_unlocks (user_id)   where user_id is not null;
create index achievement_unlocks_couple on public.achievement_unlocks (couple_id) where couple_id is not null;

-- ---------------------------------------------------------------------------------------------
-- Guardas de integridad (valen también para el rol postgres)
-- ---------------------------------------------------------------------------------------------
create function private.guard_achievement_unlock_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.achievements where code = new.achievement_code and scope = new.scope) then
    raise exception 'El logro no es de ese tipo' using errcode = '55000';
  end if;
  if new.scope = 'couple' and not exists (select 1 from public.couples where id = new.couple_id and activated_at is not null and ended_at is null) then
    raise exception 'Solo una pareja activa desbloquea logros' using errcode = '55000';
  end if;
  return new;
end;
$$;

create function private.guard_achievement_unlock_history()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'Un logro desbloqueado no se modifica ni se borra' using errcode = '55000';
end;
$$;

revoke all on function private.guard_achievement_unlock_insert()  from public, anon, authenticated;
revoke all on function private.guard_achievement_unlock_history() from public, anon, authenticated;

create trigger achievement_unlocks_guard_insert before insert on public.achievement_unlocks
  for each row execute function private.guard_achievement_unlock_insert();
create trigger achievement_unlocks_guard_update before update on public.achievement_unlocks
  for each row execute function private.guard_achievement_unlock_history();
create trigger achievement_unlocks_guard_delete before delete on public.achievement_unlocks
  for each row execute function private.guard_achievement_unlock_history();

-- ---------------------------------------------------------------------------------------------
-- Privilegios y RLS: los clientes solo leen; toda escritura pasa por get_achievements.
-- ---------------------------------------------------------------------------------------------
alter table public.achievements        enable row level security;
alter table public.achievement_unlocks enable row level security;
revoke all on table public.achievements, public.achievement_unlocks from anon, authenticated;
grant select on public.achievements, public.achievement_unlocks to authenticated;

create policy achievements_select_authenticated on public.achievements
  for select to authenticated using (true);
-- Los individuales: la propia persona y su pareja vigente. Los de pareja: quienes la integran (historial incluido).
create policy achievement_unlocks_select on public.achievement_unlocks
  for select to authenticated
  using (
    (user_id is not null and (user_id = (select auth.uid()) or policy_helpers.is_current_partner(user_id)))
    or (couple_id is not null and policy_helpers.is_couple_member(couple_id))
  );

-- ---------------------------------------------------------------------------------------------
-- Métricas (internas). Todas parten de los datos reales; las de Cultura solo cuentan partidas completadas.
-- ---------------------------------------------------------------------------------------------
create function private.user_metrics(p_user uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select pg_catalog.jsonb_build_object(
    'challenges_completed', (select count(*) from public.challenge_completions where user_id = p_user),
    'games_completed', (select count(*) from public.game_participants gp join public.game_sessions gs on gs.id = gp.session_id
                         where gp.user_id = p_user and gs.status = 'completed'),
    'answers_written', (select count(*) from public.question_answers a
                          join public.session_questions sq on sq.session_id = a.session_id and sq.position = a.position
                          join public.question_bank qb on qb.id = sq.question_id
                         where a.user_id = p_user and qb.kind = 'open'),
    'culture_answered', (select count(*) from public.question_answers a
                           join public.game_sessions s on s.id = a.session_id and s.status = 'completed' and s.game_type = 'culture-quiz'
                          where a.user_id = p_user),
    'culture_correct', (select count(*) from public.question_answers a
                          join public.game_sessions s on s.id = a.session_id and s.status = 'completed' and s.game_type = 'culture-quiz'
                          join public.session_questions sq on sq.session_id = a.session_id and sq.position = a.position
                          join public.question_keys k on k.question_id = sq.question_id
                         where a.user_id = p_user and a.answer = k.correct_position::text)
  );
$$;

create function private.couple_metrics(p_couple uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select pg_catalog.jsonb_build_object(
    'shared_challenges', (select count(*) from public.couple_challenges cc
                           where cc.couple_id = p_couple
                             and (select count(*) from public.challenge_completions c where c.couple_challenge_id = cc.id) = 2),
    'couple_games_completed', (select count(*) from public.game_sessions where couple_id = p_couple and status = 'completed'),
    'couple_games_async', (select count(*) from public.game_sessions where couple_id = p_couple and status = 'completed' and mode = 'async'),
    'couple_games_simultaneous', (select count(*) from public.game_sessions where couple_id = p_couple and status = 'completed' and mode = 'simultaneous'),
    'games_both_modes', (select count(distinct mode) from public.game_sessions where couple_id = p_couple and status = 'completed'),
    'couple_culture_answered', (select count(*) from public.question_answers a
                                  join public.game_sessions s on s.id = a.session_id and s.status = 'completed' and s.game_type = 'culture-quiz'
                                 where s.couple_id = p_couple),
    'couple_culture_correct', (select count(*) from public.question_answers a
                                 join public.game_sessions s on s.id = a.session_id and s.status = 'completed' and s.game_type = 'culture-quiz'
                                 join public.session_questions sq on sq.session_id = a.session_id and sq.position = a.position
                                 join public.question_keys k on k.question_id = sq.question_id
                                where s.couple_id = p_couple and a.answer = k.correct_position::text)
  );
$$;

-- La pareja activa de una persona (o null). Sin bloqueos: los desbloqueos duplicados los evita el índice único.
create function private.active_couple_of(p_user uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select c.id from public.couples c join public.couple_members m on m.couple_id = c.id
   where m.user_id = p_user and m.left_at is null and c.activated_at is not null and c.ended_at is null;
$$;

revoke all on function private.user_metrics(uuid)     from public, anon, authenticated;
revoke all on function private.couple_metrics(uuid)   from public, anon, authenticated;
revoke all on function private.active_couple_of(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------
-- get_stats: estadísticas personales y de la pareja activa (couple = null sin pareja activa). Solo lectura.
-- Errores: not_authenticated.
-- ---------------------------------------------------------------------------------------------
create function public.get_stats()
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
  v_couple_id := private.active_couple_of(v_uid);
  return pg_catalog.jsonb_build_object(
    'personal', private.user_metrics(v_uid),
    'couple', case when v_couple_id is null then null else private.couple_metrics(v_couple_id) end);
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- get_achievements: evalúa, desbloquea lo que corresponda y devuelve el estado de cada logro activo:
--   {achievements: [{code, scope, title_es, title_pl, description_es, description_pl, threshold, progress,
--                    unlocked, unlocked_at, newly_unlocked}], unlocked_count, total, newly: [code]}
-- Los logros de pareja solo aparecen si hay pareja activa. Idempotente y segura ante llamadas simultáneas.
-- Errores: not_authenticated.
-- ---------------------------------------------------------------------------------------------
create function public.get_achievements()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile   public.profiles := private.lock_own_profile();
  v_couple_id uuid := private.active_couple_of(v_profile.id);
  v_user      jsonb := private.user_metrics(v_profile.id);
  v_couple    jsonb := case when v_couple_id is null then null else private.couple_metrics(v_couple_id) end;
  v_new       text[];
  v_result    jsonb;
begin
  with eligible as (
    select a.code, a.scope from public.achievements a
     where a.is_active
       and ((a.scope = 'individual' and (v_user ->> a.metric)::int >= a.threshold)
            or (a.scope = 'couple' and v_couple is not null and (v_couple ->> a.metric)::int >= a.threshold))
  ), inserted_individual as (
    insert into public.achievement_unlocks (achievement_code, scope, user_id)
      select e.code, 'individual', v_profile.id from eligible e where e.scope = 'individual'
      on conflict (achievement_code, user_id) where user_id is not null do nothing
      returning achievement_code
  ), inserted_couple as (
    insert into public.achievement_unlocks (achievement_code, scope, couple_id)
      select e.code, 'couple', v_couple_id from eligible e where e.scope = 'couple'
      on conflict (achievement_code, couple_id) where couple_id is not null do nothing
      returning achievement_code
  )
  select coalesce(pg_catalog.array_agg(n.achievement_code order by n.achievement_code), '{}') into v_new
    from (select achievement_code from inserted_individual union all select achievement_code from inserted_couple) n;

  select pg_catalog.jsonb_build_object(
           'achievements', coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
              'code', a.code, 'scope', a.scope,
              'title_es', a.title_es, 'title_pl', a.title_pl,
              'description_es', a.description_es, 'description_pl', a.description_pl,
              'threshold', a.threshold,
              'progress', coalesce(((case when a.scope = 'individual' then v_user else v_couple end) ->> a.metric)::int, 0),
              'unlocked', u.id is not null,
              'unlocked_at', u.unlocked_at,
              'newly_unlocked', a.code = any (v_new)) order by (a.scope = 'couple'), a.sort_order), '[]'::jsonb),
           'unlocked_count', count(u.id),
           'total', count(*),
           'newly', pg_catalog.to_jsonb(v_new))
    into v_result
    from public.achievements a
    left join public.achievement_unlocks u
      on u.achievement_code = a.code
     and ((a.scope = 'individual' and u.user_id = v_profile.id) or (a.scope = 'couple' and u.couple_id = v_couple_id))
   where a.is_active and (a.scope = 'individual' or v_couple_id is not null);
  return v_result;
end;
$$;

revoke all on function public.get_stats()        from public, anon, authenticated;
revoke all on function public.get_achievements() from public, anon, authenticated;
grant execute on function public.get_stats()        to authenticated;
grant execute on function public.get_achievements() to authenticated;
