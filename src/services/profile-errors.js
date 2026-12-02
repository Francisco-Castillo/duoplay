// Traduce errores al guardar el perfil a claves i18n.

import { SupabaseUnavailableError } from '../core/supabase-client.js';

export function profileErrorKey(error) {
  if (error instanceof SupabaseUnavailableError) return 'auth.errors.unavailable';
  if (error?.code === '22023') return 'profile.errors.timezoneInvalid';
  if (error?.code === '23514' || error?.code === '23503') return 'profile.errors.invalidData';
  if (error?.isNetwork || error instanceof TypeError) return 'auth.errors.network';
  return 'profile.errors.saveFailed';
}
