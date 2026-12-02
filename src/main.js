// Arranque: i18n, store, sesión, shell (cabecera, navegación, aviso) y router. Sin lógica de negocio.

import { createStore } from './core/store.js';
import { createRouter } from './core/router.js';
import { getSupabaseStatus } from './core/supabase-client.js';
import { ACCESS, resolveAccess } from './core/access.js';
import { initialSessionState, startSession } from './core/session.js';
import { cleanAuthRedirectUrl, parseAuthRedirect } from './core/auth-redirect.js';
import { authErrorKey } from './services/auth-errors.js';
import * as authRepo from './data/auth.repo.js';
import { fetchMyProfile, updateMyProfile } from './data/profiles.repo.js';
import { createI18n } from './i18n/i18n.js';
import { renderLanguageSwitcher } from './ui/language-switcher.js';
import { createLogoMark } from './ui/logo.js';
import { createIcon } from './ui/icons.js';
import { withModuleVersion } from './core/module-version.js';

// Carga diferida por ruta: cada pantalla se descarga solo cuando se visita.
const routes = {
  '/': { access: ACCESS.PUBLIC, load: () => import('./views/home/home.js') },
  '/about': { access: ACCESS.PUBLIC, load: () => import('./views/about/about.js') },
  '/login': { access: ACCESS.GUEST, load: () => import('./views/login/login.js') },
  '/register': { access: ACCESS.GUEST, load: () => import('./views/register/register.js') },
  '/forgot-password': { access: ACCESS.GUEST, load: () => import('./views/forgot-password/forgot-password.js') },
  // Pública: se llega con la sesión de recuperación ya establecida; la vista comprueba que exista.
  '/reset-password': { access: ACCESS.PUBLIC, load: () => import('./views/reset-password/reset-password.js') },
  '/profile': { access: ACCESS.PRIVATE, load: () => import('./views/profile/profile.js') },
  '/couple': { access: ACCESS.PRIVATE, load: () => import('./views/couple/couple.js') },
  '/games': { access: ACCESS.PRIVATE, load: () => import('./views/games/hub.js') },
  '/games/questions': { access: ACCESS.PRIVATE, load: () => import('./views/games/questions.js') },
  '/games/culture': { access: ACCESS.PRIVATE, load: () => import('./views/games/culture.js') },
  '/games/escape': { access: ACCESS.PRIVATE, load: () => import('./views/games/escape.js') },
  '/challenges': { access: ACCESS.PRIVATE, load: () => import('./views/challenges/challenges.js') },
  '/progress': { access: ACCESS.PRIVATE, load: () => import('./views/progress/progress.js') },
};
const loadNotFound = () => import('./views/not-found/not-found.js');

const outlet = document.getElementById('app');
const switcher = document.getElementById('language-switcher');
const banner = document.getElementById('system-banner');

const i18n = createI18n({
  loadDictionary: async (code) => {
    const response = await fetch(withModuleVersion(new URL(`./i18n/locales/${code}.json`, import.meta.url), import.meta.url));
    if (!response.ok) throw new Error(`No se pudo cargar el idioma "${code}" (${response.status})`);
    return response.json();
  },
});

const store = createStore({ locale: i18n.getLocale(), path: null, session: initialSessionState, profile: null, notice: null });
let currentNavigation = null;
let renderToken = 0;

let localeChosenByUser = false;
let languageAppliedFor = null;

const navigate = (path) => window.location.assign(`#${path}`);
const setNotice = (notice) => store.set({ notice });
const consumeNotice = () => {
  const { notice } = store.get();
  if (notice) store.set({ notice: null });
  return notice;
};

