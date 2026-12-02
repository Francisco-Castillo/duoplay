// Repositorio de catálogos (languages, countries). Solo lectura; lectura pública permitida por RLS.

import { getClient } from '../core/supabase-client.js';

async function readAll(query) {
  const { data, error } = await query;
  if (error) throw new Error(`Error al leer catálogo: ${error.message}`);
  return data;
}

export function fetchLanguages(client = getClient()) {
  return readAll(client.from('languages').select('code, is_ui_supported').order('code'));
}

export function fetchCountries(client = getClient()) {
  return readAll(client.from('countries').select('code, default_locale, default_timezone').order('code'));
}

// Prueba de lectura contra el servidor: no lanza; informa el resultado.
export async function verifyConnection(client) {
  try {
    const languages = await fetchLanguages(client);
    return { ok: languages.length > 0 };
  } catch (error) {
    console.error(error);
    return { ok: false };
  }
}
