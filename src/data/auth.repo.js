// Repositorio de autenticación: único lugar que usa client.auth. Lanza AuthError con el código de Supabase.

import { getClient } from '../core/supabase-client.js';

export class AuthError extends Error {
  constructor(source) {
    super(source?.message ?? 'Error de autenticación');
    this.name = 'AuthError';
    this.code = source?.code ?? null;
    this.status = source?.status ?? null;
    this.isNetwork = source?.name === 'AuthRetryableFetchError';
  }
}

function unwrap({ data, error }) {
  if (error) throw new AuthError(error);
  return data;
}

// Los enlaces de los correos vuelven a esta URL (sin hash). Debe estar en la lista de URLs permitidas.
export function buildRedirectUrl(location = globalThis.location) {
  return `${location.origin}${location.pathname}`;
}

export async function getSession(client = getClient()) {
  return unwrap(await client.auth.getSession()).session;
}

export function onChange(callback, client = getClient()) {
  const { data } = client.auth.onAuthStateChange(callback);
  return () => data.subscription.unsubscribe();
}

// displayName e uiLanguage viajan como metadatos: el trigger de alta los sanea y crea el perfil.
export async function signUp({ email, password, displayName, uiLanguage, redirectTo = buildRedirectUrl() }, client = getClient()) {
  return unwrap(
    await client.auth.signUp({
      email,
      password,
      options: { emailRedirectTo: redirectTo, data: { display_name: displayName, ui_language: uiLanguage } },
    }),
  );
}

export async function signIn({ email, password }, client = getClient()) {
  return unwrap(await client.auth.signInWithPassword({ email, password }));
}

export async function signOut(client = getClient()) {
  const { error } = await client.auth.signOut();
  if (error) throw new AuthError(error);
}

// Solo borra la sesión de este navegador, sin llamar al servidor: sirve cuando la cuenta ya no existe.
export async function signOutLocal(client = getClient()) {
  const { error } = await client.auth.signOut({ scope: 'local' });
  if (error) throw new AuthError(error);
}

export async function resendConfirmation({ email, redirectTo = buildRedirectUrl() }, client = getClient()) {
  return unwrap(await client.auth.resend({ type: 'signup', email, options: { emailRedirectTo: redirectTo } }));
}

export async function requestPasswordReset({ email, redirectTo = buildRedirectUrl() }, client = getClient()) {
  return unwrap(await client.auth.resetPasswordForEmail(email, { redirectTo }));
}

export async function updatePassword({ password }, client = getClient()) {
  return unwrap(await client.auth.updateUser({ password }));
}
