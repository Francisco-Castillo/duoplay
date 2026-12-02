-- 0011: Escape room en modo simultáneo (sala de espera, "listo" y tiempo objetivo). Amplía 0010 y reemplaza funciones.
-- Requiere 0001 a 0010. Ejecutar completa, una sola vez, en el SQL Editor (rol postgres).
--
-- Cómo se juega en modo 'simultaneous':
--   1. Una persona invita con start_game_session('escape-room', 'simultaneous', tiempo objetivo). La sala queda en
--      'lobby' y quien invita queda lista. La otra persona toca "listo" (mark_ready) al unirse.
--   2. Con las dos listas la sala pasa a 'in_progress': se fija started_at y, si hay tiempo objetivo, goal_at
--      (round_deadline). En la sala de espera NO se muestra ningún acertijo.
--   3. Ya en curso, se juega igual que en el modo asíncrono (intentos, ayuda, revelar, notas, XP al completar).
--   · El tiempo objetivo es SUAVE: es una meta para toda la sala (5 a 60 minutos) y no tiene consecuencias. Al
--     vencer no se cierra nada ni se pierde XP; solo lo muestra la pantalla.
--   · Cualquiera puede abandonar o cancelar la sala de espera, sin penalización ni XP.
--   · mark_ready ya no sirve una vez que la sala empezó (no hay rondas): responde session_not_open.

-- El límite de tiempo pasa de 15–600 s (por pregunta) a 15–3600 s: el escape room usa minutos para toda la sala. Cada
-- juego valida su propio rango en start_game_session.
alter table public.game_sessions drop constraint game_sessions_time_limit_seconds_check;
alter table public.game_sessions add constraint game_sessions_time_limit_seconds_check
  check (time_limit_seconds is null or time_limit_seconds between 15 and 3600);

-- ---------------------------------------------------------------------------------------------
-- start_game_session (reemplaza la de 0010): el escape room admite también el modo simultáneo. Su límite es un
-- tiempo objetivo de 5 a 60 minutos (300 a 3600 s) para toda la sala; en los otros juegos sigue siendo por pregunta.
-- ---------------------------------------------------------------------------------------------
create or replace function public.start_game_session(p_game_type text, p_mode text, p_time_limit_seconds int default null)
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
  v_room    text;
