// Internacionalización propia y mínima. Las funciones puras (resolveInitialLocale, translate)
// se testean sin DOM; createI18n añade carga por fetch, persistencia y aplicación al DOM.

import { getPluralCategory } from './format.js';

// Los nombres de idioma se muestran en su propio idioma (autónimos) y no se traducen.
export const SUPPORTED_LOCALES = [
  { code: 'es', short: 'ES', label: 'Español' },
  { code: 'pl', short: 'PL', label: 'Polski' },
];
export const DEFAULT_LOCALE = 'es';
export const STORAGE_KEY = 'duoplay.locale';

const codes = (supported) => supported.map((locale) => locale.code);

export function resolveInitialLocale({ stored, languages = [], supported = SUPPORTED_LOCALES, fallback = DEFAULT_LOCALE }) {
  const available = codes(supported);
  if (available.includes(stored)) return stored;
  for (const language of languages) {
    const base = String(language).toLowerCase().split('-')[0];
    if (available.includes(base)) return base;
  }
  return fallback;
}

function lookup(dictionary, key) {
  const value = key.split('.').reduce((node, part) => (node && typeof node === 'object' ? node[part] : undefined), dictionary);
  return typeof value === 'string' ? value : undefined;
}

function interpolate(template, params) {
  return template.replace(/\{(\w+)\}/g, (match, name) => (name in params ? String(params[name]) : match));
}

// Plurales: con params.count busca key_<categoría> (one/few/many/other) y luego key_other.
function resolveKeys(key, locale, params) {
  if (typeof params.count !== 'number') return [key];
  return [`${key}_${getPluralCategory(locale, params.count)}`, `${key}_other`, key];
}

export function translate({ dictionaries, locale, fallback = DEFAULT_LOCALE, key, params = {}, onWarn = () => {} }) {
  for (const candidateLocale of [...new Set([locale, fallback])]) {
    for (const candidateKey of resolveKeys(key, candidateLocale, params)) {
      const template = lookup(dictionaries[candidateLocale] ?? {}, candidateKey);
      if (template !== undefined) {
        if (candidateLocale !== locale) onWarn(`Falta la traducción "${key}" en "${locale}"; se usa "${candidateLocale}".`);
        return interpolate(template, params);
      }
    }
  }
  onWarn(`Falta la clave de traducción "${key}".`);
  return key;
}

export function createI18n({
  supported = SUPPORTED_LOCALES,
  fallback = DEFAULT_LOCALE,
  loadDictionary,
  storage = globalThis.localStorage,
  languages = globalThis.navigator?.languages ?? [],
  onWarn = (message) => console.warn(`[i18n] ${message}`),
} = {}) {
  const dictionaries = {};
  let locale = resolveInitialLocale({ stored: readStored(storage), languages, supported, fallback });

  async function ensureLoaded(code) {
    if (!dictionaries[code]) dictionaries[code] = await loadDictionary(code);
  }

  function t(key, params) {
    return translate({ dictionaries, locale, fallback, key, params, onWarn });
  }

  // Aplica data-i18n="clave" y data-i18n-attr="atributo:clave;otro:clave" dentro de root.
  function applyTranslations(root) {
    for (const element of root.querySelectorAll('[data-i18n]')) element.textContent = t(element.dataset.i18n);
    for (const element of root.querySelectorAll('[data-i18n-attr]')) {
      for (const pair of element.dataset.i18nAttr.split(';')) {
        const [attribute, key] = pair.split(':').map((part) => part.trim());
        if (attribute && key) element.setAttribute(attribute, t(key));
      }
    }
  }

  async function init() {
    await Promise.all([...new Set([fallback, locale])].map(ensureLoaded));
  }

  async function setLocale(code) {
    if (!codes(supported).includes(code)) throw new Error(`Idioma no soportado: ${code}`);
    await ensureLoaded(code);
    locale = code;
    writeStored(storage, code);
    return code;
  }

  return { init, setLocale, t, applyTranslations, getLocale: () => locale, supported };
}

function readStored(storage) {
  try {
    return storage?.getItem(STORAGE_KEY) ?? undefined;
  } catch {
    return undefined;
  }
}

function writeStored(storage, code) {
  try {
    storage?.setItem(STORAGE_KEY, code);
  } catch {
    // El almacenamiento puede estar bloqueado; el idioma sigue activo durante la sesión.
  }
}
