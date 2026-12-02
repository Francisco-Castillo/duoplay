// Repositorio de partidas. Lecturas: tablas con RLS (solo las propias; las respuestas de la otra persona
// llegan únicamente para las preguntas que ya respondiste). Escrituras: solo funciones del servidor (RPC).

import { getClient } from '../core/supabase-client.js';

export const GAME_COUPLE_QUESTIONS = 'couple-questions';

export class GameError extends Error {
  constructor(message, source) {
    super(message);
    this.name = 'GameError';
    // Los errores de negocio llegan como excepciones con un código estable en el mensaje.
    this.reason = ['P0001', '22023', '28000'].includes(source?.code) ? source.message : null;
    this.isNetwork = source?.name === 'AuthRetryableFetchError' || /fetch/i.test(source?.message ?? '');
  }
}

const SESSION_COLUMNS = `id, status, mode, created_at, ended_at, time_limit_seconds, started_at, current_round, round_deadline,
  session_questions(position, question_id, question_bank(text_es, text_pl)),
  question_answers(position, user_id, answer, answered_at),
  game_participants(user_id, xp_awarded, ready_for)`;

function unwrap({ data, error }, action) {
  if (error) throw new GameError(`Error en ${action}: ${error.message}`, error);
  return data;
}

// La partida más reciente de la pareja para este juego (en curso o terminada), o null.
export async function fetchLatestSession(coupleId, client = getClient()) {
  const rows = unwrap(
    await client.from('game_sessions').select(SESSION_COLUMNS)
      .eq('couple_id', coupleId).eq('game_type', GAME_COUPLE_QUESTIONS)
      .order('created_at', { ascending: false }).limit(1),
    'la lectura de partidas',
  );
  return rows?.[0] ?? null;
}

// mode: 'async' (a su ritmo) o 'simultaneous' (juntos ahora, con sala de espera). timeLimitSeconds solo aplica
// al simultáneo; null = sin límite.
export async function startQuestionsGame({ mode = 'async', timeLimitSeconds = null } = {}, client = getClient()) {
  const args = { p_game_type: GAME_COUPLE_QUESTIONS, p_mode: mode };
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

export async function abandonSession(sessionId, client = getClient()) {
  return unwrap(await client.rpc('abandon_game_session', { p_session_id: sessionId }), 'abandon_game_session');
}
