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

const SESSION_COLUMNS = `id, status, mode, created_at, ended_at,
  session_questions(position, question_id, question_bank(text_es, text_pl)),
  question_answers(position, user_id, answer, answered_at),
  game_participants(user_id, xp_awarded)`;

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

export async function startQuestionsGame(client = getClient()) {
  return unwrap(await client.rpc('start_game_session', { p_game_type: GAME_COUPLE_QUESTIONS, p_mode: 'async' }), 'start_game_session');
}

export async function submitAnswer({ sessionId, position, answer }, client = getClient()) {
  return unwrap(await client.rpc('submit_answer', { p_session_id: sessionId, p_position: position, p_answer: answer }), 'submit_answer');
}

export async function abandonSession(sessionId, client = getClient()) {
  return unwrap(await client.rpc('abandon_game_session', { p_session_id: sessionId }), 'abandon_game_session');
}
