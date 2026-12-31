'use strict';

if (typeof UmbrellaProxy === 'undefined' &&
    typeof importScripts === 'function') {
  importScripts('lib/proxy-config.js');
}

var IS_FIREFOX = typeof browser !== 'undefined' && !!browser.proxy &&
  !!(browser.proxy.onRequest && browser.proxy.onRequest.addListener);
var BROWSER_NAME = IS_FIREFOX ? 'firefox' : 'chrome';
var api = IS_FIREFOX ? browser : chrome;
var P = UmbrellaProxy;
var STORAGE_KEY = 'umbrellaState';
var SESSION_KEY = 'umbrellaSessionPassword';
var STATE_VERSION = 2;
var TEST_URLS = [
  'https://api.ipify.org?format=json',
  'https://api64.ipify.org?format=json'
];

var state = {
  config: null,
  connected: false,
  verified: false,
  baselineIp: null,
  lastTest: null,
  lastError: null
};
var loadedPromise = null;
var authAttempts = {};

function sessionArea() {
  return api.storage && api.storage.session ? api.storage.session : null;
}

function persist() {
  var stored = {
    version: STATE_VERSION,
    config: state.config ? Object.assign({}, state.config) : null,
    connected: state.connected,
    verified: state.verified,
    baselineIp: state.baselineIp,
    lastTest: state.lastTest,
    lastError: state.lastError
  };
  var sessionPassword = '';
  if (stored.config && !stored.config.rememberPassword) {
    sessionPassword = stored.config.password || '';
    stored.config.password = '';
  }
  var writes = [api.storage.local.set({ [STORAGE_KEY]: stored })];
  var area = sessionArea();
  if (area) {
    writes.push(sessionPassword
      ? area.set({ [SESSION_KEY]: sessionPassword })
      : area.remove(SESSION_KEY));
  }
  return Promise.all(writes).then(function () { return undefined; });
}

function routingKey(config) {
  if (!config) return '';
  return JSON.stringify([
    config.scheme, config.host, config.port, config.username || '',
    config.password || '', P.parseBypassList(config.bypassList || [])
  ]);
}

function ensureLoaded() {
  if (!loadedPromise) {
    loadedPromise = api.storage.local.get(STORAGE_KEY).then(function (data) {
      var saved = data && data[STORAGE_KEY];
      var migrated = false;
      if (saved) {
        state.config = saved.config || null;
        state.connected = !!saved.connected;
        state.verified = false;
        state.baselineIp = saved.baselineIp || null;
        state.lastTest = saved.lastTest || null;
        state.lastError = saved.lastError || null;
        if (saved.version !== STATE_VERSION && state.config) {
          state.config.rememberPassword = false;
          migrated = true;
        }
        if (state.config) {
          var normalized = P.normalizeConfig(state.config);
          if (!normalized.ok ||
              P.validateForBrowser(normalized.config, BROWSER_NAME).length) {
            state.config = normalized.ok ? normalized.config : null;
            state.connected = false;
            state.lastError = 'saved_config_invalid';
          } else {
            state.config = normalized.config;
          }
        }
        if (state.connected && !state.config) {
          state.connected = false;
          state.lastError = 'saved_config_invalid';
        }
      }
      var area = sessionArea();
      var sessionRead = area && state.config && !state.config.password
        ? area.get(SESSION_KEY).then(function (data) {
            if (data && data[SESSION_KEY]) {
              state.config.password = String(data[SESSION_KEY]);
            }
          }).catch(function () { })
        : Promise.resolve();
      return sessionRead.then(function () {
        updateBadge();
        var reconcile = IS_FIREFOX
          ? Promise.resolve()
          : reconcileChrome();
        return reconcile.then(function () {
          if (migrated) return persist();
        });
      });
    }).catch(function () { loadedPromise = null; });
  }
  return loadedPromise;
}

function updateBadge() {
  try {
    api.action.setBadgeText({ text: state.connected ? 'ON' : '' });
    api.action.setBadgeBackgroundColor({ color: '#E11D2E' });
  } catch (e) { }
}

