import { requestEscapeHint, revealEscapeSolution, sendEscapeNote, submitEscapeAttempt } from '../../data/games.repo.js';
import {
  ESCAPE_STALE_REASONS, MAX_ESCAPE_ANSWER_LENGTH, MAX_ESCAPE_NOTE_LENGTH, escapeErrorKey, validateEscapeAnswer, validateEscapeNote,
} from '../../services/escape-state.js';
import { createField } from '../../ui/form-field.js';
import { createSubmitButton, setBusy } from '../../ui/form-helpers.js';
import { createNotice } from '../../ui/notice.js';
import { button, element } from './dom.js';

// Todo texto que escribe una persona (intentos, notas) se inserta con textContent, nunca como HTML.

function buildClue({ label, text, shared = false }) {
  const box = element('div', `answer${shared ? ' answer--shared' : ''}`);
  box.append(element('p', 'answer__author', label), element('p', 'answer__text', text));
  return box;
}

// Acertijo ya terminado: plegado, con las dos pistas, la solución y la explicación.
export function buildDonePuzzle({ game, puzzle, total }) {
  const { t } = game.context;
  const card = element('details', 'question-card escape-done');
  const by = puzzle.revealed ? t('escape.done.revealed') : puzzle.solvedByMe ? t('escape.done.solvedByYou') : t('escape.done.solvedBy', { name: game.partnerName });
  const summary = element('summary', 'escape-done__summary', t('escape.done.summary', { number: puzzle.position, title: puzzle.title }));
  card.append(summary, element('p', 'question-card__position', `${t('escape.puzzleOf', { number: puzzle.position, total })} · ${by}`));
  card.append(buildClue({ label: t('escape.clue.mine'), text: puzzle.myClue }));
  if (puzzle.otherClue) card.append(buildClue({ label: t('escape.clue.theirs', { name: game.partnerName }), text: puzzle.otherClue, shared: true }));
  const result = element('div', 'result');
  result.append(element('p', 'result__answer', t('escape.done.solution', { solution: puzzle.solution })));
  if (puzzle.explanation) result.append(element('p', 'result__why', puzzle.explanation));
  card.append(result);
  return card;
}

// Acertijo vigente: mi pista (violeta), la ayuda si se pidió, el formulario de respuesta, los intentos y revelar.
export function buildCurrentPuzzle({ game, info, puzzle }) {
  const { t } = game.context;
  const card = element('section', 'question-card question-card--current');
  card.append(element('p', 'question-card__position', t('escape.puzzleOf', { number: puzzle.position, total: info.total })), element('h3', 'question-card__text', puzzle.title));
  card.append(buildClue({ label: t('escape.clue.mine'), text: puzzle.myClue }), element('p', 'couple-meta', t('escape.clue.mineHint')));
  if (puzzle.hintUsed && puzzle.hint) card.append(buildClue({ label: t('escape.hint.label'), text: puzzle.hint, shared: true }));
  const feedback = element('div', 'form__feedback');
  card.append(buildAnswerForm({ game, info, puzzle, feedback }));
  if (info.attempts.length > 0) card.append(buildAttempts({ game, info }));
  const actions = element('div', 'games__body');
  if (!puzzle.hintUsed) actions.append(buildHintButton({ game, info, puzzle, feedback }));
  actions.append(buildReveal({ game, info, puzzle, feedback }));
  card.append(feedback, actions);
  return card;
}

function buildAnswerForm({ game, info, puzzle, feedback }) {
  const { t } = game.context;
  const draftKey = `answer:${info.sessionId}:${puzzle.position}`;
  const form = element('form', 'games__body');
  form.noValidate = true;
  const field = createField({ id: 'escape-answer', label: t('escape.answer.label'), hint: t('escape.answer.hint', { max: MAX_ESCAPE_ANSWER_LENGTH }), maxLength: MAX_ESCAPE_ANSWER_LENGTH, value: game.drafts.get(draftKey) ?? '' });
  field.input.required = false;
  field.input.autocomplete = 'off';
  field.input.addEventListener('input', () => game.drafts.set(draftKey, field.input.value));
  const label = t('escape.answer.submit');
  const submit = createSubmitButton(label);
  form.append(field.element, submit);
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    feedback.replaceChildren();
    const errorKey = validateEscapeAnswer(field.input.value);
    field.setError(errorKey ? t(errorKey) : null);
    if (errorKey) return;
    setBusy(submit, true, label, t('escape.answer.submitting'));
    try {
      const result = await submitEscapeAttempt({ sessionId: info.sessionId, position: puzzle.position, answer: field.input.value.trim() });
      game.drafts.delete(draftKey);
      if (result.correct) {
        await game.refresh(result.status === 'completed' ? 'escape.completedNotice' : 'escape.solvedNotice');
        return;
      }
      setBusy(submit, false, label, t('escape.answer.submitting'));
      game.flash = { key: 'escape.answer.wrong', tone: 'info' };
      await game.refresh(null, { force: true });
    } catch (error) {
      await handleFailure({ game, error, feedback });
      setBusy(submit, false, label, t('escape.answer.submitting'));
    }
  });
  return form;
}

