import { updatePassword } from '../../data/auth.repo.js';
import { AUTHENTICATED_HOME } from '../../core/access.js';
import { authErrorKey } from '../../services/auth-errors.js';
import { collectErrors, validatePassword, PASSWORD_MAX_LENGTH, PASSWORD_MIN_LENGTH } from '../../services/validation.js';
import { createField } from '../../ui/form-field.js';
import { createLink, createLinkRow, createSubmitButton, setBusy } from '../../ui/form-helpers.js';
import { createNotice } from '../../ui/notice.js';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

// Se llega aquí desde el enlace del correo: el cliente ya canjeó el código y hay una sesión de recuperación.
export function render({ t, session, navigate, setNotice }) {
  const view = element('div', 'auth');
  const title = element('h1', 'page-title', t('auth.reset.title'));
  title.tabIndex = -1;
  view.append(title);

  if (session.status !== 'authenticated') {
    view.append(
      createNotice(t('auth.reset.invalidLink'), 'warn'),
      createLinkRow(createLink('#/forgot-password', t('auth.reset.requestNew'))),
    );
    return view;
  }

  const form = element('form', 'form');
  form.noValidate = true;
  const toggleLabels = { show: t('auth.common.showPassword'), hide: t('auth.common.hidePassword') };
  const password = createField({
    id: 'reset-password', label: t('auth.reset.newPassword'), type: 'password', autocomplete: 'new-password',
    hint: t('auth.register.passwordHint', { count: PASSWORD_MIN_LENGTH }), maxLength: PASSWORD_MAX_LENGTH, toggleLabels,
  });
  const feedback = element('div', 'form__feedback');
  const submit = createSubmitButton(t('auth.reset.submit'));
  form.append(password.element, feedback, submit);

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    feedback.replaceChildren();
    const error = validatePassword(password.input.value);
    password.setError(error ? t(error, { count: PASSWORD_MIN_LENGTH }) : null);
    if (error) return;

    setBusy(submit, true, t('auth.reset.submit'), t('auth.common.sending'));
    try {
      await updatePassword({ password: password.input.value });
      setNotice({ key: 'auth.notices.passwordUpdated', tone: 'ok' });
      navigate(AUTHENTICATED_HOME);
    } catch (failure) {
      feedback.replaceChildren(createNotice(t(authErrorKey(failure)), 'warn'));
      setBusy(submit, false, t('auth.reset.submit'), t('auth.common.sending'));
    }
  });

  view.append(form);
  return view;
}
