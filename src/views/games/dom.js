export function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

export function button(label, className = 'button button--block') {
  const node = element('button', className, label);
  node.type = 'button';
  return node;
}
