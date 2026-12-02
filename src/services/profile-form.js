// Lógica del formulario de perfil, pura y testeable. Las reglas de la base de datos siguen siendo la autoridad.

import { validateDisplayName } from './validation.js';

const NULLABLE_COLUMNS = ['avatar_key', 'country_code', 'native_language', 'learning_language'];

// Un perfil está completo cuando tiene nombre, país e idioma nativo.
export function isProfileComplete(profile) {
  return Boolean(profile?.display_name && profile.country_code && profile.native_language);
}

export function validateProfileValues(values) {
  const errors = {};
  const nameError = validateDisplayName(values.display_name);
  if (nameError) errors.display_name = nameError;
  if (!values.country_code) errors.country_code = 'validation.select.required';
  if (!values.native_language) errors.native_language = 'validation.select.required';
  if (!values.timezone) errors.timezone = 'validation.select.required';
  return errors;
}

// Devuelve solo las columnas que cambiaron; las vacías de columnas opcionales se guardan como null.
export function buildProfileChanges(original, values) {
  const normalized = { ...values, display_name: values.display_name.trim() };
  for (const column of NULLABLE_COLUMNS) normalized[column] = normalized[column] || null;
  return Object.fromEntries(Object.entries(normalized).filter(([column, value]) => original[column] !== value));
}

// La base crea los perfiles con 'UTC' por defecto: mientras no se haya elegido otra, se sugiere la del dispositivo.
export function suggestTimezone(profileTimezone, browserTimezone) {
  if (profileTimezone && profileTimezone !== 'UTC') return profileTimezone;
  return browserTimezone || 'UTC';
}

export function timezoneOptions(supported, ...extras) {
  return [...new Set(['UTC', ...supported, ...extras.filter(Boolean)])].sort();
}
