import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import * as auth from '../src/data/auth.repo.js';
import { EDITABLE_COLUMNS, pickEditable, fetchMyProfile, updateMyProfile } from '../src/data/profiles.repo.js';
import { validateEmail, validatePassword, validateDisplayName, collectErrors } from '../src/services/validation.js';
import { authErrorKey } from '../src/services/auth-errors.js';
import { SupabaseUnavailableError } from '../src/core/supabase-client.js';

function fakeAuthClient(overrides = {}) {
  const calls = [];
  const record = (name, result = { data: {}, error: null }) => async (...args) => { calls.push({ name, args }); return result; };
  return {
    calls,
    auth: {
      signUp: record('signUp'),
      signInWithPassword: record('signInWithPassword'),
      signOut: record('signOut', { error: null }),
      resend: record('resend'),
      resetPasswordForEmail: record('resetPasswordForEmail'),
      updateUser: record('updateUser'),
      getSession: record('getSession', { data: { session: { user: { id: 'u1' } } }, error: null }),
      onAuthStateChange: (callback) => { calls.push({ name: 'onAuthStateChange' }); return { data: { subscription: { unsubscribe: () => calls.push({ name: 'unsubscribe' }) } } }; },
      ...overrides,
    },
  };
}

test('auth.repo: registro envía metadatos para el trigger y la URL de retorno sin hash', async () => {
  const client = fakeAuthClient();
  await auth.signUp({ email: 'a@b.co', password: 'x'.repeat(8), displayName: 'Ana', uiLanguage: 'pl', redirectTo: 'https://x.test/duoplay/' }, client);
  const [payload] = client.calls[0].args;
  assert.equal(payload.options.emailRedirectTo, 'https://x.test/duoplay/');
  assert.deepEqual(payload.options.data, { display_name: 'Ana', ui_language: 'pl' });
});

test('auth.repo: buildRedirectUrl usa origen y ruta, sin hash ni query', () => {
  assert.equal(auth.buildRedirectUrl({ origin: 'https://x.github.io', pathname: '/duoplay/', hash: '#/login', search: '?code=1' }), 'https://x.github.io/duoplay/');
});

test('auth.repo: operaciones de sesión y claves de correo', async () => {
  const client = fakeAuthClient();
  await auth.signIn({ email: 'a@b.co', password: 'pw' }, client);
  await auth.resendConfirmation({ email: 'a@b.co', redirectTo: 'r' }, client);
  await auth.requestPasswordReset({ email: 'a@b.co', redirectTo: 'r' }, client);
  await auth.updatePassword({ password: 'nueva-clave' }, client);
  await auth.signOut(client);
  assert.deepEqual(client.calls.map((call) => call.name), ['signInWithPassword', 'resend', 'resetPasswordForEmail', 'updateUser', 'signOut']);
  assert.equal(client.calls[1].args[0].type, 'signup');
  assert.deepEqual(client.calls[3].args[0], { password: 'nueva-clave' });
  assert.equal((await auth.getSession(client)).user.id, 'u1');
});

test('auth.repo: los errores de Supabase llegan como AuthError con código', async () => {
  const client = fakeAuthClient({ signInWithPassword: async () => ({ data: null, error: { message: 'x', code: 'invalid_credentials', status: 400 } }) });
  await assert.rejects(() => auth.signIn({ email: 'a@b.co', password: 'pw' }, client), (error) => error instanceof auth.AuthError && error.code === 'invalid_credentials');
});

test('auth.repo: onChange devuelve una función para cancelar la suscripción', () => {
  const client = fakeAuthClient();
  const stop = auth.onChange(() => {}, client);
  stop();
  assert.deepEqual(client.calls.map((call) => call.name), ['onAuthStateChange', 'unsubscribe']);
});

test('profiles.repo: solo se envían columnas editables', async () => {
  assert.deepEqual(pickEditable({ display_name: 'A', id: 'otro', created_at: 'x', timezone: 'UTC', xp: 99 }), { display_name: 'A', timezone: 'UTC' });
  let sent;
  const client = { from: () => ({ update: (payload) => { sent = payload; return { eq: () => ({ select: () => ({ single: async () => ({ data: payload, error: null }) }) }) }; } }) };
  await updateMyProfile('u1', { display_name: 'A', id: 'otro' }, client);
  assert.deepEqual(sent, { display_name: 'A' });
  await assert.rejects(() => updateMyProfile('u1', { id: 'otro' }, client));
});

