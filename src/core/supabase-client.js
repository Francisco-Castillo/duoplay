// Estado de supabase-js (cargado desde CDN con SRI en index.html).
// Etapa 0: solo informa si la librería está disponible y si el entorno está configurado.
// La creación del cliente y toda llamada a Supabase llegan en la etapa 1.

import { getEnvironment, isEnvironmentConfigured } from '../../config/environments.js';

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
