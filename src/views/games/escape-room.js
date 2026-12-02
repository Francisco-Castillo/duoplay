import { fetchEscapeState, fetchLatestSession, fetchServerTime, markReady, startGame } from '../../data/games.repo.js';
import { subscribeToCoupleGames } from '../../data/games.realtime.js';
import { loadCoupleState, loadPartnerProfile } from '../../services/couple-state-loader.js';
import { COUPLE_STATUS } from '../../services/couple-status.js';
import { DEFAULT_GOAL_SECONDS, ESCAPE_PHASE, GOAL_OPTIONS, describeEscape, describeGoal, escapeErrorKey } from '../../services/escape-state.js';
import { GAME_REWARD_XP } from '../../services/game-state.js';
import { computeServerOffsetMs, formatCountdown } from '../../services/live-state.js';
import { createSelectField } from '../../ui/form-field.js';
import { setBusy } from '../../ui/form-helpers.js';
import { createNotice } from '../../ui/notice.js';
import { LOBBY_ABANDON_KEYS, buildAbandon } from './actions.js';
import { button, element } from './dom.js';
import { buildCurrentPuzzle, buildDonePuzzle, buildNotes } from './escape-cards.js';

// Pantalla del Escape room. A diferencia de los juegos de preguntas, todo su estado sale de get_escape_state.
// Un aviso en vivo o una acción vuelven a leer y a dibujar (mismo esquema que el motor de partidas).
export function renderEscape(context, definition) {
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
    body.replaceChildren(createNotice(t(escapeErrorKey(error)), 'warn'));
  }
}

function buildNeedsCouple(t) {
  const link = element('a', 'button button--block', t('games.needsCouple.action'));
  link.href = '#/couple';
  const wrap = element('div', 'games__body');
  wrap.append(createNotice(t('games.needsCouple.text'), 'info'), link);
  return wrap;
}

function createGame({ context, view, body, definition, couple, partnerName }) {
  const game = {
    context, view, body, definition, couple, partnerName,
    flash: null,         // aviso de una sola vez ({ key, tone }) que el próximo dibujo muestra y descarta
    drafts: new Map(),   // borradores de respuesta y de nota: un nuevo dibujo no debe borrar lo que se está escribiendo
    serverOffsetMs: 0,   // hora del servidor ≈ Date.now() + serverOffsetMs
    tick: () => {},      // actualiza la cuenta regresiva sin volver a dibujar
    signature: null,     // última lectura dibujada: si no cambió, no se vuelve a dibujar
    sequence: 0,         // descarta lecturas viejas que llegan tarde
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
    const state = latest && latest.status !== 'abandoned' ? await fetchEscapeState(latest.id) : null;
    if (sequence !== game.sequence || !game.view.isConnected) return;
    if (serverTime) game.serverOffsetMs = computeServerOffsetMs(serverTime);
    const signature = JSON.stringify([latest?.id ?? null, latest?.status ?? null, latest?.game_participants ?? null, state]);
    if (!noticeKey && !force && signature === game.signature) return;
    game.signature = signature;

    const focusedId = document.activeElement?.id;
    draw(game, latest, state, noticeKey);
    if (focusedId === 'escape-answer' || focusedId === 'escape-note') {
      const input = game.body.querySelector(`#${focusedId}`);
      input?.focus();
      input?.setSelectionRange(input.value.length, input.value.length);
    }
  } catch (error) {
    console.error(error);
    if (sequence !== game.sequence || !game.view.isConnected) return;
    game.body.replaceChildren(createNotice(game.context.t(escapeErrorKey(error)), 'warn'));
    game.signature = null;
  }
}

// Avisos en vivo (Realtime, con lectura periódica de respaldo). Se liberan cuando la pantalla sale del documento.
function startLiveUpdates(game) {
  let unsubscribe = () => {};
  try {
    unsubscribe = subscribeToCoupleGames(game.couple.id, () => game.refresh());
  } catch (error) {
    console.error(error);
  }
  const watchdog = setInterval(() => {
    if (!game.view.isConnected) game.stop();
    else game.tick();
  }, 1000);
  game.stop = () => {
    clearInterval(watchdog);
    unsubscribe();
    game.stop = () => {};
  };
}

function draw(game, latest, state, noticeKey) {
  const { t, locale, session: auth } = game.context;
  const info = describeEscape(state, { userId: auth.userId, locale, participants: latest?.game_participants });
  const children = [];
  if (noticeKey) children.push(createNotice(t(noticeKey, { xp: GAME_REWARD_XP }), 'ok'));
  if (game.flash) children.push(createNotice(t(game.flash.key), game.flash.tone));
  game.flash = null;
  game.tick = () => {};

  if (info.phase === ESCAPE_PHASE.PLAYING) children.push(...buildPlaying({ game, info }));
  else if (info.phase === ESCAPE_PHASE.INVITED || info.phase === ESCAPE_PHASE.WAITING_JOIN) children.push(...buildLobby({ game, info }));
  else children.push(...buildIdle({ game, info, latest }));
  game.body.replaceChildren(...children);
  game.tick();
}

function buildIntro(t, title = t('games.escape.title'), text = t('games.escape.text', { xp: GAME_REWARD_XP })) {
  const intro = element('section', 'games-panel');
  intro.append(element('h2', 'games-panel__title', title), element('p', 'games-panel__text', text));
  return intro;
}

