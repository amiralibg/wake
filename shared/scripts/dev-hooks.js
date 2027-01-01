// Developer mode: console, errors, fetch/XHR (with mocking) and HMR sockets,
// reported to Wake. Runs in the page's own world, because it wraps the page's
// `console`, `fetch`, `XMLHttpRequest` and `WebSocket`; an isolated world has its
// own copies of those.
// params: { channel }
if (window.__wakeDev) return;
window.__wakeDev = { mocks: {} };
const post = (m) => wake.post(params.channel, m);
const show = (a) => {
  // WebKit's error.stack is only the frames, so lead with name and message.
  if (a instanceof Error) return `${a.name}: ${a.message}`;
  if (a && typeof a === 'object') { try { return JSON.stringify(a); } catch { return String(a); } }
  return String(a);
};

['log', 'info', 'debug', 'warn', 'error'].forEach((level) => {
  const original = console[level];
  console[level] = function (...args) {
    try {
      const error = args.find(a => a instanceof Error);
      const stack = (error && error.stack) || (level === 'error' ? new Error().stack : null);
      post({ type: 'console', level, message: args.map(show).join(' ').slice(0, 4000), stack });
    } catch {}
    return original.apply(this, args);
  };
});
const report = (level, message, stack) => post({ type: 'console', level, message: String(message).slice(0, 4000), stack: stack || null });
const originalTable = console.table;
console.table = function (data, columns) {
  try {
    const rows = data && typeof data === 'object' ? Object.entries(data) : [];
    const keys = columns || Array.from(new Set(rows.flatMap(([, v]) => v && typeof v === 'object' ? Object.keys(v) : ['Value'])));
    const line = (cells) => cells.map(c => String(c).slice(0, 24).padEnd(Math.min(24, Math.max(6, String(c).length)))).join(' │ ');
    const body = rows.slice(0, 100).map(([k, v]) => line([k, ...keys.map(key => v && typeof v === 'object' ? show(v[key] ?? '') : (key === 'Value' ? show(v) : ''))]));
    report('log', [line(['(index)', ...keys]), ...body].join('\n'));
  } catch {}
  return originalTable ? originalTable.apply(this, arguments) : undefined;
};
const counts = {}, timers = {};
const wrap = (name, fn) => { const original = console[name]; console[name] = function (...args) { try { fn(...args); } catch {} return original && original.apply(this, args); }; };
wrap('count', (label = 'default') => { counts[label] = (counts[label] || 0) + 1; report('log', `${label}: ${counts[label]}`); });
wrap('countReset', (label = 'default') => { counts[label] = 0; });
wrap('time', (label = 'default') => { timers[label] = performance.now(); });
wrap('timeLog', (label = 'default', ...rest) => { if (label in timers) report('log', `${label}: ${(performance.now() - timers[label]).toFixed(1)} ms ${rest.map(show).join(' ')}`); });
wrap('timeEnd', (label = 'default') => { if (label in timers) { report('log', `${label}: ${(performance.now() - timers[label]).toFixed(1)} ms`); delete timers[label]; } });
wrap('assert', (condition, ...rest) => { if (!condition) report('error', 'Assertion failed' + (rest.length ? ': ' + rest.map(show).join(' ') : ''), new Error().stack); });
wrap('trace', (...rest) => report('log', 'console.trace ' + rest.map(show).join(' '), new Error().stack));
wrap('group', (...rest) => report('log', '▾ ' + rest.map(show).join(' ')));
wrap('groupCollapsed', (...rest) => report('log', '▸ ' + rest.map(show).join(' ')));
wrap('dir', (value) => report('log', show(value)));
wrap('clear', () => post({ type: 'consoleClear' }));
window.addEventListener('error', (e) => post({ type: 'console', level: 'error', message: e.message,
  stack: (e.error && e.error.stack) || `at ${e.filename}:${e.lineno}:${e.colno}` }));
window.addEventListener('unhandledrejection', (e) => post({ type: 'console', level: 'error',
  message: 'Unhandled rejection: ' + show(e.reason), stack: e.reason && e.reason.stack }));

let nextId = 1;
const absolute = (url) => { try { return new URL(url, location.href).href; } catch { return String(url); } };
const mockFor = (url) => { try { return window.__wakeDev.mocks[new URL(url, location.href).pathname]; } catch { return undefined; } };

