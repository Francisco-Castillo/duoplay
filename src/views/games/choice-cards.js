import { submitAnswer } from '../../data/games.repo.js';
import { STALE_SESSION_REASONS, gameErrorKey } from '../../services/game-state.js';
import { createSubmitButton, setBusy } from '../../ui/form-helpers.js';
import { createNotice } from '../../ui/notice.js';
import { element } from './dom.js';


// Pregunta de opción múltiple. La respuesta que se envía es el número de la opción. La opción elegida se conserva en
// game.drafts: un aviso en vivo vuelve a dibujar la pantalla y no debe perder la selección.
export function buildChoiceForm({ game, sessionId, question, title = null }) {
  const { t } = game.context;
  const draftKey = `${sessionId}:${question.position}`;
  const card = element('form', 'question-card question-card--current');
  card.noValidate = true;
  const heading = element('h3', 'question-card__text', question.text);
  heading.id = 'choice-question';
  card.append(element('p', 'question-card__position', title ?? t('games.questionNumber', { number: question.position })), heading);

  const group = element('div', 'choice');
  group.setAttribute('role', 'radiogroup');
  group.setAttribute('aria-labelledby', 'choice-question');
  const selected = game.drafts.get(draftKey) ?? null;
  for (const option of question.options) {
    const label = element('label', 'choice__option');
    const input = element('input', 'choice__input');
    input.type = 'radio';
    input.name = 'choice-option';
    input.value = String(option.position);
    input.checked = selected === input.value;
    input.addEventListener('change', () => game.drafts.set(draftKey, input.value));
    label.append(input, element('span', 'choice__text', option.text));
    group.append(label);
  }
  const hint = element('p', 'couple-meta', t('games.choice.hint'));
  const feedback = element('div', 'form__feedback');
  const submitLabel = t('games.answer.submit');
  const submit = createSubmitButton(submitLabel);
  card.append(group, hint, feedback, submit);

  card.addEventListener('submit', async (event) => {
    event.preventDefault();
    feedback.replaceChildren();
    const chosen = game.drafts.get(draftKey);
    if (!chosen) {
      feedback.replaceChildren(createNotice(t('games.choice.required'), 'warn'));
      return;
    }
    setBusy(submit, true, submitLabel, t('games.answer.submitting'));
    try {
      const result = await submitAnswer({ sessionId, position: question.position, answer: chosen });
      game.drafts.delete(draftKey);
      await game.refresh(result.status === 'completed' ? 'games.completedNotice' : null);
    } catch (error) {
      console.error(error);
      feedback.replaceChildren(createNotice(t(gameErrorKey(error)), 'warn'));
      setBusy(submit, false, submitLabel, t('games.answer.submitting'));
      if (STALE_SESSION_REASONS.includes(error.reason)) await game.refresh();
    }
  });
  return card;
}
