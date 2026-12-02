import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { GAME_PHASE, MAX_ANSWER_LENGTH, canStartSession, describeSession, gameErrorKey, pickContentLanguage, validateAnswer } from '../src/services/game-state.js';
import { SupabaseUnavailableError } from '../src/core/supabase-client.js';
import { GAME_COUPLE_QUESTIONS, GameError, abandonSession, fetchCultureResults, fetchLatestSession, fetchServerTime, markReady, startGame, submitAnswer } from '../src/data/games.repo.js';

const me = 'u-me';
const other = 'u-other';
const question = (position) => ({ position, question_id: `q-00${position}`, question_bank: { text_es: `Pregunta ${position}`, text_pl: `Pytanie ${position}` } });
const answer = (position, user_id, text) => ({ position, user_id, answer: text, answered_at: '2026-12-02T10:00:00Z' });
const session = (overrides = {}) => ({
  id: 's1', status: 'in_progress', mode: 'async', created_at: '2026-12-02T09:00:00Z', ended_at: null,
  session_questions: [3, 1, 2, 5, 4].map(question), question_answers: [], game_participants: [{ user_id: me, xp_awarded: 0 }, { user_id: other, xp_awarded: 0 }],
  ...overrides,
});

test('game-state: sin partida no hay fase y se puede empezar', () => {
  const info = describeSession(null, { userId: me, locale: 'es' });
  assert.equal(info.phase, GAME_PHASE.NONE);
  assert.equal(canStartSession(info.phase), true);
});

test('game-state: en curso, la siguiente pregunta es la primera sin responder (aunque lleguen desordenadas)', () => {
  const info = describeSession(session({ question_answers: [answer(1, me, 'a'), answer(2, me, 'b')] }), { userId: me, locale: 'es' });
  assert.deepEqual([info.phase, info.nextPosition, info.answeredByMe, info.pending, info.total], [GAME_PHASE.ANSWERING, 3, 2, 3, 5]);
  assert.deepEqual(info.questions.map((q) => q.position), [1, 2, 3, 4, 5]);
  assert.equal(canStartSession(info.phase), false);
});

test('game-state: distingue mi respuesta de la de la otra persona y el contenido sigue el idioma', () => {
  const info = describeSession(session({ question_answers: [answer(1, me, 'mía'), answer(1, other, 'suya'), answer(2, me, 'solo mía')] }), { userId: me, locale: 'pl' });
  assert.deepEqual([info.questions[0].mine, info.questions[0].partner, info.questions[0].text], ['mía', 'suya', 'Pytanie 1']);
  assert.deepEqual([info.questions[1].mine, info.questions[1].partner], ['solo mía', null]);
  assert.equal(describeSession(session(), { userId: me, locale: 'en' }).questions[0].text, 'Pregunta 1');
});

test('game-state: con todas mis respuestas y la partida en curso, se espera a la otra persona', () => {
  const mine = [1, 2, 3, 4, 5].map((n) => answer(n, me, `r${n}`));
  const info = describeSession(session({ question_answers: mine }), { userId: me, locale: 'es' });
  assert.deepEqual([info.phase, info.nextPosition, info.pending], [GAME_PHASE.WAITING, null, 0]);
});

test('game-state: completada y abandonada permiten empezar otra; el XP es el propio', () => {
  const done = describeSession(session({ status: 'completed', game_participants: [{ user_id: me, xp_awarded: 20 }, { user_id: other, xp_awarded: 20 }] }), { userId: me, locale: 'es' });
  assert.deepEqual([done.phase, done.xp, canStartSession(done.phase)], [GAME_PHASE.COMPLETED, 20, true]);
  const dropped = describeSession(session({ status: 'abandoned' }), { userId: me, locale: 'es' });
  assert.deepEqual([dropped.phase, dropped.xp, canStartSession(dropped.phase)], [GAME_PHASE.ABANDONED, 0, true]);
});

test('game-state: validación de la respuesta (1 a 500 sin espacios en los extremos)', () => {
  assert.equal(validateAnswer(''), 'games.answer.required');
  assert.equal(validateAnswer('   '), 'games.answer.required');
  assert.equal(validateAnswer(null), 'games.answer.required');
  assert.equal(validateAnswer('x'.repeat(MAX_ANSWER_LENGTH)), null);
  assert.equal(validateAnswer(` ${'x'.repeat(MAX_ANSWER_LENGTH)} `), null);
  assert.equal(validateAnswer('x'.repeat(MAX_ANSWER_LENGTH + 1)), 'games.answer.tooLong');
  assert.equal(pickContentLanguage('pl'), 'pl');
  assert.equal(pickContentLanguage('xx'), 'es');
});

