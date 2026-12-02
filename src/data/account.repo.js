// Repositorio de la cuenta propia. La eliminación es una función del servidor (RPC) sin parámetros:
// la identidad sale de la sesión, nunca del cliente. Es irreversible.

import { getClient } from '../core/supabase-client.js';

export class AccountError extends Error {
  constructor(message, source) {
    super(message);
    this.name = 'AccountError';
    this.reason = ['P0001', '22023', '28000'].includes(source?.code) ? source.message : null;
    this.isNetwork = source?.name === 'AuthRetryableFetchError' || /fetch/i.test(source?.message ?? '');
  }
}

// Devuelve { couple: 'none' | 'cancelled' | 'archived' }.
export async function deleteMyAccount(client = getClient()) {
  const { data, error } = await client.rpc('delete_my_account');
  if (error) throw new AccountError(`Error en delete_my_account: ${error.message}`, error);
  return data;
}