async function renderView({ moveFocus }) {
  if (!currentNavigation) return;
  const decision = resolveAccess(currentNavigation.route, store.get().session.status);
  if (decision.redirect) {
    window.location.replace(`#${decision.redirect}`);
    return;
  }
  if (!decision.allowed) return;

  const token = ++renderToken;
  try {
    const module = await (currentNavigation.route ? currentNavigation.route.load() : loadNotFound());
    if (token !== renderToken) return;
    const view = module.render({
      t: i18n.t,
      locale: i18n.getLocale(),
      session: store.get().session,
      navigate,
      setNotice,
      consumeNotice,
      onProfileSaved: (profile) => store.set({ profile }),
    });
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
  renderLanguageSwitcher(switcher, { supported: i18n.supported, current: locale, onSelect: changeLocale });
}

async function applyLocale(code) {
  if (code === i18n.getLocale()) return true;
  try {
    await i18n.setLocale(code);
  } catch (error) {
    console.error(error);
    return false;
  }
  store.set({ locale: code });
  return true;
}

// Cambio hecho por la persona: si hay sesión, el idioma elegido se guarda en su perfil.
async function changeLocale(code) {
  localeChosenByUser = true;
  if (!(await applyLocale(code))) return;
  switcher.querySelector('[aria-pressed="true"]')?.focus();

  const { session, profile } = store.get();
  if (session.status === 'authenticated' && profile && profile.ui_language !== code) {
    try {
      store.set({ profile: await updateMyProfile(session.userId, { ui_language: code }) });
    } catch (error) {
      console.error(error);
    }
  }
}

// Con sesión, el idioma del perfil manda sobre el guardado en el dispositivo (una vez por sesión),
// salvo que la persona ya haya elegido otro durante esta visita.
async function loadProfile() {
  const { session } = store.get();
  if (session.status !== 'authenticated') {
    languageAppliedFor = null;
    store.set({ profile: null });
    return;
  }
  try {
    const profile = await fetchMyProfile(session.userId);
    if (store.get().session.userId !== session.userId) return;
    store.set({ profile });
    if (profile && languageAppliedFor !== session.userId) {
      languageAppliedFor = session.userId;
      if (!localeChosenByUser && i18n.supported.some(({ code }) => code === profile.ui_language)) await applyLocale(profile.ui_language);
    }
  } catch (error) {
    console.error(error);
  }
}

// Muestra "Entrar" a invitados y "Perfil" a personas con sesión; marca la ruta activa.
function updateNavigationState() {
  const { path, session } = store.get();
  const authenticated = session.status === 'authenticated';
  for (const link of document.querySelectorAll('.bottom-nav__link')) {
    const audience = link.dataset.audience;
    link.hidden = (audience === 'guest' && authenticated) || (audience === 'private' && !authenticated);
    const route = link.dataset.route;
    if (route === path || (route !== '/' && path?.startsWith(`${route}/`))) link.setAttribute('aria-current', 'page');
    else link.removeAttribute('aria-current');
  }
}

function setUpStaticIcons() {
  document.getElementById('brand-mark').append(createLogoMark({ size: 24 }));
  for (const slot of document.querySelectorAll('[data-icon]')) slot.append(createIcon(slot.dataset.icon, { size: 22 }));
}

function showSupabaseWarningIfNeeded() {
  banner.hidden = getSupabaseStatus().libraryLoaded;
}

// Vuelta desde un correo: un enlace vencido o ya usado llega como error; un código que no se pudo
// canjear (p. ej. abierto en otro navegador) deja la sesión anónima.
function handleAuthRedirect() {
  const redirect = parseAuthRedirect(window.location.search, window.location.hash);
  if (!redirect) return null;
  if (redirect.kind === 'error') {
    store.set({ notice: { key: authErrorKey({ code: redirect.code }), tone: 'warn' } });
    cleanAuthRedirectUrl(window, '/login');
  }
  return redirect;
}

function finishAuthRedirect(redirect) {
  if (redirect?.kind !== 'code') return;
  cleanAuthRedirectUrl(window);
  if (store.get().session.status !== 'authenticated') {
    store.set({ notice: { key: 'auth.notices.linkNotApplied', tone: 'info' } });
    window.location.replace('#/login');
  }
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
    if (keys.includes('path')) updateNavigationState();
    if (keys.includes('session')) {
      updateNavigationState();
      if (state.session.status !== previous.session.status || state.session.userId !== previous.session.userId) {
        // Fuera del callback de Supabase: llamar al cliente desde onAuthStateChange puede bloquearlo.
        setTimeout(loadProfile, 0);
      }
      if (state.session.recovery && state.session.status === 'authenticated') {
        window.location.replace('#/reset-password');
      } else if (state.session.status !== previous.session.status || state.session.available !== previous.session.available) {
        renderView({ moveFocus: false });
      }
    }
  });

  renderShell();
  showSupabaseWarningIfNeeded();
  const redirect = handleAuthRedirect();

  await startSession({ store, auth: authRepo });
  finishAuthRedirect(redirect);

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
