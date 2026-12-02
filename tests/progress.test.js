import { test } from 'node:test';
import assert from 'node:assert/strict';
import { ProgressError, fetchAchievements, fetchStats, fetchUnlockedCodes } from '../src/data/progress.repo.js';
import { SupabaseUnavailableError } from '../src/core/supabase-client.js';
import { accuracyPercent, describeAchievements, describePartnerAchievements, describeStats, progressErrorKey } from '../src/services/progress-state.js';

const raw = (code, scope, overrides = {}) => ({
  code, scope, title_es: `Título ${code}`, title_pl: `Tytuł ${code}`, description_es: `Descripción ${code}`, description_pl: `Opis ${code}`,
  threshold: 5, progress: 0, unlocked: false, unlocked_at: null, newly_unlocked: false, ...overrides,
});
const data = {
  achievements: [
    raw('a', 'individual', { progress: 2 }),
    raw('b', 'individual', { progress: 9, unlocked: true, unlocked_at: '2026-12-02T10:00:00Z', newly_unlocked: true }),
    raw('c', 'couple', { threshold: 1, progress: 1, unlocked: true, unlocked_at: '2026-12-01T10:00:00Z' }),
  ],
  unlocked_count: 2, total: 3, newly: ['b'],
};

test('progress-state: agrupa por tipo, conserva el orden y localiza los textos', () => {
  const es = describeAchievements(data, { locale: 'es' });
  assert.deepEqual(es.individual.map((item) => item.code), ['a', 'b']);
  assert.deepEqual(es.couple.map((item) => item.code), ['c']);
  assert.equal(es.individual[0].title, 'Título a');
  assert.equal(es.unlockedCount, 2);
  assert.equal(es.total, 3);
  const pl = describeAchievements(data, { locale: 'pl' });
  assert.equal(pl.individual[0].title, 'Tytuł a');
  assert.equal(pl.individual[0].description, 'Opis a');
});

test('progress-state: el progreso se limita al umbral y se calcula la proporción', () => {
  const [pending, done] = describeAchievements(data, { locale: 'es' }).individual;
  assert.equal(pending.progress, 2);
  assert.equal(pending.ratio, 0.4);
  assert.equal(done.progress, 5);
  assert.equal(done.ratio, 1);
  assert.equal(done.unlocked, true);
  assert.equal(done.unlockedAt, '2026-12-02T10:00:00Z');
});

test('progress-state: los recién desbloqueados se identifican', () => {
  const info = describeAchievements(data, { locale: 'es' });
  assert.deepEqual(info.newly.map((item) => item.code), ['b']);
  assert.equal(info.individual[0].isNew, false);
});

test('progress-state: sin datos no hay nada', () => {
  const info = describeAchievements(null, { locale: 'es' });
  assert.deepEqual(info, { individual: [], couple: [], unlockedCount: 0, total: 0, newly: [] });
});

test('progress-state: los logros de la otra persona salen de sus códigos, sobre el catálogo individual', () => {
  const info = describeAchievements(data, { locale: 'es' });
  const partner = describePartnerAchievements(info.individual, ['b', 'c', 'desconocido']);
  assert.deepEqual(partner.unlocked.map((item) => item.code), ['b']);
  assert.equal(partner.total, 2);
  assert.deepEqual(describePartnerAchievements(info.individual, null).unlocked, []);
});

test('progress-state: precisión de Cultura', () => {
  assert.equal(accuracyPercent(5, 10), 50);
  assert.equal(accuracyPercent(1, 3), 33);
  assert.equal(accuracyPercent(0, 0), null);
});

test('progress-state: estadísticas en orden fijo; la precisión solo aparece si hay respuestas de Cultura', () => {
  const stats = {
    personal: { challenges_completed: 3, games_completed: 2, answers_written: 7, culture_correct: 5, culture_answered: 10 },
    couple: { shared_challenges: 2, couple_games_completed: 4, couple_games_async: 3, couple_games_simultaneous: 1, couple_culture_correct: 9, couple_culture_answered: 20 },
  };
  const rows = describeStats(stats);
  assert.deepEqual(rows.personal.map((row) => row.key), ['challengesCompleted', 'gamesCompleted', 'answersWritten', 'cultureCorrect', 'cultureAccuracy']);
  assert.equal(rows.personal.at(-1).value, 50);
  assert.equal(rows.personal.at(-1).format, 'percent');
  assert.deepEqual(rows.couple.map((row) => row.key), ['sharedChallenges', 'gamesCompleted', 'gamesAsync', 'gamesSimultaneous', 'cultureCorrect', 'cultureAccuracy']);
  assert.equal(rows.couple.at(-1).value, 45);

  const empty = describeStats({ personal: { challenges_completed: 0, games_completed: 0, answers_written: 0, culture_correct: 0, culture_answered: 0 }, couple: null });
  assert.equal(empty.personal.length, 4);
  assert.equal(empty.couple, null);
  assert.deepEqual(describeStats(null), { personal: [], couple: null });
});

test('progress-state: errores a claves i18n', () => {
  assert.equal(progressErrorKey(new Error('x')), 'progress.errors.generic');
  assert.equal(progressErrorKey(new SupabaseUnavailableError('library-not-loaded')), 'auth.errors.unavailable');
  assert.equal(progressErrorKey({ isNetwork: true }), 'auth.errors.network');
});

function fakeClient({ rpcResult, selectResult } = {}) {
  const calls = [];
  const chain = { select(columns) { calls.push({ select: columns }); return chain; }, eq(column, value) { calls.push({ eq: [column, value] }); return Promise.resolve(selectResult); } };
  return { calls, from: (table) => { calls.push({ table }); return chain; }, rpc: async (name, args) => { calls.push({ rpc: name, args }); return rpcResult; } };
}

test('progress.repo: logros y estadísticas llaman a las funciones del servidor sin enviar identidad', async () => {
  const client = fakeClient({ rpcResult: { data: { total: 1 }, error: null } });
  assert.deepEqual(await fetchAchievements(client), { total: 1 });
  await fetchStats(client);
  assert.deepEqual(client.calls.map((call) => call.rpc), ['get_achievements', 'get_stats']);
  assert.ok(client.calls.every((call) => call.args === undefined));
});

test('progress.repo: los códigos desbloqueados se leen de la tabla filtrando por persona', async () => {
  const client = fakeClient({ selectResult: { data: [{ achievement_code: 'a' }, { achievement_code: 'b' }], error: null } });
  assert.deepEqual(await fetchUnlockedCodes('u1', client), ['a', 'b']);
  assert.ok(client.calls.some((call) => call.table === 'achievement_unlocks'));
  assert.ok(client.calls.some((call) => call.eq?.[0] === 'user_id' && call.eq[1] === 'u1'));
  assert.equal(client.calls.find((call) => call.select).select, 'achievement_code');
  assert.deepEqual(await fetchUnlockedCodes('u1', fakeClient({ selectResult: { data: null, error: null } })), []);
});

test('progress.repo: los errores llegan como ProgressError con el código estable', async () => {
  const client = fakeClient({ rpcResult: { data: null, error: { code: '28000', message: 'not_authenticated' } } });
  await assert.rejects(() => fetchAchievements(client), (error) => error instanceof ProgressError && error.reason === 'not_authenticated');
  const technical = fakeClient({ rpcResult: { data: null, error: { code: '42501', message: 'permission denied' } } });
  await assert.rejects(() => fetchStats(technical), (error) => error instanceof ProgressError && error.reason === null);
});
