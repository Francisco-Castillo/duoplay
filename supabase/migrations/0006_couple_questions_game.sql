-- 0006: base de partidas (game_sessions, game_participants) y primer minijuego, "Preguntas de pareja"
-- (question_bank, session_questions, question_answers), con sus funciones. También actualiza get_progress.
-- Requiere 0001 a 0005. Ejecutar completa, una sola vez, en el SQL Editor (rol postgres).
--
-- Diseño: las tablas game_* son genéricas (sirven a todos los juegos y a ambos modos); las question_* son
-- propias de este juego, porque otros juegos tendrán contenido y puntuación distintos.
--
-- Reglas de "Preguntas de pareja" (modo asíncrono):
--   · Una partida tiene 5 preguntas. Cada persona responde cuando puede: sin turnos, sin vencimiento.
--   · Una respuesta no se modifica. La de la otra persona a una pregunta solo se ve DESPUÉS de haber
--     respondido uno mismo esa pregunta (lo impone la RLS, no la interfaz).
--   · Una sola partida en curso por pareja y juego. Cualquiera puede abandonarla, sin penalización.
--   · Al responder las dos personas todas las preguntas, la partida se completa y cada una recibe 20 XP.
--     Sin XP parcial. El XP se suma en get_progress (única fuente de verdad, igual que con los retos).
--   · Las reglas no dependen del idioma: la partida guarda ids de preguntas; cada persona las ve en el suyo.
--   · Una pareja archivada conserva sus partidas como historial de solo lectura.
--   · El modo simultáneo existe en el esquema pero todavía no se puede iniciar (llega con Realtime).

-- ---------------------------------------------------------------------------------------------
-- Tablas genéricas
-- ---------------------------------------------------------------------------------------------
create table public.game_sessions (
  id         uuid        primary key default gen_random_uuid(),
  couple_id  uuid        not null references public.couples (id),
  game_type  text        not null check (game_type ~ '^[a-z]+(-[a-z]+)*$'),
  mode       text        not null check (mode in ('async', 'simultaneous')),
  status     text        not null default 'in_progress' check (status in ('in_progress', 'completed', 'abandoned')),
  created_by uuid        not null references public.profiles (id),
  created_at timestamptz not null default now(),
  ended_at   timestamptz,
  constraint game_sessions_ended_with_status check ((status = 'in_progress') = (ended_at is null)),
  constraint game_sessions_id_couple_unique unique (id, couple_id)
);
-- Una sola partida en curso por pareja y juego.
create unique index game_sessions_one_open on public.game_sessions (couple_id, game_type) where status = 'in_progress';
create index game_sessions_recent on public.game_sessions (couple_id, created_at desc);

create table public.game_participants (
  session_id uuid not null,
  couple_id  uuid not null,
  user_id    uuid not null,
  xp_awarded int  not null default 0 check (xp_awarded >= 0),
  primary key (session_id, user_id),
  constraint game_participants_session_fk foreign key (session_id, couple_id) references public.game_sessions (id, couple_id),
  constraint game_participants_member_fk  foreign key (couple_id, user_id) references public.couple_members (couple_id, user_id)
);
create index game_participants_user on public.game_participants (user_id);

-- ---------------------------------------------------------------------------------------------
-- Tablas de "Preguntas de pareja"
-- ---------------------------------------------------------------------------------------------
create table public.question_bank (
  id         text        primary key check (id ~ '^q-[0-9]{3}$'),
  text_es    text        not null check (char_length(text_es) between 1 and 200),
  text_pl    text        not null check (char_length(text_pl) between 1 and 200),
  is_active  boolean     not null default true,
  created_at timestamptz not null default now()
);

create table public.session_questions (
  session_id  uuid     not null,
  couple_id   uuid     not null,
  position    smallint not null check (position >= 1),
  question_id text     not null references public.question_bank (id),
  primary key (session_id, position),
  constraint session_questions_unique_question unique (session_id, question_id),
  constraint session_questions_session_fk foreign key (session_id, couple_id) references public.game_sessions (id, couple_id)
);

