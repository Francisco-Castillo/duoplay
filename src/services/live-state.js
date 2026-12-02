// Estado de una partida SIMULTÁNEA de "Preguntas de pareja". Funciones puras: el reloj entra como parámetro.
// Refleja las reglas del servidor (ver supabase/migrations/0007_simultaneous_mode.sql); el servidor decide siempre.

import { describeSession } from './game-state.js';

// Tolerancia por latencia: una ronda cierra a round_deadline + 3 s (igual que en el servidor).
export const ROUND_GRACE_MS = 3000;

export const LIVE_PHASE = {
  INVITED: 'invited',                 // sala de espera: la otra persona me invitó; falta que toque "listo"
  WAITING_JOIN: 'waiting-join',       // sala de espera: ya estoy lista; falta la otra persona
  ANSWERING: 'answering',             // ronda abierta: me falta responder
  WAITING_ANSWER: 'waiting-answer',   // ronda abierta: ya respondí; falta la otra persona (o el tiempo)
  CLOSED: 'closed',                   // ronda cerrada: leer y tocar "continuar"
  CLOSED_WAITING: 'closed-waiting',   // ronda cerrada: ya continué; falta la otra persona
};

// Una partida simultánea que sigue abierta (sala de espera o en curso).
export function isLiveSession(session) {
  return session?.mode === 'simultaneous' && ['lobby', 'in_progress'].includes(session.status);
}

export function describeLive(session, { userId, locale, nowMs, results = null }) {
  const base = describeSession(session, { userId, locale, results });
  const participants = session.game_participants ?? [];
  const myReady = participants.find((participant) => participant.user_id === userId)?.ready_for ?? 0;
  const partnerReady = participants.find((participant) => participant.user_id !== userId)?.ready_for ?? 0;
  const common = { ...base, myReady, partnerReady, timeLimitSeconds: session.time_limit_seconds ?? null };

  if (session.status === 'lobby') {
    return { ...common, live: myReady >= 1 ? LIVE_PHASE.WAITING_JOIN : LIVE_PHASE.INVITED, round: null, remainingMs: null, closed: false };
  }

  const round = session.current_round;
  const question = base.questions.find((candidate) => candidate.position === round) ?? null;
  const deadline = session.round_deadline ? Date.parse(session.round_deadline) : null;
  const expired = deadline !== null && nowMs >= deadline + ROUND_GRACE_MS;
  const bothAnswered = question !== null && question.mine !== null && question.partner !== null;
  const closed = bothAnswered || expired;

  let live;
  if (!closed) live = question?.mine === null ? LIVE_PHASE.ANSWERING : LIVE_PHASE.WAITING_ANSWER;
  else live = myReady >= round + 1 ? LIVE_PHASE.CLOSED_WAITING : LIVE_PHASE.CLOSED;

  return {
    ...common,
    live,
    round,
    question,
    closed,
    isLast: round === base.total,
    history: base.questions.filter((candidate) => candidate.position < round),
    remainingMs: deadline === null ? null : Math.max(0, deadline - nowMs),
    timeUp: deadline !== null && nowMs >= deadline,
    deadlineMs: deadline,
    partnerContinued: partnerReady >= round + 1,
  };
}

// Instante (hora del servidor) en que hay que volver a leer: cuando cierra la ronda por tiempo. null si no hay plazo.
export function roundClosesAtMs(session) {
  return session?.round_deadline ? Date.parse(session.round_deadline) + ROUND_GRACE_MS : null;
}

export function formatCountdown(ms) {
  const totalSeconds = Math.ceil(ms / 1000);
  const minutes = Math.floor(totalSeconds / 60);
  return `${minutes}:${String(totalSeconds % 60).padStart(2, '0')}`;
}

// Diferencia entre el reloj del servidor y el del dispositivo (ms): hora del servidor ≈ Date.now() + offset.
export function computeServerOffsetMs(serverTimeIso, deviceNowMs = Date.now()) {
  const server = Date.parse(serverTimeIso);
  return Number.isFinite(server) ? server - deviceNowMs : 0;
}

export const TIME_LIMIT_OPTIONS = [null, 30, 60, 120, 300];
export const DEFAULT_TIME_LIMIT_SECONDS = 120;
