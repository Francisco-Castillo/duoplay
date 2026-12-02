// Traduce errores de autenticación a claves i18n. Nunca se muestra el mensaje crudo del servidor.

import { SupabaseUnavailableError } from '../core/supabase-client.js';

const BY_CODE = {
  invalid_credentials: 'auth.errors.invalidCredentials',
  email_not_confirmed: 'auth.errors.emailNotConfirmed',
  weak_password: 'auth.errors.weakPassword',
  same_password: 'auth.errors.samePassword',
  over_email_send_rate_limit: 'auth.errors.rateLimited',
  over_request_rate_limit: 'auth.errors.rateLimited',
  email_address_invalid: 'validation.email.invalid',
  validation_failed: 'validation.email.invalid',
  signup_disabled: 'auth.errors.signupDisabled',
  otp_expired: 'auth.errors.linkExpired',
  flow_state_expired: 'auth.errors.linkExpired',
  flow_state_not_found: 'auth.errors.linkExpired',
  bad_code_verifier: 'auth.errors.linkExpired',
  access_denied: 'auth.errors.linkExpired',
};

export function authErrorKey(error) {
  if (error instanceof SupabaseUnavailableError) return 'auth.errors.unavailable';
  if (error?.code && BY_CODE[error.code]) return BY_CODE[error.code];
  if (error?.status === 429) return 'auth.errors.rateLimited';
  if (error?.isNetwork || error instanceof TypeError) return 'auth.errors.network';
  return 'auth.errors.unknown';
}
