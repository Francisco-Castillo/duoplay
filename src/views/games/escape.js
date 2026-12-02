import { findGameById } from '../../services/game-catalog.js';
import { renderEscape } from './escape-room.js';

export function render(context) {
  return renderEscape(context, findGameById('escape'));
}
