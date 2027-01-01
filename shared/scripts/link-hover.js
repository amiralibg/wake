// Reports the link under the pointer, for the address shown in the page's corner.
// Posts only when it changes: entering a link, moving to another, leaving.
// params: { channel }
let current = '';
const report = (href) => {
  if (href === current) return;
  current = href;
  wake.post(params.channel, { type: 'hover', href });
};
const linkAt = (event) => {
  const t = event.target;
  let anchor = null;
  if (t && t.getRootNode && t.getRootNode() === document) {
    const el = t instanceof Element ? t : t.parentElement;
    anchor = el ? el.closest('a') : null;
  } else {
    anchor = event.composedPath().find(n => n instanceof HTMLAnchorElement || n instanceof SVGAElement);
  }
  if (!anchor) return '';
  const raw = anchor instanceof SVGAElement ? anchor.href.baseVal : anchor.getAttribute('href');
  if (!raw || raw.startsWith('javascript:')) return '';
  try { return new URL(raw, document.baseURI).href.slice(0, 2000); } catch { return ''; }
};
window.addEventListener('mouseover', (event) => report(linkAt(event)), { capture: true, passive: true });
document.addEventListener('mouseleave', () => report(''));
window.addEventListener('blur', () => report(''));
