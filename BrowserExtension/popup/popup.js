'use strict';

var api = typeof browser !== 'undefined' && browser.runtime &&
  browser.proxy ? browser : chrome;
var P = UmbrellaProxy;
var els = {};
['browserBadge', 'statusCard', 'statusText', 'statusNote', 'currentIp',
 'baselineIp', 'latency', 'lastTestAt', 'errorBox', 'infoBox', 'endpoint',
 'parseBtn', 'scheme', 'host', 'port', 'username', 'password',
 'rememberPassword', 'bypass', 'connectBtn', 'testBtn'
].forEach(function (id) { els[id] = document.getElementById(id); });

var currentState = null;
var saveTimer = null;

var ERROR_FA = {
  empty_endpoint: 'آدرس پروکسی خالی است.',
  invalid_endpoint: 'آدرس پروکسی معتبر نیست.',
  looks_like_subscription_url: 'این لینک اشتراک است؛ دکمه «دریافت از اشتراک» را بزنید.',
  missing_host: 'سرور (هاست) را وارد کنید.',
  invalid_host: 'سرور (هاست) معتبر نیست.',
  missing_port: 'پورت در آدرس نیست.',
  invalid_port: 'پورت باید عددی بین ۱ تا ۶۵۵۳۵ باشد.',
  invalid_scheme: 'نوع پروکسی معتبر نیست.',
  invalid_subscription_url: 'لینک اشتراک معتبر نیست.',
  subscription_no_browser_proxy:
    'در این اشتراک هیچ پروکسی SOCKS/HTTP پیدا نشد. مرورگر نمی‌تواند ' +
    'VLESS/Trojan/Shadowsocks را مستقیم اجرا کند؛ از پنل، خروجی SOCKS5 یا ' +
    'HTTP بگیرید و اینجا وارد کنید.',
  proxy_controlled_by_other:
    'تنظیم پروکسی مرورگر دست افزونه دیگری است یا قابل کنترل نیست؛ ' +
    'افزونه پروکسی دیگر را غیرفعال کنید.',
  proxy_setting_not_applied:
    'مرورگر تنظیم پروکسی را اعمال نکرد؛ اتصال برقرار نشد.',
  proxy_setting_not_cleared:
    'تنظیم پروکسی پاک نشد؛ از تنظیمات مرورگر بررسی کنید.',
  proxy_setting_lost:
    'تنظیم پروکسی قبلی در مرورگر پیدا نشد و دوباره اعمال نشد.'
};

function errorText(code) {
  code = String(code || 'unknown_error');
  if (ERROR_FA[code]) return ERROR_FA[code];
  if (code.indexOf('unsupported_scheme:') === 0) {
    return 'پروتکل «' + code.slice(19) +
      '» در مرورگر قابل اجرا نیست؛ فقط SOCKS5/SOCKS4/HTTP/HTTPS.';
  }
  if (code.indexOf('invalid_bypass:') === 0) {
    return 'دامنه بدون‌پروکسی معتبر نیست: ' + code.slice(15);
  }
  if (code.indexOf('applied_but_test_failed') === 0) {
    return 'تنظیم پروکسی اعمال شد، اما تست IP از داخل پروکسی موفق نبود (' +
      code.split(':').slice(1).join(':') +
      '). سرور/پورت/رمز را بررسی کنید؛ اگر مطمئنید پروکسی سالم است، ' +
      'ممکن است سرویس تست در دسترس نباشد.';
  }
  if (code.indexOf('subscription_fetch_failed') === 0) {
    return 'دریافت لینک اشتراک ناموفق بود: ' +
      code.split(':').slice(1).join(':');
  }
  if (code.indexOf('subscription_http_') === 0) {
    return 'سرور اشتراک پاسخ خطا داد: ' + code.slice(18);
  }
  if (code.indexOf('test_failed') === 0) {
    return 'تست اتصال ناموفق بود: ' + code.split(':').slice(1).join(':');
  }
  if (code.indexOf('proxy_error:') === 0) {
    return 'خطای پروکسی مرورگر: ' + code.slice(12);
  }
  return code;
}

function showError(errors) {
  if (!errors || !errors.length) { els.errorBox.hidden = true; return; }
  els.errorBox.textContent = errors.map(errorText).join(' ');
  els.errorBox.hidden = false;
}

function showInfo(text) {
  els.infoBox.textContent = text || '';
  els.infoBox.hidden = !text;
}

function send(msg) {
  return api.runtime.sendMessage(msg);
}

function readForm() {
  return {
    scheme: els.scheme.value,
    host: els.host.value.trim(),
    port: Number(els.port.value),
    username: els.username.value,
    password: els.password.value,
    rememberPassword: els.rememberPassword.checked,
    bypassList: P.parseBypassList(els.bypass.value)
  };
}

function fillForm(config) {
  if (!config) {
    els.bypass.value = P.DEFAULT_BYPASS.join('\n');
    return;
  }
  els.scheme.value = config.scheme || 'socks5';
  els.host.value = config.host || '';
  els.port.value = config.port || '';
  els.username.value = config.username || '';
  els.password.value = config.password || '';
  els.rememberPassword.checked = config.rememberPassword !== false;
  els.bypass.value = (config.bypassList || P.DEFAULT_BYPASS).join('\n');
}

