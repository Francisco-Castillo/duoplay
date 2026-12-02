-- 0007: modo simultáneo de "Preguntas de pareja" (sala de espera, estado "listo", rondas sincronizadas con
-- límite de tiempo opcional) y publicación en Realtime. Amplía 0006 sin duplicar tablas.
-- Requiere 0001 a 0006. Ejecutar completa, una sola vez, en el SQL Editor (rol postgres).
--
-- Cómo se juega (modo 'simultaneous'):
--   1. Una persona crea la partida con start_game_session(..., 'simultaneous', límite). Queda en 'lobby' y
--      quien invita queda lista automáticamente. La otra persona ve la invitación y toca "listo".
--   2. Con las dos listas arranca la ronda 1 (status 'in_progress'). Cada ronda es UNA pregunta compartida.
--   3. Una ronda se cierra cuando las dos respondieron o cuando vence el tiempo (round_deadline + 3 s de
--      tolerancia por latencia; sin cron: se detecta al consultar con el reloj del servidor). Al cerrarse
--      se ven las dos respuestas.
--   4. Cada persona toca "continuar" (mark_ready) al terminar de leer. Con las dos listas empieza la ronda
--      siguiente; tras la última, la partida se completa y cada una recibe 20 XP (aunque a alguien se le haya
--      vencido el tiempo en alguna pregunta: la pregunta sin responder se salta, sin castigo).
--   · ready_for = hasta qué ronda dijo "listo" cada persona (1 = listo para empezar; r+1 = listo tras la ronda r).
--   · Cualquiera puede abandonar un lobby o una partida en curso, sin penalización ni XP.
--   · Una espera no vence: si la otra persona no aparece, la partida simplemente espera.

-- ---------------------------------------------------------------------------------------------
-- Esquema
-- ---------------------------------------------------------------------------------------------
alter table public.game_sessions drop constraint game_sessions_status_check;
alter table public.game_sessions drop constraint game_sessions_ended_with_status;

alter table public.game_sessions
  add column time_limit_seconds int      check (time_limit_seconds is null or time_limit_seconds between 15 and 600),
  add column started_at         timestamptz,
  add column current_round      smallint check (current_round is null or current_round >= 1),
  add column round_deadline     timestamptz;

alter table public.game_sessions
  add constraint game_sessions_status_check check (status in ('lobby', 'in_progress', 'completed', 'abandoned')),
  add constraint game_sessions_ended_with_status check ((status in ('lobby', 'in_progress')) = (ended_at is null)),
  add constraint game_sessions_lobby_only_simultaneous check (status <> 'lobby' or mode = 'simultaneous'),
  add constraint game_sessions_async_has_no_rounds check (
    mode = 'simultaneous'
    or (time_limit_seconds is null and started_at is null and current_round is null and round_deadline is null));

-- Una sola partida abierta (en sala de espera o en curso) por pareja y juego.
drop index public.game_sessions_one_open;
create unique index game_sessions_one_open on public.game_sessions (couple_id, game_type) where status in ('lobby', 'in_progress');

alter table public.game_participants add column ready_for smallint not null default 0 check (ready_for >= 0);

-- ---------------------------------------------------------------------------------------------
-- Funciones internas
-- ---------------------------------------------------------------------------------------------
-- ¿La ronda actual está cerrada? Las dos respondieron la pregunta de la ronda, o venció el tiempo (más 3 s de
-- tolerancia). Solo tiene sentido en una partida simultánea en curso.
create function private.round_is_closed(p_session public.game_sessions)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_session.mode = 'simultaneous' and p_session.status = 'in_progress' and p_session.current_round is not null
    and (
      (select count(*) from public.question_answers a where a.session_id = p_session.id and a.position = p_session.current_round)
        = (select count(*) from public.game_participants p where p.session_id = p_session.id)
      or (p_session.round_deadline is not null and pg_catalog.clock_timestamp() >= p_session.round_deadline + interval '3 seconds')
    );
$$;

-- Las 5 preguntas de una partida nueva: deterministas por pareja y número de partida, evitando las 20 usadas
-- más recientemente por esa pareja. (Sale de start_game_session de 0006 para compartirla entre modos.)
create function private.pick_questions(p_couple public.couples, p_game_type text)
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  c_questions constant int := 5;
  v_played int;
  v_picked text[];
