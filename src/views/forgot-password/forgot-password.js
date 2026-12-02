import { requestPasswordReset } from '../../data/auth.repo.js';
import { authErrorKey } from '../../services/auth-errors.js';
import { collectErrors, validateEmail } from '../../services/validation.js';
import { createField } from '../../ui/form-field.js';
import { createLink, createLinkRow, createSubmitButton, setBusy } from '../../ui/form-helpers.js';
import { createNotice } from '../../ui/notice.js';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

export function render({ t, session }) {
  const view = element('div', 'auth');
  const title = element('h1', 'page-title', t('auth.forgot.title'));
  title.tabIndex = -1;
  view.append(title, element('p', 'lead', t('auth.forgot.intro')));
  if (!session.available) view.append(createNotice(t('auth.errors.unavailable'), 'warn'));

  const form = element('form', 'form');
  form.noValidate = true;
  const email = createField({ id: 'forgot-email', label: t('auth.common.email'), type: 'email', autocomplete: 'email' });
  const feedback = element('div', 'form__feedback');
  const submit = createSubmitButton(t('auth.forgot.submit'));
  submit.disabled = !session.available;
  form.append(email.element, feedback, submit);

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    feedback.replaceChildren();
    const error = validateEmail(email.input.value);
    email.setError(error ? t(error) : null);
    if (error) return;

    setBusy(submit, true, t('auth.forgot.submit'), t('auth.common.sending'));
    try {
      await requestPasswordReset({ email: email.input.value.trim() });
      // Respuesta idéntica exista o no la cuenta.
      form.replaceWith(createNotice(t('auth.forgot.sent'), 'ok'), createNotice(t('auth.common.emailLanguageNote'), 'info'));
    } catch (failure) {
      feedback.replaceChildren(createNotice(t(authErrorKey(failure)), 'warn'));
      setBusy(submit, false, t('auth.forgot.submit'), t('auth.common.sending'));
    }
  });

  view.append(form, createLinkRow(createLink('#/login', t('auth.common.backToLogin'))));
  return view;
}
