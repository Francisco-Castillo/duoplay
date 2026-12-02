import { test } from 'node:test';
import assert from 'node:assert/strict';
import { LIVE_PHASE, ROUND_GRACE_MS, computeServerOffsetMs, describeLive, formatCountdown, isLiveSession, roundClosesAtMs } from '../src/services/live-state.js';
import { GAME_PHASE, describeSession } from '../src/services/game-state.js';

const me = 'u-me';
const other = 'u-other';
const DEADLINE = '2026-12-02T10:02:00Z';
const deadlineMs = Date.parse(DEADLINE);
const questions = [1, 2, 3, 4, 5].map((position) => ({ position, question_id: `q${position}`, question_bank: { text_es: `P${position}`, text_pl: `Q${position}` } }));
const answer = (position, user_id) => ({ position, user_id, answer: 'x', answered_at: '2026-12-02T10:00:30Z' });
const live = (overrides = {}) => ({
  id: 's1', status: 'in_progress', mode: 'simultaneous', created_at: '2026-12-02T10:00:00Z', ended_at: null,
  time_limit_seconds: 120, started_at: '2026-12-02T10:00:00Z', current_round: 1, round_deadline: DEADLINE,
  session_questions: questions, question_answers: [],
  game_participants: [{ user_id: me, xp_awarded: 0, ready_for: 1 }, { user_id: other, xp_awarded: 0, ready_for: 1 }],
  ...overrides,
});
const phase = (session, nowMs) => describeLive(session, { userId: me, locale: 'es', nowMs }).live;

test('live-state: solo las simultáneas abiertas son "en vivo"', () => {
  assert.ok(isLiveSession(live()));
  assert.ok(isLiveSession(live({ status: 'lobby' })));
  assert.ok(!isLiveSession(live({ status: 'completed' })));
  assert.ok(!isLiveSession(live({ mode: 'async' })));
  assert.ok(!isLiveSession(null));
});

test('game-state: una simultánea abierta se describe como fase LIVE', () => {
  assert.equal(describeSession(live(), { userId: me, locale: 'es' }).phase, GAME_PHASE.LIVE);
});

test('live-state: sala de espera, invitada o lista', () => {
  const lobby = (mine, theirs) => live({ status: 'lobby', current_round: null, round_deadline: null, game_participants: [{ user_id: me, xp_awarded: 0, ready_for: mine }, { user_id: other, xp_awarded: 0, ready_for: theirs }] });
  assert.equal(phase(lobby(0, 1), 0), LIVE_PHASE.INVITED);
  assert.equal(phase(lobby(1, 0), 0), LIVE_PHASE.WAITING_JOIN);
});

test('live-state: ronda abierta, esperando respuesta', () => {
  const now = deadlineMs - 60000;
  assert.equal(phase(live(), now), LIVE_PHASE.ANSWERING);
  assert.equal(phase(live({ question_answers: [answer(1, me)] }), now), LIVE_PHASE.WAITING_ANSWER);
});

test('live-state: la ronda cierra cuando responden las dos personas', () => {
  const session = live({ question_answers: [answer(1, me), answer(1, other)] });
  const info = describeLive(session, { userId: me, locale: 'es', nowMs: deadlineMs - 60000 });
  assert.equal(info.live, LIVE_PHASE.CLOSED);
  assert.equal(info.closed, true);
});

test('live-state: la ronda cierra por tiempo solo pasada la tolerancia', () => {
  assert.equal(phase(live(), deadlineMs + ROUND_GRACE_MS - 1), LIVE_PHASE.ANSWERING);
  assert.equal(phase(live(), deadlineMs + ROUND_GRACE_MS), LIVE_PHASE.CLOSED);
});

test('live-state: tras cerrar, continuar deja en espera hasta que la otra persona continúe', () => {
  const closed = (mine, theirs) => live({ question_answers: [answer(1, me), answer(1, other)], game_participants: [{ user_id: me, xp_awarded: 0, ready_for: mine }, { user_id: other, xp_awarded: 0, ready_for: theirs }] });
  const now = deadlineMs - 1000;
  assert.equal(phase(closed(1, 1), now), LIVE_PHASE.CLOSED);
  assert.equal(phase(closed(2, 1), now), LIVE_PHASE.CLOSED_WAITING);
  assert.equal(describeLive(closed(1, 2), { userId: me, locale: 'es', nowMs: now }).partnerContinued, true);
});

test('live-state: sin límite no hay cuenta regresiva ni cierre por tiempo', () => {
  const session = live({ round_deadline: null, time_limit_seconds: null });
  const info = describeLive(session, { userId: me, locale: 'es', nowMs: deadlineMs * 2 });
  assert.equal(info.remainingMs, null);
  assert.equal(info.live, LIVE_PHASE.ANSWERING);
  assert.equal(roundClosesAtMs(session), null);
});

test('live-state: última ronda y tiempo restante', () => {
  const info = describeLive(live({ current_round: 5 }), { userId: me, locale: 'es', nowMs: deadlineMs - 5000 });
  assert.equal(info.isLast, true);
  assert.equal(info.remainingMs, 5000);
  assert.equal(roundClosesAtMs(live()), deadlineMs + ROUND_GRACE_MS);
});

test('live-state: formato de cuenta regresiva y desfase con el servidor', () => {
  assert.equal(formatCountdown(120000), '2:00');
  assert.equal(formatCountdown(61000), '1:01');
  assert.equal(formatCountdown(500), '0:01');
  assert.equal(formatCountdown(0), '0:00');
  assert.equal(computeServerOffsetMs('2026-12-02T10:00:05Z', Date.parse('2026-12-02T10:00:00Z')), 5000);
  assert.equal(computeServerOffsetMs('no-es-fecha', 123), 0);
});
