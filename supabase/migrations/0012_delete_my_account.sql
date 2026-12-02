-- 0012: eliminación de cuenta (delete_my_account) con "lápida anonimizada". Requiere 0001 a 0011.
-- Ejecutar completa en el SQL Editor (rol postgres). Es idempotente: se puede repetir sin problemas.
--
-- Qué hace delete_my_account() (sin argumentos: la identidad sale de auth.uid()):
--   1. Pareja pendiente → se cancela (como leave_couple). Pareja activa → se archiva (como leave_couple): la otra
--      persona queda libre y conserva el historial compartido.
--   2. El perfil queda como LÁPIDA anonimizada: sin nombre (marcador '—'; la pantalla muestra "cuenta eliminada" por
--      i18n), avatar, país, idioma nativo ni de aprendizaje; zona UTC; deleted_at marcado. Las FK hacia profiles
--      siguen cumpliéndose, así que el historial de la otra persona no se rompe.
--   3. Se borran sus intentos de unión (join_attempts) y el usuario de Auth (el correo queda libre; las sesiones caen).
--   · El CONTENIDO COMPARTIDO (respuestas, notas, intentos de juego, logros) se conserva atribuido a la lápida: es parte
--     del historial inmutable de la pareja y no identifica a nadie una vez anonimizado el perfil.
--   · Un token aún vigente no sirve para nada: toda función rechaza a un perfil eliminado (not_authenticated) y las
--     políticas de lectura del historial dejan de reconocerlo como integrante.

-- ---------------------------------------------------------------------------------------------
-- Una lápida es de solo lectura: nadie (tampoco un token vigente) puede "revivirla" ni cambiarle los datos.
-- ---------------------------------------------------------------------------------------------
create or replace function private.guard_deleted_profile()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.deleted_at is not null then
    raise exception 'Un perfil eliminado es de solo lectura' using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function private.guard_deleted_profile() from public, anon, authenticated;
drop trigger if exists profiles_guard_deleted on public.profiles;
create trigger profiles_guard_deleted before update on public.profiles
  for each row execute function private.guard_deleted_profile();

-- ---------------------------------------------------------------------------------------------
-- Las políticas de lectura del historial (reemplaza la de 0003) ya no reconocen a una persona eliminada.
-- ---------------------------------------------------------------------------------------------
create or replace function policy_helpers.is_couple_member(p_couple_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.couple_members m
      join public.profiles p on p.id = m.user_id
     where m.couple_id = p_couple_id and m.user_id = (select auth.uid()) and p.deleted_at is null
  );
$$;

-- ---------------------------------------------------------------------------------------------
-- Funciones de solo lectura que no pasan por lock_own_profile (reemplazan las de 0008 y 0011): rechazan a un perfil
-- eliminado con not_authenticated.
-- ---------------------------------------------------------------------------------------------
create or replace function public.get_culture_results(p_session_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := (select auth.uid());
  v_session public.game_sessions;
  v_closed  boolean;
  v_result  jsonb;
begin
  if v_uid is null or not exists (select 1 from public.profiles where id = v_uid and deleted_at is null) then
    raise exception 'not_authenticated' using errcode = '28000';
  end if;
  select s.* into v_session from public.game_sessions s
   where s.id = p_session_id and s.game_type = 'culture-quiz'
     and exists (select 1 from public.couple_members m where m.couple_id = s.couple_id and m.user_id = v_uid);
  if not found then
    raise exception 'session_not_found';
  end if;
  v_closed := v_session.mode = 'simultaneous' and v_session.status = 'in_progress' and private.round_is_closed(v_session);

  with revealed as (
    select sq.position, k.correct_position, k.explanation_es, k.explanation_pl
      from public.session_questions sq
      join public.question_keys k on k.question_id = sq.question_id
     where sq.session_id = v_session.id
       and (v_session.status = 'completed'
            or (v_session.mode = 'async' and exists (select 1 from public.question_answers a where a.session_id = sq.session_id and a.position = sq.position and a.user_id = v_uid))
            or (v_session.mode = 'simultaneous' and v_session.status = 'in_progress'
                and (sq.position < v_session.current_round or (sq.position = v_session.current_round and v_closed))))
  ), scored as (
    select r.position, r.correct_position, r.explanation_es, r.explanation_pl,
           coalesce(pg_catalog.jsonb_agg(a.user_id order by a.user_id) filter (where a.answer = r.correct_position::text), '[]'::jsonb) as correct_user_ids,
           count(a.user_id) as answered
      from revealed r
      left join public.question_answers a on a.session_id = v_session.id and a.position = r.position
     group by r.position, r.correct_position, r.explanation_es, r.explanation_pl
  )
  select pg_catalog.jsonb_build_object(
           'questions', coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
              'position', s.position, 'correct_position', s.correct_position,
              'explanation_es', s.explanation_es, 'explanation_pl', s.explanation_pl,
              'correct_user_ids', s.correct_user_ids) order by s.position), '[]'::jsonb),
           'correct_total', coalesce(sum(pg_catalog.jsonb_array_length(s.correct_user_ids)), 0),
           'answers_total', coalesce(sum(s.answered), 0))
    into v_result from scored s;
  return v_result;
end;
$$;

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
  if v_uid is null or not exists (select 1 from public.profiles where id = v_uid and deleted_at is null) then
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

-- ---------------------------------------------------------------------------------------------
-- delete_my_account: devuelve {couple: 'none' | 'cancelled' | 'archived'}. Errores: not_authenticated (también si la
-- cuenta ya fue eliminada). Irreversible.
-- ---------------------------------------------------------------------------------------------
create or replace function public.delete_my_account()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile   public.profiles := private.lock_own_profile();
  v_couple_id uuid;
  v_couple    public.couples;
  v_result    text := 'none';
  v_now       timestamptz := pg_catalog.clock_timestamp();
begin
  -- Mismo orden de bloqueos que el resto: perfil propio, después la pareja.
  select couple_id into v_couple_id from public.couple_members where user_id = v_profile.id and left_at is null;
  if found then
    select * into v_couple from public.couples where id = v_couple_id for update;
    if v_couple.ended_at is null then
      if v_couple.activated_at is null then
        delete from public.couple_members where couple_id = v_couple.id;
        delete from public.couples where id = v_couple.id;
        v_result := 'cancelled';
      else
        update public.couple_members set left_at = v_now where couple_id = v_couple.id;
        update public.couples set ended_at = v_now, ended_by = v_profile.id where id = v_couple.id;
        v_result := 'archived';
      end if;
    end if;
  end if;

  delete from public.join_attempts where user_id = v_profile.id;
  update public.profiles
     set display_name = '—', avatar_key = null, country_code = null, native_language = null, learning_language = null,
         timezone = 'UTC', deleted_at = v_now
   where id = v_profile.id;
  delete from auth.users where id = v_profile.id;
  return pg_catalog.jsonb_build_object('couple', v_result);
end;
$$;

revoke all on function public.delete_my_account()                 from public, anon, authenticated;
revoke all on function public.get_culture_results(uuid)           from public, anon, authenticated;
revoke all on function public.get_escape_state(uuid)              from public, anon, authenticated;
grant execute on function public.delete_my_account()              to authenticated;
grant execute on function public.get_culture_results(uuid)        to authenticated;
grant execute on function public.get_escape_state(uuid)           to authenticated;