begin
  if p_game_type is null or p_game_type not in ('couple-questions', 'culture-quiz', 'escape-room') then
    raise exception 'unsupported_game' using errcode = '22023';
  end if;
  if p_mode is null or p_mode not in ('async', 'simultaneous') then
    raise exception 'unsupported_mode' using errcode = '22023';
  end if;
  -- Tiempo por pregunta (15 a 600 s) en los juegos de preguntas; tiempo objetivo de toda la sala (5 a 60 min) en el escape room.
  if (p_mode = 'async' and p_time_limit_seconds is not null)
     or (p_time_limit_seconds is not null
         and ((p_game_type = 'escape-room' and p_time_limit_seconds not between 300 and 3600)
              or (p_game_type <> 'escape-room' and p_time_limit_seconds not between 15 and 600))) then
    raise exception 'invalid_time_limit' using errcode = '22023';
  end if;
  if exists (select 1 from public.game_sessions where couple_id = v_couple.id and game_type = p_game_type and status in ('lobby', 'in_progress')) then
    raise exception 'session_in_progress';
  end if;
  if p_game_type = 'escape-room' then
    v_room := private.pick_room(v_couple);
  else
    v_picked := private.pick_questions(v_couple, p_game_type);
  end if;

  insert into public.game_sessions (couple_id, game_type, mode, status, created_by, time_limit_seconds)
    values (v_couple.id, p_game_type, p_mode, case when p_mode = 'simultaneous' then 'lobby' else 'in_progress' end, v_profile.id, p_time_limit_seconds)
    returning * into v_session;
  insert into public.game_participants (session_id, couple_id, user_id, ready_for)
    select v_session.id, v_couple.id, m.user_id, case when p_mode = 'simultaneous' and m.user_id = v_profile.id then 1 else 0 end
      from public.couple_members m where m.couple_id = v_couple.id and m.left_at is null;
  if p_game_type = 'escape-room' then
    insert into public.escape_sessions (session_id, couple_id, room_id) values (v_session.id, v_couple.id, v_room);
  else
    insert into public.session_questions (session_id, couple_id, position, question_id)
      select v_session.id, v_couple.id, p.ord::smallint, p.qid from pg_catalog.unnest(v_picked) with ordinality as p (qid, ord);
  end if;
  return v_session;
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- mark_ready (reemplaza la de 0007): igual, pero una sala de escape room que ya empezó no tiene rondas que continuar.
-- ---------------------------------------------------------------------------------------------
create or replace function public.mark_ready(p_session_id uuid)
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
  if not found or (v_session.game_type = 'escape-room' and v_session.status = 'in_progress') then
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
-- get_escape_state (reemplaza la de 0010): en la sala de espera no muestra acertijos y añade al estado de la
-- partida el tiempo objetivo (time_limit_seconds), cuándo empezó (started_at) y la meta (goal_at).
-- ---------------------------------------------------------------------------------------------
create or replace function public.get_escape_state(p_session_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := (select auth.uid());
  v_session public.game_sessions;
  v_room    public.escape_rooms;
  v_slot    smallint;
  v_total   int;
  v_solved  int;
  v_limit   int;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '28000';
  end if;
  select s.* into v_session from public.game_sessions s
   where s.id = p_session_id and s.game_type = 'escape-room';
  select m.slot into v_slot from public.couple_members m where m.couple_id = v_session.couple_id and m.user_id = v_uid;
  if v_session.id is null or v_slot is null then
    raise exception 'session_not_found';
  end if;
  select r.* into v_room from public.escape_rooms r join public.escape_sessions e on e.room_id = r.id where e.session_id = v_session.id;
  select count(*) into v_total from public.escape_puzzles where room_id = v_room.id;
  select count(*) into v_solved from public.escape_progress where session_id = v_session.id;
  -- En la sala de espera (modo simultáneo) todavía no se muestra ningún acertijo.
  v_limit := case when v_session.status = 'in_progress' then v_solved + 1 when v_session.status = 'lobby' then 0 else v_solved end;

  return pg_catalog.jsonb_build_object(
    'session', pg_catalog.jsonb_build_object('id', v_session.id, 'status', v_session.status, 'mode', v_session.mode,
                                             'created_at', v_session.created_at, 'ended_at', v_session.ended_at,
                                             'time_limit_seconds', v_session.time_limit_seconds, 'started_at', v_session.started_at,
                                             'goal_at', v_session.round_deadline),
    'room', pg_catalog.jsonb_build_object('id', v_room.id, 'title_es', v_room.title_es, 'title_pl', v_room.title_pl,
                                          'intro_es', v_room.intro_es, 'intro_pl', v_room.intro_pl),
    'total', v_total,
    'solved', v_solved,
    'my_slot', v_slot,
    'puzzles', coalesce((
      select pg_catalog.jsonb_agg(
               case when g.position <= v_solved then
                 pg_catalog.jsonb_build_object(
                   'position', g.position, 'state', g.via, 'solved_by', g.solved_by,
                   'title_es', g.title_es, 'title_pl', g.title_pl,
                   'my_clue_es', case when v_slot = 1 then g.clue_a_es else g.clue_b_es end,
                   'my_clue_pl', case when v_slot = 1 then g.clue_a_pl else g.clue_b_pl end,
                   'other_clue_es', case when v_slot = 1 then g.clue_b_es else g.clue_a_es end,
                   'other_clue_pl', case when v_slot = 1 then g.clue_b_pl else g.clue_a_pl end,
                   'hint_used', g.hinted,
                   'solution_es', g.solution_es, 'solution_pl', g.solution_pl,
                   'explanation_es', g.explanation_es, 'explanation_pl', g.explanation_pl)
               else
                 pg_catalog.jsonb_build_object(
                   'position', g.position, 'state', 'current',
                   'title_es', g.title_es, 'title_pl', g.title_pl,
                   'my_clue_es', case when v_slot = 1 then g.clue_a_es else g.clue_b_es end,
                   'my_clue_pl', case when v_slot = 1 then g.clue_a_pl else g.clue_b_pl end,
                   'hint_used', g.hinted,
                   'hint_es', case when g.hinted then g.hint_es end,
                   'hint_pl', case when g.hinted then g.hint_pl end)
               end order by g.position)
        from (select p.*, pr.via, pr.solved_by,
                     exists (select 1 from public.escape_hints h where h.session_id = v_session.id and h.position = p.position) as hinted
                from public.escape_puzzles p
                left join public.escape_progress pr on pr.session_id = v_session.id and pr.position = p.position
               where p.room_id = v_room.id and p.position <= v_limit) g), '[]'::jsonb),
    'attempts', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('id', a.id, 'position', a.position, 'user_id', a.user_id,
                                                                 'attempt', a.attempt, 'is_correct', a.is_correct, 'created_at', a.created_at) order by a.id)
        from (select * from public.escape_attempts where session_id = v_session.id order by id desc limit 100) a), '[]'::jsonb),
    'notes', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('id', n.id, 'user_id', n.user_id, 'body', n.body, 'created_at', n.created_at) order by n.id)
        from (select * from public.escape_notes where session_id = v_session.id order by id desc limit 50) n), '[]'::jsonb));
end;
$$;

revoke all on function public.start_game_session(text, text, int) from public, anon, authenticated;
revoke all on function public.mark_ready(uuid)                    from public, anon, authenticated;
revoke all on function public.get_escape_state(uuid)              from public, anon, authenticated;
grant execute on function public.start_game_session(text, text, int) to authenticated;
grant execute on function public.mark_ready(uuid)                    to authenticated;
grant execute on function public.get_escape_state(uuid)              to authenticated;