function render(state) {
  currentState = state;
  els.browserBadge.textContent =
    state.browser === 'firefox' ? 'Firefox' : 'Chrome';
  var card = els.statusCard;
  card.className = 'card ' + (state.connected
    ? (state.verified ? 'status-on' : 'status-warn')
    : 'status-off');
  els.statusText.textContent = state.connected
    ? (state.verified ? 'متصل — با تست IP تأیید شد'
                      : 'پروکسی اعمال شده — تست IP تأیید نشده')
    : 'قطع';
  els.currentIp.textContent =
    state.lastTest && state.lastTest.ip ? state.lastTest.ip : '—';
  els.baselineIp.textContent = state.baselineIp || '—';
  els.latency.textContent = state.lastTest
    ? state.lastTest.latencyMs + ' ms' : '—';
  els.lastTestAt.textContent = state.lastTest
    ? new Date(state.lastTest.at).toLocaleTimeString('fa-IR') : '—';

  var note = '';
  if (state.connected && state.verified && state.baselineIp &&
      state.lastTest && state.lastTest.ip === state.baselineIp) {
    note = 'هشدار: IP بعد از اتصال با IP قبل یکی است؛ ممکن است خروجی ' +
      'پروکسی همان IP شما باشد یا ترافیک از پروکسی رد نشده باشد.';
  } else if (state.connected && !state.verified) {
    note = 'تنظیم پروکسی در مرورگر اعمال شده ولی تست IP موفق نبوده است؛ ' +
      '«تست IP و اتصال» را دوباره بزنید یا قطع کنید.';
  }
  els.statusNote.textContent = note;

  els.connectBtn.textContent = state.connected ? 'قطع اتصال' : 'اتصال';
  els.connectBtn.classList.toggle('disconnect', !!state.connected);
  if (state.lastError && !state.connected) showError([state.lastError]);
  else if (state.lastError && !state.verified) showError([state.lastError]);
  else showError(null);
}

function setBusy(busy, label) {
  els.connectBtn.disabled = busy;
  els.testBtn.disabled = busy;
  els.parseBtn.disabled = busy;
  if (busy && label) els.statusText.textContent = label;
}

function refresh() {
  return send({ type: 'getState' }).then(function (state) {
    fillForm(state.config);
    render(state);
  }).catch(function (err) { showError([String(err && err.message || err)]); });
}

els.connectBtn.addEventListener('click', function () {
  showInfo('');
  if (currentState && currentState.connected) {
    setBusy(true, 'در حال قطع…');
    send({ type: 'disconnect' }).then(function (state) {
      render(state);
      if (!state.ok) showError(state.errors);
    }).catch(function (err) {
      showError([String(err && err.message || err)]);
    }).finally(function () { setBusy(false); });
    return;
  }
  var config = readForm();
  var normalized = P.normalizeConfig(config);
  if (!normalized.ok) { showError(normalized.errors); return; }
  setBusy(true, 'در حال اتصال و تست IP…');
  send({ type: 'connect', config: normalized.config }).then(function (state) {
    render(state);
    if (!state.ok) showError(state.errors);
    else if (state.verified) showInfo('اتصال برقرار و با تست IP تأیید شد.');
  }).catch(function (err) {
    showError([String(err && err.message || err)]);
  }).finally(function () { setBusy(false); });
});

els.testBtn.addEventListener('click', function () {
  showInfo('');
  setBusy(true, 'در حال تست…');
  send({ type: 'test' }).then(function (state) {
    render(state);
    if (!state.ok) showError(state.errors);
    else showInfo('تست موفق بود؛ IP فعلی: ' + state.lastTest.ip);
  }).catch(function (err) {
    showError([String(err && err.message || err)]);
  }).finally(function () { setBusy(false); });
});

els.parseBtn.addEventListener('click', function () {
  showInfo('');
  var text = els.endpoint.value.trim();
  var parsed = P.parseEndpoint(text);
  if (parsed.ok) {
    fillForm(Object.assign({}, parsed.config, {
      bypassList: P.parseBypassList(els.bypass.value),
      rememberPassword: els.rememberPassword.checked
    }));
    showError(null);
    showInfo('آدرس پروکسی تجزیه و در فرم پر شد؛ حالا «اتصال» را بزنید.');
    scheduleSave();
    return;
  }
  var isSubscription = parsed.errors.indexOf('looks_like_subscription_url') !== -1;
  if (!isSubscription) { showError(parsed.errors); return; }
  setBusy(true, 'در حال دریافت اشتراک…');
  send({ type: 'fetchSubscription', url: text }).then(function (result) {
    if (!result.ok) {
      var extra = result.unsupportedSchemes && result.unsupportedSchemes.length
        ? ' پروتکل‌های داخل اشتراک: ' + result.unsupportedSchemes.join('، ')
        : '';
      els.errorBox.textContent =
        result.errors.map(errorText).join(' ') + extra;
      els.errorBox.hidden = false;
      return;
    }
    var first = result.endpoints[0];
    fillForm(Object.assign({}, first, {
      bypassList: P.parseBypassList(els.bypass.value),
      rememberPassword: els.rememberPassword.checked
    }));
    showError(null);
    showInfo('از اشتراک ' + result.endpoints.length +
      ' پروکسی قابل‌استفاده در مرورگر پیدا شد؛ اولی در فرم پر شد. ' +
      'حالا «اتصال» را بزنید.');
    scheduleSave();
  }).catch(function (err) {
    showError([String(err && err.message || err)]);
  }).finally(function () { setBusy(false); });
});

function scheduleSave() {
  clearTimeout(saveTimer);
  saveTimer = setTimeout(function () {
    var normalized = P.normalizeConfig(readForm());
    if (normalized.ok) send({ type: 'saveConfig', config: normalized.config });
  }, 500);
}

['scheme', 'host', 'port', 'username', 'password', 'rememberPassword',
 'bypass'].forEach(function (id) {
  els[id].addEventListener('input', scheduleSave);
  els[id].addEventListener('change', scheduleSave);
});

refresh();
