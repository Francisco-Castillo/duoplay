import { completeTodayChallenge, getTodayChallenge } from '../../data/challenges.repo.js';
import { formatTime } from '../../i18n/format.js';
import { challengeErrorKey, describeChallenge } from '../../services/challenge-state.js';
import { loadCoupleState } from '../../services/couple-state-loader.js';
import { COUPLE_STATUS } from '../../services/couple-status.js';
import { createChallengeCard } from '../../ui/challenge-card.js';
import { createNotice } from '../../ui/notice.js';
import { createSubmitButton, setBusy } from '../../ui/form-helpers.js';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

export function render(context) {
  const { t } = context;
  const view = element('div', 'challenges');
  const title = element('h1', 'page-title', t('challenges.title'));
  title.tabIndex = -1;
  const body = element('div', 'challenges__body');
  body.append(createNotice(t('challenges.loading'), 'info'));
  view.append(title, body);

  load({ context, view, body });
  return view;
}

async function load({ context, view, body }) {
  const { t, session } = context;
  try {
    const { current } = await loadCoupleState(session.userId);
    if (!view.isConnected) return;
    if (current.status !== COUPLE_STATUS.ACTIVE) {
      body.replaceChildren(buildNeedsCouple(t));
      return;
    }
    const coupleChallenge = await getTodayChallenge();
    if (!view.isConnected) return;
    draw({ context, body, timezone: current.couple.timezone, coupleChallenge });
  } catch (error) {
    console.error(error);
    if (!view.isConnected) return;
    body.replaceChildren(createNotice(t(challengeErrorKey(error)), 'warn'));
  }
}

function buildNeedsCouple(t) {
  const link = element('a', 'button button--block', t('challenges.needsCouple.action'));
  link.href = '#/couple';
  const wrap = element('div', 'challenges__body');
  wrap.append(createNotice(t('challenges.needsCouple.text'), 'info'), link);
  return wrap;
}

function draw({ context, body, timezone, coupleChallenge, notice }) {
  const { t, locale, session } = context;
  const info = describeChallenge(coupleChallenge, { userId: session.userId, locale });
  const until = formatTime(info.expiresAt, locale, { timeZone: timezone });

  const card = createChallengeCard({ t, info, large: true });
  const feedback = element('div', 'form__feedback');
  const label = t('challenges.complete');
  const complete = createSubmitButton(label);
  complete.type = 'button';
  complete.disabled = info.completedByMe;
  if (info.completedByMe) complete.textContent = t('challenges.completedByMe');

  complete.addEventListener('click', async () => {
    feedback.replaceChildren();
    setBusy(complete, true, label, t('challenges.completing'));
    try {
      const updated = await completeTodayChallenge();
      draw({ context, body, timezone, coupleChallenge: updated, notice: 'challenges.completedNotice' });
    } catch (error) {
      console.error(error);
      feedback.replaceChildren(createNotice(t(challengeErrorKey(error)), 'warn'));
      setBusy(complete, false, label, t('challenges.completing'));
    }
  });

  const children = [];
  if (notice) children.push(createNotice(t(notice), 'ok'));
  children.push(card, element('p', 'couple-meta', t('challenges.availableUntil', { time: until })), feedback, complete, element('p', 'couple-meta', t('challenges.noPressure')));
  body.replaceChildren(...children);
}
