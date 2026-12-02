import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { AVATAR_KEYS, isAvatarKey } from '../src/services/avatars.js';
import { buildProfileChanges, isProfileComplete, suggestTimezone, timezoneOptions, validateProfileValues } from '../src/services/profile-form.js';
import { profileErrorKey } from '../src/services/profile-errors.js';
import { createNameFormatter, sortByLabel } from '../src/i18n/names.js';
import { ProfileError, fetchMyProfile } from '../src/data/profiles.repo.js';
import { SupabaseUnavailableError } from '../src/core/supabase-client.js';

test('avatares: 8 claves únicas, con el formato que exige la base y su archivo SVG', () => {
  assert.equal(new Set(AVATAR_KEYS).size, 8);
  for (const key of AVATAR_KEYS) {
    assert.match(key, /^[a-z0-9_-]{1,32}$/);
    assert.ok(existsSync(new URL(`../assets/avatars/${key}.svg`, import.meta.url)), `Falta ${key}.svg`);
  }
  assert.equal(isAvatarKey('avatar-01'), true);
  assert.equal(isAvatarKey('../hack'), false);
  assert.equal(isAvatarKey(null), false);
});

test('perfil completo: nombre, país e idioma nativo', () => {
  assert.equal(isProfileComplete({ display_name: 'Ana', country_code: 'AR', native_language: 'es' }), true);
  assert.equal(isProfileComplete({ display_name: 'Ana', country_code: null, native_language: 'es' }), false);
  assert.equal(isProfileComplete({ display_name: 'Ana', country_code: 'AR', native_language: null }), false);
  assert.equal(isProfileComplete(null), false);
});

const values = { display_name: ' Ola ', avatar_key: 'avatar-02', country_code: 'PL', native_language: 'pl', learning_language: '', timezone: 'Europe/Warsaw' };

test('validación del perfil: obligatorios y nombre', () => {
  assert.deepEqual(validateProfileValues(values), {});
  assert.deepEqual(Object.keys(validateProfileValues({ ...values, display_name: ' ', country_code: '', native_language: '', timezone: '' })).sort(),
    ['country_code', 'display_name', 'native_language', 'timezone']);
  assert.equal(validateProfileValues({ ...values, display_name: 'x'.repeat(41) }).display_name, 'validation.displayName.tooLong');
});

test('cambios del perfil: solo lo modificado; vacíos opcionales a null; nombre recortado', () => {
  const original = { display_name: 'Ola', avatar_key: 'avatar-02', country_code: 'PL', native_language: 'pl', learning_language: null, timezone: 'Europe/Warsaw', id: 'x' };
  assert.deepEqual(buildProfileChanges(original, values), {});
  assert.deepEqual(buildProfileChanges(original, { ...values, learning_language: 'es', timezone: 'UTC' }), { learning_language: 'es', timezone: 'UTC' });
  assert.deepEqual(buildProfileChanges({ ...original, learning_language: 'es' }, values), { learning_language: null });
  assert.deepEqual(buildProfileChanges({ ...original, avatar_key: null }, values), { avatar_key: 'avatar-02' });
});

test('zona horaria: se sugiere la del dispositivo solo si el perfil sigue en UTC', () => {
  assert.equal(suggestTimezone('UTC', 'America/Argentina/Buenos_Aires'), 'America/Argentina/Buenos_Aires');
  assert.equal(suggestTimezone('Europe/Warsaw', 'America/Argentina/Buenos_Aires'), 'Europe/Warsaw');
  assert.equal(suggestTimezone('UTC', undefined), 'UTC');
  const options = timezoneOptions(['Europe/Warsaw', 'Asia/Tokyo'], 'America/Montevideo', null);
  assert.deepEqual(options, ['America/Montevideo', 'Asia/Tokyo', 'Europe/Warsaw', 'UTC']);
});

test('nombres: países e idiomas se muestran en el idioma de interfaz', () => {
  const es = createNameFormatter('es');
  const pl = createNameFormatter('pl');
  assert.equal(es.country('PL'), 'Polonia');
  assert.equal(pl.country('AR'), 'Argentyna');
  assert.equal(es.language('pl'), 'Polaco');
  assert.equal(pl.language('es'), 'Hiszpański');
  assert.equal(es.country('ZZ').length > 0, true);
  const sorted = sortByLabel([{ label: 'Łotwa' }, { label: 'Argentyna' }, { label: 'Zambia' }], 'pl').map((option) => option.label);
  assert.deepEqual(sorted, ['Argentyna', 'Łotwa', 'Zambia']);
});

test('errores del perfil: códigos de la base a mensajes', () => {
  assert.equal(profileErrorKey({ code: '22023' }), 'profile.errors.timezoneInvalid');
  assert.equal(profileErrorKey({ code: '23514' }), 'profile.errors.invalidData');
  assert.equal(profileErrorKey({ code: '23503' }), 'profile.errors.invalidData');
  assert.equal(profileErrorKey({ isNetwork: true }), 'auth.errors.network');
  assert.equal(profileErrorKey(new SupabaseUnavailableError('not-configured')), 'auth.errors.unavailable');
  assert.equal(profileErrorKey(new Error('raro')), 'profile.errors.saveFailed');
});

test('profiles.repo: los errores conservan el código de PostgreSQL', async () => {
  const client = { from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => ({ data: null, error: { message: 'x', code: '22023' } }) }) }) }) };
  await assert.rejects(() => fetchMyProfile('u1', client), (error) => error instanceof ProfileError && error.code === '22023');
});
