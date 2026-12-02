// Nivel a partir de la experiencia (XP). Regla provisoria hasta que existan retos y recompensas:
// cada nivel cuesta 100 XP, empezando en el nivel 1. Es lineal a propósito: sin curvas que presionen.

export const XP_PER_LEVEL = 100;

export function levelProgress(xp) {
  const safeXp = Number.isFinite(xp) && xp > 0 ? Math.floor(xp) : 0;
  const level = Math.floor(safeXp / XP_PER_LEVEL) + 1;
  const xpIntoLevel = safeXp % XP_PER_LEVEL;
  return { xp: safeXp, level, xpIntoLevel, xpForNextLevel: XP_PER_LEVEL, ratio: xpIntoLevel / XP_PER_LEVEL };
}
