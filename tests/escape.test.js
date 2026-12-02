import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  DEFAULT_GOAL_SECONDS, ESCAPE_PHASE, ESCAPE_STALE_REASONS, GOAL_OPTIONS, describeGoal, MAX_ESCAPE_ANSWER_LENGTH, MAX_ESCAPE_NOTE_LENGTH, describeEscape, describeEscapeSession, escapeErrorKey,
  validateEscapeAnswer, validateEscapeNote,
} from '../src/services/escape-state.js';
import { findGameById, findGameByType } from '../src/services/game-catalog.js';
import { GameError, fetchEscapeState, requestEscapeHint, revealEscapeSolution, sendEscapeNote, submitEscapeAttempt } from '../src/data/games.repo.js';

const me = 'u-me';
const other = 'u-other';
const current = (position) => ({ position, state: 'current', title_es: `Título ${position}`, title_pl: `Tytuł ${position}`, my_clue_es: `Pista ${position}`, my_clue_pl: `Wskazówka ${position}`, hint_used: false, hint_es: null, hint_pl: null });
const done = (position, via, solvedBy) => ({
  position, state: via, solved_by: solvedBy, title_es: `Título ${position}`, title_pl: `Tytuł ${position}`,
  my_clue_es: 'mía', my_clue_pl: 'moja', other_clue_es: 'suya', other_clue_pl: 'jego', hint_used: false,
  solution_es: 'mate', solution_pl: 'mate', explanation_es: 'Porque sí', explanation_pl: 'Bo tak',
});
const state = (overrides = {}) => ({
  session: { id: 's1', status: 'in_progress', mode: 'async' },
  room: { id: 'r-01', title_es: 'La maleta', title_pl: 'Walizka', intro_es: 'Intro es', intro_pl: 'Intro pl' },
  total: 5, solved: 2, my_slot: 1,
  puzzles: [done(1, 'solved', me), done(2, 'revealed', other), current(3)],
  attempts: [
    { id: 1, position: 2, user_id: me, attempt: 'viejo', is_correct: false },
    { id: 2, position: 3, user_id: me, attempt: 'uno', is_correct: false },
    { id: 3, position: 3, user_id: other, attempt: 'dos', is_correct: false },
  ],
  notes: [{ id: 1, user_id: other, body: 'hola', created_at: '2026-12-02T10:00:00Z' }, { id: 2, user_id: me, body: 'chau', created_at: '2026-12-02T10:01:00Z' }],
  ...overrides,
});

test('escape-state: sin estado no hay fase', () => {
  const info = describeEscape(null, { userId: me, locale: 'es' });
  assert.equal(info.phase, ESCAPE_PHASE.NONE);
  assert.equal(info.current, null);
});

test('escape-state: en curso separa lo terminado del acertijo vigente y elige el idioma', () => {
  const es = describeEscape(state(), { userId: me, locale: 'es' });
  assert.equal(es.phase, ESCAPE_PHASE.PLAYING);
  assert.equal(es.roomTitle, 'La maleta');
  assert.equal(es.roomIntro, 'Intro es');
  assert.deepEqual(es.done.map((p) => [p.position, p.revealed, p.solvedByMe]), [[1, false, true], [2, true, false]]);
  assert.equal(es.current.position, 3);
  assert.equal(es.current.myClue, 'Pista 3');
  assert.equal(es.current.otherClue, null);
  assert.equal(es.done[0].otherClue, 'suya');
  assert.equal(es.done[0].solution, 'mate');
  const pl = describeEscape(state(), { userId: me, locale: 'pl' });
  assert.equal(pl.roomTitle, 'Walizka');
  assert.equal(pl.current.myClue, 'Wskazówka 3');
  assert.equal(describeEscape(state(), { userId: me, locale: 'en' }).roomTitle, 'La maleta');
});

test('escape-state: los intentos son solo los del acertijo vigente y se marcan los propios; las notas también', () => {
  const info = describeEscape(state(), { userId: me, locale: 'es' });
  assert.deepEqual(info.attempts.map((a) => [a.text, a.mine]), [['uno', true], ['dos', false]]);
  assert.deepEqual(info.notes.map((n) => [n.text, n.mine]), [['hola', false], ['chau', true]]);
});

test('escape-state: solo se muestran los últimos 10 intentos', () => {
  const attempts = Array.from({ length: 14 }, (_, i) => ({ id: i + 1, position: 3, user_id: me, attempt: `x${i + 1}`, is_correct: false }));
  const info = describeEscape(state({ attempts }), { userId: me, locale: 'es' });
  assert.equal(info.attempts.length, 10);
  assert.equal(info.attempts[0].text, 'x5');
  assert.equal(info.attempts.at(-1).text, 'x14');
});

