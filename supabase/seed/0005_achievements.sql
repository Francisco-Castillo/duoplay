-- Seed de logros: 14 iniciales (8 individuales y 6 de pareja). Idempotente: actualiza lo existente y no borra nada.
-- Ejecutar después de la migración 0009, en el SQL Editor (rol postgres).
-- Para retirar un logro, is_active = false (nunca borrarlo: quienes ya lo desbloquearon lo conservan).
-- Los logros no dan XP. Textos en estado borrador: pendientes de revisión por hablantes nativos.

insert into public.achievements (code, scope, metric, threshold, sort_order, title_es, title_pl, description_es, description_pl) values
  ('challenges-1',  'individual', 'challenges_completed', 1,  10, 'Primer reto', 'Pierwsze wyzwanie',
   'Completar un reto diario.', 'Ukończenie jednego wyzwania dziennego.'),
  ('challenges-5',  'individual', 'challenges_completed', 5,  20, 'Cinco retos', 'Pięć wyzwań',
   'Completar 5 retos diarios.', 'Ukończenie 5 wyzwań dziennych.'),
  ('challenges-15', 'individual', 'challenges_completed', 15, 30, 'Quince retos', 'Piętnaście wyzwań',
   'Completar 15 retos diarios.', 'Ukończenie 15 wyzwań dziennych.'),
  ('games-1',       'individual', 'games_completed',      1,  40, 'Primera partida', 'Pierwsza partia',
   'Completar una partida de cualquier juego.', 'Ukończenie jednej partii w dowolnej grze.'),
  ('games-5',       'individual', 'games_completed',      5,  50, 'Cinco partidas', 'Pięć partii',
   'Completar 5 partidas de cualquier juego.', 'Ukończenie 5 partii w dowolnej grze.'),
  ('answers-1',     'individual', 'answers_written',      1,  60, 'Primeras palabras', 'Pierwsze słowa',
   'Escribir una respuesta en Preguntas de pareja.', 'Napisanie odpowiedzi w grze „Pytania dla pary”.'),
  ('culture-10',    'individual', 'culture_correct',      10, 70, 'Curiosidad cultural', 'Kulturalna ciekawość',
   'Acertar 10 preguntas de Cultura en partidas completas.', 'Poprawne odpowiedzi na 10 pytań w grze „Kultura” w ukończonych partiach.'),
  ('culture-30',    'individual', 'culture_correct',      30, 80, 'Explorador cultural', 'Odkrywca kultur',
   'Acertar 30 preguntas de Cultura en partidas completas.', 'Poprawne odpowiedzi na 30 pytań w grze „Kultura” w ukończonych partiach.'),
  ('shared-challenges-1', 'couple', 'shared_challenges',       1,  10, 'Reto compartido', 'Wspólne wyzwanie',
   'Completar los dos el mismo reto diario.', 'Wspólne ukończenie tego samego wyzwania dziennego.'),
  ('shared-challenges-5', 'couple', 'shared_challenges',       5,  20, 'Cinco retos en equipo', 'Pięć wspólnych wyzwań',
   'Completar los dos 5 retos diarios.', 'Wspólne ukończenie 5 wyzwań dziennych.'),
  ('couple-games-1',      'couple', 'couple_games_completed',  1,  30, 'Primera partida juntos', 'Pierwsza wspólna partia',
   'Completar una partida los dos.', 'Wspólne ukończenie jednej partii.'),
  ('couple-games-5',      'couple', 'couple_games_completed',  5,  40, 'Cinco partidas juntos', 'Pięć wspólnych partii',
   'Completar 5 partidas los dos.', 'Wspólne ukończenie 5 partii.'),
  ('couple-culture-20',   'couple', 'couple_culture_correct',  20, 50, 'Equipo cultural', 'Kulturalny zespół',
   'Sumar 20 aciertos entre los dos en Cultura.', 'Razem 20 poprawnych odpowiedzi w grze „Kultura”.'),
  ('both-modes',          'couple', 'games_both_modes',        2,  60, 'A su ritmo y en vivo', 'W swoim tempie i na żywo',
   'Completar una partida a su ritmo y otra juntos ahora.', 'Ukończenie jednej partii we własnym tempie i jednej razem na żywo.')
on conflict (code) do update set
  scope = excluded.scope, metric = excluded.metric, threshold = excluded.threshold, sort_order = excluded.sort_order,
  title_es = excluded.title_es, title_pl = excluded.title_pl,
  description_es = excluded.description_es, description_pl = excluded.description_pl;