begin
  select count(*) into v_played from public.game_sessions where couple_id = p_couple.id and game_type = p_game_type;
  select pg_catalog.array_agg(q.id order by q.rank) into v_picked
    from (select qb.id,
                 pg_catalog.row_number() over (order by
                   (qb.id in (select sq.question_id from public.session_questions sq join public.game_sessions gs on gs.id = sq.session_id
                               where gs.couple_id = p_couple.id order by gs.created_at desc, sq.position limit 20)),
                   pg_catalog.md5(p_couple.id::text || v_played::text || qb.id)) as rank
            from public.question_bank qb where qb.is_active) q
   where q.rank <= c_questions;
  if coalesce(pg_catalog.cardinality(v_picked), 0) < c_questions then
    raise exception 'no_questions_available';
  end if;
  return v_picked;
end;
$$;

revoke all on function private.round_is_closed(public.game_sessions)   from public, anon, authenticated;
revoke all on function private.pick_questions(public.couples, text)    from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------
-- Guardas de integridad (reemplazan las de 0006; mismos nombres, valen también para el rol postgres)
-- ---------------------------------------------------------------------------------------------
create or replace function private.guard_game_session_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_initial text := case when new.mode = 'simultaneous' then 'lobby' else 'in_progress' end;
begin
  if new.status <> v_initial then
    raise exception 'Una partida nace en sala de espera (simultánea) o en curso (asíncrona)' using errcode = '55000';
  end if;
  if not exists (select 1 from public.couples where id = new.couple_id and activated_at is not null and ended_at is null) then
    raise exception 'Solo una pareja activa juega' using errcode = '55000';
  end if;
  return new;
end;
$$;

-- Transiciones: lobby → in_progress (las dos listas) · lobby/in_progress → abandoned · in_progress → completed
-- (asíncrona: todas las respuestas; simultánea: última ronda y las dos listas para terminar).
-- Una ronda solo avanza de a una y con las dos personas listas.
create or replace function private.guard_game_session_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_players int;
  v_questions int;
begin
  if new.id is distinct from old.id or new.couple_id is distinct from old.couple_id or new.game_type is distinct from old.game_type
     or new.mode is distinct from old.mode or new.created_by is distinct from old.created_by or new.created_at is distinct from old.created_at
     or new.time_limit_seconds is distinct from old.time_limit_seconds then
    raise exception 'Columna inmutable de game_sessions' using errcode = '55000';
  end if;
  if old.status in ('completed', 'abandoned') then
    raise exception 'Una partida terminada es de solo lectura' using errcode = '55000';
  end if;

  select count(*) into v_players from public.game_participants where session_id = new.id;
  select count(*) into v_questions from public.session_questions where session_id = new.id;

  if new.status = old.status then
    if old.status = 'lobby' then
      if new.started_at is distinct from old.started_at or new.current_round is distinct from old.current_round
         or new.round_deadline is distinct from old.round_deadline then
        raise exception 'Una sala de espera no tiene rondas' using errcode = '55000';
      end if;
    elsif new.started_at is distinct from old.started_at then
      raise exception 'started_at es inmutable' using errcode = '55000';
    elsif new.current_round is distinct from old.current_round then
      if old.mode <> 'simultaneous' or new.current_round <> old.current_round + 1 or new.current_round > v_questions then
        raise exception 'La ronda solo avanza de a una' using errcode = '55000';
      end if;
      if (select count(*) from public.game_participants where session_id = new.id and ready_for >= new.current_round) <> v_players then
        raise exception 'Las dos personas deben estar listas para avanzar' using errcode = '55000';
      end if;
    elsif new.round_deadline is distinct from old.round_deadline then
      raise exception 'El plazo solo cambia al avanzar de ronda' using errcode = '55000';
    end if;
    return new;
  end if;

  if old.status = 'lobby' and new.status = 'in_progress' then
    if new.current_round is distinct from 1 or new.started_at is null
       or (select count(*) from public.game_participants where session_id = new.id and ready_for >= 1) <> v_players then
      raise exception 'Para empezar, las dos personas deben estar listas' using errcode = '55000';
    end if;
  elsif old.status in ('lobby', 'in_progress') and new.status = 'abandoned' then
    if new.current_round is distinct from old.current_round or new.round_deadline is distinct from old.round_deadline
       or new.started_at is distinct from old.started_at then
      raise exception 'Abandonar no modifica las rondas' using errcode = '55000';
    end if;
  elsif old.status = 'in_progress' and new.status = 'completed' and new.game_type = 'couple-questions' then
    if v_questions = 0 or new.current_round is distinct from old.current_round or new.started_at is distinct from old.started_at then
      raise exception 'La partida no tiene todas las respuestas' using errcode = '55000';
    elsif old.mode = 'async' then
      if (select count(*) from public.question_answers where session_id = new.id) <> v_players * v_questions then
        raise exception 'La partida no tiene todas las respuestas' using errcode = '55000';
      end if;
    elsif old.current_round <> v_questions
       or (select count(*) from public.game_participants where session_id = new.id and ready_for >= v_questions + 1) <> v_players then
      raise exception 'La partida simultánea no terminó todas las rondas' using errcode = '55000';
    end if;
  else
    raise exception 'Transición de estado no permitida: % a %', old.status, new.status using errcode = '55000';
  end if;
  return new;