test('escape-state: completada no tiene acertijo vigente ni intentos; abandonada tampoco', () => {
  const completed = describeEscape(state({ session: { id: 's1', status: 'completed' }, solved: 3, puzzles: [done(1, 'solved', me), done(2, 'solved', other), done(3, 'revealed', me)] }), { userId: me, locale: 'es' });
  assert.equal(completed.phase, ESCAPE_PHASE.COMPLETED);
  assert.equal(completed.current, null);
  assert.equal(completed.done.length, 3);
  assert.deepEqual(completed.attempts, []);
  assert.equal(describeEscape(state({ session: { id: 's1', status: 'abandoned' }, puzzles: [] }), { userId: me, locale: 'es' }).phase, ESCAPE_PHASE.ABANDONED);
});

test('escape-state: la fase de una fila de partida (para el dashboard)', () => {
  assert.equal(describeEscapeSession(null), ESCAPE_PHASE.NONE);
  assert.equal(describeEscapeSession({ status: 'in_progress' }), ESCAPE_PHASE.PLAYING);
  assert.equal(describeEscapeSession({ status: 'completed' }), ESCAPE_PHASE.COMPLETED);
  assert.equal(describeEscapeSession({ status: 'abandoned' }), ESCAPE_PHASE.ABANDONED);
});

test('escape-state: validar respuestas (vacía, sin letras ni números, larga) y notas', () => {
  assert.equal(validateEscapeAnswer('Empanada'), null);
  assert.equal(validateEscapeAnswer('233'), null);
  assert.equal(validateEscapeAnswer('Żółć'), null);
  assert.equal(validateEscapeAnswer('   '), 'escape.answer.required');
  assert.equal(validateEscapeAnswer('!!!'), 'escape.answer.required');
  assert.equal(validateEscapeAnswer(null), 'escape.answer.required');
  assert.equal(validateEscapeAnswer('a'.repeat(MAX_ESCAPE_ANSWER_LENGTH)), null);
  assert.equal(validateEscapeAnswer('a'.repeat(MAX_ESCAPE_ANSWER_LENGTH + 1)), 'escape.answer.tooLong');
  assert.equal(validateEscapeNote('hola'), null);
  assert.equal(validateEscapeNote('  '), 'escape.notes.required');
  assert.equal(validateEscapeNote('x'.repeat(MAX_ESCAPE_NOTE_LENGTH + 1)), 'escape.notes.tooLong');
  assert.equal(validateEscapeNote('x'.repeat(MAX_ESCAPE_NOTE_LENGTH)), null);
});

test('escape-state: los errores del servidor se traducen a claves i18n existentes', () => {
  const locales = ['es', 'pl'].map((lang) => JSON.parse(readFileSync(`src/i18n/locales/${lang}.json`, 'utf8')));
  const has = (locale, key) => key.split('.').reduce((node, part) => node?.[part], locale) !== undefined;
  const reasons = ['wrong_puzzle', 'invalid_answer', 'invalid_note', 'too_many_notes', 'no_rooms_available', 'session_not_found', 'session_not_open', 'no_active_couple', 'session_in_progress', 'otro'];
  for (const reason of reasons) {
    const key = escapeErrorKey({ reason });
    assert.ok(locales.every((locale) => has(locale, key)), `${reason} → ${key}`);
  }
  assert.equal(escapeErrorKey({ reason: 'wrong_puzzle' }), 'escape.errors.wrongPuzzle');
  assert.ok(ESCAPE_STALE_REASONS.includes('wrong_puzzle') && ESCAPE_STALE_REASONS.includes('session_not_open'));
});

test('escape-state: toda clave usada por las pantallas de escape existe en es y pl', () => {
  const locales = ['es', 'pl'].map((lang) => JSON.parse(readFileSync(`src/i18n/locales/${lang}.json`, 'utf8')));
  const files = ['src/views/games/escape-room.js', 'src/views/games/escape-cards.js', 'src/services/escape-state.js'];
  const keys = new Set();
  for (const file of files) for (const match of readFileSync(file, 'utf8').matchAll(/'((?:escape|games\.escape)\.[A-Za-z.]+)'/g)) keys.add(match[1]);
  assert.ok(keys.size > 20);
  for (const key of keys) {
    for (const locale of locales) assert.ok(key.split('.').reduce((node, part) => node?.[part], locale) !== undefined, `falta ${key}`);
  }
});

test('game-catalog: el escape room está en el catálogo con su ruta', () => {
  assert.equal(findGameById('escape').gameType, 'escape-room');
  assert.equal(findGameByType('escape-room').route, '/games/escape');
  assert.equal(findGameById('escape').kind, 'escape');
});

function fakeClient(result = { data: { ok: true }, error: null }) {
  const calls = [];
  return { calls, rpc: async (name, args) => { calls.push({ name, args }); return result; } };
}

