import { fetchAchievements, fetchStats, fetchUnlockedCodes } from '../../data/progress.repo.js';
import { formatDate, formatNumber } from '../../i18n/format.js';
import { loadCoupleState, loadPartnerProfile } from '../../services/couple-state-loader.js';
import { COUPLE_STATUS } from '../../services/couple-status.js';
import { describeAchievements, describePartnerAchievements, describeStats, progressErrorKey } from '../../services/progress-state.js';
import { createNotice } from '../../ui/notice.js';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

export function render(context) {
  const { t } = context;
  const view = element('div', 'progress');
  const title = element('h1', 'page-title', t('progress.title'));
  title.tabIndex = -1;
  const body = element('div', 'progress__body');
  body.append(createNotice(t('progress.loading'), 'info'));
  view.append(title, body);

  load({ context, view, body });
  return view;
}

async function load({ context, view, body }) {
  const { t, locale, session } = context;
  try {
    // Pedir los logros los evalúa y desbloquea en el servidor; lo que se desbloquee llega como "nuevo".
    const [achievementsData, stats, coupleState] = await Promise.all([fetchAchievements(), fetchStats(), loadCoupleState(session.userId)]);
    const { current } = coupleState;
    const partner = current.status === COUPLE_STATUS.ACTIVE ? await loadPartnerProfile(current.partnerId) : null;
    const partnerCodes = partner ? await fetchUnlockedCodes(current.partnerId).catch((error) => { console.error(error); return null; }) : null;
    if (!view.isConnected) return;

    const achievements = describeAchievements(achievementsData, { locale });
    const statRows = describeStats(stats);
    const sections = [
      element('p', 'lead', t('progress.intro')),
      ...achievements.newly.map((item) => createNotice(t('progress.new', { title: item.title }), 'ok')),
      buildAchievementSection({ t, locale, tone: 'solo', titleKey: 'progress.achievements.individual.title', items: achievements.individual }),
      current.status === COUPLE_STATUS.ACTIVE
        ? buildAchievementSection({ t, locale, tone: 'shared', titleKey: 'progress.achievements.couple.title', items: achievements.couple })
        : buildNeedsCouple(t),
    ];
    if (partner && partnerCodes) sections.push(buildPartnerSection({ t, partnerName: partner.display_name, achievements, partnerCodes }));
    sections.push(buildStats({ t, locale, rows: statRows }));
    body.replaceChildren(...sections);
  } catch (error) {
    console.error(error);
    if (!view.isConnected) return;
    body.replaceChildren(createNotice(t(progressErrorKey(error)), 'warn'));
  }
}

function buildAchievementSection({ t, locale, tone, titleKey, items }) {
  const unlocked = items.filter((item) => item.unlocked).length;
  const section = element('section', `progress-section progress-section--${tone}`);
  const header = element('div', 'progress-section__header');
  header.append(element('h2', 'progress-section__title', t(titleKey)), element('span', 'progress-section__count', t('progress.achievements.count', { unlocked, total: items.length })));
  const list = element('div', 'progress__list');
  for (const item of items) list.append(buildAchievement({ t, locale, tone, item }));
  section.append(header, list);
  return section;
}

function buildAchievement({ t, locale, tone, item }) {
  const card = element('article', `achievement achievement--${tone}${item.unlocked ? '' : ' achievement--locked'}`);
  const header = element('div', 'achievement__header');
  header.append(element('h3', 'achievement__title', item.title));
  if (item.isNew) header.append(element('span', 'achievement__badge', t('progress.achievement.isNew')));
  card.append(header, element('p', 'achievement__text', item.description));

  if (item.unlocked) {
    card.append(element('p', 'achievement__meta', t('progress.achievement.unlockedOn', { date: formatDate(item.unlockedAt, locale, { dateStyle: 'medium' }) })));
    return card;
  }
  const track = element('div', 'achievement__track');
  track.setAttribute('role', 'progressbar');
  track.setAttribute('aria-label', item.title);
  track.setAttribute('aria-valuemin', '0');
  track.setAttribute('aria-valuemax', String(item.threshold));
  track.setAttribute('aria-valuenow', String(item.progress));
  const fill = element('span', 'achievement__fill');
  fill.style.width = `${Math.round(item.ratio * 100)}%`;
  track.append(fill);
  card.append(track, element('p', 'achievement__meta', t('progress.achievement.progress', { current: item.progress, total: item.threshold })));
  return card;
}

function buildNeedsCouple(t) {
  const section = element('section', 'progress-section progress-section--shared');
  const link = element('a', 'button button--block button--ghost', t('progress.achievements.couple.manage'));
  link.href = '#/couple';
  section.append(element('h2', 'progress-section__title', t('progress.achievements.couple.title')), createNotice(t('progress.achievements.couple.needsCouple'), 'info'), link);
  return section;
}

// Lo que ya desbloqueó la otra persona: se celebra, sin comparar.
function buildPartnerSection({ t, partnerName, achievements, partnerCodes }) {
  const { unlocked, total } = describePartnerAchievements(achievements.individual, partnerCodes);
  const section = element('section', 'progress-section progress-section--shared');
  const header = element('div', 'progress-section__header');
  header.append(element('h2', 'progress-section__title', t('progress.achievements.partner.title', { name: partnerName })), element('span', 'progress-section__count', t('progress.achievements.count', { unlocked: unlocked.length, total })));
  section.append(header);
  if (unlocked.length === 0) {
    section.append(element('p', 'achievement__meta', t('progress.achievements.partner.none')));
    return section;
  }
  const chips = element('ul', 'chips');
  for (const item of unlocked) chips.append(element('li', 'chip', item.title));
  section.append(chips);
  return section;
}

function buildStats({ t, locale, rows }) {
  const section = element('section', 'progress-section');
  section.append(element('h2', 'progress-section__title', t('progress.stats.title')));
  section.append(buildStatBlock({ t, locale, tone: 'solo', titleKey: 'progress.stats.personal', labelPrefix: 'progress.stat.personal', rows: rows.personal }));
  if (rows.couple) section.append(buildStatBlock({ t, locale, tone: 'shared', titleKey: 'progress.stats.couple', labelPrefix: 'progress.stat.couple', rows: rows.couple }));
  return section;
}

function buildStatBlock({ t, locale, tone, titleKey, labelPrefix, rows }) {
  const block = element('div', 'stats');
  block.append(element('h3', 'stats__title', t(titleKey)));
  const grid = element('dl', `stats__grid stats__grid--${tone}`);
  for (const row of rows) {
    const cell = element('div', 'stat');
    const value = row.format === 'percent' ? formatNumber(row.value / 100, locale, { style: 'percent' }) : formatNumber(row.value, locale);
    cell.append(element('dt', 'stat__label', t(`${labelPrefix}.${row.key}`)), element('dd', 'stat__value', value));
    grid.append(cell);
  }
  block.append(grid);
  return block;
}
