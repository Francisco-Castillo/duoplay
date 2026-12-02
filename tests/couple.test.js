import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { formatInviteCode, isValidInviteCode, normalizeInviteCode } from '../src/services/invite-code.js';
import { COUPLE_STATUS, coupleSignature, coupleStatus, isInviteExpired, selectCurrentCouple } from '../src/services/couple-status.js';
import { coupleErrorKey, joinReasonKey } from '../src/services/couple-errors.js';
import { SupabaseUnavailableError } from '../src/core/supabase-client.js';
import { CoupleError, createCouple, fetchMyCouples, fetchPartnerProfile, joinCouple, leaveCouple, regenerateInvite, updateCoupleTimezone } from '../src/data/couples.repo.js';

test('invite-code: normaliza mayúsculas, espacios y guiones', () => {
  assert.equal(normalizeInviteCode(' abcd-efgh '), 'ABCDEFGH');
  assert.equal(normalizeInviteCode(null), '');
  assert.equal(formatInviteCode('abcdefgh'), 'ABCD-EFGH');
  assert.equal(formatInviteCode('abc'), 'ABC');
});

test('invite-code: valida el alfabeto sin ambiguos y la longitud', () => {
  for (const good of ['ABCDEFGH', 'abcd-efgh', 'WXYZ 2345', 'JKMN-PQRS']) assert.equal(isValidInviteCode(good), true, good);
  for (const bad of ['', 'ABCDEFG', 'ABCDEFGHJ', 'ABCDEFG0', 'ABCDEFGO', 'ABCDEFG1', 'ABCDEFGI', 'ABCDEFGL', 'ABCDEFG!', null]) assert.equal(isValidInviteCode(bad), false, String(bad));
});

const me = 'u-me';
const other = 'u-other';
const pending = { id: 'c1', created_at: '2026-01-02', activated_at: null, ended_at: null, invite_code: 'ABCDEFGH', invite_expires_at: '2026-02-01T00:00:00Z', couple_members: [{ user_id: me, slot: 1, left_at: null }] };
const active = { id: 'c2', created_at: '2026-01-03', activated_at: '2026-01-04', ended_at: null, invite_code: null, couple_members: [{ user_id: me, slot: 1, left_at: null }, { user_id: other, slot: 2, left_at: null }] };
const archived = { id: 'c0', created_at: '2025-01-01', activated_at: '2025-01-02', ended_at: '2025-06-01', couple_members: [{ user_id: me, slot: 1, left_at: '2025-06-01' }, { user_id: other, slot: 2, left_at: '2025-06-01' }] };

test('couple-status: estado derivado de las fechas', () => {
  assert.equal(coupleStatus(pending), COUPLE_STATUS.PENDING);
  assert.equal(coupleStatus(active), COUPLE_STATUS.ACTIVE);
  assert.equal(coupleStatus(archived), COUPLE_STATUS.ARCHIVED);
});

test('couple-status: la pareja vigente es la de la fila sin left_at; las archivadas no cuentan', () => {
  assert.deepEqual(selectCurrentCouple([], me), { status: 'none', couple: null, partnerId: null });
  assert.deepEqual(selectCurrentCouple([archived], me), { status: 'none', couple: null, partnerId: null });
  assert.deepEqual(selectCurrentCouple([pending, archived], me), { status: 'pending', couple: pending, partnerId: null });
  const current = selectCurrentCouple([active, archived], me);
  assert.deepEqual([current.status, current.couple.id, current.partnerId], ['active', 'c2', other]);
  assert.equal(selectCurrentCouple([active], 'u-tercero').status, 'none');
});

test('couple-status: vencimiento y firma de cambios', () => {
  assert.equal(isInviteExpired(pending, Date.parse('2026-01-31T00:00:00Z')), false);
  assert.equal(isInviteExpired(pending, Date.parse('2026-02-01T00:00:00Z')), true);
  assert.equal(isInviteExpired(active), false);
  const before = selectCurrentCouple([pending], me);
  assert.equal(coupleSignature(before), coupleSignature(selectCurrentCouple([{ ...pending }], me)));
  assert.notEqual(coupleSignature(before), coupleSignature(selectCurrentCouple([{ ...pending, invite_code: 'ZZZZZZZZ' }], me)));
  assert.notEqual(coupleSignature(before), coupleSignature(selectCurrentCouple([active], me)));
  assert.equal(coupleSignature(selectCurrentCouple([], me)), 'none');
});

