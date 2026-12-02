-- Seed de catálogos. Idempotente: se puede ejecutar varias veces; actualiza lo existente y no borra nada.
-- Ejecutar después de las migraciones, en el SQL Editor (rol postgres).
-- Agregar un país o un idioma es agregar una fila; ninguna lógica del frontend depende de estos códigos.

-- Idiomas. is_ui_supported = hay traducción de la interfaz (hoy es y pl). Los demás existen para
-- poder elegirlos como idioma nativo o de aprendizaje.
insert into public.languages (code, is_ui_supported) values
  ('es', true),
  ('pl', true),
  ('en', false),
  ('de', false)
on conflict (code) do update set is_ui_supported = excluded.is_ui_supported;

-- Países (ISO 3166-1 alfa-2). default_timezone es solo una sugerencia inicial.
insert into public.countries (code, default_locale, default_timezone) values
  ('AR', 'es', 'America/Argentina/Buenos_Aires'),
  ('PL', 'pl', 'Europe/Warsaw'),
  ('ES', 'es', 'Europe/Madrid'),
  ('MX', 'es', 'America/Mexico_City'),
  ('UY', 'es', 'America/Montevideo'),
  ('CL', 'es', 'America/Santiago'),
  ('DE', 'de', 'Europe/Berlin'),
  ('GB', 'en', 'Europe/London'),
  ('US', 'en', 'America/New_York')
on conflict (code) do update
  set default_locale   = excluded.default_locale,
      default_timezone = excluded.default_timezone;
