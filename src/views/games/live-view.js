import { markReady } from '../../data/games.repo.js';
import { gameErrorKey } from '../../services/game-state.js';
import { LIVE_PHASE, describeLive, formatCountdown, roundClosesAtMs } from '../../services/live-state.js';
import { createNotice } from '../../ui/notice.js';
import { setBusy } from '../../ui/form-helpers.js';
import { LOBBY_ABANDON_KEYS, buildAbandon } from './actions.js';
import { button, element } from './dom.js';
import { buildAnsweredCard, buildQuestionForm } from './question-cards.js';

// Partida simultánea (sala de espera y rondas). Devuelve los nodos y un `tick` que actualiza la cuenta
// regresiva cada fracción de segundo sin volver a dibujar la pantalla.
export function buildLive({ game, session }) {
  const { t, locale, session: auth } = game.context;
  const { partnerName } = game;
  const nowMs = () => Date.now() + game.serverOffsetMs;
  const info = describeLive(session, { userId: auth.userId, locale, nowMs: nowMs(), results: game.results });
  const feedback = element('div', 'form__feedback');
  const nodes = [];
  let countdown = null;

  if (info.live === LIVE_PHASE.INVITED || info.live === LIVE_PHASE.WAITING_JOIN) {
    nodes.push(buildLobby({ game, info, session, feedback, partnerName }));
    nodes.push(feedback, buildAbandon({ game, feedback, sessionId: session.id, keys: LOBBY_ABANDON_KEYS }));
    return { nodes, tick: () => {}, closesAtMs: null };
  }

  const header = element('div', 'round-header');
  header.append(element('p', 'round-header__round', t('games.live.round', { round: info.round, total: info.total })));
  if (info.remainingMs !== null) {
    countdown = element('p', 'round-header__timer');
    countdown.setAttribute('role', 'timer');
    header.append(countdown);
  }
  nodes.push(header);

  const title = t('games.live.roundTitle', { round: info.round });
  if (info.live === LIVE_PHASE.ANSWERING) {
    nodes.push(buildQuestionForm({ game, sessionId: session.id, question: info.question, title }));
  } else if (info.live === LIVE_PHASE.WAITING_ANSWER) {
    nodes.push(buildAnsweredCard({ t, question: info.question, partnerName, title, missingKey: 'games.live.partnerAnswering' }));
    nodes.push(createNotice(t('games.live.waitingAnswer', { name: partnerName }), 'info'));
  } else {
    nodes.push(buildAnsweredCard({ t, question: info.question, partnerName, title, missingKey: 'games.live.noAnswerTimeout' }));
    nodes.push(buildContinue({ game, info, session, feedback, partnerName }));
  }

  nodes.push(feedback);
  if (info.history.length > 0) {
    nodes.push(element('h3', 'section-title', t('games.live.previousRounds')));
    for (const question of info.history) nodes.push(buildAnsweredCard({ t, question, partnerName, missingKey: 'games.live.noAnswerTimeout' }));
  }
  nodes.push(buildAbandon({ game, feedback, sessionId: session.id }));

  const tick = () => {
    if (!countdown) return;
    const remaining = Math.max(0, info.deadlineMs - nowMs());
    countdown.textContent = remaining > 0 ? t('games.live.timeLeft', { time: formatCountdown(remaining) }) : t('games.live.timeUp');
    countdown.classList.toggle('round-header__timer--urgent', remaining > 0 && remaining <= 10000);
  };
  tick();
  return { nodes, tick, closesAtMs: info.closed ? null : roundClosesAtMs(session) };
}

function buildLobby({ game, info, session, feedback, partnerName }) {
  const { t } = game.context;
  const panel = element('section', 'games-panel');
  const limit = info.timeLimitSeconds === null ? t('games.live.limit.none') : t(`games.live.limit.${info.timeLimitSeconds}`);
  if (info.live === LIVE_PHASE.INVITED) {
    panel.append(element('h2', 'games-panel__title', t('games.live.invitedTitle', { name: partnerName })), element('p', 'games-panel__text', t('games.live.invitedText', { limit })));
    const join = button(t('games.live.join'));
    join.addEventListener('click', () => runReady({ game, button: join, label: t('games.live.join'), busy: t('games.live.joining'), sessionId: session.id, feedback }));
    panel.append(join);
  } else {
    panel.append(element('h2', 'games-panel__title', t('games.live.waitingJoinTitle')), createNotice(t('games.live.waitingJoin', { name: partnerName, limit }), 'info'));
  }
  return panel;
}

function buildContinue({ game, info, session, feedback, partnerName }) {
  const { t } = game.context;
  const wrap = element('div', 'games__body');
  if (info.timeUp && info.question.partner === null) wrap.append(createNotice(t('games.live.timeoutNotice'), 'info'));
  if (info.live === LIVE_PHASE.CLOSED_WAITING) {
    wrap.append(createNotice(t('games.live.waitingContinue', { name: partnerName }), 'info'));
    return wrap;
  }
  if (info.partnerContinued) wrap.append(createNotice(t('games.live.partnerContinued', { name: partnerName }), 'info'));
  const labelKey = info.isLast ? 'games.live.finish' : 'games.live.continue';
  const next = button(t(labelKey));
  next.addEventListener('click', () => runReady({ game, button: next, label: t(labelKey), busy: t('games.live.continuing'), sessionId: session.id, feedback, completedNotice: info.isLast }));
  wrap.append(next);
  return wrap;
}

async function runReady({ game, button: trigger, label, busy, sessionId, feedback, completedNotice = false }) {
  const { t } = game.context;
  feedback.replaceChildren();
  setBusy(trigger, true, label, busy);
  try {
    const result = await markReady(sessionId);
    await game.refresh(completedNotice && result.status === 'completed' ? 'games.completedNotice' : null);
  } catch (error) {
    console.error(error);
    feedback.replaceChildren(createNotice(t(gameErrorKey(error)), 'warn'));
    setBusy(trigger, false, label, busy);
    if (['session_not_open', 'no_active_couple', 'round_not_closed'].includes(error.reason)) await game.refresh();
  }
}
