#!/usr/bin/env bash
# Pruebas de CONCURRENCIA de las funciones de parejas, con sesiones reales y simultáneas.
#
# SOLO PARA UN POSTGRESQL LOCAL DESCARTABLE (no se ejecuta en Supabase): crea su propia base de datos,
# aplica un stub mínimo de Supabase (roles y auth.uid()) y las migraciones, y la elimina al terminar.
#
# Uso:  PGHOST=127.0.0.1 PGPORT=5544 PGUSER=postgres ./run.sh
# Requiere psql y un usuario con permiso para crear bases de datos.
#
# Cada escenario lanza varias sesiones que esperan en una barrera (bloqueo consultivo) y arrancan a la vez,
# de modo que compiten de verdad por las mismas filas. Se comprueba el estado final y que ninguna
# transacción falle de forma inesperada (p. ej. por el trigger diferido de consistencia).
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$HERE/../.."
DB="dp_concurrency_$$"
export PGOPTIONS='-c lc_messages=C'
PSQL=(psql -X -q -At -v ON_ERROR_STOP=1)
TMP="$(mktemp -d)"
FAILS=0

cleanup() { "${PSQL[@]}" -d postgres -c "drop database if exists $DB" >/dev/null 2>&1; rm -rf "$TMP"; }
trap cleanup EXIT

sql() { "${PSQL[@]}" -d "$DB" -c "$1"; }
check() { # nombre, esperado, obtenido
  if [ "$2" == "$3" ]; then echo "  ok  $1"; else echo "  FALLÓ  $1 | esperado: $2 | obtenido: $3"; FAILS=$((FAILS + 1)); fi
}
uuid() { cat /proc/sys/kernel/random/uuid; }
new_user() { # devuelve el id de un usuario con perfil completo
  local id; id="$(uuid)"
  sql "insert into auth.users (id, aud, role, email, raw_user_meta_data) values ('$id', 'authenticated', 'authenticated', '$id@example.invalid', '{\"display_name\":\"u\"}');
       update public.profiles set country_code = 'AR', native_language = 'es' where id = '$id'" >/dev/null
  echo "$id"
}
# Una llamada como una persona, en su propia transacción y sesión. Devuelve el resultado de la llamada.
call_once() { # uid, expresión SQL
  "${PSQL[@]}" -d "$DB" <<SQL 2>&1 | grep -E '^(RES:|ERROR)' | sed 's/^RES://'
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '$1', true) \\g /dev/null
select 'RES:' || ($2);
commit;
SQL
}
# Lanza una llamada que espera en la barrera K y mantiene la transacción abierta HOLD segundos tras la llamada.
call_after_barrier() { # uid, expresión, clave de barrera, hold, archivo de salida
  "${PSQL[@]}" -d "$DB" > "$5" 2>&1 <<SQL &
begin;
select pg_advisory_lock_shared($3) \\g /dev/null
set local role authenticated;
select set_config('request.jwt.claim.sub', '$1', true) \\g /dev/null
select 'RES:' || ($2);
select pg_sleep($4) \\g /dev/null
commit;
SQL
}
barrier() { # clave: la mantiene cerrada 1 s y la abre
  "${PSQL[@]}" -d "$DB" -c "select pg_advisory_lock($1); select pg_sleep(1); select pg_advisory_unlock($1)" >/dev/null 2>&1 &
  BARRIER_PID=$!
  sleep 0.4
}
result() { grep -E '^(RES:|ERROR)' "$1" | sed 's/^RES://' | tr '\n' ' ' | sed 's/ $//'; }

