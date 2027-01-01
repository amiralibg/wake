// Page-side reporters for live chips. Each posts `{ type: 'live', … }` only when
// its value changes, and all of them share one throttled MutationObserver so a
// busy page costs one check every few seconds.
// params: { channel }
window.__wake = window.__wake || {};
const post = (data) => wake.post(params.channel, Object.assign({ type: 'live' }, data));
const throttle = (fn, ms) => {
  let last = 0, timer = null;
  return () => {
    const now = Date.now();
    if (now - last >= ms) { last = now; fn(); return; }
    if (!timer) timer = setTimeout(() => { timer = null; last = Date.now(); fn(); }, ms - (now - last));
  };
};

// Media: time and progress of what's playing.
let lastMedia = '';
const reportMedia = () => {
  const all = [...document.querySelectorAll('video, audio')].filter(m => m.readyState > 0 && (m.currentTime > 0 || !m.paused));
  const m = all.find(m => !m.paused) || all[0];
  const media = m ? { t: m.currentTime, d: isFinite(m.duration) ? m.duration : 0, playing: !m.paused && !m.ended } : null;
  const key = media ? `${Math.floor(media.t)}|${media.playing}|${Math.floor(media.d)}` : 'none';
  if (key === lastMedia) return;
  lastMedia = key;
  post({ media });
};
const mediaTick = throttle(reportMedia, 1000);
['timeupdate', 'play', 'pause', 'ended', 'emptied', 'durationchange'].forEach(name => document.addEventListener(name, mediaTick, true));

// Price: structured data first (JSON-LD, meta tags, microdata), never guessed from text.
const findPrice = () => {
  const walk = (node) => {
    if (!node || typeof node !== 'object') return null;
    if (Array.isArray(node)) { for (const n of node) { const r = walk(n); if (r) return r; } return null; }
    if (node['@graph']) return walk(node['@graph']);
    const type = [].concat(node['@type'] || []).join(' ');
    if (/Product/.test(type) && node.offers) {
      for (const offer of [].concat(node.offers)) {
        const amount = parseFloat(offer.price ?? offer.lowPrice ?? (offer.priceSpecification || {}).price);
        if (amount > 0) return { amount, currency: offer.priceCurrency || '' };
      }
    }
    return null;
  };
  for (const script of document.querySelectorAll('script[type="application/ld+json"]')) {
    try { const r = walk(JSON.parse(script.textContent)); if (r) return r; } catch (e) {}
  }
  const meta = (n) => {
    const el = document.querySelector(`meta[property="${n}"], meta[name="${n}"], meta[itemprop="${n}"]`);
    return el && el.getAttribute('content');
  };
  const amount = parseFloat(meta('product:price:amount') || meta('og:price:amount'));
  if (amount > 0) return { amount, currency: meta('product:price:currency') || meta('og:price:currency') || '' };
  const item = document.querySelector('[itemprop="price"]');
  if (item) {
    const value = parseFloat((item.getAttribute('content') || item.textContent || '').replace(/[^0-9.]/g, ''));
    const currency = document.querySelector('[itemprop="priceCurrency"]');
    if (value > 0) return { amount: value, currency: currency ? (currency.getAttribute('content') || currency.textContent || '').trim() : '' };
  }
  return null;
};
let lastPrice = '';
let priceChecked = false;
const reportPrice = () => {
  priceChecked = true;
  const price = findPrice();
  const key = price ? price.amount + price.currency : '';
  if (!price || key === lastPrice) return;
  lastPrice = key;
  post({ price });
};

// CI on GitHub pull requests, from the merge box's own words.
let lastCI = '';
const isGitHubPR = () => location.hostname === 'github.com' && /\/pull\/\d+/.test(location.pathname);
const reportCI = () => {
  if (!isGitHubPR()) return;
  const box = document.querySelector('[data-testid="mergebox-partial"], .merge-pr, #partial-pull-merging, .mergeability-details') || document.querySelector('main');
  const text = box ? (box.textContent || '') : '';
  let state = '';
  if (/checks? (have |has )?failed|were not successful|failing check/i.test(text)) state = 'failed';
  else if (/haven.t completed yet|checks? (are |is )?(in progress|pending|queued)|expected.{0,20}waiting/i.test(text)) state = 'pending';
  else if (/all checks have passed|checks? (have |has )?passed/i.test(text)) state = 'passed';
  if (state && state !== lastCI) { lastCI = state; post({ ci: state }); }
};

// "Updated": the text changed noticeably while this column wasn't focused.
// Uses textContent (not innerText) to avoid forcing synchronous layout on busy pages.
let baseline = null;
let wasChanged = false;
const size = () => (document.body ? (document.body.textContent || '').length : 0);
const checkChanged = () => {
  if (baseline === null || document.hasFocus()) return;
  const now = size();
  if (Math.abs(now - baseline) > 200) {
    baseline = now;
    if (!wasChanged) { wasChanged = true; post({ changed: true }); }
  }
};
window.addEventListener('blur', () => { baseline = size(); });
window.addEventListener('focus', () => {
  baseline = size();
  if (wasChanged) { wasChanged = false; post({ changed: false }); }
});

// Single-page apps change pages without a navigation the engine reports.
let href = location.href;
let priceDirty = false;
const check = throttle(() => {
  if (location.href !== href) {
    href = location.href; lastPrice = ''; lastCI = ''; priceChecked = false; priceDirty = true;
    wasChanged = false;
    post({ reset: true });
  }
  if (!priceChecked || priceDirty) { priceDirty = false; reportPrice(); }
  reportCI();
  checkChanged();
}, 4000);
const onMutate = (records) => {
  const urlChanged = location.href !== href;
  if (!urlChanged && priceChecked && !priceDirty) {
    for (const r of records) {
      for (const n of r.addedNodes) {
        if (n.nodeType === 1 && (n.tagName === 'SCRIPT' || n.tagName === 'META' || (n.hasAttribute && n.hasAttribute('itemprop')))) {
          priceDirty = true;
          break;
        }
      }
      if (priceDirty) break;
    }
  }
  if (!urlChanged && !priceDirty && document.hasFocus() && !isGitHubPR()) return;
  check();
};
const start = () => {
  setTimeout(() => { reportPrice(); reportCI(); }, 1500);
  setTimeout(() => { if (baseline === null) baseline = size(); }, 3000);
  new MutationObserver(onMutate).observe(document.documentElement, { childList: true, subtree: true, characterData: true });
};
document.readyState === 'loading' ? document.addEventListener('DOMContentLoaded', start) : start();
