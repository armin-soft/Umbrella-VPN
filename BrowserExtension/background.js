'use strict';

if (typeof UmbrellaProxy === 'undefined' &&
    typeof importScripts === 'function') {
  importScripts('lib/proxy-config.js');
}

var IS_FIREFOX = typeof browser !== 'undefined' && !!browser.proxy &&
  !!(browser.proxy.onRequest && browser.proxy.onRequest.addListener);
var api = IS_FIREFOX ? browser : chrome;
var P = UmbrellaProxy;
var STORAGE_KEY = 'umbrellaState';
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

function persist() {
  var stored = {
    config: state.config ? Object.assign({}, state.config) : null,
    connected: state.connected,
    verified: state.verified,
    baselineIp: state.baselineIp,
    lastTest: state.lastTest,
    lastError: state.lastError
  };
  if (stored.config && !stored.config.rememberPassword) {
    stored.config.password = '';
  }
  return api.storage.local.set({ [STORAGE_KEY]: stored });
}

function ensureLoaded() {
  if (!loadedPromise) {
    loadedPromise = api.storage.local.get(STORAGE_KEY).then(function (data) {
      var saved = data && data[STORAGE_KEY];
      if (saved) {
        state.config = saved.config || null;
        state.connected = !!saved.connected;
        state.verified = !!saved.verified;
        state.baselineIp = saved.baselineIp || null;
        state.lastTest = saved.lastTest || null;
        state.lastError = saved.lastError || null;
      }
      updateBadge();
      if (state.connected && state.config && !IS_FIREFOX) {
        return verifyChromeApplied().then(function (applied) {
          if (!applied) return applyChrome(state.config).catch(function () {
            state.connected = false;
            state.verified = false;
            state.lastError = 'proxy_setting_lost';
            return persist();
          });
        });
      }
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
    browser: IS_FIREFOX ? 'firefox' : 'chrome',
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

function verifyChromeApplied() {
  if (!state.config) return Promise.resolve(false);
  var expected = P.buildPacScript(state.config);
  return chromeSettingsGet().then(function (details) {
    return !!details && !!details.value &&
      details.value.mode === 'pac_script' &&
      !!details.value.pacScript &&
      details.value.pacScript.data === expected;
  }).catch(function () { return false; });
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

function connect(input) {
  var normalized = P.normalizeConfig(input);
  if (!normalized.ok) {
    return Promise.resolve({ ok: false, errors: normalized.errors });
  }
  var config = normalized.config;
  var baseline = state.connected
    ? Promise.resolve(null)
    : testConnection(6000).catch(function () { return null; });

  return baseline.then(function (base) {
    if (base) state.baselineIp = base.ip;
    state.config = config;
    if (IS_FIREFOX) return null;
    return applyChrome(config);
  }).then(function () {
    state.connected = true;
    state.verified = false;
    state.lastError = null;
    updateBadge();
    return persist();
  }).then(function () {
    return testConnection(12000).then(function (result) {
      state.lastTest = result;
      state.verified = true;
      state.lastError = null;
    }).catch(function (err) {
      state.verified = false;
      state.lastError = 'applied_but_test_failed:' +
        String(err && err.message || err);
    });
  }).then(function () {
    return persist();
  }).then(snapshot).catch(function (err) {
    state.connected = false;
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
}

function disconnect() {
  var clearing = IS_FIREFOX
    ? Promise.resolve()
    : chromeSettingsClear().then(function () {
        return chromeSettingsGet();
      }).then(function (details) {
        if (details && details.value &&
            details.value.mode === 'pac_script' &&
            state.config &&
            details.value.pacScript &&
            details.value.pacScript.data === P.buildPacScript(state.config)) {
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
  if (url.protocol !== 'http:' && url.protocol !== 'https:') {
    return Promise.resolve({ ok: false, errors: ['invalid_subscription_url'] });
  }
  return fetchWithTimeout(url.href, 15000).then(function (res) {
    if (!res.ok) throw new Error('subscription_http_' + res.status);
    return res.text();
  }).then(function (text) {
    var parsed = P.parseSubscriptionText(text);
    if (!parsed.endpoints.length) {
      return {
        ok: false,
        errors: ['subscription_no_browser_proxy'],
        unsupportedSchemes: parsed.unsupportedSchemes
      };
    }
    return {
      ok: true,
      endpoints: parsed.endpoints,
      unsupportedSchemes: parsed.unsupportedSchemes
    };
  }).catch(function (err) {
    return {
      ok: false,
      errors: ['subscription_fetch_failed:' +
        String(err && err.message || err)]
    };
  });
}

function handleMessage(msg) {
  return ensureLoaded().then(function () {
    switch (msg && msg.type) {
      case 'getState': return snapshot();
      case 'saveConfig': {
        var normalized = P.normalizeConfig(msg.config);
        if (!normalized.ok) return { ok: false, errors: normalized.errors };
        state.config = normalized.config;
        return persist().then(snapshot);
      }
      case 'connect': return connect(msg.config);
      case 'disconnect': return disconnect();
      case 'test':
        return testConnection(12000).then(function (result) {
          state.lastTest = result;
          if (state.connected) {
            state.verified = true;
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
  browser.runtime.onMessage.addListener(function (msg) {
    return handleMessage(msg);
  });
} else {
  chrome.webRequest.onAuthRequired.addListener(function (details, callback) {
    if (!details.isProxy) { callback({}); return; }
    var count = (authAttempts[details.requestId] || 0) + 1;
    authAttempts[details.requestId] = count;
    if (count > 3) {
      delete authAttempts[details.requestId];
      callback({ cancel: true });
      return;
    }
    ensureLoaded().then(function () {
      var config = state.config;
      if (state.connected && config && config.username) {
        callback({
          authCredentials: {
            username: config.username,
            password: config.password || ''
          }
        });
      } else {
        callback({});
      }
    }).catch(function () { callback({}); });
  }, { urls: ['<all_urls>'] }, ['asyncBlocking']);
  chrome.webRequest.onCompleted.addListener(function (details) {
    delete authAttempts[details.requestId];
  }, { urls: ['<all_urls>'] });
  chrome.webRequest.onErrorOccurred.addListener(function (details) {
    delete authAttempts[details.requestId];
  }, { urls: ['<all_urls>'] });
  chrome.runtime.onMessage.addListener(function (msg, sender, sendResponse) {
    handleMessage(msg).then(sendResponse).catch(function (err) {
      sendResponse({
        ok: false,
        errors: [String(err && err.message || err)]
      });
    });
    return true;
  });
}

ensureLoaded();
