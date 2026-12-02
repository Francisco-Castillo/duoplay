-- 0010: tercer juego, "Escape room" cooperativo (game_type 'escape-room'), modo asíncrono. Amplía 0006–0009.
-- Requiere 0001 a 0009. Ejecutar completa, una sola vez, en el SQL Editor (rol postgres).
--
-- Cómo se juega:
--   1. Una persona inicia la sala con start_game_session('escape-room', 'async'). El servidor elige una sala
--      (la menos jugada por la pareja) con 5 acertijos que se resuelven EN ORDEN.
--   2. Cada acertijo tiene dos pistas: la pista A la ve quien ocupa el slot 1 de la pareja y la B quien ocupa el
--      slot 2. Nadie ve la pista de la otra persona hasta que el acertijo se resuelve: hay que contársela
--      (por las notas de la sala, o por fuera de la app).
--   3. Cualquiera de las dos puede intentar la respuesta (submit_escape_attempt, sin límite de intentos y sin
--      castigo por fallar), pedir la pista de ayuda (una por acertijo, la ven las dos) o revelar la solución
--      (reveal_escape_solution) para seguir adelante. Resolver o revelar avanza al acertijo siguiente.
--   4. Al terminar el último acertijo la partida se completa y cada una recibe 20 XP (igual que los otros
--      juegos, hayan resuelto o revelado).
--   · Las pistas y las respuestas aceptadas viven en tablas SIN permisos para clientes; solo get_escape_state las
--     entrega, y solo lo que a esa persona le corresponde ver.
--   · Las respuestas se comparan normalizadas: sin mayúsculas, acentos ni signos ("Empanada!" = "empanada").
--   · Modo simultáneo: no se admite todavía (start_game_session responde unsupported_mode).

-- ---------------------------------------------------------------------------------------------
-- Normalización de respuestas
-- ---------------------------------------------------------------------------------------------
create function private.normalize_answer(p_text text)
returns text
language sql
immutable
set search_path = ''
as $$
  select pg_catalog.regexp_replace(
           pg_catalog.translate(pg_catalog.lower(p_text), 'áàâäãéèêëíìîïóòôöõúùûüñçąćęłńśźż', 'aaaaaeeeeiiiiooooouuuuncacelnszz'),
           '[^a-z0-9]', '', 'g');
