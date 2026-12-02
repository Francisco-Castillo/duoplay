import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { AccountError, deleteMyAccount } from '../src/data/account.repo.js';
import { signOutLocal } from '../src/data/auth.repo.js';
import { deletionErrorKey, isDeletionConfirmed } from '../src/services/account-deletion.js';
import { SupabaseUnavailableError } from '../src/core/supabase-client.js';

test('confirmación: exige el propio correo, sin distinguir mayúsculas ni espacios en los bordes', () => {
  assert.equal(isDeletionConfirmed('ana@example.com', 'ana@example.com'), true);
  assert.equal(isDeletionConfirmed('  ANA@Example.com ', 'ana@example.com'), true);
  assert.equal(isDeletionConfirmed('otra@example.com', 'ana@example.com'), false);
  assert.equal(isDeletionConfirmed('', 'ana@example.com'), false);
  assert.equal(isDeletionConfirmed('', ''), false);
  assert.equal(isDeletionConfirmed('x', null), false);
  assert.equal(isDeletionConfirmed(undefined, undefined), false);
});

test('errores de eliminación a claves i18n', () => {
  assert.equal(deletionErrorKey(new SupabaseUnavailableError('x')), 'auth.errors.unavailable');
  assert.equal(deletionErrorKey({ isNetwork: true }), 'auth.errors.network');
  assert.equal(deletionErrorKey(new TypeError('x')), 'auth.errors.network');
  assert.equal(deletionErrorKey({ reason: 'not_authenticated' }), 'profile.delete.errors.notAuthenticated');
  assert.equal(deletionErrorKey({ reason: 'otra' }), 'profile.delete.errors.generic');
});

test('account.repo: llama a delete_my_account sin parámetros y devuelve el resultado', async () => {
  const calls = [];
  const client = { rpc: async (...args) => { calls.push(args); return { data: { couple: 'archived' }, error: null }; } };
  assert.deepEqual(await deleteMyAccount(client), { couple: 'archived' });
  assert.deepEqual(calls, [['delete_my_account']]);
});

test('account.repo: un error del servidor se convierte en AccountError con su código', async () => {
  const client = { rpc: async () => ({ data: null, error: { code: '28000', message: 'not_authenticated' } }) };
  await assert.rejects(deleteMyAccount(client), (error) => error instanceof AccountError && error.reason === 'not_authenticated');
});

test('auth.repo: signOutLocal cierra solo la sesión local', async () => {
  const calls = [];
  await signOutLocal({ auth: { signOut: async (options) => { calls.push(options); return { error: null }; } } });
  assert.deepEqual(calls, [{ scope: 'local' }]);
});

test('claves i18n de la eliminación usadas por la vista existen en es y pl', () => {
  const source = readFileSync(new URL('../src/views/profile/delete-account.js', import.meta.url), 'utf8');
  const keys = [...source.matchAll(/t\('(profile\.delete\.[\w.]+)'/g)].map((m) => m[1]);
  keys.push(...['couple', 'profile', 'irreversible'].map((k) => `profile.delete.effects.${k}`));
  for (const locale of ['es', 'pl']) {
    const json = JSON.parse(readFileSync(new URL(`../src/i18n/locales/${locale}.json`, import.meta.url), 'utf8'));
    for (const key of keys) {
      const value = key.split('.').reduce((node, part) => node?.[part], json);
      assert.equal(typeof value, 'string', `${locale}: falta ${key}`);
    }
  }
});
