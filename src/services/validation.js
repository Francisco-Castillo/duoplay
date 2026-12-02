// Validación de formularios en el cliente (experiencia de uso). La autoridad es el servidor:
// estas reglas reflejan las de la base de datos y de Supabase Auth. Devuelven claves i18n o null.

export const PASSWORD_MIN_LENGTH = 8;
export const PASSWORD_MAX_LENGTH = 72;
export const DISPLAY_NAME_MAX_LENGTH = 40;

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export function validateEmail(value) {
  const email = value.trim();
  return email.length > 0 && email.length <= 254 && EMAIL_PATTERN.test(email) ? null : 'validation.email.invalid';
}

export function validatePassword(value) {
  if (value.length < PASSWORD_MIN_LENGTH) return 'validation.password.tooShort';
  if (value.length > PASSWORD_MAX_LENGTH) return 'validation.password.tooLong';
  return null;
}

export function validateDisplayName(value) {
  const name = value.trim();
  if (name.length === 0) return 'validation.displayName.required';
  if (name.length > DISPLAY_NAME_MAX_LENGTH) return 'validation.displayName.tooLong';
  return null;
}

// Devuelve { campo: claveDeError } solo para los campos inválidos.
export function collectErrors(checks) {
  return Object.fromEntries(Object.entries(checks).filter(([, error]) => error !== null));
}