$$;
revoke all on function private.normalize_answer(text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------
-- Contenido (sin permisos para clientes: contiene pistas y respuestas)
-- ---------------------------------------------------------------------------------------------
create table public.escape_rooms (
  id         text        primary key check (id ~ '^r-[0-9]{2}$'),
  title_es   text        not null check (char_length(title_es) between 1 and 80),
  title_pl   text        not null check (char_length(title_pl) between 1 and 80),
  intro_es   text        not null check (char_length(intro_es) between 1 and 400),
  intro_pl   text        not null check (char_length(intro_pl) between 1 and 400),
  is_active  boolean     not null default true,
  created_at timestamptz not null default now()
);

create table public.escape_puzzles (
  room_id        text     not null references public.escape_rooms (id),
  position       smallint not null check (position >= 1),
  title_es       text     not null check (char_length(title_es) between 1 and 80),
  title_pl       text     not null check (char_length(title_pl) between 1 and 80),
  clue_a_es      text     not null check (char_length(clue_a_es) between 1 and 400),
  clue_a_pl      text     not null check (char_length(clue_a_pl) between 1 and 400),
  clue_b_es      text     not null check (char_length(clue_b_es) between 1 and 400),
  clue_b_pl      text     not null check (char_length(clue_b_pl) between 1 and 400),
  hint_es        text     not null check (char_length(hint_es) between 1 and 300),
  hint_pl        text     not null check (char_length(hint_pl) between 1 and 300),
  solution_es    text     not null check (char_length(solution_es) between 1 and 80),
  solution_pl    text     not null check (char_length(solution_pl) between 1 and 80),
  explanation_es text     not null check (char_length(explanation_es) between 1 and 400),
  explanation_pl text     not null check (char_length(explanation_pl) between 1 and 400),
  -- Respuestas aceptadas, siempre normalizadas (lo asegura el trigger de abajo).
  accepted       text[]   not null,
  primary key (room_id, position)
);

create function private.guard_escape_puzzle()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  select pg_catalog.array_agg(distinct private.normalize_answer(a)) into new.accepted from pg_catalog.unnest(new.accepted) as a;
  if new.accepted is null or '' = any (new.accepted) then
    raise exception 'Las respuestas aceptadas no pueden quedar vacías' using errcode = '22023';
  end if;
  return new;
end;
$$;
revoke all on function private.guard_escape_puzzle() from public, anon, authenticated;
create trigger escape_puzzles_guard before insert or update on public.escape_puzzles
  for each row execute function private.guard_escape_puzzle();

-- ---------------------------------------------------------------------------------------------
-- Estado de las partidas
-- ---------------------------------------------------------------------------------------------
create table public.escape_sessions (
  session_id uuid not null primary key,
  couple_id  uuid not null,
  room_id    text not null references public.escape_rooms (id),
  constraint escape_sessions_session_fk foreign key (session_id, couple_id) references public.game_sessions (id, couple_id)
);

-- Un acertijo terminado: resuelto por alguien o revelado por alguien. Siempre en orden, sin huecos.
create table public.escape_progress (
  session_id uuid        not null,
  couple_id  uuid        not null,
  position   smallint    not null check (position >= 1),
  solved_by  uuid        not null,
  via        text        not null check (via in ('solved', 'revealed')),
  created_at timestamptz not null default now(),
  primary key (session_id, position),
  constraint escape_progress_escape_fk      foreign key (session_id) references public.escape_sessions (session_id),
  constraint escape_progress_session_fk     foreign key (session_id, couple_id) references public.game_sessions (id, couple_id),
  constraint escape_progress_participant_fk foreign key (session_id, solved_by) references public.game_participants (session_id, user_id)
);

-- Pista de ayuda pedida (una por acertijo). El texto sale de escape_puzzles, no se copia.
create table public.escape_hints (
  session_id   uuid        not null,
  couple_id    uuid        not null,
  position     smallint    not null check (position >= 1),
  requested_by uuid        not null,
  created_at   timestamptz not null default now(),
  primary key (session_id, position),
  constraint escape_hints_escape_fk      foreign key (session_id) references public.escape_sessions (session_id),
  constraint escape_hints_session_fk     foreign key (session_id, couple_id) references public.game_sessions (id, couple_id),
  constraint escape_hints_participant_fk foreign key (session_id, requested_by) references public.game_participants (session_id, user_id)
);

create table public.escape_attempts (
  id         bigint      generated always as identity primary key,
  session_id uuid        not null,
  couple_id  uuid        not null,
  position   smallint    not null check (position >= 1),
  user_id    uuid        not null,
  attempt    text        not null check (char_length(attempt) between 1 and 60 and attempt = btrim(attempt)),
  is_correct boolean     not null,
  created_at timestamptz not null default now(),
  constraint escape_attempts_escape_fk      foreign key (session_id) references public.escape_sessions (session_id),
  constraint escape_attempts_session_fk     foreign key (session_id, couple_id) references public.game_sessions (id, couple_id),
  constraint escape_attempts_participant_fk foreign key (session_id, user_id) references public.game_participants (session_id, user_id)
);
create index escape_attempts_session on public.escape_attempts (session_id, id);

create table public.escape_notes (
  id         bigint      generated always as identity primary key,
  session_id uuid        not null,
  couple_id  uuid        not null,
  user_id    uuid        not null,
  body       text        not null check (char_length(body) between 1 and 200 and body = btrim(body)),
  created_at timestamptz not null default now(),
  constraint escape_notes_escape_fk      foreign key (session_id) references public.escape_sessions (session_id),
  constraint escape_notes_session_fk     foreign key (session_id, couple_id) references public.game_sessions (id, couple_id),
  constraint escape_notes_participant_fk foreign key (session_id, user_id) references public.game_participants (session_id, user_id)
);
create index escape_notes_session on public.escape_notes (session_id, id);

-- ---------------------------------------------------------------------------------------------
-- Guardas de integridad (valen también para el rol postgres)
-- ---------------------------------------------------------------------------------------------
-- La fila de escape_sessions solo existe para partidas de 'escape-room'.
create function private.guard_escape_session_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.game_sessions where id = new.session_id and game_type = 'escape-room') then
    raise exception 'Solo una partida de escape room tiene sala' using errcode = '55000';
  end if;
  if not exists (select 1 from public.escape_rooms where id = new.room_id and is_active) then
    raise exception 'La sala no está disponible' using errcode = '55000';
  end if;
  return new;
