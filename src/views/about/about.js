import { createCard } from '../../ui/card.js';
import { getSupabaseStatus, getClient } from '../../core/supabase-client.js';
import { verifyConnection } from '../../data/catalogs.repo.js';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function createStatusRow(label, value, state) {
  const row = element('div', 'status__row');
  const term = element('dt', 'status__label', label);
  const detail = element('dd', `status__value status__value--${state}`, value);
  row.append(term, detail);
  return row;
}

// La prueba se hace una vez por sesión; al cambiar de idioma se reutiliza el resultado.
let verification = null;

function runVerification() {
  verification ??= verifyConnection(getClient());
  return verification;
}

function describeConnection(t, result) {
  if (!result) return { text: t('about.tech.checking'), state: 'neutral' };
  return result.ok
    ? { text: t('about.tech.connectionOk'), state: 'ok' }
    : { text: t('about.tech.connectionFailed'), state: 'warn' };
}

function createConnectionRow(t) {
  const initial = describeConnection(t, null);
  const row = createStatusRow(t('about.tech.connection'), initial.text, initial.state);
  const value = row.querySelector('dd');
  runVerification().then((result) => {
    const { text, state } = describeConnection(t, result);
    value.textContent = text;
    value.className = `status__value status__value--${state}`;
  });
  return row;
}

export function render({ t }) {
  const view = element('div', 'about');
  const title = element('h1', 'page-title', t('about.title'));
  title.tabIndex = -1;

  const principles = element('div', 'features__list');
  principles.append(
    createCard({ icon: 'home', tone: 'shared', title: t('about.principles.pair.title'), text: t('about.principles.pair.text') }),
    createCard({ icon: 'info', tone: 'solo', title: t('about.principles.world.title'), text: t('about.principles.world.text') }),
    createCard({ icon: 'challenges', tone: 'solo', title: t('about.principles.calm.title'), text: t('about.principles.calm.text') }),
  );

  const status = getSupabaseStatus();
  const tech = element('section', 'status');
  const list = element('dl', 'status__list');
  list.append(
    createStatusRow(
      t('about.tech.library'),
      status.libraryLoaded ? t('about.tech.loaded') : t('about.tech.unavailable'),
      status.libraryLoaded ? 'ok' : 'warn',
    ),
    createStatusRow(t('about.tech.environment'), status.environmentName, 'neutral'),
    createStatusRow(
      t('about.tech.backend'),
      status.configured ? t('about.tech.configured') : t('about.tech.notConfigured'),
      status.configured ? 'ok' : 'neutral',
    ),
  );
  if (status.libraryLoaded && status.configured) list.append(createConnectionRow(t));
  tech.append(element('h2', 'section-title', t('about.tech.heading')), list);

  view.append(title, element('p', 'lead', t('about.intro')), principles, tech);
  return view;
}