const originalFetch = window.fetch;
window.fetch = async function (input, init = {}) {
  const id = nextId++;
  const request = input instanceof Request ? input : null;
  const url = absolute(request ? request.url : input);
  const method = (init.method || (request && request.method) || 'GET').toUpperCase();
  const headers = {};
  try { new Headers(init.headers || (request && request.headers) || {}).forEach((v, k) => headers[k] = v); } catch {}
  const body = typeof init.body === 'string' ? init.body.slice(0, 20000) : null;
  const start = performance.now();
  post({ type: 'request', id, method, url, headers, body, initiator: 'fetch' });
  const mock = mockFor(url);
  if (mock !== undefined) {
    post({ type: 'response', id, status: 200, ms: 0, mocked: true, preview: mock.slice(0, 20000), headers: { 'content-type': 'application/json' }, size: mock.length });
    return new Response(mock, { status: 200, headers: { 'Content-Type': 'application/json' } });
  }
  try {
    const response = await originalFetch.apply(this, arguments);
    const ms = performance.now() - start;
    const responseHeaders = {};
    try { response.headers.forEach((v, k) => responseHeaders[k] = v); } catch {}
    const type = response.headers.get('content-type') || '';
    const length = response.headers.get('content-length');
    const declaredSize = length ? parseInt(length, 10) : null;
    const wantsPreview = type.includes('json') || type.includes('text') || type.includes('javascript') || type.includes('xml');
    if (!wantsPreview || type.includes('event-stream')) {
      post({ type: 'response', id, status: response.status, ms, preview: null, headers: responseHeaders, size: declaredSize });
      return response;
    }
    // Read a bounded preview asynchronously so the caller receives the Response immediately
    // and streaming responses never stall waiting for EOF.
    const clone = response.clone();
    (async () => {
      let preview = null, size = declaredSize;
      try {
        if (clone.body && clone.body.getReader) {
          const reader = clone.body.getReader();
          const decoder = new TextDecoder();
          let out = '', bytes = 0;
          const limit = 20000;
          while (out.length < limit) {
            const { value, done } = await reader.read();
            if (done) break;
            if (value) {
              bytes += value.byteLength;
              out += decoder.decode(value, { stream: true });
            }
          }
          out += decoder.decode();
          reader.cancel().catch(() => {});
          preview = out.slice(0, limit);
          size = size || bytes;
        } else {
          const text = await clone.text();
          preview = text.slice(0, 20000);
          size = size || text.length;
        }
      } catch {}
      post({ type: 'response', id, status: response.status, ms: performance.now() - start, preview, headers: responseHeaders, size });
    })();
    return response;
  } catch (error) {
    post({ type: 'response', id, status: 0, ms: performance.now() - start, error: String(error) });
    throw error;
  }
};

const open = XMLHttpRequest.prototype.open;
const send = XMLHttpRequest.prototype.send;
const setHeader = XMLHttpRequest.prototype.setRequestHeader;
XMLHttpRequest.prototype.open = function (method, url) {
  this.__wake = { id: nextId++, method: String(method).toUpperCase(), url: absolute(url), headers: {} };
  return open.apply(this, arguments);
};
XMLHttpRequest.prototype.setRequestHeader = function (name, value) {
  if (this.__wake) this.__wake.headers[name] = value;
  return setHeader.apply(this, arguments);
};
XMLHttpRequest.prototype.send = function (body) {
  const w = this.__wake;
  if (w) {
    const start = performance.now();
    post({ type: 'request', id: w.id, method: w.method, url: w.url, headers: w.headers, initiator: 'xhr',
           body: typeof body === 'string' ? body.slice(0, 20000) : null });
    this.addEventListener('loadend', () => {
      const headers = {};
      try {
        this.getAllResponseHeaders().trim().split(/[\r\n]+/).forEach((line) => {
          const at = line.indexOf(':');
          if (at > 0) headers[line.slice(0, at).trim().toLowerCase()] = line.slice(at + 1).trim();
        });
      } catch {}
      const text = (this.responseType === '' || this.responseType === 'text') ? String(this.responseText) : null;
      post({ type: 'response', id: w.id, status: this.status, ms: performance.now() - start, headers,
        preview: text ? text.slice(0, 20000) : null, size: text ? text.length : null });
    }, { once: true });
  }
  return send.apply(this, arguments);
};

const NativeSocket = window.WebSocket;
const WakeSocket = function (url, protocols) {
  const socket = protocols === undefined ? new NativeSocket(url) : new NativeSocket(url, protocols);
  const u = String(url), p = String(protocols || '');
  const kind = p.includes('vite') ? 'Vite'
    : u.includes('webpack-hmr') ? 'Next.js'
    : (u.includes('sockjs') || /\/ws\/?$/.test(u)) ? 'webpack' : null;
  if (kind) {
    socket.addEventListener('open', () => post({ type: 'hmr', state: 'connected', kind }));
    socket.addEventListener('close', () => post({ type: 'hmr', state: 'disconnected', kind }));
    socket.addEventListener('message', (e) => {
      try {
        const data = JSON.parse(e.data);
        if (['update', 'full-reload', 'built', 'sync', 'serverComponentChanges'].includes(data.type || data.action)) {
          post({ type: 'hmr', state: 'updated', kind });
        }
      } catch {}
    });
  }
  return socket;
};
WakeSocket.prototype = NativeSocket.prototype;
Object.assign(WakeSocket, { CONNECTING: 0, OPEN: 1, CLOSING: 2, CLOSED: 3 });
window.WebSocket = WakeSocket;
