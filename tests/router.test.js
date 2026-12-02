import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseHash, matchRoute, createRouter } from '../src/core/router.js';

test('parseHash: rutas, query y barras finales', () => {
  assert.equal(parseHash('#/about').path, '/about');
  assert.equal(parseHash('#/about/').path, '/about');
  assert.equal(parseHash('#about').path, '/about');
  assert.equal(parseHash('').path, '/');
  assert.equal(parseHash('#/').path, '/');
  assert.equal(parseHash('#/about?x=1').query.get('x'), '1');
});

test('matchRoute: coincide solo con rutas registradas', () => {
  const routes = { '/': { access: 'public', load: 'home' }, '/about': { access: 'private', load: 'about' } };
  assert.deepEqual(matchRoute(routes, '/about'), { path: '/about', access: 'private', load: 'about' });
  assert.equal(matchRoute(routes, '/nope'), null);
  assert.equal(matchRoute(routes, '/constructor'), null);
  assert.equal(matchRoute(routes, '/toString'), null);
});

function fakeWindow(initialHash) {
  const listeners = new Set();
  const win = {
    location: { hash: initialHash, replace(target) { win.location.hash = target; } },
    addEventListener: (type, listener) => type === 'hashchange' && listeners.add(listener),
    removeEventListener: (type, listener) => listeners.delete(listener),
    fire() { listeners.forEach((listener) => listener()); },
    listenerCount: () => listeners.size,
  };
  return win;
}

test('createRouter: resuelve la ruta inicial (recarga en #/about) y los cambios', () => {
  const win = fakeWindow('#/about');
  const seen = [];
  const router = createRouter({ routes: { '/': { load: 1 }, '/about': { load: 2 } }, onChange: (state) => seen.push(state), win });
  router.start();
  assert.equal(seen.at(-1).path, '/about');
  assert.equal(seen.at(-1).route.load, 2);
  win.location.hash = '#/desconocida';
  win.fire();
  assert.equal(seen.at(-1).route, null);
  router.stop();
  assert.equal(win.listenerCount(), 0);
});

test('createRouter: sin hash redirige a #/ sin duplicar historial', () => {
  const win = fakeWindow('');
  const seen = [];
  createRouter({ routes: { '/': { load: 1 } }, onChange: (state) => seen.push(state), win }).start();
  assert.equal(win.location.hash, '#/');
  assert.equal(seen.length, 0);
  win.fire();
  assert.equal(seen.at(-1).path, '/');
});
