// Botón "Reenviar correo de confirmación" con su propio aviso de resultado.

import { resendConfirmation } from '../../data/auth.repo.js';
import { authErrorKey } from '../../services/auth-errors.js';
import { createNotice } from '../../ui/notice.js';
import { setBusy } from '../../ui/form-helpers.js';

export function createResendControl({ t, email }) {
  const container = document.createElement('div');
  container.className = 'resend';

  const feedback = document.createElement('div');
  const button = document.createElement('button');
  button.type = 'button';
  button.className = 'button button--ghost button--block';
  button.textContent = t('auth.checkEmail.resend');

  button.addEventListener('click', async () => {
    setBusy(button, true, t('auth.checkEmail.resend'), t('auth.common.sending'));
    try {
      await resendConfirmation({ email });
      feedback.replaceChildren(createNotice(t('auth.checkEmail.resent'), 'ok'));
    } catch (error) {
      feedback.replaceChildren(createNotice(t(authErrorKey(error)), 'warn'));
    } finally {
      setBusy(button, false, t('auth.checkEmail.resend'), t('auth.common.sending'));
    }
  });

  container.append(feedback, button);
  return container;
}