end;
$$;

-- Progreso, pistas y intentos solo se refieren al acertijo vigente: el siguiente al último terminado.
create function private.guard_escape_current_position()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_total int;
begin
  select count(*) into v_total from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = new.session_id;
  if new.position is distinct from (select count(*) + 1 from public.escape_progress where session_id = new.session_id)
     or new.position > v_total then
    raise exception 'Ese no es el acertijo vigente' using errcode = '55000';
  end if;
  return new;
end;
$$;

revoke all on function private.guard_escape_session_insert()    from public, anon, authenticated;
revoke all on function private.guard_escape_current_position()  from public, anon, authenticated;

create trigger escape_sessions_guard_insert before insert on public.escape_sessions
  for each row execute function private.guard_escape_session_insert();
create trigger escape_sessions_guard_child before insert on public.escape_sessions
  for each row execute function private.guard_game_child_insert();
create trigger escape_sessions_guard_update before update on public.escape_sessions
  for each row execute function private.guard_game_history();
create trigger escape_sessions_guard_delete before delete on public.escape_sessions
  for each row execute function private.guard_game_history();

create trigger escape_progress_guard_child before insert on public.escape_progress
  for each row execute function private.guard_game_child_insert();
create trigger escape_progress_guard_position before insert on public.escape_progress
  for each row execute function private.guard_escape_current_position();
create trigger escape_progress_guard_update before update on public.escape_progress
  for each row execute function private.guard_game_history();
create trigger escape_progress_guard_delete before delete on public.escape_progress
  for each row execute function private.guard_game_history();

create trigger escape_hints_guard_child before insert on public.escape_hints
  for each row execute function private.guard_game_child_insert();
create trigger escape_hints_guard_position before insert on public.escape_hints
  for each row execute function private.guard_escape_current_position();
create trigger escape_hints_guard_update before update on public.escape_hints
  for each row execute function private.guard_game_history();
create trigger escape_hints_guard_delete before delete on public.escape_hints
  for each row execute function private.guard_game_history();

create trigger escape_attempts_guard_child before insert on public.escape_attempts
  for each row execute function private.guard_game_child_insert();
create trigger escape_attempts_guard_position before insert on public.escape_attempts
  for each row execute function private.guard_escape_current_position();
create trigger escape_attempts_guard_update before update on public.escape_attempts
  for each row execute function private.guard_game_history();
create trigger escape_attempts_guard_delete before delete on public.escape_attempts
  for each row execute function private.guard_game_history();

create trigger escape_notes_guard_child before insert on public.escape_notes
  for each row execute function private.guard_game_child_insert();
create trigger escape_notes_guard_update before update on public.escape_notes
  for each row execute function private.guard_game_history();
create trigger escape_notes_guard_delete before delete on public.escape_notes
  for each row execute function private.guard_game_history();

-- Transiciones de game_sessions (reemplaza la de 0008): la partida de 'escape-room' solo se completa con todos sus
-- acertijos terminados. El resto de las reglas no cambia.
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
  elsif old.status = 'in_progress' and new.status = 'completed' and new.game_type = 'escape-room' then
    if new.current_round is distinct from old.current_round or new.started_at is distinct from old.started_at
       or (select count(*) from public.escape_progress where session_id = new.id)
          <> (select count(*) from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = new.id)
       or not exists (select 1 from public.escape_progress where session_id = new.id) then
      raise exception 'La sala no tiene todos los acertijos terminados' using errcode = '55000';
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
-- Privilegios y RLS: los clientes solo LEEN el estado de la partida; el contenido (salas, acertijos) no es legible.
-- ---------------------------------------------------------------------------------------------
alter table public.escape_rooms    enable row level security;
alter table public.escape_puzzles  enable row level security;
alter table public.escape_sessions enable row level security;
alter table public.escape_progress enable row level security;
alter table public.escape_hints    enable row level security;
alter table public.escape_attempts enable row level security;
alter table public.escape_notes    enable row level security;

