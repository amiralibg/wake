// Added by Wake before an extension's content scripts. Safari has no
// requestIdleCallback, which content scripts written for Chrome use freely.
(function () {
  const g = globalThis;
  if (typeof g.requestIdleCallback !== 'function') {
    g.requestIdleCallback = (fn) => setTimeout(() => fn({ didTimeout: false, timeRemaining: () => 8 }), 1);
    g.cancelIdleCallback = (id) => clearTimeout(id);
  }
})();
