import { findGameById } from '../../services/game-catalog.js';
import { renderGame } from './games.js';

export function render(context) {
  return renderGame(context, findGameById('questions'));
}