test('escape repo: cada acción llama a su RPC con los argumentos del servidor', async () => {
  const client = fakeClient();
  await fetchEscapeState('s1', client);
  await submitEscapeAttempt({ sessionId: 's1', position: 2, answer: 'mate' }, client);
  await requestEscapeHint({ sessionId: 's1', position: 2 }, client);
  await revealEscapeSolution({ sessionId: 's1', position: 2 }, client);
  await sendEscapeNote({ sessionId: 's1', body: 'hola' }, client);
  assert.deepEqual(client.calls, [
    { name: 'get_escape_state', args: { p_session_id: 's1' } },
    { name: 'submit_escape_attempt', args: { p_session_id: 's1', p_position: 2, p_answer: 'mate' } },
    { name: 'request_escape_hint', args: { p_session_id: 's1', p_position: 2 } },
    { name: 'reveal_escape_solution', args: { p_session_id: 's1', p_position: 2 } },
    { name: 'send_escape_note', args: { p_session_id: 's1', p_body: 'hola' } },
  ]);
});

test('escape repo: un error de negocio conserva su código; uno técnico no', async () => {
  const business = fakeClient({ data: null, error: { code: 'P0001', message: 'wrong_puzzle' } });
  await assert.rejects(() => submitEscapeAttempt({ sessionId: 's1', position: 1, answer: 'x' }, business), (error) => error instanceof GameError && error.reason === 'wrong_puzzle');
  const technical = fakeClient({ data: null, error: { code: '42501', message: 'permission denied for function x' } });
  await assert.rejects(() => fetchEscapeState('s1', technical), (error) => error instanceof GameError && error.reason === null);
});

const lobby = (readyMe, readyOther, extra = {}) => ({
  id: 's1', status: 'lobby', mode: 'simultaneous', time_limit_seconds: 1200,
  game_participants: [{ user_id: me, ready_for: readyMe }, { user_id: other, ready_for: readyOther }],
  ...extra,
});

test('escape-state: sala de espera: invitada si falta que me una, esperando si ya estoy lista', () => {
  assert.equal(describeEscapeSession(lobby(0, 1), { userId: me }), ESCAPE_PHASE.INVITED);
  assert.equal(describeEscapeSession(lobby(1, 0), { userId: me }), ESCAPE_PHASE.WAITING_JOIN);
  assert.equal(describeEscapeSession({ ...lobby(1, 1), status: 'in_progress' }, { userId: me }), ESCAPE_PHASE.PLAYING);
  const waiting = { session: { id: 's1', status: 'lobby', mode: 'simultaneous', time_limit_seconds: 1200, goal_at: null }, room: { title_es: 'Sala' }, total: 5, solved: 0, puzzles: [], attempts: [], notes: [] };
  assert.equal(describeEscape(waiting, { userId: me, locale: 'es', participants: lobby(0, 1).game_participants }).phase, ESCAPE_PHASE.INVITED);
  const wait = describeEscape(waiting, { userId: me, locale: 'es', participants: lobby(1, 0).game_participants });
  assert.equal(wait.phase, ESCAPE_PHASE.WAITING_JOIN);
  assert.equal(wait.timeLimitSeconds, 1200);
  assert.equal(wait.current, null);
  assert.equal(wait.done.length, 0);
});

test('escape-state: en curso en modo simultáneo trae la meta; el asíncrono no tiene', () => {
  const live = describeEscape(state({ session: { id: 's1', status: 'in_progress', mode: 'simultaneous', time_limit_seconds: 600, goal_at: '2026-12-02T10:10:00Z' } }), { userId: me, locale: 'es' });
  assert.equal(live.live, true);
  assert.equal(live.timeLimitSeconds, 600);
  assert.equal(live.goalMs, Date.parse('2026-12-02T10:10:00Z'));
  const sync = describeEscape(state(), { userId: me, locale: 'es' });
  assert.equal(sync.live, false);
  assert.equal(sync.goalMs, null);
});

test('escape-state: la meta de tiempo es suave: se puede alcanzar sin que cambie nada más', () => {
  assert.equal(describeGoal(null, 1000), null);
  assert.deepEqual(describeGoal(5000, 1000), { remainingMs: 4000, reached: false });
  assert.deepEqual(describeGoal(5000, 5000), { remainingMs: 0, reached: true });
  assert.deepEqual(describeGoal(5000, 9000), { remainingMs: 0, reached: true });
});

test('escape-state: las opciones de tiempo objetivo existen en es y pl y coinciden con el rango del servidor', () => {
  assert.ok(GOAL_OPTIONS.includes(null) && GOAL_OPTIONS.includes(DEFAULT_GOAL_SECONDS));
  assert.ok(GOAL_OPTIONS.filter((seconds) => seconds !== null).every((seconds) => seconds >= 300 && seconds <= 3600));
  const locales = ['es', 'pl'].map((lang) => JSON.parse(readFileSync(`src/i18n/locales/${lang}.json`, 'utf8')));
  for (const locale of locales) {
    assert.ok(locale.escape.live.goal.none);
    for (const seconds of GOAL_OPTIONS.filter((value) => value !== null)) assert.ok(locale.escape.live.goal[String(seconds)], `falta goal.${seconds}`);
  }
});
