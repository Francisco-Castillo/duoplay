// Lógica pura de la eliminación de cuenta: confirmación y errores a claves i18n.

import { SupabaseUnavailableError } from '../core/supabase-client.js';

// La persona confirma escribiendo su propio correo (sin distinguir mayúsculas ni espacios en los bordes).
export function isDeletionConfirmed(typed, email) {
  const expected = String(email ?? '').trim().toLowerCase();
  return expected !== '' && String(typed ?? '').trim().toLowerCase() === expected;
}

export function deletionErrorKey(error) {
  if (error instanceof SupabaseUnavailableError) return 'auth.errors.unavailable';
  if (error?.isNetwork || error instanceof TypeError) return 'auth.errors.network';
  if (error?.reason === 'not_authenticated') return 'profile.delete.errors.notAuthenticated';
  return 'profile.delete.errors.generic';
}
