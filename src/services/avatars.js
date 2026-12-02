// Colección predefinida de avatares (assets/avatars). La base solo valida el formato de la clave.

export const AVATAR_KEYS = Array.from({ length: 8 }, (_, index) => `avatar-${String(index + 1).padStart(2, '0')}`);

export function isAvatarKey(value) {
  return AVATAR_KEYS.includes(value);
}

export function avatarUrl(key) {
  return new URL(`../../assets/avatars/${key}.svg`, import.meta.url).href;
}
