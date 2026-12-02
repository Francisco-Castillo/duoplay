import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { translate, resolveInitialLocale, createI18n, STORAGE_KEY } from '../src/i18n/i18n.js';
import { getPluralCategory, formatNumber, formatDate } from '../src/i18n/format.js';

const dictionaries = {
  es: { hello: 'Hola {name}', only_es: 'Solo es', items_one: '{count} cosa', items_other: '{count} cosas', nested: { key: 'Anidada' } },
  pl: { hello: 'Cześć {name}', items_one: '{count} rzecz', items_few: '{count} rzeczy', items_many: '{count} rzeczy (wiele)', items_other: '{count} rzeczy (inne)' },
};
const run = (locale, key, params) => translate({ dictionaries, locale, key, params, onWarn: () => {} });

test('translate: interpolación y claves anidadas', () => {
  assert.equal(run('es', 'hello', { name: 'Ana' }), 'Hola Ana');
  assert.equal(run('pl', 'hello', { name: 'Ola' }), 'Cześć Ola');
  assert.equal(run('es', 'nested.key'), 'Anidada');
});

test('translate: cae a es y avisa; si falta en ambos devuelve la clave', () => {
  const warnings = [];
  const onWarn = (message) => warnings.push(message);
  assert.equal(translate({ dictionaries, locale: 'pl', key: 'only_es', onWarn }), 'Solo es');
  assert.equal(translate({ dictionaries, locale: 'pl', key: 'nope', onWarn }), 'nope');
  assert.equal(warnings.length, 2);
});

test('translate: no inventa valores para parámetros ausentes', () => {
  assert.equal(run('es', 'hello', {}), 'Hola {name}');
});

test('plurales en polaco: 1, 2, 5, 12, 22', () => {
  assert.equal(run('pl', 'items', { count: 1 }), '1 rzecz');
  assert.equal(run('pl', 'items', { count: 2 }), '2 rzeczy');
  assert.equal(run('pl', 'items', { count: 5 }), '5 rzeczy (wiele)');
  assert.equal(run('pl', 'items', { count: 12 }), '12 rzeczy (wiele)');
  assert.equal(run('pl', 'items', { count: 22 }), '22 rzeczy');
  assert.equal(getPluralCategory('pl', 1.5), 'other');
});

test('plurales en español usan one/other', () => {
  assert.equal(run('es', 'items', { count: 1 }), '1 cosa');
  assert.equal(run('es', 'items', { count: 3 }), '3 cosas');
});

test('resolveInitialLocale: guardado > navegador > fallback', () => {
  assert.equal(resolveInitialLocale({ stored: 'pl', languages: ['es-AR'] }), 'pl');
  assert.equal(resolveInitialLocale({ stored: 'xx', languages: ['pl-PL', 'es'] }), 'pl');
  assert.equal(resolveInitialLocale({ languages: ['fr-FR', 'es-AR'] }), 'es');
  assert.equal(resolveInitialLocale({ languages: ['fr-FR'] }), 'es');
  assert.equal(resolveInitialLocale({}), 'es');
});

test('createI18n: carga, cambia de idioma, persiste y rechaza idiomas no soportados', async () => {
  const saved = {};
  const storage = { getItem: (key) => saved[key] ?? null, setItem: (key, value) => { saved[key] = value; } };
  const i18n = createI18n({ loadDictionary: async (code) => dictionaries[code], storage, languages: ['es'], onWarn: () => {} });
  await i18n.init();
  assert.equal(i18n.getLocale(), 'es');
  await i18n.setLocale('pl');
  assert.equal(i18n.t('hello', { name: 'Ola' }), 'Cześć Ola');
  assert.equal(saved[STORAGE_KEY], 'pl');
  await assert.rejects(() => i18n.setLocale('de'));
});

test('applyTranslations: data-i18n y data-i18n-attr', async () => {
  const i18n = createI18n({ loadDictionary: async (code) => dictionaries[code], storage: null, languages: ['es'], onWarn: () => {} });
  await i18n.init();
  const attributes = {};
  const textNode = { dataset: { i18n: 'only_es' }, textContent: '' };
  const attrNode = { dataset: { i18nAttr: 'aria-label:nested.key; title:only_es' }, setAttribute: (name, value) => { attributes[name] = value; } };
  const root = { querySelectorAll: (selector) => (selector === '[data-i18n]' ? [textNode] : [attrNode]) };
  i18n.applyTranslations(root);
  assert.equal(textNode.textContent, 'Solo es');
  assert.deepEqual(attributes, { 'aria-label': 'Anidada', title: 'Solo es' });
});

test('format: números y fechas respetan locale y zona horaria', () => {
  assert.equal(formatNumber(1234.5, 'es-AR'), '1.234,5');
  const instant = '2026-01-01T02:00:00Z';
  assert.match(formatDate(instant, 'es', { timeZone: 'America/Argentina/Buenos_Aires', dateStyle: 'short' }), /31/);
  assert.match(formatDate(instant, 'pl', { timeZone: 'Europe/Warsaw', dateStyle: 'short' }), /1\.01\.2026|01\.01\.2026/);
});

// Paridad de claves: cualquier traducción faltante entre idiomas rompe la prueba.
function flatten(object, prefix = '') {
  return Object.entries(object).flatMap(([key, value]) => {
    if (key === '_meta') return [];
    const path = prefix ? `${prefix}.${key}` : key;
    return typeof value === 'object' ? flatten(value, path) : [path];
  });
}

test('es.json y pl.json tienen exactamente las mismas claves', () => {
  const read = (code) => JSON.parse(readFileSync(new URL(`../src/i18n/locales/${code}.json`, import.meta.url), 'utf8'));
  assert.deepEqual(flatten(read('pl')).sort(), flatten(read('es')).sort());
});

test('los textos polacos conservan sus caracteres especiales', () => {
  const pl = readFileSync(new URL('../src/i18n/locales/pl.json', import.meta.url), 'utf8');
  assert.match(pl, /świat/);
  assert.match(pl, /ścieżką/);
});