echo "Preparando base de datos local $DB ..."
"${PSQL[@]}" -d postgres -c "create database $DB" || exit 1
"${PSQL[@]}" -d "$DB" -f "$HERE/supabase_stub.sql" >/dev/null 2>&1   # los roles pueden existir ya en el clúster
for f in "$ROOT"/migrations/*.sql "$ROOT"/seed/0001_catalogs.sql "$ROOT"/seed/0002_challenges.sql "$ROOT"/seed/0003_question_bank.sql "$ROOT"/seed/0004_culture_questions.sql "$ROOT"/seed/0005_achievements.sql "$ROOT"/seed/0006_escape_rooms.sql; do "${PSQL[@]}" -d "$DB" -f "$f" >/dev/null || { echo "falló $f"; exit 1; }; done
KEY=1000

# ------------------------------------------------------------------------------------------------
echo; echo "[1] Dos personas usan el MISMO código a la vez (15 repeticiones, con y sin transacción larga)"
wins_ok=0
for i in $(seq 1 15); do
  creator="$(new_user)"; j1="$(new_user)"; j2="$(new_user)"
  call_once "$creator" "(select invite_code from public.create_couple('national', 'UTC'))" >/dev/null
  code="$(sql "select invite_code from public.couples where created_by = '$creator'")"
  KEY=$((KEY + 1)); hold=$([ $((i % 2)) -eq 0 ] && echo 0.4 || echo 0)
  barrier $KEY
  call_after_barrier "$j1" "public.join_couple('$code')::text" $KEY $hold "$TMP/a"
  call_after_barrier "$j2" "public.join_couple('$code')::text" $KEY $hold "$TMP/b"
  wait
  oks="$(cat "$TMP/a" "$TMP/b" | grep -c '"ok": true')"
  invalids="$(cat "$TMP/a" "$TMP/b" | grep -c '"reason": "invalid_code"')"
  members="$(sql "select count(*) from public.couple_members m join public.couples c on c.id = m.couple_id where c.created_by = '$creator'")"
  state="$(sql "select (activated_at is not null)::text || (invite_code is null)::text from public.couples where created_by = '$creator'")"
  [ "$oks|$invalids|$members|$state" == "1|1|2|truetrue" ] && wins_ok=$((wins_ok + 1)) || echo "    repetición $i: ok=$oks invalid=$invalids miembros=$members estado=$state"
done
check "en las 15 repeticiones entró exactamente una persona y la otra recibió invalid_code" 15 "$wins_ok"

# ------------------------------------------------------------------------------------------------
echo; echo "[2] La misma persona crea dos parejas a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  u="$(new_user)"; KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$u" "(select id::text from public.create_couple('national', 'UTC'))" $KEY 0.3 "$TMP/a"
  call_after_barrier "$u" "(select id::text from public.create_couple('international', 'UTC'))" $KEY 0.3 "$TMP/b"
  wait
  couples="$(sql "select count(*) from public.couples where created_by = '$u'")"
  current="$(sql "select count(*) from public.couple_members where user_id = '$u' and left_at is null")"
  already="$(cat "$TMP/a" "$TMP/b" | grep -c 'already_in_couple')"
  [ "$couples|$current|$already" == "1|1|1" ] && good=$((good + 1)) || echo "    repetición $i: parejas=$couples vigentes=$current already=$already"
done
check "siempre una sola pareja creada y la otra sesión recibió already_in_couple" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[3] La misma persona se une a dos parejas distintas a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  c1="$(new_user)"; c2="$(new_user)"; u="$(new_user)"
  call_once "$c1" "(select id::text from public.create_couple('national', 'UTC'))" >/dev/null
  call_once "$c2" "(select id::text from public.create_couple('national', 'UTC'))" >/dev/null
  code1="$(sql "select invite_code from public.couples where created_by = '$c1'")"
  code2="$(sql "select invite_code from public.couples where created_by = '$c2'")"
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$u" "public.join_couple('$code1')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$u" "public.join_couple('$code2')::text" $KEY 0.3 "$TMP/b"
  wait
  oks="$(cat "$TMP/a" "$TMP/b" | grep -c '"ok": true')"
  current="$(sql "select count(*) from public.couple_members where user_id = '$u' and left_at is null")"
  pending="$(sql "select count(*) from public.couples where created_by in ('$c1', '$c2') and activated_at is null and invite_code is not null")"
  [ "$oks|$current|$pending" == "1|1|1" ] && good=$((good + 1)) || echo "    repetición $i: ok=$oks vigentes=$current pendientes=$pending"
done
check "siempre entra en una sola; la otra pareja queda pendiente con su código intacto" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[4] Fuerza bruta en paralelo: 20 intentos fallidos simultáneos de la misma persona"
u="$(new_user)"; KEY=$((KEY + 1)); barrier $KEY
for i in $(seq 1 20); do call_after_barrier "$u" "public.join_couple('ZZZZZZZ$((i % 8 + 2))')::text" $KEY 0 "$TMP/f$i"; done
wait
invalid="$(cat "$TMP"/f* | grep -c '"reason": "invalid_code"')"
limited="$(cat "$TMP"/f* | grep -c '"reason": "rate_limited"')"
logged="$(sql "select count(*) from public.join_attempts where user_id = '$u'")"
check "solo 5 intentos pasan la barrera de verdad (invalid_code), 15 quedan limitados y se registran 5" "5|15|5" "$invalid|$limited|$logged"
rm -f "$TMP"/f*

# ------------------------------------------------------------------------------------------------
echo; echo "[5] Cancelar (creador) frente a unirse (otra persona) sobre la misma pareja pendiente (16 repeticiones)"
consistent=0; joined_first=0; cancelled_first=0
for i in $(seq 1 16); do
  creator="$(new_user)"; joiner="$(new_user)"
  call_once "$creator" "(select id::text from public.create_couple('national', 'UTC'))" >/dev/null
  code="$(sql "select invite_code from public.couples where created_by = '$creator'")"
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$joiner" "public.join_couple('$code')::text" $KEY 0.$((i % 4)) "$TMP/a"
  call_after_barrier "$creator" "public.leave_couple()" $KEY 0 "$TMP/b"
  wait
  ra="$(result "$TMP/a")"; rb="$(result "$TMP/b")"
  if echo "$ra" | grep -q '"ok": true'; then
    st="$(sql "select (ended_at is not null)::text || (select count(*) from public.couple_members m where m.couple_id = c.id and m.left_at is not null) from public.couples c where created_by = '$creator'")"
    [ "$rb" == "archived" ] && [ "$st" == "true2" ] && { consistent=$((consistent + 1)); joined_first=$((joined_first + 1)); } || echo "    repetición $i: unión ok, leave=$rb estado=$st"
  else
    n="$(sql "select count(*) from public.couples where created_by = '$creator'")"
    echo "$ra" | grep -q invalid_code && [ "$rb" == "cancelled" ] && [ "$n" == "0" ] && { consistent=$((consistent + 1)); cancelled_first=$((cancelled_first + 1)); } || echo "    repetición $i: unión=$ra leave=$rb parejas=$n"
  fi
done
check "estado final siempre coherente (o se unió y se archivó, o se canceló y la unión falló)" 16 "$consistent"
echo "      (orden observado: unión primero $joined_first veces, cancelación primero $cancelled_first veces)"

# ------------------------------------------------------------------------------------------------
echo; echo "[6] Las dos personas archivan a la vez una pareja activa (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  a="$(new_user)"; b="$(new_user)"
  call_once "$a" "(select id::text from public.create_couple('national', 'UTC'))" >/dev/null
  code="$(sql "select invite_code from public.couples where created_by = '$a'")"
  call_once "$b" "public.join_couple('$code')::text" >/dev/null
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.leave_couple()" $KEY 0.2 "$TMP/a"
  call_after_barrier "$b" "public.leave_couple()" $KEY 0.2 "$TMP/b"
  wait
  arch="$(cat "$TMP/a" "$TMP/b" | grep -c '^RES:archived')"; none="$(cat "$TMP/a" "$TMP/b" | grep -c 'no_couple')"
  st="$(sql "select (ended_at is not null)::text || (select count(*) from public.couple_members m where m.couple_id = c.id and m.left_at = c.ended_at) from public.couples c where created_by = '$a'")"
  [ "$arch|$none|$st" == "1|1|true2" ] && good=$((good + 1)) || echo "    repetición $i: archived=$arch no_couple=$none estado=$st"
done
check "una archiva, la otra recibe no_couple, y la pareja queda archivada una sola vez" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[7] Las dos personas cambian la zona horaria a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  a="$(new_user)"; b="$(new_user)"
  call_once "$a" "(select id::text from public.create_couple('national', 'UTC'))" >/dev/null
  code="$(sql "select invite_code from public.couples where created_by = '$a'")"
  call_once "$b" "public.join_couple('$code')::text" >/dev/null
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "(select timezone from public.update_couple_timezone('Europe/Warsaw'))" $KEY 0.2 "$TMP/a"
  call_after_barrier "$b" "(select timezone from public.update_couple_timezone('Asia/Tokyo'))" $KEY 0.2 "$TMP/b"
  wait
  tz="$(sql "select timezone from public.couples where created_by = '$a'")"
  errs="$(cat "$TMP/a" "$TMP/b" | grep -c ERROR)"
  { [ "$tz" == "Europe/Warsaw" ] || [ "$tz" == "Asia/Tokyo" ]; } && [ "$errs" == "0" ] && good=$((good + 1)) || echo "    repetición $i: tz=$tz errores=$errs"
done
check "ambas operaciones terminan sin error y gana una de las dos zonas" 10 "$good"

# ------------------------------------------------------------------------------------------------
new_active_couple() { # devuelve "a b": dos personas con pareja activa (zona UTC)
  local a b code; a="$(new_user)"; b="$(new_user)"
  call_once "$a" "(select id::text from public.create_couple('national', 'UTC'))" >/dev/null
  code="$(sql "select invite_code from public.couples where created_by = '$a'")"
  call_once "$b" "public.join_couple('$code')::text" >/dev/null
  echo "$a $b"
}

echo; echo "[8] Las dos personas abren el reto del día a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "(public.get_today_challenge()->>'id')" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "(public.get_today_challenge()->>'id')" $KEY 0.3 "$TMP/b"
  wait
  rows="$(sql "select count(*) from public.couple_challenges cc join public.couples c on c.id = cc.couple_id where c.created_by = '$a'")"
  same="$([ "$(result "$TMP/a")" == "$(result "$TMP/b")" ] && echo same || echo diff)"
  errs="$(cat "$TMP/a" "$TMP/b" | grep -c ERROR)"
  [ "$rows|$same|$errs" == "1|same|0" ] && good=$((good + 1)) || echo "    repetición $i: filas=$rows $same errores=$errs"
done
check "siempre se crea un solo reto, los dos reciben el mismo y no hay errores" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[9] Las dos personas completan el reto a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  call_once "$a" "(public.get_today_challenge()->>'id')" >/dev/null
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "jsonb_array_length(public.complete_today_challenge()->'completions')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "jsonb_array_length(public.complete_today_challenge()->'completions')::text" $KEY 0.3 "$TMP/b"
  wait
  done_n="$(sql "select count(*) from public.challenge_completions k join public.couples c on c.id = k.couple_id where c.created_by = '$a'")"
  bonus="$(sql "select bonus_xp from public.couple_challenges cc join public.couples c on c.id = cc.couple_id where c.created_by = '$a'")"
  reward="$(sql "select ch.xp_reward / 2 from public.couple_challenges cc join public.couples c on c.id = cc.couple_id join public.challenges ch on ch.id = cc.challenge_id where c.created_by = '$a'")"
  errs="$(cat "$TMP/a" "$TMP/b" | grep -c ERROR)"
  [ "$done_n|$bonus|$errs" == "2|$reward|0" ] && good=$((good + 1)) || echo "    repetición $i: completaciones=$done_n bono=$bonus (esperado $reward) errores=$errs"
done
check "siempre 2 completaciones, el bono se otorga una sola vez y no hay errores" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[10] Completar frente a archivar la pareja a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  call_once "$a" "(public.get_today_challenge()->>'id')" >/dev/null
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "jsonb_array_length(public.complete_today_challenge()->'completions')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "public.leave_couple()" $KEY 0.3 "$TMP/b"
  wait
  archived="$(sql "select (ended_at is not null)::text from public.couples where created_by = '$a'")"
  other="$(cat "$TMP/a" | grep ERROR | grep -vc 'no_active_couple')"
  leave_errs="$(cat "$TMP/b" | grep -c ERROR)"
  [ "$archived|$other|$leave_errs" == "true|0|0" ] && good=$((good + 1)) || echo "    repetición $i: archivada=$archived errores_inesperados=$other errores_leave=$leave_errs"
done
check "la pareja siempre queda archivada; completar tiene éxito o recibe no_active_couple, sin otros errores" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[11] Las dos personas inician una partida a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "(public.start_game_session('couple-questions', 'async')).id::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "(public.start_game_session('couple-questions', 'async')).id::text" $KEY 0.3 "$TMP/b"
  wait
  sessions="$(sql "select count(*) from public.game_sessions g join public.couples c on c.id = g.couple_id where c.created_by = '$a'")"
  questions="$(sql "select count(*) from public.session_questions q join public.couples c on c.id = q.couple_id where c.created_by = '$a'")"
  refused="$(cat "$TMP/a" "$TMP/b" | grep -c 'session_in_progress')"
  other="$(cat "$TMP/a" "$TMP/b" | grep ERROR | grep -vc 'session_in_progress')"
  [ "$sessions|$questions|$refused|$other" == "1|5|1|0" ] && good=$((good + 1)) || echo "    repetición $i: partidas=$sessions preguntas=$questions rechazos=$refused otros_errores=$other"
done
check "siempre una sola partida con 5 preguntas; la otra sesión recibe session_in_progress" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[12] Las dos personas envían la última respuesta a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  sid="$(call_once "$a" "(public.start_game_session('couple-questions', 'async')).id::text")"
  for pos in 1 2 3 4; do
    call_once "$a" "public.submit_answer('$sid', $pos::smallint, 'a$pos')::text" >/dev/null
    call_once "$b" "public.submit_answer('$sid', $pos::smallint, 'b$pos')::text" >/dev/null
  done
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.submit_answer('$sid', 5::smallint, 'a5')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "public.submit_answer('$sid', 5::smallint, 'b5')::text" $KEY 0.3 "$TMP/b"
  wait
  state="$(sql "select status from public.game_sessions where id = '$sid'")"
  xp="$(sql "select string_agg(xp_awarded::text, ',') from public.game_participants where session_id = '$sid'")"
  answers="$(sql "select count(*) from public.question_answers where session_id = '$sid'")"
  errs="$(cat "$TMP/a" "$TMP/b" | grep -c ERROR)"
  [ "$state|$xp|$answers|$errs" == "completed|20,20|10|0" ] && good=$((good + 1)) || echo "    repetición $i: estado=$state xp=$xp respuestas=$answers errores=$errs"
done
check "siempre se completa una sola vez, 20 XP por persona, 10 respuestas y sin errores" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[13] Responder frente a abandonar la partida a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  sid="$(call_once "$a" "(public.start_game_session('couple-questions', 'async')).id::text")"
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.submit_answer('$sid', 1::smallint, 'a1')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "(public.abandon_game_session('$sid')).status" $KEY 0.3 "$TMP/b"
  wait
  state="$(sql "select status from public.game_sessions where id = '$sid'")"
  other="$(cat "$TMP/a" "$TMP/b" | grep ERROR | grep -vc 'session_not_open')"
  { [ "$state" == "abandoned" ] && [ "$other" == "0" ]; } && good=$((good + 1)) || echo "    repetición $i: estado=$state errores_inesperados=$other"
done
check "la partida siempre queda abandonada; responder tiene éxito o recibe session_not_open" 10 "$good"

# ------------------------------------------------------------------------------------------------
new_live_session() { # devuelve "a b sid": pareja activa con una partida simultánea ya iniciada (ronda 1)
  local a b sid; read -r a b <<<"$(new_active_couple)"
  sid="$(call_once "$a" "(public.start_game_session('couple-questions', 'simultaneous', 60)).id::text")"
  call_once "$b" "public.mark_ready('$sid')::text" >/dev/null
  echo "$a $b $sid"
}

echo; echo "[14] Las dos personas tocan \"listo\" a la vez en la sala de espera (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  sid="$(call_once "$a" "(public.start_game_session('couple-questions', 'simultaneous', 60)).id::text")"
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.mark_ready('$sid')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "public.mark_ready('$sid')::text" $KEY 0.3 "$TMP/b"
  wait
  state="$(sql "select status || '/' || current_round from public.game_sessions where id = '$sid'")"
  ready="$(sql "select count(*) from public.game_participants where session_id = '$sid' and ready_for = 1")"
  # Quien invita ya está lista al crear la sala: si la otra persona arranca primero, su segundo "listo" recibe round_not_closed.
  errs="$(cat "$TMP/a" "$TMP/b" | grep ERROR | grep -vc 'round_not_closed')"
  [ "$state|$ready|$errs" == "in_progress/1|2|0" ] && good=$((good + 1)) || echo "    repetición $i: estado=$state listos=$ready errores inesperados=$errs"
done
check "siempre arranca una sola vez en la ronda 1 y sin otros errores" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[15] Las dos personas responden la ronda a la vez y la cierran (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b sid <<<"$(new_live_session)"
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.submit_answer('$sid', 1::smallint, 'a')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "public.submit_answer('$sid', 1::smallint, 'b')::text" $KEY 0.3 "$TMP/b"
  wait
  answers="$(sql "select count(*) from public.question_answers where session_id = '$sid'")"
  errs="$(cat "$TMP/a" "$TMP/b" | grep -c ERROR)"
  seen_a="$(call_once "$a" "(select count(*) from public.question_answers where session_id = '$sid')::text")"
  [ "$answers|$errs|$seen_a" == "2|0|2" ] && good=$((good + 1)) || echo "    repetición $i: respuestas=$answers errores=$errs vistas_por_A=$seen_a"
done
check "siempre se guardan las 2 respuestas, sin errores, y ambas se ven al cerrar la ronda" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[16] Las dos personas tocan "continuar" a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b sid <<<"$(new_live_session)"
  call_once "$a" "public.submit_answer('$sid', 1::smallint, 'a')::text" >/dev/null
  call_once "$b" "public.submit_answer('$sid', 1::smallint, 'b')::text" >/dev/null
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.mark_ready('$sid')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "public.mark_ready('$sid')::text" $KEY 0.3 "$TMP/b"
  wait
  round="$(sql "select current_round from public.game_sessions where id = '$sid'")"
  errs="$(cat "$TMP/a" "$TMP/b" | grep -c ERROR)"
  [ "$round|$errs" == "2|0" ] && good=$((good + 1)) || echo "    repetición $i: ronda=$round errores=$errs"
done
check "la ronda avanza exactamente una vez (a la 2) y sin errores" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[17] Terminar la última ronda a la vez: la partida se completa una sola vez con 20 XP (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b sid <<<"$(new_live_session)"
  for pos in 1 2 3 4 5; do
    call_once "$a" "public.submit_answer('$sid', $pos::smallint, 'a')::text" >/dev/null
    call_once "$b" "public.submit_answer('$sid', $pos::smallint, 'b')::text" >/dev/null
    call_once "$a" "public.mark_ready('$sid')::text" >/dev/null
    [ "$pos" -lt 5 ] && call_once "$b" "public.mark_ready('$sid')::text" >/dev/null
  done
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$b" "public.mark_ready('$sid')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$a" "public.mark_ready('$sid')::text" $KEY 0.3 "$TMP/b"
  wait
  state="$(sql "select status from public.game_sessions where id = '$sid'")"
  xp="$(sql "select string_agg(xp_awarded::text, ',') from public.game_participants where session_id = '$sid'")"
  # La persona que ya había continuado puede llegar con la partida completada: session_not_open es lo esperado.
  errs="$(cat "$TMP/a" "$TMP/b" | grep ERROR | grep -vc 'session_not_open')"
  [ "$state|$xp|$errs" == "completed|20,20|0" ] && good=$((good + 1)) || echo "    repetición $i: estado=$state xp=$xp errores inesperados=$errs"
done
check "siempre completada una sola vez, 20 XP por persona y sin otros errores" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[18] Continuar frente a abandonar a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b sid <<<"$(new_live_session)"
  call_once "$a" "public.submit_answer('$sid', 1::smallint, 'a')::text" >/dev/null
  call_once "$b" "public.submit_answer('$sid', 1::smallint, 'b')::text" >/dev/null
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.mark_ready('$sid')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "(public.abandon_game_session('$sid')).status" $KEY 0.3 "$TMP/b"
  wait
  state="$(sql "select status from public.game_sessions where id = '$sid'")"
  other="$(cat "$TMP/a" "$TMP/b" | grep ERROR | grep -vc 'session_not_open')"
  { [ "$state" == "abandoned" ] && [ "$other" == "0" ]; } && good=$((good + 1)) || echo "    repetición $i: estado=$state errores_inesperados=$other"
done
check "la partida siempre queda abandonada; continuar tiene éxito o recibe session_not_open" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[19] Cultura: las dos personas envían la última respuesta a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  sid="$(call_once "$a" "(public.start_game_session('culture-quiz', 'async')).id::text")"
  for pos in 1 2 3 4; do
    call_once "$a" "public.submit_answer('$sid', $pos::smallint, '1')::text" >/dev/null
    call_once "$b" "public.submit_answer('$sid', $pos::smallint, '2')::text" >/dev/null
  done
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.submit_answer('$sid', 5::smallint, '3')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "public.submit_answer('$sid', 5::smallint, '4')::text" $KEY 0.3 "$TMP/b"
  wait
  state="$(sql "select status from public.game_sessions where id = '$sid'")"
  xp="$(sql "select string_agg(xp_awarded::text, ',') from public.game_participants where session_id = '$sid'")"
  answers="$(sql "select count(*) from public.question_answers where session_id = '$sid'")"
  errs="$(cat "$TMP/a" "$TMP/b" | grep -c ERROR)"
  [ "$state|$xp|$answers|$errs" == "completed|20,20|10|0" ] && good=$((good + 1)) || echo "    repetición $i: estado=$state xp=$xp respuestas=$answers errores=$errs"
done
check "siempre se completa una sola vez, 20 XP por persona, 10 respuestas y sin errores" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[20] Logros: las dos personas piden sus logros a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  call_once "$a" "public.get_today_challenge()::text" >/dev/null
  call_once "$a" "public.complete_today_challenge()::text" >/dev/null
  call_once "$b" "public.complete_today_challenge()::text" >/dev/null
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.get_achievements()->>'unlocked_count'" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "public.get_achievements()->>'unlocked_count'" $KEY 0.3 "$TMP/b"
  wait
  couple_unlocks="$(sql "select count(*) from public.achievement_unlocks where scope = 'couple' and couple_id = (select couple_id from public.couple_members where user_id = '$a' limit 1)")"
  individual="$(sql "select count(*) from public.achievement_unlocks where scope = 'individual' and user_id in ('$a', '$b')")"
  errs="$(cat "$TMP/a" "$TMP/b" | grep -c ERROR)"
  [ "$couple_unlocks|$individual|$errs" == "1|2|0" ] && good=$((good + 1)) || echo "    repetición $i: pareja=$couple_unlocks individuales=$individual errores=$errs"
done
check "cada logro se desbloquea una sola vez (1 de pareja y 1 por persona) y sin errores" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[21] Escape room: las dos personas resuelven el mismo acertijo a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  sid="$(call_once "$a" "(public.start_game_session('escape-room', 'async')).id::text")"
  ans="$(sql "select p.accepted[1] from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = '$sid' and p.position = 1")"
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.submit_escape_attempt('$sid', 1::smallint, '$ans')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "public.submit_escape_attempt('$sid', 1::smallint, '$ans')::text" $KEY 0.3 "$TMP/b"
  wait
  progress="$(sql "select count(*) from public.escape_progress where session_id = '$sid'")"
  state="$(sql "select status from public.game_sessions where id = '$sid'")"
  other="$(cat "$TMP/a" "$TMP/b" | grep ERROR | grep -vc 'wrong_puzzle')"
  { [ "$progress|$state|$other" == "1|in_progress|0" ]; } && good=$((good + 1)) || echo "    repetición $i: progreso=$progress estado=$state errores_inesperados=$other"
done
check "el acertijo se resuelve una sola vez; la segunda llamada recibe solo wrong_puzzle" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[22] Escape room: las dos personas resuelven el último acertijo a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  sid="$(call_once "$a" "(public.start_game_session('escape-room', 'async')).id::text")"
  for pos in 1 2 3 4; do
    call_once "$b" "public.reveal_escape_solution('$sid', $pos::smallint)::text" >/dev/null
  done
  ans="$(sql "select p.accepted[1] from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = '$sid' and p.position = 5")"
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.submit_escape_attempt('$sid', 5::smallint, '$ans')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "public.submit_escape_attempt('$sid', 5::smallint, '$ans')::text" $KEY 0.3 "$TMP/b"
  wait
  state="$(sql "select status from public.game_sessions where id = '$sid'")"
  xp="$(sql "select string_agg(xp_awarded::text, ',') from public.game_participants where session_id = '$sid'")"
  progress="$(sql "select count(*) from public.escape_progress where session_id = '$sid'")"
  other="$(cat "$TMP/a" "$TMP/b" | grep ERROR | grep -vc -E 'session_not_open|wrong_puzzle')"
  [ "$state|$xp|$progress|$other" == "completed|20,20|5|0" ] && good=$((good + 1)) || echo "    repetición $i: estado=$state xp=$xp progreso=$progress errores_inesperados=$other"
done
check "se completa una sola vez, 20 XP por persona, 5 acertijos y solo errores esperados (session_not_open o wrong_puzzle)" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[23] Escape room simultáneo: las dos personas tocan \"listo\" a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  sid="$(call_once "$a" "(public.start_game_session('escape-room', 'simultaneous', 600)).id::text")"
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.mark_ready('$sid')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "public.mark_ready('$sid')::text" $KEY 0.3 "$TMP/b"
  wait
  state="$(sql "select status || ':' || coalesce(current_round::text, '-') || ':' || (started_at is not null)::text || ':' || (round_deadline = started_at + interval '600 seconds')::text from public.game_sessions where id = '$sid'")"
  other="$(cat "$TMP/a" "$TMP/b" | grep ERROR | grep -vc 'session_not_open')"
  [ "$state|$other" == "in_progress:1:true:true|0" ] && good=$((good + 1)) || echo "    repetición $i: estado=$state errores_inesperados=$other"
done
check "arranca una sola vez, con la meta fijada, y solo session_not_open como error posible" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[24] Escape room simultáneo: unirse frente a cancelar a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  sid="$(call_once "$a" "(public.start_game_session('escape-room', 'simultaneous')).id::text")"
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$b" "public.mark_ready('$sid')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$a" "(public.abandon_game_session('$sid')).status" $KEY 0.3 "$TMP/b"
  wait
  state="$(sql "select status from public.game_sessions where id = '$sid'")"
  xp="$(sql "select coalesce(sum(xp_awarded), 0) from public.game_participants where session_id = '$sid'")"
  other="$(cat "$TMP/a" "$TMP/b" | grep ERROR | grep -vc 'session_not_open')"
  [ "$state|$xp|$other" == "abandoned|0|0" ] && good=$((good + 1)) || echo "    repetición $i: estado=$state xp=$xp errores_inesperados=$other"
done
check "la sala siempre queda abandonada, sin XP; unirse tiene éxito o recibe session_not_open" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[25] Escape room simultáneo: las dos personas resuelven el último acertijo a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  sid="$(call_once "$a" "(public.start_game_session('escape-room', 'simultaneous', 600)).id::text")"
  call_once "$b" "public.mark_ready('$sid')::text" >/dev/null
  for pos in 1 2 3 4; do
    call_once "$b" "public.reveal_escape_solution('$sid', $pos::smallint)::text" >/dev/null
  done
  ans="$(sql "select p.accepted[1] from public.escape_puzzles p join public.escape_sessions e on e.room_id = p.room_id where e.session_id = '$sid' and p.position = 5")"
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.submit_escape_attempt('$sid', 5::smallint, '$ans')::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "public.submit_escape_attempt('$sid', 5::smallint, '$ans')::text" $KEY 0.3 "$TMP/b"
  wait
  state="$(sql "select status from public.game_sessions where id = '$sid'")"
  xp="$(sql "select string_agg(xp_awarded::text, ',') from public.game_participants where session_id = '$sid'")"
  progress="$(sql "select count(*) from public.escape_progress where session_id = '$sid'")"
  other="$(cat "$TMP/a" "$TMP/b" | grep ERROR | grep -vc -E 'session_not_open|wrong_puzzle')"
  [ "$state|$xp|$progress|$other" == "completed|20,20|5|0" ] && good=$((good + 1)) || echo "    repetición $i: estado=$state xp=$xp progreso=$progress errores_inesperados=$other"
done
check "se completa una sola vez, 20 XP por persona, 5 acertijos y solo errores esperados" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[26] Eliminar la cuenta dos veces a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.delete_my_account()::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$a" "public.delete_my_account()::text" $KEY 0.3 "$TMP/b"
  wait
  ok="$(cat "$TMP/a" "$TMP/b" | grep -c '"couple": "archived"')"
  other="$(cat "$TMP/a" "$TMP/b" | grep ERROR | grep -vc 'not_authenticated')"
  tomb="$(sql "select (deleted_at is not null and display_name = '—')::text || ':' || (select count(*) from auth.users where id = '$a') from public.profiles where id = '$a'")"
  [ "$ok|$other|$tomb" == "1|0|true:0" ] && good=$((good + 1)) || echo "    repetición $i: eliminaciones=$ok errores_inesperados=$other lápida=$tomb"
done
check "se elimina una sola vez (archiva la pareja) y la segunda llamada recibe solo not_authenticated" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[27] Eliminar la cuenta frente a una acción de la pareja a la vez (10 repeticiones)"
good=0
for i in $(seq 1 10); do
  read -r a b <<<"$(new_active_couple)"
  sid="$(call_once "$a" "(public.start_game_session('culture-quiz', 'async')).id::text")"
  KEY=$((KEY + 1)); barrier $KEY
  call_after_barrier "$a" "public.delete_my_account()::text" $KEY 0.3 "$TMP/a"
  call_after_barrier "$b" "public.submit_answer('$sid', 1::smallint, '1')::text" $KEY 0.3 "$TMP/b"
  wait
  archived="$(sql "select (ended_at is not null)::text || ':' || (select count(*) from public.couple_members m where m.couple_id = c.id and m.left_at is null) from public.couples c where c.id = (select couple_id from public.game_sessions where id = '$sid')")"
  answers="$(sql "select count(*) from public.question_answers where session_id = '$sid' and user_id = '$b'")"
  other="$(cat "$TMP/a" "$TMP/b" | grep ERROR | grep -vc 'no_active_couple')"
  { [ "$archived" == "true:0" ] && [ "$other" == "0" ] && { [ "$answers" == "0" ] || [ "$answers" == "1" ]; }; } && good=$((good + 1)) || echo "    repetición $i: pareja=$archived respuestas_de_B=$answers errores_inesperados=$other"
done
check "la pareja siempre queda archivada; la acción de la otra persona tiene éxito o recibe solo no_active_couple" 10 "$good"

# ------------------------------------------------------------------------------------------------
echo; echo "[28] Invariantes globales al terminar"
check "ninguna persona tiene más de una pareja vigente" 0 "$(sql "select count(*) from (select user_id from public.couple_members where left_at is null group by user_id having count(*) > 1) x")"
check "ninguna pareja tiene más de 2 integrantes" 0 "$(sql "select count(*) from (select couple_id from public.couple_members group by couple_id having count(*) > 2) x")"
check "toda pareja activada tiene exactamente 2 integrantes" 0 "$(sql "select count(*) from public.couples c where activated_at is not null and (select count(*) from public.couple_members m where m.couple_id = c.id) <> 2")"
check "ninguna pareja activada conserva código" 0 "$(sql "select count(*) from public.couples where activated_at is not null and invite_code is not null")"
check "ninguna cuenta eliminada conserva pareja vigente, datos personales ni usuario de Auth" 0 "$(sql "select count(*) from public.profiles p where p.deleted_at is not null and (exists (select 1 from public.couple_members m where m.user_id = p.id and m.left_at is null) or p.display_name <> '—' or p.country_code is not null or p.avatar_key is not null or exists (select 1 from auth.users u where u.id = p.id))")"
check "toda partida completada de escape room tiene todos sus acertijos terminados y XP para las dos personas" 0 "$(sql "select count(*) from public.game_sessions s join public.escape_sessions e on e.session_id = s.id where s.status = 'completed' and ((select count(*) from public.escape_progress p where p.session_id = s.id) <> (select count(*) from public.escape_puzzles z where z.room_id = e.room_id) or (select count(*) from public.game_participants g where g.session_id = s.id and g.xp_awarded = 20) <> 2)")"

echo
if [ "$FAILS" -eq 0 ]; then echo "RESULTADO OK: todas las pruebas de concurrencia pasaron."; else echo "FALLARON $FAILS comprobaciones."; exit 1; fi
