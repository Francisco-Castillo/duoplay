import { fetchCultureResults, fetchLatestSession, fetchServerTime, startGame } from '../../data/games.repo.js';
import { subscribeToCoupleGames } from '../../data/games.realtime.js';
import { loadCoupleState, loadPartnerProfile } from '../../services/couple-state-loader.js';
import { COUPLE_STATUS } from '../../services/couple-status.js';
import { GAME_PHASE, GAME_REWARD_XP, canStartSession, describeSession, gameErrorKey } from '../../services/game-state.js';
import { DEFAULT_TIME_LIMIT_SECONDS, TIME_LIMIT_OPTIONS, computeServerOffsetMs, isLiveSession } from '../../services/live-state.js';
import { createSelectField } from '../../ui/form-field.js';
import { setBusy } from '../../ui/form-helpers.js';
import { createNotice } from '../../ui/notice.js';
import { buildAbandon } from './actions.js';
import { button, element } from './dom.js';
import { buildLive } from './live-view.js';
import { buildAnsweredCard, buildQuestionForm } from './question-cards.js';

// Motor de partidas: sirve a todos los juegos. `definition` sale de services/game-catalog.js.
export function renderGame(context, definition) {
  const { t } = context;
  const view = element('div', 'games');
  const back = element('a', 'back-link', t('games.backToList'));
  back.href = '#/games';
  const title = element('h1', 'page-title', t(definition.titleKey));
  title.tabIndex = -1;
  const body = element('div', 'games__body');
  body.append(createNotice(t('games.loading'), 'info'));
  view.append(back, title, body);

  load({ context, view, body, definition });
  return view;
}

async function load({ context, view, body, definition }) {
  const { t, session } = context;
  try {
    const { current } = await loadCoupleState(session.userId);
    if (!view.isConnected) return;
    if (current.status !== COUPLE_STATUS.ACTIVE) {
      body.replaceChildren(buildNeedsCouple(t));
      return;
    }
    const partner = await loadPartnerProfile(current.partnerId);
    if (!view.isConnected) return;
    const game = createGame({ context, view, body, definition, couple: current.couple, partnerName: partner?.display_name ?? t('games.partnerFallback') });
    await game.refresh();
    startLiveUpdates(game);
  } catch (error) {
    console.error(error);
    if (!view.isConnected) return;
    body.replaceChildren(createNotice(t(gameErrorKey(error)), 'warn'));
  }
}

function buildNeedsCouple(t) {
  const link = element('a', 'button button--block', t('games.needsCouple.action'));
  link.href = '#/couple';
  const wrap = element('div', 'games__body');
  wrap.append(createNotice(t('games.needsCouple.text'), 'info'), link);
  return wrap;
}

// Estado compartido de la pantalla. `refresh` vuelve a leer y a dibujar; un aviso en vivo o una acción lo invocan.
function createGame({ context, view, body, definition, couple, partnerName }) {
  const game = {
    context, view, body, definition, couple, partnerName,
    results: null,             // respuestas correctas ya reveladas (solo juegos de opción múltiple)
    drafts: new Map(),         // borradores de respuesta: un nuevo dibujo no debe borrar lo que se está escribiendo
    serverOffsetMs: 0,         // hora del servidor ≈ Date.now() + serverOffsetMs
    signature: null,           // última lectura dibujada: si no cambió, no se vuelve a dibujar
    sequence: 0,               // descarta lecturas viejas que llegan tarde
    live: { tick: () => {}, closesAtMs: null, refreshedFor: null },
    stop: () => {},
  };
  game.refresh = (noticeKey = null, { force = false } = {}) => refresh(game, noticeKey, force);
  return game;
}

async function refresh(game, noticeKey, force) {
  if (!game.view.isConnected) {
    game.stop();
    return;
  }
  const sequence = ++game.sequence;
  try {
    const [latest, serverTime] = await Promise.all([fetchLatestSession(game.couple.id, game.definition.gameType), fetchServerTime().catch(() => null)]);
    const results = await readResults(game, latest);
    if (sequence !== game.sequence || !game.view.isConnected) return;
    if (serverTime) game.serverOffsetMs = computeServerOffsetMs(serverTime);
    const signature = JSON.stringify([latest, results]);
    if (!noticeKey && !force && signature === game.signature) return;
    game.signature = signature;
    game.results = results;

    const typing = document.activeElement?.id === 'answer-text';
    const choosing = document.activeElement?.classList?.contains('choice__input');
    draw(game, latest, noticeKey);
    if (typing) {
      const input = game.body.querySelector('#answer-text');
      input?.focus();
      input?.setSelectionRange(input.value.length, input.value.length);
    }
    if (choosing) game.body.querySelector('.choice__input:checked')?.focus();
  } catch (error) {
    console.error(error);
    if (sequence !== game.sequence || !game.view.isConnected) return;
    game.body.replaceChildren(createNotice(game.context.t(gameErrorKey(error)), 'warn'));
    game.signature = null;
  }
}

// Respuestas correctas ya reveladas (solo juegos de opción múltiple). Si falla, la partida se sigue viendo sin ellas y
// la próxima lectura las trae: no vale la pena romper la pantalla por esto.
async function readResults(game, session) {
  if (game.definition.kind !== 'choice' || !session) return null;
  try {
    return await fetchCultureResults(session.id);
  } catch (error) {
    console.error(error);
    return game.results;
  }
}