end;
$$;

-- ready_for solo sube, mientras la partida está abierta; el XP se fija una sola vez y solo al completar.
create or replace function private.guard_game_participant_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.session_id is distinct from old.session_id or new.couple_id is distinct from old.couple_id or new.user_id is distinct from old.user_id then
    raise exception 'Columna inmutable de game_participants' using errcode = '55000';
  end if;
  if new.ready_for is distinct from old.ready_for then
    if new.ready_for <= old.ready_for
       or not exists (select 1 from public.game_sessions where id = new.session_id and status in ('lobby', 'in_progress')) then
      raise exception 'ready_for solo sube mientras la partida está abierta' using errcode = '55000';
    end if;
  end if;
  if new.xp_awarded is distinct from old.xp_awarded then
    if old.xp_awarded <> 0 then
      raise exception 'El XP ya fue otorgado' using errcode = '55000';
    end if;
    if new.xp_awarded > 0 and not exists (select 1 from public.game_sessions where id = new.session_id and status = 'completed') then
      raise exception 'El XP solo se otorga al completar la partida' using errcode = '55000';
    end if;
  end if;
  return new;
end;
$$;

-- Participantes y preguntas se agregan a una partida abierta (sala de espera o en curso) de una pareja activa.
create or replace function private.guard_game_child_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.game_sessions s join public.couples c on c.id = s.couple_id
     where s.id = new.session_id and s.status in ('lobby', 'in_progress') and c.ended_at is null
  ) then
    raise exception 'La partida no está abierta' using errcode = '55000';
  end if;
  return new;
end;
$$;

-- Las respuestas solo entran en una partida en curso de una pareja activa y, en la simultánea, a la pregunta
-- de la ronda actual.
create function private.guard_answer_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.game_sessions;
begin
  select s.* into v_session from public.game_sessions s join public.couples c on c.id = s.couple_id
   where s.id = new.session_id and s.status = 'in_progress' and c.ended_at is null;
  if not found then
    raise exception 'La partida no está en curso' using errcode = '55000';
  end if;
  if v_session.mode = 'simultaneous' and new.position is distinct from v_session.current_round then
    raise exception 'Solo se responde la pregunta de la ronda actual' using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function private.guard_answer_insert() from public, anon, authenticated;

drop trigger question_answers_guard_insert on public.question_answers;
create trigger question_answers_guard_insert before insert on public.question_answers
  for each row execute function private.guard_answer_insert();

-- ---------------------------------------------------------------------------------------------
-- Visibilidad de respuestas (RLS). Reemplaza has_answered. Ves una respuesta ajena si:
--   · ya respondiste esa misma pregunta, o
--   · la partida se completó, o
--   · la partida es simultánea y esa ronda ya cerró (pasó, o venció su plazo más 3 s de tolerancia).
-- ---------------------------------------------------------------------------------------------
create function policy_helpers.can_see_answer(p_session_id uuid, p_position smallint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.question_answers
     where session_id = p_session_id and position = p_position and user_id = (select auth.uid())
  ) or exists (
    select 1 from public.game_sessions s
     where s.id = p_session_id
       and (s.status = 'completed'
            or (s.mode = 'simultaneous' and s.status = 'in_progress'
                and (p_position < s.current_round
                     or (p_position = s.current_round and s.round_deadline is not null
                         and pg_catalog.clock_timestamp() >= s.round_deadline + interval '3 seconds'))))
  );
$$;
revoke all on function policy_helpers.can_see_answer(uuid, smallint) from public, anon, authenticated;
grant execute on function policy_helpers.can_see_answer(uuid, smallint) to authenticated;

drop policy question_answers_select_member on public.question_answers;
create policy question_answers_select_member on public.question_answers
  for select to authenticated
  using (policy_helpers.is_couple_member(couple_id)
         and (user_id = (select auth.uid()) or policy_helpers.can_see_answer(session_id, position)));
drop function policy_helpers.has_answered(uuid, smallint);

