// Acceso a supabase-js (cargado desde CDN con SRI en index.html). Es el único módulo que crea el cliente.

import { getEnvironment, isEnvironmentConfigured } from '../../config/environments.js';

export class SupabaseUnavailableError extends Error {
  constructor(reason) {
    super(`Supabase no disponible: ${reason}`);
    this.name = 'SupabaseUnavailableError';
    this.reason = reason; // 'library-not-loaded' | 'not-configured'
  }
}

export function isLibraryLoaded(scope = globalThis) {
  return typeof scope.supabase?.createClient === 'function';
}

export function getSupabaseStatus(scope = globalThis) {
  const environment = getEnvironment(scope.location?.hostname);
  return {
    libraryLoaded: isLibraryLoaded(scope),
    environmentName: environment.name,
    configured: isEnvironmentConfigured(environment),
  };
}

const clients = new WeakMap();

// PKCE: los enlaces de confirmación devuelven ?code= en la query y no tokens en el fragmento (#),
// que chocaría con el router por hash.
export function getClient(scope = globalThis) {
  if (clients.has(scope)) return clients.get(scope);
  const environment = getEnvironment(scope.location?.hostname);
  if (!isLibraryLoaded(scope)) throw new SupabaseUnavailableError('library-not-loaded');
  if (!isEnvironmentConfigured(environment)) throw new SupabaseUnavailableError('not-configured');

  const client = scope.supabase.createClient(environment.supabaseUrl, environment.supabaseAnonKey, {
    auth: { flowType: 'pkce', persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
  });
  clients.set(scope, client);
  return client;
}
