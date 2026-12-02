// Marca de DuoPlay: dos círculos que se superponen. Violeta = individual, coral = compartido.

const SVG_NS = 'http://www.w3.org/2000/svg';

export function createLogoMark({ size = 40 } = {}) {
  const svg = document.createElementNS(SVG_NS, 'svg');
  svg.setAttribute('viewBox', '0 0 48 32');
  svg.setAttribute('width', size * 1.5);
  svg.setAttribute('height', size);
  svg.setAttribute('class', 'logo-mark');
  svg.setAttribute('aria-hidden', 'true');
  svg.setAttribute('focusable', 'false');
  for (const [cx, cls] of [[17, 'logo-mark__solo'], [31, 'logo-mark__shared']]) {
    const circle = document.createElementNS(SVG_NS, 'circle');
    circle.setAttribute('cx', cx);
    circle.setAttribute('cy', 16);
    circle.setAttribute('r', 13);
    circle.setAttribute('class', cls);
    svg.append(circle);
  }
  return svg;
}
