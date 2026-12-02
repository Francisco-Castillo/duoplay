// Repositorio de retos diarios. Todo pasa por funciones del servidor (RPC): el cliente nunca envía su
// identidad ni decide el reto del día, la recompensa ni el XP.

import { getClient } from '../core/supabase-client.js';

export class ChallengeError extends Error {
  constructor(message, source) {
    super(message);
    this.name = 'ChallengeError';
    // Los errores de negocio llegan como excepciones con un código estable en el mensaje.
    this.reason = ['P0001', '22023', '28000'].includes(source?.code) ? source.message : null;
    this.isNetwork = source?.name === 'AuthRetryableFetchError' || /fetch/i.test(source?.message ?? '');
  }
}

function unwrap({ data, error }, action) {
  if (error) throw new ChallengeError(`Error en ${action}: ${error.message}`, error);
  return data;
}

// Devuelve el reto vigente de la pareja; si es la primera vez en el día, el servidor lo asigna.
export async function getTodayChallenge(client = getClient()) {
  return unwrap(await client.rpc('get_today_challenge'), 'get_today_challenge');
}

export async function completeTodayChallenge(client = getClient()) {
  return unwrap(await client.rpc('complete_today_challenge'), 'complete_today_challenge');
}

// { my_xp, couple_xp }: couple_xp es null si no hay pareja activa.
export async function getProgress(client = getClient()) {
  return unwrap(await client.rpc('get_progress'), 'get_progress');
}