test('profiles.repo: fetchMyProfile filtra por id y propaga errores', async () => {
  const filters = [];
  const ok = { from: () => ({ select: () => ({ eq: (column, value) => { filters.push([column, value]); return { maybeSingle: async () => ({ data: { id: 'u1' }, error: null }) }; } }) }) };
  assert.deepEqual(await fetchMyProfile('u1', ok), { id: 'u1' });
  assert.deepEqual(filters, [['id', 'u1']]);
  const failing = { from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => ({ data: null, error: { message: 'denegado' } }) }) }) }) };
  await assert.rejects(() => fetchMyProfile('u1', failing));
});

test('profiles.repo: EDITABLE_COLUMNS coincide con el GRANT UPDATE de la migración 0002', () => {
  const sql = readFileSync(new URL('../supabase/migrations/0002_grants_and_rls.sql', import.meta.url), 'utf8');
  const granted = sql.match(/grant update \(([^)]*)\)/)[1].split(',').map((column) => column.trim()).sort();
  assert.deepEqual([...EDITABLE_COLUMNS].sort(), granted);
});

test('validation: correo, contraseña y nombre', () => {
  assert.equal(validateEmail(' ana@correo.com '), null);
  for (const bad of ['', 'ana', 'ana@', 'a b@c.d', 'ana@correo']) assert.equal(validateEmail(bad), 'validation.email.invalid');
  assert.equal(validatePassword('1234567'), 'validation.password.tooShort');
  assert.equal(validatePassword('12345678'), null);
  assert.equal(validatePassword('x'.repeat(73)), 'validation.password.tooLong');
  assert.equal(validateDisplayName('   '), 'validation.displayName.required');
  assert.equal(validateDisplayName('x'.repeat(41)), 'validation.displayName.tooLong');
  assert.equal(validateDisplayName(' Zażółć '), null);
  assert.deepEqual(collectErrors({ email: null, password: 'validation.password.tooShort' }), { password: 'validation.password.tooShort' });
});

test('auth-errors: códigos de Supabase a claves i18n, sin exponer mensajes crudos', () => {
  assert.equal(authErrorKey({ code: 'invalid_credentials' }), 'auth.errors.invalidCredentials');
  assert.equal(authErrorKey({ code: 'email_not_confirmed' }), 'auth.errors.emailNotConfirmed');
  assert.equal(authErrorKey({ code: 'over_email_send_rate_limit' }), 'auth.errors.rateLimited');
  assert.equal(authErrorKey({ status: 429 }), 'auth.errors.rateLimited');
  assert.equal(authErrorKey({ code: 'otp_expired' }), 'auth.errors.linkExpired');
  assert.equal(authErrorKey({ isNetwork: true }), 'auth.errors.network');
  assert.equal(authErrorKey(new SupabaseUnavailableError('library-not-loaded')), 'auth.errors.unavailable');
  assert.equal(authErrorKey({ code: 'algo_raro', message: 'detalle interno' }), 'auth.errors.unknown');
});

// Guardia de i18n: toda clave de traducción usada en el código existe en es.json y en pl.json.
test('i18n: todas las claves usadas en src/ existen en es y pl', async () => {
  const { readdirSync, statSync } = await import('node:fs');
  const files = [];
  const walk = (directory) => {
    for (const entry of readdirSync(directory)) {
      const path = `${directory}/${entry}`;
      if (statSync(path).isDirectory()) walk(path);
      else if (path.endsWith('.js')) files.push(path);
    }
  };
  walk(new URL('../src', import.meta.url).pathname);

  const read = (code) => JSON.parse(readFileSync(new URL(`../src/i18n/locales/${code}.json`, import.meta.url), 'utf8'));
  const has = (dictionary, key) => key.split('.').reduce((node, part) => node?.[part], dictionary) !== undefined;
  const pattern = /'((?:app|nav|header|home|about|notFound|errors|auth|validation|profile|couple)\.[A-Za-z]+(?:\.[A-Za-z]+)*)'/g;
  const dictionaries = { es: read('es'), pl: read('pl') };
  const missing = [];
  for (const file of files) {
    for (const [, key] of readFileSync(file, 'utf8').matchAll(pattern)) {
      for (const [code, dictionary] of Object.entries(dictionaries)) if (!has(dictionary, key)) missing.push(`${code}:${key} (${file})`);
    }
  }
  assert.deepEqual(missing, []);
});
