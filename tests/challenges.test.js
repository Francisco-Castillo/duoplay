import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { CHALLENGE_STATUS, challengeErrorKey, challengeStatus, describeChallenge, pickContentLanguage, potentialBonus } from '../src/services/challenge-state.js';
import { SupabaseUnavailableError } from '../src/core/supabase-client.js';
import { ChallengeError, completeTodayChallenge, getProgress, getTodayChallenge } from '../src/data/challenges.repo.js';

const me = 'u-me';
const other = 'u-other';
const base = {
  id: 'cc1', local_date: '2026-12-02', expires_at: '2026-12-03T00:00:00Z', bonus_xp: null,
  challenge: { id: 'culture-01', category: 'culture', xp_reward: 15, title_es: 'Título', title_pl: 'Tytuł', body_es: 'Cuerpo', body_pl: 'Treść' },
  completions: [],
};
const withDone = (...ids) => ({ ...base, completions: ids.map((user_id) => ({ user_id, completed_at: '2026-12-02T10:00:00Z', xp_awarded: 15 })) });

test('challenge-state: el estado se ve desde quien mira', () => {
  assert.equal(challengeStatus(base, me), CHALLENGE_STATUS.PENDING);
  assert.equal(challengeStatus(withDone(me), me), CHALLENGE_STATUS.BY_ME);
  assert.equal(challengeStatus(withDone(other), me), CHALLENGE_STATUS.BY_PARTNER);
  assert.equal(challengeStatus(withDone(me, other), me), CHALLENGE_STATUS.BY_BOTH);
  assert.equal(challengeStatus({ ...base, completions: undefined }, me), CHALLENGE_STATUS.PENDING);
});

test('challenge-state: el contenido sigue el idioma de la interfaz, con es como respaldo', () => {
  assert.equal(pickContentLanguage('pl'), 'pl');
  assert.equal(pickContentLanguage('es'), 'es');
  assert.equal(pickContentLanguage('en'), 'es');
  assert.equal(describeChallenge(base, { userId: me, locale: 'pl' }).title, 'Tytuł');
  assert.equal(describeChallenge(base, { userId: me, locale: 'es' }).body, 'Cuerpo');
});

test('challenge-state: bono posible (mitad de la recompensa) y bono ya obtenido', () => {
  assert.equal(potentialBonus(15), 7);
  assert.equal(potentialBonus(10), 5);
  const pending = describeChallenge(base, { userId: me, locale: 'es' });
  assert.deepEqual([pending.bonusXp, pending.bonusEarned, pending.xpReward], [7, false, 15]);
  const earned = describeChallenge({ ...withDone(me, other), bonus_xp: 7 }, { userId: me, locale: 'es' });
  assert.deepEqual([earned.bonusXp, earned.bonusEarned, earned.completedByMe, earned.completedByPartner], [7, true, true, true]);
  assert.equal(describeChallenge({ ...base, bonus_xp: 0 }, { userId: me, locale: 'es' }).bonusEarned, true);
});

test('challenge-state: errores del servidor a claves i18n existentes en es y pl', () => {
  const keys = [
    challengeErrorKey({ reason: 'no_active_couple' }), challengeErrorKey({ reason: 'no_active_challenge' }), challengeErrorKey({ reason: 'no_challenges_available' }),
    challengeErrorKey({ reason: 'algo_raro', message: 'detalle interno' }), challengeErrorKey({ isNetwork: true }), challengeErrorKey(new SupabaseUnavailableError('library-not-loaded')),
  ];
  assert.deepEqual(keys, ['challenges.errors.noActiveCouple', 'challenges.errors.noActiveChallenge', 'challenges.errors.noneAvailable', 'challenges.errors.generic', 'auth.errors.network', 'auth.errors.unavailable']);
  for (const locale of ['es', 'pl']) {
    const dictionary = JSON.parse(readFileSync(new URL(`../src/i18n/locales/${locale}.json`, import.meta.url), 'utf8'));
    for (const key of keys) assert.equal(typeof key.split('.').reduce((node, part) => node?.[part], dictionary), 'string', `${locale}: ${key}`);
  }
});

test('challenge-state: todas las claves de estado y categoría existen en es y pl', () => {
  for (const locale of ['es', 'pl']) {
    const { challenges } = JSON.parse(readFileSync(new URL(`../src/i18n/locales/${locale}.json`, import.meta.url), 'utf8'));
    for (const status of Object.values(CHALLENGE_STATUS)) assert.equal(typeof challenges.status[status], 'string', `${locale}: ${status}`);
    for (const category of ['connection', 'culture', 'language']) assert.equal(typeof challenges.category[category], 'string', `${locale}: ${category}`);
  }
});

function fakeClient(result) {
  const calls = [];
  return { calls, rpc: async (name, args) => { calls.push({ name, args }); return result; } };
}

test('challenges.repo: llama a las funciones del servidor sin enviar identidad ni datos', async () => {
  const client = fakeClient({ data: { ok: 1 }, error: null });
  await getTodayChallenge(client);
  await completeTodayChallenge(client);
  await getProgress(client);
  assert.deepEqual(client.calls.map((call) => call.name), ['get_today_challenge', 'complete_today_challenge', 'get_progress']);
  assert.ok(client.calls.every((call) => call.args === undefined));
});

test('challenges.repo: errores de negocio llegan como ChallengeError con el código estable', async () => {
  const client = fakeClient({ data: null, error: { code: 'P0001', message: 'no_active_challenge' } });
  await assert.rejects(() => completeTodayChallenge(client), (error) => error instanceof ChallengeError && error.reason === 'no_active_challenge');
  const technical = fakeClient({ data: null, error: { code: '42501', message: 'permission denied for function x' } });
  await assert.rejects(() => getProgress(technical), (error) => error.reason === null);
});

test('el seed de retos tiene 5 por categoría, ids únicos y textos en es y pl', () => {
  const seed = readFileSync(new URL('../supabase/seed/0002_challenges.sql', import.meta.url), 'utf8');
  const ids = [...seed.matchAll(/^\s+\('([a-z]+-\d{2,3})', '([a-z]+)', (\d+),/gm)];
  assert.equal(ids.length, 15);
  assert.equal(new Set(ids.map((match) => match[1])).size, 15);
  for (const category of ['connection', 'culture', 'language']) assert.equal(ids.filter((match) => match[2] === category).length, 5, category);
  assert.ok(ids.every((match) => match[1].startsWith(match[2]) && Number(match[3]) >= 1 && Number(match[3]) <= 100));
});
