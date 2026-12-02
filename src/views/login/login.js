import { signIn } from '../../data/auth.repo.js';
import { authErrorKey } from '../../services/auth-errors.js';
import { collectErrors, validateEmail } from '../../services/validation.js';
import { createField } from '../../ui/form-field.js';
import { createLink, createLinkRow, createSubmitButton, setBusy } from '../../ui/form-helpers.js';
import { createNotice } from '../../ui/notice.js';
import { createResendControl } from '../auth/resend-control.js';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

export function render({ t, session, consumeNotice }) {
  const view = element('div', 'auth');
  const title = element('h1', 'page-title', t('auth.login.title'));
  title.tabIndex = -1;
  view.append(title);

  const pending = consumeNotice();
  if (pending) view.append(createNotice(t(pending.key), pending.tone));
  if (!session.available) view.append(createNotice(t('auth.errors.unavailable'), 'warn'));

  const form = element('form', 'form');
  form.noValidate = true;
  const toggleLabels = { show: t('auth.common.showPassword'), hide: t('auth.common.hidePassword') };
  const email = createField({ id: 'login-email', label: t('auth.common.email'), type: 'email', autocomplete: 'email' });
  const password = createField({ id: 'login-password', label: t('auth.common.password'), type: 'password', autocomplete: 'current-password', toggleLabels });
  const feedback = element('div', 'form__feedback');
  const submit = createSubmitButton(t('auth.login.submit'));
  submit.disabled = !session.available;
  form.append(email.element, password.element, feedback, submit);

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    feedback.replaceChildren();
    const errors = collectErrors({
      email: validateEmail(email.input.value),
      password: password.input.value ? null : 'validation.password.required',
    });
    email.setError(errors.email ? t(errors.email) : null);
    password.setError(errors.password ? t(errors.password) : null);
    if (Object.keys(errors).length > 0) return;

    setBusy(submit, true, t('auth.login.submit'), t('auth.login.submitting'));
    try {
      await signIn({ email: email.input.value.trim(), password: password.input.value });
      // La sesión nueva dispara la redirección automática desde main.js.
    } catch (error) {
      feedback.replaceChildren(createNotice(t(authErrorKey(error)), 'warn'));
      if (error.code === 'email_not_confirmed') {
        feedback.append(createResendControl({ t, email: email.input.value.trim() }));
      }
      setBusy(submit, false, t('auth.login.submit'), t('auth.login.submitting'));
    }
  });

  view.append(
    form,
    createLinkRow(createLink('#/forgot-password', t('auth.login.toForgot')), createLink('#/register', t('auth.login.toRegister'))),
  );
  return view;
}
