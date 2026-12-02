import { avatarUrl, isAvatarKey } from '../services/avatars.js';

// Avatar de la colección o, si no hay, la inicial del nombre. Decorativo: el nombre se muestra al lado.
export function createAvatar({ avatarKey, name = '', size = 'md' }) {
  const node = document.createElement('span');
  node.className = `avatar avatar--${size}`;
  node.setAttribute('aria-hidden', 'true');
  updateAvatar(node, { avatarKey, name });
  return node;
}

export function updateAvatar(node, { avatarKey, name = '' }) {
  if (isAvatarKey(avatarKey)) {
    const image = document.createElement('img');
    image.src = avatarUrl(avatarKey);
    image.alt = '';
    node.replaceChildren(image);
  } else {
    node.replaceChildren(document.createTextNode([...name.trim()][0]?.toLocaleUpperCase() ?? '·'));
  }
}
