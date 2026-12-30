'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.join(__dirname, '..');

function loadManifest(name) {
  return JSON.parse(fs.readFileSync(path.join(root, name), 'utf8'));
}

function assertFile(rel) {
  assert.equal(fs.existsSync(path.join(root, rel)), true, rel + ' exists');
}

for (const target of ['chrome', 'firefox']) {
  test(`manifest.${target}.json is valid MV3 with real files`, () => {
    const m = loadManifest(`manifest.${target}.json`);
    assert.equal(m.manifest_version, 3);
    assert.ok(m.name && m.version && m.description);
    assert.match(m.version, /^\d+\.\d+\.\d+$/);
    assert.equal(m.action.default_popup, 'popup/popup.html');
    assertFile(m.action.default_popup);
    for (const size of ['16', '32', '48', '128']) {
      assertFile(m.icons[size]);
      assertFile(m.action.default_icon[size]);
      const buf = fs.readFileSync(path.join(root, m.icons[size]));
      assert.equal(buf.subarray(1, 4).toString(), 'PNG');
      assert.equal(buf.readUInt32BE(16), Number(size), 'icon width ' + size);
      assert.equal(buf.readUInt32BE(20), Number(size), 'icon height ' + size);
    }
    assert.ok(m.permissions.includes('proxy'));
    assert.ok(m.permissions.includes('storage'));
    assert.deepEqual(m.host_permissions, ['<all_urls>']);
    assert.equal(m.permissions.includes('<all_urls>'), false);
  });
}

test('chrome manifest: service worker + auth provider permission', () => {
  const m = loadManifest('manifest.chrome.json');
  assert.equal(m.background.service_worker, 'background.js');
  assertFile(m.background.service_worker);
  assert.ok(m.permissions.includes('webRequest'));
  assert.ok(m.permissions.includes('webRequestAuthProvider'));
});

test('firefox manifest: background scripts + gecko id', () => {
  const m = loadManifest('manifest.firefox.json');
  assert.deepEqual(m.background.scripts,
    ['lib/proxy-config.js', 'background.js']);
  m.background.scripts.forEach(assertFile);
  assert.ok(m.browser_specific_settings.gecko.id.includes('@'));
  assert.ok(m.browser_specific_settings.gecko.strict_min_version);
});

test('popup is Persian RTL with no inline scripts', () => {
  const html = fs.readFileSync(path.join(root, 'popup/popup.html'), 'utf8');
  assert.match(html, /lang="fa" dir="rtl"/);
  assert.doesNotMatch(html, /<script(?![^>]*\bsrc=)/);
  assertFile('popup/popup.js');
  assertFile('popup/popup.css');
  assertFile('lib/proxy-config.js');
});

test('versions agree across manifests and package.json', () => {
  const pkg = JSON.parse(
    fs.readFileSync(path.join(root, 'package.json'), 'utf8'));
  assert.equal(loadManifest('manifest.chrome.json').version, pkg.version);
  assert.equal(loadManifest('manifest.firefox.json').version, pkg.version);
});
