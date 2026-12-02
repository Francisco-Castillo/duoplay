import { signUp } from '../../data/auth.repo.js';
import { authErrorKey } from '../../services/auth-errors.js';
import {
  collectErrors, validateDisplayName, validateEmail, validatePassword,
  DISPLAY_NAME_MAX_LENGTH, PASSWORD_MAX_LENGTH, PASSWORD_MIN_LENGTH,
} from '../../services/validation.js';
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

// Mensaje igual exista o no la cuenta: evita revelar qué correos están registrados.
function createCheckEmailPanel({ t, email }) {
  const panel = element('section', 'auth__panel');
  panel.append(
    element('h2', 'auth__subtitle', t('auth.checkEmail.title')),
    createNotice(t('auth.checkEmail.text', { email }), 'ok'),
    createNotice(t('auth.common.emailLanguageNote'), 'info'),
    createResendControl({ t, email }),
    createLinkRow(createLink('#/login', t('auth.common.backToLogin'))),
  );
  return panel;
}

export function render({ t, locale, session }) {
  const view = element('div', 'auth');
  const title = element('h1', 'page-title', t('auth.register.title'));
  title.tabIndex = -1;
  view.append(title);
  if (!session.available) view.append(createNotice(t('auth.errors.unavailable'), 'warn'));

  const form = element('form', 'form');
  form.noValidate = true;
  const toggleLabels = { show: t('auth.common.showPassword'), hide: t('auth.common.hidePassword') };
  const displayName = createField({
    id: 'register-name', label: t('auth.register.displayName'), autocomplete: 'nickname',
    hint: t('auth.register.displayNameHint'), maxLength: DISPLAY_NAME_MAX_LENGTH,
  });
  const email = createField({ id: 'register-email', label: t('auth.common.email'), type: 'email', autocomplete: 'email' });
  const password = createField({
    id: 'register-password', label: t('auth.common.password'), type: 'password', autocomplete: 'new-password',
    hint: t('auth.register.passwordHint', { count: PASSWORD_MIN_LENGTH }), maxLength: PASSWORD_MAX_LENGTH, toggleLabels,
  });
  const feedback = element('div', 'form__feedback');
  const submit = createSubmitButton(t('auth.register.submit'));
  submit.disabled = !session.available;
  form.append(displayName.element, email.element, password.element, feedback, submit);

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    feedback.replaceChildren();
    const errors = collectErrors({
      displayName: validateDisplayName(displayName.input.value),
      email: validateEmail(email.input.value),
      password: validatePassword(password.input.value),
    });
    displayName.setError(errors.displayName ? t(errors.displayName) : null);
    email.setError(errors.email ? t(errors.email) : null);
    password.setError(errors.password ? t(errors.password, { count: PASSWORD_MIN_LENGTH }) : null);
    if (Object.keys(errors).length > 0) return;

    const address = email.input.value.trim();
    setBusy(submit, true, t('auth.register.submit'), t('auth.register.submitting'));
    try {
      await signUp({ email: address, password: password.input.value, displayName: displayName.input.value.trim(), uiLanguage: locale });
      password.input.value = '';
      form.replaceWith(createCheckEmailPanel({ t, email: address }));
      loginLink.remove();
    } catch (error) {
      feedback.replaceChildren(createNotice(t(authErrorKey(error)), 'warn'));
      setBusy(submit, false, t('auth.register.submit'), t('auth.register.submitting'));
    }
  });

  const loginLink = createLinkRow(createLink('#/login', t('auth.register.toLogin')));
  view.append(form, loginLink);
  return view;
}
