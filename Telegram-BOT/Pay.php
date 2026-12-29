<?php
declare(strict_types=1);

if (PHP_VERSION_ID < 80200) {
error_log('[Umbrella-Bot][PHP-Version] PHP >= 8.2 is required but the server runs PHP ' . PHP_VERSION . ' in ' . basename(__FILE__) . '. Set the domain PHP version to 8.2 or newer (cPanel MultiPHP Manager).');
http_response_code(503);
header('Content-Type: text/plain; charset=UTF-8');
echo 'برای اجرای این بخش نسخه ۸.۲ یا جدیدتر پی اچ پی لازم است.';
exit;
}

@ini_set('default_charset', 'UTF-8');
if (function_exists('mb_internal_encoding')) {
mb_internal_encoding('UTF-8');
}

require_once __DIR__ . '/Core/Payment/ZarinPal.php';
$Page_Style = <<<'CSS'

@font-face{font-family:Vazirmatn;src:url('Resources/Fonts/Vazirmatn-Regular.ttf') format('truetype');font-style:normal;font-weight:400;font-display:swap}
@font-face{font-family:Vazirmatn;src:url('Resources/Fonts/Vazirmatn-Bold.ttf') format('truetype');font-style:normal;font-weight:700;font-display:swap}
@font-face{font-family:Vazirmatn;src:url('Resources/Fonts/Vazirmatn-ExtraBold.ttf') format('truetype');font-style:normal;font-weight:800;font-display:swap}
:root{color-scheme:dark;--bg:#07080B;--surface:#12141B;--surface-high:#1A1D26;--border:#272B37;--text:#F3F5F9;--muted:#9AA2B4;--primary:#E11D2E;--primary-deep:#8E0E1B;--ok:#22C55E;--err:#FF6B6B;--shadow:rgba(0,0,0,.55);--glow:rgba(225,29,46,.14)}
@media(prefers-color-scheme:light){:root{color-scheme:light;--bg:#F5F6FA;--surface:#FFFFFF;--surface-high:#F0F2F8;--border:#E1E5EF;--text:#10131C;--muted:#5B6478;--primary:#D21027;--primary-deep:#9B0C1D;--ok:#15803D;--err:#DC2626;--shadow:rgba(16,19,28,.14);--glow:rgba(210,16,39,.09)}}
*{box-sizing:border-box}
html{-webkit-text-size-adjust:100%;scrollbar-gutter:stable}
body{margin:0;min-height:100vh;min-height:100svh;display:flex;align-items:center;justify-content:center;padding:max(24px,env(safe-area-inset-top)) max(16px,env(safe-area-inset-right)) max(24px,env(safe-area-inset-bottom)) max(16px,env(safe-area-inset-left));font-family:Vazirmatn,Tahoma,"Segoe UI",system-ui,sans-serif;line-height:1.85;background:var(--bg);color:var(--text);text-align:center;overflow-x:hidden;-webkit-font-smoothing:antialiased}
body::before{content:"";position:fixed;inset:0;pointer-events:none;background:radial-gradient(44% 42% at 18% 14%,var(--glow),transparent 64%)}
.card{position:relative;width:100%;max-width:472px;min-width:0;padding:38px 28px 28px;overflow:hidden;border:1px solid var(--border);border-radius:24px;background:var(--surface);box-shadow:0 24px 68px -28px var(--shadow)}
.card::before{content:"";position:absolute;inset:0 18% auto;height:2px;background:linear-gradient(90deg,transparent,var(--primary),transparent)}
.logo{width:82px;height:82px;margin:0 auto 20px;display:grid;place-items:center;border-radius:20px;background:var(--surface-high);border:1px solid var(--border)}
.logo img{display:block;width:70px;height:70px;max-width:100%;object-fit:contain;border-radius:16px}
h1{margin:0 0 10px;font-size:clamp(1.1875rem,1rem + 1.2vw,1.4375rem);font-weight:800;letter-spacing:-.2px;line-height:1.45;overflow-wrap:anywhere}
p{margin:0;color:var(--muted);font-size:clamp(.84375rem,.8rem + .45vw,.9375rem);overflow-wrap:anywhere}
.ring,.bad{width:66px;height:66px;margin:0 auto 22px}
.ring{position:relative}
.ring::before{content:"";position:absolute;inset:0;border-radius:50%;background:conic-gradient(from 0deg,transparent 0 55%,var(--primary-deep) 74%,var(--primary) 100%);-webkit-mask:radial-gradient(farthest-side,transparent calc(100% - 6px),#000 0);mask:radial-gradient(farthest-side,transparent calc(100% - 6px),#000 0);animation:spin 1s linear infinite}
@keyframes spin{to{transform:rotate(360deg)}}
.steps{list-style:none;margin:26px 0 4px;padding:16px 18px;display:grid;gap:12px;border:1px solid var(--border);border-radius:16px;background:var(--surface-high);text-align:right}
.steps li{position:relative;padding-right:26px;font-size:14px;color:var(--muted);overflow-wrap:anywhere;transition:color .3s}
.steps li::before{content:"";position:absolute;right:0;top:.75em;width:9px;height:9px;border-radius:50%;background:var(--muted);opacity:.52;transition:.3s}
.steps li.on{color:var(--text)}
.steps li.on::before{background:var(--primary);opacity:1;box-shadow:0 0 0 4px var(--glow)}
.cta{position:relative;display:flex;align-items:center;justify-content:center;min-height:56px;margin-top:24px;padding:12px 24px;border:1px solid transparent;border-radius:14px;font:inherit;font-weight:800;font-size:16px;color:#fff;background:linear-gradient(135deg,var(--primary),var(--primary-deep));text-decoration:none;cursor:pointer;overflow:hidden;box-shadow:0 12px 28px var(--glow);transition:transform .18s ease,filter .18s ease}
.cta::after{content:"";position:absolute;inset:0;transform:translateX(-120%);background:linear-gradient(90deg,transparent,rgba(255,255,255,.25),transparent);animation:sheen 2.8s ease-in-out infinite}
@keyframes sheen{to{transform:translateX(120%)}}
.cta:hover{filter:brightness(1.06)}
.cta:active{transform:scale(.985)}
.cta:focus-visible,.back:focus-visible{outline:3px solid var(--primary);outline-offset:3px}
.count{margin-top:16px;font-size:13px;color:var(--muted);font-variant-numeric:tabular-nums}
.count b{color:var(--text);font-weight:800}
.note{margin-top:18px;font-size:12.5px}
.back{display:inline-flex;align-items:center;justify-content:center;min-height:48px;margin-top:4px;padding:8px 16px;color:var(--primary);text-decoration:none;font-size:13.5px;font-weight:700;border-radius:12px}
.back:hover{text-decoration:underline}
.bad{display:grid;place-items:center;border-radius:50%;background:var(--surface-high);border:1px solid var(--err);color:var(--err);font-size:32px;font-weight:800;line-height:1}
.err-t{color:var(--err)}
.foot{margin-top:26px;padding-top:18px;border-top:1px solid var(--border);display:flex;flex-wrap:wrap;align-items:center;justify-content:center;gap:9px;font-size:12.5px;color:var(--muted)}
.dot{width:7px;height:7px;flex-shrink:0;border-radius:50%;background:var(--ok);box-shadow:0 0 0 4px var(--surface-high)}
.dot.err{background:var(--err)}
@media(max-width:480px){body{padding:max(18px,env(safe-area-inset-top)) max(12px,env(safe-area-inset-right)) max(18px,env(safe-area-inset-bottom)) max(12px,env(safe-area-inset-left))}.card{padding:30px 20px 24px;border-radius:20px}.steps{padding:14px 15px}}
@media(max-height:560px){.card{padding:22px 22px 18px}.logo{width:58px;height:58px;margin-bottom:12px;border-radius:16px}.logo img{width:48px;height:48px}.ring,.bad{width:46px;height:46px;margin-bottom:12px}.steps{margin-top:16px}.cta{margin-top:16px}.foot{margin-top:16px}}
@media(prefers-reduced-motion:reduce){*,*::before,*::after{scroll-behavior:auto!important;animation-duration:.01ms!important;animation-iteration-count:1!important;transition-duration:.01ms!important}}
CSS;

$Page_Head = '<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">'
. '<meta name="theme-color" media="(prefers-color-scheme: dark)" content="#07080B">'
. '<meta name="theme-color" media="(prefers-color-scheme: light)" content="#F5F6FA">';

$Page_Script = <<<'JS'
(function(){
var box=document.getElementById('countdown');
var left=parseInt(box.dataset.sec||'0',10);
var step=0;
var fa=['۰','۱','۲','۳','۴','۵','۶','۷','۸','۹'];
function fa_num(n){return String(n).split('').map(function(c){return fa[+c]||c;}).join('');}
function paint(){
var items=document.querySelectorAll('.steps li');
for(var k=0;k<items.length;k++){items[k].classList.toggle('on',k<=step);}
box.innerHTML='تا انتقال خودکار: <b>'+fa_num(left)+'</b> ثانیه';
}

function go(){location.replace(document.getElementById('go').href);}
var timer=setInterval(function(){
if(left<=0){clearInterval(timer);go();return;}
paint();
left--;step++;
},1000);
paint();
setTimeout(function(){clearInterval(timer);go();},(left+1)*1000);
})();
JS;

$Authority = is_string($_GET['a'] ?? null) ? $_GET['a'] : '';

if (!Zarinpal::validAuthority($Authority) || !Zarinpal::isConfigured()) {
http_response_code(400);
header('Content-Type: text/html; charset=UTF-8');
header('X-Robots-Tag: noindex, nofollow');
header('X-Content-Type-Options: nosniff');
header('Cache-Control: no-store');
echo '<!DOCTYPE html><html lang="fa" dir="rtl"><head>' . $Page_Head
. '<title>تراکنش نامعتبر است | آمبرلا</title>'
. '<style>' . $Page_Style . '</style>'
. '</head><body><main class="card">'
. '<div class="logo"><img src="Logo.png" alt="لوگوی آمبرلا" width="70" height="70"></div>'
. '<div class="bad" role="img" aria-label="خطا">!</div>'
. '<h1 class="err-t">تراکنش نامعتبر است</h1>'
. '<p>این لینک پرداخت معتبر نیست یا منقضی شده است.</p>'
. '<p class="note">لطفاً دوباره از داخل ربات اقدام به پرداخت کنید.</p>'
. '<div class="foot"><span class="dot err"></span><span>سرور آمبرلا</span></div>'
. '</main></body></html>';
exit;
}

$Target = Zarinpal::startPayUrl($Authority);
header('Referrer-Policy: strict-origin-when-cross-origin');
header('X-Content-Type-Options: nosniff');
header("Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src 'self'; font-src 'self'; base-uri 'none'; form-action 'none'");
header('Content-Type: text/html; charset=UTF-8');
header('X-Robots-Tag: noindex, nofollow');
header('Cache-Control: no-store, no-cache, must-revalidate');
$Safe_Target = htmlspecialchars($Target, ENT_QUOTES, 'UTF-8');

echo '<!DOCTYPE html>'
. '<html lang="fa" dir="rtl">'
. '<head>'
. $Page_Head
. '<meta name="referrer" content="strict-origin-when-cross-origin">'
. '<title>در حال انتقال به درگاه پرداخت</title>'
. '<style>' . $Page_Style . '</style>'
. '</head><body>'
. '<main class="card">'
. '<div class="logo"><img src="Logo.png" alt="لوگوی آمبرلا" width="70" height="70"></div>'
. '<div class="ring" aria-hidden="true"></div>'
. '<h1>در حال انتقال به درگاه پرداخت</h1>'
. '<p>در حال اتصال به درگاه امن زرین پال…</p>'
. '<ul class="steps" aria-label="مراحل پرداخت"><li>بررسی اطلاعات تراکنش</li><li>اتصال به درگاه پرداخت</li><li>ثبت پرداخت و بازگشت</li></ul>'
. '<a class="cta" id="go" href="' . $Safe_Target . '">ادامه پرداخت</a>'
. '<div class="count" id="countdown" data-sec="5">انتقال خودکار تا ۵ ثانیه دیگر…</div>'
. '<p class="note">اگر به صورت خودکار منتقل نشدید، روی دکمه بالا کلیک کنید.</p>'
. '<a class="back" href="' . $Safe_Target . '">انتقال فوری به درگاه</a>'
. '<div class="foot"><span class="dot"></span><span>پرداخت امن از طریق زرین پال</span></div>'
. '</main>'
. '<script>' . $Page_Script . '</script>'
. '</body></html>';
?>