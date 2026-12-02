// Configuración por entorno. Solo valores PÚBLICOS: la URL del proyecto y la clave anon de Supabase
// (pública por diseño; los datos los protege RLS). Nunca poner aquí service_role, contraseñas ni tokens.
// Los valores se completan cuando exista cada proyecto de Supabase (etapa 1). No se inventan.

export const environments = {
  dev: { supabaseUrl: null, supabaseAnonKey: null },
  prod: { supabaseUrl: null, supabaseAnonKey: null },
};

const LOCAL_HOSTNAMES = ['localhost', '127.0.0.1', '[::1]'];

export function selectEnvironmentName(hostname) {
  return LOCAL_HOSTNAMES.includes(hostname) ? 'dev' : 'prod';
}

export function getEnvironment(hostname = globalThis.location?.hostname) {
  const name = selectEnvironmentName(hostname);
  return { name, ...environments[name] };
}

export function isEnvironmentConfigured(environment) {
  return Boolean(environment.supabaseUrl && environment.supabaseAnonKey);
}
