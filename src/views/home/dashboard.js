import { getProgress, getTodayChallenge } from '../../data/challenges.repo.js';
import { fetchLatestSession } from '../../data/games.repo.js';
import { fetchAchievements } from '../../data/progress.repo.js';
import { formatDate } from '../../i18n/format.js';
import { describeChallenge } from '../../services/challenge-state.js';
import { coupleErrorKey } from '../../services/couple-errors.js';
import { loadCoupleState, loadPartnerProfile } from '../../services/couple-state-loader.js';
import { DASHBOARD_STATE, dashboardState } from '../../services/dashboard-state.js';
import { GAMES, findGameByType } from '../../services/game-catalog.js';
import { ESCAPE_PHASE, describeEscapeSession } from '../../services/escape-state.js';
import { GAME_PHASE, GAME_REWARD_XP, describeSession, pickFeaturedSession } from '../../services/game-state.js';
import { LIVE_PHASE, describeLive, isLiveSession } from '../../services/live-state.js';
import { levelProgress } from '../../services/level-progress.js';
import { describeAchievements } from '../../services/progress-state.js';
import { createAvatar } from '../../ui/avatar.js';
import { createChallengeCard } from '../../ui/challenge-card.js';
import { createNotice } from '../../ui/notice.js';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

const MAX_NEW_ACHIEVEMENT_NOTICES = 3;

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
    const extras = current.status === 'active' ? await loadActiveExtras(current) : {};
    if (!view.isConnected) return;
    body.replaceChildren(...buildBody({ context, profile, current, ...extras }));
  } catch (error) {
    console.error(error);
    if (!view.isConnected) return;
    body.replaceChildren(createNotice(t(coupleErrorKey(error)), 'warn'));
  }
}

// Pareja, reto del día y progreso son complementarios: si alguno falla, el resto del dashboard sigue.
async function loadActiveExtras(current) {
  const optional = (promise) => promise.catch((error) => { console.error(error); return null; });
  // Pedir los logros los evalúa y desbloquea en el servidor (los recién desbloqueados llegan como "nuevos").
  const [partner, todayChallenge, progress, achievements, ...latestByGame] = await Promise.all([
    loadPartnerProfile(current.partnerId), optional(getTodayChallenge()), optional(getProgress()), optional(fetchAchievements()),
    ...GAMES.map((game) => optional(fetchLatestSession(current.couple.id, game.gameType))),
  ]);
  return { partner, todayChallenge, progress, achievements, latestGame: pickFeaturedSession(latestByGame) };
}

