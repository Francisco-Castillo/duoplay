import { test } from 'node:test';
import assert from 'node:assert/strict';
import { GAMES, findGameById, findGameByType } from '../src/services/game-catalog.js';
import { buildQuestionResult, describeScore } from '../src/services/culture-state.js';
import { GAME_PHASE, describeSession, gameErrorKey, pickFeaturedSession } from '../src/services/game-state.js';
import { LIVE_PHASE, describeLive } from '../src/services/live-state.js';
import { GAME_CULTURE_QUIZ, fetchLatestSession } from '../src/data/games.repo.js';

const me = 'u-me';
const other = 'u-other';
const options = (n) => [1, 2, 3, 4].map((position) => ({ position, text_es: `Opción ${position} de ${n}`, text_pl: `Opcja ${position} z ${n}` }));
const question = (position) => ({ position, question_id: `c-00${position}`, question_bank: { text_es: `Pregunta ${position}`, text_pl: `Pytanie ${position}`, kind: 'choice', question_options: options(position).reverse() } });
const answer = (position, user_id, choice) => ({ position, user_id, answer: String(choice), answered_at: '2026-12-02T10:00:00Z' });
const raw = (position, correct, correctUsers, extra = {}) => ({ position, correct_position: correct, explanation_es: `Porque ${position}`, explanation_pl: `Bo ${position}`, correct_user_ids: correctUsers, ...extra });
const session = (overrides = {}) => ({
  id: 's1', game_type: 'culture-quiz', status: 'in_progress', mode: 'async', created_at: '2026-12-02T09:00:00Z', ended_at: null,
  session_questions: [1, 2, 3, 4, 5].map(question), question_answers: [],
  game_participants: [{ user_id: me, xp_awarded: 0, ready_for: 0 }, { user_id: other, xp_awarded: 0, ready_for: 0 }],
  ...overrides,
});

test('game-catalog: cada juego tiene tipo, ruta y textos; se busca por tipo y por id', () => {
  assert.deepEqual(GAMES.map((game) => game.id), ['questions', 'culture', 'escape']);
  assert.equal(findGameByType('culture-quiz').route, '/games/culture');
  assert.equal(findGameById('questions').kind, 'open');
  assert.equal(findGameByType('otro'), null);
  assert.ok(GAMES.every((game) => game.route.startsWith('/games/') && game.titleKey && game.textKey));
  assert.equal(new Set(GAMES.map((game) => game.gameType)).size, GAMES.length);
});

test('describeSession: opción múltiple devuelve las opciones ordenadas y localizadas, y la respuesta como texto', () => {
  const info = describeSession(session({ question_answers: [answer(1, me, 3), answer(1, other, 2)] }), { userId: me, locale: 'es' });
  const first = info.questions[0];
  assert.equal(first.kind, 'choice');
  assert.deepEqual(first.options.map((option) => option.position), [1, 2, 3, 4]);
  assert.equal(first.options[0].text, 'Opción 1 de 1');
  assert.equal(first.mine, 'Opción 3 de 1');
  assert.equal(first.partner, 'Opción 2 de 1');
  assert.equal(first.mineChoice, 3);
  assert.equal(first.partnerChoice, 2);
  assert.equal(first.result, null);
  assert.equal(info.phase, GAME_PHASE.ANSWERING);
});

test('describeSession: el contenido sale en el idioma de la interfaz', () => {
  const info = describeSession(session({ question_answers: [answer(1, me, 1)] }), { userId: me, locale: 'pl' });
  assert.equal(info.questions[0].text, 'Pytanie 1');
  assert.equal(info.questions[0].mine, 'Opcja 1 z 1');
});

test('describeSession: preguntas abiertas siguen igual (sin opciones ni resultado)', () => {
  const open = { id: 's2', status: 'in_progress', mode: 'async', session_questions: [{ position: 1, question_bank: { text_es: 'Hola', text_pl: 'Cześć' } }],
    question_answers: [{ position: 1, user_id: me, answer: '2' }], game_participants: [] };
  const first = describeSession(open, { userId: me, locale: 'es' }).questions[0];
  assert.equal(first.kind, 'open');
  assert.deepEqual(first.options, []);
  assert.equal(first.mine, '2');
  assert.equal(first.mineChoice, null);
});

