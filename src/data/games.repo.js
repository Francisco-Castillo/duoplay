// Repositorio de partidas. Lecturas: tablas con RLS (solo las propias; las respuestas de la otra persona
// llegan únicamente para las preguntas que ya respondiste). Escrituras: solo funciones del servidor (RPC).

import { getClient } from '../core/supabase-client.js';

export const GAME_COUPLE_QUESTIONS = 'couple-questions';
export const GAME_CULTURE_QUIZ = 'culture-quiz';
export const GAME_ESCAPE_ROOM = 'escape-room';

export class GameError extends Error {
  constructor(message, source) {
    super(message);
    this.name = 'GameError';
    // Los errores de negocio llegan como excepciones con un código estable en el mensaje.
    this.reason = ['P0001', '22023', '28000'].includes(source?.code) ? source.message : null;
    this.isNetwork = source?.name === 'AuthRetryableFetchError' || /fetch/i.test(source?.message ?? '');
  }
}

const SESSION_COLUMNS = `id, game_type, status, mode, created_at, ended_at, time_limit_seconds, started_at, current_round, round_deadline,
  session_questions(position, question_id, question_bank(text_es, text_pl, kind, question_options(position, text_es, text_pl))),
  question_answers(position, user_id, answer, answered_at),
  game_participants(user_id, xp_awarded, ready_for)`;

function unwrap({ data, error }, action) {
  if (error) throw new GameError(`Error en ${action}: ${error.message}`, error);
  return data;
}

// La partida más reciente de la pareja para ese juego (en curso o terminada), o null.
export async function fetchLatestSession(coupleId, gameType = GAME_COUPLE_QUESTIONS, client = getClient()) {
  const rows = unwrap(
    await client.from('game_sessions').select(SESSION_COLUMNS)
      .eq('couple_id', coupleId).eq('game_type', gameType)
      .order('created_at', { ascending: false }).limit(1),
    'la lectura de partidas',
  );
  return rows?.[0] ?? null;
}

// mode: 'async' (a su ritmo) o 'simultaneous' (juntos ahora, con sala de espera). timeLimitSeconds solo aplica
// al simultáneo; null = sin límite.
export async function startGame({ gameType = GAME_COUPLE_QUESTIONS, mode = 'async', timeLimitSeconds = null } = {}, client = getClient()) {
  const args = { p_game_type: gameType, p_mode: mode };
  if (timeLimitSeconds !== null) args.p_time_limit_seconds = timeLimitSeconds;
  return unwrap(await client.rpc('start_game_session', args), 'start_game_session');
}

// "Estoy lista" en la sala de espera o "continuar" tras una ronda cerrada (partida simultánea).
export async function markReady(sessionId, client = getClient()) {
  return unwrap(await client.rpc('mark_ready', { p_session_id: sessionId }), 'mark_ready');
}

// Hora del servidor (ISO), para que la cuenta regresiva no dependa del reloj del dispositivo.
export async function fetchServerTime(client = getClient()) {
  return unwrap(await client.rpc('get_server_time'), 'get_server_time');
}

export async function submitAnswer({ sessionId, position, answer }, client = getClient()) {
  return unwrap(await client.rpc('submit_answer', { p_session_id: sessionId, p_position: position, p_answer: answer }), 'submit_answer');
}

// Respuestas correctas de "Cultura" solo de las preguntas ya resueltas para esta persona (lo decide el servidor).
export async function fetchCultureResults(sessionId, client = getClient()) {
  return unwrap(await client.rpc('get_culture_results', { p_session_id: sessionId }), 'get_culture_results');
}

export async function abandonSession(sessionId, client = getClient()) {
  return unwrap(await client.rpc('abandon_game_session', { p_session_id: sessionId }), 'abandon_game_session');
}

// Escape room. El estado completo (acertijos, pistas propias, intentos y notas) sale de get_escape_state: el servidor
// entrega solo lo que esta persona puede ver.
export async function fetchEscapeState(sessionId, client = getClient()) {
  return unwrap(await client.rpc('get_escape_state', { p_session_id: sessionId }), 'get_escape_state');
}

export async function submitEscapeAttempt({ sessionId, position, answer }, client = getClient()) {
  return unwrap(await client.rpc('submit_escape_attempt', { p_session_id: sessionId, p_position: position, p_answer: answer }), 'submit_escape_attempt');
}

export async function requestEscapeHint({ sessionId, position }, client = getClient()) {
  return unwrap(await client.rpc('request_escape_hint', { p_session_id: sessionId, p_position: position }), 'request_escape_hint');
}

export async function revealEscapeSolution({ sessionId, position }, client = getClient()) {
  return unwrap(await client.rpc('reveal_escape_solution', { p_session_id: sessionId, p_position: position }), 'reveal_escape_solution');
}

export async function sendEscapeNote({ sessionId, body }, client = getClient()) {
  return unwrap(await client.rpc('send_escape_note', { p_session_id: sessionId, p_body: body }), 'send_escape_note');
}
