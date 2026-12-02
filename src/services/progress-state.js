// Estado de logros y estadísticas a partir de lo que devuelve el servidor. Funciones puras.
// El servidor decide qué está desbloqueado y cuánto se avanzó: aquí solo se prepara para mostrarlo.

import { coupleErrorKey } from './couple-errors.js';
import { pickContentLanguage } from './game-state.js';

export function progressErrorKey(error) {
  const key = coupleErrorKey(error);
  return key === 'couple.errors.generic' ? 'progress.errors.generic' : key;
}

function describeAchievement(raw, lang) {
  const progress = Math.min(raw.progress ?? 0, raw.threshold);
  return {
    code: raw.code,
    scope: raw.scope,
    title: raw[`title_${lang}`] ?? raw.code,
    description: raw[`description_${lang}`] ?? '',
    threshold: raw.threshold,
    progress,
    ratio: raw.threshold > 0 ? progress / raw.threshold : 0,
    unlocked: raw.unlocked === true,
    unlockedAt: raw.unlocked_at ?? null,
    isNew: raw.newly_unlocked === true,
  };
}

// Logros agrupados por tipo, en el orden del catálogo, más los recién desbloqueados.
export function describeAchievements(data, { locale }) {
  const lang = pickContentLanguage(locale);
  const items = (data?.achievements ?? []).map((raw) => describeAchievement(raw, lang));
  return {
    individual: items.filter((item) => item.scope === 'individual'),
    couple: items.filter((item) => item.scope === 'couple'),
    unlockedCount: data?.unlocked_count ?? 0,
    total: data?.total ?? 0,
    newly: items.filter((item) => item.isNew),
  };
}

// Los logros individuales que ya desbloqueó la otra persona, a partir de sus códigos.
export function describePartnerAchievements(individualItems, unlockedCodes) {
  const codes = new Set(unlockedCodes ?? []);
  return { unlocked: individualItems.filter((item) => codes.has(item.code)), total: individualItems.length };
}

// Porcentaje entero de aciertos, o null si todavía no hay respuestas.
export function accuracyPercent(correct, answered) {
  return answered > 0 ? Math.round((100 * correct) / answered) : null;
}

function withAccuracy(rows, correct, answered) {
  const percent = accuracyPercent(correct ?? 0, answered ?? 0);
  return percent === null ? rows : [...rows, { key: 'cultureAccuracy', value: percent, format: 'percent' }];
}

// Filas de estadísticas en orden fijo. `couple` es null si no hay pareja activa.
export function describeStats(stats) {
  const personal = stats?.personal;
  const couple = stats?.couple;
  return {
    personal: personal ? withAccuracy([
      { key: 'challengesCompleted', value: personal.challenges_completed ?? 0 },
      { key: 'gamesCompleted', value: personal.games_completed ?? 0 },
      { key: 'answersWritten', value: personal.answers_written ?? 0 },
      { key: 'cultureCorrect', value: personal.culture_correct ?? 0 },
    ], personal.culture_correct, personal.culture_answered) : [],
    couple: couple ? withAccuracy([
      { key: 'sharedChallenges', value: couple.shared_challenges ?? 0 },
      { key: 'gamesCompleted', value: couple.couple_games_completed ?? 0 },
      { key: 'gamesAsync', value: couple.couple_games_async ?? 0 },
      { key: 'gamesSimultaneous', value: couple.couple_games_simultaneous ?? 0 },
      { key: 'cultureCorrect', value: couple.couple_culture_correct ?? 0 },
    ], couple.couple_culture_correct, couple.couple_culture_answered) : null,
  };
}