function snapshot() {
  return {
    ok: true,
    browser: BROWSER_NAME,
    config: state.config,
    connected: state.connected,
    verified: state.verified,
    baselineIp: state.baselineIp,
    lastTest: state.lastTest,
    lastError: state.lastError
  };
}

function fetchWithTimeout(url, timeoutMs) {
  var controller = new AbortController();
  var timer = setTimeout(function () { controller.abort(); }, timeoutMs);
  return fetch(url, {
    cache: 'no-store',
    signal: controller.signal,
    headers: { Accept: 'application/json, text/plain, */*' }
  }).finally(function () { clearTimeout(timer); });
}

function testConnection(timeoutMs) {
  var started = Date.now();
  var attempt = function (index) {
    if (index >= TEST_URLS.length) {
      return Promise.reject(new Error('test_fetch_failed'));
    }
    return fetchWithTimeout(TEST_URLS[index], timeoutMs || 12000)
      .then(function (res) {
        if (!res.ok) throw new Error('test_http_' + res.status);
        return res.json();
      })
      .then(function (data) {
        if (!data || !data.ip) throw new Error('test_no_ip');
        return {
          ip: String(data.ip),
          latencyMs: Date.now() - started,
          at: new Date().toISOString()
        };
      })
      .catch(function (err) {
        if (index + 1 < TEST_URLS.length) return attempt(index + 1);
        throw err;
      });
  };
  return attempt(0);
}

function applyIpVerification(result) {
  state.lastTest = result;
  var verdict = P.verifyIp(state.baselineIp, result.ip);
  state.verified = verdict.verified;
  state.lastError = verdict.error;
  return verdict;
}

function chromeSettingsGet() {
  return new Promise(function (resolve, reject) {
    chrome.proxy.settings.get({}, function (details) {
      if (chrome.runtime.lastError) reject(new Error(chrome.runtime.lastError.message));
      else resolve(details);
    });
  });
}

function chromeSettingsSet(value) {
  return new Promise(function (resolve, reject) {
    chrome.proxy.settings.set({ value: value, scope: 'regular' }, function () {
      if (chrome.runtime.lastError) reject(new Error(chrome.runtime.lastError.message));
      else resolve();
    });
  });
}

function chromeSettingsClear() {
  return new Promise(function (resolve, reject) {
    chrome.proxy.settings.clear({ scope: 'regular' }, function () {
      if (chrome.runtime.lastError) reject(new Error(chrome.runtime.lastError.message));
      else resolve();
    });
  });
}

function chromePacMatches(details, config) {
  return !!details && !!details.value &&
    details.value.mode === 'pac_script' &&
    !!details.value.pacScript &&
    !!config &&
    details.value.pacScript.data === P.buildPacScript(config);
}

function verifyChromeApplied() {
  if (!state.config) return Promise.resolve(false);
  return chromeSettingsGet().then(function (details) {
    return chromePacMatches(details, state.config);
  }).catch(function () { return false; });
}

function reconcileChrome() {
  return chromeSettingsGet().then(function (details) {
    var matches = chromePacMatches(details, state.config);
    if (state.connected && !matches) {
      state.connected = false;
      state.verified = false;
      state.lastError = 'proxy_setting_lost';
      updateBadge();
      return persist();
    }
    if (!state.connected && matches) {
      return chromeSettingsClear().catch(function () { });
    }
  }).catch(function () { });
}

function applyChrome(config) {
  return chromeSettingsGet().then(function (details) {
    var control = details && details.levelOfControl;
    if (control === 'not_controllable' ||
        control === 'controlled_by_other_extensions') {
      throw new Error('proxy_controlled_by_other');
    }
    return chromeSettingsSet(P.chromeProxyValue(config));
  }).then(function () {
    state.config = config;
    return verifyChromeApplied();
  }).then(function (applied) {
    if (!applied) throw new Error('proxy_setting_not_applied');
  });
}

function hasHostPermission() {
  if (!api.permissions || !api.permissions.contains) {
    return Promise.resolve(true);
  }
  return api.permissions.contains({ origins: ['<all_urls>'] })
    .catch(function () { return false; });
}

