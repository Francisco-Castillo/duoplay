// Arranque: i18n, store, shell (cabecera, navegación, aviso) y router. Sin lógica de negocio.

import { createStore } from './core/store.js';
import { createRouter } from './core/router.js';
import { getSupabaseStatus } from './core/supabase-client.js';
import { createI18n } from './i18n/i18n.js';
import { renderLanguageSwitcher } from './ui/language-switcher.js';
import { createLogoMark } from './ui/logo.js';
import { createIcon } from './ui/icons.js';

// Carga diferida por ruta: cada pantalla se descarga solo cuando se visita.
const routes = {
  '/': () => import('./views/home/home.js'),
  '/about': () => import('./views/about/about.js'),
};
const loadNotFound = () => import('./views/not-found/not-found.js');

const outlet = document.getElementById('app');
const switcher = document.getElementById('language-switcher');
const banner = document.getElementById('system-banner');

const i18n = createI18n({
  loadDictionary: async (code) => {
    const response = await fetch(new URL(`./i18n/locales/${code}.json`, import.meta.url));
    if (!response.ok) throw new Error(`No se pudo cargar el idioma "${code}" (${response.status})`);
    return response.json();
  },
});

const store = createStore({ locale: i18n.getLocale(), path: null });
let currentNavigation = null;
let renderToken = 0;

async function renderView({ moveFocus }) {
  if (!currentNavigation) return;
  const token = ++renderToken;
  const { route } = currentNavigation;
  try {
    const module = await (route ? route.load() : loadNotFound());
    if (token !== renderToken) return;
    const view = module.render({ t: i18n.t });
    outlet.replaceChildren(view);
    if (moveFocus) view.querySelector('h1')?.focus({ preventScroll: true });
  } catch (error) {
    console.error(error);
    if (token !== renderToken) return;
    const message = document.createElement('p');
    message.className = 'lead';
    message.textContent = i18n.t('errors.viewLoad');
    outlet.replaceChildren(message);
  }
}

function renderShell() {
  const locale = i18n.getLocale();
  document.documentElement.lang = locale;
  i18n.applyTranslations(document);
  document.title = `${i18n.t('app.name')} · ${i18n.t('app.tagline')}`;
  renderLanguageSwitcher(switcher, {
    supported: i18n.supported,
    current: locale,
    onSelect: changeLocale,
  });
}

async function changeLocale(code) {
  if (code === i18n.getLocale()) return;
  try {
    await i18n.setLocale(code);
  } catch (error) {
    console.error(error);
    return;
  }
  store.set({ locale: code });
  switcher.querySelector('[aria-pressed="true"]')?.focus();
}

function updateNavigationState(path) {
  for (const link of document.querySelectorAll('.bottom-nav__link')) {
    const active = link.dataset.route === path;
    if (active) link.setAttribute('aria-current', 'page');
    else link.removeAttribute('aria-current');
  }
}

function setUpStaticIcons() {
  document.getElementById('brand-mark').append(createLogoMark({ size: 24 }));
  for (const slot of document.querySelectorAll('[data-icon]')) slot.append(createIcon(slot.dataset.icon, { size: 22 }));
}

function showSupabaseWarningIfNeeded() {
  const { libraryLoaded } = getSupabaseStatus();
  banner.hidden = libraryLoaded;
}

async function start() {
  setUpStaticIcons();
  try {
    await i18n.init();
  } catch (error) {
    console.error(error);
    outlet.textContent = 'DuoPlay: no se pudieron cargar las traducciones / nie udało się załadować tłumaczeń.';
    return;
  }

  store.subscribe((state, previous, keys) => {
    if (keys.includes('locale')) {
      renderShell();
      renderView({ moveFocus: false });
    }
    if (keys.includes('path')) updateNavigationState(state.path);
  });

  renderShell();
  showSupabaseWarningIfNeeded();

  createRouter({
    routes,
    onChange: (navigation) => {
      const isFirst = currentNavigation === null;
      currentNavigation = navigation;
      store.set({ path: navigation.path });
      renderView({ moveFocus: !isFirst });
      window.scrollTo(0, 0);
    },
  }).start();
}

start();
