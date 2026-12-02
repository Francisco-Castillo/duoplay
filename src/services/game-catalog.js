// Catálogo de juegos de la plataforma. Datos puros: cada juego declara su tipo en el servidor, su ruta y sus textos.
// Agregar un juego = agregar una entrada aquí (y sus claves i18n); el motor de partidas es el mismo.

export const GAMES = [
  { id: 'questions', gameType: 'couple-questions', route: '/games/questions', kind: 'open', titleKey: 'games.questions.title', textKey: 'games.questions.text' },
  { id: 'culture', gameType: 'culture-quiz', route: '/games/culture', kind: 'choice', titleKey: 'games.culture.title', textKey: 'games.culture.text' },
  { id: 'escape', gameType: 'escape-room', route: '/games/escape', kind: 'escape', titleKey: 'games.escape.title', textKey: 'games.escape.text' },
];

export function findGameByType(gameType) {
  return GAMES.find((game) => game.gameType === gameType) ?? null;
}

export function findGameById(id) {
  return GAMES.find((game) => game.id === id) ?? null;
}
