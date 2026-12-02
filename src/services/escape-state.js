// Estado de una sala de "Escape room" a partir de lo que devuelve get_escape_state. Funciones puras.
// El servidor decide qué pistas ve cada persona: aquí no se filtra ni se oculta nada.

import { gameErrorKey, pickContentLanguage } from './game-state.js';

export const ESCAPE_PHASE = { NONE: 'none', PLAYING: 'playing', COMPLETED: 'completed', ABANDONED: 'abandoned' };

export const MAX_ESCAPE_ANSWER_LENGTH = 60;
export const MAX_ESCAPE_NOTE_LENGTH = 200;
const MAX_VISIBLE_ATTEMPTS = 10;

const ERROR_KEYS = {
  wrong_puzzle: 'escape.errors.wrongPuzzle',
  invalid_answer: 'escape.errors.invalidAnswer',
  invalid_note: 'escape.errors.invalidNote',
  too_many_notes: 'escape.errors.tooManyNotes',
  no_rooms_available: 'escape.errors.noRooms',
  session_not_found: 'escape.errors.notFound',
};

// Errores que significan "la sala cambió mientras tanto": hay que volver a leer en vez de reintentar.
export const ESCAPE_STALE_REASONS = ['wrong_puzzle', 'session_not_open', 'session_not_found', 'no_active_couple'];

export function escapeErrorKey(error) {
  return ERROR_KEYS[error?.reason] ?? gameErrorKey(error);
}

// Reflejan las reglas del servidor. Devuelven null si es válido, o la clave i18n del error.
export function validateEscapeAnswer(text) {
  const value = (text ?? '').trim();
  if (value.length === 0 || !/[\p{L}\p{N}]/u.test(value)) return 'escape.answer.required';
  return value.length > MAX_ESCAPE_ANSWER_LENGTH ? 'escape.answer.tooLong' : null;
}

export function validateEscapeNote(text) {
  const length = (text ?? '').trim().length;
  if (length === 0) return 'escape.notes.required';
  return length > MAX_ESCAPE_NOTE_LENGTH ? 'escape.notes.tooLong' : null;
}

// Fase según la última partida de escape room (fila de game_sessions), sin pedir el detalle. Sirve al dashboard.
export function describeEscapeSession(session) {
  if (!session) return ESCAPE_PHASE.NONE;
  if (session.status === 'completed') return ESCAPE_PHASE.COMPLETED;
  if (session.status === 'abandoned') return ESCAPE_PHASE.ABANDONED;
  return ESCAPE_PHASE.PLAYING;
}

function describePuzzle(raw, { lang, userId }) {
  const done = raw.state === 'solved' || raw.state === 'revealed';
  return {
    position: raw.position,
    done,
    revealed: raw.state === 'revealed',
    solvedByMe: done ? raw.solved_by === userId : null,
    title: raw[`title_${lang}`] ?? '',
    myClue: raw[`my_clue_${lang}`] ?? '',
    otherClue: raw[`other_clue_${lang}`] ?? null,
    hintUsed: Boolean(raw.hint_used),
    hint: raw[`hint_${lang}`] ?? null,
    solution: raw[`solution_${lang}`] ?? null,
    explanation: raw[`explanation_${lang}`] ?? null,
  };
}

export function describeEscape(state, { userId, locale }) {
  if (!state) return { phase: ESCAPE_PHASE.NONE, puzzles: [], done: [], current: null, attempts: [], notes: [], total: 0, solved: 0 };
  const lang = pickContentLanguage(locale);
  const puzzles = (state.puzzles ?? []).map((raw) => describePuzzle(raw, { lang, userId }));
  const status = state.session?.status;
  const phase = status === 'completed' ? ESCAPE_PHASE.COMPLETED : status === 'abandoned' ? ESCAPE_PHASE.ABANDONED : ESCAPE_PHASE.PLAYING;
  const current = phase === ESCAPE_PHASE.PLAYING ? puzzles.find((puzzle) => !puzzle.done) ?? null : null;
  const attempts = current
    ? (state.attempts ?? []).filter((attempt) => attempt.position === current.position).slice(-MAX_VISIBLE_ATTEMPTS)
        .map((attempt) => ({ id: attempt.id, text: attempt.attempt, mine: attempt.user_id === userId, correct: attempt.is_correct }))
    : [];
  const notes = (state.notes ?? []).map((note) => ({ id: note.id, text: note.body, mine: note.user_id === userId }));
  return {
    phase,
    sessionId: state.session?.id ?? null,
    roomTitle: state.room?.[`title_${lang}`] ?? '',
    roomIntro: state.room?.[`intro_${lang}`] ?? '',
    total: state.total ?? 0,
    solved: state.solved ?? 0,
    puzzles,
    done: puzzles.filter((puzzle) => puzzle.done),
    current,
    attempts,
    notes,
  };
}
