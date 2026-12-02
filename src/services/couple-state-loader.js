// Lectura compartida por las pantallas de inicio y de pareja: perfil propio + pareja vigente.

import { fetchMyProfile } from '../data/profiles.repo.js';
import { fetchMyCouples, fetchPartnerProfile } from '../data/couples.repo.js';
import { selectCurrentCouple } from './couple-status.js';

export async function loadCoupleState(userId) {
  const [profile, couples] = await Promise.all([fetchMyProfile(userId), fetchMyCouples()]);
  if (!profile) throw new Error('Perfil inexistente');
  return { profile, current: selectCurrentCouple(couples, userId) };
}

// El perfil de la pareja es opcional: si falla la lectura, el resto de la pantalla sigue funcionando.
export async function loadPartnerProfile(partnerId) {
  if (!partnerId) return null;
  try {
    return await fetchPartnerProfile(partnerId);
  } catch (error) {
    console.error(error);
    return null;
  }
}