test('describeSession: une la respuesta correcta, el veredicto de cada persona y la explicación', () => {
  const results = { questions: [raw(1, 3, [me]), raw(2, 1, [other])], correct_total: 2, answers_total: 4 };
  const answers = [answer(1, me, 3), answer(1, other, 2), answer(2, me, 4), answer(2, other, 1)];
  const info = describeSession(session({ question_answers: answers }), { userId: me, locale: 'es', results });
  const [one, two, three] = info.questions;
  assert.deepEqual(one.result, { correctPosition: 3, correctText: 'Opción 3 de 1', explanation: 'Porque 1', mineCorrect: true, partnerCorrect: false });
  assert.equal(two.result.mineCorrect, false);
  assert.equal(two.result.partnerCorrect, true);
  assert.equal(three.result, null);
  assert.deepEqual(info.score, { correct: 2, answered: 4 });
});

test('describeSession: la explicación sale en polaco con la interfaz en polaco', () => {
  const results = { questions: [raw(1, 2, [])], correct_total: 0, answers_total: 1 };
  const info = describeSession(session({ question_answers: [answer(1, me, 1)] }), { userId: me, locale: 'pl', results });
  assert.equal(info.questions[0].result.explanation, 'Bo 1');
  assert.equal(info.questions[0].result.correctText, 'Opcja 2 z 1');
});

test('culture-state: sin datos no hay resultado ni puntaje', () => {
  assert.equal(buildQuestionResult(undefined, { options: [], lang: 'es', userId: me }), null);
  assert.equal(describeScore(null), null);
  assert.equal(describeScore({ correct_total: 0, answers_total: 0 }), null);
  assert.deepEqual(describeScore({ correct_total: 0, answers_total: 2 }), { correct: 0, answered: 2 });
});

test('describeLive: pasa los resultados de cultura a las preguntas de la ronda cerrada', () => {
  const live = session({
    mode: 'simultaneous', time_limit_seconds: 60, started_at: '2026-12-02T10:00:00Z', current_round: 1, round_deadline: '2026-12-02T10:01:00Z',
    question_answers: [answer(1, me, 1), answer(1, other, 2)],
    game_participants: [{ user_id: me, xp_awarded: 0, ready_for: 1 }, { user_id: other, xp_awarded: 0, ready_for: 1 }],
  });
  const results = { questions: [raw(1, 1, [me])], correct_total: 1, answers_total: 2 };
  const info = describeLive(live, { userId: me, locale: 'es', nowMs: Date.parse('2026-12-02T10:00:30Z'), results });
  assert.equal(info.live, LIVE_PHASE.CLOSED);
  assert.equal(info.question.result.mineCorrect, true);
  assert.equal(info.question.result.partnerCorrect, false);
});

test('pickFeaturedSession: prefiere una partida abierta; si no, la más reciente', () => {
  const old = { id: 'a', status: 'completed', created_at: '2026-12-01T10:00:00Z' };
  const recent = { id: 'b', status: 'completed', created_at: '2026-12-02T10:00:00Z' };
  const open = { id: 'c', status: 'lobby', created_at: '2026-11-30T10:00:00Z' };
  assert.equal(pickFeaturedSession([old, recent, open]).id, 'c');
  assert.equal(pickFeaturedSession([old, recent]).id, 'b');
  assert.equal(pickFeaturedSession([null, old]).id, 'a');
  assert.equal(pickFeaturedSession([null, null]), null);
  assert.equal(pickFeaturedSession(undefined), null);
});

test('gameErrorKey: la opción inválida tiene su mensaje', () => {
  assert.equal(gameErrorKey({ reason: 'invalid_option' }), 'games.errors.invalidOption');
});

test('games.repo: la lectura filtra por el tipo de juego pedido y trae opciones, sin pedir las claves', async () => {
  const calls = [];
  const chain = { select(columns) { calls.push({ select: columns }); return chain; }, eq(column, value) { calls.push({ eq: [column, value] }); return chain; }, order() { return chain; }, limit: async () => ({ data: [{ id: 's1' }], error: null }) };
  const client = { from: () => chain };
  await fetchLatestSession('c1', GAME_CULTURE_QUIZ, client);
  assert.ok(calls.some((call) => call.eq?.[0] === 'game_type' && call.eq[1] === 'culture-quiz'));
  const columns = calls.find((call) => call.select).select;
  assert.match(columns, /question_options\(position, text_es, text_pl\)/);
  assert.match(columns, /game_type/);
  assert.ok(!/question_keys|correct/.test(columns));
});
