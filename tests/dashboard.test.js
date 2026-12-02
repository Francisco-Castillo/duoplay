import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DASHBOARD_STATE, dashboardState } from '../src/services/dashboard-state.js';
import { XP_PER_LEVEL, levelProgress } from '../src/services/level-progress.js';
import { AUTHENTICATED_HOME } from '../src/core/access.js';

const complete = { display_name: 'Ana', country_code: 'AR', native_language: 'es' };
const incomplete = { display_name: 'Ana', country_code: null, native_language: null };
const none = { status: 'none', couple: null, partnerId: null };

test('dashboard-state: sin pareja depende de si el perfil está completo', () => {
  assert.equal(dashboardState(complete, none), DASHBOARD_STATE.NO_COUPLE);
  assert.equal(dashboardState(incomplete, none), DASHBOARD_STATE.PROFILE_INCOMPLETE);
});

test('dashboard-state: pendiente y activa mandan sobre la completitud del perfil', () => {
  assert.equal(dashboardState(incomplete, { status: 'pending' }), DASHBOARD_STATE.PENDING);
  assert.equal(dashboardState(complete, { status: 'active' }), DASHBOARD_STATE.ACTIVE);
});

test('dashboard-state: una pareja archivada se trata como sin pareja', () => {
  assert.equal(dashboardState(complete, { status: 'archived' }), DASHBOARD_STATE.NO_COUPLE);
});

test('level-progress: empieza en nivel 1 con 0 XP', () => {
  assert.deepEqual(levelProgress(0), { xp: 0, level: 1, xpIntoLevel: 0, xpForNextLevel: XP_PER_LEVEL, ratio: 0 });
});

test('level-progress: sube de nivel cada XP_PER_LEVEL y calcula el avance dentro del nivel', () => {
  assert.equal(levelProgress(XP_PER_LEVEL - 1).level, 1);
  const next = levelProgress(XP_PER_LEVEL);
  assert.deepEqual([next.level, next.xpIntoLevel, next.ratio], [2, 0, 0]);
  assert.equal(levelProgress(250).ratio, 0.5);
});

test('level-progress: valores inválidos o negativos cuentan como 0', () => {
  for (const bad of [-5, NaN, undefined, null, Infinity]) assert.equal(levelProgress(bad).xp, 0, String(bad));
  assert.equal(levelProgress(12.9).xp, 12);
});

test('el inicio autenticado es el dashboard', () => {
  assert.equal(AUTHENTICATED_HOME, '/');
});