function connect(input) {
  var normalized = P.normalizeConfig(input);
  if (!normalized.ok) {
    return Promise.resolve({ ok: false, errors: normalized.errors });
  }
  var config = normalized.config;
  var browserErrors = P.validateForBrowser(config, BROWSER_NAME);
  if (browserErrors.length) {
    return Promise.resolve({ ok: false, errors: browserErrors });
  }
  var wasConnected = state.connected;
  var applyAttempted = false;
  var previousConfig = state.config;
  return hasHostPermission().then(function (granted) {
    if (!granted) throw new Error('host_permission_required');
    return wasConnected
      ? Promise.resolve(null)
      : testConnection(6000).catch(function () { return null; });
  }).then(function (base) {
    if (base) state.baselineIp = base.ip;
    else if (!wasConnected) state.baselineIp = null;
    state.config = config;
    if (IS_FIREFOX) return null;
    applyAttempted = true;
    return applyChrome(config);
  }).then(function () {
    state.connected = true;
    state.verified = false;
    state.lastError = null;
    updateBadge();
    return persist();
  }).then(function () {
    return testConnection(12000).then(function (result) {
      applyIpVerification(result);
    }).catch(function (err) {
      state.verified = false;
      state.lastError = 'applied_but_test_failed:' +
        String(err && err.message || err);
    });
  }).then(function () {
    return persist();
  }).then(snapshot).catch(function (err) {
    var cleanup = IS_FIREFOX || !applyAttempted
      ? Promise.resolve()
      : chromeSettingsClear().catch(function () { });
    return cleanup.then(function () {
      state.config = previousConfig || config;
      state.connected = !applyAttempted && wasConnected;
      state.verified = false;
      state.lastError = String(err && err.message || err);
      updateBadge();
      return persist().then(function () {
        var snap = snapshot();
        snap.ok = false;
        snap.errors = [state.lastError];
        return snap;
      });
    });
  });
}

function disconnect() {
  var clearing = IS_FIREFOX
    ? Promise.resolve()
    : chromeSettingsClear().then(function () {
        return chromeSettingsGet();
      }).then(function (details) {
        if (chromePacMatches(details, state.config)) {
          throw new Error('proxy_setting_not_cleared');
        }
      });
  return clearing.then(function () {
    state.connected = false;
    state.verified = false;
    state.lastError = null;
    updateBadge();
    return persist();
  }).then(function () {
    return testConnection(8000).then(function (result) {
      state.lastTest = result;
      state.baselineIp = result.ip;
    }).catch(function () { });
  }).then(persist).then(snapshot).catch(function (err) {
    var snap = snapshot();
    snap.ok = false;
    snap.errors = [String(err && err.message || err)];
    return snap;
  });
}

function fetchSubscription(urlText) {
  var url;
  try { url = new URL(String(urlText || '').trim()); } catch (e) {
    return Promise.resolve({ ok: false, errors: ['invalid_subscription_url'] });
  }
  var localHost = url.hostname === 'localhost' ||
    url.hostname === '127.0.0.1' || url.hostname === '[::1]';
  if (url.protocol !== 'https:' && !(url.protocol === 'http:' && localHost)) {
    return Promise.resolve({
      ok: false, errors: ['subscription_https_required']
    });
  }
  return fetchWithTimeout(url.href, 15000).then(function (res) {
    if (!res.ok) throw new Error('subscription_http_' + res.status);
    return res.text();
  }).then(function (text) {
    if (text.length > 2097152) {
      return { ok: false, errors: ['subscription_too_large'] };
    }
    var parsed = P.parseSubscriptionText(text);
    var usable = parsed.endpoints.filter(function (endpoint) {
      return P.isUsableInBrowser(endpoint, BROWSER_NAME);
    });
    var unusable = parsed.endpoints.length - usable.length;
    if (!usable.length) {
      return {
        ok: false,
        errors: [parsed.endpoints.length
          ? 'subscription_no_usable_proxy'
          : 'subscription_no_browser_proxy'],
        unsupportedSchemes: parsed.unsupportedSchemes,
        unusableCount: unusable
      };
    }
    return {
      ok: true,
      endpoints: usable,
      unsupportedSchemes: parsed.unsupportedSchemes,
      unusableCount: unusable
    };
  }).catch(function (err) {
    return {
      ok: false,
      errors: ['subscription_fetch_failed:' +
        String(err && err.message || err)]
    };
  });
}

