// Código de invitación: 8 caracteres de un alfabeto sin ambiguos (sin 0, O, 1, I, L).
// El servidor es la autoridad (join_couple lo normaliza y valida); esto evita gastar intentos con códigos mal escritos.

export const INVITE_CODE_PATTERN = /^[ABCDEFGHJKMNPQRSTUVWXYZ2-9]{8}$/;

export function normalizeInviteCode(input) {
  return String(input ?? '').toUpperCase().replace(/[\s-]/g, '');
}

export function isValidInviteCode(input) {
  return INVITE_CODE_PATTERN.test(normalizeInviteCode(input));
}

// 'ABCDEFGH' -> 'ABCD-EFGH'
export function formatInviteCode(code) {
  const normalized = normalizeInviteCode(code);
  return normalized.length === 8 ? `${normalized.slice(0, 4)}-${normalized.slice(4)}` : normalized;
}