revoke all on table public.escape_rooms, public.escape_puzzles, public.escape_sessions, public.escape_progress,
  public.escape_hints, public.escape_attempts, public.escape_notes from anon, authenticated;
grant select on public.escape_sessions, public.escape_progress, public.escape_hints, public.escape_attempts,
  public.escape_notes to authenticated;

create policy escape_sessions_select_member on public.escape_sessions
  for select to authenticated using (policy_helpers.is_couple_member(couple_id));
create policy escape_progress_select_member on public.escape_progress
  for select to authenticated using (policy_helpers.is_couple_member(couple_id));
create policy escape_hints_select_member on public.escape_hints
  for select to authenticated using (policy_helpers.is_couple_member(couple_id));
create policy escape_attempts_select_member on public.escape_attempts
  for select to authenticated using (policy_helpers.is_couple_member(couple_id));
create policy escape_notes_select_member on public.escape_notes
  for select to authenticated using (policy_helpers.is_couple_member(couple_id));

-- ---------------------------------------------------------------------------------------------
-- Funciones internas
-- ---------------------------------------------------------------------------------------------
-- Sala para una partida nueva: la menos jugada por la pareja; a igualdad, un orden estable por pareja y número de partida.
create function private.pick_room(p_couple public.couples)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_played int;
  v_room text;
begin
  select count(*) into v_played from public.game_sessions where couple_id = p_couple.id and game_type = 'escape-room';
  select r.id into v_room
    from public.escape_rooms r
   where r.is_active and exists (select 1 from public.escape_puzzles p where p.room_id = r.id)
   order by (select count(*) from public.escape_sessions e where e.couple_id = p_couple.id and e.room_id = r.id),
            pg_catalog.md5(p_couple.id::text || v_played::text || r.id)
   limit 1;
  if v_room is null then
    raise exception 'no_rooms_available';
  end if;
  return v_room;
end;
$$;

