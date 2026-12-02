import { submitAnswer } from '../../data/games.repo.js';
import { MAX_ANSWER_LENGTH, STALE_SESSION_REASONS, gameErrorKey, validateAnswer } from '../../services/game-state.js';
import { createTextareaField } from '../../ui/form-field.js';
import { createSubmitButton, setBusy } from '../../ui/form-helpers.js';
import { createNotice } from '../../ui/notice.js';
import { element } from './dom.js';
import { buildChoiceForm } from './choice-cards.js';


// Pregunta ya respondida (por mí o con la ronda cerrada): mi respuesta (violeta) y la de la otra persona (coral).
// `missingKey` es el texto cuando la otra persona no respondió.
export function buildAnsweredCard({ t, question, partnerName, missingKey = 'games.answer.notYet', title = null }) {
  const card = element('article', 'question-card');
  card.append(element('p', 'question-card__position', title ?? t('games.questionNumber', { number: question.position })), element('h3', 'question-card__text', question.text));
  const mine = element('div', 'answer answer--solo');
  mine.append(element('p', 'answer__author', t('games.answer.yours')), element('p', 'answer__text', question.mine ?? t('games.answer.noneYours')));
  const theirs = element('div', 'answer answer--shared');
  theirs.append(element('p', 'answer__author', t('games.answer.theirs', { name: partnerName })), element('p', 'answer__text', question.partner ?? t(missingKey, { name: partnerName })));
  if (question.partner === null) theirs.classList.add('answer--empty');
  // "Cultura": con la respuesta correcta ya revelada, cada respuesta lleva su veredicto (siempre en texto, no solo color).
  if (question.result) {
    if (question.mine !== null) mine.append(buildVerdict(t, question.result.mineCorrect));
    if (question.partner !== null) theirs.append(buildVerdict(t, question.result.partnerCorrect));
  }
  card.append(mine, theirs);
  if (question.result) card.append(buildCorrectAnswer(t, question.result));
  return card;
}

function buildVerdict(t, correct) {
  return element('p', `answer__verdict answer__verdict--${correct ? 'ok' : 'bad'}`, t(correct ? 'games.result.correct' : 'games.result.incorrect'));
}

function buildCorrectAnswer(t, result) {
  const box = element('div', 'result');
  box.append(element('p', 'result__answer', t('games.result.correctAnswer', { answer: result.correctText })));
  if (result.explanation) box.append(element('p', 'result__why', result.explanation));
  return box;
}

// El formulario depende del formato de la pregunta: texto libre u opción múltiple.
export function buildQuestionForm(args) {
  return args.question.kind === 'choice' ? buildChoiceForm(args) : buildAnswerForm(args);
}

// Formulario de respuesta. El borrador se conserva en game.drafts: un aviso en vivo vuelve a dibujar la pantalla
// y no debe borrar lo que la persona está escribiendo.
export function buildAnswerForm({ game, sessionId, question, title = null }) {
  const { t } = game.context;
  const draftKey = `${sessionId}:${question.position}`;
  const card = element('form', 'question-card question-card--current');
  card.noValidate = true;
  card.append(element('p', 'question-card__position', title ?? t('games.questionNumber', { number: question.position })), element('h3', 'question-card__text', question.text));

  const field = createTextareaField({ id: 'answer-text', label: t('games.answer.label'), hint: t('games.answer.hint', { max: MAX_ANSWER_LENGTH }), maxLength: MAX_ANSWER_LENGTH });
  field.input.value = game.drafts.get(draftKey) ?? '';
  field.input.addEventListener('input', () => game.drafts.set(draftKey, field.input.value));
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
      const result = await submitAnswer({ sessionId, position: question.position, answer: field.input.value.trim() });
      game.drafts.delete(draftKey);
      await game.refresh(result.status === 'completed' ? 'games.completedNotice' : null);
    } catch (error) {
      console.error(error);
      feedback.replaceChildren(createNotice(t(gameErrorKey(error)), 'warn'));
      setBusy(submit, false, label, t('games.answer.submitting'));
      if (STALE_SESSION_REASONS.includes(error.reason)) await game.refresh();
    }
  });
  return card;
}
