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
      rememberPassword: input.rememberPassword === true
    };
    return { ok: errors.length === 0, config: config, errors: errors };
  }

  function requiresAuth(config) {
    return !!(config && (config.username || config.password));
  }

  function validateForBrowser(config, browserName) {
    var errors = [];
    if (!config) return ['missing_config'];
    if (config.scheme === 'socks4' && requiresAuth(config)) {
      errors.push('socks4_auth_unsupported');
    }
    if (browserName !== 'firefox' &&
        (config.scheme === 'socks5' || config.scheme === 'socks4') &&
        requiresAuth(config)) {
      errors.push('chrome_socks_auth_unsupported');
    }
    return errors;
  }

  function isUsableInBrowser(config, browserName) {
    return validateForBrowser(config, browserName).length === 0;
  }

  function sameProxyHost(a, b) {
    var norm = function (h) {
      return String(h || '').trim().toLowerCase()
        .replace(/^\[|\]$/g, '').replace(/\.$/, '');
    };
    return norm(a) !== '' && norm(a) === norm(b);
  }

  function shouldAnswerAuthChallenge(config, connected, details) {
    if (!connected || !config || !details || !details.isProxy) return false;
    if (config.scheme !== 'http' && config.scheme !== 'https') return false;
    if (!config.username) return false;
    var challenger = details.challenger || {};
    return sameProxyHost(challenger.host, config.host) &&
      Number(challenger.port) === Number(config.port);
  }

  function verifyIp(baselineIp, currentIp) {
    if (!currentIp) return { verified: false, error: 'test_no_ip' };
    if (!baselineIp) return { verified: false, error: 'ip_baseline_unknown' };
    if (String(baselineIp) === String(currentIp)) {
      return { verified: false, error: 'ip_unchanged' };
    }
    return { verified: true, error: null };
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

  function collectEndpoint(config, endpoints, seen) {
    if (!config) return;
    var key = [config.scheme, config.host, config.port,
      config.username || ''].join('|');
    if (seen[key]) return;
    seen[key] = true;
    if (endpoints.length < 50) endpoints.push(config);
  }

  function endpointFromObject(item) {
    if (!item || typeof item !== 'object') return null;
    var type = String(item.type || item.protocol || '').toLowerCase();
    if (type === 'socks') type = 'socks5';
    if (SCHEMES.indexOf(type) === -1) return null;
    var host = item.server || item.address || item.host || '';
    var port = item.server_port || item.port || '';
    var username = item.username || item.user || '';
    var password = item.password || item.pass || '';
    var servers = item.settings && item.settings.servers;
    if (Array.isArray(servers) && servers.length) {
      host = servers[0].address || host;
      port = servers[0].port || port;
      var users = servers[0].users;
      if (Array.isArray(users) && users.length) {
        username = users[0].user || users[0].username || username;
        password = users[0].pass || users[0].password || password;
      }
    }
    if (item.settings && !Array.isArray(servers)) {
      host = item.settings.address || host;
      port = item.settings.port || port;
    }
    var result = normalizeConfig({
      scheme: type, host: String(host), port: Number(port),
      username: String(username || ''), password: String(password || '')
    });
    return result.ok ? result.config : null;
  }

  function parseSubscriptionJson(text, endpoints, unsupported, seen) {
    var data;
    try { data = JSON.parse(text); } catch (e) { return false; }
    var lists = [];
    var visit = function (node, depth) {
      if (!node || typeof node !== 'object' || depth > 4) return;
      if (Array.isArray(node)) {
        node.forEach(function (child) { visit(child, depth + 1); });
        return;
      }
      ['outbounds', 'proxies', 'servers', 'configs'].forEach(function (k) {
        if (Array.isArray(node[k])) lists.push(node[k]);
      });
      var type = String(node.type || node.protocol || '').toLowerCase();
      if (type && (node.server || node.address || node.host ||
          (node.settings && node.settings.servers))) {
        var cfg = endpointFromObject(node);
        if (cfg) collectEndpoint(cfg, endpoints, seen);
        else if (SCHEMES.indexOf(type === 'socks' ? 'socks5' : type) === -1) {
          unsupported[type] = true;
        }
      }
      Object.keys(node).forEach(function (k) {
        if (node[k] && typeof node[k] === 'object') visit(node[k], depth + 1);
      });
    };
    visit(data, 0);
    lists.forEach(function (list) {
      list.forEach(function (item) {
        var cfg = endpointFromObject(item);
        if (cfg) collectEndpoint(cfg, endpoints, seen);
        else {
          var t = String((item && (item.type || item.protocol)) || '')
            .toLowerCase();
          if (t) unsupported[t] = true;
        }
      });
    });
    return true;
  }

  function parseClashYaml(text, endpoints, unsupported, seen) {
    if (!/^\s*proxies\s*:/m.test(text)) return false;
    var blocks = text.split(/\n(?=\s*-\s)/);
    blocks.forEach(function (block) {
      var field = function (name) {
        var m = block.match(new RegExp(
          '^\\s*-?\\s*' + name + '\\s*:\\s*["\']?([^"\'\\n#]+)', 'm'));
        return m ? m[1].trim() : '';
      };
      var type = field('type').toLowerCase();
      if (!type) return;
      var cfg = endpointFromObject({
        type: type, server: field('server'), port: field('port'),
        username: field('username'), password: field('password')
      });
      if (cfg) collectEndpoint(cfg, endpoints, seen);
      else unsupported[type] = true;
    });
    return true;
  }

  function parseSubscriptionText(text) {
    var body = String(text || '').trim();
    var endpoints = [];
    var unsupported = {};
    var seen = {};
    if (!body) return { endpoints: endpoints, unsupportedSchemes: [] };
    if (body.charAt(0) === '{' || body.charAt(0) === '[') {
      if (parseSubscriptionJson(body, endpoints, unsupported, seen)) {
        return {
          endpoints: endpoints,
          unsupportedSchemes: Object.keys(unsupported)
        };
      }
    }
    if (parseClashYaml(body, endpoints, unsupported, seen) &&
        endpoints.length) {
      return {
        endpoints: endpoints,
        unsupportedSchemes: Object.keys(unsupported)
      };
    }
    if (body.indexOf('://') === -1) {
      var decoded = tryDecodeBase64(body);
      if (decoded) body = decoded;
    }
    body.split(/\r?\n/).forEach(function (line) {
      var item = line.trim();
      if (!item) return;
      if (item.indexOf('://') === -1) {
        var lineDecoded = tryDecodeBase64(item);
        if (lineDecoded) item = lineDecoded.trim();
        else return;
      }
      item.split(/\s+/).forEach(function (token) {
        if (token.indexOf('://') === -1) return;
        var parsed = parseEndpoint(token);
        if (parsed.ok) collectEndpoint(parsed.config, endpoints, seen);
        else {
          var m = token.match(/^([a-z][a-z0-9+.-]*):\/\//i);
          if (m) unsupported[m[1].toLowerCase()] = true;
        }
      });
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
    redactConfig: redactConfig,
    requiresAuth: requiresAuth,
    validateForBrowser: validateForBrowser,
    isUsableInBrowser: isUsableInBrowser,
    shouldAnswerAuthChallenge: shouldAnswerAuthChallenge,
    verifyIp: verifyIp
  };

  root.UmbrellaProxy = api;
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
})(typeof globalThis !== 'undefined' ? globalThis : this);
