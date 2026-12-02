// Estado de una pareja, derivado de sus datos (no se guarda): pendiente, activa o archivada.

export const COUPLE_STATUS = { NONE: 'none', PENDING: 'pending', ACTIVE: 'active', ARCHIVED: 'archived' };

export function coupleStatus(couple) {
  if (couple.ended_at) return COUPLE_STATUS.ARCHIVED;
  return couple.activated_at ? COUPLE_STATUS.ACTIVE : COUPLE_STATUS.PENDING;
}

// La pareja vigente de una persona es aquella donde su fila de integrante no tiene left_at.
// `couples` trae cada pareja con sus integrantes en `couple_members` (RLS ya limita a las propias).
export function selectCurrentCouple(couples, userId) {
  for (const couple of couples) {
    const members = couple.couple_members ?? [];
    const mine = members.find((member) => member.user_id === userId && !member.left_at);
    if (!mine) continue;
    const partner = members.find((member) => member.user_id !== userId && !member.left_at);
    return { status: coupleStatus(couple), couple, partnerId: partner?.user_id ?? null };
  }
  return { status: COUPLE_STATUS.NONE, couple: null, partnerId: null };
}

export function isInviteExpired(couple, now = Date.now()) {
  return Boolean(couple.invite_expires_at) && new Date(couple.invite_expires_at).getTime() <= now;
}

// Firma estable para detectar cambios entre dos lecturas (consulta periódica) sin re-dibujar de más.
export function coupleSignature({ status, couple, partnerId }) {
  if (!couple) return status;
  return [status, couple.id, couple.invite_code, couple.timezone, couple.ended_at, partnerId].join('|');
}
