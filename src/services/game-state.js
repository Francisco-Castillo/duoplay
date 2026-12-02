// Estado de una partida de "Preguntas de pareja" a partir de lo que devuelve el servidor. Funciones puras.
// El servidor decide qué respuestas ajenas se ven (solo las de preguntas que ya respondiste): aquí no se filtra nada.

import { coupleErrorKey } from './couple-errors.js';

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
  no_questions_available: 'games.errors.noQuestions',
  round_not_closed: 'games.errors.roundNotClosed',
  round_closed: 'games.errors.roundClosed',
  wrong_round: 'games.errors.wrongRound',
  invalid_time_limit: 'games.errors.invalidTimeLimit',
};

export function pickContentLanguage(locale) {
  return locale === 'pl' ? 'pl' : 'es';
}

// Devuelve null si la respuesta es válida, o la clave i18n del error. Refleja la regla del servidor (1 a 500 sin espacios en los extremos).
export function validateAnswer(text) {
  const length = (text ?? '').trim().length;
  if (length === 0) return 'games.answer.required';
  return length > MAX_ANSWER_LENGTH ? 'games.answer.tooLong' : null;
}

export function describeSession(session, { userId, locale }) {
  if (!session) return { phase: GAME_PHASE.NONE, questions: [], total: 0, answeredByMe: 0, nextPosition: null, xp: 0 };
  const lang = pickContentLanguage(locale);
  const answers = session.question_answers ?? [];
  const questions = [...(session.session_questions ?? [])]
    .sort((a, b) => a.position - b.position)
    .map((question) => ({
      position: question.position,
      text: question.question_bank?.[`text_${lang}`] ?? '',
      mine: answers.find((answer) => answer.position === question.position && answer.user_id === userId)?.answer ?? null,
      partner: answers.find((answer) => answer.position === question.position && answer.user_id !== userId)?.answer ?? null,
    }));
  const answeredByMe = questions.filter((question) => question.mine !== null).length;
  const next = questions.find((question) => question.mine === null);

  let phase;
  if (session.status === 'completed') phase = GAME_PHASE.COMPLETED;
  else if (session.status === 'abandoned') phase = GAME_PHASE.ABANDONED;
  else if (session.mode === 'simultaneous') phase = GAME_PHASE.LIVE;
  else phase = next ? GAME_PHASE.ANSWERING : GAME_PHASE.WAITING;

  const xp = (session.game_participants ?? []).find((participant) => participant.user_id === userId)?.xp_awarded ?? 0;
  return { phase, questions, total: questions.length, answeredByMe, nextPosition: next?.position ?? null, pending: questions.length - answeredByMe, xp, sessionId: session.id };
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
