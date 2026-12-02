-- 0008: segundo juego, "Cultura" (culture-quiz): preguntas de opción múltiple sobre los países de la pareja.
-- Requiere 0001 a 0007. Ejecutar completa, una sola vez, en el SQL Editor (rol postgres).
--
-- Diseño: reutiliza las tablas de preguntas (question_bank, session_questions, question_answers) y todo el ciclo de
-- vida de las partidas (modos asíncrono y simultáneo, XP, abandono, Realtime). Lo nuevo:
--   · question_bank gana game_type, kind (open | choice) y country_code (de qué país trata la pregunta).
--   · question_options: las 4 opciones de cada pregunta de opción múltiple (es y pl).
--   · question_keys: la respuesta correcta y su explicación. PRIVADA: ningún cliente la lee; solo la entrega
--     get_culture_results, y únicamente de las preguntas que esa persona ya puede ver resueltas.
--   · La respuesta de una pregunta de opción múltiple se guarda como el número de la opción ("1" a "4").
--
-- Reglas:
--   · 5 preguntas por partida. Parejas internacionales: se alternan los países de ambas personas; nacionales:
--     solo su país. Si faltan preguntas de esos países se completa con otros. Se evitan las 20 más recientes.
--   · Asíncrona: la respuesta correcta se ve al responder esa pregunta. Simultánea: al cerrar la ronda.
--     Con la partida completada se ven todas.
--   · XP: 20 por persona al completar, igual que "Preguntas de pareja". No hay XP por acierto.

-- ---------------------------------------------------------------------------------------------
-- question_bank: tipo de juego, formato y país
-- ---------------------------------------------------------------------------------------------
alter table public.question_bank drop constraint question_bank_id_check;
alter table public.question_bank add constraint question_bank_id_check check (id ~ '^[qc]-[0-9]{3}$');
alter table public.question_bank
  add column game_type   text not null default 'couple-questions' check (game_type in ('couple-questions', 'culture-quiz')),
  add column kind        text not null default 'open'             check (kind in ('open', 'choice')),
  add column country_code text references public.countries (code);
alter table public.question_bank add constraint question_bank_shape check (
  (game_type = 'couple-questions' and kind = 'open' and country_code is null)
  or (game_type = 'culture-quiz' and kind = 'choice')
);
alter table public.question_bank add constraint question_bank_id_prefix check (
  (game_type = 'couple-questions') = (id like 'q-%')
);

create table public.question_options (
  question_id text     not null references public.question_bank (id),
  position    smallint not null check (position between 1 and 4),
  text_es     text     not null check (char_length(text_es) between 1 and 120),
  text_pl     text     not null check (char_length(text_pl) between 1 and 120),
  primary key (question_id, position)
);

create table public.question_keys (
  question_id      text     primary key references public.question_bank (id),
  correct_position smallint not null check (correct_position between 1 and 4),
  explanation_es   text     not null check (char_length(explanation_es) between 1 and 300),
  explanation_pl   text     not null check (char_length(explanation_pl) between 1 and 300)
);

alter table public.question_options enable row level security;
alter table public.question_keys    enable row level security;
revoke all on table public.question_options, public.question_keys from anon, authenticated;
grant select on public.question_options to authenticated;   -- question_keys: ningún permiso a clientes
create policy question_options_select_authenticated on public.question_options
  for select to authenticated using (true);

-- ---------------------------------------------------------------------------------------------
-- Selección de preguntas (reemplaza la de 0007): "Preguntas de pareja" igual que antes; "Cultura" según los
-- países de las dos personas.
-- ---------------------------------------------------------------------------------------------
create or replace function private.pick_questions(p_couple public.couples, p_game_type text)
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  c_questions constant int := 5;
  v_played int;
  v_countries text[];
  v_picked text[];
begin
  select count(*) into v_played from public.game_sessions where couple_id = p_couple.id and game_type = p_game_type;
  select coalesce(pg_catalog.array_agg(distinct pr.country_code), '{}') into v_countries
    from public.couple_members m join public.profiles pr on pr.id = m.user_id
   where m.couple_id = p_couple.id and m.left_at is null and pr.country_code is not null;

  -- Orden: primero los países de la pareja; dentro de cada país lo menos jugado y luego un orden estable por
  -- pareja y número de partida. Ordenar por la posición dentro de cada país alterna los países.
  select pg_catalog.array_agg(q.id order by q.foreign_country, q.rank_in_country, q.tiebreak) into v_picked
    from (select r.id, r.foreign_country, r.tiebreak,
                 pg_catalog.row_number() over (partition by r.country_code order by r.recent, r.tiebreak) as rank_in_country
            from (select qb.id, qb.country_code,
                         (qb.country_code is not null and not (qb.country_code = any (v_countries))) as foreign_country,
                         (qb.id in (select sq.question_id from public.session_questions sq join public.game_sessions gs on gs.id = sq.session_id
                                     where gs.couple_id = p_couple.id and gs.game_type = p_game_type
                                     order by gs.created_at desc, sq.position limit 20)) as recent,
                         pg_catalog.md5(p_couple.id::text || v_played::text || qb.id) as tiebreak
                    from public.question_bank qb
                   where qb.is_active and qb.game_type = p_game_type) r) q;
  if coalesce(pg_catalog.cardinality(v_picked), 0) < c_questions then
    raise exception 'no_questions_available';
  end if;
  v_picked := v_picked[1:c_questions];
  return v_picked;
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- Guarda de respuestas (reemplaza la de 0007): además, en preguntas de opción múltiple la respuesta debe ser
-- una de sus opciones.
-- ---------------------------------------------------------------------------------------------
create or replace function private.guard_answer_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.game_sessions;
  v_question_id text;
