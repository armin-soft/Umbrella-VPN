'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const P = require('../lib/proxy-config.js');

test('parseEndpoint: socks5 with auth', () => {
  const r = P.parseEndpoint('socks5://user:p%40ss@proxy.example.com:1080');
  assert.equal(r.ok, true);
  assert.equal(r.config.scheme, 'socks5');
  assert.equal(r.config.host, 'proxy.example.com');
  assert.equal(r.config.port, 1080);
  assert.equal(r.config.username, 'user');
  assert.equal(r.config.password, 'p@ss');
});

test('parseEndpoint: bare host:port defaults to socks5', () => {
  const r = P.parseEndpoint('1.2.3.4:7890');
  assert.equal(r.ok, true);
  assert.equal(r.config.scheme, 'socks5');
  assert.equal(r.config.host, '1.2.3.4');
});

test('parseEndpoint: http proxy and ipv6 host', () => {
  assert.equal(P.parseEndpoint('http://h.example.com:8080').config.scheme, 'http');
  const v6 = P.parseEndpoint('socks5://[2001:db8::1]:1080');
  assert.equal(v6.ok, true);
  assert.equal(v6.config.host, '2001:db8::1');
});

test('parseEndpoint: subscription URL is not a proxy', () => {
  const r = P.parseEndpoint('https://panel.example.com/sub/abc123?x=1');
  assert.equal(r.ok, false);
  assert.deepEqual(r.errors, ['looks_like_subscription_url']);
});

test('parseEndpoint: unsupported protocols rejected honestly', () => {
  for (const uri of ['vless://id@h.example.com:443', 'trojan://p@h:443',
                     'ss://abc@h:8388']) {
    const r = P.parseEndpoint(uri);
    assert.equal(r.ok, false, uri);
    assert.match(r.errors[0], /^unsupported_scheme:/);
  }
});

test('parseEndpoint: missing port / bad port / bad host', () => {
  assert.deepEqual(P.parseEndpoint('socks5://h.example.com').errors,
    ['missing_port']);
  assert.equal(P.parseEndpoint('socks5://h.example.com:99999').ok, false);
  assert.equal(P.parseEndpoint('socks5://bad host:1080').ok, false);
  assert.equal(P.parseEndpoint('').ok, false);
});

test('normalizeConfig: validation errors', () => {
  assert.equal(P.normalizeConfig({ scheme: 'socks5', host: '', port: 1080 })
    .errors.includes('missing_host'), true);
  assert.equal(P.normalizeConfig({ scheme: 'socks5', host: 'a.com', port: 0 })
    .errors.includes('invalid_port'), true);
  assert.equal(P.normalizeConfig({ scheme: 'wireguard', host: 'a.com', port: 1 })
    .errors.includes('invalid_scheme'), true);
  assert.equal(P.normalizeConfig({
    scheme: 'socks5', host: 'a.com', port: 1080, bypassList: ['bad host!']
  }).ok, false);
});

test('parseBypassList: dedup, urls, ports, ipv6 loopback kept', () => {
  assert.deepEqual(
    P.parseBypassList('Example.com\nexample.com, https://foo.ir:443/x\n::1'),
    ['example.com', 'foo.ir', '::1']);
});

test('shouldBypass: exact, subdomain, wildcard, non-match', () => {
  const list = ['example.com', '*.bank.ir', 'localhost'];
  assert.equal(P.shouldBypass('example.com', list), true);
  assert.equal(P.shouldBypass('www.example.com', list), true);
  assert.equal(P.shouldBypass('notexample.com', list), false);
  assert.equal(P.shouldBypass('pay.bank.ir', list), true);
  assert.equal(P.shouldBypass('bank.ir', list), false);
  assert.equal(P.shouldBypass('localhost', list), true);
  assert.equal(P.shouldBypass('google.com', list), false);
});