function isOwnSender(sender) {
  if (!sender) return true;
  if (sender.id && api.runtime.id && sender.id !== api.runtime.id) {
    return false;
  }
  if (sender.url && api.runtime.getURL) {
    return sender.url.indexOf(api.runtime.getURL('')) === 0;
  }
  return true;
}

function handleMessage(msg, sender) {
  if (!isOwnSender(sender)) {
    return Promise.resolve({ ok: false, errors: ['forbidden_sender'] });
  }
  return ensureLoaded().then(function () {
    var reconcile = IS_FIREFOX || !msg ||
      (msg.type !== 'getState' && msg.type !== 'test')
      ? Promise.resolve()
      : reconcileChrome();
    return reconcile.then(function () {
      switch (msg && msg.type) {
        case 'getState': return snapshot();
        case 'saveConfig': {
          var normalized = P.normalizeConfig(msg.config);
          if (!normalized.ok) return { ok: false, errors: normalized.errors };
          if (state.connected &&
              routingKey(normalized.config) !== routingKey(state.config)) {
            return {
              ok: false,
              errors: ['disconnect_first_to_change_config']
            };
          }
          state.config = normalized.config;
          return persist().then(snapshot);
        }
        case 'connect': return connect(msg.config);
        case 'disconnect': return disconnect();
        case 'test':
          return testConnection(12000).then(function (result) {
            if (state.connected) {
              applyIpVerification(result);
            } else {
              state.lastTest = result;
              state.baselineIp = result.ip;
              state.verified = false;
              state.lastError = null;
            }
            return persist().then(snapshot);
          }).catch(function (err) {
            if (state.connected) state.verified = false;
            state.lastError = 'test_failed:' +
              String(err && err.message || err);
            return persist().then(function () {
              var snap = snapshot();
              snap.ok = false;
              snap.errors = [state.lastError];
              return snap;
            });
          });
        case 'fetchSubscription': return fetchSubscription(msg.url);
        default: return { ok: false, errors: ['unknown_message'] };
      }
    });
  });
}

if (IS_FIREFOX) {
  browser.proxy.onRequest.addListener(function (details) {
    return ensureLoaded().then(function () {
      if (!state.connected || !state.config) return { type: 'direct' };
      return P.firefoxProxyInfo(state.config, details.url);
    });
  }, { urls: ['<all_urls>'] });
  if (browser.proxy.onError) {
    browser.proxy.onError.addListener(function (error) {
      state.lastError = 'proxy_error:' + String(error && error.message || error);
      state.verified = false;
      persist();
    });
  }
  browser.runtime.onMessage.addListener(function (msg, sender) {
    return handleMessage(msg, sender);
  });
} else {
  chrome.webRequest.onAuthRequired.addListener(function (details, callback) {
    if (!details.isProxy) { callback({}); return; }
    ensureLoaded().then(function () {
      if (!P.shouldAnswerAuthChallenge(state.config, state.connected, details)) {
        callback({});
        return;
      }
      var count = (authAttempts[details.requestId] || 0) + 1;
      authAttempts[details.requestId] = count;
      if (count > 3) {
        delete authAttempts[details.requestId];
        callback({ cancel: true });
        return;
      }
      callback({
        authCredentials: {
          username: state.config.username,
          password: state.config.password || ''
        }
      });
    }).catch(function () { callback({}); });
  }, { urls: ['<all_urls>'] }, ['asyncBlocking']);
  chrome.webRequest.onCompleted.addListener(function (details) {
    delete authAttempts[details.requestId];
  }, { urls: ['<all_urls>'] });
  chrome.webRequest.onErrorOccurred.addListener(function (details) {
    delete authAttempts[details.requestId];
  }, { urls: ['<all_urls>'] });
  chrome.runtime.onMessage.addListener(function (msg, sender, sendResponse) {
    handleMessage(msg, sender).then(sendResponse).catch(function (err) {
      sendResponse({
        ok: false,
        errors: [String(err && err.message || err)]
      });
    });
    return true;
  });
}

ensureLoaded();
