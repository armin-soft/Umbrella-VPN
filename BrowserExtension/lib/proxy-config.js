(function (root) {
  'use strict';

  var SCHEMES = ['socks5', 'socks4', 'http', 'https'];
  var DEFAULT_BYPASS = ['localhost', '127.0.0.1', '::1', '*.local'];

  function isValidHost(host) {
    if (!host || typeof host !== 'string') return false;
    if (host.length > 253) return false;
    if (host.indexOf(':') !== -1) {
      return /^[0-9a-fA-F:]+$/.test(host) &&
        host.indexOf('::') === host.lastIndexOf('::') &&
        host.indexOf(':::') === -1;
    }
    if (/[\s\/\\@:?#\[\]'"<>]/.test(host)) return false;
    if (/^(\d{1,3}\.){3}\d{1,3}$/.test(host)) {
      return host.split('.').every(function (p) { return Number(p) <= 255; });
    }
    return host.split('.').every(function (label) {
      return /^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?$/.test(label);
    });
  }

  function parseBypassList(input) {
    var items = [];
    if (Array.isArray(input)) items = input.slice();
    else if (typeof input === 'string') items = input.split(/[\n,;]+/);
    var seen = {};
    var out = [];
    items.forEach(function (raw) {
      var item = String(raw || '').trim().toLowerCase();
      item = item.replace(/^[a-z][a-z0-9+.-]*:\/\//, '').split('/')[0];
      if (item.charAt(0) === '[') item = item.replace(/^\[([^\]]+)\].*$/, '$1');
      else if ((item.match(/:/g) || []).length === 1) item = item.split(':')[0];
      if (item && !seen[item]) { seen[item] = true; out.push(item); }
    });
    return out;
  }

  function normalizeConfig(input) {
    input = input || {};
    var errors = [];
    var scheme = String(input.scheme || 'socks5').trim().toLowerCase();
    if (scheme === 'socks') scheme = 'socks5';
    if (SCHEMES.indexOf(scheme) === -1) errors.push('invalid_scheme');

    var host = String(input.host || '').trim().toLowerCase();
    host = host.replace(/^[a-z][a-z0-9+.-]*:\/\//, '').split('/')[0];
    if (host.charAt(0) === '[' && host.charAt(host.length - 1) === ']') {
      host = host.slice(1, -1);
    }
    if (!host) errors.push('missing_host');
    else if (!isValidHost(host)) errors.push('invalid_host');

    var port = Number(input.port);
    if (!Number.isInteger(port) || port < 1 || port > 65535) errors.push('invalid_port');

    var bypassList = parseBypassList(
      input.bypassList == null ? DEFAULT_BYPASS : input.bypassList
    );
    bypassList.forEach(function (pattern) {
      var bare = pattern.replace(/^\*\./, '');
      if (!isValidHost(bare)) errors.push('invalid_bypass:' + pattern);
    });

    var config = {
      scheme: scheme,
      host: host,
      port: port,
      username: String(input.username || ''),
      password: String(input.password || ''),
      bypassList: bypassList,
      rememberPassword: input.rememberPassword !== false
    };
    return { ok: errors.length === 0, config: config, errors: errors };
  }

  function parseEndpoint(text) {
    var raw = String(text || '').trim();
    if (!raw) return { ok: false, errors: ['empty_endpoint'] };
    var hasScheme = /^[a-z][a-z0-9+.-]*:\/\//i.test(raw);
    var candidate = hasScheme ? raw : 'socks5://' + raw;
    var url;
    try { url = new URL(candidate); } catch (e) {
      return { ok: false, errors: ['invalid_endpoint'] };
    }
    var scheme = url.protocol.replace(':', '').toLowerCase();
    if (scheme === 'socks') scheme = 'socks5';
    if (SCHEMES.indexOf(scheme) === -1) {
      return { ok: false, errors: ['unsupported_scheme:' + scheme] };
    }
    if ((scheme === 'http' || scheme === 'https') &&
        (url.pathname !== '/' && url.pathname !== '' || url.search)) {
      return { ok: false, errors: ['looks_like_subscription_url'] };
    }
    if (!url.hostname) return { ok: false, errors: ['missing_host'] };
    if (!url.port) return { ok: false, errors: ['missing_port'] };
    var result = normalizeConfig({
      scheme: scheme,
      host: url.hostname,
      port: Number(url.port),
      username: decodeURIComponent(url.username || ''),
      password: decodeURIComponent(url.password || '')
    });
    if (!result.ok) return { ok: false, errors: result.errors };
    return { ok: true, config: result.config, errors: [] };
  }

  function tryDecodeBase64(text) {
    var compact = text.replace(/\s+/g, '');
    if (!/^[A-Za-z0-9+/=_-]+$/.test(compact) || compact.length < 16) return null;
    try {
      var normalized = compact.replace(/-/g, '+').replace(/_/g, '/');
      while (normalized.length % 4) normalized += '=';
      var decoded = typeof atob === 'function'
        ? atob(normalized)
        : Buffer.from(normalized, 'base64').toString('utf8');
      return decoded.indexOf('://') !== -1 ? decoded : null;
    } catch (e) { return null; }
  }

  function parseSubscriptionText(text) {
    var body = String(text || '').trim();
    if (body.indexOf('://') === -1) {
      var decoded = tryDecodeBase64(body);
      if (decoded) body = decoded;
    }
    var endpoints = [];
    var unsupported = {};
    body.split(/\r?\n/).forEach(function (line) {
      var item = line.trim();
      if (!item || item.indexOf('://') === -1) return;
      var parsed = parseEndpoint(item);
      if (parsed.ok) endpoints.push(parsed.config);
      else {
        var m = item.match(/^([a-z][a-z0-9+.-]*):\/\//i);
        if (m) unsupported[m[1].toLowerCase()] = true;
      }
    });
    return {
      endpoints: endpoints,
      unsupportedSchemes: Object.keys(unsupported)
    };
  }

  function matchBypassPattern(host, pattern) {
    host = String(host || '').toLowerCase();
    pattern = String(pattern || '').toLowerCase();
    if (!host || !pattern) return false;
    if (pattern.indexOf('*.') === 0) {
      var suffix = pattern.slice(1);
      return host.length > suffix.length && host.slice(-suffix.length) === suffix;
    }
    return host === pattern || host.slice(-(pattern.length + 1)) === '.' + pattern;
  }

  function shouldBypass(host, bypassList) {
    return parseBypassList(bypassList || []).some(function (pattern) {
      return matchBypassPattern(host, pattern);
    });
  }

  function pacProxyToken(config) {
    var hostPart = config.host.indexOf(':') !== -1
      ? '[' + config.host + ']' : config.host;
    var target = hostPart + ':' + config.port;
    if (config.scheme === 'socks5') return 'SOCKS5 ' + target;
    if (config.scheme === 'socks4') return 'SOCKS ' + target;
    if (config.scheme === 'https') return 'HTTPS ' + target;
    return 'PROXY ' + target;
  }

  function buildPacScript(config) {
    var patterns = JSON.stringify(parseBypassList(config.bypassList));
    var token = JSON.stringify(pacProxyToken(config));
    return [
      'function FindProxyForURL(url, host) {',
      '  host = host.toLowerCase();',
      '  var bypass = ' + patterns + ';',
      '  for (var i = 0; i < bypass.length; i++) {',
      '    var p = bypass[i];',
      '    if (p.indexOf("*.") === 0) {',
      '      var suffix = p.slice(1);',
      '      if (host.length > suffix.length &&',
      '          host.slice(-suffix.length) === suffix) return "DIRECT";',
      '    } else if (host === p ||',
      '               host.slice(-(p.length + 1)) === "." + p) {',
      '      return "DIRECT";',
      '    }',
      '  }',
      '  return ' + token + ';',
      '}'
    ].join('\n');
  }

  function chromeProxyValue(config) {
    return {
      mode: 'pac_script',
      pacScript: { data: buildPacScript(config), mandatory: true }
    };
  }

  function firefoxProxyInfo(config, url) {
    var host = '';
    try { host = new URL(url).hostname; } catch (e) { host = ''; }
    if (host && shouldBypass(host, config.bypassList)) return { type: 'direct' };
    var type = config.scheme === 'socks5' ? 'socks' : config.scheme;
    var info = {
      type: type,
      host: config.host,
      port: config.port,
      proxyDNS: config.scheme === 'socks5' || config.scheme === 'socks4'
    };
    if (config.username) info.username = config.username;
    if (config.password) info.password = config.password;
    return info;
  }

  function redactConfig(config) {
    if (!config) return null;
    var copy = {};
    Object.keys(config).forEach(function (k) { copy[k] = config[k]; });
    if (copy.password) copy.password = '••••••';
    return copy;
  }

  var api = {
    SCHEMES: SCHEMES,
    DEFAULT_BYPASS: DEFAULT_BYPASS,
    isValidHost: isValidHost,
    parseBypassList: parseBypassList,
    normalizeConfig: normalizeConfig,
    parseEndpoint: parseEndpoint,
    parseSubscriptionText: parseSubscriptionText,
    matchBypassPattern: matchBypassPattern,
    shouldBypass: shouldBypass,
    buildPacScript: buildPacScript,
    chromeProxyValue: chromeProxyValue,
    firefoxProxyInfo: firefoxProxyInfo,
    redactConfig: redactConfig
  };

  root.UmbrellaProxy = api;
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
})(typeof globalThis !== 'undefined' ? globalThis : this);