test('buildPacScript: scheme tokens', () => {
  const base = { host: 'p.example.com', port: 1080, bypassList: [] };
  assert.match(P.buildPacScript({ ...base, scheme: 'socks5' }),
    /"SOCKS5 p\.example\.com:1080"/);
  assert.match(P.buildPacScript({ ...base, scheme: 'socks4' }),
    /"SOCKS p\.example\.com:1080"/);
  assert.match(P.buildPacScript({ ...base, scheme: 'http' }),
    /"PROXY p\.example\.com:1080"/);
  assert.match(P.buildPacScript({ ...base, scheme: 'https' }),
    /"HTTPS p\.example\.com:1080"/);
});

test('buildPacScript: bypass logic actually routes DIRECT', () => {
  const pac = P.buildPacScript({
    scheme: 'socks5', host: 'p.example.com', port: 1080,
    bypassList: ['example.com', '*.bank.ir']
  });
  const findProxy = new Function(pac + '; return FindProxyForURL;')();
  assert.equal(findProxy('https://example.com/', 'example.com'), 'DIRECT');
  assert.equal(findProxy('https://www.example.com/', 'www.example.com'), 'DIRECT');
  assert.equal(findProxy('https://pay.bank.ir/', 'pay.bank.ir'), 'DIRECT');
  assert.equal(findProxy('https://google.com/', 'google.com'),
    'SOCKS5 p.example.com:1080');
});

test('buildPacScript: hostile bypass pattern cannot break out of string', () => {
  const pac = P.buildPacScript({
    scheme: 'socks5', host: 'p.example.com', port: 1080,
    bypassList: ['x"; return "DIRECT"; //']
  });
  const findProxy = new Function(pac + '; return FindProxyForURL;')();
  assert.equal(findProxy('https://google.com/', 'google.com'),
    'SOCKS5 p.example.com:1080');
});

test('chromeProxyValue: mandatory pac_script', () => {
  const v = P.chromeProxyValue({
    scheme: 'http', host: 'p.example.com', port: 8080, bypassList: []
  });
  assert.equal(v.mode, 'pac_script');
  assert.equal(v.pacScript.mandatory, true);
  assert.match(v.pacScript.data, /FindProxyForURL/);
});

test('firefoxProxyInfo: socks auth + proxyDNS, bypass direct', () => {
  const config = {
    scheme: 'socks5', host: 'p.example.com', port: 1080,
    username: 'u', password: 'pw', bypassList: ['example.com']
  };
  assert.deepEqual(P.firefoxProxyInfo(config, 'https://google.com/'), {
    type: 'socks', host: 'p.example.com', port: 1080,
    proxyDNS: true, username: 'u', password: 'pw'
  });
  assert.deepEqual(P.firefoxProxyInfo(config, 'https://www.example.com/'),
    { type: 'direct' });
  const http = P.firefoxProxyInfo(
    { ...config, scheme: 'http', username: '', password: '' },
    'https://google.com/');
  assert.equal(http.type, 'http');
  assert.equal(http.proxyDNS, false);
  assert.equal('username' in http, false);
});

test('parseSubscriptionText: plain list with mixed protocols', () => {
  const r = P.parseSubscriptionText([
    'vless://id@a.example.com:443#x',
    'socks5://u:p@b.example.com:1080',
    'trojan://p@c.example.com:443'
  ].join('\n'));
  assert.equal(r.endpoints.length, 1);
  assert.equal(r.endpoints[0].host, 'b.example.com');
  assert.deepEqual(r.unsupportedSchemes.sort(), ['trojan', 'vless']);
});

test('parseSubscriptionText: base64 subscription body', () => {
  const body = Buffer.from(
    'http://u:p@h.example.com:8080\nvless://id@a.example.com:443'
  ).toString('base64');
  const r = P.parseSubscriptionText(body);
  assert.equal(r.endpoints.length, 1);
  assert.equal(r.endpoints[0].scheme, 'http');
});

test('parseSubscriptionText: vless-only gives zero endpoints', () => {
  const r = P.parseSubscriptionText('vless://id@a.example.com:443#x');
  assert.equal(r.endpoints.length, 0);
  assert.deepEqual(r.unsupportedSchemes, ['vless']);
});

test('redactConfig hides password', () => {
  const r = P.redactConfig({ host: 'a.com', password: 'secret' });
  assert.notEqual(r.password, 'secret');
});
