// Qué muestra el dashboard según el perfil y la pareja vigente. Función pura.

import { COUPLE_STATUS } from './couple-status.js';
import { isProfileComplete } from './profile-form.js';

export const DASHBOARD_STATE = { PROFILE_INCOMPLETE: 'profile-incomplete', NO_COUPLE: 'no-couple', PENDING: 'pending', ACTIVE: 'active' };

export function dashboardState(profile, current) {
  if (current.status === COUPLE_STATUS.ACTIVE) return DASHBOARD_STATE.ACTIVE;
  if (current.status === COUPLE_STATUS.PENDING) return DASHBOARD_STATE.PENDING;
  return isProfileComplete(profile) ? DASHBOARD_STATE.NO_COUPLE : DASHBOARD_STATE.PROFILE_INCOMPLETE;
}