begin
  select s.* into v_session from public.game_sessions s join public.couples c on c.id = s.couple_id
   where s.id = new.session_id and s.status = 'in_progress' and c.ended_at is null;
  if not found then
    raise exception 'La partida no está en curso' using errcode = '55000';
  end if;
  if v_session.mode = 'simultaneous' and new.position is distinct from v_session.current_round then
    raise exception 'Solo se responde la pregunta de la ronda actual' using errcode = '55000';
  end if;
  select qb.id into v_question_id
    from public.session_questions sq join public.question_bank qb on qb.id = sq.question_id
   where sq.session_id = new.session_id and sq.position = new.position and qb.kind = 'choice';
  if v_question_id is not null
     and not exists (select 1 from public.question_options o where o.question_id = v_question_id and o.position::text = new.answer) then
    raise exception 'La respuesta no es una opción de la pregunta' using errcode = '55000';
  end if;
  return new;
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- Guarda de transiciones de game_sessions (reemplaza la de 0007): la condición para completar una partida
-- (todas las respuestas, o todas las rondas) valía solo para 'couple-questions'; ahora vale para todos los juegos.
-- ---------------------------------------------------------------------------------------------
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
  elsif old.status = 'in_progress' and new.status = 'completed' then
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

-- ---------------------------------------------------------------------------------------------
-- start_game_session (reemplaza la de 0007): ahora acepta también 'culture-quiz'.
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
begin
  if p_game_type is null or p_game_type not in ('couple-questions', 'culture-quiz') then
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
  insert into public.game_participants (session_id, couple_id, user_id, ready_for)
    select v_session.id, v_couple.id, m.user_id, case when p_mode = 'simultaneous' and m.user_id = v_profile.id then 1 else 0 end
      from public.couple_members m where m.couple_id = v_couple.id and m.left_at is null;
  insert into public.session_questions (session_id, couple_id, position, question_id)
    select v_session.id, v_couple.id, p.ord::smallint, p.qid from pg_catalog.unnest(v_picked) with ordinality as p (qid, ord);
  return v_session;
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- submit_answer (reemplaza la de 0007): sirve a los dos juegos. En "Cultura" la respuesta es el número de una de
-- las opciones. Nuevo error: invalid_option.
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
  v_question_id text;
begin
  if pg_catalog.char_length(v_answer) not between 1 and 500 then
    raise exception 'invalid_answer' using errcode = '22023';
  end if;

  select * into v_session from public.game_sessions
   where id = p_session_id and couple_id = v_couple.id and status = 'in_progress'
   for update;
  if not found then
    raise exception 'session_not_open';
  end if;
  select sq.question_id into v_question_id from public.session_questions sq where sq.session_id = v_session.id and sq.position = p_position;
  if v_question_id is null then
    raise exception 'question_not_found';
  end if;
  if exists (select 1 from public.question_bank where id = v_question_id and kind = 'choice')
     and not exists (select 1 from public.question_options o where o.question_id = v_question_id and o.position::text = v_answer) then
    raise exception 'invalid_option' using errcode = '22023';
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
-- get_culture_results: las respuestas correctas de una partida de "Cultura", SOLO de las preguntas ya resueltas
-- para quien pregunta:
--   · asíncrona: las que esa persona ya respondió; completada: todas.
--   · simultánea: las rondas cerradas o pasadas; completada: todas.
-- Devuelve {questions: [{position, correct_position, explanation_es, explanation_pl, correct_user_ids}],
-- correct_total, answers_total}. Los totales cuentan lo que las dos personas respondieron en esas preguntas.
-- Errores: not_authenticated, session_not_found (no existe, no es de "Cultura" o no es de tu pareja).
-- Solo lectura: no modifica nada y sirve también a parejas archivadas (historial).
-- ---------------------------------------------------------------------------------------------
create function public.get_culture_results(p_session_id uuid)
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
  if v_uid is null then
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

revoke all on function private.pick_questions(public.couples, text)                       from public, anon, authenticated;
revoke all on function public.start_game_session(text, text, int)                          from public, anon, authenticated;
revoke all on function public.submit_answer(uuid, smallint, text)                          from public, anon, authenticated;
revoke all on function public.get_culture_results(uuid)                                    from public, anon, authenticated;
grant execute on function public.start_game_session(text, text, int) to authenticated;
grant execute on function public.submit_answer(uuid, smallint, text) to authenticated;
grant execute on function public.get_culture_results(uuid)           to authenticated;
