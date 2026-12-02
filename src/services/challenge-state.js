import { coupleErrorKey } from './couple-errors.js';

// Presentación de un reto diario a partir de lo que devuelve el servidor. Funciones puras.
// Estados (derivados, no guardados): pendiente, completado por mí, completado por la otra persona, por ambos.

export const CHALLENGE_STATUS = { PENDING: 'pending', BY_ME: 'completed_by_me', BY_PARTNER: 'completed_by_partner', BY_BOTH: 'completed_by_both' };

export const CHALLENGE_CATEGORIES = ['connection', 'culture', 'language'];

const ERROR_KEYS = {
  no_active_couple: 'challenges.errors.noActiveCouple',
  no_active_challenge: 'challenges.errors.noActiveChallenge',
  no_challenges_available: 'challenges.errors.noneAvailable',
};

// El contenido existe en es y pl; cualquier otro idioma de interfaz usa es (la interfaz también cae a es).
export function pickContentLanguage(locale) {
  return locale === 'pl' ? 'pl' : 'es';
}

export function challengeStatus(coupleChallenge, userId) {
  const done = new Set((coupleChallenge.completions ?? []).map((completion) => completion.user_id));
  const mine = done.has(userId);
  const partner = [...done].some((id) => id !== userId);
  if (mine && partner) return CHALLENGE_STATUS.BY_BOTH;
  if (mine) return CHALLENGE_STATUS.BY_ME;
  return partner ? CHALLENGE_STATUS.BY_PARTNER : CHALLENGE_STATUS.PENDING;
}

// El bono compartido es la mitad de la recompensa (misma regla que el servidor; el servidor es quien lo otorga).
export function potentialBonus(xpReward) {
  return Math.floor(xpReward / 2);
}

export function describeChallenge(coupleChallenge, { userId, locale }) {
  const lang = pickContentLanguage(locale);
  const { challenge } = coupleChallenge;
  const status = challengeStatus(coupleChallenge, userId);
  return {
    id: coupleChallenge.id,
    category: challenge.category,
    title: challenge[`title_${lang}`],
    body: challenge[`body_${lang}`],
    xpReward: challenge.xp_reward,
    bonusXp: coupleChallenge.bonus_xp ?? potentialBonus(challenge.xp_reward),
    bonusEarned: coupleChallenge.bonus_xp !== null && coupleChallenge.bonus_xp !== undefined,
    expiresAt: coupleChallenge.expires_at,
    status,
    completedByMe: status === CHALLENGE_STATUS.BY_ME || status === CHALLENGE_STATUS.BY_BOTH,
    completedByPartner: status === CHALLENGE_STATUS.BY_PARTNER || status === CHALLENGE_STATUS.BY_BOTH,
  };
}

export function challengeErrorKey(error) {
  if (ERROR_KEYS[error?.reason]) return ERROR_KEYS[error.reason];
  const key = coupleErrorKey(error);
  return key === 'couple.errors.generic' ? 'challenges.errors.generic' : key;
}