function buildAttempts({ game, info }) {
  const { t } = game.context;
  const box = element('div', 'games__body');
  box.append(element('h4', 'couple-meta', t('escape.attempts.title')));
  const list = element('ul', 'escape-list');
  for (const attempt of info.attempts) {
    const item = element('li', `escape-list__item${attempt.mine ? '' : ' escape-list__item--shared'}`);
    item.append(element('span', 'escape-list__author', attempt.mine ? t('escape.you') : game.partnerName), element('span', 'escape-list__text', attempt.text));
    list.append(item);
  }
  box.append(list);
  return box;
}

function buildHintButton({ game, info, puzzle, feedback }) {
  const { t } = game.context;
  const label = t('escape.hint.ask');
  const ask = button(label, 'button button--block button--ghost');
  ask.addEventListener('click', async () => {
    setBusy(ask, true, label, t('escape.hint.asking'));
    try {
      await requestEscapeHint({ sessionId: info.sessionId, position: puzzle.position });
      await game.refresh(null, { force: true });
    } catch (error) {
      await handleFailure({ game, error, feedback });
      setBusy(ask, false, label, t('escape.hint.asking'));
    }
  });
  return ask;
}

// Revelar la solución, con confirmación en línea. Sin penalización: se sigue con el acertijo siguiente.
function buildReveal({ game, info, puzzle, feedback }) {
  const { t } = game.context;
  const box = element('div', 'couple-confirm');
  const reveal = button(t('escape.reveal.button'), 'button button--block button--ghost');
  const restore = () => { box.replaceChildren(); reveal.hidden = false; };
  reveal.addEventListener('click', () => {
    reveal.hidden = true;
    const question = element('p', 'couple-meta', t('escape.reveal.confirm'));
    question.setAttribute('role', 'alert');
    const row = element('div', 'couple-confirm__buttons');
    const keep = button(t('escape.reveal.no'), 'button button--ghost');
    const confirm = button(t('escape.reveal.yes'), 'button');
    keep.addEventListener('click', restore);
    confirm.addEventListener('click', async () => {
      setBusy(confirm, true, t('escape.reveal.yes'), t('escape.reveal.busy'));
      keep.disabled = true;
      try {
        const result = await revealEscapeSolution({ sessionId: info.sessionId, position: puzzle.position });
        await game.refresh(result.status === 'completed' ? 'escape.completedNotice' : 'escape.revealedNotice');
      } catch (error) {
        await handleFailure({ game, error, feedback });
        restore();
      }
    });
    row.append(keep, confirm);
    box.replaceChildren(question, row);
    keep.focus();
  });
  const wrap = element('div', 'games__body');
  wrap.append(reveal, box);
  return wrap;
}

// Notas entre las dos personas: la manera de contarse las pistas dentro de la app.
export function buildNotes({ game, info }) {
  const { t } = game.context;
  const draftKey = `note:${info.sessionId}`;
  const panel = element('section', 'games-panel');
  panel.append(element('h2', 'games-panel__title', t('escape.notes.title')));
  if (info.notes.length === 0) {
    panel.append(element('p', 'games-panel__text', t('escape.notes.empty')));
  } else {
    const list = element('ul', 'escape-list');
    for (const note of info.notes) {
      const item = element('li', `escape-list__item${note.mine ? '' : ' escape-list__item--shared'}`);
      item.append(element('span', 'escape-list__author', note.mine ? t('escape.you') : game.partnerName), element('span', 'escape-list__text', note.text));
      list.append(item);
    }
    panel.append(list);
  }
  const feedback = element('div', 'form__feedback');
  const form = element('form', 'games__body');
  form.noValidate = true;
  const field = createField({ id: 'escape-note', label: t('escape.notes.label'), hint: t('escape.notes.hint', { max: MAX_ESCAPE_NOTE_LENGTH }), maxLength: MAX_ESCAPE_NOTE_LENGTH, value: game.drafts.get(draftKey) ?? '' });
  field.input.required = false;
  field.input.autocomplete = 'off';
  field.input.addEventListener('input', () => game.drafts.set(draftKey, field.input.value));
  const label = t('escape.notes.send');
  const submit = createSubmitButton(label);
  form.append(field.element, submit);
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    feedback.replaceChildren();
    const errorKey = validateEscapeNote(field.input.value);
    field.setError(errorKey ? t(errorKey) : null);
    if (errorKey) return;
    setBusy(submit, true, label, t('escape.notes.sending'));
    try {
      await sendEscapeNote({ sessionId: info.sessionId, body: field.input.value.trim() });
      game.drafts.delete(draftKey);
      await game.refresh(null, { force: true });
    } catch (error) {
      await handleFailure({ game, error, feedback });
      setBusy(submit, false, label, t('escape.notes.sending'));
    }
  });
  panel.append(form, feedback);
  return panel;
}

async function handleFailure({ game, error, feedback }) {
  console.error(error);
  if (ESCAPE_STALE_REASONS.includes(error.reason)) {
    game.flash = { key: escapeErrorKey(error), tone: 'warn' };
    await game.refresh(null, { force: true });
    return;
  }
  feedback.replaceChildren(createNotice(game.context.t(escapeErrorKey(error)), 'warn'));
}
