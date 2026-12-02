// Zona de riesgo del perfil: eliminar la cuenta. Dos pasos (abrir y escribir el propio correo) para evitar accidentes.

import { signOutLocal } from '../../data/auth.repo.js';
import { deleteMyAccount } from '../../data/account.repo.js';
import { deletionErrorKey, isDeletionConfirmed } from '../../services/account-deletion.js';
import { createField } from '../../ui/form-field.js';
import { createNotice } from '../../ui/notice.js';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

export function createDeleteAccountSection({ t, session, navigate, setNotice }) {
  const section = element('section', 'danger-zone');
  section.setAttribute('aria-labelledby', 'danger-zone-title');
  const title = element('h2', 'danger-zone__title', t('profile.delete.title'));
  title.id = 'danger-zone-title';
  const intro = element('p', 'danger-zone__text', t('profile.delete.intro'));
  const open = element('button', 'button button--danger-ghost button--block', t('profile.delete.open'));
  open.type = 'button';

  const form = element('form', 'form danger-zone__form');
  form.noValidate = true;
  form.hidden = true;
  const effects = element('ul', 'danger-zone__list');
  for (const key of ['couple', 'profile', 'irreversible']) effects.append(element('li', undefined, t(`profile.delete.effects.${key}`)));
  const confirm = createField({
    id: 'delete-confirm', label: t('profile.delete.confirmLabel', { email: session.email ?? '' }), type: 'email',
    autocomplete: 'off',
  });
  const feedback = element('div', 'form__feedback');
  const submit = element('button', 'button button--danger button--block', t('profile.delete.submit'));
  submit.type = 'submit';
  submit.disabled = true;
  const cancel = element('button', 'button button--ghost button--block', t('profile.delete.cancel'));
  cancel.type = 'button';
  form.append(effects, confirm.element, feedback, submit, cancel);

  const reset = () => {
    form.hidden = true;
    open.hidden = false;
    confirm.input.value = '';
    submit.disabled = true;
    feedback.replaceChildren();
  };
  open.addEventListener('click', () => {
    form.hidden = false;
    open.hidden = true;
    confirm.input.focus();
  });
  cancel.addEventListener('click', () => {
    reset();
    open.focus();
  });
  confirm.input.addEventListener('input', () => {
    submit.disabled = !isDeletionConfirmed(confirm.input.value, session.email);
  });

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (!isDeletionConfirmed(confirm.input.value, session.email)) return;
    submit.disabled = true;
    cancel.disabled = true;
    submit.textContent = t('profile.delete.deleting');
    feedback.replaceChildren();
    try {
      await deleteMyAccount();
    } catch (error) {
      console.error(error);
      feedback.replaceChildren(createNotice(t(deletionErrorKey(error)), 'warn'));
      submit.textContent = t('profile.delete.submit');
      submit.disabled = false;
      cancel.disabled = false;
      return;
    }
    // La cuenta ya no existe: se limpia la sesión local (sin llamar al servidor) aunque falle.
    try {
      await signOutLocal();
    } catch (error) {
      console.error(error);
    }
    setNotice({ key: 'profile.delete.done', tone: 'ok' });
    navigate('/login');
  });

  section.append(title, intro, open, form);
  return section;
}
