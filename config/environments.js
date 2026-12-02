// Configuración por entorno. Solo valores PÚBLICOS: la URL del proyecto y la clave anon de Supabase
// (pública por diseño; los datos los protege RLS). Nunca poner aquí service_role, contraseñas ni tokens.
// `prod` queda sin configurar hasta que exista el proyecto de producción. No se inventan valores.

export const environments = {
  dev: {
    supabaseUrl: 'https://kpxvpibcukaktezieufk.supabase.co',
    supabaseAnonKey: 'sb_publishable_Usj7_OiWeOHALKLpL7w1jQ_HN0qA5kD',
  },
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