-- Completa la partida si ya no quedan acertijos; entrega el XP a las dos personas. Devuelve si completó.
create function private.complete_escape_if_done(p_session_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_reward constant int := 20;
begin
  if (select count(*) from public.escape_progress where session_id = p_session_id)
     < (select count(*) from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = p_session_id) then
    return false;
  end if;
  update public.game_sessions set status = 'completed', ended_at = pg_catalog.clock_timestamp() where id = p_session_id;
  update public.game_participants set xp_awarded = c_reward where session_id = p_session_id;
  return true;
end;
$$;

-- Partida de escape room abierta de la pareja, bloqueada. Error: session_not_open.
create function private.lock_open_escape_session(p_session_id uuid, p_couple_id uuid)
returns public.game_sessions
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.game_sessions;
begin
  select * into v_session from public.game_sessions
   where id = p_session_id and couple_id = p_couple_id and game_type = 'escape-room' and status = 'in_progress'
   for update;
  if not found then
    raise exception 'session_not_open';
  end if;
  return v_session;
end;
$$;

revoke all on function private.pick_room(public.couples)                   from public, anon, authenticated;
revoke all on function private.complete_escape_if_done(uuid)               from public, anon, authenticated;
revoke all on function private.lock_open_escape_session(uuid, uuid)        from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------
-- start_game_session (reemplaza la de 0008): ahora acepta también 'escape-room' (solo asíncrona, sin límite de tiempo).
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
  if p_mode is null or p_mode not in ('async', 'simultaneous') or (p_game_type = 'escape-room' and p_mode <> 'async') then
    raise exception 'unsupported_mode' using errcode = '22023';
  end if;
  if (p_mode = 'async' and p_time_limit_seconds is not null)
     or (p_time_limit_seconds is not null and p_time_limit_seconds not between 15 and 600) then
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
-- get_escape_state: todo lo que la pantalla necesita, sin entregar nada que a esa persona no le corresponda.
--   {session, room, total, solved, my_slot, puzzles[], attempts[], notes[]}
-- puzzles: los terminados (con las dos pistas, la solución y la explicación) y, si la partida sigue en curso, el
-- vigente con SOLO la pista propia (y la ayuda si alguien la pidió). Los acertijos futuros no se envían.
-- Errores: not_authenticated, session_not_found (no existe, no es de escape room o no es de tu pareja).
-- Solo lectura; sirve también al historial de parejas archivadas.
-- ---------------------------------------------------------------------------------------------
create function public.get_escape_state(p_session_id uuid)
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
  v_limit := case when v_session.status = 'in_progress' then v_solved + 1 else v_solved end;

  return pg_catalog.jsonb_build_object(
    'session', pg_catalog.jsonb_build_object('id', v_session.id, 'status', v_session.status, 'mode', v_session.mode,
                                             'created_at', v_session.created_at, 'ended_at', v_session.ended_at),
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
-- submit_escape_attempt: intenta resolver el acertijo vigente. Sin límite de intentos ni castigo.
-- Devuelve {correct, status, position}. Errores: not_authenticated, no_active_couple, session_not_open,
-- wrong_puzzle (ese acertijo ya no es el vigente), invalid_answer (vacía, demasiado larga o sin letras ni números).
-- ---------------------------------------------------------------------------------------------
create function public.submit_escape_attempt(p_session_id uuid, p_position smallint, p_answer text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.profiles := private.lock_own_profile();
  v_couple  public.couples  := private.lock_active_couple(v_profile);
  v_session public.game_sessions := private.lock_open_escape_session(p_session_id, v_couple.id);
  v_answer  text := pg_catalog.btrim(coalesce(p_answer, ''));
  v_room    text;
  v_correct boolean;
  v_done    boolean := false;
begin
  if char_length(v_answer) not between 1 and 60 or private.normalize_answer(v_answer) = '' then
    raise exception 'invalid_answer' using errcode = '22023';
  end if;
  if p_position is distinct from ((select count(*) from public.escape_progress where session_id = v_session.id) + 1)::smallint then
    raise exception 'wrong_puzzle';
  end if;
  select e.room_id into v_room from public.escape_sessions e where e.session_id = v_session.id;
  select private.normalize_answer(v_answer) = any (p.accepted) into v_correct
    from public.escape_puzzles p where p.room_id = v_room and p.position = p_position;
  if v_correct is null then
    raise exception 'wrong_puzzle';
  end if;

  insert into public.escape_attempts (session_id, couple_id, position, user_id, attempt, is_correct)
    values (v_session.id, v_couple.id, p_position, v_profile.id, v_answer, v_correct);
  if v_correct then
    insert into public.escape_progress (session_id, couple_id, position, solved_by, via)
      values (v_session.id, v_couple.id, p_position, v_profile.id, 'solved');
    v_done := private.complete_escape_if_done(v_session.id);
  end if;
  return pg_catalog.jsonb_build_object('correct', v_correct, 'position', p_position,
                                       'status', case when v_done then 'completed' else 'in_progress' end);
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- request_escape_hint: pide la ayuda del acertijo vigente (la ven las dos). Idempotente.
-- Devuelve {position, status}. Errores: no_active_couple, session_not_open, wrong_puzzle.
-- ---------------------------------------------------------------------------------------------
create function public.request_escape_hint(p_session_id uuid, p_position smallint)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.profiles := private.lock_own_profile();
  v_couple  public.couples  := private.lock_active_couple(v_profile);
  v_session public.game_sessions := private.lock_open_escape_session(p_session_id, v_couple.id);
begin
  if p_position is distinct from ((select count(*) from public.escape_progress where session_id = v_session.id) + 1)::smallint then
    raise exception 'wrong_puzzle';
  end if;
  insert into public.escape_hints (session_id, couple_id, position, requested_by)
    values (v_session.id, v_couple.id, p_position, v_profile.id)
    on conflict (session_id, position) do nothing;
  return pg_catalog.jsonb_build_object('position', p_position, 'status', 'in_progress');
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- reveal_escape_solution: revela la solución del acertijo vigente y pasa al siguiente (sin castigo).
-- Devuelve {position, status}. Errores: no_active_couple, session_not_open, wrong_puzzle.
-- ---------------------------------------------------------------------------------------------
create function public.reveal_escape_solution(p_session_id uuid, p_position smallint)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.profiles := private.lock_own_profile();
  v_couple  public.couples  := private.lock_active_couple(v_profile);
  v_session public.game_sessions := private.lock_open_escape_session(p_session_id, v_couple.id);
  v_done    boolean;
begin
  if p_position is distinct from ((select count(*) from public.escape_progress where session_id = v_session.id) + 1)::smallint then
    raise exception 'wrong_puzzle';
  end if;
  if not exists (select 1 from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id
                  where e.session_id = v_session.id and p.position = p_position) then
    raise exception 'wrong_puzzle';
  end if;
  insert into public.escape_progress (session_id, couple_id, position, solved_by, via)
    values (v_session.id, v_couple.id, p_position, v_profile.id, 'revealed');
  v_done := private.complete_escape_if_done(v_session.id);
  return pg_catalog.jsonb_build_object('position', p_position, 'status', case when v_done then 'completed' else 'in_progress' end);
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- send_escape_note: nota breve para la otra persona (hasta 50 por partida, 200 caracteres cada una).
-- Devuelve {id}. Errores: no_active_couple, session_not_open, invalid_note, too_many_notes.
-- ---------------------------------------------------------------------------------------------
create function public.send_escape_note(p_session_id uuid, p_body text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_max_notes constant int := 50;
  v_profile public.profiles := private.lock_own_profile();
  v_couple  public.couples  := private.lock_active_couple(v_profile);
  v_session public.game_sessions := private.lock_open_escape_session(p_session_id, v_couple.id);
  v_body    text := pg_catalog.btrim(coalesce(p_body, ''));
  v_id      bigint;
begin
  if char_length(v_body) not between 1 and 200 then
    raise exception 'invalid_note' using errcode = '22023';
  end if;
  if (select count(*) from public.escape_notes where session_id = v_session.id) >= c_max_notes then
    raise exception 'too_many_notes';
  end if;
  insert into public.escape_notes (session_id, couple_id, user_id, body)
    values (v_session.id, v_couple.id, v_profile.id, v_body) returning id into v_id;
  return pg_catalog.jsonb_build_object('id', v_id);
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- Permisos de las funciones públicas
-- ---------------------------------------------------------------------------------------------
revoke all on function public.start_game_session(text, text, int)            from public, anon, authenticated;
revoke all on function public.get_escape_state(uuid)                         from public, anon, authenticated;
revoke all on function public.submit_escape_attempt(uuid, smallint, text)    from public, anon, authenticated;
revoke all on function public.request_escape_hint(uuid, smallint)            from public, anon, authenticated;
revoke all on function public.reveal_escape_solution(uuid, smallint)         from public, anon, authenticated;
revoke all on function public.send_escape_note(uuid, text)                   from public, anon, authenticated;
grant execute on function public.start_game_session(text, text, int)         to authenticated;
grant execute on function public.get_escape_state(uuid)                      to authenticated;
grant execute on function public.submit_escape_attempt(uuid, smallint, text) to authenticated;
grant execute on function public.request_escape_hint(uuid, smallint)         to authenticated;
grant execute on function public.reveal_escape_solution(uuid, smallint)      to authenticated;
grant execute on function public.send_escape_note(uuid, text)                to authenticated;

-- ---------------------------------------------------------------------------------------------
-- Realtime (condicional, como en 0007): los cambios de la sala llegan a la otra persona.
-- ---------------------------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.escape_progress, public.escape_hints, public.escape_attempts, public.escape_notes;
  end if;
end
$$;