create table public.question_answers (
  session_id  uuid        not null,
  couple_id   uuid        not null,
  position    smallint    not null,
  user_id     uuid        not null,
  answer      text        not null check (char_length(answer) between 1 and 500 and answer = btrim(answer)),
  answered_at timestamptz not null default now(),
  primary key (session_id, position, user_id),
  constraint question_answers_question_fk    foreign key (session_id, position) references public.session_questions (session_id, position),
  constraint question_answers_session_fk     foreign key (session_id, couple_id) references public.game_sessions (id, couple_id),
  -- Solo quienes juegan esa partida.
  constraint question_answers_participant_fk foreign key (session_id, user_id) references public.game_participants (session_id, user_id)
);
create index question_answers_user on public.question_answers (user_id);

-- ---------------------------------------------------------------------------------------------
-- Guardas de integridad (valen también para el rol postgres)
-- ---------------------------------------------------------------------------------------------
create function private.guard_game_session_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status <> 'in_progress' then
    raise exception 'Una partida siempre empieza en curso' using errcode = '55000';
  end if;
  if not exists (select 1 from public.couples where id = new.couple_id and activated_at is not null and ended_at is null) then
    raise exception 'Solo una pareja activa juega' using errcode = '55000';
  end if;
  return new;
end;
$$;

-- Una partida en curso solo pasa a completada o abandonada, una vez. "Preguntas de pareja" solo se
-- completa con todas las respuestas de las dos personas (red de seguridad frente a un error futuro).
create function private.guard_game_session_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.id is distinct from old.id or new.couple_id is distinct from old.couple_id or new.game_type is distinct from old.game_type
     or new.mode is distinct from old.mode or new.created_by is distinct from old.created_by or new.created_at is distinct from old.created_at then
    raise exception 'Columna inmutable de game_sessions' using errcode = '55000';
  end if;
  if old.status <> 'in_progress' then
    raise exception 'Una partida terminada es de solo lectura' using errcode = '55000';
  end if;
  if new.status = 'completed' and new.game_type = 'couple-questions' then
    if (select count(*) from public.question_answers where session_id = new.id)
       <> 2 * (select count(*) from public.session_questions where session_id = new.id)
       or not exists (select 1 from public.session_questions where session_id = new.id) then
      raise exception 'La partida no tiene todas las respuestas' using errcode = '55000';
    end if;
  end if;
  return new;
end;
$$;

-- El XP de un participante se fija una sola vez, y solo al completarse la partida.
create function private.guard_game_participant_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.session_id is distinct from old.session_id or new.couple_id is distinct from old.couple_id or new.user_id is distinct from old.user_id then
    raise exception 'Columna inmutable de game_participants' using errcode = '55000';
  end if;
  if old.xp_awarded <> 0 then
    raise exception 'El XP ya fue otorgado' using errcode = '55000';
  end if;
  if new.xp_awarded > 0 and not exists (select 1 from public.game_sessions where id = new.session_id and status = 'completed') then
    raise exception 'El XP solo se otorga al completar la partida' using errcode = '55000';
  end if;
  return new;
end;
$$;

-- Participantes, preguntas y respuestas solo se agregan a una partida en curso de una pareja activa.
create function private.guard_game_child_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.game_sessions s join public.couples c on c.id = s.couple_id
     where s.id = new.session_id and s.status = 'in_progress' and c.ended_at is null
  ) then
    raise exception 'La partida no está en curso' using errcode = '55000';
  end if;
  return new;
end;
$$;

create function private.guard_game_history()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'El historial de partidas no se modifica ni se elimina' using errcode = '55000';
end;
$$;

revoke all on function private.guard_game_session_insert()      from public, anon, authenticated;
revoke all on function private.guard_game_session_update()      from public, anon, authenticated;
revoke all on function private.guard_game_participant_update()  from public, anon, authenticated;
revoke all on function private.guard_game_child_insert()        from public, anon, authenticated;
revoke all on function private.guard_game_history()             from public, anon, authenticated;

create trigger game_sessions_guard_insert before insert on public.game_sessions
  for each row execute function private.guard_game_session_insert();
create trigger game_sessions_guard_update before update on public.game_sessions
  for each row execute function private.guard_game_session_update();
create trigger game_sessions_guard_delete before delete on public.game_sessions
  for each row execute function private.guard_game_history();
create trigger game_participants_guard_insert before insert on public.game_participants
  for each row execute function private.guard_game_child_insert();
create trigger game_participants_guard_update before update on public.game_participants
  for each row execute function private.guard_game_participant_update();
create trigger game_participants_guard_delete before delete on public.game_participants
  for each row execute function private.guard_game_history();
