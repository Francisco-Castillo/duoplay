// Repositorio de perfiles: solo el propio (RLS lo garantiza; el filtro por id es explícito).

import { getClient } from '../core/supabase-client.js';

// Debe coincidir con el GRANT UPDATE (columnas) de supabase/migrations/0002_grants_and_rls.sql
// (lo verifica una prueba). Las demás columnas no se envían nunca.
export const EDITABLE_COLUMNS = [
  'display_name',
  'avatar_key',
  'country_code',
  'ui_language',
  'native_language',
  'learning_language',
  'timezone',
];

export class ProfileError extends Error {
  constructor(message, source) {
    super(message);
    this.name = 'ProfileError';
    this.code = source?.code ?? null;
    this.isNetwork = source?.name === 'AuthRetryableFetchError' || /fetch/i.test(source?.message ?? '');
  }
}

export function pickEditable(changes) {
  return Object.fromEntries(Object.entries(changes).filter(([column]) => EDITABLE_COLUMNS.includes(column)));
}

export async function fetchMyProfile(userId, client = getClient()) {
  const { data, error } = await client.from('profiles').select('*').eq('id', userId).maybeSingle();
  if (error) throw new ProfileError(`Error al leer el perfil: ${error.message}`, error);
  return data;
}

export async function updateMyProfile(userId, changes, client = getClient()) {
  const payload = pickEditable(changes);
  if (Object.keys(payload).length === 0) throw new Error('No hay cambios permitidos para guardar');
  const { data, error } = await client.from('profiles').update(payload).eq('id', userId).select().single();
  if (error) throw new ProfileError(`Error al actualizar el perfil: ${error.message}`, error);
  return data;
}
