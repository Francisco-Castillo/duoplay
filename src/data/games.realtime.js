// Avisos en vivo de las partidas de la pareja (Supabase Realtime, postgres_changes). Realtime aplica la RLS a
// cada suscriptor: cada persona solo recibe avisos de lo que puede leer.
//
// El aviso NO se usa como dato: solo significa "algo cambió, vuelve a leer". Así la visibilidad de las
// respuestas sigue decidiéndola el servidor al leer. Como respaldo, también hay una lectura periódica por si
// se corta la conexión en tiempo real.

import { getClient } from '../core/supabase-client.js';

const WATCHED_TABLES = ['game_sessions', 'game_participants', 'question_answers', 'escape_progress', 'escape_hints', 'escape_attempts', 'escape_notes'];
const DEBOUNCE_MS = 150;
const FALLBACK_POLL_MS = 10000;

export function subscribeToCoupleGames(coupleId, onChange, { client = getClient(), pollMs = FALLBACK_POLL_MS, debounceMs = DEBOUNCE_MS } = {}) {
  let stopped = false;
  let pending = null;

  const notify = () => {
    if (stopped || pending) return;
    pending = setTimeout(() => {
      pending = null;
      if (!stopped) onChange();
    }, debounceMs);
  };

  const channel = client.channel(`couple-games:${coupleId}`);
  for (const table of WATCHED_TABLES) {
    channel.on('postgres_changes', { event: '*', schema: 'public', table, filter: `couple_id=eq.${coupleId}` }, notify);
  }
  channel.subscribe();
  const poll = pollMs > 0 ? setInterval(notify, pollMs) : null;

  return function unsubscribe() {
    stopped = true;
    clearTimeout(pending);
    clearInterval(poll);
    client.removeChannel(channel);
  };
}