test('couple-errors: códigos del servidor a claves i18n, sin mostrar mensajes crudos', () => {
  assert.equal(coupleErrorKey({ reason: 'profile_incomplete' }), 'couple.errors.profileIncomplete');
  assert.equal(coupleErrorKey({ reason: 'already_in_couple' }), 'couple.errors.alreadyInCouple');
  assert.equal(coupleErrorKey({ reason: 'invalid_timezone' }), 'profile.errors.timezoneInvalid');
  assert.equal(coupleErrorKey({ reason: 'no_pending_couple' }), 'couple.errors.noPendingCouple');
  assert.equal(coupleErrorKey({ isNetwork: true }), 'auth.errors.network');
  assert.equal(coupleErrorKey(new SupabaseUnavailableError('library-not-loaded')), 'auth.errors.unavailable');
  assert.equal(coupleErrorKey({ reason: 'algo_raro', message: 'detalle interno' }), 'couple.errors.generic');
  assert.equal(joinReasonKey('invalid_code'), 'couple.join.invalidCode');
  assert.equal(joinReasonKey('rate_limited'), 'couple.join.rateLimited');
  assert.equal(joinReasonKey('otro'), 'couple.errors.generic');
});

function fakeClient({ rpcResult = { data: null, error: null }, selectResult = { data: [], error: null } } = {}) {
  const calls = [];
  const builder = (table) => {
    const chain = {
      select: (columns) => { calls.push({ table, select: columns }); return chain; },
      order: (column, options) => { calls.push({ order: [column, options] }); return Promise.resolve(selectResult); },
      eq: (column, value) => { calls.push({ eq: [column, value] }); return chain; },
      maybeSingle: () => Promise.resolve(selectResult),
    };
    return chain;
  };
  return { calls, from: builder, rpc: async (name, args) => { calls.push({ rpc: name, args }); return rpcResult; } };
}

test('couples.repo: las operaciones llaman a las funciones del servidor sin enviar identidad', async () => {
  const client = fakeClient({ rpcResult: { data: { ok: true, couple_id: 'c9' }, error: null } });
  await createCouple({ kind: 'national', timezone: 'UTC' }, client);
  assert.deepEqual(await joinCouple('ABCD-EFGH', client), { ok: true, coupleId: 'c9' });
  await regenerateInvite(client);
  await updateCoupleTimezone('Europe/Warsaw', client);
  await leaveCouple(client);
  assert.deepEqual(client.calls.map((call) => call.rpc), ['create_couple', 'join_couple', 'regenerate_invite', 'update_couple_timezone', 'leave_couple']);
  assert.deepEqual(client.calls[3].args, { p_timezone: 'Europe/Warsaw' });
  assert.deepEqual(client.calls[0].args, { p_kind: 'national', p_timezone: 'UTC' });
  assert.deepEqual(client.calls[1].args, { p_code: 'ABCD-EFGH' });
  assert.ok(client.calls.every((call) => !JSON.stringify(call.args ?? {}).match(/user|uid|created_by/i)));
});

test('couples.repo: joinCouple devuelve el motivo del rechazo sin lanzar excepción', async () => {
  const client = fakeClient({ rpcResult: { data: { ok: false, reason: 'invalid_code' }, error: null } });
  assert.deepEqual(await joinCouple('ZZZZZZZZ', client), { ok: false, reason: 'invalid_code' });
});

test('couples.repo: errores de negocio llegan como CoupleError con el código estable', async () => {
  const client = fakeClient({ rpcResult: { data: null, error: { code: 'P0001', message: 'already_in_couple' } } });
  await assert.rejects(() => createCouple({ kind: 'national', timezone: 'UTC' }, client), (error) => error instanceof CoupleError && error.reason === 'already_in_couple');
  const technical = fakeClient({ rpcResult: { data: null, error: { code: '42501', message: 'permission denied for function x' } } });
  await assert.rejects(() => leaveCouple(technical), (error) => error.reason === null);
});

test('couples.repo: lecturas piden columnas explícitas (nunca *) y el perfil de la pareja por id', async () => {
  const client = fakeClient({ selectResult: { data: [], error: null } });
  await fetchMyCouples(client);
  await fetchPartnerProfile('u2', client);
  const selects = client.calls.filter((call) => call.select).map((call) => call.select);
  assert.ok(selects.every((columns) => !columns.includes('*')));
  assert.ok(!selects.some((columns) => /email/.test(columns)));
  assert.deepEqual(client.calls.find((call) => call.eq).eq, ['id', 'u2']);
});
