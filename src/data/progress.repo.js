// Repositorio de logros y estadísticas. Los logros los calcula y desbloquea el servidor (RPC): el cliente nunca
// envía su identidad ni decide qué se desbloquea. La lectura de los logros de la pareja pasa por RLS.

import { getClient } from '../core/supabase-client.js';

export class ProgressError extends Error {
  constructor(message, source) {
    super(message);
    this.name = 'ProgressError';
    // Los errores de negocio llegan como excepciones con un código estable en el mensaje.
    this.reason = ['P0001', '22023', '28000'].includes(source?.code) ? source.message : null;
    this.isNetwork = source?.name === 'AuthRetryableFetchError' || /fetch/i.test(source?.message ?? '');
  }
}

function unwrap({ data, error }, action) {
  if (error) throw new ProgressError(`Error en ${action}: ${error.message}`, error);
  return data;
}

// Evalúa, desbloquea lo que corresponda y devuelve el estado de cada logro (ver get_achievements en 0009).
export async function fetchAchievements(client = getClient()) {
  return unwrap(await client.rpc('get_achievements'), 'get_achievements');
}

// { personal, couple }: couple es null si no hay pareja activa.
export async function fetchStats(client = getClient()) {
  return unwrap(await client.rpc('get_stats'), 'get_stats');
}

// Códigos de los logros individuales que ya desbloqueó una persona (la RLS solo permite ver los propios y los de
// la pareja vigente).
export async function fetchUnlockedCodes(userId, client = getClient()) {
  const rows = unwrap(await client.from('achievement_unlocks').select('achievement_code').eq('user_id', userId), 'la lectura de logros');
  return (rows ?? []).map((row) => row.achievement_code);
}
