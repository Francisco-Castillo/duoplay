// Formato por locale con Intl nativo. Las fechas aceptan la zona horaria del usuario (IANA).

export function getPluralCategory(locale, count) {
  return new Intl.PluralRules(locale).select(count);
}

export function formatNumber(value, locale, options = {}) {
  return new Intl.NumberFormat(locale, options).format(value);
}

export function formatDate(value, locale, { timeZone, ...options } = {}) {
  const resolved = { dateStyle: 'medium', ...options };
  return new Intl.DateTimeFormat(locale, { ...resolved, timeZone }).format(new Date(value));
}

export function formatTime(value, locale, { timeZone, ...options } = {}) {
  const resolved = { timeStyle: 'short', ...options };
  return new Intl.DateTimeFormat(locale, { ...resolved, timeZone }).format(new Date(value));
}
