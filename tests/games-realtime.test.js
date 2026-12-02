import { test } from 'node:test';
import assert from 'node:assert/strict';
import { subscribeToCoupleGames } from '../src/data/games.realtime.js';

function fakeClient() {
  const state = { handlers: [], subscribed: false, removed: false, name: null };
  const channel = {
    on(type, filter, handler) { state.handlers.push({ type, filter, handler }); return channel; },
    subscribe() { state.subscribed = true; return channel; },
  };
  return { state, client: { channel: (name) => { state.name = name; return channel; }, removeChannel: (ch) => { state.removed = ch === channel; } } };
}
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

test('games.realtime: escucha las tablas de partidas y de escape room filtradas por pareja', () => {
  const { state, client } = fakeClient();
  const stop = subscribeToCoupleGames('c1', () => {}, { client, pollMs: 0 });
  assert.equal(state.name, 'couple-games:c1');
  assert.ok(state.subscribed);
  assert.deepEqual(state.handlers.map((h) => h.filter.table), ['game_sessions', 'game_participants', 'question_answers', 'escape_progress', 'escape_hints', 'escape_attempts', 'escape_notes']);
  assert.ok(state.handlers.every((h) => h.filter.filter === 'couple_id=eq.c1' && h.type === 'postgres_changes'));
  stop();
});

test('games.realtime: varios avisos seguidos se agrupan en una sola lectura', async () => {
  const { state, client } = fakeClient();
  let calls = 0;
  const stop = subscribeToCoupleGames('c1', () => { calls += 1; }, { client, pollMs: 0, debounceMs: 10 });
  state.handlers.forEach((h) => h.handler({}));
  state.handlers[0].handler({});
  await wait(40);
  assert.equal(calls, 1);
  stop();
});

test('games.realtime: al cancelar no hay más lecturas y se cierra el canal', async () => {
  const { state, client } = fakeClient();
  let calls = 0;
  const stop = subscribeToCoupleGames('c1', () => { calls += 1; }, { client, pollMs: 0, debounceMs: 10 });
  state.handlers[0].handler({});
  stop();
  await wait(40);
  assert.equal(calls, 0);
  assert.ok(state.removed);
});

test('games.realtime: la lectura periódica sirve de respaldo', async () => {
  const { client } = fakeClient();
  let calls = 0;
  const stop = subscribeToCoupleGames('c1', () => { calls += 1; }, { client, pollMs: 20, debounceMs: 5 });
  await wait(80);
  stop();
  assert.ok(calls >= 2);
});
