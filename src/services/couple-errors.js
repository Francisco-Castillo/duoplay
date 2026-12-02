// Traduce los errores y motivos de las funciones de parejas a claves i18n. Los mensajes del servidor
// son códigos estables (ver supabase/migrations/0004_couple_functions.sql), nunca texto para mostrar.

import { SupabaseUnavailableError } from '../core/supabase-client.js';

const ERROR_KEYS = {
  profile_incomplete: 'couple.errors.profileIncomplete',
  already_in_couple: 'couple.errors.alreadyInCouple',
  invalid_kind: 'couple.errors.invalidData',
  invalid_timezone: 'profile.errors.timezoneInvalid',
  no_pending_couple: 'couple.errors.noPendingCouple',
  no_active_couple: 'couple.errors.noActiveCouple',
  no_couple: 'couple.errors.noCouple',
};

const JOIN_REASON_KEYS = {
  invalid_code: 'couple.join.invalidCode',
  rate_limited: 'couple.join.rateLimited',
  already_in_couple: 'couple.join.alreadyInCouple',
  profile_incomplete: 'couple.join.profileIncomplete',
};

export function coupleErrorKey(error) {
  if (error instanceof SupabaseUnavailableError) return 'auth.errors.unavailable';
  if (error?.isNetwork || error instanceof TypeError) return 'auth.errors.network';
  return ERROR_KEYS[error?.reason] ?? 'couple.errors.generic';
}

export function joinReasonKey(reason) {
  return JOIN_REASON_KEYS[reason] ?? 'couple.errors.generic';
}
