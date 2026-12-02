import { test } from 'node:test';
import assert from 'node:assert/strict';
import { resolveAccess, ACCESS, LOGIN_PATH, AUTHENTICATED_HOME } from '../src/core/access.js';
import { reduceAuthEvent, isSameSession, initialSessionState, startSession } from '../src/core/session.js';
import { createStore } from '../src/core/store.js';
import { parseAuthRedirect, cleanAuthRedirectUrl } from '../src/core/auth-redirect.js';

const route = (access) => ({ path: '/x', access, load() {} });

test('access: ruta privada sin sesión redirige al login', () => {
  assert.deepEqual(resolveAccess(route(ACCESS.PRIVATE), 'anonymous'), { allowed: false, redirect: LOGIN_PATH });
  assert.deepEqual(resolveAccess(route(ACCESS.PRIVATE), 'authenticated'), { allowed: true });
});

test('access: ruta de invitados con sesión redirige al inicio autenticado', () => {
  assert.deepEqual(resolveAccess(route(ACCESS.GUEST), 'authenticated'), { allowed: false, redirect: AUTHENTICATED_HOME });
  assert.deepEqual(resolveAccess(route(ACCESS.GUEST), 'anonymous'), { allowed: true });
});

test('access: pública siempre; ruta desconocida permitida; mientras carga la sesión se espera', () => {
  for (const status of ['loading', 'anonymous', 'authenticated']) assert.equal(resolveAccess(route(ACCESS.PUBLIC), status).allowed, status !== 'loading');
  assert.deepEqual(resolveAccess(null, 'anonymous'), { allowed: true });
  assert.deepEqual(resolveAccess(route(ACCESS.PRIVATE), 'loading'), { allowed: false, wait: true });
});

const session = { user: { id: 'u1', email: 'a@b.co' }, access_token: 'secreto' };

test('session: eventos de Supabase a estado, sin guardar tokens', () => {
  const signedIn = reduceAuthEvent(initialSessionState, 'SIGNED_IN', session);
  assert.deepEqual(signedIn, { status: 'authenticated', userId: 'u1', email: 'a@b.co', recovery: false, available: true });
  assert.ok(!JSON.stringify(signedIn).includes('secreto'));
  const out = reduceAuthEvent(signedIn, 'SIGNED_OUT', null);
  assert.deepEqual([out.status, out.userId, out.email], ['anonymous', null, null]);
});

test('session: la recuperación de contraseña se marca y se limpia', () => {
  const recovery = reduceAuthEvent(initialSessionState, 'PASSWORD_RECOVERY', session);
  assert.equal(recovery.recovery, true);
  assert.equal(reduceAuthEvent(recovery, 'TOKEN_REFRESHED', session).recovery, true);
  assert.equal(reduceAuthEvent(recovery, 'USER_UPDATED', session).recovery, false);
  assert.equal(reduceAuthEvent(recovery, 'SIGNED_OUT', null).recovery, false);
});

test('session: un refresco de token no cambia el estado (no se re-renderiza)', () => {
  const signedIn = reduceAuthEvent(initialSessionState, 'SIGNED_IN', session);
  assert.ok(isSameSession(signedIn, reduceAuthEvent(signedIn, 'TOKEN_REFRESHED', { ...session, access_token: 'otro' })));
});

test('startSession: se suscribe antes de pedir la sesión y publica el estado', async () => {
  const order = [];
  let listener;
  const auth = {
    onChange: (callback) => { order.push('onChange'); listener = callback; return () => order.push('unsubscribe'); },
    getSession: async () => { order.push('getSession'); return session; },
  };
  const store = createStore({ session: initialSessionState });
  const unsubscribe = await startSession({ store, auth });
  assert.deepEqual(order, ['onChange', 'getSession']);
  assert.equal(store.get().session.status, 'authenticated');
  listener('PASSWORD_RECOVERY', session);
  assert.equal(store.get().session.recovery, true);
  listener('SIGNED_OUT', null);
  assert.equal(store.get().session.status, 'anonymous');
  unsubscribe();
  assert.deepEqual(order.at(-1), 'unsubscribe');
});

test('startSession: si Supabase no está disponible queda anónima y avisa available=false', async () => {
  const silence = console.error;
  console.error = () => {};
  try {
    const store = createStore({ session: initialSessionState });
    await startSession({ store, auth: { onChange() { throw new Error('sin librería'); }, getSession: async () => null } });
    assert.deepEqual([store.get().session.status, store.get().session.available], ['anonymous', false]);
  } finally {
    console.error = silence;
  }
});

test('auth-redirect: detecta código, errores en query o fragmento y rutas internas', () => {
  assert.deepEqual(parseAuthRedirect('?code=abc', '#/'), { kind: 'code' });
  assert.deepEqual(parseAuthRedirect('', '#error=access_denied&error_code=otp_expired&error_description=x'), { kind: 'error', code: 'otp_expired' });
  assert.deepEqual(parseAuthRedirect('?error=access_denied&error_code=otp_expired', ''), { kind: 'error', code: 'otp_expired' });
  assert.equal(parseAuthRedirect('', '#/about'), null);
  assert.equal(parseAuthRedirect('', ''), null);
  assert.equal(parseAuthRedirect('?x=1', '#/error_code=no-es-un-error'), null);
});

test('auth-redirect: limpia la URL conservando solo una ruta interna', () => {
  const calls = [];
  const win = (hash) => ({ location: { pathname: '/duoplay/', hash }, history: { replaceState: (...args) => calls.push(args[2]) } });
  cleanAuthRedirectUrl(win('#/about'));
  cleanAuthRedirectUrl(win('#error=access_denied'));
  cleanAuthRedirectUrl(win('#error=x'), '/login');
  assert.deepEqual(calls, ['/duoplay/#/about', '/duoplay/', '/duoplay/#/login']);
});
