// Estado de una sala de "Escape room" a partir de lo que devuelve get_escape_state. Funciones puras.
// El servidor decide qué pistas ve cada persona: aquí no se filtra ni se oculta nada.

import { gameErrorKey, pickContentLanguage } from './game-state.js';

export const ESCAPE_PHASE = {
  NONE: 'none',
  INVITED: 'invited',             // sala de espera (modo simultáneo): la otra persona me invitó; falta que toque "unirme"
  WAITING_JOIN: 'waiting-join',   // sala de espera: ya estoy lista; falta la otra persona
  PLAYING: 'playing',
  COMPLETED: 'completed',
  ABANDONED: 'abandoned',
};

// Tiempo objetivo de la sala simultánea, en segundos (null = sin tiempo). Es una meta suave: vencerla no cierra nada.
export const GOAL_OPTIONS = [null, 600, 1200, 1800];
export const DEFAULT_GOAL_SECONDS = 1200;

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

function lobbyPhase(participants, userId) {
  const myReady = (participants ?? []).find((participant) => participant.user_id === userId)?.ready_for ?? 0;
  return myReady >= 1 ? ESCAPE_PHASE.WAITING_JOIN : ESCAPE_PHASE.INVITED;
}

// Fase según la última partida de escape room (fila de game_sessions con sus participantes), sin pedir el detalle.
// Sirve al dashboard.
export function describeEscapeSession(session, { userId = null } = {}) {
  if (!session) return ESCAPE_PHASE.NONE;
  if (session.status === 'completed') return ESCAPE_PHASE.COMPLETED;
  if (session.status === 'abandoned') return ESCAPE_PHASE.ABANDONED;
  if (session.status === 'lobby') return lobbyPhase(session.game_participants, userId);
  return ESCAPE_PHASE.PLAYING;
}

// Meta de tiempo (hora del servidor, en ms) → lo que falta y si ya se alcanzó. null si la sala no tiene meta.
export function describeGoal(goalMs, nowMs) {
  if (goalMs === null || goalMs === undefined) return null;
  return { remainingMs: Math.max(0, goalMs - nowMs), reached: nowMs >= goalMs };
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

export function describeEscape(state, { userId, locale, participants = null }) {
  if (!state) return { phase: ESCAPE_PHASE.NONE, puzzles: [], done: [], current: null, attempts: [], notes: [], total: 0, solved: 0, live: false, timeLimitSeconds: null, goalMs: null };
  const lang = pickContentLanguage(locale);
  const puzzles = (state.puzzles ?? []).map((raw) => describePuzzle(raw, { lang, userId }));
  const status = state.session?.status;
  const phase = status === 'completed' ? ESCAPE_PHASE.COMPLETED
    : status === 'abandoned' ? ESCAPE_PHASE.ABANDONED
      : status === 'lobby' ? lobbyPhase(participants, userId) : ESCAPE_PHASE.PLAYING;
  const goalAt = state.session?.goal_at ? Date.parse(state.session.goal_at) : null;
  const current = phase === ESCAPE_PHASE.PLAYING ? puzzles.find((puzzle) => !puzzle.done) ?? null : null;
  const attempts = current
    ? (state.attempts ?? []).filter((attempt) => attempt.position === current.position).slice(-MAX_VISIBLE_ATTEMPTS)
        .map((attempt) => ({ id: attempt.id, text: attempt.attempt, mine: attempt.user_id === userId, correct: attempt.is_correct }))
    : [];
  const notes = (state.notes ?? []).map((note) => ({ id: note.id, text: note.body, mine: note.user_id === userId }));
  return {
    phase,
    sessionId: state.session?.id ?? null,
    live: state.session?.mode === 'simultaneous',
    timeLimitSeconds: state.session?.time_limit_seconds ?? null,
    goalMs: Number.isFinite(goalAt) ? goalAt : null,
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
