import { abandonSession, fetchLatestSession, startQuestionsGame, submitAnswer } from '../../data/games.repo.js';
import { loadCoupleState, loadPartnerProfile } from '../../services/couple-state-loader.js';
import { COUPLE_STATUS } from '../../services/couple-status.js';
import { GAME_PHASE, GAME_REWARD_XP, MAX_ANSWER_LENGTH, canStartSession, describeSession, gameErrorKey, validateAnswer } from '../../services/game-state.js';
import { createTextareaField } from '../../ui/form-field.js';
import { createSubmitButton, setBusy } from '../../ui/form-helpers.js';
import { createNotice } from '../../ui/notice.js';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function button(label, className = 'button button--block') {
  const node = element('button', className, label);
  node.type = 'button';
  return node;
}

export function render(context) {
  const { t } = context;
  const view = element('div', 'games');
  const title = element('h1', 'page-title', t('games.title'));
  title.tabIndex = -1;
  const body = element('div', 'games__body');
  body.append(createNotice(t('games.loading'), 'info'));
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
    const [partner, latest] = await Promise.all([loadPartnerProfile(current.partnerId), fetchLatestSession(current.couple.id)]);
    if (!view.isConnected) return;
    const game = { context, body, view, couple: current.couple, partnerName: partner?.display_name ?? t('games.partnerFallback') };
    draw(game, latest);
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

// Vuelve a leer la partida y la dibuja; `noticeKey` es un aviso de éxito opcional.
async function refresh(game, noticeKey) {
  try {
    const latest = await fetchLatestSession(game.couple.id);
    if (!game.view.isConnected) return;
    draw(game, latest, noticeKey);
  } catch (error) {
    console.error(error);
    game.body.replaceChildren(createNotice(game.context.t(gameErrorKey(error)), 'warn'));
  }
}

function draw(game, session, noticeKey) {
  const { context, body, partnerName } = game;
  const { t, locale, session: auth } = context;
  const info = describeSession(session, { userId: auth.userId, locale });

  const intro = element('section', 'games-panel');
  intro.append(
    element('h2', 'games-panel__title', t('games.questions.title')),
    element('p', 'games-panel__text', t('games.questions.text', { xp: GAME_REWARD_XP })),
  );

  const children = [];
  if (noticeKey) children.push(createNotice(t(noticeKey, { xp: info.xp }), 'ok'));
  children.push(intro);

  if (info.phase === GAME_PHASE.COMPLETED) children.push(createNotice(t('games.status.completed', { xp: info.xp }), 'ok'));
  if (info.phase === GAME_PHASE.ABANDONED) children.push(createNotice(t('games.status.abandoned'), 'info'));
  if (info.phase === GAME_PHASE.WAITING) children.push(createNotice(t('games.status.waiting', { name: partnerName }), 'info'));
  if (info.phase === GAME_PHASE.ANSWERING) children.push(element('p', 'couple-meta', t('games.progress', { done: info.answeredByMe, total: info.total })));

  const showQuestions = info.phase === GAME_PHASE.COMPLETED || info.phase === GAME_PHASE.ANSWERING || info.phase === GAME_PHASE.WAITING;
  if (showQuestions) {
    for (const question of info.questions) {
      if (question.mine !== null || info.phase === GAME_PHASE.COMPLETED) children.push(buildAnsweredCard({ t, question, partnerName }));
      else if (question.position === info.nextPosition) children.push(buildAnswerForm({ game, info, question }));
    }
  }

  const feedback = element('div', 'form__feedback');
  if (canStartSession(info.phase)) children.push(feedback, buildStart({ game, feedback, info }));
  else children.push(feedback, buildAbandon({ game, feedback, sessionId: info.sessionId }));
  body.replaceChildren(...children);
}

function buildAnsweredCard({ t, question, partnerName }) {
  const card = element('article', 'question-card');
  card.append(element('p', 'question-card__position', t('games.questionNumber', { number: question.position })), element('h3', 'question-card__text', question.text));
  const mine = element('div', 'answer answer--solo');
  mine.append(element('p', 'answer__author', t('games.answer.yours')), element('p', 'answer__text', question.mine ?? t('games.answer.noneYours')));
  const theirs = element('div', 'answer answer--shared');
  theirs.append(element('p', 'answer__author', t('games.answer.theirs', { name: partnerName })), element('p', 'answer__text', question.partner ?? t('games.answer.notYet', { name: partnerName })));
  if (question.partner === null) theirs.classList.add('answer--empty');
  card.append(mine, theirs);
  return card;
}

function buildAnswerForm({ game, info, question }) {
  const { t } = game.context;
  const card = element('form', 'question-card question-card--current');
  card.noValidate = true;
  card.append(element('p', 'question-card__position', t('games.questionNumber', { number: question.position })), element('h3', 'question-card__text', question.text));

  const field = createTextareaField({ id: 'answer-text', label: t('games.answer.label'), hint: t('games.answer.hint', { max: MAX_ANSWER_LENGTH }), maxLength: MAX_ANSWER_LENGTH });
  const feedback = element('div', 'form__feedback');
  const label = t('games.answer.submit');
  const submit = createSubmitButton(label);
  card.append(field.element, feedback, submit);

  card.addEventListener('submit', async (event) => {
    event.preventDefault();
    feedback.replaceChildren();
    const errorKey = validateAnswer(field.input.value);
    if (errorKey) {
      field.setError(t(errorKey));
      return;
    }
    field.setError(null);
    setBusy(submit, true, label, t('games.answer.submitting'));
    try {
      const result = await submitAnswer({ sessionId: info.sessionId, position: question.position, answer: field.input.value.trim() });
      await refresh(game, result.status === 'completed' ? 'games.completedNotice' : null);
    } catch (error) {
      console.error(error);
      feedback.replaceChildren(createNotice(t(gameErrorKey(error)), 'warn'));
      setBusy(submit, false, label, t('games.answer.submitting'));
      if (['session_not_open', 'no_active_couple', 'already_answered'].includes(error.reason)) await refresh(game);
    }
  });
  return card;
}

function buildStart({ game, feedback, info }) {
  const { t } = game.context;
  const label = t(info.phase === GAME_PHASE.NONE ? 'games.start' : 'games.startAnother');
  const start = button(label);
  start.addEventListener('click', async () => {
    feedback.replaceChildren();
    setBusy(start, true, label, t('games.starting'));
    try {
      await startQuestionsGame();
      await refresh(game);
    } catch (error) {
      console.error(error);
      feedback.replaceChildren(createNotice(t(gameErrorKey(error)), 'warn'));
      setBusy(start, false, label, t('games.starting'));
      if (error.reason === 'session_in_progress') await refresh(game);
    }
  });
  return start;
}

function buildAbandon({ game, feedback, sessionId }) {
  const { t } = game.context;
  const box = element('div', 'couple-confirm');
  const abandon = button(t('games.abandon'), 'button button--block button--ghost');
  const restore = () => { box.replaceChildren(); abandon.hidden = false; };
  abandon.addEventListener('click', () => {
    abandon.hidden = true;
    const question = element('p', 'couple-meta', t('games.abandonConfirm'));
    question.setAttribute('role', 'alert');
    const row = element('div', 'couple-confirm__buttons');
    const keep = button(t('games.abandonNo'), 'button button--ghost');
    const confirm = button(t('games.abandonYes'), 'button');
    keep.addEventListener('click', restore);
    confirm.addEventListener('click', async () => {
      setBusy(confirm, true, t('games.abandonYes'), t('games.abandoning'));
      keep.disabled = true;
      try {
        await abandonSession(sessionId);
        await refresh(game, 'games.abandonedNotice');
      } catch (error) {
        console.error(error);
        feedback.replaceChildren(createNotice(t(gameErrorKey(error)), 'warn'));
        restore();
        if (error.reason === 'session_not_open') await refresh(game);
      }
    });
    row.append(keep, confirm);
    box.replaceChildren(question, row);
    keep.focus();
  });
  const wrap = element('div', 'games__body');
  wrap.append(abandon, box);
  return wrap;
}
