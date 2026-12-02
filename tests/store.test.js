import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createStore } from '../src/core/store.js';
import { selectEnvironmentName, getEnvironment, isEnvironmentConfigured } from '../config/environments.js';
import { getSupabaseStatus, isLibraryLoaded } from '../src/core/supabase-client.js';

test('store: get, set parcial y suscripción', () => {
  const store = createStore({ locale: 'es', route: '/' });
  const calls = [];
  const unsubscribe = store.subscribe((state, previous, keys) => calls.push({ state, previous, keys }));
  store.set({ locale: 'pl' });
  assert.equal(store.get().locale, 'pl');
  assert.equal(store.get().route, '/');
  assert.equal(calls.length, 1);
  assert.deepEqual(calls[0].keys, ['locale']);
  assert.equal(calls[0].previous.locale, 'es');
  unsubscribe();
  store.set({ locale: 'es' });
  assert.equal(calls.length, 1);
});

test('store: no notifica si nada cambió', () => {
  const store = createStore({ locale: 'es' });
  let count = 0;
  store.subscribe(() => count++);
  store.set({ locale: 'es' });
  assert.equal(count, 0);
});

test('entornos: localhost es dev; cualquier otro host es prod', () => {
  assert.equal(selectEnvironmentName('localhost'), 'dev');
  assert.equal(selectEnvironmentName('127.0.0.1'), 'dev');
  assert.equal(selectEnvironmentName('francisco-castillo.github.io'), 'prod');
  assert.equal(getEnvironment('localhost').name, 'dev');
});

test('entornos: dev y prod (temporalmente el mismo proyecto) están configurados', () => {
  assert.equal(isEnvironmentConfigured(getEnvironment('localhost')), true);
  assert.equal(isEnvironmentConfigured(getEnvironment('francisco-castillo.github.io')), true);
  assert.equal(isEnvironmentConfigured({ supabaseUrl: 'https://x.supabase.co', supabaseAnonKey: 'k' }), true);
  assert.equal(isEnvironmentConfigured({ supabaseUrl: null, supabaseAnonKey: 'k' }), false);
});

test('supabase-client: detecta si la librería está o no cargada', () => {
  assert.equal(isLibraryLoaded({}), false);
  assert.equal(isLibraryLoaded({ supabase: {} }), false);
  assert.equal(isLibraryLoaded({ supabase: { createClient() {} } }), true);
  const status = getSupabaseStatus({ location: { hostname: 'localhost' } });
  assert.deepEqual(status, { libraryLoaded: false, environmentName: 'dev', configured: true });
});