create trigger session_questions_guard_insert before insert on public.session_questions
  for each row execute function private.guard_game_child_insert();
create trigger session_questions_guard_update before update on public.session_questions
  for each row execute function private.guard_game_history();
create trigger session_questions_guard_delete before delete on public.session_questions
  for each row execute function private.guard_game_history();
create trigger question_answers_guard_insert before insert on public.question_answers
  for each row execute function private.guard_game_child_insert();
create trigger question_answers_guard_update before update on public.question_answers
  for each row execute function private.guard_game_history();
create trigger question_answers_guard_delete before delete on public.question_answers
  for each row execute function private.guard_game_history();

-- ---------------------------------------------------------------------------------------------
-- Privilegios y RLS: los clientes solo LEEN; toda escritura pasa por las funciones de abajo.
-- ---------------------------------------------------------------------------------------------
-- ¿Ya respondí yo esa pregunta? Es SECURITY DEFINER para leer question_answers sin pasar por su
-- propia política (evita la recursión). Solo comprueba; "quién soy" sale de auth.uid().
create function policy_helpers.has_answered(p_session_id uuid, p_position smallint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.question_answers
     where session_id = p_session_id and position = p_position and user_id = (select auth.uid())
  );
$$;
revoke all on function policy_helpers.has_answered(uuid, smallint) from public, anon, authenticated;
grant execute on function policy_helpers.has_answered(uuid, smallint) to authenticated;

alter table public.game_sessions     enable row level security;
alter table public.game_participants enable row level security;
alter table public.question_bank     enable row level security;
alter table public.session_questions enable row level security;
alter table public.question_answers  enable row level security;

revoke all on table public.game_sessions, public.game_participants, public.question_bank,
  public.session_questions, public.question_answers from anon, authenticated;
grant select on public.game_sessions, public.game_participants, public.question_bank,
  public.session_questions, public.question_answers to authenticated;

create policy game_sessions_select_member on public.game_sessions
  for select to authenticated using (policy_helpers.is_couple_member(couple_id));
create policy game_participants_select_member on public.game_participants
  for select to authenticated using (policy_helpers.is_couple_member(couple_id));
create policy question_bank_select_authenticated on public.question_bank
  for select to authenticated using (true);
create policy session_questions_select_member on public.session_questions
  for select to authenticated using (policy_helpers.is_couple_member(couple_id));
-- Las respuestas propias siempre; las de la otra persona, solo a una pregunta que ya respondí.
create policy question_answers_select_member on public.question_answers
  for select to authenticated
  using (policy_helpers.is_couple_member(couple_id)
         and (user_id = (select auth.uid()) or policy_helpers.has_answered(session_id, position)));

-- ---------------------------------------------------------------------------------------------
-- start_game_session: crea una partida en curso con las dos personas de la pareja activa.
-- Errores: not_authenticated, no_active_couple, unsupported_game, unsupported_mode, session_in_progress,
-- no_questions_available.
-- Las preguntas se eligen de forma determinista por pareja y número de partida, evitando las 20 usadas
-- más recientemente por esa pareja.
-- ---------------------------------------------------------------------------------------------
create function public.start_game_session(p_game_type text, p_mode text)
returns public.game_sessions
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_questions constant int := 5;
  v_profile public.profiles := private.lock_own_profile();
  v_couple  public.couples  := private.lock_active_couple(v_profile);
  v_session public.game_sessions;
  v_played  int;
  v_picked  text[];