-- ---------------------------------------------------------------------------------------------
-- start_game_session: ahora también crea la sala de espera del modo simultáneo.
-- Errores: not_authenticated, no_active_couple, unsupported_game, unsupported_mode, invalid_time_limit,
-- session_in_progress, no_questions_available.
-- ---------------------------------------------------------------------------------------------
drop function public.start_game_session(text, text);
create function public.start_game_session(p_game_type text, p_mode text, p_time_limit_seconds int default null)
returns public.game_sessions
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.profiles := private.lock_own_profile();
  v_couple  public.couples  := private.lock_active_couple(v_profile);
  v_session public.game_sessions;
  v_picked  text[];
begin
  if p_game_type is distinct from 'couple-questions' then
    raise exception 'unsupported_game' using errcode = '22023';
  end if;
  if p_mode is null or p_mode not in ('async', 'simultaneous') then
    raise exception 'unsupported_mode' using errcode = '22023';
  end if;
  if (p_mode = 'async' and p_time_limit_seconds is not null)
     or (p_time_limit_seconds is not null and p_time_limit_seconds not between 15 and 600) then
    raise exception 'invalid_time_limit' using errcode = '22023';
  end if;
  if exists (select 1 from public.game_sessions where couple_id = v_couple.id and game_type = p_game_type and status in ('lobby', 'in_progress')) then
    raise exception 'session_in_progress';
  end if;
  v_picked := private.pick_questions(v_couple, p_game_type);

  insert into public.game_sessions (couple_id, game_type, mode, status, created_by, time_limit_seconds)
    values (v_couple.id, p_game_type, p_mode, case when p_mode = 'simultaneous' then 'lobby' else 'in_progress' end, v_profile.id, p_time_limit_seconds)
    returning * into v_session;
  -- Quien invita queda lista; la otra persona toca "listo" al unirse.
  insert into public.game_participants (session_id, couple_id, user_id, ready_for)
    select v_session.id, v_couple.id, m.user_id, case when p_mode = 'simultaneous' and m.user_id = v_profile.id then 1 else 0 end
      from public.couple_members m where m.couple_id = v_couple.id and m.left_at is null;
  insert into public.session_questions (session_id, couple_id, position, question_id)
    select v_session.id, v_couple.id, p.ord::smallint, p.qid from pg_catalog.unnest(v_picked) with ordinality as p (qid, ord);
  return v_session;
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- mark_ready: "estoy lista" en la sala de espera, o "continuar" tras una ronda cerrada. Idempotente. Con las dos
-- personas listas, arranca la partida, avanza la ronda o la completa (con el XP).
-- Devuelve {session_id, status, current_round}. Errores: not_authenticated, no_active_couple, session_not_open
-- (no existe, no es simultánea o ya terminó), round_not_closed.
-- ---------------------------------------------------------------------------------------------
create function public.mark_ready(p_session_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_reward constant int := 20;
  v_profile   public.profiles := private.lock_own_profile();
  v_couple    public.couples  := private.lock_active_couple(v_profile);
  v_session   public.game_sessions;
  v_players   int;
  v_questions int;
  v_target    smallint;
  v_now       timestamptz := pg_catalog.clock_timestamp();
begin
  select * into v_session from public.game_sessions
   where id = p_session_id and couple_id = v_couple.id and mode = 'simultaneous' and status in ('lobby', 'in_progress')
   for update;
  if not found then
    raise exception 'session_not_open';
  end if;
  select count(*) into v_players from public.game_participants where session_id = v_session.id;
  select count(*) into v_questions from public.session_questions where session_id = v_session.id;

  if v_session.status = 'lobby' then
    v_target := 1;
  else
    if not private.round_is_closed(v_session) then
      raise exception 'round_not_closed';
    end if;
    v_target := v_session.current_round + 1;
  end if;

  update public.game_participants set ready_for = v_target
   where session_id = v_session.id and user_id = v_profile.id and ready_for < v_target;

  if (select count(*) from public.game_participants where session_id = v_session.id and ready_for >= v_target) = v_players then
    if v_session.status = 'lobby' then
      update public.game_sessions
         set status = 'in_progress', started_at = v_now, current_round = 1,
             round_deadline = case when time_limit_seconds is null then null else v_now + time_limit_seconds * interval '1 second' end
       where id = v_session.id returning * into v_session;
    elsif v_session.current_round < v_questions then
      update public.game_sessions
         set current_round = v_target,
             round_deadline = case when time_limit_seconds is null then null else v_now + time_limit_seconds * interval '1 second' end
       where id = v_session.id returning * into v_session;
    else
      update public.game_sessions set status = 'completed', ended_at = v_now where id = v_session.id returning * into v_session;
      update public.game_participants set xp_awarded = c_reward where session_id = v_session.id;
    end if;
  end if;
  return pg_catalog.jsonb_build_object('session_id', v_session.id, 'status', v_session.status, 'current_round', v_session.current_round);
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- submit_answer (reemplaza la de 0006). Asíncrona: igual que antes. Simultánea: solo la pregunta de la ronda
-- actual y antes de que cierre la ronda. Nuevos errores: wrong_round, round_closed.
-- ---------------------------------------------------------------------------------------------
create or replace function public.submit_answer(p_session_id uuid, p_position smallint, p_answer text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_reward constant int := 20;
  v_profile public.profiles := private.lock_own_profile();
  v_couple  public.couples  := private.lock_active_couple(v_profile);
  v_session public.game_sessions;
  v_answer  text := pg_catalog.btrim(coalesce(p_answer, ''));
begin
  if pg_catalog.char_length(v_answer) not between 1 and 500 then
    raise exception 'invalid_answer' using errcode = '22023';
  end if;

  select * into v_session from public.game_sessions
   where id = p_session_id and couple_id = v_couple.id and status = 'in_progress' and game_type = 'couple-questions'
   for update;
  if not found then
    raise exception 'session_not_open';
  end if;
  if not exists (select 1 from public.session_questions where session_id = v_session.id and position = p_position) then
    raise exception 'question_not_found';
  end if;
  if v_session.mode = 'simultaneous' then
    if p_position is distinct from v_session.current_round then
      raise exception 'wrong_round';
    end if;
    if private.round_is_closed(v_session) then
      raise exception 'round_closed';
    end if;
  end if;
  if exists (select 1 from public.question_answers where session_id = v_session.id and position = p_position and user_id = v_profile.id) then
    raise exception 'already_answered';
  end if;

  insert into public.question_answers (session_id, couple_id, position, user_id, answer)
    values (v_session.id, v_couple.id, p_position, v_profile.id, v_answer);

  if v_session.mode = 'async'
     and (select count(*) from public.question_answers where session_id = v_session.id)
         = 2 * (select count(*) from public.session_questions where session_id = v_session.id) then
    update public.game_sessions set status = 'completed', ended_at = pg_catalog.clock_timestamp() where id = v_session.id;
    update public.game_participants set xp_awarded = c_reward where session_id = v_session.id;
    return pg_catalog.jsonb_build_object('session_id', v_session.id, 'status', 'completed');
  end if;
  return pg_catalog.jsonb_build_object('session_id', v_session.id, 'status', 'in_progress');
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- abandon_game_session (reemplaza la de 0006): ahora también cancela una sala de espera.
-- ---------------------------------------------------------------------------------------------
create or replace function public.abandon_game_session(p_session_id uuid)
returns public.game_sessions
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.profiles := private.lock_own_profile();
  v_couple  public.couples  := private.lock_active_couple(v_profile);
  v_session public.game_sessions;
begin
  select * into v_session from public.game_sessions
   where id = p_session_id and couple_id = v_couple.id and status in ('lobby', 'in_progress') for update;
  if not found then
    raise exception 'session_not_open';
  end if;
  update public.game_sessions set status = 'abandoned', ended_at = pg_catalog.clock_timestamp()
   where id = v_session.id returning * into v_session;
  return v_session;
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- get_server_time: reloj del servidor, para que el contador regresivo del cliente no dependa de su reloj.
-- ---------------------------------------------------------------------------------------------
create function public.get_server_time()
returns timestamptz
language sql
stable
security definer
set search_path = ''
as $$
  select pg_catalog.clock_timestamp();
$$;

-- ---------------------------------------------------------------------------------------------
-- Permisos de las funciones nuevas o recreadas (create or replace conserva los de las existentes).
-- ---------------------------------------------------------------------------------------------
revoke all on function public.start_game_session(text, text, int) from public, anon, authenticated;
revoke all on function public.mark_ready(uuid)                    from public, anon, authenticated;
revoke all on function public.get_server_time()                   from public, anon, authenticated;
grant execute on function public.start_game_session(text, text, int) to authenticated;
grant execute on function public.mark_ready(uuid)                    to authenticated;
grant execute on function public.get_server_time()                   to authenticated;

-- ---------------------------------------------------------------------------------------------
-- Realtime: las tablas que la pantalla de juego escucha. Condicional para que la migración también corra en un
-- PostgreSQL sin Realtime (pruebas locales). Realtime aplica RLS a cada suscriptor: cada persona recibe avisos
-- solo de lo que puede leer.
-- ---------------------------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.game_sessions, public.game_participants, public.question_answers;
  end if;
end
$$;