// Avisos en vivo (Realtime, con lectura periódica de respaldo) y cuenta regresiva de la ronda. Todo se libera
// cuando la pantalla deja de estar en el documento.
function startLiveUpdates(game) {
  let unsubscribe = () => {};
  try {
    unsubscribe = subscribeToCoupleGames(game.couple.id, () => game.refresh());
  } catch (error) {
    console.error(error);
  }
  const ticker = setInterval(() => {
    if (!game.view.isConnected) {
      game.stop();
      return;
    }
    game.live.tick();
    const { closesAtMs, refreshedFor } = game.live;
    // Al cerrar la ronda por tiempo, el servidor empieza a mostrar las respuestas: hay que volver a leer.
    if (closesAtMs !== null && Date.now() + game.serverOffsetMs >= closesAtMs && refreshedFor !== closesAtMs) {
      game.live.refreshedFor = closesAtMs;
      game.refresh(null, { force: true });
    }
  }, 250);
  game.stop = () => {
    clearInterval(ticker);
    unsubscribe();
    game.stop = () => {};
  };
}

function draw(game, session, noticeKey) {
  const { context, body, partnerName } = game;
  const { t, locale, session: auth } = context;
  const info = describeSession(session, { userId: auth.userId, locale, results: game.results });

  const intro = element('section', 'games-panel');
  intro.append(
    element('h2', 'games-panel__title', t(game.definition.titleKey)),
    element('p', 'games-panel__text', t(game.definition.textKey, { xp: GAME_REWARD_XP })),
  );

  const children = [];
  if (noticeKey) children.push(createNotice(t(noticeKey, { xp: info.xp }), 'ok'));
  children.push(intro);
  game.live = { tick: () => {}, closesAtMs: null, refreshedFor: game.live.refreshedFor };

  if (isLiveSession(session)) {
    const live = buildLive({ game, session });
    game.live = { tick: live.tick, closesAtMs: live.closesAtMs, refreshedFor: game.live.refreshedFor };
    body.replaceChildren(...children, ...live.nodes);
    return;
  }

  if (info.phase === GAME_PHASE.COMPLETED) children.push(createNotice(t('games.status.completed', { xp: info.xp }), 'ok'));
  if (info.phase === GAME_PHASE.COMPLETED && info.score) children.push(createNotice(t('games.result.score', { correct: info.score.correct, answered: info.score.answered }), 'ok'));
  if (info.phase === GAME_PHASE.ABANDONED) children.push(createNotice(t('games.status.abandoned'), 'info'));
  if (info.phase === GAME_PHASE.WAITING) children.push(createNotice(t('games.status.waiting', { name: partnerName }), 'info'));
  if (info.phase === GAME_PHASE.ANSWERING) children.push(element('p', 'couple-meta', t('games.progress', { done: info.answeredByMe, total: info.total })));

  const showQuestions = [GAME_PHASE.COMPLETED, GAME_PHASE.ANSWERING, GAME_PHASE.WAITING].includes(info.phase);
  if (showQuestions) {
    for (const question of info.questions) {
      if (question.mine !== null || info.phase === GAME_PHASE.COMPLETED) {
        children.push(buildAnsweredCard({ t, question, partnerName, missingKey: info.phase === GAME_PHASE.COMPLETED ? 'games.live.noAnswerTimeout' : 'games.answer.notYet' }));
      } else if (question.position === info.nextPosition) {
        children.push(buildQuestionForm({ game, sessionId: info.sessionId, question }));
      }
    }
  }

  const feedback = element('div', 'form__feedback');
  if (canStartSession(info.phase)) children.push(feedback, buildStart({ game, feedback, info }));
  else children.push(feedback, buildAbandon({ game, feedback, sessionId: info.sessionId }));
  body.replaceChildren(...children);
}

// Dos formas de jugar: a su ritmo (asíncrono) o juntos ahora (simultáneo, con sala de espera y límite de tiempo).
function buildStart({ game, feedback, info }) {
  const { t } = game.context;
  const wrap = element('div', 'games__body');

  const asyncLabel = t(info.phase === GAME_PHASE.NONE ? 'games.start' : 'games.startAnother');
  const asyncButton = button(asyncLabel);
  asyncButton.addEventListener('click', () => start({ game, feedback, button: asyncButton, label: asyncLabel, options: { mode: 'async' } }));

  const live = element('section', 'games-panel');
  live.append(element('h2', 'games-panel__title', t('games.live.startTitle')), element('p', 'games-panel__text', t('games.live.startText')));
  const limit = createSelectField({
    id: 'live-time-limit', label: t('games.live.limitLabel'), hint: t('games.live.limitHint'),
    options: TIME_LIMIT_OPTIONS.map((seconds) => ({ value: seconds === null ? '' : String(seconds), label: seconds === null ? t('games.live.limit.none') : t(`games.live.limit.${seconds}`) })),
    value: String(DEFAULT_TIME_LIMIT_SECONDS),
  });
  const liveLabel = t('games.live.invite');
  const liveButton = button(liveLabel);
  liveButton.addEventListener('click', () => {
    const seconds = limit.select.value === '' ? null : Number(limit.select.value);
    return start({ game, feedback, button: liveButton, label: liveLabel, options: { mode: 'simultaneous', timeLimitSeconds: seconds } });
  });
  live.append(limit.element, liveButton);

  wrap.append(asyncButton, live);
  return wrap;
}

async function start({ game, feedback, button: trigger, label, options }) {
  const { t } = game.context;
  feedback.replaceChildren();
  setBusy(trigger, true, label, t('games.starting'));
  try {
    await startGame({ gameType: game.definition.gameType, ...options });
    await game.refresh();
  } catch (error) {
    console.error(error);
    feedback.replaceChildren(createNotice(t(gameErrorKey(error)), 'warn'));
    setBusy(trigger, false, label, t('games.starting'));
    if (error.reason === 'session_in_progress') await game.refresh();
  }
}
