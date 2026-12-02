// Nombres de países e idiomas en el idioma de interfaz, con Intl.DisplayNames (no se guardan en la base).

export function createNameFormatter(locale) {
  const regions = new Intl.DisplayNames([locale], { type: 'region' });
  const languages = new Intl.DisplayNames([locale], { type: 'language' });
  const capitalize = (text) => (text ? text.charAt(0).toLocaleUpperCase(locale) + text.slice(1) : text);

  return {
    country: (code) => capitalize(regions.of(code) ?? code),
    language: (code) => capitalize(languages.of(code) ?? code),
  };
}

export function sortByLabel(options, locale) {
  const collator = new Intl.Collator(locale);
  return [...options].sort((a, b) => collator.compare(a.label, b.label));
}
