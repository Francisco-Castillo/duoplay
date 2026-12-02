import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { getClient, SupabaseUnavailableError } from '../src/core/supabase-client.js';
import { fetchLanguages, fetchCountries, verifyConnection } from '../src/data/catalogs.repo.js';
import { environments } from '../config/environments.js';

function fakeScope(hostname) {
  const calls = [];
  return { calls, location: { hostname }, supabase: { createClient: (...args) => { calls.push(args); return { marker: calls.length }; } } };
}

test('getClient: crea el cliente con PKCE y la clave pública del entorno, una sola vez', () => {
  const scope = fakeScope('localhost');
  const first = getClient(scope);
  assert.equal(getClient(scope), first);
  assert.equal(scope.calls.length, 1);
  const [url, key, options] = scope.calls[0];
  assert.equal(url, environments.dev.supabaseUrl);
  assert.equal(key, environments.dev.supabaseAnonKey);
  assert.equal(options.auth.flowType, 'pkce');
});

test('getClient: falla con motivo claro si falta la librería o la configuración', () => {
  const noLibrary = { location: { hostname: 'localhost' } };
  assert.throws(() => getClient(noLibrary), (error) => error instanceof SupabaseUnavailableError && error.reason === 'library-not-loaded');
  const unknownProject = { supabase: { createClient() { throw new Error('no debe llamarse'); } }, location: { hostname: 'localhost' } };
  const original = { ...environments.dev };
  environments.dev.supabaseUrl = null;
  try {
    assert.throws(() => getClient(unknownProject), (error) => error instanceof SupabaseUnavailableError && error.reason === 'not-configured');
  } finally {
    Object.assign(environments.dev, original);
  }
});

function fakeQueryClient(result) {
  const log = [];
  const query = (table) => ({
    select: (columns) => ({ order: (column) => { log.push({ table, columns, column }); return Promise.resolve(result); } }),
  });
  return { log, from: query };
}

test('catalogs.repo: lee languages y countries ordenados por código', async () => {
  const client = fakeQueryClient({ data: [{ code: 'es' }], error: null });
  assert.deepEqual(await fetchLanguages(client), [{ code: 'es' }]);
  await fetchCountries(client);
  assert.deepEqual(client.log.map((entry) => entry.table), ['languages', 'countries']);
  assert.ok(client.log.every((entry) => entry.column === 'code'));
});

test('catalogs.repo: verifyConnection informa éxito, vacío y error sin lanzar', async () => {
  const silence = console.error;
  console.error = () => {};
  try {
    assert.deepEqual(await verifyConnection(fakeQueryClient({ data: [{ code: 'es' }], error: null })), { ok: true });
    assert.deepEqual(await verifyConnection(fakeQueryClient({ data: [], error: null })), { ok: false });
    assert.deepEqual(await verifyConnection(fakeQueryClient({ data: null, error: { message: 'permission denied' } })), { ok: false });
  } finally {
    console.error = silence;
  }
});

function decodeJwtRole(token) {
  try {
    return JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString('utf8')).role;
  } catch {
    return undefined;
  }
}

test('seguridad: config solo contiene claves públicas (nunca secretas ni service_role)', () => {
  const source = readFileSync(new URL('../config/environments.js', import.meta.url), 'utf8').replace(/^\s*\/\/.*$/gm, '');
  assert.doesNotMatch(source, /service_role|sb_secret_/);
  for (const [name, environment] of Object.entries(environments)) {
    const key = environment.supabaseAnonKey;
    if (key === null) continue;
    const isPublishable = key.startsWith('sb_publishable_');
    const isAnonJwt = decodeJwtRole(key) === 'anon';
    assert.ok(isPublishable || isAnonJwt, `La clave de "${name}" no es publishable ni un JWT con rol anon`);
  }
});

test('seguridad: la CSP solo permite conectarse a los proyectos de Supabase configurados', () => {
  const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
  const connect = html.match(/connect-src ([^;"]*)/)[1].split(/\s+/);
  const configured = Object.values(environments).map((environment) => environment.supabaseUrl).filter(Boolean);
  for (const url of configured) {
    assert.ok(connect.includes(url), `Falta ${url} en connect-src`);
    assert.ok(connect.includes(url.replace('https://', 'wss://')), `Falta el wss:// de ${url}`);
  }
  assert.ok(!connect.some((source) => source.includes('*')), 'connect-src no debe usar comodines');
});
