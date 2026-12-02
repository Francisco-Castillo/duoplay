import { formatDate } from '../../i18n/format.js';
import { coupleErrorKey } from '../../services/couple-errors.js';
import { loadCoupleState, loadPartnerProfile } from '../../services/couple-state-loader.js';
import { DASHBOARD_STATE, dashboardState } from '../../services/dashboard-state.js';
import { levelProgress } from '../../services/level-progress.js';
import { createAvatar } from '../../ui/avatar.js';
import { createCard } from '../../ui/card.js';
import { createNotice } from '../../ui/notice.js';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function linkButton(label, href, className = 'button button--block') {
  const node = element('a', className, label);
  node.href = href;
  return node;
}

export function render(context) {
  const { t } = context;
  const view = element('div', 'dashboard');
  const title = element('h1', 'page-title', t('dashboard.title'));
  title.tabIndex = -1;
  const body = element('div', 'dashboard__body');
  body.append(createSkeleton(t('dashboard.loading')));
  view.append(title, body);

  load({ context, view, body });
  return view;
}

function createSkeleton(label) {
  const node = element('div', 'skeleton');
  node.setAttribute('role', 'status');
  node.setAttribute('aria-label', label);
  node.append(element('span', 'skeleton__block'), element('span', 'skeleton__block'));
  return node;
}

async function load({ context, view, body }) {
  const { t, session } = context;
  try {
    const { profile, current } = await loadCoupleState(session.userId);
    const partner = current.status === 'active' ? await loadPartnerProfile(current.partnerId) : null;
    if (!view.isConnected) return;
    body.replaceChildren(...buildBody({ context, profile, current, partner }));
  } catch (error) {
    console.error(error);
    if (!view.isConnected) return;
    body.replaceChildren(createNotice(t(coupleErrorKey(error)), 'warn'));
  }
}

function buildBody({ context, profile, current, partner }) {
  const { t } = context;
  switch (dashboardState(profile, current)) {
    case DASHBOARD_STATE.ACTIVE:
      return [buildCouple({ context, profile, current, partner }), buildProgress({ t, profile, partner }), buildUpcoming(t)];
    case DASHBOARD_STATE.PENDING:
      return [buildPrompt({ t, key: 'pending', href: '#/couple' })];
    case DASHBOARD_STATE.NO_COUPLE:
      return [buildPrompt({ t, key: 'noCouple', href: '#/couple' })];
    default:
      return [buildPrompt({ t, key: 'profileIncomplete', href: '#/profile' })];
  }
}

function buildPrompt({ t, key, href }) {
  const section = element('section', 'dashboard-panel dashboard-panel--shared');
  section.append(
    element('h2', 'dashboard-panel__title', t(`dashboard.prompt.${key}.title`)),
    element('p', 'dashboard-panel__text', t(`dashboard.prompt.${key}.text`)),
    linkButton(t(`dashboard.prompt.${key}.action`), href),
  );
  return section;
}

function buildCouple({ context, profile, current, partner }) {
  const { t, locale } = context;
  const section = element('section', 'dashboard-panel dashboard-panel--shared');
  section.append(element('h2', 'dashboard-panel__title', t('dashboard.couple.title')));

  const faces = element('div', 'dashboard-couple');
  faces.append(buildPerson(profile, t('dashboard.couple.you')), buildPerson(partner, null, t('dashboard.couple.partnerUnknown')));
  const since = formatDate(current.couple.activated_at, locale, { timeZone: current.couple.timezone, dateStyle: 'long' });
  section.append(faces, element('p', 'dashboard-panel__text', t('dashboard.couple.since', { date: since })), linkButton(t('dashboard.couple.manage'), '#/couple', 'button button--block button--ghost'));
  return section;
}

function buildPerson(person, suffix, fallbackName = '') {
  const node = element('div', 'dashboard-person');
  const name = person?.display_name ?? fallbackName;
  node.append(createAvatar({ avatarKey: person?.avatar_key, name: person ? name : '?', size: 'md' }), element('p', 'dashboard-person__name', suffix ? `${name} (${suffix})` : name));
  return node;
}

// El XP real llegará con los retos diarios; hasta entonces ambos progresos empiezan en 0.
function buildProgress({ t, profile, partner }) {
  const wrap = element('div', 'dashboard-progress');
  wrap.append(
    buildMeter({ t, tone: 'solo', title: t('dashboard.progress.solo'), name: profile.display_name, xp: 0 }),
    buildMeter({ t, tone: 'shared', title: t('dashboard.progress.shared'), name: partner ? `${profile.display_name} + ${partner.display_name}` : '', xp: 0 }),
  );
  return wrap;
}

function buildMeter({ t, tone, title, name, xp }) {
  const progress = levelProgress(xp);
  const card = element('section', `meter meter--${tone}`);
  const header = element('div', 'meter__header');
  header.append(element('h2', 'meter__title', title), element('span', 'meter__level', t('dashboard.progress.level', { level: progress.level })));
  const track = element('div', 'meter__track');
  track.setAttribute('role', 'progressbar');
  track.setAttribute('aria-label', title);
  track.setAttribute('aria-valuemin', '0');
  track.setAttribute('aria-valuemax', String(progress.xpForNextLevel));
  track.setAttribute('aria-valuenow', String(progress.xpIntoLevel));
  const fill = element('span', 'meter__fill');
  fill.style.width = `${Math.round(progress.ratio * 100)}%`;
  track.append(fill);
  const caption = t('dashboard.progress.xp', { current: progress.xpIntoLevel, next: progress.xpForNextLevel });
  card.append(header, track, element('p', 'meter__caption', name ? `${caption} · ${name}` : caption));
  return card;
}

function buildUpcoming(t) {
  const section = element('section', 'dashboard-upcoming');
  section.append(element('h2', 'section-title', t('dashboard.upcoming.heading')));
  const list = element('div', 'features__list');
  list.append(
    createCard({ icon: 'challenges', tone: 'shared', title: t('home.features.challenges.title'), text: t('dashboard.upcoming.soon') }),
    createCard({ icon: 'games', tone: 'shared', title: t('home.features.games.title'), text: t('dashboard.upcoming.soon') }),
  );
  section.append(list);
  return section;
}