function buildBody({ context, profile, current, partner, todayChallenge, progress, achievements, latestGame }) {
  const { t } = context;
  switch (dashboardState(profile, current)) {
    case DASHBOARD_STATE.ACTIVE:
      return [buildCouple({ context, profile, current, partner }), buildToday({ context, todayChallenge }), buildProgress({ t, profile, partner, progress }), buildAchievements({ context, achievements }), buildGames({ context, latestGame })].filter(Boolean);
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

function buildToday({ context, todayChallenge }) {
  const { t, locale, session } = context;
  const section = element('section', 'dashboard-panel dashboard-panel--shared');
  section.append(element('h2', 'dashboard-panel__title', t('dashboard.today.title')));
  if (!todayChallenge) {
    section.append(createNotice(t('dashboard.today.unavailable'), 'warn'));
    return section;
  }
  const info = describeChallenge(todayChallenge, { userId: session.userId, locale });
  section.append(createChallengeCard({ t, info }), linkButton(t(info.completedByMe ? 'dashboard.today.view' : 'dashboard.today.open'), '#/challenges'));
  return section;
}

// XP real: el individual y el de la pareja los calcula el servidor a partir de los retos completados.
function buildProgress({ t, profile, partner, progress }) {
  const wrap = element('div', 'dashboard-progress');
  wrap.append(
    buildMeter({ t, tone: 'solo', title: t('dashboard.progress.solo'), name: profile.display_name, xp: progress?.my_xp ?? 0 }),
    buildMeter({ t, tone: 'shared', title: t('dashboard.progress.shared'), name: partner ? `${profile.display_name} + ${partner.display_name}` : '', xp: progress?.couple_xp ?? 0 }),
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

// Resumen de logros (individuales y de pareja) y aviso de los recién desbloqueados. Si falla la lectura, no se muestra.
function buildAchievements({ context, achievements }) {
  if (!achievements) return null;
  const { t, locale } = context;
  const info = describeAchievements(achievements, { locale });
  const section = element('section', 'dashboard-panel');
  section.append(element('h2', 'dashboard-panel__title', t('dashboard.achievements.title')));
  for (const item of info.newly.slice(0, MAX_NEW_ACHIEVEMENT_NOTICES)) section.append(createNotice(t('dashboard.achievements.new', { title: item.title }), 'ok'));
  if (info.newly.length > MAX_NEW_ACHIEVEMENT_NOTICES) section.append(createNotice(t('dashboard.achievements.newMore', { count: info.newly.length - MAX_NEW_ACHIEVEMENT_NOTICES }), 'ok'));
  const textKey = info.unlockedCount === 0 ? 'dashboard.achievements.none' : 'dashboard.achievements.count';
  section.append(element('p', 'dashboard-panel__text', t(textKey, { unlocked: info.unlockedCount, total: info.total })), linkButton(t('dashboard.achievements.view'), '#/progress', 'button button--block button--ghost'));
  return section;
}

// Resumen de juegos: destaca la partida abierta (o la última) y lleva a su pantalla; sin partidas, al menú de juegos.
// Si falla la lectura, solo se ofrece entrar.
function buildGames({ context, latestGame }) {
  const { t, locale, session } = context;
  const section = element('section', 'dashboard-panel dashboard-panel--shared');
  const definition = findGameByType(latestGame?.game_type);
  section.append(element('h2', 'dashboard-panel__title', t(definition ? definition.titleKey : 'dashboard.games.title')));
  const info = describeSession(latestGame, { userId: session.userId, locale });
  const live = isLiveSession(latestGame) ? describeLive(latestGame, { userId: session.userId, locale, nowMs: Date.now() }) : null;
  const liveKey = live && (live.live === LIVE_PHASE.INVITED ? 'dashboard.games.invited' : live.live === LIVE_PHASE.WAITING_JOIN ? 'dashboard.games.waitingJoin' : 'dashboard.games.liveOn');
  const phaseKeys = {
    [GAME_PHASE.ANSWERING]: 'dashboard.games.answering',
    [GAME_PHASE.WAITING]: 'dashboard.games.waiting',
    [GAME_PHASE.COMPLETED]: 'dashboard.games.completed',
  };
  // El Escape room no tiene preguntas: su fase sale solo del estado de la partida.
  const escapePhase = definition?.kind === 'escape' ? describeEscapeSession(latestGame, { userId: session.userId }) : null;
  const escapeKeys = {
    [ESCAPE_PHASE.PLAYING]: 'dashboard.games.escapeOn', [ESCAPE_PHASE.COMPLETED]: 'dashboard.games.completed',
    [ESCAPE_PHASE.INVITED]: 'dashboard.games.invited', [ESCAPE_PHASE.WAITING_JOIN]: 'dashboard.games.waitingJoin',
  };
  const textKey = escapePhase ? escapeKeys[escapePhase] || 'dashboard.games.none' : liveKey || phaseKeys[info.phase] || 'dashboard.games.none';
  section.append(element('p', 'dashboard-panel__text', t(textKey, { pending: info.pending, xp: GAME_REWARD_XP })));
  const joining = escapePhase ? escapePhase === ESCAPE_PHASE.INVITED : live?.live === LIVE_PHASE.INVITED;
  const inProgress = escapePhase ? [ESCAPE_PHASE.PLAYING, ESCAPE_PHASE.WAITING_JOIN].includes(escapePhase) : info.phase === GAME_PHASE.ANSWERING || info.phase === GAME_PHASE.WAITING || info.phase === GAME_PHASE.LIVE;
  const actionKey = joining ? 'dashboard.games.join' : inProgress ? 'dashboard.games.continue' : 'dashboard.games.start';
  section.append(linkButton(t(actionKey), `#${definition ? definition.route : '/games'}`));
  return section;
}