test('game-state: errores del servidor a claves i18n existentes en es y pl', () => {
  const errors = [
    { reason: 'no_active_couple' }, { reason: 'session_in_progress' }, { reason: 'session_not_open' }, { reason: 'already_answered' },
    { reason: 'invalid_answer' }, { reason: 'no_questions_available' }, { reason: 'algo_raro', message: 'detalle interno' }, { isNetwork: true }, new SupabaseUnavailableError('library-not-loaded'),
  ];
  const keys = errors.map(gameErrorKey);
  assert.equal(keys[6], 'games.errors.generic');
  assert.deepEqual(keys.slice(7), ['auth.errors.network', 'auth.errors.unavailable']);
  const extra = ['games.answer.required', 'games.answer.tooLong'];
  for (const locale of ['es', 'pl']) {
    const dictionary = JSON.parse(readFileSync(new URL(`../src/i18n/locales/${locale}.json`, import.meta.url), 'utf8'));
    for (const key of [...keys, ...extra]) assert.equal(typeof key.split('.').reduce((node, part) => node?.[part], dictionary), 'string', `${locale}: ${key}`);
  }
});

function fakeClient({ rpcResult = { data: null, error: null }, selectResult = { data: [], error: null } } = {}) {
  const calls = [];
  const chain = {
    select: (columns) => { calls.push({ select: columns }); return chain; },
    eq: (column, value) => { calls.push({ eq: [column, value] }); return chain; },
    order: (column, options) => { calls.push({ order: [column, options] }); return chain; },
    limit: (n) => { calls.push({ limit: n }); return Promise.resolve(selectResult); },
  };
  return { calls, from: (table) => { calls.push({ table }); return chain; }, rpc: async (name, args) => { calls.push({ rpc: name, args }); return rpcResult; } };
}

test('games.repo: las operaciones llaman a las funciones del servidor sin enviar identidad', async () => {
  const client = fakeClient({ rpcResult: { data: { status: 'in_progress' }, error: null } });
  await startGame({}, client);
  await startGame({ gameType: 'culture-quiz', mode: 'simultaneous', timeLimitSeconds: 60 }, client);
  await fetchCultureResults('s1', client);
  await markReady('s1', client);
  await fetchServerTime(client);
  await submitAnswer({ sessionId: 's1', position: 2, answer: 'hola' }, client);
  await abandonSession('s1', client);
  assert.deepEqual(client.calls.map((call) => call.rpc), ['start_game_session', 'start_game_session', 'get_culture_results', 'mark_ready', 'get_server_time', 'submit_answer', 'abandon_game_session']);
  assert.deepEqual(client.calls[0].args, { p_game_type: GAME_COUPLE_QUESTIONS, p_mode: 'async' });
  assert.deepEqual(client.calls[1].args, { p_game_type: 'culture-quiz', p_mode: 'simultaneous', p_time_limit_seconds: 60 });
  assert.deepEqual(client.calls[2].args, { p_session_id: 's1' });
  assert.deepEqual(client.calls[3].args, { p_session_id: 's1' });
  assert.deepEqual(client.calls[5].args, { p_session_id: 's1', p_position: 2, p_answer: 'hola' });
  assert.ok(client.calls.every((call) => !JSON.stringify(call.args ?? {}).match(/user|uid|created_by|xp/i)));
});

test('games.repo: errores de negocio llegan como GameError con el código estable', async () => {
  const client = fakeClient({ rpcResult: { data: null, error: { code: 'P0001', message: 'already_answered' } } });
  await assert.rejects(() => submitAnswer({ sessionId: 's1', position: 1, answer: 'x' }, client), (error) => error instanceof GameError && error.reason === 'already_answered');
  const technical = fakeClient({ rpcResult: { data: null, error: { code: '42501', message: 'permission denied for function x' } } });
  await assert.rejects(() => startGame({}, technical), (error) => error.reason === null);
});

test('games.repo: la lectura filtra por pareja y juego, pide columnas explícitas y devuelve la más reciente', async () => {
  const client = fakeClient({ selectResult: { data: [{ id: 's9' }], error: null } });
  assert.deepEqual(await fetchLatestSession('c1', GAME_COUPLE_QUESTIONS, client), { id: 's9' });
  const select = client.calls.find((call) => call.select).select;
  assert.ok(!/\*/.test(select) && !/email/.test(select));
  assert.deepEqual(client.calls.filter((call) => call.eq).map((call) => call.eq), [['couple_id', 'c1'], ['game_type', 'couple-questions']]);
  assert.deepEqual(client.calls.find((call) => call.order).order, ['created_at', { ascending: false }]);
  assert.equal(client.calls.find((call) => call.limit).limit, 1);
  assert.equal(await fetchLatestSession('c1', GAME_COUPLE_QUESTIONS, fakeClient()), null);
});

test('el seed de preguntas tiene 24 ids únicos con texto en es y pl dentro del límite', () => {
  const seed = readFileSync(new URL('../supabase/seed/0003_question_bank.sql', import.meta.url), 'utf8');
  const rows = [...seed.matchAll(/^\s+\('(q-\d{3})', '((?:[^']|'')*)',\n\s+'((?:[^']|'')*)'\)/gm)];
  assert.equal(rows.length, 24);
  assert.equal(new Set(rows.map((row) => row[1])).size, 24);
  assert.ok(rows.every((row) => row[2].length >= 1 && row[2].length <= 200 && row[3].length >= 1 && row[3].length <= 200));
});
