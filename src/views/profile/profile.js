import { signOut } from '../../data/auth.repo.js';
import { fetchMyProfile } from '../../data/profiles.repo.js';
import { createNotice } from '../../ui/notice.js';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

// Incremento 3: vista mínima (nombre, correo y cierre de sesión). La edición llega en el incremento 4.
export function render({ t, session, navigate, consumeNotice }) {
  const view = element('div', 'profile');
  const title = element('h1', 'page-title', t('profile.title'));
  title.tabIndex = -1;
  view.append(title);

  const pending = consumeNotice();
  if (pending) view.append(createNotice(t(pending.key), pending.tone));

  const card = element('section', 'profile-card');
  const avatar = element('span', 'avatar', '·');
  avatar.setAttribute('aria-hidden', 'true');
  const name = element('p', 'profile-card__name', '…');
  const email = element('p', 'profile-card__email', session.email ?? '');
  const identity = element('div', 'profile-card__identity');
  identity.append(name, email);
  card.append(avatar, identity);

  fetchMyProfile(session.userId)
    .then((profile) => {
      if (!profile) throw new Error('Perfil inexistente');
      name.textContent = profile.display_name;
      avatar.textContent = [...profile.display_name][0].toUpperCase();
    })
    .catch((error) => {
      console.error(error);
      name.textContent = '';
      view.insertBefore(createNotice(t('profile.loadFailed'), 'warn'), card);
    });

  const logout = element('button', 'button button--ghost button--block', t('auth.logout'));
  logout.type = 'button';
  logout.addEventListener('click', async () => {
    logout.disabled = true;
    try {
      await signOut();
      navigate('/');
    } catch (error) {
      console.error(error);
      logout.disabled = false;
    }
  });

  view.append(card, logout);
  return view;
}
