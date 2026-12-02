// Repositorio de parejas. Lecturas: tablas con RLS (solo las propias). Escrituras: únicamente funciones del
// servidor (RPC); el cliente nunca envía su identidad, la deduce el servidor de la sesión.

import { getClient } from '../core/supabase-client.js';

export class CoupleError extends Error {
  constructor(message, source) {
    super(message);
    this.name = 'CoupleError';
    // Los errores de negocio llegan como excepciones con un código estable en el mensaje.
    this.reason = ['P0001', '22023', '28000'].includes(source?.code) ? source.message : null;
    this.isNetwork = source?.name === 'AuthRetryableFetchError' || /fetch/i.test(source?.message ?? '');
  }
}

const COUPLE_COLUMNS = 'id, kind, timezone, created_by, created_at, activated_at, ended_at, invite_code, invite_expires_at, couple_members(user_id, slot, left_at)';
const PARTNER_COLUMNS = 'id, display_name, avatar_key, country_code, native_language, learning_language, timezone';

function unwrap({ data, error }, action) {
  if (error) throw new CoupleError(`Error en ${action}: ${error.message}`, error);
  return data;
}

export async function fetchMyCouples(client = getClient()) {
  return unwrap(await client.from('couples').select(COUPLE_COLUMNS).order('created_at', { ascending: false }), 'la lectura de parejas');
}

// RLS solo permite leer el perfil de la pareja vigente (no archivada).
export async function fetchPartnerProfile(partnerId, client = getClient()) {
  return unwrap(await client.from('profiles').select(PARTNER_COLUMNS).eq('id', partnerId).maybeSingle(), 'la lectura del perfil de la pareja');
}

export async function createCouple({ kind, timezone }, client = getClient()) {
  return unwrap(await client.rpc('create_couple', { p_kind: kind, p_timezone: timezone }), 'create_couple');
}

// Devuelve { ok: true, coupleId } o { ok: false, reason }. Un código incorrecto NO es una excepción.
export async function joinCouple(code, client = getClient()) {
  const result = unwrap(await client.rpc('join_couple', { p_code: code }), 'join_couple');
  return result.ok ? { ok: true, coupleId: result.couple_id } : { ok: false, reason: result.reason };
}

export async function regenerateInvite(client = getClient()) {
  return unwrap(await client.rpc('regenerate_invite'), 'regenerate_invite');
}

// Solo para parejas activas; cualquiera de los dos integrantes puede hacerlo.
export async function updateCoupleTimezone(timezone, client = getClient()) {
  return unwrap(await client.rpc('update_couple_timezone', { p_timezone: timezone }), 'update_couple_timezone');
}

// 'cancelled' (pareja pendiente borrada) o 'archived' (pareja activa archivada).
export async function leaveCouple(client = getClient()) {
  return unwrap(await client.rpc('leave_couple'), 'leave_couple');
}