begin
  if p_game_type is distinct from 'couple-questions' then
    raise exception 'unsupported_game' using errcode = '22023';
  end if;
  if p_mode is distinct from 'async' then
    raise exception 'unsupported_mode' using errcode = '22023';
  end if;
  if exists (select 1 from public.game_sessions where couple_id = v_couple.id and game_type = p_game_type and status = 'in_progress') then
    raise exception 'session_in_progress';
  end if;

  select count(*) into v_played from public.game_sessions where couple_id = v_couple.id and game_type = p_game_type;
  select pg_catalog.array_agg(q.id order by q.rank) into v_picked
    from (select qb.id,
                 pg_catalog.row_number() over (order by
                   (qb.id in (select sq.question_id from public.session_questions sq join public.game_sessions gs on gs.id = sq.session_id
                               where gs.couple_id = v_couple.id order by gs.created_at desc, sq.position limit 20)),
                   pg_catalog.md5(v_couple.id::text || v_played::text || qb.id)) as rank
            from public.question_bank qb where qb.is_active) q
   where q.rank <= c_questions;
  if coalesce(pg_catalog.cardinality(v_picked), 0) < c_questions then
    raise exception 'no_questions_available';
  end if;

  insert into public.game_sessions (couple_id, game_type, mode, created_by)
    values (v_couple.id, p_game_type, p_mode, v_profile.id) returning * into v_session;
  insert into public.game_participants (session_id, couple_id, user_id)
    select v_session.id, v_couple.id, m.user_id from public.couple_members m where m.couple_id = v_couple.id and m.left_at is null;
  insert into public.session_questions (session_id, couple_id, position, question_id)
    select v_session.id, v_couple.id, p.ord::smallint, p.qid from pg_catalog.unnest(v_picked) with ordinality as p (qid, ord);
  return v_session;
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- submit_answer: registra la respuesta de quien llama a una pregunta de la partida en curso. Si con ella
-- las dos personas terminan todas las preguntas, completa la partida y reparte el XP.
-- Devuelve {session_id, status}. Errores: not_authenticated, no_active_couple, invalid_answer,
-- session_not_open, question_not_found, already_answered.
-- ---------------------------------------------------------------------------------------------
create function public.submit_answer(p_session_id uuid, p_position smallint, p_answer text)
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
  if exists (select 1 from public.question_answers where session_id = v_session.id and position = p_position and user_id = v_profile.id) then
    raise exception 'already_answered';
  end if;

  insert into public.question_answers (session_id, couple_id, position, user_id, answer)
    values (v_session.id, v_couple.id, p_position, v_profile.id, v_answer);

  if (select count(*) from public.question_answers where session_id = v_session.id)
     = 2 * (select count(*) from public.session_questions where session_id = v_session.id) then
    update public.game_sessions set status = 'completed', ended_at = pg_catalog.clock_timestamp() where id = v_session.id;
    update public.game_participants set xp_awarded = c_reward where session_id = v_session.id;
    return pg_catalog.jsonb_build_object('session_id', v_session.id, 'status', 'completed');
  end if;
  return pg_catalog.jsonb_build_object('session_id', v_session.id, 'status', 'in_progress');
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- abandon_game_session: cierra una partida en curso sin XP ni penalización. Cualquiera de los dos.
-- Errores: not_authenticated, no_active_couple, session_not_open.
-- ---------------------------------------------------------------------------------------------
create function public.abandon_game_session(p_session_id uuid)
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
   where id = p_session_id and couple_id = v_couple.id and status = 'in_progress' for update;
  if not found then
    raise exception 'session_not_open';
  end if;
  update public.game_sessions set status = 'abandoned', ended_at = pg_catalog.clock_timestamp()
   where id = v_session.id returning * into v_session;
  return v_session;
end;
$$;

revoke all on function public.start_game_session(text, text)            from public, anon, authenticated;
revoke all on function public.submit_answer(uuid, smallint, text)       from public, anon, authenticated;
revoke all on function public.abandon_game_session(uuid)                from public, anon, authenticated;
grant execute on function public.start_game_session(text, text)         to authenticated;
grant execute on function public.submit_answer(uuid, smallint, text)    to authenticated;
grant execute on function public.abandon_game_session(uuid)             to authenticated;

-- ---------------------------------------------------------------------------------------------
-- get_progress (reemplaza la de 0005; conserva sus permisos): ahora suma también el XP de los juegos.
--   individual = retos completados + juegos de la persona (todas sus parejas, sin el bono de retos)
--   pareja     = retos de ambas + bonos + juegos de ambas (NULL si no hay pareja activa)
-- ---------------------------------------------------------------------------------------------
create or replace function public.get_progress()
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
    'my_xp',
      (select coalesce(sum(xp_awarded), 0) from public.challenge_completions where user_id = v_uid)
      + (select coalesce(sum(xp_awarded), 0) from public.game_participants where user_id = v_uid),
    'couple_xp', case when v_couple_id is null then null else
      (select coalesce(sum(xp_awarded), 0) from public.challenge_completions where couple_id = v_couple_id)
      + (select coalesce(sum(bonus_xp), 0) from public.couple_challenges where couple_id = v_couple_id)
      + (select coalesce(sum(xp_awarded), 0) from public.game_participants where couple_id = v_couple_id) end);
end;
$$;
