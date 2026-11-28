// Added by Wake to every extension's background and pages (not to websites).
// Fills in what WebKit's extension runtime lacks and Chrome extensions use at
// startup, so a missing API doesn't stop the whole background script. Only adds
// what's missing; never replaces anything WebKit provides. See ExtensionCompat.swift.
(function () {
  const g = globalThis;
  const namespaces = [g.chrome, g.browser].filter((ns) => ns && typeof ns === 'object');
  if (!namespaces.length) return;

  const event = () => {
    const listeners = new Set();
    return {
      addListener(fn) { listeners.add(fn); },
      removeListener(fn) { listeners.delete(fn); },
      hasListener(fn) { return listeners.has(fn); },
      hasListeners() { return listeners.size > 0; },
    };
  };
  // Namespace and event objects (chrome.storage, chrome.webRequest.onBeforeRedirect)
  // are wrappers around native objects: once nothing references one, JavaScriptCore
  // may collect it and hand out a fresh one without what was added here. Keeping
  // every patched object referenced keeps the same wrapper, and the additions.
  const keep = (g.__wakeCompatKeep = g.__wakeCompatKeep || []);
  // Missing values go on the object itself, or its prototype if the object refuses.
  const define = (target, key, value) => {
    if (!target || target[key] !== undefined) return;
    keep.push(target);
    for (const holder of [target, Object.getPrototypeOf(target)]) {
      if (!holder || holder === Object.prototype) continue;
      try { Object.defineProperty(holder, key, { value, configurable: true, writable: true }); } catch (e) { /* frozen */ }
      if (target[key] !== undefined) return;
    }
  };
  // A wrapped method is bound to this one object, so it only ever goes on that
  // object: on a prototype shared by every event it would redirect them all here.
  const replace = (target, key, make) => {
    const original = target && target[key];
    if (typeof original !== 'function' || original.__wake) return;
    keep.push(target);
    const wrapped = make(original.bind(target));
    wrapped.__wake = true;
    try { Object.defineProperty(target, key, { value: wrapped, configurable: true, writable: true }); } catch (e) { /* frozen */ }
  };
  const answer = (value, callback) => {
    if (typeof callback === 'function') { try { callback(value); } catch (e) { /* the caller's */ } }
    return Promise.resolve(value);
  };

  for (const ns of namespaces) {
    for (const name of ['runtime', 'storage', 'scripting', 'webNavigation', 'webRequest', 'declarativeNetRequest', 'permissions', 'action', 'tabs']) {
      if (ns[name]) keep.push(ns[name]);
    }
    // No notifications in WebKit: creating one succeeds quietly, nothing shows.
    define(ns, 'notifications', {
      create(id, options, callback) {
        if (typeof id === 'object') { callback = options; id = ''; }
        return answer(id || String(Date.now()), callback);
      },
      update: (id, options, callback) => answer(false, callback),
      clear: (id, callback) => answer(false, callback),
      getAll: (callback) => answer({}, callback),
      getPermissionLevel: (callback) => answer('denied', callback),
      onClicked: event(), onClosed: event(), onButtonClicked: event(),
      onShowSettings: event(), onPermissionLevelChanged: event(),
      TemplateType: { BASIC: 'basic', IMAGE: 'image', LIST: 'list', PROGRESS: 'progress' },
    });
    if (ns.runtime) {
      define(ns.runtime, 'onUpdateAvailable', event());
      define(ns.runtime, 'onRestartRequired', event());
      define(ns.runtime, 'onBrowserUpdateAvailable', event());
    }
    if (ns.webNavigation) {
      for (const name of ['onHistoryStateUpdated', 'onReferenceFragmentUpdated', 'onTabReplaced', 'onCreatedNavigationTarget']) {
        define(ns.webNavigation, name, event());
      }
    }
    if (ns.scripting) define(ns.scripting, 'ExecutionWorld', { ISOLATED: 'ISOLATED', MAIN: 'MAIN' });
    if (ns.action) {
      define(ns.action, 'setBadgeTextColor', (details, callback) => answer(undefined, callback));
      define(ns.action, 'getBadgeTextColor', (details, callback) => answer([255, 255, 255, 255], callback));
      define(ns.action, 'getUserSettings', (callback) => answer({ isOnToolbar: true }, callback));
    }
    define(ns, 'idle', {
      queryState: (seconds, callback) => answer('active', callback),
      setDetectionInterval() {},
      getAutoLockDelay: (callback) => answer(0, callback),
      onStateChanged: event(),
      IdleState: { ACTIVE: 'active', IDLE: 'idle', LOCKED: 'locked' },
    });
    if (ns.webRequest) {
      // Option constants Chrome code checks before adding listeners.
      const options = { BLOCKING: 'blocking', REQUEST_HEADERS: 'requestHeaders', RESPONSE_HEADERS: 'responseHeaders', EXTRA_HEADERS: 'extraHeaders', REQUEST_BODY: 'requestBody', ASYNC_BLOCKING: 'asyncBlocking' };
      for (const name of ['OnBeforeRequestOptions', 'OnBeforeSendHeadersOptions', 'OnSendHeadersOptions', 'OnHeadersReceivedOptions', 'OnAuthRequiredOptions', 'OnResponseStartedOptions', 'OnBeforeRedirectOptions', 'OnCompletedOptions', 'OnErrorOccurredOptions']) {
        define(ns.webRequest, name, options);
      }
    }
    if (ns.storage) {
      // Enterprise policy storage: nothing is managed here.
      define(ns.storage, 'managed', {
        get: (keys, callback) => answer({}, typeof keys === 'function' ? keys : callback),
        getBytesInUse: (keys, callback) => answer(0, typeof keys === 'function' ? keys : callback),
        onChanged: event(),
      });
    }

    // WebKit throws on permissions it doesn't know (webRequestBlocking); Chrome
    // answers false. Answer false.
    replace(ns.permissions, 'contains', (contains) => function (query, callback) {
      try {
        const result = contains(query, callback);
        return result && typeof result.catch === 'function' ? result.catch(() => answer(false, callback)) : result;
      } catch (e) {
        return answer(false, callback);
      }
    });

    // ws:// and wss:// filters aren't match patterns WebKit accepts; drop them
    // rather than failing the whole listener.
    if (ns.webRequest) {
      const names = new Set(Object.getOwnPropertyNames(ns.webRequest).concat(Object.getOwnPropertyNames(Object.getPrototypeOf(ns.webRequest) || {})));
      for (const name of names) {
        if (!/^on[A-Z]/.test(name)) continue;
        const target = ns.webRequest[name];
        if (!target || typeof target !== 'object') continue;
        replace(target, 'addListener', (add) => function (listener, filter, ...rest) {
          if (filter && Array.isArray(filter.urls)) {
            const urls = filter.urls.filter((url) => !/^wss?:/.test(url));
            filter = Object.assign({}, filter, { urls: urls.length ? urls : ['<all_urls>'] });
          }
          // WebKit's details leave out fields Chrome code reads unchecked:
          // redirectUrl on redirects, and the headers asked for in extraInfoSpec.
          const missing = {};
          if (name === 'onBeforeRedirect') missing.redirectUrl = '';
          if (/^on(HeadersReceived|ResponseStarted|Completed|AuthRequired|BeforeRedirect)$/.test(name)) missing.responseHeaders = [];
          if (/^on(BeforeSendHeaders|SendHeaders)$/.test(name)) missing.requestHeaders = [];
          if (Object.keys(missing).length && typeof listener === 'function') {
            const original = listener;
            listener = function (details, ...more) {
              if (details && Object.keys(missing).some((key) => details[key] === undefined)) {
                const filled = Object.assign({}, details);
                for (const key of Object.keys(missing)) if (filled[key] === undefined) filled[key] = missing[key];
                details = filled;
              }
              return original.call(this, details, ...more);
            };
          }
          return add(listener, filter, ...rest);
        });
      }
    }

    // Chrome removes rules before adding, so { removeRuleIds: [1], addRules: [{ id: 1 }] }
    // replaces rule 1. WebKit checks IDs first and refuses; do it in two steps.
    let dnrQueue = Promise.resolve();
    for (const method of ['updateDynamicRules', 'updateSessionRules']) {
      // One rule WebKit can't take (a regexFilter it doesn't support) fails the
      // whole update; Chrome would have taken the rest. Drop that rule and retry.
      replace(ns.declarativeNetRequest, method, (update) => function (options, callback) {
        const tolerant = async (opts) => {
          let addRules = opts.addRules ? opts.addRules.slice() : undefined;
          for (let attempt = 0; ; attempt++) {
            try {
              return await update(Object.assign({}, opts, addRules ? { addRules } : {}));
            } catch (error) {
              const match = /rule at index (\d+)/.exec(String(error && error.message));
              if (!match || !addRules || attempt > 200) throw error;
              addRules.splice(Number(match[1]), 1);
            }
          }
        };
        const remove = options && options.removeRuleIds;
        const add = options && options.addRules;
        // Chrome applies updates one at a time, in order; so do these, or two quick
        // calls interleave their remove and add steps.
        const done = (dnrQueue = dnrQueue.catch(() => {}).then(() => remove && remove.length && add && add.length
          ? tolerant({ removeRuleIds: remove }).then(() => tolerant({ addRules: add }))
          : tolerant(options || {})));
        if (typeof callback === 'function') done.then(() => callback(), () => callback());
        return done;
      });
    }
  }

  if (typeof g.requestIdleCallback !== 'function') {
    g.requestIdleCallback = (fn, options) => setTimeout(() => fn({ didTimeout: false, timeRemaining: () => 8 }), 1);
    g.cancelIdleCallback = (id) => clearTimeout(id);
  }
})();