function buildPlaying({ game, info }) {
  const { t } = game.context;
  const feedback = element('div', 'form__feedback');
  const nodes = [buildIntro(t, info.roomTitle, info.roomIntro)];
  nodes.push(element('p', 'couple-meta', t('escape.progress', { current: info.solved + 1, total: info.total })));
  if (info.goalMs !== null) nodes.push(buildGoal({ game, info }));
  for (const puzzle of info.done) nodes.push(buildDonePuzzle({ game, puzzle, total: info.total }));
  if (info.current) nodes.push(buildCurrentPuzzle({ game, info, puzzle: info.current }));
  nodes.push(buildNotes({ game, info }), feedback, buildAbandon({ game, feedback, sessionId: info.sessionId }));
  return nodes;
}

// Sin partida, completada o abandonada: resumen (si lo hay) y botón para empezar una sala.
function buildIdle({ game, info, latest }) {
  const { t } = game.context;
  const feedback = element('div', 'form__feedback');
  const nodes = [buildIntro(t)];
  if (info.phase === ESCAPE_PHASE.COMPLETED) {
    nodes.push(createNotice(t('escape.status.completed', { xp: GAME_REWARD_XP }), 'ok'));
    nodes.push(element('h2', 'games-panel__title', info.roomTitle));
    for (const puzzle of info.done) nodes.push(buildDonePuzzle({ game, puzzle, total: info.total }));
  } else if (latest?.status === 'abandoned') {
    nodes.push(createNotice(t('escape.status.abandoned'), 'info'));
  }
  nodes.push(feedback, buildStart({ game, feedback, label: t(latest ? 'escape.startAnother' : 'escape.start') }), buildInvite({ game, feedback }));
  return nodes;
}

// Tiempo objetivo (solo modo simultáneo): una meta suave. Al vencer solo cambia el texto; la sala sigue abierta.
function buildGoal({ game, info }) {
  const { t } = game.context;
  const timer = element('p', 'round-header__timer escape-goal');
  timer.setAttribute('role', 'timer');
  game.tick = () => {
    const goal = describeGoal(info.goalMs, Date.now() + game.serverOffsetMs);
    timer.textContent = goal.reached ? t('escape.live.goalReached') : t('escape.live.timeLeft', { time: formatCountdown(goal.remainingMs) });
    timer.classList.toggle('escape-goal--reached', goal.reached);
  };
  return timer;
}

function goalLabel(t, seconds) {
  return seconds === null ? t('escape.live.goal.none') : t(`escape.live.goal.${seconds}`);
}

// Sala de espera (modo simultáneo): invitación recibida o esperando a la otra persona.
function buildLobby({ game, info }) {
  const { t } = game.context;
  const feedback = element('div', 'form__feedback');
  const goal = goalLabel(t, info.timeLimitSeconds);
  const panel = element('section', 'games-panel');
  if (info.phase === ESCAPE_PHASE.INVITED) {
    panel.append(element('h2', 'games-panel__title', t('escape.live.invitedTitle', { name: game.partnerName })), element('p', 'games-panel__text', t('escape.live.invitedText', { goal })));
    const label = t('escape.live.join');
    const join = button(label);
    join.addEventListener('click', async () => {
      feedback.replaceChildren();
      setBusy(join, true, label, t('escape.live.joining'));
      try {
        await markReady(info.sessionId);
        await game.refresh();
      } catch (error) {
        console.error(error);
        feedback.replaceChildren(createNotice(t(escapeErrorKey(error)), 'warn'));
        setBusy(join, false, label, t('escape.live.joining'));
        if (['session_not_open', 'no_active_couple'].includes(error.reason)) await game.refresh(null, { force: true });
      }
    });
    panel.append(join);
  } else {
    panel.append(element('h2', 'games-panel__title', t('escape.live.waitingTitle')), createNotice(t('escape.live.waiting', { name: game.partnerName, goal }), 'info'));
  }
  return [buildIntro(t), panel, feedback, buildAbandon({ game, feedback, sessionId: info.sessionId, keys: LOBBY_ABANDON_KEYS })];
}

// Empezar una sala: a su ritmo (asíncrono) o juntos ahora (simultáneo, con sala de espera y tiempo objetivo).
function buildStart({ game, feedback, label }) {
  const trigger = button(label);
  trigger.addEventListener('click', () => start({ game, feedback, trigger, label, options: { mode: 'async' } }));
  return trigger;
}

function buildInvite({ game, feedback }) {
  const { t } = game.context;
  const panel = element('section', 'games-panel');
  panel.append(element('h2', 'games-panel__title', t('escape.live.startTitle')), element('p', 'games-panel__text', t('escape.live.startText')));
  const goal = createSelectField({
    id: 'escape-goal', label: t('escape.live.goalLabel'), hint: t('escape.live.goalHint'),
    options: GOAL_OPTIONS.map((seconds) => ({ value: seconds === null ? '' : String(seconds), label: goalLabel(t, seconds) })),
    value: String(DEFAULT_GOAL_SECONDS),
  });
  const label = t('escape.live.invite');
  const invite = button(label);
  invite.addEventListener('click', () => {
    const seconds = goal.select.value === '' ? null : Number(goal.select.value);
    return start({ game, feedback, trigger: invite, label, options: { mode: 'simultaneous', timeLimitSeconds: seconds } });
  });
  panel.append(goal.element, invite);
  return panel;
}

async function start({ game, feedback, trigger, label, options }) {
  const { t } = game.context;
  feedback.replaceChildren();
  setBusy(trigger, true, label, t('escape.starting'));
  try {
    await startGame({ gameType: game.definition.gameType, ...options });
    await game.refresh();
  } catch (error) {
    console.error(error);
    feedback.replaceChildren(createNotice(t(escapeErrorKey(error)), 'warn'));
    setBusy(trigger, false, label, t('escape.starting'));
    if (error.reason === 'session_in_progress') await game.refresh();
  }
}
