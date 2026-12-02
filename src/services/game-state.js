// Estado de una partida de "Preguntas de pareja" a partir de lo que devuelve el servidor. Funciones puras.
// El servidor decide qué respuestas ajenas se ven (solo las de preguntas que ya respondiste): aquí no se filtra nada.

import { coupleErrorKey } from './couple-errors.js';
import { buildQuestionResult, describeScore } from './culture-state.js';

export const GAME_PHASE = { NONE: 'none', ANSWERING: 'answering', WAITING: 'waiting', LIVE: 'live', COMPLETED: 'completed', ABANDONED: 'abandoned' };

export const MAX_ANSWER_LENGTH = 500;
// Solo para mostrarlo: la recompensa real la otorga el servidor al completar la partida.
export const GAME_REWARD_XP = 20;

const ERROR_KEYS = {
  no_active_couple: 'games.errors.noActiveCouple',
  session_in_progress: 'games.errors.sessionInProgress',
  session_not_open: 'games.errors.sessionNotOpen',
  already_answered: 'games.errors.alreadyAnswered',
  invalid_answer: 'games.errors.invalidAnswer',
  invalid_option: 'games.errors.invalidOption',
  no_questions_available: 'games.errors.noQuestions',
  round_not_closed: 'games.errors.roundNotClosed',
  round_closed: 'games.errors.roundClosed',
  wrong_round: 'games.errors.wrongRound',
  invalid_time_limit: 'games.errors.invalidTimeLimit',
};

// Errores que significan "la partida cambió mientras tanto": hay que volver a leer en vez de reintentar.
export const STALE_SESSION_REASONS = ['session_not_open', 'no_active_couple', 'already_answered', 'round_closed', 'wrong_round'];

export function pickContentLanguage(locale) {
  return locale === 'pl' ? 'pl' : 'es';
}

// Devuelve null si la respuesta es válida, o la clave i18n del error. Refleja la regla del servidor (1 a 500 sin espacios en los extremos).
export function validateAnswer(text) {
  const length = (text ?? '').trim().length;
  if (length === 0) return 'games.answer.required';
  return length > MAX_ANSWER_LENGTH ? 'games.answer.tooLong' : null;
}

// results: lo que devuelve get_culture_results (solo "Cultura"); si no hay, las preguntas no traen `result`.
// Preguntas de opción múltiple: la respuesta se guarda como el número de la opción; `mine` y `partner` traen el texto
// de la opción, y `mineChoice` / `partnerChoice` el número.
export function describeSession(session, { userId, locale, results = null }) {
  if (!session) return { phase: GAME_PHASE.NONE, questions: [], total: 0, answeredByMe: 0, nextPosition: null, xp: 0, score: null };
  const lang = pickContentLanguage(locale);
  const answers = session.question_answers ?? [];
  const resultsByPosition = new Map((results?.questions ?? []).map((raw) => [raw.position, raw]));
  const questions = [...(session.session_questions ?? [])]
    .sort((a, b) => a.position - b.position)
    .map((question) => {
      const bank = question.question_bank ?? {};
      const kind = bank.kind ?? 'open';
      const options = kind === 'choice'
        ? [...(bank.question_options ?? [])].sort((a, b) => a.position - b.position).map((option) => ({ position: option.position, text: option[`text_${lang}`] ?? '' }))
        : [];
      const rawMine = answers.find((answer) => answer.position === question.position && answer.user_id === userId)?.answer ?? null;
      const rawPartner = answers.find((answer) => answer.position === question.position && answer.user_id !== userId)?.answer ?? null;
      const label = (raw) => (raw === null || kind !== 'choice' ? raw : options.find((option) => String(option.position) === raw)?.text ?? raw);
      const choice = (raw) => (raw === null || kind !== 'choice' ? null : Number(raw));
      return {
        position: question.position,
        kind,
        text: bank[`text_${lang}`] ?? '',
        options,
        mine: label(rawMine),
        partner: label(rawPartner),
        mineChoice: choice(rawMine),
        partnerChoice: choice(rawPartner),
        result: buildQuestionResult(resultsByPosition.get(question.position), { options, lang, userId }),
      };
    });
  const answeredByMe = questions.filter((question) => question.mine !== null).length;
  const next = questions.find((question) => question.mine === null);

  let phase;
  if (session.status === 'completed') phase = GAME_PHASE.COMPLETED;
  else if (session.status === 'abandoned') phase = GAME_PHASE.ABANDONED;
  else if (session.mode === 'simultaneous') phase = GAME_PHASE.LIVE;
  else phase = next ? GAME_PHASE.ANSWERING : GAME_PHASE.WAITING;

  const xp = (session.game_participants ?? []).find((participant) => participant.user_id === userId)?.xp_awarded ?? 0;
  return { phase, questions, total: questions.length, answeredByMe, nextPosition: next?.position ?? null, pending: questions.length - answeredByMe, xp, sessionId: session.id, score: describeScore(results) };
}

// Se puede empezar una partida cuando no hay ninguna en curso.
export function canStartSession(phase) {
  return phase === GAME_PHASE.NONE || phase === GAME_PHASE.COMPLETED || phase === GAME_PHASE.ABANDONED;
}

export function gameErrorKey(error) {
  if (ERROR_KEYS[error?.reason]) return ERROR_KEYS[error.reason];
  const key = coupleErrorKey(error);
  return key === 'couple.errors.generic' ? 'games.errors.generic' : key;
}

const isOpen = (session) => ['lobby', 'in_progress'].includes(session?.status);

// La partida que se destaca entre las últimas de cada juego: primero una abierta (sala de espera o en curso) y, si no
// hay, la más reciente. null si no hay ninguna.
export function pickFeaturedSession(sessions) {
  const candidates = (sessions ?? []).filter(Boolean);
  if (candidates.length === 0) return null;
  const byRecent = (a, b) => Date.parse(b.created_at) - Date.parse(a.created_at);
  return [...candidates].sort((a, b) => Number(isOpen(b)) - Number(isOpen(a)) || byRecent(a, b))[0];
}
