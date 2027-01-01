<?php
declare(strict_types=1);

require_once __DIR__ . '/../Database/Database.php';
require_once __DIR__ . '/../Database/Schema-App.php';
require_once __DIR__ . '/../Server/Umbrella-Panel.php';
require_once __DIR__ . '/App-Device-Limit.php';
require_once __DIR__ . '/Account-Revocation.php';
require_once __DIR__ . '/App-Two-Step.php';
require_once __DIR__ . '/App-Secret.php';
require_once __DIR__ . '/App-Bot-Link.php';
require_once __DIR__ . '/../Telegram/Bot-Identity.php';
require_once __DIR__ . '/../SMS/IPPanel.php';
require_once __DIR__ . '/../Telegram/Telegram.php';
require_once __DIR__ . '/../Storage/Repository.php';
require_once __DIR__ . '/../Support/Bot-Config.php';
require_once __DIR__ . '/../Support/Helper.php';
require_once __DIR__ . '/../../Bot/Context.php';
require_once __DIR__ . '/../../Bot/Channel-Membership.php';
require_once __DIR__ . '/../../Bot/Subscription.php';
require_once __DIR__ . '/../Payment/ZarinPal.php';
require_once __DIR__ . '/App-Filter.php';
require_once __DIR__ . '/App-Bypass.php';
require_once __DIR__ . '/App-User-Settings.php';
require_once __DIR__ . '/System-Notifications.php';
require_once __DIR__ . '/../Commerce/Commerce.php';
require_once dirname(__DIR__, 2) . '/Config/Environment.php';

final class AppGateway {
private const JSON_FLAGS = JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_INVALID_UTF8_SUBSTITUTE;
private const FREE_PLAN_GB = 3;
private const FREE_PLAN_DAYS = 1;
private const MAX_ACTIVITY_BYTES_PER_ITEM = 26843545600;
private const MAX_ACTIVITY_HITS_PER_ITEM = 10000;
private const ACTIVITY_BATCHES_PER_MINUTE = 6;
private function __construct() {
}

public static function handle(string $Path): void {
header('Content-Type: application/json; charset=UTF-8');
header('Cache-Control: no-store');

try {
AppSchema::ensureInstalled();
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway-Schema] ' . $Error->getMessage());
}

$Route = trim($Path, '/');

if ($Route !== 'app/diag' && $Route !== 'transparency') {
try {
Database::getInstance()->fetch('SELECT 1 AS ok');
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway] database: ' . $Error->getMessage());
self::fail(503, 'db_unavailable', 'مشکل پایگاه دادهٔ سرور؛ کمی بعد دوباره تلاش کنید.');
}
}

$Method = strtoupper((string)($_SERVER['REQUEST_METHOD'] ?? 'GET'));
$Post_Only = [
'auth/start', 'auth/verify', 'auth/cancel', 'auth/resend', 'auth/signout', 'auth/device',
'account/nightly-report', 'account/bot-link',
'filter/save', 'filter/get', 'bypass/save', 'user-settings/save', 'user-settings/get',
'subscription/claim', 'subscription/fetch', 'subscription/purchase', 'subscription/quote',
'wallet/topup', 'wallet/verify', 'wallet/cancel',
'commerce/discount/validate', 'commerce/referral/apply', 'commerce/gift/purchase',
'commerce/gift/redeem', 'commerce/family/add', 'commerce/family/remove',
'commerce/card/submit', 'commerce/port/request',
'account/2fa/enroll', 'account/2fa/confirm', 'account/2fa/disable',
'admin/discounts/create', 'admin/card/review', 'admin/port/review',
'app/activity', 'app/support-report', 'app/connect-diagnostic', 'app/security-alert',
];
if (in_array($Route, $Post_Only, true) && $Method !== 'POST') {
self::fail(405, 'method_not_allowed', 'این درخواست فقط با POST انجام می شود.');
}

try {
if ($Route === 'auth/start') { self::start(self::body()); return; }
if ($Route === 'auth/verify') { self::verify(self::body()); return; }
if ($Route === 'auth/status') { self::status(); return; }
if ($Route === 'auth/cancel') { self::cancelSignIn(self::body()); return; }
if ($Route === 'auth/session') { self::session(); return; }
if ($Route === 'auth/resend') { self::resend(self::body()); return; }
if ($Route === 'auth/signout') { self::signOut(self::body()); return; }
if ($Route === 'auth/device') { self::heartbeat(self::body()); return; }
if ($Route === 'account/refresh') { self::refreshAccount(); return; }
if ($Route === 'account/nightly-report') { self::updateNightlyReport(self::body()); return; }
if ($Route === 'account/bot-link') { self::botMembershipLink(self::body()); return; }
if ($Route === 'account/bot-link-status') { self::botMembershipStatus(); return; }
if ($Route === 'filter/save') { self::saveFilter(self::body()); return; }
if ($Route === 'filter/get') { self::getFilter(self::body()); return; }
if ($Route === 'bypass/save') { self::saveBypass(self::body()); return; }
if ($Route === 'user-settings/save') { self::saveUserSettings(self::body()); return; }
if ($Route === 'user-settings/get') { self::getUserSettings(self::body()); return; }
if ($Route === 'subscription/offers') { self::subscriptionOffers(); return; }
if ($Route === 'subscription/claim') { self::claimSubscription(self::body()); return; }
if ($Route === 'subscription/fetch') { self::fetchSubscription(self::body()); return; }
if ($Route === 'subscription/plans') { self::subscriptionPlans(); return; }
if ($Route === 'subscription/purchase') { self::purchaseSubscription(self::body()); return; }
if ($Route === 'wallet/status') { self::walletStatus(); return; }
if ($Route === 'wallet/topup') { self::walletTopup(self::body()); return; }
if ($Route === 'wallet/verify') { self::walletVerify(self::body()); return; }
if ($Route === 'wallet/cancel') { self::walletCancel(self::body()); return; }
if ($Route === 'app/notifications') { self::notifications(); return; }
if ($Route === 'app/activity') { self::recordActivityRoute(self::body()); return; }
if ($Route === 'app/support-report') { self::supportReport(self::body()); return; }
if ($Route === 'app/connect-diagnostic') { self::connectDiagnostic(self::body()); return; }
if ($Route === 'app/announcement') { self::announcement(); return; }
if ($Route === 'app/promo-image') { self::promoImage(); return; }
if ($Route === 'app/security-alert') { self::securityAlert(self::body()); return; }
if ($Route === 'app/ping') { self::ping(); return; }
if ($Route === 'app/diag') { self::diag(); return; }
if ($Route === 'transparency' || $Route === 'commerce/transparency') { self::transparency(); return; }
if ($Route === 'server/load') { self::serverLoad(); return; }
if ($Route === 'subscription/quote') { self::subscriptionQuote(self::body()); return; }
if ($Route === 'subscription/renewal-offer') { self::renewalOffer(); return; }
if ($Route === 'commerce/campaigns') { self::commerceCampaigns(); return; }
if ($Route === 'commerce/discount/validate') { self::commerceDiscountValidate(self::body()); return; }
if ($Route === 'commerce/referral') { self::commerceReferral(); return; }
if ($Route === 'commerce/referral/apply') { self::commerceReferralApply(self::body()); return; }
if ($Route === 'commerce/loyalty') { self::commerceLoyalty(); return; }
if ($Route === 'commerce/invoices') { self::commerceInvoices(); return; }
if ($Route === 'commerce/gifts') { self::commerceGifts(); return; }
if ($Route === 'commerce/gift/purchase') { self::commerceGiftPurchase(self::body()); return; }
if ($Route === 'commerce/gift/redeem') { self::commerceGiftRedeem(self::body()); return; }
if ($Route === 'commerce/family') { self::commerceFamily(); return; }
if ($Route === 'commerce/family/add') { self::commerceFamilyAdd(self::body()); return; }
if ($Route === 'commerce/family/remove') { self::commerceFamilyRemove(self::body()); return; }
if ($Route === 'commerce/card/info') { self::commerceCardInfo(); return; }
if ($Route === 'commerce/card/submit') { self::commerceCardSubmit(self::body()); return; }
if ($Route === 'commerce/card-payments') { self::commerceCardList(); return; }
if ($Route === 'commerce/port/request') { self::commercePortRequest(self::body()); return; }
if ($Route === 'commerce/port-requests') { self::commercePortList(); return; }
if ($Route === 'account/2fa/status') { self::twoFactorStatus(); return; }
if ($Route === 'account/2fa/enroll') { self::twoFactorEnroll(self::body()); return; }
if ($Route === 'account/2fa/confirm') { self::twoFactorConfirm(self::body()); return; }
if ($Route === 'account/2fa/disable') { self::twoFactorDisable(self::body()); return; }
if ($Route === 'admin/sales-stats') { self::adminSalesStats(); return; }
if ($Route === 'admin/discounts') { self::adminDiscounts(); return; }
if ($Route === 'admin/discounts/create') { self::adminDiscountCreate(self::body()); return; }
if ($Route === 'admin/card-payments') { self::adminCardPayments(); return; }
if ($Route === 'admin/card/review') { self::adminCardReview(self::body()); return; }
if ($Route === 'admin/port-requests') { self::adminPortRequests(); return; }
if ($Route === 'admin/port/review') { self::adminPortReview(self::body()); return; }

self::fail(404, 'not_found', 'unknown route: ' . $Route);
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway] ' . $Route . ': ' . $Error->getMessage()
. ' @ ' . basename($Error->getFile()) . ':' . $Error->getLine());
self::fail(500, 'gateway_error', 'internal error');
}
}

private static function start(array $Body): void {
$Phone = \Helper::normalizePhone((string)($Body['phone'] ?? ''));
$First = trim((string)(preg_replace('/\s+/u', ' ', \Helper::stripZwnj((string)($Body['first_name'] ?? ''))) ?? ''));
$Last = trim((string)(preg_replace('/\s+/u', ' ', \Helper::stripZwnj((string)($Body['last_name'] ?? ''))) ?? ''));
$Device_Id = self::safeDeviceId((string)($Body['device_id'] ?? ''));

if (!\Helper::validatePhone($Phone)) {
self::fail(422, 'invalid_phone', 'شماره موبایل معتبر نیست.');
}

if ($Device_Id === '') {
self::fail(422, 'invalid_device', 'شناسه دستگاه ارسال نشد.');
}

if (self::isBlockedAccount(0, '', $Phone)) {
self::fail(403, 'account_blocked', 'حساب کاربری شما مسدود شده است؛ برای پیگیری با پشتیبانی تماس بگیرید.');
}

$Device_Limit = AppDeviceLimit::check(
$Phone,
$Device_Id,
(string)($Body['device_name'] ?? ''),
(string)($Body['platform'] ?? '')
);

if (!$Device_Limit['allowed']) {
error_log('[Umbrella-Bot][App-Auth] device limit reached | phone-masked-' . substr(md5($Phone), 0, 8) . ' | used=' . $Device_Limit['used'] . '/limit=' . $Device_Limit['limit']);
self::notifyFailedLogin($Phone, 'device_limit', $Body);
self::fail(403, 'device_limit', 'این حساب قبلاً روی دستگاه دیگری فعال است. برای استفاده از دستگاه دوم، از بخش مدیریت ربات مجوز بگیرید.');
}

[$Known, $Lookup_Source] = self::findCustomerAccount($Phone);
$Exists = $Known !== null;
if (self::isBlockedAccount(
(int)(is_array($Known) ? ($Known['telegram_id'] ?? ($Known['Telegram_ID'] ?? 0)) : 0),
(string)(is_array($Known) ? ($Known['uuid'] ?? ($Known['Client_ID'] ?? '')) : ''),
$Phone
)) {
self::fail(403, 'account_blocked', 'حساب کاربری شما مسدود شده است؛ برای پیگیری با پشتیبانی تماس بگیرید.');
}
$List_Error = $Exists ? null : PanelClient::lastListError();

if (!$Exists && $List_Error !== null) {
error_log('[Umbrella-Bot][App-Auth] panel list unavailable during start (' . $Lookup_Source . '), proceeding with new-user flow: ' . $List_Error);
}

if (!$Exists && ($First === '' || $Last === '')) {
self::ok([
'stage' => 'needs_profile',
'account_exists' => false,
]);
}

if (!$Exists && (mb_strlen($First) > 60 || mb_strlen($Last) > 60)) {
self::fail(422, 'invalid_name', 'نام یا نام خانوادگی بیش از حد طولانی است.');
}

$Cooldown_Key = 'app_otp_cooldown_' . md5($Phone);
$Cooldown = Environment::getOtpCooldown();

if (method_exists(Repository::class, 'claimCooldown')
&& !Repository::claimCooldown($Cooldown_Key, $Cooldown)) {
$Last_Sent = (int)Repository::getSetting($Cooldown_Key, 0);
self::fail(429, 'rate_limited', 'کمی بعد دوباره تلاش کنید.', [
'retry_after' => max(1, $Cooldown - (time() - $Last_Sent)),
]);
}

if (!self::otpGlobalCapClaim()) {
Repository::setSetting($Cooldown_Key, '0');
error_log('[Umbrella-Bot][Gateway] global hourly OTP cap (' . Environment::getAppOtpMaxHourly() . ') reached');
self::fail(429, 'service_busy', 'سرویس ورود موقتاً شلوغ است؛ کمی بعد دوباره تلاش کنید.');
}
$Full_Name = trim($First . ' ' . $Last);

if ($Exists) {
if ($Full_Name === '') {
$Full_Name = self::resolveBestUserName(
trim((string)($Known['name'] ?? $Known['Name'] ?? '')),
$Phone,
(string)($Known['uuid'] ?? ''),
$Device_Id,
(int)($Known['telegram_id'] ?? 0)
);
}

$UUID = trim((string)($Known['uuid'] ?? ''));
$Telegram_Id = (int)($Known['telegram_id'] ?? 0);

if ($Telegram_Id <= 0) {
$Linked = Repository::findUserByPhone($Phone);
$Telegram_Id = (int)($Linked['Telegram_ID'] ?? 0);

if ($Telegram_Id > 0 && $UUID !== '') {
self::syncBotUserClientId($Telegram_Id, $UUID);
try {
if (method_exists(PanelClient::class, 'linkTelegramId')) {
PanelClient::linkTelegramId($UUID, $Telegram_Id, $Known);
} else {
PanelClient::update($UUID, ['telegram_id' => $Telegram_Id]);
}
}
catch (Throwable $Error) { error_log('[Umbrella-Bot][Gateway] telegram link failed: ' . $Error->getMessage()); }
}
}
}
else {
$UUID = '';
$Telegram_Id = (int)(Repository::findUserByPhone($Phone)['Telegram_ID'] ?? 0);
}

$Challenge = bin2hex(random_bytes(16));
$Code = (string)random_int(100000, 999999);
$Now = time();
$Ttl = Environment::getSignInTtl();

Database::getInstance()->execute(
'INSERT INTO `App_SignIn_Requests`
(`Challenge`, `Device_ID`, `Device_Name`, `Platform`, `App_Version`, `IP`, `Phone`, `Full_Name`,
`User_UUID`, `Telegram_ID`, `Otp_Hash`, `Otp_Sent_At`, `Stage`, `Expires_At`)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
[
$Challenge,
$Device_Id,
mb_substr((string)($Body['device_name'] ?? ''), 0, 190),
mb_substr((string)($Body['platform'] ?? ''), 0, 190),
mb_substr((string)($Body['app_version'] ?? ''), 0, 40),
self::clientIp(),
$Phone,
$Full_Name,
$UUID,
$Telegram_Id,
hash_hmac('sha256', $Code, self::secret()),
$Now,
'code_sent',
$Now + $Ttl,
]
);

if (!IppanelClient::sendPattern($Phone, $Code)) {
Database::getInstance()->execute(
'UPDATE `App_SignIn_Requests` SET `Stage` = ? WHERE `Challenge` = ?',
['sms_failed', $Challenge]
);
Repository::setSetting($Cooldown_Key, '0');
self::fail(503, 'sms_failed', 'ارسال پیامک ناموفق بود؛ دوباره تلاش کنید.');
}
self::trackDevice($Device_Id, $Body, $Phone, self::isMeaningfulName($Full_Name) ? $Full_Name : '');

self::ok([
'challenge' => $Challenge,
'stage' => 'code_sent',
'account_exists' => $Exists,
'expires_at' => gmdate('c', $Now + $Ttl),
'resend_after' => $Cooldown,
]);
}

private static function verify(array $Body): void {
$Challenge = preg_replace('/[^a-f0-9]/', '', (string)($Body['challenge'] ?? '')) ?? '';
$Code = \Helper::toEnglish(trim((string)($Body['code'] ?? '')));
$Row = self::request($Challenge);

if ($Row === null) {
self::fail(404, 'unknown_challenge', 'این درخواست ورود پیدا نشد.');
}

if ((int)$Row['Expires_At'] < time()) {
self::fail(410, 'expired', 'زمان تأیید به پایان رسید.');
}

if ((string)$Row['Stage'] !== 'code_sent') {
self::fail(409, 'wrong_stage', 'این کد قبلاً استفاده شده است.');
}

if ((int)$Row['Otp_Attempts'] >= 5) {
self::notifyFailedLogin((string)$Row['Phone'], 'too_many_attempts', $Row, (int)$Row['Telegram_ID']);
self::fail(429, 'too_many_attempts', 'تعداد تلاش ها زیاد شد؛ کد جدید بگیرید.');
}

$Device_Limit = AppDeviceLimit::check(
(string)$Row['Phone'],
(string)$Row['Device_ID'],
(string)($Row['Device_Name'] ?? ''),
(string)($Row['Platform'] ?? '')
);

if (!$Device_Limit['allowed']) {
error_log('[Umbrella-Bot][App-Auth] device limit reached at verify | used=' . $Device_Limit['used'] . '/limit=' . $Device_Limit['limit']);
self::notifyFailedLogin((string)$Row['Phone'], 'device_limit', $Row, (int)$Row['Telegram_ID']);
self::fail(403, 'device_limit', 'این حساب قبلاً روی دستگاه دیگری فعال است. برای استفاده از دستگاه دوم، از بخش مدیریت ربات مجوز بگیرید.');
}

$Totp_Telegram_Id = (int)$Row['Telegram_ID'];
if ($Totp_Telegram_Id > 0 && Commerce::totpEnabled($Totp_Telegram_Id)
&& trim((string)($Body['totp_code'] ?? '')) === '') {
self::fail(401, 'totp_required', 'تأیید دومرحله ای فعال است؛ کد برنامه احراز هویت را هم وارد کنید.');
}

$Claimed_Attempt = Database::getInstance()->execute(
'UPDATE `App_SignIn_Requests` SET `Otp_Attempts` = `Otp_Attempts` + 1
WHERE `Challenge` = ? AND `Stage` = ? AND `Otp_Attempts` < 5 AND `Expires_At` >= ?',
[$Challenge, 'code_sent', time()]
)->rowCount();
if ($Claimed_Attempt === 0) {
self::notifyFailedLogin((string)$Row['Phone'], 'too_many_attempts', $Row, (int)$Row['Telegram_ID']);
self::fail(429, 'too_many_attempts', 'تعداد تلاش ها زیاد شد؛ کد جدید بگیرید.');
}

if (!hash_equals((string)$Row['Otp_Hash'], hash_hmac('sha256', $Code, self::secret()))) {
$Attempts = (int)$Row['Otp_Attempts'] + 1;
if ($Attempts >= 3) {
self::notifyFailedLogin((string)$Row['Phone'], 'code_invalid', $Row, (int)$Row['Telegram_ID']);
}
self::fail(409, 'code_invalid', 'کد وارد شده درست نیست.');
}

if ($Totp_Telegram_Id > 0 && Commerce::totpEnabled($Totp_Telegram_Id)
&& !Commerce::totpVerifyAndConsume($Totp_Telegram_Id, (string)($Body['totp_code'] ?? ''))) {
self::fail(401, 'totp_invalid', 'کد تأیید دومرحله ای درست نیست.');
}

$Phone = (string)$Row['Phone'];
$UUID = trim((string)($Row['User_UUID'] ?? ''));
$Telegram_Id = (int)$Row['Telegram_ID'];
if (self::isBlockedAccount($Telegram_Id, $UUID, $Phone)) {
self::fail(403, 'account_blocked', 'حساب کاربری شما مسدود شده است؛ برای پیگیری با پشتیبانی تماس بگیرید.');
}

if ($UUID === '') {
$Linked_Telegram = (int)($Row['Telegram_ID'] ?? 0);
if ($Linked_Telegram <= 0) {
$Linked_Telegram = (int)(Repository::findUserByPhone($Phone)['Telegram_ID'] ?? 0);
}
$Device_Meta = [
'device_id' => trim((string)($Row['Device_ID'] ?? '')),
'device_name' => trim((string)($Row['Device_Name'] ?? '')),
'platform' => trim((string)($Row['Platform'] ?? '')),
'app_version' => trim((string)($Row['App_Version'] ?? '')),
'ip' => trim((string)($Row['IP'] ?? self::clientIp())),
];
$Account = self::resolveAccount($Phone, trim((string)($Row['Full_Name'] ?? '')), $Linked_Telegram, $Device_Meta);
$UUID = trim((string)($Account['uuid'] ?? ''));

if ($UUID === '') {
error_log('[Umbrella-Bot][App-Auth] verify: panel account creation failed for challenge ' . $Challenge);
self::fail(502, 'panel_unavailable', 'ساخت حساب در پنل ناموفق بود؛ کمی بعد دوباره تلاش کنید.');
}

$Telegram_Id = (int)($Account['telegram_id'] ?? 0);

if ($Telegram_Id <= 0) {
$Telegram_Id = (int)(Repository::findUserByPhone($Phone)['Telegram_ID'] ?? 0);

if ($Telegram_Id > 0) {
try { PanelClient::update($UUID, ['telegram_id' => $Telegram_Id]); }
catch (Throwable $Error) { error_log('[Umbrella-Bot][Gateway] telegram link failed: ' . $Error->getMessage()); }
}
}

Database::getInstance()->execute(
'UPDATE `App_SignIn_Requests` SET `User_UUID` = ?, `Telegram_ID` = ? WHERE `Challenge` = ?',
[$UUID, $Telegram_Id, $Challenge]
);
$Row['User_UUID'] = $UUID;
$Row['Telegram_ID'] = $Telegram_Id;
}

$Resolved_Name = self::resolveBestUserName(
trim((string)($Row['Full_Name'] ?? '')),
$Phone,
$UUID,
(string)($Row['Device_ID'] ?? ''),
$Telegram_Id
);
if ($Resolved_Name !== '') {
$Row['Full_Name'] = $Resolved_Name;
try {
Database::getInstance()->execute(
'UPDATE `App_SignIn_Requests` SET `Full_Name` = COALESCE(NULLIF(TRIM(`Full_Name`), \'\'), ?) WHERE `Challenge` = ?',
[$Resolved_Name, $Challenge]
);
} catch (Throwable) {}
}
self::touchDeviceSeen((string)($Row['Device_ID'] ?? ''), $UUID, $Telegram_Id, $Resolved_Name);
if ($Telegram_Id > 0 && $Resolved_Name !== '') {
try {
Database::getInstance()->execute(
"UPDATE `Users` SET `Full_Name` = CASE WHEN `Full_Name` IS NULL OR `Full_Name` = '' THEN ? ELSE `Full_Name` END, `Phone` = CASE WHEN `Phone` IS NULL OR `Phone` = '' THEN ? ELSE `Phone` END WHERE `Telegram_ID` = ?",
[$Resolved_Name, $Phone, $Telegram_Id]
);
} catch (Throwable) {}
}

if ($Telegram_Id <= 0) {
$LiveAccount = PanelClient::get($UUID);
if (!$LiveAccount) self::fail(502, 'panel_unavailable', 'برای بررسی اتصال تلگرام، پنل در دسترس نیست؛ دوباره تلاش کنید.');
$BotUser = self::resolveBotUser($UUID, 0);
$Telegram_Id = (int)($LiveAccount['telegram_id'] ?? 0);
if ($Telegram_Id <= 0) $Telegram_Id = (int)($BotUser['Telegram_ID'] ?? 0);
if ($Telegram_Id <= 0) $Telegram_Id = (int)(Repository::findUserByPhone($Phone)['Telegram_ID'] ?? 0);
if ($Telegram_Id > 0) {
Database::getInstance()->execute('UPDATE `App_SignIn_Requests` SET `Telegram_ID` = ? WHERE `Challenge` = ? AND `Stage` = ?', [$Telegram_Id, $Challenge, 'code_sent']);
$Row['Telegram_ID'] = $Telegram_Id;
} else {
if (!self::decide($Challenge, true, 0)) self::fail(503, 'sign_in_failed', 'تأیید دستگاه انجام نشد؛ دوباره تلاش کنید.');
self::ok([
'verified' => true, 'challenge' => $Challenge, 'stage' => 'approved',
'expires_at' => gmdate('c', (int)$Row['Expires_At']),
'message' => 'ورود با تأیید پیامک انجام شد؛ اتصال ربات را از حساب من تکمیل کنید.',
]);
}
}

if (!AppTwoStep::enabled($Telegram_Id) && self::decide($Challenge, true, $Telegram_Id)) {
try {
$Buttons = [
[['text' => 'منوی دستگاه', 'callback_data' => 'user_device_menu']],
[['text' => 'دستگاه های من', 'callback_data' => 'app_devices']],
];
if (!method_exists('AppTwoStep', 'globalEnabled') || AppTwoStep::globalEnabled()) {
$Buttons[] = [['text' => 'تأیید دومرحله ای', 'callback_data' => 'app_2fa']];
}
TelegramClient::sendSystemMessage($Telegram_Id, self::signedInMessage($Row), TelegramClient::inlineKeyboard($Buttons));
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway] signed-in notice failed for ' . $Challenge . ': ' . $Error->getMessage());
}

self::ok([
'verified' => true,
'challenge' => $Challenge,
'stage' => 'approved',
'expires_at' => gmdate('c', (int)$Row['Expires_At']),
'message' => 'ورود انجام شد.',
]);
}

if (!self::sendConfirmation($Row, $Telegram_Id, 'code_sent')) {
self::fail(503, 'telegram_failed', 'ارسال پیام تأیید در تلگرام ناموفق بود.');
}

self::ok([
'verified' => true,
'challenge' => $Challenge,
'stage' => 'awaiting_telegram',
'expires_at' => gmdate('c', (int)$Row['Expires_At']),
'message' => 'جزئیات ورود به تلگرام شما ارسال شد.',
]);
}

private static function cancelSignIn(array $Body): void {
$Challenge = (string)($Body['challenge'] ?? '');
if (preg_match('/^[a-f0-9]{32}$/D', $Challenge) !== 1) self::fail(422, 'invalid_challenge', 'درخواست ورود معتبر نیست.');
$Changed = Database::getInstance()->execute(
'UPDATE `App_SignIn_Requests` SET `Stage` = ?, `Decided_At` = ? WHERE `Challenge` = ? AND `Stage` IN (?, ?, ?)',
['cancelled', time(), $Challenge, 'code_sent', 'needs_telegram', 'awaiting_telegram']
)->rowCount();
if ($Changed === 0) {
$Row = self::request($Challenge);
if ($Row === null) self::fail(404, 'unknown_challenge', 'درخواست ورود پیدا نشد.');
if ((string)$Row['Stage'] !== 'cancelled') self::fail(409, 'already_decided', 'این درخواست قبلاً تعیین تکلیف شده است؛ وضعیت ورود را بررسی کنید.');
}
self::ok(['stage' => 'cancelled']);
}

private static function status(): void {
$Row = self::requestFromQuery();

if ($Row === null) {
self::fail(404, 'unknown_challenge', 'این درخواست ورود پیدا نشد.');
}

$Stage = (string)$Row['Stage'];

if ((int)$Row['Expires_At'] < time() && in_array($Stage, ['code_sent', 'awaiting_telegram'], true)) {
$Stage = 'expired';
}

if ($Stage === 'needs_telegram' && (int)$Row['Expires_At'] >= time()) {
$Linked = (int)(Repository::findUserByPhone((string)$Row['Phone'])['Telegram_ID'] ?? 0);

if ($Linked > 0) {
$Claimed = Database::getInstance()->execute(
'UPDATE `App_SignIn_Requests` SET `Stage` = ?, `Telegram_ID` = ? WHERE `Challenge` = ? AND `Stage` = ?',
['awaiting_telegram', $Linked, (string)$Row['Challenge'], 'needs_telegram']
)->rowCount();

if ($Claimed > 0) {
$Row['Telegram_ID'] = $Linked;
$Linked_UUID = trim((string)($Row['User_UUID'] ?? ''));

if ($Linked_UUID !== '') {
try { PanelClient::update($Linked_UUID, ['telegram_id' => $Linked]); } catch (Throwable) {}
self::syncBotUserClientId($Linked, $Linked_UUID);
}

if (self::sendConfirmation($Row, $Linked, 'needs_telegram')) {
$Stage = 'awaiting_telegram';
}
}
}
}

self::ok([
'challenge' => (string)$Row['Challenge'],
'stage' => $Stage,
'device_name' => (string)($Row['Device_Name'] ?? ''),
'ip' => (string)($Row['IP'] ?? ''),
'expires_at' => gmdate('c', (int)$Row['Expires_At']),
'seconds_left' => max(0, (int)$Row['Expires_At'] - time()),
]);
}

private static function session(): void {
$Row = self::requestFromQuery();

if ($Row === null) {
self::fail(404, 'unknown_challenge', 'این درخواست ورود پیدا نشد.');
}

if ((string)$Row['Stage'] !== 'approved') {
self::fail(409, 'not_approved', 'این ورود هنوز تأیید نشده است.');
}

$Decided_At = (int)($Row['Decided_At'] ?? 0);
if ($Decided_At > 0 && time() - $Decided_At > 900) {
self::fail(410, 'session_retrieval_expired', 'مهلت دریافت نشست به پایان رسید؛ دوباره وارد شوید.');
}

$UUID = trim((string)($Row['User_UUID'] ?? ''));

if ($UUID === '' || $UUID === '_') {
self::fail(409, 'no_account', 'حسابی به این شماره وصل نیست.');
}
if (self::isBlockedAccount((int)($Row['Telegram_ID'] ?? 0), $UUID, (string)($Row['Phone'] ?? ''))) {
self::fail(403, 'account_blocked', 'حساب کاربری شما مسدود شده است؛ برای پیگیری با پشتیبانی تماس بگیرید.');
}

$Account = PanelClient::get($UUID);

if ($Account === null || $Account === []) {
if (PanelClient::lastGetStatus() === 404) {
AppAccountRevocation::revoke($UUID);
self::fail(403, 'device_revoked', 'حساب پنلی این نشست حذف شده است؛ اتصال فیلترشکن قطع و نشست برنامه بسته می شود.');
}
error_log('[Umbrella-Bot][Gateway] session profile unavailable for uuid=' . $UUID . ' status=' . PanelClient::lastGetStatus());
self::fail(502, 'panel_unavailable', 'بررسی حساب در پنل انجام نشد؛ کمی بعد دوباره تلاش کنید.');
}

$Token = (string)($Row['Token'] ?? '');

if ($Token !== '') {
$Existing = null;
try { $Existing = self::sessionRow($Token, true); } catch (Throwable) { $Existing = null; }
if ($Existing === null || (string)($Existing['User_UUID'] ?? '') !== $UUID) {
error_log('[Umbrella-Bot][Gateway] stored sign-in token was dead; issuing a fresh session token');
$Token = '';
}
}

if ($Token === '') {
$Token = self::issueToken($Row);
Database::getInstance()->execute(
'UPDATE `App_SignIn_Requests` SET `Token` = ? WHERE `Challenge` = ?',
[$Token, (string)$Row['Challenge']]
);
}

$LinkedTg = self::syncLinkedBotUserFromPanel($UUID, (int)($Row['Telegram_ID'] ?? 0), $Account);
$Profile = self::accountPayloadWithExtras($Account, $UUID, $LinkedTg);
$ResolvedName = self::resolveBestUserName(
trim((string)($Profile['name'] ?? ($Row['Full_Name'] ?? ''))),
trim((string)($Profile['phone'] ?? ($Row['Phone'] ?? ''))),
$UUID,
(string)$Row['Device_ID'],
$LinkedTg
);
self::touchDeviceSeen((string)$Row['Device_ID'], $UUID, $LinkedTg, $ResolvedName);
if ($ResolvedName !== '' && (!isset($Profile['name']) || !self::isMeaningfulName((string)$Profile['name']))) {
$Profile['name'] = $ResolvedName;
}

self::ok([
'uuid' => $UUID,
'token' => $Token,
'device_id' => (string)$Row['Device_ID'],
'sign_in_at' => gmdate('c'),
'account' => $Profile,
'filter' => self::filterPayload($UUID),
'offers' => self::offersPayload($UUID, $LinkedTg, $Account),
'announcement' => self::announcementPayload(),
'promo_announcement' => self::promoAnnouncementPayload(),
'occasion_control' => self::occasionControlPayload(),
'force_update' => self::forceUpdatePayload(),
]);
}

private static function resend(array $Body): void {
$Challenge = preg_replace('/[^a-f0-9]/', '', (string)($Body['challenge'] ?? '')) ?? '';
$Row = self::request($Challenge);

if ($Row === null) {
self::fail(404, 'unknown_challenge', 'این درخواست ورود پیدا نشد.');
}

$Stage = (string)$Row['Stage'];

if (!in_array($Stage, ['code_sent', 'sms_failed'], true)) {
self::fail(409, 'wrong_stage', 'این درخواست قبلاً تأیید شده است.');
}

$Cooldown_Key = 'app_otp_cooldown_' . md5((string)$Row['Phone']);
$Cooldown = Environment::getOtpCooldown();

if (method_exists(Repository::class, 'claimCooldown')
&& !Repository::claimCooldown($Cooldown_Key, $Cooldown)) {
$Last_Sent = (int)Repository::getSetting($Cooldown_Key, 0);
self::fail(429, 'rate_limited', 'کمی بعد دوباره تلاش کنید.', [
'retry_after' => max(1, $Cooldown - (time() - $Last_Sent)),
]);
}

if (!self::otpGlobalCapClaim()) {
Repository::setSetting($Cooldown_Key, '0');
error_log('[Umbrella-Bot][Gateway] global hourly OTP cap (' . Environment::getAppOtpMaxHourly() . ') reached');
self::fail(429, 'service_busy', 'سرویس ورود موقتاً شلوغ است؛ کمی بعد دوباره تلاش کنید.');
}

$Code = (string)random_int(100000, 999999);
$Now = time();
$New_Hash = hash_hmac('sha256', $Code, self::secret());

Database::getInstance()->execute(
'UPDATE `App_SignIn_Requests`
SET `Otp_Hash` = ?, `Otp_Sent_At` = ?, `Otp_Attempts` = 0, `Stage` = ?, `Expires_At` = ?
WHERE `Challenge` = ?',
[$New_Hash, $Now, 'code_sent', $Now + Environment::getSignInTtl(), $Challenge]
);

if (!IppanelClient::sendPattern((string)$Row['Phone'], $Code)) {
Database::getInstance()->execute(
'UPDATE `App_SignIn_Requests`
SET `Otp_Hash` = ?, `Otp_Sent_At` = ?, `Otp_Attempts` = ?, `Stage` = ?, `Expires_At` = ?
WHERE `Challenge` = ? AND `Otp_Hash` = ?',
[(string)$Row['Otp_Hash'], (int)$Row['Otp_Sent_At'], (int)$Row['Otp_Attempts'], $Stage, (int)$Row['Expires_At'], $Challenge, $New_Hash]
);
Repository::setSetting($Cooldown_Key, '0');
self::fail(503, 'sms_failed', 'ارسال پیامک ناموفق بود.');
}
self::ok(['challenge' => $Challenge, 'stage' => 'code_sent']);
}

private static function signOut(array $Body): void {
$Token = trim((string)($Body['token'] ?? ''));
$Challenge = preg_replace('/[^a-f0-9]/', '', (string)($Body['challenge'] ?? '')) ?? '';
$Database = Database::getInstance();
$Now = self::tehranNow();
$Device_Ids = [];

if ($Token !== '') {
$Token_Hash = hash('sha256', $Token);
$Session_Row = $Database->fetch(
'SELECT `Device_ID` FROM `App_Sessions` WHERE `Token_Hash` = ? LIMIT 1',
[$Token_Hash]
);
$Session_Device = is_array($Session_Row) ? trim((string)($Session_Row['Device_ID'] ?? '')) : '';
if ($Session_Device !== '') {
$Device_Ids[] = $Session_Device;
}
$Database->execute(
'UPDATE `App_Sessions` SET `Revoked_At` = ? WHERE `Token_Hash` = ? AND `Revoked_At` IS NULL',
[$Now, $Token_Hash]
);
}

if ($Challenge !== '' && $Token === '') {
$Request_Row = $Database->fetch(
'SELECT `Device_ID`, `Stage` FROM `App_SignIn_Requests` WHERE `Challenge` = ? LIMIT 1',
[$Challenge]
);
if (is_array($Request_Row) && (string)($Request_Row['Stage'] ?? '') === 'approved') {
$Request_Device = trim((string)($Request_Row['Device_ID'] ?? ''));
if ($Request_Device !== '') {
$Device_Ids[] = $Request_Device;
}
}
}

foreach (array_values(array_unique($Device_Ids)) as $Device_Id) {
$Database->execute(
'UPDATE `App_Devices` SET `Is_Trusted` = 0 WHERE `Device_ID` = ?',
[$Device_Id]
);
$Database->execute(
'UPDATE `App_Sessions` SET `Revoked_At` = ? WHERE `Device_ID` = ? AND `Revoked_At` IS NULL',
[$Now, $Device_Id]
);
}

self::ok([]);
}

public static function decide(string $Challenge, bool $Approved, int $Telegram_Id): bool {
$Row = self::request($Challenge);

if ($Row === null) return false;

$Stage = (string)$Row['Stage'];

if ($Stage === 'approved' || $Stage === 'denied') {
return $Approved === ($Stage === 'approved');
}

if ((int)$Row['Telegram_ID'] !== $Telegram_Id) {
error_log('[Umbrella-Bot][Gateway] decision from unexpected telegram id for ' . $Challenge . ': expected=' . (int)$Row['Telegram_ID'] . ' got=' . $Telegram_Id);
return false;
}

$Next = $Approved ? 'approved' : 'denied';
$Token = '';

try {
$Committed = Database::getInstance()->transaction(static function (Database $Database) use ($Approved, $Next, $Row, $Challenge, $Telegram_Id, &$Token): bool {
$Current = $Database->fetch(
'SELECT `Stage`, `Telegram_ID`, `Expires_At` FROM `App_SignIn_Requests` WHERE `Challenge` = ? FOR UPDATE',
[$Challenge]
);
if ($Current === null ||
    (int)$Current['Telegram_ID'] !== $Telegram_Id ||
    !in_array((string)$Current['Stage'], ['code_sent', 'awaiting_telegram'], true) ||
    (int)($Current['Expires_At'] ?? 0) < time()) {
return false;
}

if ($Approved) {
$Device = $Database->fetch(
'SELECT `Device_ID` FROM `App_Devices` WHERE `Device_ID` = ? FOR UPDATE',
[(string)$Row['Device_ID']]
);
if ($Device === null) {
throw new RuntimeException('The approved sign-in device is not registered.');
}
$NowStr = self::tehranNow();
$DeviceFullName = self::isMeaningfulName((string)($Row['Full_Name'] ?? ''))
? trim((string)$Row['Full_Name'])
: '';
$Database->execute(
'UPDATE `App_Devices`
SET `Is_Trusted` = 1, `Last_Seen_At` = ?,
`Telegram_ID` = COALESCE(NULLIF(`Telegram_ID`, 0), ?),
`User_UUID` = CASE WHEN `User_UUID` IS NULL OR LENGTH(`User_UUID`) = 0 THEN ? ELSE `User_UUID` END,
`Full_Name` = CASE WHEN (`Full_Name` IS NULL OR LENGTH(TRIM(`Full_Name`)) = 0) AND ? <> \'\' THEN ? ELSE `Full_Name` END
WHERE `Device_ID` = ?',
[$NowStr, $Telegram_Id > 0 ? $Telegram_Id : null, (string)$Row['User_UUID'], $DeviceFullName, $DeviceFullName, (string)$Row['Device_ID']]
);
}

$Changed = $Database->execute(
'UPDATE `App_SignIn_Requests` SET `Stage` = ?, `Decided_At` = ? WHERE `Challenge` = ?',
[$Next, time(), $Challenge]
)->rowCount();
if ($Changed < 1) {
throw new RuntimeException('The sign-in decision could not be stored.');
}

if ($Approved) {
$Token = self::issueToken($Row);
$Database->execute(
'UPDATE `App_SignIn_Requests` SET `Token` = ? WHERE `Challenge` = ?',
[$Token, $Challenge]
);
}
return true;
});
if (!$Committed) return false;
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway] decision transaction failed for ' . $Challenge . ': ' . $Error->getMessage());
return false;
}

if ($Approved) {
try {
if (class_exists('AppSchema') && method_exists('AppSchema', 'deduplicateTrustedDevices')) {
AppSchema::deduplicateTrustedDevices(
Database::getInstance(),
(string)$Row['Device_ID'],
(string)($Row['User_UUID'] ?? ''),
$Telegram_Id,
(string)($Row['Phone'] ?? '')
);
}
} catch (Throwable) {}

try {
Repository::addNotification(
$Telegram_Id,
'app_signin',
'ورود به برنامه تأیید شد',
'دستگاه: ' . (string)$Row['Device_Name']
);
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway] approval notification failed for ' . $Challenge . ': ' . $Error->getMessage());
}
}

return true;
}

private static function botMembershipStatus(): void {
$Session = self::sessionRow(self::bearer());
if ($Session === null) self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
$UUID = trim((string)($Session['User_UUID'] ?? ''));
if ($UUID === '' || $UUID === '_') {
self::ok(['linked' => false]);
}
$Panel = PanelClient::get($UUID);
if (!$Panel) {
if (PanelClient::lastGetStatus() === 404) {
AppAccountRevocation::revoke($UUID);
self::fail(403, 'device_revoked', 'حساب پنلی این نشست حذف شده است؛ اتصال فیلترشکن قطع و نشست برنامه بسته می شود.');
}
self::fail(502, 'panel_unavailable', 'بررسی اتصال در پنل انجام نشد؛ دوباره تلاش کنید.');
}
$Linked = self::autoLinkTelegramOwner(
(string)($Session['Device_ID'] ?? ''),
$UUID,
(int)($Session['Telegram_ID'] ?? 0)
);
$Linked = self::syncLinkedBotUserFromPanel($UUID, $Linked, $Panel);
if ($Linked <= 0) {
$User = Database::getInstance()->fetch('SELECT `Telegram_ID` FROM `Users` WHERE `Client_ID` = ? LIMIT 1', [$UUID]);
$Linked = (int)($User['Telegram_ID'] ?? 0);
}
if ($Linked <= 0) {
self::ok(['linked' => false]);
}
if ((int)($Panel['telegram_id'] ?? 0) !== $Linked && (int)($Panel['telegram_id'] ?? 0) <= 0) {
$Updated = method_exists(PanelClient::class, 'linkTelegramId')
? PanelClient::linkTelegramId($UUID, $Linked, $Panel)
: PanelClient::update($UUID, ['telegram_id' => $Linked]);
if (is_array($Updated)) {
$Panel = $Updated;
}
}
self::ok(['linked' => (int)($Panel['telegram_id'] ?? 0) === $Linked]);
}

private static function botMembershipLink(array $Body): void {
$Session = self::sessionRow((string)($Body['token'] ?? self::bearer()));
if ($Session === null) self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
try { self::ok(AppBotLink::issue($Session)); }
catch (Throwable $Error) {
if ($Error->getMessage() === 'panel_unavailable') self::fail(502, 'panel_unavailable', 'بررسی اتصال در پنل انجام نشد؛ دوباره تلاش کنید.');
if ($Error->getMessage() === 'bot_unavailable') self::fail(503, 'bot_unavailable', 'نشانی ربات در حال حاضر در دسترس نیست.');
if ($Error->getMessage() === 'invalid_account') self::fail(409, 'invalid_account', 'حساب یا شماره تاییدشده دستگاه برای اتصال در دسترس نیست.');
throw $Error;
}
}

private static function refreshAccount(): void {
$Session = self::sessionRow(self::bearer());

if ($Session === null) {
self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
}

$UUID = trim((string)$Session['User_UUID']);

if ($UUID === '' || $UUID === '_') {
self::fail(409, 'no_account', 'حسابی به این نشست وصل نیست.');
}

$Account = PanelClient::get($UUID);

if ($Account === null || $Account === []) {
if (PanelClient::lastGetStatus() === 404) {
AppAccountRevocation::revoke($UUID);
self::fail(403, 'device_revoked', 'حساب پنلی این نشست حذف شده است؛ اتصال فیلترشکن قطع و نشست برنامه بسته می شود.');
}
self::fail(502, 'panel_unavailable', 'دریافت اطلاعات حساب ناموفق بود.');
}

$LinkedTg = self::autoLinkTelegramOwner(
(string)$Session['Device_ID'],
$UUID,
(int)($Session['Telegram_ID'] ?? 0)
);
$LinkedTg = self::syncLinkedBotUserFromPanel($UUID, $LinkedTg, $Account);
$ChannelState = self::syncChannelState($LinkedTg, $UUID, $Account);
$Profile = self::accountPayloadWithExtras($Account, $UUID, $LinkedTg, $ChannelState);
self::syncAndNotifyAppSubscriptionState($UUID, $LinkedTg, $Account, $Profile, (string)($Session['Device_ID'] ?? ''));
self::touchDeviceSeen((string)$Session['Device_ID'], $UUID, $LinkedTg, trim((string)($Profile['name'] ?? '')), (string)($Session['Token_Hash'] ?? ''));
try {
if (class_exists('AppSchema') && method_exists('AppSchema', 'deduplicateTrustedDevices')) {
AppSchema::deduplicateTrustedDevices(Database::getInstance(), (string)$Session['Device_ID'], $UUID, $LinkedTg);
}
} catch (Throwable) {}

self::ok([
'account' => $Profile,
'filter' => self::filterPayload($UUID),
'offers' => self::offersPayload($UUID, $LinkedTg, $Account),
'channel_url' => BotConfig::getChannelUrl(),
'announcement' => self::announcementPayload(),
'promo_announcement' => self::promoAnnouncementPayload(),
'occasion_control' => self::occasionControlPayload(),
'force_update' => self::forceUpdatePayload(),
'checked_at' => gmdate('c'),
]);
}

private static function heartbeat(array $Body): void {
$Session = self::sessionRow((string)($Body['token'] ?? self::bearer()));

if ($Session === null) {
self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
}

$DeviceId = (string)$Session['Device_ID'];
$UUID = trim((string)($Session['User_UUID'] ?? ''));
$PanelAccount = null;
if ($UUID !== '' && $UUID !== '_') {
$PanelAccount = PanelClient::get($UUID);
if (($PanelAccount === null || $PanelAccount === []) && PanelClient::lastGetStatus() === 404) {
AppAccountRevocation::revoke($UUID);
self::fail(403, 'device_revoked', 'حساب پنلی این نشست حذف شده است؛ اتصال فیلترشکن قطع و نشست برنامه بسته می شود.');
}
if ($PanelAccount === null || $PanelAccount === []) {
self::fail(502, 'panel_unavailable', 'بررسی حساب پنل ناموفق بود؛ اتصال اینترنت را بررسی و دوباره تلاش کنید.');
}
}
$DeviceName = trim((string)($Body['device_name'] ?? ''));
$Platform = trim((string)($Body['platform'] ?? ''));
$AppVersion = trim((string)($Body['app_version'] ?? ''));
$ClientIp = self::clientIp();
$NowStr = self::tehranNow();
$PanelFullName = is_array($PanelAccount) ? trim((string)($PanelAccount['name'] ?? '')) : '';
if (!self::isMeaningfulName($PanelFullName)) {
$PanelFullName = '';
}
Database::getInstance()->execute(
'UPDATE `App_Devices` SET `Last_Seen_At` = ?,
`Device_Name` = COALESCE(NULLIF(?, \'\'), `Device_Name`),
`Full_Name` = CASE WHEN (`Full_Name` IS NULL OR LENGTH(TRIM(`Full_Name`)) = 0) AND ? <> \'\' THEN ? ELSE `Full_Name` END,
`Platform` = COALESCE(NULLIF(?, \'\'), `Platform`),
`App_Version` = COALESCE(NULLIF(?, \'\'), `App_Version`),
`Last_IP` = COALESCE(NULLIF(?, \'\'), `Last_IP`)
WHERE `Device_ID` = ?',
[$NowStr, mb_substr($DeviceName, 0, 120), $PanelFullName, $PanelFullName, mb_substr($Platform, 0, 60), mb_substr($AppVersion, 0, 32), substr($ClientIp, 0, 64), $DeviceId]
);
try {
$TokenHash = trim((string)($Session['Token_Hash'] ?? ''));
if ($TokenHash !== '') {
Database::getInstance()->execute('UPDATE `App_Sessions` SET `Last_Used_At` = ? WHERE `Token_Hash` = ?', [$NowStr, $TokenHash]);
}
} catch (Throwable) {}

$Payload = [
'seen_at' => gmdate('c'),
'emergency_enabled' => BotConfig::showEmergency(),
'channel_url' => BotConfig::getChannelUrl(),
'announcement' => self::announcementPayload(),
'promo_announcement' => self::promoAnnouncementPayload(),
'occasion_control' => self::occasionControlPayload(),
'force_update' => self::forceUpdatePayload(),
];
$LinkedTg = (int)($Session['Telegram_ID'] ?? 0);
if ($UUID !== '' && $UUID !== '_') {
$LinkedTg = self::autoLinkTelegramOwner(
$DeviceId,
$UUID,
$LinkedTg
);
$LinkedTg = self::syncLinkedBotUserFromPanel($UUID, $LinkedTg, $PanelAccount);
try {
if (class_exists('AppSchema') && method_exists('AppSchema', 'deduplicateTrustedDevices')) {
AppSchema::deduplicateTrustedDevices(Database::getInstance(), $DeviceId, $UUID, $LinkedTg);
}
} catch (Throwable) {}
$ChannelState = self::syncChannelState($LinkedTg, $UUID, $PanelAccount);
$Profile = self::accountPayloadWithExtras($PanelAccount, $UUID, $LinkedTg, $ChannelState);
self::syncAndNotifyAppSubscriptionState($UUID, $LinkedTg, $PanelAccount, $Profile, $DeviceId);
$Payload['account'] = $Profile;
$Payload['bot_linked'] = $LinkedTg > 0 && (int)($PanelAccount['telegram_id'] ?? 0) === $LinkedTg;
$Payload['filter'] = self::filterPayload($UUID);
$Payload['offers'] = self::offersPayload($UUID, $LinkedTg, $PanelAccount);
}
if (isset($Body['activity'])) {
$Payload['activity_stored'] = self::storeActivity($DeviceId, $UUID, $LinkedTg, $Body);
}
self::storeSecurityDeviceState($DeviceId, $Body);
self::ok($Payload);
}

private static function autoLinkTelegramOwner(string $DeviceId, string $UUID, int $TelegramId): int {
if ($TelegramId > 0) {
return $TelegramId;
}
if ($UUID === '' || $UUID === '_') {
return 0;
}
$User = self::resolveBotUser($UUID, 0);
$Found = (int)($User['Telegram_ID'] ?? 0);
if ($Found > 0 && $DeviceId !== '') {
try {
Database::getInstance()->execute(
'UPDATE `App_Devices` SET `Telegram_ID` = ? WHERE `Device_ID` = ? AND (`Telegram_ID` IS NULL OR `Telegram_ID` = 0)',
[$Found, $DeviceId]
);
} catch (Throwable) {}
}
return $Found;
}

private static function isAdministratorSession(array $Session): bool {
$Admin_Ids = Context::administratorIds();
$Session_Telegram = (int)($Session['Telegram_ID'] ?? 0);
if ($Session_Telegram > 0 && in_array($Session_Telegram, $Admin_Ids, true)) return true;
$Admin_Uuids = Context::administratorUuids($Admin_Ids);
$Uuid = trim((string)($Session['User_UUID'] ?? ''));
if ($Uuid !== '' && in_array($Uuid, $Admin_Uuids, true)) return true;

$Device = Database::getInstance()->fetch(
'SELECT `Telegram_ID`, `User_UUID` FROM `App_Devices` WHERE `Device_ID` = ? LIMIT 1',
[(string)($Session['Device_ID'] ?? '')]
);
if ($Device !== null) {
$Device_Telegram = (int)($Device['Telegram_ID'] ?? 0);
$Device_Uuid = trim((string)($Device['User_UUID'] ?? ''));
if (($Device_Telegram > 0 && in_array($Device_Telegram, $Admin_Ids, true))
|| ($Device_Uuid !== '' && in_array($Device_Uuid, $Admin_Uuids, true))) return true;
}
return false;
}

private static function notifications(): void {
$Session = self::sessionRow(self::bearer(), true);

if ($Session === null) {
self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
}
$AdminOnlyManual = self::isAdministratorSession($Session);
$LevelCondition = $AdminOnlyManual ? " AND `Level` = 'manual'" : '';

$IncludeHistory = ((string)($_GET['history'] ?? '')) === '1';
$Scope = '((`Device_ID` = ? AND (`User_UUID` IS NULL OR `User_UUID` = ?)) OR (`Device_ID` IS NULL AND `User_UUID` = ?))' . $LevelCondition;
$Sql = $IncludeHistory
? 'SELECT `ID`, `Title`, `Body`, `Level`, `Sent_At`, `Delivered_At` FROM `App_Notifications`
WHERE ' . $Scope . '
ORDER BY (`Delivered_At` IS NULL) DESC, `ID` DESC LIMIT 50'
: 'SELECT `ID`, `Title`, `Body`, `Level`, `Sent_At`, `Delivered_At` FROM `App_Notifications`
WHERE `Delivered_At` IS NULL
AND ' . $Scope . '
ORDER BY `ID` ASC LIMIT 20';

$Rows = Database::getInstance()->fetchAll(
$Sql,
[(string)$Session['Device_ID'], (string)$Session['User_UUID'], (string)$Session['User_UUID']]
);

$VisibleRows = [];
foreach ($Rows as $Row) {
$WasDelivered = ($Row['Delivered_At'] ?? null) !== null;
if (!$WasDelivered) {
Database::getInstance()->execute(
'UPDATE `App_Notifications` SET `Delivered_At` = ? WHERE `ID` = ?',
[time(), (int)$Row['ID']]
);
}
$Notice = (string)$Row['Title'] . "\n" . (string)($Row['Body'] ?? '');
if (str_contains($Notice, 'مجوز این دستگاه لغو شد') ||
    str_contains($Notice, 'دسترسی این دستگاه به نرم افزار آمبرلا لغو شد')) {
continue;
}
$Row['_delivered'] = $WasDelivered;
$VisibleRows[] = $Row;
}

self::ok([
'items' => array_map(static function (array $Row): array {
$Formatted = SystemNotifications::formatForWindowsApp(
(string)$Row['Title'],
(string)($Row['Body'] ?? ''),
(string)$Row['Level']
);
return [
'id' => (int)$Row['ID'],
'title' => $Formatted['title'],
'body' => $Formatted['body'],
'full_body' => $Formatted['full_body'],
'level' => $Formatted['level'],
'sent_at' => (string)$Row['Sent_At'],
'delivered' => (bool)$Row['_delivered'],
];
}, $VisibleRows),
]);
}

private static function saveFilter(array $Body): void {
$Session = self::sessionRow((string)($Body['token'] ?? self::bearer()));

if ($Session === null) {
self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
}

$Settings = $Body['settings'] ?? [];

if (!is_array($Settings)) {
self::fail(422, 'invalid_settings', 'تنظیمات ارسال نشد.');
}

$UUID = (string)$Session['User_UUID'];
AppFilter::saveFromApp($UUID, $Settings);
self::ok(['settings' => self::filterPayload($UUID)]);
}

private static function getFilter(array $Body): void {
$Session = self::sessionRow((string)($Body['token'] ?? self::bearer()));

if ($Session === null) {
self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
}

self::ok(['settings' => self::filterPayload((string)$Session['User_UUID'])]);
}

private static function filterPayload(string $UUID): array {
$filter = AppFilter::loadEffective($UUID);
$filter['bypass'] = AppBypass::load($UUID);
$filter['user_settings'] = AppUserSettings::load($UUID);
return $filter;
}

private static function saveUserSettings(array $Body): void {
$Session = self::sessionRow((string)($Body['token'] ?? self::bearer()));
if ($Session === null) self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
$Settings = $Body['settings'] ?? $Body;
if (!is_array($Settings)) self::fail(422, 'invalid_settings', 'تنظیمات ارسال نشد.');
$UUID = (string)$Session['User_UUID'];
$Saved = AppUserSettings::save($UUID, $Settings, 'app');
self::ok(['settings' => $Saved, 'filter' => self::filterPayload($UUID)]);
}

private static function getUserSettings(array $Body): void {
$Session = self::sessionRow((string)($Body['token'] ?? self::bearer()));
if ($Session === null) self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
self::ok(['settings' => AppUserSettings::load((string)$Session['User_UUID'])]);
}

private static function saveBypass(array $Body): void {
$Session = self::sessionRow((string)($Body['token'] ?? self::bearer()));
if ($Session === null) self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
$settings = $Body['settings'] ?? null;
if (!is_array($settings)) self::fail(422, 'invalid_settings', 'تنظیمات ارسال نشد.');
$UUID = (string)$Session['User_UUID'];
AppBypass::save($UUID, $settings);
self::ok(['settings' => self::filterPayload($UUID)]);
}

private static function isNightlyReportEnabled(string $UUID, int $LinkedTg = 0): bool {
if ($LinkedTg > 0 && class_exists('Repository')) {
$ExplicitUser = method_exists('Repository', 'getSetting')
? trim((string)Repository::getSetting('Nightly_Report_User_' . $LinkedTg, ''))
: '';
if ($ExplicitUser !== '') {
return $ExplicitUser !== '0';
}
if ($UUID !== '' && $UUID !== '_' && method_exists('Repository', 'getSetting')) {
$ExplicitApp = trim((string)Repository::getSetting('Nightly_Report_App_' . $UUID, ''));
if ($ExplicitApp !== '') {
return $ExplicitApp !== '0';
}
}
if (method_exists('Repository', 'nightlyReportEnabled')) {
return Repository::nightlyReportEnabled($LinkedTg);
}
}
if ($UUID !== '' && $UUID !== '_' && class_exists('Repository') && method_exists('Repository', 'getSetting')) {
return (string)Repository::getSetting('Nightly_Report_App_' . $UUID, '1') !== '0';
}
return true;
}

private static function updateNightlyReport(array $Body): void {
$Session = self::sessionRow((string)($Body['token'] ?? self::bearer()));
if ($Session === null) {
self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
}
if (!array_key_exists('enabled', $Body)) {
self::fail(422, 'invalid_settings', 'وضعیت گزارش شبانه ارسال نشد.');
}
$RawEnabled = $Body['enabled'];
$Enabled = is_bool($RawEnabled)
? $RawEnabled
: !in_array(strtolower(trim((string)$RawEnabled)), ['0', 'false', 'off', 'no', ''], true);

$UUID = trim((string)($Session['User_UUID'] ?? ''));
$TelegramId = self::autoLinkTelegramOwner(
(string)($Session['Device_ID'] ?? ''),
$UUID,
(int)($Session['Telegram_ID'] ?? 0)
);
$BotUser = self::resolveBotUser($UUID, $TelegramId);
if ($TelegramId <= 0 && is_array($BotUser)) {
$TelegramId = (int)($BotUser['Telegram_ID'] ?? 0);
}
if ($UUID !== '' && $UUID !== '_' && class_exists('Repository') && method_exists('Repository', 'setSetting')) {
Repository::setSetting('Nightly_Report_App_' . $UUID, $Enabled ? '1' : '0');
}
if ($TelegramId > 0 && class_exists('Repository')) {
if (method_exists('Repository', 'setNightlyReportEnabled')) {
Repository::setNightlyReportEnabled($TelegramId, $Enabled);
} elseif (method_exists('Repository', 'setSetting')) {
Repository::setSetting('Nightly_Report_User_' . $TelegramId, $Enabled ? '1' : '0');
}
}
self::ok(['nightly_report_enabled' => $Enabled]);
}

private static function resolveBotUser(string $UUID, int $TelegramId = 0): ?array {
$Database = Database::getInstance();

if ($TelegramId > 0) {
$ByTg = $Database->fetch('SELECT * FROM `Users` WHERE `Telegram_ID` = ? LIMIT 1', [$TelegramId]);
if ($ByTg !== null) return $ByTg;
}

if ($UUID !== '' && $UUID !== '_') {
$ByUuid = $Database->fetch('SELECT * FROM `Users` WHERE `Client_ID` = ? LIMIT 1', [$UUID]);
if ($ByUuid !== null) return $ByUuid;
}

return null;
}

private static function syncChannelState(int $LinkedTg, string $UUID, ?array &$Account): ?array {
if ($LinkedTg <= 0 || !class_exists('ChannelMembership') || !method_exists('ChannelMembership', 'syncForApp')) {
return null;
}
try {
$State = ChannelMembership::syncForApp($LinkedTg, 30);
if (!empty($State['changed']) && $UUID !== '' && $UUID !== '_') {
$Fresh = PanelClient::get($UUID);
if (is_array($Fresh) && $Fresh !== []) {
$Account = $Fresh;
}
}
return $State;
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][App-Gateway][Channel] ' . $Error->getMessage());
return null;
}
}

private static function accountPayloadWithExtras(array $Account, string $UUID, int $LinkedTg = 0, ?array $ChannelState = null): array {
$Profile = AppFilter::accountPayload($Account);
if (trim((string)($Profile['telegram_id'] ?? '')) === '' && $LinkedTg > 0) {
$Profile['telegram_id'] = (string)$LinkedTg;
}
$BotUser = self::resolveBotUser($UUID, $LinkedTg);
$Timing = self::resolveTimingForApp($Account, $BotUser);
if ($Timing !== [] && !empty($Timing['exact'])) {
try {
$Zone = new DateTimeZone('Asia/Tehran');
$RawStart = trim((string)($Profile['start_date'] ?? ''));
$RawExp = trim((string)($Profile['expiry_date'] ?? ''));
$StartHasClock = $RawStart !== '' && preg_match('/^\d{4}-\d{2}-\d{2}$/', $RawStart) !== 1 && !preg_match('/^\d{4}-\d{2}-\d{2}[T\s]00:00:00/', $RawStart);
$ExpHasClock = $RawExp !== '' && preg_match('/^\d{4}-\d{2}-\d{2}$/', $RawExp) !== 1 && !preg_match('/^\d{4}-\d{2}-\d{2}[T\s]00:00:00/', $RawExp);
if ((int)($Timing['started_at'] ?? 0) > 0 && !$StartHasClock) {
$Profile['start_date'] = (new DateTimeImmutable('@' . (int)$Timing['started_at']))->setTimezone($Zone)->format('c');
}
if ((int)($Timing['expires_at'] ?? 0) > 0 && !$ExpHasClock) {
$Profile['expiry_date'] = (new DateTimeImmutable('@' . (int)$Timing['expires_at']))->setTimezone($Zone)->format('c');
}
} catch (Throwable) {}
}
if ($BotUser !== null) {
$RawName = trim((string)($Profile['name'] ?? ''));
$BotName = trim((string)($BotUser['Full_Name'] ?? ''));
if ($BotName !== '' && ($RawName === '' || $RawName === '_' || $RawName === 'کاربر' || $RawName === 'کاربر آمبرلا' || preg_match('/^user-[0-9]+$/', $RawName) === 1)) {
$Profile['name'] = $BotName;
}
if (trim((string)($Profile['phone'] ?? '')) === '' && trim((string)($BotUser['Phone'] ?? '')) !== '') {
$Profile['phone'] = trim((string)$BotUser['Phone']);
}
}
if (!self::isMeaningfulName((string)($Profile['name'] ?? ''))) {
$Best = self::resolveBestUserName(
(string)($Profile['name'] ?? ''),
trim((string)($Profile['phone'] ?? '')),
$UUID,
'',
$LinkedTg
);
if ($Best !== '') {
$Profile['name'] = $Best;
}
}
$ChannelStatus = 'member';
$ChannelGraceRemaining = 0;
$ChannelDisabled = false;
if (is_array($ChannelState)) {
$ChannelStatus = (string)($ChannelState['status'] ?? 'member');
$ChannelGraceRemaining = max(0, (int)($ChannelState['grace_remaining_seconds'] ?? 0));
$ChannelDisabled = !empty($ChannelState['disabled']);
} elseif ($BotUser !== null) {
$DisabledAt = (int)($BotUser['Channel_Client_Disabled_At'] ?? 0);
$GraceStartedAt = (int)($BotUser['Channel_Grace_Started_At'] ?? 0);
$ClientStatus = (string)($BotUser['Client_Status'] ?? '');
if ($DisabledAt > 0 || str_contains($ClientStatus, 'عدم عضویت')) {
$ChannelStatus = 'disabled';
$ChannelDisabled = true;
} elseif ($GraceStartedAt > 0) {
$GraceSeconds = Environment::getChannelGraceSeconds();
$ChannelStatus = 'grace';
$ChannelGraceRemaining = max(0, $GraceSeconds - max(0, time() - $GraceStartedAt));
}
}
$Profile['channel_status'] = $ChannelStatus;
$Profile['channel_grace_remaining_seconds'] = $ChannelGraceRemaining;
$Profile['channel_disabled'] = $ChannelDisabled;
$Profile['nightly_report_enabled'] = self::isNightlyReportEnabled($UUID, $LinkedTg);
$Base = PanelClient::accountBase($Account);
$Profile['account_base'] = $Base;
$Profile['subscription_url'] = self::subscriptionUrl($Account, $Base, $UUID);
$Profile['subscription_urls'] = self::subscriptionUrls($Account, $Base, $UUID);
$Profile['emergency_enabled'] = BotConfig::showEmergency();
return $Profile;
}

private static function syncLinkedBotUserFromPanel(string $UUID, int $LinkedTg, ?array &$Account): int {
if ($UUID === '' || $UUID === '_' || !is_array($Account) || $Account === []) {
return $LinkedTg;
}
$BotUser = self::resolveBotUser($UUID, $LinkedTg);
if ($BotUser === null) {
$CandidatePhone = \Helper::normalizePhone(trim((string)($Account['phone'] ?? '')) ?: trim((string)($Account['comment'] ?? '')));
if ($CandidatePhone !== '' && \Helper::validatePhone($CandidatePhone)) {
$ByPhone = Repository::findUserByPhone($CandidatePhone, 0);
$ExistingClient = trim((string)($ByPhone['Client_ID'] ?? ''));
if (!empty($ByPhone) && ($ExistingClient === '' || $ExistingClient === '_' || $ExistingClient === $UUID)) {
$BotUser = $ByPhone;
$FoundUid = (int)($ByPhone['Telegram_ID'] ?? 0);
if ($FoundUid > 0) {
self::syncBotUserClientId($FoundUid, $UUID);
$BotUser['Client_ID'] = $UUID;
try {
Database::getInstance()->execute(
'UPDATE `App_Devices` SET `Telegram_ID` = ? WHERE `User_UUID` = ? AND (`Telegram_ID` IS NULL OR `Telegram_ID` = 0)',
[$FoundUid, $UUID]
);
Database::getInstance()->execute(
'UPDATE `App_Sessions` SET `Telegram_ID` = ? WHERE `User_UUID` = ? AND (`Telegram_ID` IS NULL OR `Telegram_ID` = 0)',
[$FoundUid, $UUID]
);
} catch (Throwable) {}
}
}
}
}

if ($BotUser === null) {
try {
$Db = Database::getInstance();
$CandidateRow = $Db->fetch(
'SELECT `Telegram_ID` FROM `App_Devices` WHERE `User_UUID` = ? AND `Telegram_ID` > 0 ORDER BY `Is_Trusted` DESC, `ID` DESC LIMIT 1',
[$UUID]
);
if (!$CandidateRow) {
$CandidateRow = $Db->fetch(
'SELECT `Telegram_ID` FROM `App_Bot_Link_Requests` WHERE `User_UUID` = ? AND `Used_At` IS NOT NULL AND `Telegram_ID` > 0 ORDER BY `Used_At` DESC LIMIT 1',
[$UUID]
);
}
$CandidateUid = (int)($CandidateRow['Telegram_ID'] ?? 0);
if ($CandidateUid > 0) {
$MaybeUser = Repository::getUser($CandidateUid);
$MaybeClient = trim((string)($MaybeUser['Client_ID'] ?? ''));
if (!empty($MaybeUser) && ($MaybeClient === '' || $MaybeClient === '_' || $MaybeClient === $UUID)) {
$BotUser = $MaybeUser;
self::syncBotUserClientId($CandidateUid, $UUID);
$BotUser['Client_ID'] = $UUID;
}
}
} catch (Throwable) {}
}

if ($BotUser === null) {
return $LinkedTg;
}

$Uid = (int)($BotUser['Telegram_ID'] ?? 0);
$CurrentBotClient = trim((string)($BotUser['Client_ID'] ?? ''));
if ($Uid > 0 && ($CurrentBotClient === '' || $CurrentBotClient === '_')) {
self::syncBotUserClientId($Uid, $UUID);
$BotUser['Client_ID'] = $UUID;
}
if ($Uid > 0 && trim((string)($BotUser['Full_Name'] ?? '')) === '') {
$ResolvedBotName = self::resolveBestUserName(
trim((string)($Account['name'] ?? '')),
trim((string)($BotUser['Phone'] ?? '')),
$UUID,
'',
$Uid
);
if ($ResolvedBotName !== '') {
$BotUser['Full_Name'] = $ResolvedBotName;
try {
Database::getInstance()->execute(
'UPDATE `Users` SET `Full_Name` = ? WHERE `Telegram_ID` = ? AND (`Full_Name` IS NULL OR `Full_Name` = \'\')',
[$ResolvedBotName, $Uid]
);
} catch (Throwable) {}
}
}
$FullDeviceSyncName = trim((string)($BotUser['Full_Name'] ?? ''));
if (!self::isMeaningfulName($FullDeviceSyncName)) {
$FullDeviceSyncName = trim((string)($Account['name'] ?? ''));
}
if (self::isMeaningfulName($FullDeviceSyncName)) {
try {
Database::getInstance()->execute(
'UPDATE `App_Devices` SET `Full_Name` = ? WHERE `User_UUID` = ? AND (`Full_Name` IS NULL OR LENGTH(TRIM(`Full_Name`)) = 0)',
[$FullDeviceSyncName, $UUID]
);
} catch (Throwable) {}
}

if ($Uid > 0 && class_exists('Common') && method_exists('Common', 'syncSubscriptionFromServer')) {
try { Common::syncSubscriptionFromServer($BotUser, $Account); } catch (Throwable) {}
}

if ($Uid > 0 && (int)($Account['telegram_id'] ?? 0) === 0 && trim((string)($BotUser['Client_ID'] ?? '')) === $UUID) {
try {
$Updated = method_exists(PanelClient::class, 'linkTelegramId')
? PanelClient::linkTelegramId($UUID, $Uid, $Account)
: PanelClient::update($UUID, ['telegram_id' => $Uid]);
if (is_array($Updated) && (int)($Updated['telegram_id'] ?? 0) === $Uid) {
$Account['telegram_id'] = $Uid;
}
} catch (Throwable) {}
}

return $Uid > 0 ? $Uid : $LinkedTg;
}

private static function userHasActivePlan(?array $User, ?array $PanelAccount): bool {
if (is_array($PanelAccount) && $PanelAccount !== []) {
$Profile = AppFilter::accountPayload($PanelAccount);
$Active = !empty($Profile['is_active']) && !empty($Profile['enable']);
$Limit = (float)($Profile['usage_limit_GB'] ?? 0);
$Used = (float)($Profile['current_usage_GB'] ?? 0);
$HasQuota = $Limit <= 0 || $Used < $Limit;

$Expired = false;
$HasTerm = false;
$ExpiryRaw = trim((string)($Profile['expiry_date'] ?? ''));
$StartRaw = trim((string)($Profile['start_date'] ?? ''));
$Days = (int)($Profile['package_days'] ?? 0);

if ($ExpiryRaw !== '') {
$ExpTs = strtotime($ExpiryRaw);
if ($ExpTs !== false) {
$HasTerm = true;
$Expired = $ExpTs <= time();
}
} elseif ($StartRaw !== '' && $Days > 0) {
$Timing = self::resolveTimingForApp($PanelAccount, $User);
if ($Timing !== [] && (int)($Timing['expires_at'] ?? 0) > 0) {
$HasTerm = true;
$Expired = (int)$Timing['expires_at'] <= time();
} else {
$StartDate = substr($StartRaw, 0, 10);
try {
$Zone = new DateTimeZone('Asia/Tehran');
$Start = DateTimeImmutable::createFromFormat('!Y-m-d', $StartDate, $Zone);
if ($Start instanceof DateTimeImmutable) {
$End = $Start->modify('+' . $Days . ' days');
if ($End instanceof DateTimeImmutable) {
$HasTerm = true;
$Expired = $End->getTimestamp() <= time();
}
}
} catch (Throwable) {}
}
} elseif ($Days > 0) {
$HasTerm = true;
}

if ($Active && $HasTerm && !$Expired && $HasQuota) {
return true;
}
if ($HasTerm && ($Expired || !$HasQuota)) {
return false;
}
if (!$Active && $HasTerm && !$Expired && $HasQuota && $User !== null && trim((string)($User['Subscription'] ?? '')) !== '') {
return true;
}
return false;
}

if ($User !== null) {
$Sub = trim((string)($User['Subscription'] ?? ''));
$Exp = (int)($User['Expiration_Time_Stamp'] ?? 0);
if ($Sub !== '' && ($Exp <= 0 || $Exp > time())) {
return true;
}
}

return false;
}

private static function offersPayload(string $UUID, int $TelegramId = 0, ?array $PanelAccount = null): array {
$UUID = trim($UUID);
$Has_UUID = $UUID !== '' && $UUID !== '_';
$User = self::resolveBotUser($UUID, $TelegramId);
$Uid = (int)($User['Telegram_ID'] ?? $TelegramId);
$Blocked = (int)($User['Is_Blocked'] ?? 0) === 1;
$HasActive = self::userHasActivePlan($User, $PanelAccount);

$FreeKey = 'App_Free_Claimed_' . $UUID;
$FreeClaimed = ((int)($User['Free_Plan_Claimed'] ?? 0) === 1)
|| ($Has_UUID && trim((string)Repository::getSetting($FreeKey, '')) === '1');
$FreeAvailable = $Has_UUID && !$Blocked && !$HasActive && !$FreeClaimed;

$NowruzEnabled = BotConfig::isNowruzMenuEnabled();
$NowruzClaimed = $Has_UUID && BotConfig::hasClaimedNowruz($Uid, $UUID);
$NowruzAvailable = $Has_UUID && $NowruzEnabled && !$Blocked && !$HasActive && !$NowruzClaimed;

return [
'free_available' => $FreeAvailable,
'free_claimed' => $FreeClaimed,
'free_gb' => self::FREE_PLAN_GB,
'free_days' => self::FREE_PLAN_DAYS,
'nowruz_menu_enabled' => $NowruzEnabled,
'nowruz_available' => $NowruzAvailable,
'nowruz_claimed' => $NowruzClaimed,
'nowruz_gb' => 5,
'nowruz_days' => 13,
];
}

private static function walletUser(string $Token): array {
$Session = self::sessionRow($Token);
if ($Session === null) self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
$UUID = trim((string)($Session['User_UUID'] ?? ''));
if ($UUID === '' || $UUID === '_') self::fail(409, 'account_not_linked', 'برای استفاده از کیف پول، ابتدا حساب را از بخش عضویت به ربات متصل کنید.');
$SessionTg = (int)($Session['Telegram_ID'] ?? 0);
$User = self::resolveBotUser($UUID, $SessionTg);
if ($User === null || (string)($User['Client_ID'] ?? '') !== $UUID) {
$PanelAccount = PanelClient::get($UUID);
self::syncLinkedBotUserFromPanel($UUID, $SessionTg, $PanelAccount);
$User = self::resolveBotUser($UUID, $SessionTg);
}
if ($User === null || (string)($User['Client_ID'] ?? '') !== $UUID || (int)($User['Telegram_ID'] ?? 0) <= 0) {
self::fail(409, 'account_not_linked', 'برای استفاده از کیف پول، ابتدا حساب را از بخش عضویت به ربات متصل کنید.');
}
if ((int)($User['Is_Blocked'] ?? 0) === 1) self::fail(403, 'account_blocked', 'حساب کاربری شما غیرفعال است.');
return $User;
}

private static function walletPayload(int $UserId): array {
$Session = Repository::getUserSession($UserId);
$Pending = trim((string)($Session['Pending_Payment'] ?? ''));
$Parts = array_pad(explode('|', $Pending, 3), 3, '');
$PureTopup = $Pending !== '' && $Parts[0] === 'topup'
&& trim((string)($Session['Pending_Plan'] ?? '')) === ''
&& trim((string)($Session['Pending_Custom_Plan'] ?? '')) === ''
&& (float)($Session['Pending_Topup'] ?? 0) > 0;
$Url = '';
if ($PureTopup && Zarinpal::validAuthority($Parts[2])) {
$Url = Zarinpal::payLink(['BridgeUrl' => Zarinpal::bridgeUrl($Parts[2], $UserId), 'RedirectUrl' => Zarinpal::startPayUrl($Parts[2])]);
}
return [
'balance' => Repository::getBalance($UserId),
'min_topup' => SubscriptionFlow::appWalletTerms()['min_topup'],
'max_topup' => SubscriptionFlow::appWalletTerms()['max_topup'],
'payment_pending' => $Pending !== '',
'pending_id' => $Pending !== '' ? hash('sha256', $Pending) : '',
'pending_wallet_topup' => $PureTopup,
'pending_credit' => $PureTopup ? (float)$Session['Pending_Topup'] : 0,
'pending_amount' => $PureTopup ? (float)$Parts[1] : 0,
'checkout_url' => $Url,
];
}

private static function resolveTimingForApp(array $Account, ?array $BotUser = null): array {
if (class_exists('Common') && method_exists('Common', 'resolveServerSubscriptionTiming')) {
try {
return Common::resolveServerSubscriptionTiming($Account, $BotUser);
} catch (Throwable) {}
}

$Uuid = trim((string)($Account['uuid'] ?? ''));
$Days = (int)($Account['package_days'] ?? 0);
$StartRaw = trim((string)($Account['start_date'] ?? ''));
$StartDate = substr($StartRaw, 0, 10);
$ExpRaw = trim((string)($Account['expiry_date'] ?? ($Account['expire_date'] ?? ($Account['end_date'] ?? ''))));
try {
$Zone = new DateTimeZone('Asia/Tehran');
if ($ExpRaw !== '' && preg_match('/^\d{4}-\d{2}-\d{2}$/', $ExpRaw) !== 1 && !str_starts_with($ExpRaw, '0000-00-00') && !str_starts_with($ExpRaw, '0001-01-01')) {
$HasTz = str_contains($ExpRaw, 'Z') || str_contains($ExpRaw, 'z') || preg_match('/[+-]\d{2}:?\d{2}$/', $ExpRaw) === 1;
$ExpDt = ($HasTz ? new DateTimeImmutable($ExpRaw) : new DateTimeImmutable($ExpRaw, $Zone))->setTimezone($Zone);
$StartDt = $Days > 0 ? $ExpDt->modify('-' . $Days . ' days') : $ExpDt;
if ($StartDt instanceof DateTimeImmutable) {
return [
'start_date' => preg_match('/^\d{4}-\d{2}-\d{2}$/', $StartDate) === 1 ? $StartDate : $StartDt->format('Y-m-d'),
'package_days' => max(0, $Days),
'started_at' => $StartDt->getTimestamp(),
'expires_at' => $ExpDt->getTimestamp(),
'exact' => true,
];
}
}
if ($Uuid !== '' && class_exists('Repository') && method_exists('Repository', 'getSetting')) {
$Raw = trim((string)Repository::getSetting('Sub_Timing_' . $Uuid, ''));
if ($Raw !== '') {
$Saved = json_decode($Raw, true);
if (is_array($Saved) && (string)($Saved['start_date'] ?? '') === $StartDate && (int)($Saved['started_at'] ?? 0) > 0) {
$StartDt = (new DateTimeImmutable('@' . (int)$Saved['started_at']))->setTimezone($Zone);
$EndDt = ((int)($Saved['package_days'] ?? 0) === $Days && (int)($Saved['expires_at'] ?? 0) > $StartDt->getTimestamp())
? (new DateTimeImmutable('@' . (int)$Saved['expires_at']))->setTimezone($Zone)
: ($Days > 0 ? $StartDt->modify('+' . $Days . ' days') : null);
if ($EndDt instanceof DateTimeImmutable) {
return [
'start_date' => $StartDate,
'package_days' => $Days,
'started_at' => $StartDt->getTimestamp(),
'expires_at' => $EndDt->getTimestamp(),
'exact' => true,
];
}
}
}
}
$ExistingExp = is_array($BotUser) ? (int)($BotUser['Expiration_Time_Stamp'] ?? 0) : 0;
if ($ExistingExp > 0 && $Days > 0 && preg_match('/^\d{4}-\d{2}-\d{2}$/', $StartDate) === 1) {
$Midnight = DateTimeImmutable::createFromFormat('!Y-m-d', $StartDate, $Zone);
$CandEnd = (new DateTimeImmutable('@' . $ExistingExp))->setTimezone($Zone);
if ($Midnight instanceof DateTimeImmutable) {
$Expected = $Midnight->modify('+' . $Days . ' days');
if ($Expected instanceof DateTimeImmutable && $CandEnd->format('Y-m-d') === $Expected->format('Y-m-d') && $CandEnd->format('H:i:s') !== '00:00:00') {
$CandStart = $CandEnd->modify('-' . $Days . ' days');
if ($CandStart instanceof DateTimeImmutable) {
return [
'start_date' => $StartDate,
'package_days' => $Days,
'started_at' => $CandStart->getTimestamp(),
'expires_at' => $CandEnd->getTimestamp(),
'exact' => true,
];
}
}
}
}
} catch (Throwable) {}
return [];
}

private static function persistTimingForApp(string $Uuid, int $StartedAt, int $Days, string $StartDate = ''): array {
if (class_exists('Common') && method_exists('Common', 'recordSubscriptionTiming')) {
try {
return Common::recordSubscriptionTiming($Uuid, $StartedAt, $Days, $StartDate);
} catch (Throwable) {}
}
$Uuid = trim($Uuid);
if ($Uuid === '' || $Uuid === '_' || $StartedAt <= 0 || $Days <= 0) return [];
try {
$Zone = new DateTimeZone('Asia/Tehran');
$Start = (new DateTimeImmutable('@' . $StartedAt))->setTimezone($Zone);
$End = $Start->modify('+' . $Days . ' days');
if (!$End instanceof DateTimeImmutable) return [];
$Record = [
'uuid' => $Uuid,
'start_date' => preg_match('/^\d{4}-\d{2}-\d{2}$/', trim($StartDate)) === 1 ? trim($StartDate) : $Start->format('Y-m-d'),
'package_days' => $Days,
'started_at' => $Start->getTimestamp(),
'expires_at' => $End->getTimestamp(),
];
if (class_exists('Repository') && method_exists('Repository', 'setSetting')) {
Repository::setSetting('Sub_Timing_' . $Uuid, json_encode($Record, JSON_UNESCAPED_SLASHES) ?: '{}');
}
return $Record;
} catch (Throwable) {
return [];
}
}

private static function devicePlatformLabel(string $DeviceId = '', string $PlatformOverride = ''): string {
$Raw = trim($PlatformOverride);
if ($Raw === '' && $DeviceId !== '' && class_exists('Database')) {
try {
$Row = Database::getInstance()->fetch('SELECT `Platform` FROM `App_Devices` WHERE `Device_ID` = ? LIMIT 1', [$DeviceId]);
$Raw = trim((string)($Row['Platform'] ?? ''));
} catch (Throwable) {}
}
$Lower = strtolower($Raw);
if ($Lower !== '' && str_contains($Lower, 'android')) return 'اپلیکیشن اندروید';
if ($Lower !== '' && (str_contains($Lower, 'win') || str_contains($Lower, 'desktop'))) return 'نرم افزار ویندوز';
if ($Raw !== '' && method_exists('Helper', 'formatPlatform')) {
$Formatted = trim((string)Helper::formatPlatform($Raw));
if ($Formatted !== '' && $Formatted !== 'نامشخص') return $Formatted;
}
return 'برنامه آمبرلا';
}

private static function formatDateTimeLabelForTg(int $Stamp): string {
if ($Stamp <= 0) return 'نامشخص';
if (method_exists('Helper', 'formatExpirationDateTime')) {
return Helper::formatExpirationDateTime($Stamp);
}
if (method_exists('Helper', 'formatExpirationShort')) {
return Helper::formatExpirationShort($Stamp);
}
try {
return Helper::toPersian((new DateTimeImmutable('@' . $Stamp))->setTimezone(new DateTimeZone('Asia/Tehran'))->format('Y-m-d H:i'));
} catch (Throwable) {
return 'نامشخص';
}
}

private static function claimAppSettingOnce(string $Key, string $Value = '1'): bool {
if (!class_exists('Repository')) {
return false;
}
try {
if (method_exists('Repository', 'claimOnceNotice')) {
return Repository::claimOnceNotice($Key, $Value);
}
if (!method_exists('Repository', 'getSetting') || !method_exists('Repository', 'setSetting')) {
return false;
}
if (trim((string)Repository::getSetting($Key, '')) !== '') {
return false;
}
Repository::setSetting($Key, $Value);
return true;
} catch (Throwable) {
return false;
}
}

private static function notifyTelegramAppFreeSignup(
int $TelegramId,
string $UUID,
array $Account,
int $StartedAt,
int $ExpireStamp,
array $DeviceMeta = []
): void {
if ($TelegramId <= 0 || $UUID === '' || $UUID === '_') return;
$OnceKey = 'AppSignupTgNotice_' . $UUID;
if (!self::claimAppSettingOnce($OnceKey, (string)time())) return;
try {
$User = class_exists('Repository') && method_exists('Repository', 'getUser') ? (Repository::getUser($TelegramId) ?? []) : [];
$ChatId = (int)(($User['Chat_ID'] ?? 0) ?: $TelegramId);
if ($ChatId <= 0) return;
$FullName = trim((string)($User['Full_Name'] ?? ($Account['name'] ?? 'کاربر')));
$Frame = method_exists('Helper', 'frame')
? Helper::frame('کاربر', $FullName !== '' ? $FullName : 'کاربر', 'اشتراک رایگان خوش آمدگویی', $TelegramId)
: '';
$Footer = method_exists('Helper', 'userFooter') ? Helper::userFooter() : '';
$Platform = self::devicePlatformLabel(trim((string)($DeviceMeta['device_id'] ?? '')), trim((string)($DeviceMeta['platform'] ?? '')));
$Gb = (float)($Account['usage_limit_GB'] ?? self::FREE_PLAN_GB);
$Days = max(1, (int)($Account['package_days'] ?? self::FREE_PLAN_DAYS));
$GbLabel = method_exists('Helper', 'formatGB') ? Helper::formatGB($Gb) : Helper::toPersian((string)$Gb) . ' گیگابایت';
$DurationLabel = $Days === 1 ? '۱ روز (۲۴ ساعت)' : (method_exists('Helper', 'durationLabel') ? Helper::durationLabel($Days) : Helper::toPersian((string)$Days) . ' روز');
$StartDisplay = self::formatDateTimeLabelForTg($StartedAt);
$ExpDisplay = self::formatDateTimeLabelForTg($ExpireStamp);
$Text = $Frame
. "ثبت نام شما از طریق *{$Platform}* با موفقیت انجام و اشتراک رایگان خوش آمدگویی فعال گردید.\n"
. "\n"
. "نوع اشتراک: *اشتراک رایگان ۱ روزه*\n"
. "حجم اشتراک: *{$GbLabel}*\n"
. "مدت اعتبار: *{$DurationLabel}*\n"
. "شروع اعتبار: *{$StartDisplay}*\n"
. "پایان اعتبار: *{$ExpDisplay}*"
. $Footer;
$Buttons = class_exists('Menu') && method_exists('Menu', 'userHome')
? TelegramClient::inlineKeyboard([
[['text' => 'پروفایل کاربری', 'callback_data' => 'پروفایل کاربری']],
Menu::userHome(),
])
: TelegramClient::inlineKeyboard([
[['text' => 'پروفایل کاربری', 'callback_data' => 'پروفایل کاربری']],
]);
TelegramClient::sendMessage($ChatId, $Text, $Buttons);
if (class_exists('SystemNotifications') && method_exists('SystemNotifications', 'queue')) {
SystemNotifications::queue(
$TelegramId,
'اشتراک رایگان خوش آمدگویی فعال شد',
$GbLabel . ' · ' . $DurationLabel . ' · پایان اعتبار: ' . $ExpDisplay,
'app-signup-free:' . $UUID,
'success'
);
}
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][App-Signup-Notice] delivery failed: ' . $Error->getMessage());
}
}

private static function notifyTelegramAppClaim(
int $TelegramId,
string $UUID,
string $Type,
string $Name,
int $Gb,
int $Days,
float $UsageLimit,
int $StartedAt,
int $ExpireStamp,
string $DeviceId = ''
): void {
if ($TelegramId <= 0 || $UUID === '' || $UUID === '_') return;
try {
$User = class_exists('Repository') && method_exists('Repository', 'getUser') ? (Repository::getUser($TelegramId) ?? []) : [];
$ChatId = (int)(($User['Chat_ID'] ?? 0) ?: $TelegramId);
if ($ChatId <= 0) return;
$FullName = trim((string)($User['Full_Name'] ?? ($User['First_Name'] ?? 'کاربر')));
$Section = $Type === 'nowruz' ? 'اشتراک نوروزی' : 'اشتراک رایگان';
$Frame = method_exists('Helper', 'frame')
? Helper::frame('کاربر', $FullName !== '' ? $FullName : 'کاربر', $Section, $TelegramId)
: '';
$Footer = method_exists('Helper', 'userFooter') ? Helper::userFooter() : '';
$Platform = self::devicePlatformLabel($DeviceId);
$GbLabel = method_exists('Helper', 'formatGB') ? Helper::formatGB($UsageLimit) : Helper::toPersian((string)$UsageLimit) . ' گیگابایت';
$DurationLabel = $Days === 1 ? '۱ روز (۲۴ ساعت)' : (method_exists('Helper', 'durationLabel') ? Helper::durationLabel($Days) : Helper::toPersian((string)$Days) . ' روز');
$StartDisplay = self::formatDateTimeLabelForTg($StartedAt);
$ExpDisplay = self::formatDateTimeLabelForTg($ExpireStamp);
$Text = $Frame
. "اشتراک *{$Name}* شما از طریق *{$Platform}* با موفقیت فعال گردید.\n"
. "\n"
. "مدت اعتبار: *{$DurationLabel}*\n"
. "حجم اشتراک: *{$GbLabel}*\n"
. "شروع اعتبار: *{$StartDisplay}*\n"
. "پایان اعتبار: *{$ExpDisplay}*"
. $Footer;
$Buttons = class_exists('Menu') && method_exists('Menu', 'userHome')
? TelegramClient::inlineKeyboard([
[['text' => 'پروفایل کاربری', 'callback_data' => 'پروفایل کاربری']],
Menu::userHome(),
])
: TelegramClient::inlineKeyboard([
[['text' => 'پروفایل کاربری', 'callback_data' => 'پروفایل کاربری']],
]);
TelegramClient::sendMessage($ChatId, $Text, $Buttons);

$AdminIds = Context::administratorIds();
foreach ($AdminIds as $AdminId) {
if ($AdminId <= 0 || $AdminId === $TelegramId) continue;
$ClaimUsername = ltrim(trim((string)($User['Username'] ?? '')), '@');
$ClaimUsername = preg_match('/^[A-Za-z][A-Za-z0-9_]{2,63}$/', $ClaimUsername) === 1 ? $ClaimUsername : '';
$Mention = method_exists('Helper', 'mention') ? Helper::mention($FullName !== '' ? $FullName : 'کاربر', $TelegramId, $ClaimUsername) : $FullName;
$AdminFrame = method_exists('Helper', 'adminGreetingNamed')
? Helper::adminGreetingNamed((string)(Repository::getSetting('Admin_Full_Name') ?: Environment::getAdminFullName()), 'فعالسازی هدیه برنامه', $AdminId)
: '';
$AdminFooter = method_exists('Helper', 'adminFooter') ? Helper::adminFooter() : '';
TelegramClient::sendMessage($AdminId, $AdminFrame
. "دریافت اشتراک *{$Name}* از *{$Platform}*\n"
. "کاربر: {$Mention}\n"
. "آیدی: `" . (int)$TelegramId . "`\n"
. ($ClaimUsername !== '' ? "نام کاربری: @{$ClaimUsername}\n" : '')
. "حجم: *{$GbLabel}* | مدت: *{$DurationLabel}*\n"
. "انقضا: *{$ExpDisplay}*"
. $AdminFooter,
TelegramClient::inlineKeyboard([[['text' => 'مشاهده کاربر', 'url' => 'tg://user?id=' . $TelegramId]]])
);
}
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][App-Claim-Notice] delivery failed: ' . $Error->getMessage());
}
}

private static function syncAndNotifyAppSubscriptionState(
string $UUID,
int $LinkedTg,
array $PanelAccount,
array $Profile,
string $DeviceId = ''
): void {
if ($UUID === '' || $UUID === '_' || $LinkedTg <= 0) return;
try {
$User = self::resolveBotUser($UUID, $LinkedTg) ?? [];
$ChatId = (int)(($User['Chat_ID'] ?? 0) ?: $LinkedTg);
$FullName = trim((string)($User['Full_Name'] ?? ($Profile['name'] ?? 'کاربر')));
if ($FullName === '') $FullName = 'کاربر';
$Days = max(0, (int)($Profile['package_days'] ?? ($PanelAccount['package_days'] ?? 0)));
$SubName = trim((string)($User['Subscription'] ?? ''));
if ($SubName === '') {
$SubName = $Days === 1 ? '۱ روزه' : ($Days > 0 && method_exists('Helper', 'durationLabel') ? Helper::durationLabel($Days) : 'فعلی');
}

$Now = time();
$ExpStamp = 0;
$ExpIso = trim((string)($Profile['expiry_date'] ?? ''));
if ($ExpIso !== '') {
$Parsed = strtotime($ExpIso);
if ($Parsed !== false && $Parsed > 0) $ExpStamp = (int)$Parsed;
}
if ($ExpStamp <= 0) {
$ExpStamp = (int)($User['Expiration_Time_Stamp'] ?? 0);
}

$LimitGb = (float)($Profile['usage_limit_GB'] ?? ($PanelAccount['usage_limit_GB'] ?? 0));
$UsedGb = (float)($Profile['current_usage_GB'] ?? ($PanelAccount['current_usage_GB'] ?? 0));
$StartRaw = substr(trim((string)($Profile['start_date'] ?? ($PanelAccount['start_date'] ?? ''))), 0, 10);
$IsBlocked = (int)($User['Is_Blocked'] ?? 0) === 1;
if ($IsBlocked) return;

if ($ExpStamp > 0 && $ExpStamp <= $Now && $Days > 0) {
$EventSeed = $User !== [] ? ($User + ['Expiration_Time_Stamp' => $ExpStamp, 'Client_ID' => $UUID]) : ['Client_ID' => $UUID, 'Expiration_Time_Stamp' => $ExpStamp];
$ExpiredEvent = (class_exists('IppanelClient') && method_exists('IppanelClient', 'subscriptionEvent'))
? IppanelClient::subscriptionEvent('expired', $EventSeed)
: ('expired:' . $UUID . ':' . $ExpStamp);
$ExpireAppKey = 'ExpireNotice_' . hash('sha256', $LinkedTg . ':' . $ExpiredEvent . ':app');
$ExpireTgKey = 'ExpireNotice_' . hash('sha256', $LinkedTg . ':' . $ExpiredEvent . ':telegram');

$StillActiveOnPanel = !empty($PanelAccount['is_active']) && (!array_key_exists('enable', $PanelAccount) || !empty($PanelAccount['enable']));
$PanelDisabled = true;
if ($StillActiveOnPanel) {
$UpdatedOff = PanelClient::update($UUID, ['is_active' => false, 'enable' => false]);
$PanelDisabled = is_array($UpdatedOff) && $UpdatedOff !== [];
}
if ($User !== []) {
try {
Repository::updateUser($LinkedTg, [
'Client_Status' => 'غیر فعال',
'Server_Is_Active' => 0,
'Server_Enable' => 0,
'Expiration_Time_Stamp' => $ExpStamp,
]);
} catch (Throwable) {}
}

$ExpDisplay = self::formatDateTimeLabelForTg($ExpStamp);
if (self::claimAppSettingOnce($ExpireAppKey, '1') && class_exists('SystemNotifications') && method_exists('SystemNotifications', 'queue')) {
SystemNotifications::queue(
$LinkedTg,
'انقضای اشتراک',
'اشتراک ' . $SubName . ' شما در ' . $ExpDisplay . ' به پایان رسید؛ برای ادامه سرویس تمدید کنید.',
'expired:' . $ExpStamp,
'warning'
);
}
if ($ChatId > 0 && self::claimAppSettingOnce($ExpireTgKey, '1')) {
$Frame = method_exists('Helper', 'frame') ? Helper::frame('کاربر', $FullName, 'انقضای اشتراک', $LinkedTg) : '';
$Footer = method_exists('Helper', 'userFooter') ? Helper::userFooter() : '';
$StatusNotice = $PanelDisabled ? 'اتصال شما از سرور قطع گردید.' : 'اشتراک شما به اتمام رسید و به زودی از سرور قطع خواهد شد.';
$Buttons = class_exists('Menu') && method_exists('Menu', 'userHome')
? TelegramClient::inlineKeyboard([
[['text' => 'خرید یا تمدید اشتراک', 'callback_data' => 'user_subscriptions_menu']],
Menu::userHome(),
])
: TelegramClient::inlineKeyboard([
[['text' => 'خرید یا تمدید اشتراک', 'callback_data' => 'user_subscriptions_menu']],
]);
TelegramClient::sendMessage($ChatId, $Frame . "اشتراک *{$SubName}* شما به اتمام رسید.\n\nزمان پایان: *{$ExpDisplay}*\n{$StatusNotice}" . $Footer, $Buttons);
}
return;
}

$HasFiniteLimit = $LimitGb > 0.0 && $LimitGb < 9999.0;
if ($HasFiniteLimit && $UsedGb >= $LimitGb && ($ExpStamp <= 0 || $ExpStamp > $Now)) {
$QuotaEvent = $UUID . ':' . number_format($LimitGb, 2, '.', '') . ':' . $ExpStamp;
$QuotaAppKey = 'ExhaustedNotice_' . hash('sha256', $LinkedTg . ':' . $QuotaEvent . ':app');
$QuotaTgKey = 'ExhaustedNotice_' . hash('sha256', $LinkedTg . ':' . $QuotaEvent . ':telegram');
$FmtGb = static fn(float $V): string => method_exists('Helper', 'formatGB')
? Helper::formatGB($V)
: Helper::toPersian((string)round($V, 2)) . ' گیگابایت';
$LimitLabel = $FmtGb($LimitGb);
$UsedLabel = $FmtGb($UsedGb);
$ExpDisplay = $ExpStamp > 0 ? self::formatDateTimeLabelForTg($ExpStamp) : 'نامشخص';

if (self::claimAppSettingOnce($QuotaAppKey, '1') && class_exists('SystemNotifications') && method_exists('SystemNotifications', 'queue')) {
SystemNotifications::queue(
$LinkedTg,
'اتمام حجم اشتراک',
'حجم اشتراک ' . $SubName . ' شما (' . $LimitLabel . ') به پایان رسید؛ برای ادامه اتصال تمدید کنید.',
'exhausted:' . $QuotaEvent,
'warning'
);
}
if ($ChatId > 0 && self::claimAppSettingOnce($QuotaTgKey, '1')) {
$Frame = method_exists('Helper', 'frame') ? Helper::frame('کاربر', $FullName, 'اتمام حجم اشتراک', $LinkedTg) : '';
$Footer = method_exists('Helper', 'userFooter') ? Helper::userFooter() : '';
$Buttons = class_exists('Menu') && method_exists('Menu', 'userHome')
? TelegramClient::inlineKeyboard([
[['text' => 'خرید یا تمدید اشتراک', 'callback_data' => 'user_subscriptions_menu']],
Menu::userHome(),
])
: TelegramClient::inlineKeyboard([
[['text' => 'خرید یا تمدید اشتراک', 'callback_data' => 'user_subscriptions_menu']],
]);
TelegramClient::sendMessage($ChatId, $Frame
. "حجم اشتراک *{$SubName}* شما به پایان رسید و اتصال متوقف شده است.\n"
. "\n"
. "حجم کل بسته: *{$LimitLabel}*\n"
. "حجم مصرف شده: *{$UsedLabel}*\n"
. ($ExpStamp > 0 ? "پایان اعتبار: *{$ExpDisplay}*\n" : '')
. "\nبرای ادامه استفاده، اشتراک خود را تمدید یا بسته جدید تهیه کنید."
. $Footer, $Buttons);
}
return;
}

if ($ExpStamp > $Now && ($ExpStamp - $Now) <= 10800 && $Days > 0 && $Days <= 2) {
$ShortKey = 'ShortExpiryWarn_' . hash('sha256', $LinkedTg . ':' . $UUID . ':' . $ExpStamp);
$ExpDisplay = self::formatDateTimeLabelForTg($ExpStamp);
$RemText = method_exists('Helper', 'remainingDuration') ? Helper::remainingDuration($ExpStamp, 2) : 'کمتر از ۳ ساعت';
if ($ChatId > 0 && self::claimAppSettingOnce($ShortKey, '1')) {
$Frame = method_exists('Helper', 'frame') ? Helper::frame('کاربر', $FullName, 'یادآور پایان اشتراک', $LinkedTg) : '';
$Footer = method_exists('Helper', 'userFooter') ? Helper::userFooter() : '';
$Buttons = class_exists('Menu') && method_exists('Menu', 'userHome')
? TelegramClient::inlineKeyboard([
[['text' => 'خرید یا تمدید اشتراک', 'callback_data' => 'user_subscriptions_menu']],
Menu::userHome(),
])
: TelegramClient::inlineKeyboard([
[['text' => 'خرید یا تمدید اشتراک', 'callback_data' => 'user_subscriptions_menu']],
]);
TelegramClient::sendMessage($ChatId, $Frame
. "کمتر از ۳ ساعت تا پایان اشتراک *{$SubName}* شما باقی مانده است.\n"
. "زمان باقیمانده: *{$RemText}*\n"
. "پایان اعتبار: *{$ExpDisplay}*\n\n"
. "برای جلوگیری از قطع شدن اتصال، همین الان تمدید کنید."
. $Footer, $Buttons);
if (class_exists('SystemNotifications') && method_exists('SystemNotifications', 'queue')) {
SystemNotifications::queue(
$LinkedTg,
'هشدار پایان اشتراک',
'اشتراک ' . $SubName . ' شما در ' . $ExpDisplay . ' به پایان می رسد.',
'short-warn:' . $ExpStamp,
'warning'
);
}
}
}
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][App-State-Notify] failed: ' . $Error->getMessage());
}
}

private static function appPaymentNotice(int $TelegramId, string $Text, bool $IncludeVerifyButton = true, string $Section = 'پرداخت زرین پال'): void {
try {
$User = class_exists('Repository') && method_exists('Repository', 'getUser') ? Repository::getUser($TelegramId) : [];
$UserName = trim((string)($User['Full_Name'] ?? ($User['First_Name'] ?? '')));
$Frame = method_exists('Helper', 'frame')
? Helper::frame('کاربر', $UserName !== '' ? $UserName : 'کاربر', $Section, $TelegramId)
: '';
$Footer = method_exists('Helper', 'userFooter') ? Helper::userFooter() : '';
$Rows = $IncludeVerifyButton
? [
[['text' => 'بررسی پرداخت', 'callback_data' => 'بررسی پرداخت']],
[['text' => 'خرید و تمدید اشتراک', 'callback_data' => 'user_subscriptions_menu']],
]
: (class_exists('Menu') && method_exists('Menu', 'userHome')
? [
[['text' => 'پروفایل کاربری', 'callback_data' => 'پروفایل کاربری']],
Menu::userHome(),
]
: [
[['text' => 'پروفایل کاربری', 'callback_data' => 'پروفایل کاربری']],
]);
TelegramClient::sendMessage($TelegramId, $Frame . ' ' . $Text . $Footer, TelegramClient::inlineKeyboard($Rows));
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][App-Payment-Notice] delivery failed: ' . $Error->getMessage());
}
}

private static function walletStatus(): void {
$User = self::walletUser(self::bearer());
self::ok(self::walletPayload((int)$User['Telegram_ID']));
}

private static function walletTopup(array $Body): void {
$Token = (string)($Body['token'] ?? self::bearer());
$Session = self::sessionRow($Token);
$User = self::walletUser($Token);
$Raw = $Body['amount'] ?? null;
$Terms = SubscriptionFlow::appWalletTerms();
if (!(is_int($Raw) || (is_string($Raw) && preg_match('/^[0-9]{1,9}$/D', $Raw) === 1))) self::fail(422, 'invalid_topup', 'مبلغ شارژ باید عدد صحیح به تومان باشد.');
$Amount = (int)$Raw;
if ($Amount < $Terms['min_topup'] || $Amount > $Terms['max_topup']) self::fail(422, 'invalid_topup', 'مبلغ شارژ خارج از محدوده مجاز است.');
try { $Payment = SubscriptionFlow::startAppWalletTopup((int)$User['Telegram_ID'], $Amount); }
catch (Throwable $Error) {
$Code = $Error->getMessage();
if ($Code === 'payment_pending') self::fail(409, $Code, 'پرداخت قبلی در حال بررسی است؛ ابتدا همان پرداخت را تکمیل یا پیگیری کنید.');
if ($Code === 'purchase_busy') self::fail(409, $Code, 'درخواست دیگری در حال پردازش است؛ کمی بعد تلاش کنید.');
if ($Code === 'invalid_topup') self::fail(422, $Code, 'مبلغ شارژ خارج از محدوده مجاز است.');
if ($Code === 'gateway_unavailable') self::fail(503, $Code, 'درگاه پرداخت یا نشانی بازگشت تنظیم نشده است.');
error_log('[Umbrella-Bot][App-Wallet] order failed: ' . $Code);
self::fail(502, 'gateway_request_failed', 'ساخت درخواست پرداخت ناموفق بود؛ دوباره تلاش کنید.');
}
$Platform = self::devicePlatformLabel((string)($Session['Device_ID'] ?? ''));
$AmountLabel = method_exists('Helper', 'formatCurrency') ? Helper::formatCurrency((float)$Amount) : Helper::toPersian((string)$Amount) . ' تومان';
self::appPaymentNotice((int)$User['Telegram_ID'], "درخواست شارژ کیف پول به مبلغ *{$AmountLabel}* از *{$Platform}* ساخته شد. پس از تأیید درگاه، نتیجه در همین ربات اعلام می شود.");
self::ok(['status' => 'payment_required', 'pending_id' => self::walletPayload((int)$User['Telegram_ID'])['pending_id'], 'credit' => $Amount,
'gateway_amount' => (float)$Payment['Amount'], 'fee' => (float)($Payment['Fee'] ?? 0),
'checkout_url' => Zarinpal::payLink($Payment)]);
}

private static function walletCancel(array $Body): void {
$User = self::walletUser((string)($Body['token'] ?? self::bearer()));
$UserId = (int)$User['Telegram_ID'];
$Expected = (string)($Body['pending_id'] ?? '');
if (preg_match('/^[a-f0-9]{64}$/D', $Expected) !== 1) self::fail(422, 'invalid_payment', 'ابتدا وضعیت پرداخت را تازه سازی کنید.');
try { $Archived = SubscriptionFlow::cancelAppPayment($UserId, $Expected); }
catch (Throwable $Error) {
$Code = $Error->getMessage();
if ($Code === 'payment_cannot_cancel_safely') self::fail(409, $Code, 'این سفارش قدیمی اطلاعات کافی برای لغو امن ندارد؛ از پشتیبانی پیگیری کنید.');
if ($Code === 'purchase_busy' || $Code === 'payment_changed') self::fail(409, $Code, 'وضعیت سفارش تغییر کرده است؛ کیف پول را تازه سازی کنید.');
error_log('[Umbrella-Bot][Payment-Cancel] ' . $Code);
self::fail(503, 'cancel_failed', 'لغو ایمن انجام نشد؛ دوباره تلاش کنید.');
}
if ($Archived) self::appPaymentNotice($UserId, 'سفارش پرداخت در برنامه لغو شد. درگاه ممکن است همچنان باز باشد؛ پرداخت دیرهنگام پس از تأیید به کیف پول اضافه می شود.');
self::ok(self::walletPayload($UserId));
}

private static function walletVerify(array $Body): void {
$User = self::walletUser((string)($Body['token'] ?? self::bearer()));
$UserId = (int)$User['Telegram_ID'];
$Before = self::walletPayload($UserId);
if (!empty($Before['payment_pending'])) SubscriptionFlow::recoverPendingPayment($UserId);
self::ok(self::walletPayload($UserId));
}

private static function subscriptionPlans(): void {
$Session = self::sessionRow(self::bearer());
if ($Session === null) self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
$UUID = trim((string)($Session['User_UUID'] ?? ''));
if ($UUID === '' || $UUID === '_') self::fail(409, 'account_not_linked', 'حساب تلگرام و اشتراک این کاربر همگام نیست؛ ابتدا از ربات تلگرام وارد شوید.');
$SessionTg = (int)($Session['Telegram_ID'] ?? 0);
$User = self::resolveBotUser($UUID, $SessionTg);
if ($User === null || (string)($User['Client_ID'] ?? '') !== $UUID) {
$PanelAccount = PanelClient::get($UUID);
self::syncLinkedBotUserFromPanel($UUID, $SessionTg, $PanelAccount);
$User = self::resolveBotUser($UUID, $SessionTg);
}
if ($User === null || (string)($User['Client_ID'] ?? '') !== $UUID) {
self::fail(409, 'account_not_linked', 'حساب تلگرام و اشتراک این کاربر همگام نیست؛ ابتدا از ربات تلگرام وارد شوید.');
}
if ((int)($User['Is_Blocked'] ?? 0) === 1) self::fail(403, 'account_blocked', 'حساب کاربری شما غیرفعال است.');
self::ok([
'plans' => \SubscriptionFlow::appPlanCatalog(),
'custom' => \SubscriptionFlow::appCustomPlanTerms(),
'balance' => (int)round(\Repository::getBalance((int)$User['Telegram_ID'])),
'campaigns' => Commerce::activeCampaigns(),
'loyalty' => Commerce::loyaltyBalance((int)$User['Telegram_ID']),
'payment_methods' => ['auto', 'wallet', 'gateway', 'card'],
'card_available' => Commerce::cardDestination() !== null,
]);
}

private static function purchaseSubscription(array $Body): void {
$Session = self::sessionRow((string)($Body['token'] ?? self::bearer()));
if ($Session === null) self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
$UUID = trim((string)($Session['User_UUID'] ?? ''));
if ($UUID === '' || $UUID === '_') self::fail(409, 'account_not_linked', 'حساب تلگرام و اشتراک این کاربر همگام نیست؛ ابتدا از ربات تلگرام وارد شوید.');
$SessionTg = (int)($Session['Telegram_ID'] ?? 0);
$User = self::resolveBotUser($UUID, $SessionTg);
if ($User === null || (string)($User['Client_ID'] ?? '') !== $UUID) {
$PanelAccount = PanelClient::get($UUID);
self::syncLinkedBotUserFromPanel($UUID, $SessionTg, $PanelAccount);
$User = self::resolveBotUser($UUID, $SessionTg);
}
if ($User === null || (string)($User['Client_ID'] ?? '') !== $UUID) {
self::fail(409, 'account_not_linked', 'حساب تلگرام و اشتراک این کاربر همگام نیست؛ ابتدا از ربات تلگرام وارد شوید.');
}
$UserId = (int)($User['Telegram_ID'] ?? 0);
if ($UserId <= 0 || (int)($User['Is_Blocked'] ?? 0) === 1) self::fail(403, 'account_blocked', 'حساب کاربری شما غیرفعال است.');
$Type = strtolower(trim((string)($Body['type'] ?? 'ready')));
if (!in_array($Type, ['ready', 'custom'], true)) self::fail(422, 'invalid_plan', 'نوع پلن انتخابی معتبر نیست.');
if (trim((string)(Repository::getUserSession($UserId)['Pending_Payment'] ?? '')) !== '') self::fail(409, 'payment_pending', 'یک پرداخت دیگر در حال بررسی است؛ ابتدا همان پرداخت را تکمیل یا از ربات پیگیری کنید.');
$Phone = trim((string)($User['Phone'] ?? ''));
$FullName = trim((string)($User['Full_Name'] ?? ''));
if ($Phone === '' || $FullName === '') self::fail(409, 'profile_required', 'برای خرید، نام و شماره همراه را در پروفایل ربات ثبت کنید.');

$Month = '';
$Days = 0;
$GB = 0.0;
if ($Type === 'custom') {
$DaysRaw = $Body['days'] ?? null;
$GbRaw = $Body['gb'] ?? null;
if (!(is_int($DaysRaw) || (is_string($DaysRaw) && preg_match('/^[0-9]+$/D', trim($DaysRaw)) === 1))
|| !(is_int($GbRaw) || is_float($GbRaw) || (is_string($GbRaw) && is_numeric(trim($GbRaw))))) {
self::fail(422, 'invalid_custom_plan', 'مدت یا حجم پلن دلخواه معتبر نیست.');
}
$Days = (int)$DaysRaw;
$GB = (float)$GbRaw;
$Terms = \SubscriptionFlow::appCustomPlanTerms();
if (!is_finite($GB) || $Days < (int)$Terms['min_days'] || $Days > (int)$Terms['max_days']
|| $GB < (float)$Terms['min_gb'] || $GB > (float)$Terms['max_gb']) {
self::fail(422, 'invalid_custom_plan', 'مدت یا حجم پلن دلخواه خارج از محدوده مجاز است.');
}
$Price = (int)round($Days * (float)$Terms['day_rate']);
if ($Price <= 0) self::fail(422, 'custom_plan_unavailable', 'تعرفه پلن دلخواه در حال حاضر قابل محاسبه نیست.');
$Plan = [
'type' => 'custom',
'name' => 'اشتراک ' . \Helper::toPersian((string)$Days) . ' روزه - ' . \Helper::formatGB($GB),
'days' => $Days, 'gb' => $GB, 'price' => $Price];
} else {
$Month = trim((string)($Body['month'] ?? ''));
$Plans = array_column(\SubscriptionFlow::appPlanCatalog(), null, 'month');
if (!isset($Plans[$Month])) self::fail(422, 'invalid_plan', 'پلن انتخابی معتبر یا قابل فروش نیست.');
$Plan = $Plans[$Month];
$Price = (int)$Plan['price'];
}

$Quote = $Body['quoted_price'] ?? null;
if ($Quote !== null && !(is_int($Quote) && $Quote > 0)) self::fail(422, 'invalid_quote', 'قیمت انتخابی معتبر نیست؛ تعرفه را تازه سازی کنید.');
if ($Quote !== null && $Quote !== $Price) self::fail(409, 'price_changed', 'تعرفه تغییر کرده است؛ پلن ها را تازه سازی و دوباره تأیید کنید.');

$Balance = \Repository::getBalance($UserId);
$Platform = self::devicePlatformLabel((string)($Session['Device_ID'] ?? ''));
$PlanName = (string)($Plan['name'] ?? 'اشتراک');
$Payment_Method = strtolower(trim((string)($Body['payment_method'] ?? 'auto')));
if (!in_array($Payment_Method, ['auto', 'wallet', 'gateway', 'card'], true)) {
self::fail(422, 'invalid_payment_method', 'روش پرداخت انتخابی معتبر نیست.');
}
$Discount_Code = trim((string)($Body['discount_code'] ?? ''));
$Loyalty_Points = max(0, (int)($Body['loyalty_points'] ?? 0));
if ($Payment_Method === 'card' && ($Discount_Code !== '' || $Loyalty_Points > 0)) {
self::fail(422, 'discount_not_supported_card', 'کد تخفیف و امتیاز وفاداری در پرداخت کارت به کارت قابل اعمال نیست؛ روش کیف پول یا درگاه را انتخاب کنید.');
}
try {
$Commerce_Quote = Commerce::quote($UserId, $Price, $Discount_Code, $Loyalty_Points);
} catch (Throwable $Error) {
self::commerceFail($Error);
}
$Payable = (int)$Commerce_Quote['payable'];

if ($Payment_Method === 'card') {
$Destination = Commerce::cardDestination();
if ($Destination === null) {
self::fail(503, 'card_not_configured', 'پرداخت کارت به کارت هنوز توسط مدیریت تنظیم نشده است.');
}
self::ok([
'status' => 'card_payment_required',
'payment_method' => 'card',
'amount' => $Payable,
'price' => $Price,
'quote' => $Commerce_Quote,
'plan' => $Plan,
'destination' => $Destination,
'submit_route' => 'commerce/card/submit',
'message' => 'مبلغ را کارت به کارت کنید و سپس کد پیگیری و چهار رقم آخر کارت را ثبت کنید؛ پس از تأیید مدیریت اشتراک فعال می شود.',
]);
}

$Use_Wallet = $Payment_Method === 'wallet' || ($Payment_Method === 'auto' && $Balance >= $Payable);
if ($Payment_Method === 'wallet' && $Balance < $Payable) {
self::fail(409, 'insufficient_wallet', 'موجودی کیف پول کافی نیست؛ کیف پول را شارژ کنید یا پرداخت مستقیم از درگاه را انتخاب کنید.', ['quote' => $Commerce_Quote, 'balance' => (int)round($Balance)]);
}

try {
$Reserved = Commerce::reserveQuote($UserId, $Commerce_Quote, 'purchase');
} catch (Throwable $Error) {
self::commerceFail($Error);
}

if ($Payable === 0 || $Use_Wallet) {
try {
$Result = $Payable === 0
? \SubscriptionFlow::activatePaidPlan($UserId, $Month, $Days, $GB)
: ($Type === 'custom'
? \SubscriptionFlow::purchaseCustomFromAppWallet($UserId, $Days, $GB, $Quote, $Payable)
: \SubscriptionFlow::purchaseFromAppWallet($UserId, $Month, $Quote, $Payable));
} catch (Throwable $Error) {
try { Commerce::releasePendingQuote($UserId); } catch (Throwable) {}
$Code = $Error->getMessage();
if ($Code === 'price_changed') self::fail(409, 'price_changed', 'تعرفه تغییر کرده است؛ پلن ها را تازه سازی و دوباره تأیید کنید.');
if ($Code === 'invalid_custom_plan' || $Code === 'custom_plan_unavailable') self::fail(422, $Code, 'تعرفه یا محدوده پلن دلخواه تغییر کرده است؛ پلن ها را تازه سازی کنید.');
if ($Code === 'payment_pending') self::fail(409, 'payment_pending', 'یک پرداخت دیگر در حال بررسی است؛ ابتدا همان پرداخت را تکمیل یا از ربات پیگیری کنید.');
if ($Code === 'wallet_changed') self::fail(409, 'wallet_changed', 'موجودی کیف پول هم زمان تغییر کرده است؛ کیف پول را تازه سازی کنید.');
if ($Code === 'purchase_busy') self::fail(409, 'busy', 'درخواست خرید دیگری در حال پردازش است؛ چند ثانیه صبر کنید.');
error_log('[Umbrella-Bot][App-Purchase] wallet activation failed for user ' . $UserId . ': ' . $Code);
self::fail(502, 'activation_failed', 'فعال سازی از کیف پول تأیید نشد؛ موجودی و اشتراک را تازه سازی کنید.');
}
$Final = null;
try {
$Final = Commerce::finalizePendingQuote($UserId, 'wallet:' . $Reserved['quote_id'], 'خرید ' . $PlanName, $Payable === 0 ? 'discount' : 'wallet');
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][Commerce] wallet finalize failed: ' . $Error->getMessage());
}
$PriceLabel = method_exists('Helper', 'formatCurrency') ? Helper::formatCurrency((float)$Payable) : Helper::toPersian((string)$Payable) . ' تومان';
$NewBalanceLabel = method_exists('Helper', 'formatCurrency') ? Helper::formatCurrency((float)$Result['balance']) : Helper::toPersian((string)round((float)$Result['balance'])) . ' تومان';
$ExpDisplay = self::formatDateTimeLabelForTg((int)($Result['expires_at'] ?? 0));
self::appPaymentNotice(
$UserId,
"خرید *{$PlanName}* از طریق *{$Platform}* با موجودی کیف پول انجام و اشتراک فعال شد.\n"
. "مبلغ کسرشده: *{$PriceLabel}*\n"
. "موجودی باقیمانده: *{$NewBalanceLabel}*\n"
. "پایان اعتبار: *{$ExpDisplay}*",
false,
'خرید اشتراک از برنامه'
);
if (class_exists('SystemNotifications') && method_exists('SystemNotifications', 'queue')) {
SystemNotifications::queue(
$UserId,
'اشتراک فعال شد',
$PlanName . ' · پرداخت از کیف پول: ' . $PriceLabel . ' · اعتبار: ' . $ExpDisplay,
'app-wallet-purchase:' . (int)($Result['expires_at'] ?? time()) . ':' . md5($PlanName),
'success'
);
}
self::ok([
'status' => 'activated',
'payment_method' => $Payable === 0 ? 'discount' : 'wallet',
'balance' => (int)round($Result['balance']),
'expires_at' => $Result['expires_at'],
'price' => $Price,
'payable' => $Payable,
'quote' => $Commerce_Quote,
'invoice' => $Final['invoice'] ?? null,
'loyalty_earned' => $Final['loyalty_earned'] ?? 0,
'message' => 'اشتراک با موجودی کیف پول مشترک فعال شد.',
]);
}

try {
$Gateway_Amount = $Payment_Method === 'gateway' ? $Payable : null;
$Payment = $Type === 'custom'
? \SubscriptionFlow::startAppCustomCheckout($UserId, $Days, $GB, $Quote, $Payable, $Gateway_Amount)
: \SubscriptionFlow::startAppCheckout($UserId, $Month, $Quote, $Payable, $Gateway_Amount);
} catch (Throwable $Error) {
try { Commerce::releasePendingQuote($UserId); } catch (Throwable) {}
$Code = $Error->getMessage();
if ($Code === 'price_changed') self::fail(409, 'price_changed', 'تعرفه تغییر کرده است؛ پلن ها را تازه سازی و دوباره تأیید کنید.');
if ($Code === 'invalid_custom_plan' || $Code === 'custom_plan_unavailable') self::fail(422, $Code, 'تعرفه یا محدوده پلن دلخواه تغییر کرده است؛ پلن ها را تازه سازی کنید.');
if ($Code === 'payment_pending') self::fail(409, 'payment_pending', 'یک پرداخت دیگر در حال بررسی است؛ ابتدا همان پرداخت را تکمیل یا از ربات پیگیری کنید.');
if ($Code === 'purchase_busy') self::fail(409, 'busy', 'درخواست خرید دیگری در حال پردازش است؛ چند ثانیه صبر کنید.');
if ($Code === 'wallet_changed') self::fail(409, 'wallet_changed', 'موجودی یا قیمت پلن هم زمان تغییر کرده است؛ تعرفه و کیف پول را تازه سازی کنید.');
if ($Code === 'below_gateway_minimum') self::fail(422, 'below_gateway_minimum', 'مبلغ کسری از حداقل پرداخت درگاه کمتر است؛ کیف پول را از ربات شارژ کنید یا پلن دیگری برگزینید.');
if ($Code === 'gateway_unavailable') self::fail(503, 'gateway_unavailable', 'درگاه پرداخت یا نشانی بازگشت تنظیم نشده است.');
error_log('[Umbrella-Bot][App-Purchase] gateway order creation failed for user ' . $UserId . ': ' . $Code);
self::fail(502, 'gateway_request_failed', 'ساخت درخواست پرداخت انجام نشد؛ دوباره تلاش کنید.');
}
$FinalAmount = (float)($Payment['Amount'] ?? ($Payable - $Balance));
$PayLabel = method_exists('Helper', 'formatCurrency') ? Helper::formatCurrency($FinalAmount) : Helper::toPersian((string)round($FinalAmount)) . ' تومان';
self::appPaymentNotice($UserId, "درخواست پرداخت *{$PlanName}* از *{$Platform}* (مبلغ درگاه: *{$PayLabel}*) ساخته شد. پس از تأیید درگاه، نتیجه در همین ربات اعلام می شود.");
self::ok([
'status' => 'payment_required',
'payment_method' => $Payment_Method === 'gateway' ? 'gateway' : 'auto',
'checkout_url' => \Zarinpal::payLink($Payment),
'price' => $Price,
'payable' => $Payable,
'quote' => $Commerce_Quote,
'balance' => (int)($Payment['Wallet_Balance'] ?? $Balance),
'gateway_amount' => (int)round($FinalAmount),
'fee' => (int)round((float)($Payment['Fee'] ?? 0)),
'plan' => $Plan,
]);
}

private static function commerceUser(array $Body = []): array {
return self::walletUser((string)($Body['token'] ?? self::bearer()));
}

private static function commerceAdmin(array $Body = []): int {
$Session = self::sessionRow((string)($Body['token'] ?? self::bearer()));
if ($Session === null) self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
if (!self::isAdministratorSession($Session)) self::fail(403, 'admin_only', 'این بخش فقط برای مدیریت است.');
$Admin_ID = (int)($Session['Telegram_ID'] ?? 0);
return $Admin_ID > 0 ? $Admin_ID : Environment::getAdminUserId();
}

private static function commerceFail(Throwable $Error): void {
$Code = $Error->getMessage();
$Map = [
'discount_not_found' => [404, 'کد تخفیف پیدا نشد.'],
'discount_not_applicable' => [422, 'کد تخفیف برای این خرید قابل استفاده نیست یا منقضی شده است.'],
'discount_exhausted' => [409, 'ظرفیت کد تخفیف تمام شده است.'],
'loyalty_changed' => [409, 'امتیاز وفاداری هم زمان تغییر کرده است؛ دوباره تلاش کنید.'],
'quote_pending' => [409, 'یک سفارش پرداخت دیگر در حال بررسی است؛ ابتدا همان سفارش را تکمیل یا لغو کنید.'],
'referral_not_found' => [404, 'کد معرف پیدا نشد.'],
'referral_self' => [422, 'استفاده از کد معرف خودتان ممکن نیست.'],
'referral_already_applied' => [409, 'قبلا یک کد معرف برای این حساب ثبت شده است.'],
'gift_not_found' => [404, 'کد هدیه پیدا نشد.'],
'gift_used' => [409, 'کد هدیه قبلا استفاده شده است.'],
'gift_expired' => [410, 'کد هدیه منقضی شده است.'],
'invalid_family_member' => [422, 'نام یا شماره موبایل عضو خانواده معتبر نیست.'],
'family_limit' => [409, 'سقف اعضای خانواده تکمیل شده است.'],
'family_duplicate' => [409, 'این شماره قبلا در خانواده ثبت شده است.'],
'family_self' => [422, 'خودتان را نمی توانید به عنوان عضو خانواده اضافه کنید.'],
'card_not_configured' => [503, 'پرداخت کارت به کارت هنوز توسط مدیریت تنظیم نشده است.'],
'invalid_card_receipt' => [422, 'کد پیگیری یا چهار رقم آخر کارت معتبر نیست.'],
'invalid_amount' => [422, 'مبلغ معتبر نیست.'],
'card_payment_not_found' => [404, 'پرداخت کارت به کارت پیدا نشد.'],
'invalid_port_request' => [422, 'پروتکل یا پورت درخواستی معتبر نیست؛ پورت باید بین ۱۰۲۴ تا ۶۵۵۳۵ باشد.'],
'port_request_not_found' => [404, 'درخواست پورت پیدا نشد.'],
'invalid_discount_code' => [422, 'کد تخفیف معتبر نیست.'],
'invalid_discount_value' => [422, 'مقدار تخفیف معتبر نیست.'],
'invalid_discount_window' => [422, 'بازه زمانی کمپین معتبر نیست.'],
];
if (isset($Map[$Code])) self::fail($Map[$Code][0], $Code, $Map[$Code][1]);
error_log('[Umbrella-Bot][Commerce-Gateway] ' . $Code);
self::fail(500, 'commerce_error', 'انجام درخواست ممکن نشد؛ کمی بعد دوباره تلاش کنید.');
}

private static function commerceCampaigns(): void {
$User = self::commerceUser();
self::ok([
'campaigns' => Commerce::activeCampaigns(),
'discounts' => Commerce::listDiscounts(true),
'loyalty' => Commerce::loyaltyBalance((int)$User['Telegram_ID']),
]);
}

private static function commerceDiscountValidate(array $Body): void {
$User = self::commerceUser($Body);
$Price = (int)($Body['price'] ?? 0);
if ($Price <= 0) self::fail(422, 'invalid_price', 'مبلغ خرید معتبر نیست.');
try {
$Quote = Commerce::quote((int)$User['Telegram_ID'], $Price, (string)($Body['discount_code'] ?? ''), (int)($Body['loyalty_points'] ?? 0));
} catch (Throwable $Error) {
self::commerceFail($Error);
}
self::ok(['quote' => $Quote]);
}

private static function subscriptionQuote(array $Body): void {
$User = self::commerceUser($Body);
$Type = strtolower(trim((string)($Body['type'] ?? 'ready')));
if ($Type === 'custom') {
$Days = (int)($Body['days'] ?? 0);
$Terms = SubscriptionFlow::appCustomPlanTerms();
if ($Days < (int)$Terms['min_days'] || $Days > (int)$Terms['max_days']) self::fail(422, 'invalid_custom_plan', 'مدت پلن دلخواه خارج از محدوده مجاز است.');
$Price = (int)round($Days * (float)$Terms['day_rate']);
$Plan = ['type' => 'custom', 'days' => $Days, 'gb' => (float)($Body['gb'] ?? 0), 'price' => $Price];
} else {
$Month = trim((string)($Body['month'] ?? ''));
$Plans = array_column(SubscriptionFlow::appPlanCatalog(), null, 'month');
if (!isset($Plans[$Month])) self::fail(422, 'invalid_plan', 'پلن انتخابی معتبر یا قابل فروش نیست.');
$Plan = $Plans[$Month];
$Price = (int)$Plan['price'];
}
try {
$Quote = Commerce::quote((int)$User['Telegram_ID'], $Price, (string)($Body['discount_code'] ?? ''), (int)($Body['loyalty_points'] ?? 0));
} catch (Throwable $Error) {
self::commerceFail($Error);
}
self::ok([
'plan' => $Plan,
'quote' => $Quote,
'balance' => (int)round(Repository::getBalance((int)$User['Telegram_ID'])),
'payment_methods' => ['auto', 'wallet', 'gateway', 'card'],
'card_available' => Commerce::cardDestination() !== null,
'campaigns' => Commerce::activeCampaigns(),
]);
}

private static function renewalOffer(): void {
$User = self::commerceUser();
$User_ID = (int)$User['Telegram_ID'];
$Expires = (int)($User['Expiration_Time_Stamp'] ?? 0);
$Offer = Commerce::expiryOffer($Expires);
$Code = $Offer['eligible'] ? Commerce::ensureExpiryOfferCode($User_ID, $Expires) : null;
self::ok([
'expires_at' => $Expires,
'offer' => $Offer,
'discount' => $Code,
'campaigns' => Commerce::activeCampaigns(),
'plans' => SubscriptionFlow::appPlanCatalog(),
]);
}

private static function commerceReferral(): void {
$User = self::commerceUser();
self::ok(['referral' => Commerce::referralStatus((int)$User['Telegram_ID'])]);
}

private static function commerceReferralApply(array $Body): void {
$User = self::commerceUser($Body);
try {
$Applied = Commerce::applyReferral((int)$User['Telegram_ID'], (string)($Body['code'] ?? ''));
} catch (Throwable $Error) {
self::commerceFail($Error);
}
self::ok(['applied' => $Applied, 'referral' => Commerce::referralStatus((int)$User['Telegram_ID'])]);
}

private static function commerceLoyalty(): void {
$User = self::commerceUser();
self::ok(['loyalty' => Commerce::loyaltyBalance((int)$User['Telegram_ID'])]);
}

private static function commerceInvoices(): void {
$User = self::commerceUser();
self::ok(['invoices' => Commerce::listInvoices((int)$User['Telegram_ID'], 50)]);
}

private static function commerceGiftPurchase(array $Body): void {
$User = self::commerceUser($Body);
$User_ID = (int)$User['Telegram_ID'];
$Month = trim((string)($Body['month'] ?? ''));
$Days = (int)($Body['days'] ?? 0);
$GB = (float)($Body['gb'] ?? 0);
if ($Month !== '') {
$Plans = array_column(SubscriptionFlow::appPlanCatalog(), null, 'month');
if (!isset($Plans[$Month])) self::fail(422, 'invalid_plan', 'پلن هدیه معتبر یا قابل فروش نیست.');
$Price = (int)$Plans[$Month]['price'];
$Days = (int)$Plans[$Month]['days'];
$GB = (float)$Plans[$Month]['gb'];
$Plan_Name = (string)$Plans[$Month]['name'];
} else {
$Terms = SubscriptionFlow::appCustomPlanTerms();
if ($Days < (int)$Terms['min_days'] || $Days > (int)$Terms['max_days']
|| $GB < (float)$Terms['min_gb'] || $GB > (float)$Terms['max_gb']) {
self::fail(422, 'invalid_custom_plan', 'پلن دلخواه هدیه خارج از محدوده مجاز است.');
}
$Price = (int)round($Days * (float)$Terms['day_rate']);
$Plan_Name = 'اشتراک دلخواه هدیه';
}
try {
$Quote = Commerce::quote($User_ID, $Price, (string)($Body['discount_code'] ?? ''), (int)($Body['loyalty_points'] ?? 0));
} catch (Throwable $Error) {
self::commerceFail($Error);
}
$Payable = (int)$Quote['payable'];
if (Repository::getBalance($User_ID) < $Payable) {
self::fail(409, 'insufficient_wallet', 'موجودی کیف پول برای خرید هدیه کافی نیست؛ ابتدا کیف پول را شارژ کنید.', ['quote' => $Quote]);
}
try {
$Reserved = Commerce::reserveQuote($User_ID, $Quote, 'gift');
} catch (Throwable $Error) {
self::commerceFail($Error);
}
$Charged = false;
try {
if ($Payable > 0) {
if (!Repository::removeMoney($User_ID, $Payable, 'خرید اشتراک هدیه - پرداخت از کیف پول', 'app')) throw new RuntimeException('wallet_changed');
$Charged = true;
}
$Gift = Commerce::createGift($User_ID, $Month, $Days, $GB, $Price);
$Final = Commerce::finalizePendingQuote($User_ID, 'gift:' . $Reserved['quote_id'], 'خرید هدیه ' . $Plan_Name, 'wallet');
} catch (Throwable $Error) {
if ($Charged) Repository::addMoney($User_ID, $Payable, 'بازگشت وجه خرید هدیه (خطا)', 'app');
try { Commerce::releasePendingQuote($User_ID); } catch (Throwable) {}
self::commerceFail($Error);
}
self::ok([
'status' => 'gift_created',
'gift' => $Gift,
'quote' => $Quote,
'invoice' => $Final['invoice'] ?? null,
'balance' => (int)round(Repository::getBalance($User_ID)),
]);
}

private static function commerceGiftRedeem(array $Body): void {
$User = self::commerceUser($Body);
$User_ID = (int)$User['Telegram_ID'];
$Code = (string)($Body['gift_code'] ?? $Body['code'] ?? '');
try {
$Gift = Commerce::claimGift($Code, $User_ID);
} catch (Throwable $Error) {
self::commerceFail($Error);
}
try {
$Result = SubscriptionFlow::activatePaidPlan($User_ID, (string)$Gift['Plan_Month'], (int)$Gift['Days'], (float)$Gift['GB']);
Commerce::completeGift($Code, $User_ID);
$Invoice = Commerce::issueInvoice($User_ID, 'gift_redeem', 'فعال سازی اشتراک هدیه', (int)$Gift['Price'], (int)$Gift['Price'], 0, 'gift', 'gift-redeem:' . substr(hash('sha256', strtoupper(trim($Code))), 0, 24));
} catch (Throwable $Error) {
try { Commerce::releaseGift($Code, $User_ID); } catch (Throwable) {}
error_log('[Umbrella-Bot][Commerce] gift redeem failed: ' . $Error->getMessage());
self::fail(502, 'activation_failed', 'فعال سازی هدیه تأیید نشد؛ کد هدیه مصرف نشده است و می توانید دوباره تلاش کنید.');
}
self::ok(['status' => 'activated', 'expires_at' => $Result['expires_at'], 'invoice' => $Invoice]);
}

private static function commerceGifts(): void {
$User = self::commerceUser();
self::ok(['gifts' => Commerce::listGifts((int)$User['Telegram_ID'])]);
}

private static function commerceFamily(): void {
$User = self::commerceUser();
self::ok(['family' => Commerce::familyList((int)$User['Telegram_ID']), 'limit' => Commerce::familyLimit()]);
}

private static function commerceFamilyAdd(array $Body): void {
$User = self::commerceUser($Body);
try {
$Member = Commerce::familyAdd((int)$User['Telegram_ID'], (string)($Body['name'] ?? ''), (string)($Body['phone'] ?? ''));
} catch (Throwable $Error) {
self::commerceFail($Error);
}
self::ok(['member' => $Member, 'family' => Commerce::familyList((int)$User['Telegram_ID'])]);
}

private static function commerceFamilyRemove(array $Body): void {
$User = self::commerceUser($Body);
$Removed = Commerce::familyRemove((int)$User['Telegram_ID'], (int)($Body['id'] ?? 0));
if (!$Removed) self::fail(404, 'family_not_found', 'عضو خانواده پیدا نشد.');
self::ok(['family' => Commerce::familyList((int)$User['Telegram_ID'])]);
}

private static function commerceCardInfo(): void {
self::commerceUser();
$Destination = Commerce::cardDestination();
self::ok(['available' => $Destination !== null, 'destination' => $Destination]);
}

private static function commerceCardSubmit(array $Body): void {
$User = self::commerceUser($Body);
try {
$Payment = Commerce::submitCardPayment(
(int)$User['Telegram_ID'],
(int)($Body['amount'] ?? 0),
(string)($Body['purpose'] ?? 'wallet'),
(string)($Body['month'] ?? ''),
(int)($Body['days'] ?? 0),
(float)($Body['gb'] ?? 0),
(string)($Body['tracking_code'] ?? ''),
(string)($Body['last4'] ?? '')
);
} catch (Throwable $Error) {
self::commerceFail($Error);
}
self::appPaymentNotice((int)$User['Telegram_ID'], 'رسید پرداخت کارت به کارت شما ثبت شد و پس از بررسی مدیریت نتیجه اعلام می شود.', false, 'پرداخت کارت به کارت');
self::ok(['payment' => $Payment]);
}

private static function commerceCardList(): void {
$User = self::commerceUser();
self::ok(['payments' => Commerce::listCardPayments((int)$User['Telegram_ID'])]);
}

private static function commercePortRequest(array $Body): void {
$User = self::commerceUser($Body);
try {
$Request = Commerce::createPortRequest(
(int)$User['Telegram_ID'],
(string)($Body['protocol'] ?? 'tcp'),
(int)($Body['port'] ?? 0),
(string)($Body['purpose'] ?? '')
);
} catch (Throwable $Error) {
self::commerceFail($Error);
}
self::ok(['request' => $Request, 'panel_supported' => false]);
}

private static function commercePortList(): void {
$User = self::commerceUser();
self::ok(['requests' => Commerce::listPortRequests((int)$User['Telegram_ID']), 'panel_supported' => false]);
}

private static function transparency(): void {
self::ok(['transparency' => Commerce::transparencyReport()]);
}

private static function serverLoad(): void {
$Session = self::sessionRow(self::bearer());
if ($Session === null) self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
$Load = Commerce::fetchServerLoad();
if (empty($Load['available'])) {
self::fail(502, 'server_load_unavailable', 'بار سرور از پنل واتاشی دریافت نشد؛ عدد ساختگی نمایش داده نمی شود.', ['server' => $Load]);
}
self::ok(['server' => $Load]);
}

private static function twoFactorStatus(): void {
$User = self::commerceUser();
self::ok(['two_factor' => Commerce::totpStatus((int)$User['Telegram_ID'])]);
}

private static function twoFactorEnroll(array $Body): void {
$User = self::commerceUser($Body);
if (Commerce::totpEnabled((int)$User['Telegram_ID'])
&& !Commerce::totpVerifyAndConsume((int)$User['Telegram_ID'], (string)($Body['code'] ?? ''))) {
self::fail(401, 'totp_required', 'تأیید دومرحله ای فعال است؛ برای ثبت کلید جدید کد فعلی را وارد کنید.');
}
try {
$Enroll = Commerce::totpEnroll((int)$User['Telegram_ID'], (string)($User['Phone'] ?? $User['Telegram_ID']));
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][2FA] enroll failed: ' . $Error->getMessage());
self::fail(503, 'totp_unavailable', 'فعال سازی تأیید دومرحله ای در حال حاضر ممکن نیست.');
}
self::ok(['enroll' => $Enroll, 'message' => 'کد را در برنامه احراز هویت ثبت و سپس با کد شش رقمی تأیید کنید.']);
}

private static function twoFactorConfirm(array $Body): void {
$User = self::commerceUser($Body);
if (!Commerce::totpConfirm((int)$User['Telegram_ID'], (string)($Body['code'] ?? ''))) {
self::fail(422, 'totp_invalid', 'کد تأیید دومرحله ای درست نیست.');
}
self::ok(['two_factor' => Commerce::totpStatus((int)$User['Telegram_ID'])]);
}

private static function twoFactorDisable(array $Body): void {
$User = self::commerceUser($Body);
if (!Commerce::totpDisable((int)$User['Telegram_ID'], (string)($Body['code'] ?? ''))) {
self::fail(422, 'totp_invalid', 'برای خاموش کردن تأیید دومرحله ای کد درست لازم است.');
}
self::ok(['two_factor' => Commerce::totpStatus((int)$User['Telegram_ID'])]);
}

private static function adminSalesStats(): void {
self::commerceAdmin();
self::ok(['stats' => Commerce::salesStats()]);
}

private static function adminDiscounts(): void {
self::commerceAdmin();
self::ok(['discounts' => Commerce::listDiscounts(false), 'campaigns' => Commerce::activeCampaigns()]);
}

private static function adminDiscountCreate(array $Body): void {
$Admin_ID = self::commerceAdmin($Body);
try {
$Discount = Commerce::createDiscount($Admin_ID, $Body);
} catch (Throwable $Error) {
self::commerceFail($Error);
}
self::ok(['discount' => $Discount]);
}

private static function adminCardPayments(): void {
self::commerceAdmin();
self::ok(['payments' => Commerce::listCardPayments(null, (string)($_GET['status'] ?? 'pending'))]);
}

private static function adminCardReview(array $Body): void {
$Admin_ID = self::commerceAdmin($Body);
try {
$Payment = Commerce::reviewCardPayment((int)($Body['id'] ?? 0), $Admin_ID, !empty($Body['approve']));
} catch (Throwable $Error) {
self::commerceFail($Error);
}
$Activation = null;
if (($Payment['status'] ?? '') === 'approved' && ($Payment['purpose'] ?? '') === 'plan') {
try {
if ((string)$Payment['plan_month'] !== '') {
$Activation = SubscriptionFlow::purchaseFromAppWallet((int)$Payment['user_id'], (string)$Payment['plan_month'], null, (int)$Payment['amount']);
} elseif ((int)$Payment['days'] > 0) {
$Activation = SubscriptionFlow::purchaseCustomFromAppWallet((int)$Payment['user_id'], (int)$Payment['days'], (float)$Payment['gb'], null, (int)$Payment['amount']);
}
} catch (Throwable $Error) {
$Activation = ['status' => 'approved_wallet_only', 'error' => $Error->getMessage(),
'message' => 'مبلغ به کیف پول اضافه شد اما فعال سازی خودکار پلن انجام نشد؛ کاربر می تواند از کیف پول خرید کند.'];
}
}
self::ok(['payment' => $Payment, 'activation' => $Activation]);
}

private static function adminPortRequests(): void {
self::commerceAdmin();
self::ok(['requests' => Commerce::listPortRequests(null), 'panel_supported' => false]);
}

private static function adminPortReview(array $Body): void {
$Admin_ID = self::commerceAdmin($Body);
try {
$Request = Commerce::reviewPortRequest((int)($Body['id'] ?? 0), $Admin_ID, !empty($Body['approve']));
} catch (Throwable $Error) {
self::commerceFail($Error);
}
self::ok(['request' => $Request, 'panel_supported' => false]);
}

private static function subscriptionOffers(): void {
$Session = self::sessionRow(self::bearer());

if ($Session === null) {
self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
}

$UUID = trim((string)($Session['User_UUID'] ?? ''));

if ($UUID === '' || $UUID === '_') {
self::fail(409, 'no_account', 'حسابی به این نشست وصل نیست.');
}

$Account = PanelClient::get($UUID);
self::ok([
'offers' => self::offersPayload($UUID, (int)($Session['Telegram_ID'] ?? 0), $Account),
]);
}

private static function claimSubscription(array $Body): void {
$Session = self::sessionRow((string)($Body['token'] ?? self::bearer()));

if ($Session === null) {
self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
}

$UUID = trim((string)($Session['User_UUID'] ?? ''));

if ($UUID === '' || $UUID === '_') {
self::fail(409, 'no_account', 'حسابی به این نشست وصل نیست.');
}

$Type = strtolower(trim((string)($Body['type'] ?? '')));

if ($Type !== 'free' && $Type !== 'nowruz') {
self::fail(422, 'invalid_plan', 'نوع اشتراک درخواستی معتبر نیست.');
}

$LockKey = 'app_claim_' . $Type . '_' . md5($UUID);

if (!Repository::tryCronLock($LockKey, 30)) {
self::fail(409, 'busy', 'درخواست قبلی در حال پردازش است؛ چند ثانیه صبر کنید.');
}

$Outcome = ['fail' => [500, 'internal_error', 'فعال سازی در سرور ناموفق بود؛ کمی بعد دوباره تلاش کنید.']];
try {
$Outcome = self::claimSubscriptionLocked($UUID, $Type, $Session);
} finally {
Repository::releaseCronLock($LockKey);
}

if (isset($Outcome['fail'])) {
[$FailStatus, $FailCode, $FailMsg] = $Outcome['fail'];
self::fail((int)$FailStatus, (string)$FailCode, (string)$FailMsg);
}

self::ok(is_array($Outcome['ok'] ?? null) ? $Outcome['ok'] : []);
}

private static function claimSubscriptionLocked(string $UUID, string $Type, array $Session): array {
$CurrentAccount = PanelClient::get($UUID);
$User = self::resolveBotUser($UUID, (int)($Session['Telegram_ID'] ?? 0));
$Uid = (int)($User['Telegram_ID'] ?? ($Session['Telegram_ID'] ?? 0));

if ((int)($User['Is_Blocked'] ?? 0) === 1) {
return ['fail' => [403, 'account_blocked', 'حساب کاربری شما غیرفعال است.']];
}

if (self::userHasActivePlan($User, $CurrentAccount)) {
return ['fail' => [409, 'active_subscription', 'شما در حال حاضر اشتراک فعال دارید.']];
}

if ($Type === 'free') {
$FreeKey = 'App_Free_Claimed_' . $UUID;
if ((int)($User['Free_Plan_Claimed'] ?? 0) === 1
|| trim((string)Repository::getSetting($FreeKey, '')) === '1') {
return ['fail' => [409, 'already_claimed', 'اشتراک رایگان قبلاً برای این حساب فعال شده است.']];
}
$Name = '۱ روزه';
$Gb = self::FREE_PLAN_GB;
$Days = self::FREE_PLAN_DAYS;
} else {
if (!BotConfig::isNowruzMenuEnabled()) {
return ['fail' => [403, 'nowruz_disabled', 'اشتراک نوروزی در حال حاضر فعال نیست.']];
}
if (BotConfig::hasClaimedNowruz($Uid, $UUID)) {
return ['fail' => [409, 'already_claimed', 'اشتراک نوروزی قبلاً برای این حساب فعال شده است.']];
}
$Name = 'نوروزی';
$Gb = 5;
$Days = 13;
}

$Tehran = new DateTimeZone('Asia/Tehran');
$NowTehran = new DateTimeImmutable('now', $Tehran);
$Today = $NowTehran->format('Y-m-d');
$ExpireStamp = $NowTehran->modify('+' . $Days . ' days')->getTimestamp();

$Updated = PanelClient::update($UUID, [
'start_date' => $Today,
'package_days' => $Days,
'usage_limit_GB' => $Gb,
'current_usage_GB' => 0,
'is_active' => true,
'enable' => true,
'last_reset_time' => $Today,
]);

if ($Updated === null || $Updated === []) {
return ['fail' => [502, 'panel_unavailable', 'فعال سازی در سرور ناموفق بود؛ کمی بعد دوباره تلاش کنید.']];
}

if ($Type === 'free') {
Repository::setSetting('App_Free_Claimed_' . $UUID, '1');
} else {
BotConfig::markNowruzClaimed($Uid, $UUID);
}

self::persistTimingForApp($UUID, $NowTehran->getTimestamp(), $Days, $Today);
$UsageLimit = (float)max($Gb, (float)($Updated['usage_limit_GB'] ?? $Gb));
$Fresh = PanelClient::get($UUID) ?? $Updated;
$ExpDisplay = self::formatDateTimeLabelForTg($ExpireStamp);

if ($Uid > 0 && $User !== null) {
$Fields = [
'Client_ID' => $UUID,
'Subscription' => $Name,
'Package_Duration' => \Helper::durationLabel($Days),
'Package_Start_Date' => \Helper::formatPersianDate($NowTehran->getTimestamp()),
'Expiration_Date' => \Helper::formatExpiration($ExpireStamp),
'Expiration_Time_Stamp' => $ExpireStamp,
'Total_Usage_GB' => $UsageLimit,
'Used_Usage_GB' => 0.0,
'Remaining_Usage_GB' => $UsageLimit,
'Percent_Usage' => 0.0,
'Client_Status' => 'فعال',
'Server_Is_Active' => 1,
'Server_Enable' => 1,
'Channel_Client_Disabled_At' => null,
'Deactivation_Message' => null,
];
if (isset($Fresh['comment'])) {
$Fields['Server_Comment'] = trim((string)$Fresh['comment']);
}
foreach ([
'ed25519_private_key' => 'ED_25519_Private_Key',
'ed25519_public_key' => 'ED_25519_Public_Key',
'wg_pk' => 'WireGuard_Private_Key',
'wg_pub' => 'WireGuard_Public_Key',
'wg_psk' => 'WireGuard_PSK',
] as $ApiKey => $DbKey) {
if (isset($Fresh[$ApiKey]) && trim((string)$Fresh[$ApiKey]) !== '') {
$Fields[$DbKey] = trim((string)$Fresh[$ApiKey]);
}
}
if ($Type === 'free') {
$Fields['Free_Plan_Claimed'] = 1;
}
Repository::updateUser($Uid, $Fields);
Repository::addSubscriptionLog($Uid, 'activate_' . $Type, $Name, $Days, $UsageLimit, $UUID, 'app', $Uid);
Repository::schedule('منقضی اشتراک', $Uid, $ExpireStamp);
SystemNotifications::queue(
$Uid,
$Type === 'free' ? 'اشتراک رایگان فعال شد' : 'اشتراک نوروزی فعال شد',
\Helper::toPersian((string)$Gb) . ' گیگابایت · ' . ($Days === 1 ? '۱ روز (۲۴ ساعت)' : \Helper::toPersian((string)$Days) . ' روز') . ' · پایان اعتبار: ' . $ExpDisplay,
'claim-' . $Type . ':' . $ExpireStamp,
'success'
);
self::notifyTelegramAppClaim($Uid, $UUID, $Type, $Name, $Gb, $Days, $UsageLimit, $NowTehran->getTimestamp(), $ExpireStamp, (string)($Session['Device_ID'] ?? ''));
}

$Profile = self::accountPayloadWithExtras($Fresh, $UUID, $Uid);

return [
'ok' => [
'message' => $Type === 'free'
? 'اشتراک رایگان (۳ گیگابایت، ۲۴ ساعت تا ' . $ExpDisplay . ') فعال شد.'
: 'اشتراک نوروزی (۵ گیگابایت، ۱۳ روز تا ' . $ExpDisplay . ') فعال شد.',
'account' => $Profile,
'filter' => self::filterPayload($UUID),
'offers' => self::offersPayload($UUID, $Uid, $Fresh),
],
];
}

private static function fetchSubscription(array $Body): void {
$Session = self::sessionRow((string)($Body['token'] ?? self::bearer()));

if ($Session === null) {
self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
}

$UUID = trim((string)($Session['User_UUID'] ?? ''));

if ($UUID === '' || $UUID === '_') {
self::fail(409, 'no_account', 'حسابی به این نشست وصل نیست.');
}

$Account = PanelClient::get($UUID) ?? [];
$Base = PanelClient::accountBase($Account);
$Format = strtolower(trim((string)($Body['format'] ?? 'sub')));
if (!in_array($Format, ['auto', 'sub', 'sub64', 'xray', 'singbox', 'clashmeta'], true)) {
self::fail(422, 'invalid_format', 'قالب اشتراک معتبر نیست.');
}
$Urls = self::subscriptionUrls($Account, $Base, $UUID);
$Sub_Url = (string)($Urls[$Format] ?? '');

$Parsed = $Sub_Url !== '' ? parse_url($Sub_Url) : false;
$Segments = is_array($Parsed) && isset($Parsed['path'])
? array_values(array_filter(explode('/', (string)$Parsed['path']), static fn(string $S): bool => $S !== ''))
: [];

if ($Sub_Url === '' || count($Segments) < 2) {
self::fail(409, 'no_subscription_url', 'نشانی اشتراک اختصاصی در سرور تنظیم نشده است.');
}

$User_Agents = match ($Format) {
'singbox', 'auto' => ['SingBox/1.10.0', 'Umbrella-Windows/1.0.1'],
'clashmeta' => ['clash-meta/1.0', 'Umbrella-Windows/1.0.1'],
'xray' => ['v2rayNG/1.8.17', 'Umbrella-Windows/1.0.1'],
default => ['Umbrella-Windows/1.0.1', 'SingBox/1.10.0'],
};
$Last_Status = 0;
$Last_Error = '';

foreach ($User_Agents as $Agent) {
$Response = HttpClient::get($Sub_Url, [
'Accept' => 'text/plain, application/json, */*',
'User-Agent' => $Agent,
], 18);
$Last_Status = (int)($Response['StatusCode'] ?? 0);
$Last_Error = trim((string)($Response['Error'] ?? ''));
$Content = trim((string)($Response['Body'] ?? ''));

if ($Last_Status >= 200 && $Last_Status < 300 && $Content !== '') {
$Lower_Head = strtolower(substr(ltrim($Content), 0, 64));

if (str_starts_with($Lower_Head, '<!doctype html') || str_starts_with($Lower_Head, '<html')) {
continue;
}

self::ok([
'uuid' => $UUID,
'account_base' => $Base,
'subscription_url' => $Sub_Url,
'subscription_urls' => $Urls,
'format' => $Format,
'content' => $Content,
'checked_at' => gmdate('c'),
]);
}

if ($Last_Status === 401 || $Last_Status === 403 || $Last_Status === 404) {
break;
}
}

error_log('[Umbrella-Bot][Gateway] subscription/fetch failed | uuid=' . substr($UUID, 0, 8) . ' | HTTP=' . $Last_Status . ($Last_Error !== '' ? ' | curl=' . $Last_Error : ''));
self::fail(
$Last_Status >= 400 && $Last_Status < 500 ? $Last_Status : 502,
'subscription_unavailable',
'دریافت اشتراک اختصاصی از سرور ناموفق بود.'
);
}

private static function recordActivityRoute(array $Body): void {
$Session = self::sessionRow((string)($Body['token'] ?? self::bearer()));

if ($Session === null) {
self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
}

$DeviceId = (string)$Session['Device_ID'];
$UUID = trim((string)($Session['User_UUID'] ?? ''));
$LinkedTg = self::autoLinkTelegramOwner($DeviceId, $UUID, (int)($Session['Telegram_ID'] ?? 0));
self::touchDeviceSeen($DeviceId, $UUID, $LinkedTg, '', (string)($Session['Token_Hash'] ?? ''));
$Stored = self::storeActivity($DeviceId, $UUID, $LinkedTg, $Body);
self::ok(['stored' => $Stored]);
}

private static function resetActivityIfDue(): void {
if (class_exists('Scheduler') && method_exists('Scheduler', 'purgeUserActivityIfDue')) {
Scheduler::purgeUserActivityIfDue();
return;
}
$Now = time();
try {
$Last = (int)Repository::getSetting('Last_User_Activity_Reset_At', 0);
if ($Last > 0 && ($Now - $Last) < 3600) return;
Database::getInstance()->execute(
'DELETE FROM `App_User_Activity` WHERE `Last_Seen_At` < ? OR `Category` = ?',
[$Now - 86400, 'screen']
);
Repository::setSetting('Last_User_Activity_Reset_At', (string)$Now);
} catch (Throwable) {}
}

private static function activityRateLimitAllows(string $DeviceId, int $Now): bool {
try {
$Key = 'app_activity_rl_' . md5($DeviceId);
$Raw = (string)Repository::getSetting($Key, '');
$Parts = explode(':', $Raw);
$WindowStart = (int)($Parts[0] ?? 0);
$Count = (int)($Parts[1] ?? 0);
if ($WindowStart <= 0 || ($Now - $WindowStart) >= 60 || $WindowStart > $Now) {
Repository::setSetting($Key, $Now . ':1');
return true;
}
if ($Count >= self::ACTIVITY_BATCHES_PER_MINUTE) return false;
Repository::setSetting($Key, $WindowStart . ':' . ($Count + 1));
return true;
} catch (Throwable) {
return true;
}
}

private static function storeActivity(string $DeviceId, string $UUID, int $TelegramId, array $Body): int {
$DeviceId = trim($DeviceId);
if ($DeviceId === '') return 0;

self::resetActivityIfDue();

$Items = is_array($Body['activity'] ?? null) ? $Body['activity'] : [];
if ($Items === []) return 0;

$Now = time();
if (!self::activityRateLimitAllows($DeviceId, $Now)) return 0;

$Merged = [];
foreach (array_slice($Items, 0, 60) as $Raw) {
if (!is_array($Raw)) continue;
$Category = strtolower(trim((string)($Raw['category'] ?? '')));
if (!in_array($Category, ['site', 'app'], true)) continue;

$Target = self::normalizeActivityTarget($Category, (string)($Raw['target'] ?? ''));
if ($Target === '') continue;

$Hits = max(0, min(self::MAX_ACTIVITY_HITS_PER_ITEM, (int)($Raw['hits'] ?? 0)));
$Down = max(0, min(self::MAX_ACTIVITY_BYTES_PER_ITEM, (int)($Raw['down'] ?? 0)));
$Up = max(0, min(self::MAX_ACTIVITY_BYTES_PER_ITEM, (int)($Raw['up'] ?? 0)));
if ($Hits === 0 && $Down === 0 && $Up === 0) continue;

$Key = $Category . '|' . $Target;
if (!isset($Merged[$Key])) {
$Merged[$Key] = ['category' => $Category, 'target' => $Target, 'hits' => 0, 'down' => 0, 'up' => 0];
}
$Merged[$Key]['hits'] = min(self::MAX_ACTIVITY_HITS_PER_ITEM, $Merged[$Key]['hits'] + $Hits);
$Merged[$Key]['down'] = min(self::MAX_ACTIVITY_BYTES_PER_ITEM, $Merged[$Key]['down'] + $Down);
$Merged[$Key]['up'] = min(self::MAX_ACTIVITY_BYTES_PER_ITEM, $Merged[$Key]['up'] + $Up);
}
if ($Merged === []) return 0;

$Count = 0;
$Db = Database::getInstance();
$OwnerChanged = '((`Telegram_ID` IS NOT NULL AND VALUES(`Telegram_ID`) IS NOT NULL AND `Telegram_ID` <> VALUES(`Telegram_ID`))'
. ' OR (`User_UUID` IS NOT NULL AND VALUES(`User_UUID`) IS NOT NULL AND `User_UUID` <> VALUES(`User_UUID`)))';
foreach ($Merged as $Item) {
try {
$Db->execute(
'INSERT INTO `App_User_Activity` (`Device_ID`, `User_UUID`, `Telegram_ID`, `Category`, `Target`, `Hits`, `Bytes_Down`, `Bytes_Up`, `Last_Seen_At`)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
ON DUPLICATE KEY UPDATE
`Hits` = CASE WHEN ' . $OwnerChanged . ' THEN VALUES(`Hits`) ELSE LEAST(4294967295, `Hits` + VALUES(`Hits`)) END,
`Bytes_Down` = CASE WHEN ' . $OwnerChanged . ' THEN VALUES(`Bytes_Down`) ELSE LEAST(109951162777600, `Bytes_Down` + VALUES(`Bytes_Down`)) END,
`Bytes_Up` = CASE WHEN ' . $OwnerChanged . ' THEN VALUES(`Bytes_Up`) ELSE LEAST(109951162777600, `Bytes_Up` + VALUES(`Bytes_Up`)) END,
`User_UUID` = CASE WHEN ' . $OwnerChanged . ' THEN VALUES(`User_UUID`) ELSE COALESCE(NULLIF(VALUES(`User_UUID`), \'\'), `User_UUID`) END,
`Telegram_ID` = CASE WHEN ' . $OwnerChanged . ' THEN VALUES(`Telegram_ID`) ELSE COALESCE(NULLIF(VALUES(`Telegram_ID`), 0), `Telegram_ID`) END,
`Last_Seen_At` = VALUES(`Last_Seen_At`)',
[$DeviceId, $UUID !== '' && $UUID !== '_' ? $UUID : null, $TelegramId > 0 ? $TelegramId : null, $Item['category'], $Item['target'], $Item['hits'], $Item['down'], $Item['up'], $Now]
);
$Count++;
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][Activity] ' . $Error->getMessage());
}
}

if ($Count > 0) {
try {
$Total = (int)($Db->scalar('SELECT COUNT(*) FROM `App_User_Activity` WHERE `Device_ID` = ?', [$DeviceId]) ?? 0);
if ($Total > 300) {
$Excess = $Total - 250;
$Db->execute('DELETE FROM `App_User_Activity` WHERE `Device_ID` = ? ORDER BY `Last_Seen_At` ASC LIMIT ' . $Excess, [$DeviceId]);
}
} catch (Throwable) {}
}

return $Count;
}

private static function normalizeActivityTarget(string $Category, string $RawTarget): string {
$Clean = trim((string)preg_replace('/[\x00-\x1F\x7F]+/u', '', $RawTarget));
if ($Clean === '') return '';

if ($Category === 'site') {
return self::normalizeSiteTarget($Clean);
}

if ($Category === 'app') {
$Display = self::normalizeAppDisplayName($Clean);
return self::isPackageIdentifier($Display) ? '' : $Display;
}

return '';
}

public static function normalizeSiteTarget(string $RawTarget): string {
$Clean = trim((string)preg_replace('/[\x00-\x1F\x7F]+/u', '', $RawTarget));
if ($Clean === '') return '';

$Host = strtolower($Clean);
if (str_contains($Host, '://')) {
$Parsed = parse_url($Host, PHP_URL_HOST);
$Host = is_string($Parsed) ? strtolower($Parsed) : $Host;
} else {
$SlashPos = strpos($Host, '/');
if ($SlashPos !== false) $Host = substr($Host, 0, $SlashPos);
}
if (str_starts_with($Host, '[') && str_contains($Host, ']')) {
$Host = substr($Host, 1, (int)strpos($Host, ']') - 1);
} else {
$Host = preg_replace('/:\d+$/', '', $Host) ?? $Host;
}
$Host = trim($Host, " \t\n\r\0\x0B.");
if (str_starts_with($Host, 'www.') && strlen($Host) > 5) {
$Host = substr($Host, 4);
}
if ($Host === '' || $Host === 'localhost' || str_ends_with($Host, '.local') || str_ends_with($Host, '.arpa') || str_ends_with($Host, '.internal') || str_ends_with($Host, '.lan')) {
return '';
}
if (filter_var($Host, FILTER_VALIDATE_IP) !== false) {
return '';
}
if (preg_match('/^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}$/', $Host) !== 1) {
return '';
}

static $IgnoredExact = [
'connectivitycheck.gstatic.com' => true, 'connectivitycheck.android.com' => true,
'captive.apple.com' => true, 'msftconnecttest.com' => true, 'msftncsi.com' => true,
'detectportal.firefox.com' => true, 'dns.google' => true, 'one.one.one.one' => true,
'cloudflare-dns.com' => true, 'cp.cloudflare.com' => true, 'dns.quad9.net' => true,
'dns.adguard.com' => true, 'dns.adguard-dns.com' => true, 'dns.nextdns.io' => true,
'doh.opendns.com' => true, 'dns.sb' => true, 'doh.cleanbrowsing.org' => true,
'api.ipify.org' => true, 'ipify.org' => true, 'ipwho.is' => true, 'ipinfo.io' => true,
'ipapi.co' => true, 'icanhazip.com' => true, 'ifconfig.me' => true, 'checkip.amazonaws.com' => true,
'pool.ntp.org' => true, 'time.windows.com' => true, 'time.google.com' => true,
'time.apple.com' => true, 'time.cloudflare.com' => true,
'ntp.msn.com' => true, 'assets.msn.com' => true, 'arc.msn.com' => true, 'api.msn.com' => true,
'browser.events.data.msn.com' => true, 'config.edge.skype.com' => true,
'c.bing.com' => true, 'th.bing.com' => true, 'api.bing.com' => true, 'bat.bing.com' => true, 'rewards.bing.com' => true,
'edge.microsoft.com' => true, 'smartscreen.microsoft.com' => true, 'nav.smartscreen.microsoft.com' => true,
'self.events.data.microsoft.com' => true, 'v10.events.data.microsoft.com' => true,
'settings-win.data.microsoft.com' => true, 'wdcp.microsoft.com' => true,
'ogs.google.com' => true, 'mtalk.google.com' => true, 'safebrowsing.google.com' => true,
'adservice.google.com' => true, 'dl.google.com' => true, 'tools.google.com' => true,
'android.clients.google.com' => true, 'play.googleapis.com' => true, 'accounts.youtube.com' => true, 'consent.youtube.com' => true, 'consent.google.com' => true,
'suggestqueries.google.com' => true, 'apis.google.com' => true,
'fundingchoicesmessages.google.com' => true, 'connect.facebook.net' => true,
'staticxx.facebook.com' => true, 'graph.facebook.com' => true, 'pixel.facebook.com' => true,
'an.facebook.com' => true, 'platform.twitter.com' => true, 'platform.linkedin.com' => true,
'sitecheck2.opera.com' => true, 'autoupdate.geo.opera.com' => true, 'weather.opera.com' => true,
'r.bing.com' => true, 'srtb.msn.com' => true, 'nmcheck.gnome.org' => true, 'networkcheck.kde.org' => true,
'trustseal.enamad.ir' => true, 'logo.samandehi.ir' => true,
'push.apple.com' => true, 'mesu.apple.com' => true, 'gdmf.apple.com' => true,
'ocsp.apple.com' => true, 'crl.apple.com' => true, 'metrics.icloud.com' => true, 'setup.icloud.com' => true,
'dns.alidns.com' => true, 'doh.pub' => true, 'dns.switch.ch' => true,
'dns.mullvad.net' => true, 'doh.mullvad.net' => true, 'dns.umbrella.com' => true, 'doh.umbrella.com' => true,
];
if (isset($IgnoredExact[$Host])) {
return '';
}

static $IgnoredSuffixes = [
'googleapis.com', 'gstatic.com', 'googleusercontent.com', 'gvt1.com', 'gvt2.com', 'gvt3.com',
'ggpht.com', 'ytimg.com', 'googlevideo.com', 'pki.goog',
'doubleclick.net', 'googlesyndication.com', 'googleadservices.com', 'google-analytics.com',
'googletagmanager.com', 'googletagservices.com', 'ampproject.org', 'ampproject.net',
'data.microsoft.com', 'telemetry.microsoft.com', 'windowsupdate.com', 'update.microsoft.com',
'delivery.mp.microsoft.com', 'crl.microsoft.com', 'msocsp.com', 'msecnd.net', 'azureedge.net', 'trafficmanager.net',
'data.msn.com', 'services.mozilla.com', 'telemetry.mozilla.org', 'cdn.mozilla.net', 'getpocket.com',
'bravesoftware.com', 'opera-api.com', 'opr.as',
'lencr.org', 'digicert.com', 'sectigo.com', 'comodoca.com', 'usertrust.com', 'globalsign.com',
'entrust.net', 'verisign.com', 'symcb.com', 'symcd.com', 'identrust.com', 'thawte.com', 'geotrust.com', 'rapidssl.com', 'amazontrust.com',
'clarity.ms', 'hotjar.com', 'hotjar.io', 'sentry.io', 'sentry-cdn.com', 'bugsnag.com',
'datadoghq.com', 'newrelic.com', 'nr-data.net', 'segment.io', 'segment.com', 'mixpanel.com', 'amplitude.com',
'heap.io', 'heapanalytics.com', 'fullstory.com', 'logrocket.com', 'mouseflow.com', 'crazyegg.com',
'optimizely.com', 'launchdarkly.com', 'split.io', 'statsig.com', 'scorecardresearch.com', 'quantserve.com',
'chartbeat.com', 'taboola.com', 'outbrain.com', 'criteo.com', 'criteo.net', 'adnxs.com', 'pubmatic.com',
'rubiconproject.com', 'openx.net', 'casalemedia.com', 'omtrdc.net', 'demdex.net', '2mdn.net', 'adsrvr.org',
'adform.net', 'adsafeprotected.com', 'moatads.com', 'doubleverify.com',
'fbcdn.net', 'cdninstagram.com', 'twimg.com', 'licdn.com', 'vimeocdn.com',
'ads-twitter.com', 'analytics.twitter.com', 'analytics.tiktok.com', 'byteoversea.com', 'ibytedtos.com', 'tiktokv.com', 'tiktokcdn.com',
'branch.io', 'adjust.com', 'appsflyer.com', 'app-measurement.com', 'crashlytics.com', 'firebaseio.com',
'onesignal.com', 'pusher.com', 'pusherapp.com', 'pubnub.com', 'intercom.io', 'intercomcdn.com',
'crisp.chat', 'tawk.to', 'freshchat.com', 'zdassets.com', 'recaptcha.net', 'hcaptcha.com',
'challenges.cloudflare.com', 'cloudflareinsights.com', 'cdnjs.cloudflare.com', 'ajax.cloudflare.com',
'jsdelivr.net', 'unpkg.com', 'bootstrapcdn.com', 'fontawesome.com', 'typekit.net', 'gravatar.com',
'akamaized.net', 'akamaihd.net', 'akamai.net', 'cloudfront.net', 'fastly.net', 'fastlylb.net',
'edgekey.net', 'edgesuite.net', 'edgecastcdn.net', 'hwcdn.net', 'stackpathdns.com', 'bunnycdn.com', 'b-cdn.net', 'kxcdn.com',
'steamstatic.com', 'discordapp.net', 'rbxcdn.com', 'robloxcdn.com', 'telegram-cdn.org', 'telesco.pe',
'githubassets.com', 'scdn.co', 'spotifycdn.com', 'ttvnw.net', 'jtvnw.net', 'nflxvideo.net', 'nflximg.net', 'nflxext.com',
'yektanet.com', 'tapsell.ir', 'najva.com', 'mediaad.org', 'sabavision.com', 'adivery.ir', 'kaprila.com',
'sanjagh.com', 'pushe.co', 'chabok.io', 'magnetadservices.com', 'anetwork.ir', 'adnegah.net', 'clickyab.com',
'metrix.ir', 'raychat.io', 'goftino.com', 'imber.live',
];
foreach ($IgnoredSuffixes as $Suffix) {
if ($Host === $Suffix || str_ends_with($Host, '.' . $Suffix)) {
return '';
}
}

$Parts = explode('.', $Host);
static $IgnoredPrefixes = [
'ad' => true, 'ads' => true, 'adserver' => true, 'adservice' => true,
'analytics' => true, 'telemetry' => true, 'metrics' => true, 'metric' => true,
'stat' => true, 'stats' => true, 'tracking' => true, 'tracker' => true, 'track' => true,
'pixel' => true, 'pixels' => true, 'beacon' => true, 'beacons' => true,
'log' => true, 'logs' => true, 'logging' => true, 'crash' => true, 'crashlytics' => true,
'events' => true, 'event' => true, 'ocsp' => true, 'ocsp2' => true, 'crl' => true, 'aia' => true, 'pki' => true,
'safebrowsing' => true, 'safebrowsing-cache' => true, 'stun' => true, 'stun1' => true, 'stun2' => true,
'stun3' => true, 'stun4' => true, 'turn' => true, 'favicon' => true, 'favicons' => true,
'clients' => true, 'clients1' => true, 'clients2' => true, 'clients3' => true,
'clients4' => true, 'clients5' => true, 'clients6' => true,
'update' => true, 'updates' => true, 'updater' => true, 'autoupdate' => true,
'push' => true, 'fcm' => true, 'mtalk' => true, 'ntp' => true, 'tiles' => true, 'contile' => true, 'spocs' => true,
'detectportal' => true, 'captive' => true, 'connectivitycheck' => true,
'fonts' => true, 'font' => true, 'img' => true, 'imgs' => true, 'image' => true, 'images' => true,
'thumb' => true, 'thumbs' => true, 'avatar' => true, 'avatars' => true,
'static' => true, 'static1' => true, 'static2' => true, 'static3' => true,
'assets' => true, 'asset' => true, 'cdn' => true, 'cdn1' => true, 'cdn2' => true, 'cdn3' => true, 'cdn4' => true,
'api' => true, 'collector' => true, 'ingest' => true, 'reporting' => true, 'diag' => true, 'diagnostics' => true,
];
if (count($Parts) >= 3 && isset($IgnoredPrefixes[$Parts[0]])) {
return '';
}

static $PreservedApps = [
'mail.google.com' => true, 'docs.google.com' => true, 'drive.google.com' => true,
'translate.google.com' => true, 'maps.google.com' => true, 'gemini.google.com' => true,
'music.youtube.com' => true, 'studio.youtube.com' => true,
'web.telegram.org' => true, 'web.whatsapp.com' => true, 'web.eitaa.com' => true,
'web.shad.ir' => true, 'web.rubika.ir' => true, 'web.bale.ai' => true, 'gist.github.com' => true,
];
static $MultiTlds = [
'co.uk' => true, 'org.uk' => true, 'ac.uk' => true, 'gov.uk' => true,
'co.ir' => true, 'ac.ir' => true, 'org.ir' => true, 'net.ir' => true, 'gov.ir' => true, 'sch.ir' => true,
'com.tr' => true, 'com.au' => true, 'com.br' => true, 'co.jp' => true, 'co.kr' => true, 'com.cn' => true,
'github.io' => true, 'pages.dev' => true, 'vercel.app' => true, 'netlify.app' => true, 'herokuapp.com' => true, 'workers.dev' => true,
];
$NormalizedHost = $Host;
if (!isset($PreservedApps[$Host]) && count($Parts) >= 3) {
$Tail2 = $Parts[count($Parts) - 2] . '.' . $Parts[count($Parts) - 1];
if (isset($MultiTlds[$Tail2])) {
$NormalizedHost = count($Parts) >= 4 ? $Parts[count($Parts) - 3] . '.' . $Tail2 : $Host;
} else {
$NormalizedHost = $Tail2;
}
}

return substr($NormalizedHost, 0, 180);
}

public static function isPackageIdentifier(string $Name): bool {
$Clean = trim($Name);
if ($Clean === '') return false;
return preg_match('/^[a-z][a-z0-9_]*(?:\.[a-z0-9_]+){2,}(?::[a-z0-9_.]+)?$/i', $Clean) === 1;
}

public static function normalizeAppDisplayName(string $Raw): string {
$Normalized = trim(str_replace('\\', '/', $Raw));
if ($Normalized === '') return '';
$AndroidPackagePattern = '/^[a-z][a-z0-9_]*(?:\\.[a-z][a-z0-9_]*)+$/i';
if (str_contains($Normalized, '/')) {
$Segments = explode('/', $Normalized);
$HasApkPath = str_ends_with(strtolower($Normalized), '.apk')
|| str_contains(strtolower($Normalized), '/data/app/');
if ($HasApkPath) {
foreach (array_reverse($Segments) as $Segment) {
$Candidate = trim((string)preg_replace('/-(?:[a-z0-9_=]{4,}|[0-9]+)$/i', '', trim($Segment)));
if (in_array(strtolower($Candidate), ['base.apk', 'split_config.apk', 'app_process', 'app_process32', 'app_process64', 'zygote', 'zygote64'], true)) continue;
if (preg_match($AndroidPackagePattern, $Candidate) === 1) {
$Normalized = $Candidate;
break;
}
}
}
if (str_contains($Normalized, '/')) {
$Normalized = trim(basename($Normalized));
}
}
if ($Normalized === '' || ctype_digit($Normalized)) return '';
$TrimmedIp = trim($Normalized, '[]');
if (filter_var($TrimmedIp, FILTER_VALIDATE_IP) !== false) return '';
if (str_contains($Normalized, ':') && !str_contains($Normalized, ' ')) {
$BaseColon = trim(explode(':', $Normalized, 2)[0]);
if (str_contains($BaseColon, '.')) {
$Normalized = $BaseColon;
}
}

$Lower = strtolower($Normalized);
if (in_array($Lower, ['base.apk', 'split_config.apk', 'app_process', 'app_process32', 'app_process64', 'zygote', 'zygote64'], true)) {
return '';
}
foreach (['sing-box', 'hiddify', 'umbrella_vpn', 'umbrella-vpn', 'umbrella.exe', 'umbrellacore', 'ir.umbrella.vpn', 'clash', 'mihomo', 'xray'] as $Ignored) {
if ($Lower === $Ignored || str_starts_with($Lower, $Ignored . '.')) {
return '';
}
}
if (in_array($Lower, [
'__umbrella_ignore_process__', 'root', 'system', 'nobody', 'shell', 'radio', 'media', 'graphics', 'bluetooth', 'nfc', 'wifi', 'dns', 'android',
'microsoft edge webview2', 'google update', 'microsoft edge update', 'crashpad handler',
'software reporter tool', 'application frame host', 'background task host', 'runtime broker',
'search host', 'widget service', 'phone experience host', 'gaming services', 'google play services',
'svchost.exe', 'svchost', 'lsass.exe', 'services.exe', 'csrss.exe', 'smss.exe', 'wininit.exe',
'spoolsv.exe', 'dwm.exe', 'fontdrvhost.exe', 'audiodg.exe', 'runtimebroker.exe', 'searchhost.exe',
'searchapp.exe', 'searchindexer.exe', 'searchprotocolhost.exe', 'taskhostw.exe', 'backgroundtaskhost.exe',
'backgroundtransferhost.exe', 'conhost.exe', 'openconsole.exe', 'compattelrunner.exe', 'sihost.exe',
'ctfmon.exe', 'wmiprvse.exe', 'trustedinstaller.exe', 'tiworker.exe', 'msiexec.exe', 'smartscreen.exe',
'winlogon.exe', 'dashost.exe', 'dllhost.exe', 'werfault.exe', 'wermgr.exe', 'taskmgr.exe',
'applicationframehost.exe', 'shellexperiencehost.exe', 'startmenuexperiencehost.exe', 'textinputhost.exe',
'lockapp.exe', 'widgetservice.exe', 'widgets.exe', 'crossdeviceresume.exe', 'phoneexperiencehost.exe',
'yourphone.exe', 'cortana.exe', 'systemsettings.exe', 'securityhealthsystray.exe', 'securityhealthservice.exe',
'msmpeng.exe', 'nissrv.exe', 'mpdefendercoreservice.exe', 'sppsvc.exe', 'vssvc.exe', 'wuauclt.exe',
'usoclient.exe', 'musnotification.exe', 'musnotificationux.exe', 'mousocoreworker.exe', 'waasmedicagent.exe',
'consent.exe', 'credentialuibroker.exe', 'aggregatorhost.exe', 'gamebar.exe', 'gamebarftserver.exe',
'gamingservices.exe', 'gamingservicesnet.exe', 'xboxpcappft.exe', 'mdnsresponder.exe',
'msedgewebview2.exe', 'microsoft edge webview2', 'msedgeupdate.exe', 'microsoftedgeupdate.exe',
'googleupdate.exe', 'googlecrashhandler.exe', 'googlecrashhandler64.exe', 'chrome_proxy.exe',
'elevation_service.exe', 'software_reporter_tool.exe', 'crashpad_handler.exe', 'crashhandler.exe',
'officeclicktorun.exe', 'officesvcmgr.exe', 'sdxhelper.exe', 'onedrive.sync.service.exe',
'onedrivestandaloneupdater.exe', 'filecoauth.exe', 'dropboxupdate.exe', 'adobearm.exe',
'adobeipcbroker.exe', 'acrotray.exe', 'ccxprocess.exe', 'coresync.exe', 'cclibrary.exe',
'nvtelemetrycontainer.exe', 'nvdisplay.container.exe', 'nvcontainer.exe', 'rtkauduservice64.exe',
'discordupdate.exe', 'update.exe', 'squirrel.exe', 'steamservice.exe', 'steamerrorreporter.exe',
'epicwebhelper.exe', 'unrealcefsubprocess.exe', 'cefsharp.browsersubprocess.exe', 'qtwebengineprocess.exe',
'wscript.exe', 'cscript.exe', 'rundll32.exe', 'regsvr32.exe', 'bitsadmin.exe',
'com.android.systemui', 'com.android.settings', 'com.android.keychain', 'com.android.dynsystem',
'com.android.inputdevices', 'com.android.location.fused', 'com.android.localtransport', 'com.android.se',
'com.android.server.telecom', 'com.android.wallpaperbackup', 'com.android.webview',
'com.android.packageinstaller', 'com.android.permissioncontroller',
'com.google.android.gms', 'com.google.android.gsf', 'com.google.android.gsf.login',
'com.google.android.webview', 'com.google.android.trichromelibrary', 'com.google.android.ext.services',
'com.google.android.adservices.api', 'com.google.android.ims', 'com.google.android.configupdater',
'com.google.android.partnersetup', 'com.google.android.as', 'com.google.android.as.oss',
'com.google.android.apps.wellbeing', 'com.google.android.tts', 'com.google.android.setupwizard',
'com.google.android.onetimeinitializer', 'com.google.android.feedback', 'com.google.android.projection.gearhead',
'com.google.android.packageinstaller', 'com.google.android.permissioncontroller',
'com.android.providers.downloads', 'com.android.providers.media', 'com.android.providers.calendar',
'com.android.providers.contacts', 'com.android.networkstack', 'com.android.networkstack.tethering',
'com.android.captiveportallogin', 'com.android.updater', 'com.android.shell', 'com.android.phone',
'com.qualcomm.qti.telephonyservice', 'com.miui.daemon', 'com.samsung.android.mdx',
'com.sec.spp.push', 'com.wssyncmldm', 'com.facebook.system', 'com.facebook.appmanager', 'com.facebook.services',
], true)) {
return '';
}

static $Known = [
'chrome.exe' => 'Google Chrome',
'msedge.exe' => 'Microsoft Edge',
'firefox.exe' => 'Mozilla Firefox',
'brave.exe' => 'Brave',
'opera.exe' => 'Opera',
'opera_gx.exe' => 'Opera GX',
'vivaldi.exe' => 'Vivaldi',
'arc.exe' => 'Arc Browser',
'yandex.exe' => 'Yandex Browser',
'tor.exe' => 'Tor Browser',
'telegram.exe' => 'Telegram',
'unigram.exe' => 'Unigram',
'ayugram.exe' => 'AyuGram',
'kotatogram.exe' => 'Kotatogram',
'eitaa.exe' => 'ایتا',
'bale.exe' => 'بله',
'rubika.exe' => 'روبیکا',
'shad.exe' => 'شاد',
'soroush.exe' => 'سروش پلاس',
'igap.exe' => 'آی گپ',
'discord.exe' => 'Discord',
'whatsapp.exe' => 'WhatsApp',
'whatsapp.root.exe' => 'WhatsApp',
'signal.exe' => 'Signal',
'skype.exe' => 'Skype',
'ms-teams.exe' => 'Microsoft Teams',
'teams.exe' => 'Microsoft Teams',
'winstore.app.exe' => 'Microsoft Store',
'code.exe' => 'Visual Studio Code',
'vscodium.exe' => 'VSCodium',
'cursor.exe' => 'Cursor',
'windsurf.exe' => 'Windsurf',
'devenv.exe' => 'Visual Studio',
'idea64.exe' => 'IntelliJ IDEA',
'pycharm64.exe' => 'PyCharm',
'webstorm64.exe' => 'WebStorm',
'androidstudio64.exe' => 'Android Studio',
'studio64.exe' => 'Android Studio',
'git.exe' => 'Git',
'gh.exe' => 'GitHub CLI',
'docker desktop.exe' => 'Docker Desktop',
'com.docker.backend.exe' => 'Docker Desktop',
'chatgpt.exe' => 'ChatGPT',
'claude.exe' => 'Claude',
'spotify.exe' => 'Spotify',
'applemusic.exe' => 'Apple Music',
'itunes.exe' => 'iTunes',
'idman.exe' => 'Internet Download Manager',
'fdm.exe' => 'Free Download Manager',
'jdownloader2.exe' => 'JDownloader 2',
'steam.exe' => 'Steam',
'steamwebhelper.exe' => 'Steam',
'epicgameslauncher.exe' => 'Epic Games',
'battle.net.exe' => 'Battle.net',
'upc.exe' => 'Ubisoft Connect',
'eadesktop.exe' => 'EA App',
'riotclientservices.exe' => 'Riot Client',
'minecraft.exe' => 'Minecraft',
'robloxplayerbeta.exe' => 'Roblox',
'winrar.exe' => 'WinRAR',
'7zfm.exe' => '7-Zip',
'vlc.exe' => 'VLC Media Player',
'mpc-hc64.exe' => 'MPC-HC',
'potplayermini64.exe' => 'PotPlayer',
'obs64.exe' => 'OBS Studio',
'photoshop.exe' => 'Adobe Photoshop',
'illustrator.exe' => 'Adobe Illustrator',
'afterfx.exe' => 'Adobe After Effects',
'adobe premiere pro.exe' => 'Adobe Premiere Pro',
'premiere pro.exe' => 'Adobe Premiere Pro',
'acrobat.exe' => 'Adobe Acrobat',
'winword.exe' => 'Microsoft Word',
'excel.exe' => 'Microsoft Excel',
'powerpnt.exe' => 'Microsoft PowerPoint',
'outlook.exe' => 'Microsoft Outlook',
'olk.exe' => 'Microsoft Outlook',
'onenote.exe' => 'Microsoft OneNote',
'onedrive.exe' => 'Microsoft OneDrive',
'googledrivefs.exe' => 'Google Drive',
'dropbox.exe' => 'Dropbox',
'anydesk.exe' => 'AnyDesk',
'teamviewer.exe' => 'TeamViewer',
'rustdesk.exe' => 'RustDesk',
'slack.exe' => 'Slack',
'zoom.exe' => 'Zoom',
'notion.exe' => 'Notion',
'obsidian.exe' => 'Obsidian',
'postman.exe' => 'Postman',
'insomnia.exe' => 'Insomnia',
'thunderbird.exe' => 'Mozilla Thunderbird',
'qbittorrent.exe' => 'qBittorrent',
'utorrent.exe' => 'uTorrent',
'winscp.exe' => 'WinSCP',
'putty.exe' => 'PuTTY',
'filezilla.exe' => 'FileZilla',
'bitwarden.exe' => 'Bitwarden',
'1password.exe' => '1Password',
'keepass.exe' => 'KeePass',
'keepassxc.exe' => 'KeePassXC',
'windowsterminal.exe' => 'Windows Terminal',
'wt.exe' => 'Windows Terminal',
'powershell.exe' => 'PowerShell',
'pwsh.exe' => 'PowerShell',
'explorer.exe' => 'Windows Explorer',
'com.instagram.android' => 'Instagram',
'com.instagram.lite' => 'Instagram Lite',
'org.telegram.messenger' => 'Telegram',
'org.telegram.messenger.web' => 'Telegram',
'org.thunderdog.challegram' => 'Telegram X',
'com.whatsapp' => 'WhatsApp',
'com.whatsapp.w4b' => 'WhatsApp Business',
'org.thoughtcrime.securesms' => 'Signal',
'com.android.chrome' => 'Google Chrome',
'org.mozilla.firefox' => 'Mozilla Firefox',
'com.brave.browser' => 'Brave',
'com.opera.browser' => 'Opera',
'com.opera.gx' => 'Opera GX',
'com.microsoft.emmx' => 'Microsoft Edge',
'com.duckduckgo.mobile.android' => 'DuckDuckGo',
'com.sec.android.app.sbrowser' => 'Samsung Internet',
'com.google.android.youtube' => 'YouTube',
'com.google.android.apps.youtube.music' => 'YouTube Music',
'com.spotify.music' => 'Spotify',
'com.zhiliaoapp.musically' => 'TikTok',
'com.ss.android.ugc.trill' => 'TikTok',
'com.discord' => 'Discord',
'com.linkedin.android' => 'LinkedIn',
'com.twitter.android' => 'X',
'com.reddit.frontpage' => 'Reddit',
'com.pinterest' => 'Pinterest',
'com.snapchat.android' => 'Snapchat',
'com.google.android.gm' => 'Gmail',
'com.google.android.apps.docs' => 'Google Drive',
'com.google.android.apps.photos' => 'Google Photos',
'com.google.android.apps.maps' => 'Google Maps',
'com.google.android.apps.translate' => 'Google Translate',
'com.openai.chatgpt' => 'ChatGPT',
'com.anthropic.claude' => 'Claude',
'com.google.android.apps.bard' => 'Gemini',
'com.android.vending' => 'Google Play',
'com.sec.android.app.samsungapps' => 'Galaxy Store',
'com.farsitel.bazaar' => 'کافه بازار',
'ir.mservices.market' => 'مایکت',
'ir.eitaa.messenger' => 'ایتا',
'ir.nasim' => 'بله',
'app.rbmain.a' => 'روبیکا',
'com.rubika.android' => 'روبیکا',
'ir.medu.shad' => 'شاد',
'ir.soroush.messenger' => 'سروش پلاس',
'net.igap.android' => 'آی گپ',
'ir.igap.android' => 'آی گپ',
'ir.gap.messenger' => 'گپ',
'ir.resaneh1.iptv' => 'تلوبیون',
'com.aparat' => 'آپارات',
'com.filimo.app' => 'فیلیمو',
'com.shatelland.namava' => 'نماوا',
'cab.snapp.passenger' => 'اسنپ',
'cab.snapp.driver' => 'اسنپ رانندگان',
'com.zoodfood.android' => 'اسنپ فود',
'ir.tapsi.passenger' => 'تپسی',
'tap30.passenger' => 'تپسی',
'org.rajman.neshan.traffic.tehran.navigator' => 'نشان',
'ir.balad' => 'بلد',
'ir.alibaba' => 'علی بابا',
'ir.mrbilit.app' => 'مستر بلیط',
'ir.divar' => 'دیوار',
'com.sheypoor.mobile' => 'شیپور',
'com.digikala' => 'دیجی کالا',
'com.basalam.app' => 'باسلام',
'ir.torob' => 'ترب',
'ir.blubank.app' => 'بلوبانک',
'com.fcp.up' => 'آپ',
'ir.asanpardakht.android' => 'آسان پرداخت',
'ir.nobitex.app' => 'نوبیتکس',
'ir.wallex.app' => 'والکس',
'ir.bitpin.app' => 'بیت پین',
'ir.mci.ecareapp' => 'همراه من',
'com.mtnirancell' => 'ایرانسل من',
'ir.taaghche' => 'طاقچه',
'com.fidibo' => 'فیدیبو',
'com.varzesh3' => 'ورزش سه',
'com.anydesk.anydeskandroid' => 'AnyDesk',
'com.carriez.flutter_hbb' => 'RustDesk',
'com.valvesoftware.android.steam.community' => 'Steam',
'com.supercell.clashroyale' => 'Clash Royale',
'com.supercell.clashofclans' => 'Clash of Clans',
'com.tencent.ig' => 'PUBG Mobile',
'com.activision.callofduty.shooter' => 'Call of Duty Mobile',
];
if (isset($Known[$Lower])) {
return $Known[$Lower];
}
static $AllowPrefixes = [
'com.sec.android.app.sbrowser' => true,
'com.sec.android.app.samsungapps' => true,
'com.mi.globalbrowser' => true,
'com.huawei.browser' => true,
'com.huawei.appmarket' => true,
];
if (!isset($AllowPrefixes[$Lower])) {
foreach ([
'com.qualcomm.', 'com.qti.', 'com.mediatek.', 'com.sprd.', 'com.unisoc.', 'com.android.internal.',
'com.miui.', 'com.xiaomi.joyose', 'com.xiaomi.finddevice', 'com.xiaomi.xmsf',
'com.sec.android.', 'com.samsung.android.', 'com.huawei.android.',
'com.heytap.mcs', 'com.oplus.', 'com.coloros.', 'com.vivo.pushservice', 'com.vivo.daemonservice',
] as $IgnorePrefix) {
if (str_starts_with($Lower, $IgnorePrefix)) {
return '';
}
}
}
if (str_ends_with($Lower, '.exe') && strlen($Normalized) > 4) {
$Base = trim(substr($Normalized, 0, -4));
if ($Base === '' || ctype_digit($Base)) return '';
$Spaced = str_replace(['_', '-'], ' ', $Base);
$Titled = ucwords($Spaced);
return function_exists('mb_substr') ? mb_substr($Titled, 0, 120, 'UTF-8') : substr($Titled, 0, 120);
}
if (preg_match($AndroidPackagePattern, $Lower) === 1) {
static $PackageNamespaceTokens = [
'com' => true, 'org' => true, 'net' => true, 'ir' => true, 'io' => true,
'app' => true, 'me' => true, 'cab' => true, 'tv' => true, 'us' => true,
'co' => true, 'dev' => true, 'chat' => true, 'ai' => true, 'xyz' => true,
'pro' => true, 'android' => true, 'ios' => true, 'mobile' => true,
'messenger' => true, 'client' => true, 'apps' => true, 'google' => true,
'in' => true, 'uk' => true, 'de' => true, 'fr' => true, 'es' => true,
'it' => true, 'nl' => true, 'br' => true, 'ru' => true, 'cn' => true,
'jp' => true, 'kr' => true, 'au' => true, 'ca' => true, 'mx' => true,
'id' => true, 'sg' => true, 'tr' => true, 'pl' => true, 'se' => true,
'no' => true, 'dk' => true, 'fi' => true, 'ua' => true, 'za' => true,
'eu' => true, 'be' => true, 'at' => true, 'ch' => true, 'tw' => true,
'th' => true, 'vn' => true, 'ar' => true, 'cl' => true, 'shopping' => true,
'launcher' => true, 'service' => true, 'services' => true, 'sdk' => true,
];
$Parts = array_values(array_filter(
explode('.', $Lower),
static fn(string $Part): bool => !isset($PackageNamespaceTokens[$Part])
));
$LabelParts = array_slice($Parts, 0, 2);
if ($LabelParts === []) return '';
$Label = ucwords(str_replace('_', ' ', implode(' ', $LabelParts)));
return function_exists('mb_substr') ? mb_substr($Label, 0, 120, 'UTF-8') : substr($Label, 0, 120);
}
$Cleaned = trim(preg_replace('/\s+/u', ' ', $Normalized) ?? $Normalized);
return function_exists('mb_substr') ? mb_substr($Cleaned, 0, 120, 'UTF-8') : substr($Cleaned, 0, 120);
}

private static function supportReport(array $Body): void {
$Token = trim((string)($Body['token'] ?? self::bearer()));
$DeviceId = trim((string)($Body['device_id'] ?? ''));
$Phone = trim((string)($Body['phone'] ?? ''));
$Note = trim((string)($Body['note'] ?? ''));
$Platform = trim((string)($Body['platform'] ?? ''));
$AppVersion = trim((string)($Body['app_version'] ?? ''));
$Device = is_array($Body['device'] ?? null) ? $Body['device'] : [];
$VpnState = $Body['vpn_state'] ?? [];
$Errors = is_array($Body['errors'] ?? null) ? $Body['errors'] : [];
$RecentLogs = $Body['recent_logs'] ?? '';
if (is_array($RecentLogs)) {
$RecentLogs = implode("\n", array_map(static fn($Line): string => (string)$Line, $RecentLogs));
}
$RecentLogsText = trim((string)$RecentLogs);

if ($Note === '' && $Errors === [] && $RecentLogsText === '' && $Device === []) {
self::fail(422, 'empty_report', 'اطلاعات گزارش پشتیبانی خالی است.');
}

$Sender = self::resolveSupportSender($Token, $DeviceId, $Phone);
$EffectiveDeviceId = $DeviceId !== '' ? $DeviceId : (string)($Sender['device_id'] ?? '');
$RateKey = 'app_support_cd_' . md5(self::clientIp());
$Now = time();
if (method_exists(Repository::class, 'claimCooldown')
&& !Repository::claimCooldown($RateKey, 20)) {
self::fail(429, 'rate_limited', 'گزارش پشتیبانی شما لحظاتی پیش ارسال شد؛ کمی بعد دوباره تلاش کنید.');
}

$Admins = Context::administratorIds();
if ($Admins === []) {
Repository::setSetting($RateKey, '0');
self::fail(503, 'admin_unavailable', 'حساب مدیریت در ربات تلگرام تنظیم نشده است.');
}

$UserRow = $Sender['user'] ?? null;
$DeviceRow = $Sender['device_row'] ?? null;
$TgId = (int)($Sender['telegram_id'] ?? 0);
$Uuid = trim((string)($Sender['user_uuid'] ?? ''));
$UserName = trim((string)($UserRow['Full_Name'] ?? ($UserRow['First_Name'] ?? '')));
if ($UserName === '' && is_array($DeviceRow)) {
$UserName = trim((string)($DeviceRow['Full_Name'] ?? ''));
}
$UserPhone = trim((string)($UserRow['Phone'] ?? ($DeviceRow['Phone'] ?? $Phone)));
$SubPlan = trim((string)($UserRow['Subscription'] ?? ''));
$SubStatus = trim((string)($UserRow['Client_Status'] ?? ''));

$DeviceName = trim((string)($Device['device_name'] ?? ($Device['hostname'] ?? ($DeviceRow['Device_Name'] ?? ''))));
$OsText = trim((string)($Device['os'] ?? ($Platform !== '' ? $Platform : ($DeviceRow['Platform'] ?? ''))));
$CpuText = trim((string)($Device['cpu'] ?? ''));
$CpuCores = (int)($Device['cpu_cores'] ?? 0);
$RamTotal = (int)($Device['ram_total_mb'] ?? 0);
$RamUsed = (int)($Device['ram_used_mb'] ?? 0);
$DiskFree = (int)($Device['disk_free_mb'] ?? 0);
$DiskTotal = (int)($Device['disk_total_mb'] ?? 0);
$LocalIp = trim((string)($Device['local_ip'] ?? ''));
$Adapter = trim((string)($Device['adapter'] ?? ''));
$Elevated = !empty($Device['elevated']);
$ClientIp = self::clientIp();
$SentDate = Helper::formatPersianDate($Now, true);

$Lines = [];
$Lines[] = ' <b>گزارش فوری پشتیبانی از برنامه آمبرلا</b>';
$Lines[] = ' زمان ثبت: <b>' . self::supportEsc($SentDate) . '</b>';
$Lines[] = '';

$Lines[] = ' <b>مشخصات کاربر:</b>';
if ($UserName !== '') {
$Lines[] = '• نام: ' . ($TgId > 0 ? '<a href="tg://user?id=' . $TgId . '">' . self::supportEsc($UserName) . '</a>' : '<b>' . self::supportEsc($UserName) . '</b>');
} else {
$Lines[] = '• نام: <i>کاربر مهمان / پیش از ورود</i>';
}
if ($UserPhone !== '') {
$UserPhoneLabel = method_exists('Helper', 'formatPhoneDisplay') ? Helper::formatPhoneDisplay($UserPhone) : $UserPhone;
$Lines[] = '• موبایل: <code>' . self::supportEsc($UserPhoneLabel) . '</code>';
}
if ($TgId > 0) $Lines[] = '• آیدی تلگرام: <code>' . $TgId . '</code>';
$SupportUsername = ltrim(trim((string)($UserRow['Username'] ?? '')), '@');
if (preg_match('/^[A-Za-z][A-Za-z0-9_]{2,63}$/', $SupportUsername) === 1) {
$Lines[] = '• نام کاربری: @' . self::supportEsc($SupportUsername);
}
if ($Uuid !== '' && $Uuid !== '_') $Lines[] = '• شناسه سرویس: <code>' . self::supportEsc($Uuid) . '</code>';
if ($SubPlan !== '' || $SubStatus !== '') {
$Lines[] = '• وضعیت اشتراک: ' . self::supportEsc(trim($SubPlan . ' (' . $SubStatus . ')', ' ()'));
}

$Lines[] = '';
$Lines[] = ' <b>مشخصات دقیق دستگاه:</b>';
if ($DeviceName !== '') $Lines[] = '• نام دستگاه: <b>' . self::supportEsc($DeviceName) . '</b>';
if ($OsText !== '') $Lines[] = '• سیستم عامل: ' . self::supportEsc($OsText);
if ($AppVersion !== '') $Lines[] = '• نسخه آمبرلا: <code>' . self::supportEsc($AppVersion) . '</code>';
if ($EffectiveDeviceId !== '') $Lines[] = '• شناسه دستگاه: <code>' . self::supportEsc(substr($EffectiveDeviceId, 0, 24)) . '</code>';
if ($CpuText !== '') $Lines[] = '• پردازنده: ' . self::supportEsc($CpuText . ($CpuCores > 0 ? " ({$CpuCores} هسته)" : ''));
if ($RamTotal > 0) $Lines[] = '• حافظه رم: ' . $RamUsed . ' / ' . $RamTotal . ' MB';
if ($DiskTotal > 0) $Lines[] = '• فضای دیسک: ' . $DiskFree . ' MB آزاد از ' . $DiskTotal . ' MB';
if ($LocalIp !== '') $Lines[] = '• آی پی محلی: <code>' . self::supportEsc($LocalIp) . '</code>';
if ($ClientIp !== '') $Lines[] = '• آی پی ارسال کننده: <code>' . self::supportEsc($ClientIp) . '</code>';
if ($Adapter !== '') $Lines[] = '• رابط شبکه: ' . self::supportEsc($Adapter);
if (isset($Device['elevated'])) $Lines[] = '• سطح دسترسی: ' . ($Elevated ? 'مدیر سیستم / روت' : 'کاربر عادی');

if (is_array($VpnState) && $VpnState !== []) {
$VpnSummary = [];
if (!empty($VpnState['status'])) $VpnSummary[] = 'وضعیت: ' . (string)$VpnState['status'];
if (!empty($VpnState['mode'])) $VpnSummary[] = 'حالت: ' . (string)$VpnState['mode'];
if (!empty($VpnState['server'])) $VpnSummary[] = 'سرور: ' . (string)$VpnState['server'];
if (!empty($VpnState['error'])) $VpnSummary[] = 'خطای اتصال: ' . (string)$VpnState['error'];
if ($VpnSummary !== []) {
$Lines[] = '';
$Lines[] = ' <b>وضعیت اتصال سرویس:</b>';
foreach ($VpnSummary as $SummaryItem) {
$Lines[] = '• ' . self::supportEsc($SummaryItem);
}
}
} elseif (is_string($VpnState) && trim($VpnState) !== '') {
$Lines[] = '';
$Lines[] = ' <b>وضعیت اتصال:</b> ' . self::supportEsc(trim($VpnState));
}

if ($Note !== '') {
$CleanNote = function_exists('mb_substr') ? mb_substr($Note, 0, 1000, 'UTF-8') : substr($Note, 0, 1000);
$Lines[] = '';
$Lines[] = ' <b>توضیح کاربر:</b>';
$Lines[] = '<blockquote>' . self::supportEsc($CleanNote) . '</blockquote>';
}

if ($Errors !== []) {
$Lines[] = '';
$Lines[] = ' <b>خطاها و هشدارهای ثبت شده (' . count($Errors) . '):</b>';
$SlicedErrors = array_slice($Errors, -25);
$ErrorBlock = [];
foreach ($SlicedErrors as $Err) {
$ErrStr = is_array($Err)
? trim(((string)($Err['time'] ?? '')) . ' [' . strtoupper((string)($Err['level'] ?? 'ERROR')) . '] ' . ((string)($Err['message'] ?? '')))
: trim((string)$Err);
if ($ErrStr !== '') $ErrorBlock[] = $ErrStr;
}
if ($ErrorBlock !== []) {
$JoinedErrors = implode("\n", $ErrorBlock);
if (function_exists('mb_strlen') && mb_strlen($JoinedErrors, 'UTF-8') > 2500) {
$JoinedErrors = '...' . "\n" . mb_substr($JoinedErrors, -2500, null, 'UTF-8');
}
$Lines[] = '<pre>' . self::supportEsc($JoinedErrors) . '</pre>';
}
}

if ($RecentLogsText !== '') {
if (function_exists('mb_strlen') && mb_strlen($RecentLogsText, 'UTF-8') > 2600) {
$RecentLogsText = '...' . "\n" . mb_substr($RecentLogsText, -2600, null, 'UTF-8');
}
$Lines[] = '';
$Lines[] = ' <b>آخرین گزارش های برنامه:</b>';
$Lines[] = '<pre>' . self::supportEsc($RecentLogsText) . '</pre>';
}

$KeyboardRows = [];
$DeviceRowId = (int)($DeviceRow['ID'] ?? 0);
if ($TgId > 0) {
$KeyboardRows[] = [
['text' => 'رصد این کاربر', 'callback_data' => 'admin_monitor_view:t:' . $TgId . ':0:all:0'],
['text' => 'مشاهده کاربر', 'callback_data' => 'admin_user_view:' . $TgId . ':0'],
];
} elseif ($DeviceRowId > 0) {
$KeyboardRows[] = [
['text' => 'رصد این دستگاه', 'callback_data' => 'admin_monitor_view:d:' . $DeviceRowId . ':0:all:0'],
];
}
$KeyboardRows[] = [['text' => 'مدیریت', 'callback_data' => 'مدیریت']];

$Message = implode("\n", $Lines);
$Delivered = false;
foreach ($Admins as $AdminId) {
if ($AdminId <= 0) continue;
try {
if (TelegramClient::sendReadableMessage($AdminId, null, $Message, ['inline_keyboard' => $KeyboardRows])) {
$Delivered = true;
}
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][SupportReport] send failed: ' . $Error->getMessage());
}
}

if (!$Delivered) {
Repository::setSetting($RateKey, '0');
self::fail(502, 'telegram_failed', 'ارسال گزارش به ربات تلگرام ناموفق بود؛ کمی بعد دوباره تلاش کنید.');
}
self::ok([
'sent' => true,
'message' => 'مشخصات دستگاه و گزارش خطاها بلافاصله برای پشتیبانی ارسال شد.',
]);
}

private static function connectDiagnostic(array $Body): void {
$Token = trim((string)($Body['token'] ?? self::bearer()));
$DeviceId = trim((string)($Body['device_id'] ?? ''));
$Platform = trim((string)($Body['platform'] ?? ''));
$AppVersion = trim((string)($Body['app_version'] ?? ''));
$Diag = is_array($Body['diagnostic'] ?? null) ? $Body['diagnostic'] : [];
if ($Diag === [] || !isset($Diag['verdict'])) {
self::fail(422, 'empty_diagnostic', 'گزارش تشخیص اتصال معتبر نیست.');
}

$Sender = self::resolveSupportSender($Token, $DeviceId, '');
$EffectiveDeviceId = $DeviceId !== '' ? $DeviceId : (string)($Sender['device_id'] ?? '');
$RateKey = 'app_conn_diag_' . md5(self::clientIp());
$Now = time();
if (method_exists(Repository::class, 'claimCooldown')
&& !Repository::claimCooldown($RateKey, 60)) {
self::fail(429, 'rate_limited', 'گزارش تشخیص اتصال به تازگی ارسال شده است.');
}

$Admins = Context::administratorIds();
if ($Admins === []) {
self::fail(503, 'admin_unavailable', 'حساب مدیریت در ربات تلگرام تنظیم نشده است.');
}

$UserRow = $Sender['user'] ?? null;
$DeviceRow = $Sender['device_row'] ?? null;
$TgId = (int)($Sender['telegram_id'] ?? 0);
$UserName = trim((string)($UserRow['Full_Name'] ?? ($UserRow['First_Name'] ?? '')));
$DeviceName = is_array($DeviceRow) ? trim((string)($DeviceRow['Device_Name'] ?? '')) : '';
$DeviceRowId = (int)(is_array($DeviceRow) ? ($DeviceRow['ID'] ?? 0) : 0);
$Verdict = (string)$Diag['verdict'];

$VerdictLabels = [
'no_internet' => ' اینترنت دستگاه یا شبکه ی محلی در دسترس نیست؛ فیلتر سرور قابل تشخیص نیست',
'likely_filtered' => ' احتمال فیلتر IP یا پورت سرور توسط اپراتور',
'tcp_open_protocol_failed' => ' TCP به سرور باز است؛ خطا احتمالاً در پروتکل یا فیلتر لایه ی بالاتر است',
'server_refused' => ' سرور اتصال را رد می کند (پورت بسته یا سرور خاموش)',
'dns_issue' => ' نام دامنه ی سرور در شبکه ی کاربر پاسخ نداد (احتمال مشکل DNS)',
];
$VerdictText = $VerdictLabels[$Verdict] ?? ' نامشخص';

$Lines = [];
$Lines[] = ' <b>تشخیص اتصال ناموفق از برنامه آمبرلا</b>';
$Lines[] = ' زمان ثبت: <b>' . self::supportEsc(Helper::formatPersianDate($Now, true)) . '</b>';
$Lines[] = '';
$Lines[] = ' <b>نتیجه:</b> ' . self::supportEsc($VerdictText);
$Lines[] = '';
if ($UserName !== '') {
$Lines[] = ' کاربر: ' . ($TgId > 0 ? '<a href="tg://user?id=' . $TgId . '">' . self::supportEsc($UserName) . '</a>' : '<b>' . self::supportEsc($UserName) . '</b>');
} else {
$Lines[] = ' کاربر: <i>مهمان / پیش از ورود</i>';
}
if ($TgId > 0) $Lines[] = '• آیدی تلگرام: <code>' . $TgId . '</code>';
$Lines[] = ' دستگاه: ' . self::supportEsc($DeviceName !== '' ? $DeviceName : '-')
. ' | نسخه ' . self::supportEsc($AppVersion !== '' ? $AppVersion : '-')
. ' | ' . self::supportEsc($Platform !== '' ? $Platform : '-');
$Lines[] = ' اینترنت دستگاه هنگام آزمایش: ' . (!empty($Diag['device_online']) ? 'متصل' : 'قطع');

$Lines[] = '';
$Lines[] = ' <b>نقاط کنترل:</b>';
foreach (array_slice((array)($Diag['controls'] ?? []), 0, 6) as $Control) {
if (!is_array($Control)) continue;
$Lines[] = '• ' . self::supportEsc((string)($Control['label'] ?? '')) . ' <code>' . self::supportEsc((string)($Control['host'] ?? '')) . ':' . (int)($Control['port'] ?? 0) . '</code> — TCP: ' . self::connectDiagOutcome((array)($Control['tcp'] ?? []));
}

$Lines[] = '';
$Lines[] = ' <b>سرورهای مقصد:</b>';
$TargetCount = 0;
foreach (array_slice((array)($Diag['targets'] ?? []), 0, 6) as $Target) {
if (!is_array($Target)) continue;
$TargetCount++;
$Protocol = trim((string)($Target['protocol'] ?? ''));
$Lines[] = '• <code>' . self::supportEsc((string)($Target['host'] ?? '')) . ':' . (int)($Target['port'] ?? 0) . '</code>'
. ($Protocol !== '' ? ' (' . self::supportEsc($Protocol) . ')' : '')
. ' — DNS: ' . self::connectDiagOutcome((array)($Target['dns'] ?? []))
. ' | TCP: ' . self::connectDiagOutcome((array)($Target['tcp'] ?? []))
. '  ' . self::connectDiagTargetVerdict((string)($Target['verdict'] ?? ''));
}
if ($TargetCount === 0) $Lines[] = '• <i>سرور غیراضطراری برای آزمایش وجود نداشت.</i>';

$LastError = trim((string)($Diag['last_error'] ?? ''));
if ($LastError !== '') {
$Clip = function_exists('mb_substr') ? mb_substr($LastError, 0, 300, 'UTF-8') : substr($LastError, 0, 300);
$Lines[] = '';
$Lines[] = ' <b>خطای نهایی برنامه:</b>';
$Lines[] = '<pre>' . self::supportEsc($Clip) . '</pre>';
}

$KeyboardRows = [];
if ($TgId > 0) {
$KeyboardRows[] = [
['text' => 'رصد این کاربر', 'callback_data' => 'admin_monitor_view:t:' . $TgId . ':0:all:0'],
['text' => 'مشاهده کاربر', 'callback_data' => 'admin_user_view:' . $TgId . ':0'],
];
} elseif ($DeviceRowId > 0) {
$KeyboardRows[] = [
['text' => 'رصد این دستگاه', 'callback_data' => 'admin_monitor_view:d:' . $DeviceRowId . ':0:all:0'],
];
}
$KeyboardRows[] = [['text' => 'مدیریت', 'callback_data' => 'مدیریت']];

$Message = implode("\n", $Lines);
$Delivered = false;
foreach ($Admins as $AdminId) {
if ($AdminId <= 0) continue;
try {
if (TelegramClient::sendReadableMessage($AdminId, null, $Message, ['inline_keyboard' => $KeyboardRows])) {
$Delivered = true;
}
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][ConnectDiagnostic] send failed: ' . $Error->getMessage());
}
}

if (!$Delivered) {
self::fail(502, 'telegram_failed', 'ارسال گزارش تشخیص به ربات تلگرام ناموفق بود.');
}

Repository::setSetting($RateKey, (string)$Now);
self::ok([
'sent' => true,
'message' => 'گزارش تشخیص اتصال برای پشتیبانی ارسال شد.',
]);
}

private static function connectDiagOutcome(array $Step): string {
$Labels = [
'ok' => ' برقرار',
'timeout' => ' تایم اوت',
'reset' => ' ریست شد',
'refused' => ' رد شد',
'unreachable' => ' مسیر نیست',
'dns_failed' => ' DNS ناموفق',
'skipped' => '— انجام نشد',
'error' => ' خطا',
];
$Key = (string)($Step['outcome'] ?? '');
$Text = $Labels[$Key] ?? '';
if (isset($Step['ms']) && (int)$Step['ms'] > 0) {
$Text .= ' (' . (int)$Step['ms'] . ' ms)';
}
return $Text;
}

private static function connectDiagTargetVerdict(string $Verdict): string {
$Labels = [
'tcp_open' => 'TCP باز است',
'tcp_blocked_suspect' => 'احتمال فیلتر',
'refused' => 'پورت بسته یا سرور خاموش',
'unreachable' => 'مسیر به سرور نیست',
'dns_failed' => 'مشکل DNS',
];
return self::supportEsc($Labels[$Verdict] ?? 'نامشخص');
}

private static function resolveSupportSender(string $Token, string $DeviceId, string $Phone): array {
$Db = Database::getInstance();
$SessionRow = null;
$DeviceRow = null;
$UserRow = null;
$TelegramId = 0;
$Uuid = '';

if ($Token !== '') {
$SessionRow = self::sessionRow($Token, true);
if ($SessionRow === null) self::fail(401, 'invalid_token', 'نشست منقضی شده است.');
$DeviceId = trim((string)($SessionRow['Device_ID'] ?? $DeviceId));
$Uuid = trim((string)($SessionRow['User_UUID'] ?? ''));
$TelegramId = (int)($SessionRow['Telegram_ID'] ?? 0);
}

if ($DeviceId !== '') {
try {
$DeviceRow = $Db->fetch(
'SELECT * FROM `App_Devices` WHERE `Device_ID` = ? LIMIT 1',
[$DeviceId]
);
} catch (Throwable) {}
if (is_array($DeviceRow)) {
if ($Uuid === '' || $Uuid === '_') $Uuid = trim((string)($DeviceRow['User_UUID'] ?? ''));
if ($TelegramId <= 0) $TelegramId = (int)($DeviceRow['Telegram_ID'] ?? 0);
if ($Phone === '') $Phone = trim((string)($DeviceRow['Phone'] ?? ''));
}
}

if ($TelegramId > 0) {
$UserRow = Repository::getUser($TelegramId);
}
if (($UserRow === null || $UserRow === []) && $Uuid !== '' && $Uuid !== '_') {
$UserRow = self::resolveBotUser($Uuid, 0);
if (is_array($UserRow) && !empty($UserRow['Telegram_ID'])) {
$TelegramId = (int)$UserRow['Telegram_ID'];
}
}
if (($UserRow === null || $UserRow === []) && $Phone !== '') {
$FoundByPhone = Repository::findUserByIdentifier($Phone);
if (is_array($FoundByPhone) && $FoundByPhone !== []) {
$UserRow = $FoundByPhone;
$TelegramId = (int)($FoundByPhone['Telegram_ID'] ?? $TelegramId);
if ($Uuid === '' || $Uuid === '_') $Uuid = trim((string)($FoundByPhone['Client_ID'] ?? ''));
}
}

return [
'device_id' => $DeviceId,
'user_uuid' => $Uuid,
'telegram_id' => $TelegramId,
'device_row' => $DeviceRow,
'user' => $UserRow,
];
}

private static function supportEsc(string $Text): string {
$Clean = Helper::stripZwnj(Helper::repairMojibake($Text));
return htmlspecialchars($Clean, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8');
}

private static function ping(): void {
self::ok([
'time' => gmdate('c'),
'version' => '4',
'features' => ['signin', 'device_confirm', 'notifications', 'filter', 'offers', 'subscription_fetch', 'paid_plans', 'subscription_purchase', 'activity_monitor', 'support_report', 'app_announcement', 'promo_announcement', 'security_alert', 'nightly_report', 'user_settings'],
'announcement' => self::announcementPayload(),
'promo_announcement' => self::promoAnnouncementPayload(),
'occasion_control' => self::occasionControlPayload(),
'force_update' => self::forceUpdatePayload(),
]);
}

private static function announcementPayload(): array {
if (class_exists('BotConfig') && method_exists('BotConfig', 'getAppAnnouncement')) {
return BotConfig::getAppAnnouncement();
}
$Channel = (class_exists('BotConfig') && method_exists('BotConfig', 'getChannelUrl'))
? BotConfig::getChannelUrl()
: 'https://t.me/UmbrellaVPN_Channel';
return [
'enabled' => true,
'version' => 1,
'title' => 'به کانال رسمی آمبرلا بپیوندید',
'body' => ' فیلترشکن آمبرلا؛ برای دریافت به روز رسانی ها و اخبار، عضو کانال رسمی تلگرام شوید.',
'button_text' => 'عضویت در کانال رسمی',
'button_url' => $Channel,
'interval_hours' => 168,
'starts_at' => 0,
'updated_at' => 0,
];
}

private static function promoAnnouncementPayload(): array {
if (class_exists('BotConfig') && method_exists('BotConfig', 'getPromoAnnouncement')) {
$Enabled = BotConfig::enabledPromoAnnouncements();
$Promo = $Enabled[0] ?? BotConfig::getPromoAnnouncement();
$Items = [];
foreach ($Enabled as $Item) {
unset($Item['image_file_id']);
$Items[] = $Item;
}
unset($Promo['image_file_id']);
$Promo['items'] = $Items;
return $Promo;
}
return [
'enabled' => false,
'version' => 1,
'title' => 'پیشنهاد ویژه آمبرلا',
'body' => '',
'image_url' => '',
'button_text' => 'مشاهده جزئیات',
'button_url' => '',
'interval_hours' => 24,
'starts_at' => 0,
'updated_at' => 0,
];
}

private static function announcement(): void {
$Channel = (class_exists('BotConfig') && method_exists('BotConfig', 'getChannelUrl'))
? BotConfig::getChannelUrl()
: 'https://t.me/UmbrellaVPN_Channel';
self::ok([
'announcement' => self::announcementPayload(),
'promo_announcement' => self::promoAnnouncementPayload(),
'occasion_control' => self::occasionControlPayload(),
'force_update' => self::forceUpdatePayload(),
'channel_url' => $Channel,
'checked_at' => gmdate('c'),
]);
}

private static function promoImage(): void {
$Key = strtolower(trim((string)($_GET['k'] ?? '')));
$Media = (class_exists('BotConfig') && method_exists('BotConfig', 'getPromoImageMedia'))
? BotConfig::getPromoImageMedia($Key)
: null;
if ($Media === null || ($Media['bytes'] ?? '') === '') {
http_response_code(404);
header('Content-Type: application/json; charset=UTF-8');
echo json_encode(['ok' => false, 'error' => 'image_not_found'], self::JSON_FLAGS);
return;
}
if (function_exists('header_remove')) {
@header_remove('Cache-Control');
}
header('Content-Type: ' . (string)$Media['mime']);
header('Cache-Control: public, max-age=86400');
header('X-Content-Type-Options: nosniff');
header('Content-Length: ' . strlen((string)$Media['bytes']));
echo (string)$Media['bytes'];
}

private static function securityAlert(array $Body): void {
self::ok(self::processSecurityAlert($Body));
}

private static function processSecurityAlert(array $Body): array {
$Token = trim((string)($Body['token'] ?? self::bearer()));
$RawDeviceId = trim((string)($Body['device_id'] ?? ''));
$DeviceName = trim((string)($Body['device_name'] ?? ''));
$Platform = trim((string)($Body['platform'] ?? ''));
$RawThreats = is_array($Body['threats'] ?? null) ? $Body['threats'] : [];
$RawNeutralized = is_array($Body['neutralized'] ?? null) ? $Body['neutralized'] : [];
$RawResolved = is_array($Body['resolved_keys'] ?? null) ? $Body['resolved_keys'] : [];

$Db = Database::getInstance();
$Session = $Token !== '' ? self::sessionRow($Token) : null;
$EffectiveDeviceId = $Session !== null
? (string)($Session['Device_ID'] ?? '')
: self::safeDeviceId($RawDeviceId);

if ($EffectiveDeviceId === '') {
self::fail(422, 'invalid_device', 'شناسه دستگاه ارسال نشد.');
}

$UUID = trim((string)($Session['User_UUID'] ?? ''));
$TelegramId = (int)($Session['Telegram_ID'] ?? 0);
$DeviceRow = $Db->fetch(
'SELECT `ID`, `Device_ID`, `User_UUID`, `Telegram_ID`, `Device_Name`, `Platform`, `Is_Trusted` FROM `App_Devices` WHERE `Device_ID` = ? LIMIT 1',
[$EffectiveDeviceId]
);

if ($Session === null) {
if ($DeviceRow === null || (int)($DeviceRow['Is_Trusted'] ?? 0) !== 1) {
return [
'stored' => 0,
'notified' => false,
'new_threats' => 0,
'neutralized_count' => 0,
'reason' => 'unlinked_device',
];
}
if ($UUID === '') {
$UUID = trim((string)($DeviceRow['User_UUID'] ?? ''));
}
if ($TelegramId <= 0) {
$TelegramId = (int)($DeviceRow['Telegram_ID'] ?? 0);
}
}

if ($TelegramId <= 0 && $UUID !== '' && $UUID !== '_') {
$TelegramId = self::autoLinkTelegramOwner($EffectiveDeviceId, $UUID, 0);
if ($TelegramId <= 0) {
$LinkedUser = self::resolveBotUser($UUID, 0);
$TelegramId = (int)($LinkedUser['Telegram_ID'] ?? 0);
}
}

if ($DeviceName === '' && $DeviceRow !== null) {
$DeviceName = trim((string)($DeviceRow['Device_Name'] ?? ''));
}
if ($Platform === '' && $DeviceRow !== null) {
$Platform = trim((string)($DeviceRow['Platform'] ?? ''));
}
self::storeSecurityDeviceState($EffectiveDeviceId, $Body);

$Now = time();
$Cooldown = 86400;
$NeutralizedCooldown = 300;
$AllowedCategories = [
'malware',
'conflicting_vpn',
'adware',
'suspicious',
'malicious_download',
'malicious_link',
];

$ResolvedKeys = [];
foreach ($RawResolved as $RK) {
$CleanKey = mb_substr(trim((string)$RK), 0, 180);
if ($CleanKey !== '') {
$ResolvedKeys[] = $CleanKey;
}
}
if ($ResolvedKeys !== []) {
$Marks = implode(',', array_fill(0, count($ResolvedKeys), '?'));
$Db->execute(
"UPDATE `App_Security_Alerts` SET `Resolved` = 1 WHERE `Device_ID` = ? AND `Threat_Key` IN ({$Marks})",
array_merge([$EffectiveDeviceId], $ResolvedKeys)
);
}

$NormalizedThreats = [];
$SeenKeys = [];
foreach ($RawThreats as $Item) {
if (!is_array($Item)) {
continue;
}
$Key = mb_substr(trim((string)($Item['key'] ?? '')), 0, 180);
$Name = mb_substr(trim(Helper::stripZwnj((string)($Item['name'] ?? ''))), 0, 180);
if ($Key === '' || $Name === '' || isset($SeenKeys[$Key])) {
continue;
}
$SeenKeys[$Key] = true;
$Category = strtolower(trim((string)($Item['category'] ?? 'malware')));
if ($Category === 'conflicting_vpn') {
continue;
}
if (!in_array($Category, $AllowedCategories, true)) {
$Category = 'malware';
}
$Severity = strtolower(trim((string)($Item['severity'] ?? 'high')));
if (!in_array($Severity, ['critical', 'high', 'medium', 'low'], true)) {
$Severity = 'high';
}
$Target = mb_substr(trim((string)($Item['target'] ?? '')), 0, 240);
$Detail = mb_substr(trim(Helper::stripZwnj((string)($Item['detail'] ?? ''))), 0, 240);
$NormalizedThreats[] = [
'key' => $Key,
'name' => $Name,
'category' => $Category,
'severity' => $Severity,
'target' => $Target,
'detail' => $Detail,
];
}

$NormalizedNeutralized = [];
$SeenNeutralized = [];
foreach ($RawNeutralized as $Item) {
if (!is_array($Item)) {
continue;
}
$Key = mb_substr(trim((string)($Item['key'] ?? '')), 0, 180);
$Name = mb_substr(trim(Helper::stripZwnj((string)($Item['name'] ?? ''))), 0, 180);
if ($Key === '' || $Name === '' || isset($SeenNeutralized[$Key])) {
continue;
}
$SeenNeutralized[$Key] = true;
$Category = strtolower(trim((string)($Item['category'] ?? 'malicious_download')));
if ($Category === 'conflicting_vpn') {
continue;
}
if (!in_array($Category, $AllowedCategories, true)) {
$Category = 'malicious_download';
}
$Severity = strtolower(trim((string)($Item['severity'] ?? 'high')));
if (!in_array($Severity, ['critical', 'high', 'medium', 'low'], true)) {
$Severity = 'high';
}
$Action = strtolower(trim((string)($Item['action'] ?? 'deleted')));
if (!in_array($Action, ['deleted', 'blocked_connection', 'blocked_url', 'quarantined'], true)) {
$Action = 'deleted';
}
$Target = mb_substr(trim((string)($Item['target'] ?? '')), 0, 240);
$Detail = mb_substr(trim(Helper::stripZwnj((string)($Item['detail'] ?? ''))), 0, 240);
$NormalizedNeutralized[] = [
'key' => $Key,
'name' => $Name,
'category' => $Category,
'severity' => $Severity,
'action' => $Action,
'target' => $Target,
'detail' => $Detail,
];
}

if (!empty($Body['sync_all'])) {
if ($NormalizedThreats === []) {
$Db->execute('UPDATE `App_Security_Alerts` SET `Resolved` = 1 WHERE `Device_ID` = ?', [$EffectiveDeviceId]);
} else {
$ActiveKeys = array_column($NormalizedThreats, 'key');
$Marks = implode(',', array_fill(0, count($ActiveKeys), '?'));
$Db->execute(
"UPDATE `App_Security_Alerts` SET `Resolved` = 1 WHERE `Device_ID` = ? AND `Threat_Key` NOT IN ({$Marks})",
array_merge([$EffectiveDeviceId], $ActiveKeys)
);
}
}

$ToNotify = [];
$ToNotifyNeutralized = [];
$StoredCount = 0;
foreach ($NormalizedThreats as $Threat) {
$Existing = $Db->fetch(
'SELECT `ID`, `Last_Notified_At`, `Resolved` FROM `App_Security_Alerts` WHERE `Device_ID` = ? AND `Threat_Key` = ? LIMIT 1',
[$EffectiveDeviceId, $Threat['key']]
);
$ShouldNotify = $Existing === null
|| (int)($Existing['Resolved'] ?? 0) === 1
|| (int)($Existing['Last_Notified_At'] ?? 0) <= 0
|| ($Now - (int)($Existing['Last_Notified_At'] ?? 0)) >= $Cooldown;

$Db->execute(
'INSERT INTO `App_Security_Alerts`
(`Device_ID`, `User_UUID`, `Telegram_ID`, `Threat_Key`, `Threat_Name`, `Category`, `Severity`, `Target`, `First_Detected_At`, `Last_Detected_At`, `Last_Notified_At`, `Hit_Count`, `Resolved`)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, 1, 0)
ON DUPLICATE KEY UPDATE
`User_UUID` = COALESCE(NULLIF(VALUES(`User_UUID`), \'\'), `User_UUID`),
`Telegram_ID` = COALESCE(NULLIF(VALUES(`Telegram_ID`), 0), `Telegram_ID`),
`Threat_Name` = VALUES(`Threat_Name`),
`Category` = VALUES(`Category`),
`Severity` = VALUES(`Severity`),
`Target` = VALUES(`Target`),
`Last_Detected_At` = VALUES(`Last_Detected_At`),
`Hit_Count` = `Hit_Count` + 1,
`Resolved` = 0',
[
$EffectiveDeviceId,
$UUID !== '' ? $UUID : null,
$TelegramId > 0 ? $TelegramId : null,
$Threat['key'],
$Threat['name'],
$Threat['category'],
$Threat['severity'],
$Threat['target'],
$Now,
$Now,
]
);
$StoredCount++;
if ($ShouldNotify) {
$ToNotify[] = $Threat;
}
}

foreach ($NormalizedNeutralized as $Item) {
if (isset($SeenKeys[$Item['key']])) {
continue;
}
$Existing = $Db->fetch(
'SELECT `ID`, `Last_Notified_At`, `Resolved` FROM `App_Security_Alerts` WHERE `Device_ID` = ? AND `Threat_Key` = ? LIMIT 1',
[$EffectiveDeviceId, $Item['key']]
);
$ShouldNotify = $Existing === null
|| (int)($Existing['Last_Notified_At'] ?? 0) <= 0
|| ($Now - (int)($Existing['Last_Notified_At'] ?? 0)) >= $NeutralizedCooldown;

$Db->execute(
'INSERT INTO `App_Security_Alerts`
(`Device_ID`, `User_UUID`, `Telegram_ID`, `Threat_Key`, `Threat_Name`, `Category`, `Severity`, `Target`, `First_Detected_At`, `Last_Detected_At`, `Last_Notified_At`, `Hit_Count`, `Resolved`)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, 1, 0)
ON DUPLICATE KEY UPDATE
`User_UUID` = COALESCE(NULLIF(VALUES(`User_UUID`), \'\'), `User_UUID`),
`Telegram_ID` = COALESCE(NULLIF(VALUES(`Telegram_ID`), 0), `Telegram_ID`),
`Threat_Name` = VALUES(`Threat_Name`),
`Category` = VALUES(`Category`),
`Severity` = VALUES(`Severity`),
`Target` = VALUES(`Target`),
`Last_Detected_At` = VALUES(`Last_Detected_At`),
`Hit_Count` = `Hit_Count` + 1,
`Resolved` = 1',
[
$EffectiveDeviceId,
$UUID !== '' ? $UUID : null,
$TelegramId > 0 ? $TelegramId : null,
$Item['key'],
$Item['name'],
$Item['category'],
$Item['severity'],
$Item['target'],
$Now,
$Now,
]
);
$StoredCount++;
if ($ShouldNotify) {
$ToNotifyNeutralized[] = $Item;
}
}

if ($NormalizedNeutralized !== []) {
$NeutralizedKeys = array_column($NormalizedNeutralized, 'key');
$Marks = implode(',', array_fill(0, count($NeutralizedKeys), '?'));
$Db->execute(
"UPDATE `App_Security_Alerts` SET `Resolved` = 1 WHERE `Device_ID` = ? AND `Threat_Key` IN ({$Marks})",
array_merge([$EffectiveDeviceId], $NeutralizedKeys)
);
}

$Notified = false;
if (($ToNotify !== [] || $ToNotifyNeutralized !== []) && $TelegramId > 0) {
$User = Repository::getUser($TelegramId);
$ChatId = (int)($User['Chat_ID'] ?? 0);
if ($ChatId <= 0) {
$ChatId = $TelegramId;
}
$UserName = trim((string)($User['Full_Name'] ?? ($User['First_Name'] ?? 'کاربر')));
if ($UserName === '') {
$UserName = 'کاربر';
}
$PlatLabel = method_exists('Helper', 'formatPlatform') ? Helper::formatPlatform($Platform) : ($Platform !== '' ? $Platform : 'دستگاه');
$DevLabel = $DeviceName !== '' ? $DeviceName . ' (' . $PlatLabel . ')' : $PlatLabel;
$TimeLabel = method_exists('Helper', 'formatPersianDate') ? Helper::formatPersianDate($Now, true) : gmdate('Y-m-d H:i', $Now);

$MsgLines = [
Helper::frame('کاربر', $UserName, 'هشدار امنیتی دستگاه', $TelegramId),
' <b>گزارش فوری سپر امنیتی آمبرلا</b>',
' دستگاه: <b>' . self::supportEsc($DevLabel) . '</b>',
' زمان: <b>' . self::supportEsc($TimeLabel) . '</b>',
];

if ($ToNotifyNeutralized !== []) {
$MsgLines[] = '';
$MsgLines[] = ' <b>موارد خطرناک زیر شناسایی و فوراً حذف / مسدود شدند:</b>';
foreach (array_slice($ToNotifyNeutralized, 0, 8) as $Item) {
$ActionPrefix = match($Item['action']) {
'blocked_connection', 'blocked_url' => ' مسدودسازی لینک / دامنه تروجانی',
'quarantined' => ' قرنطینه امنیتی فایل',
default => ' حذف خودکار فایل / بدافزار آلوده',
};
$MsgLines[] = '• <b>' . $ActionPrefix . ':</b> ' . self::supportEsc($Item['name']);
if ($Item['target'] !== '') {
$MsgLines[] = ' مسیر/نشانی: <code>' . self::supportEsc(mb_substr($Item['target'], 0, 120)) . '</code>';
}
if ($Item['detail'] !== '') {
$MsgLines[] = ' توضیح: ' . self::supportEsc(mb_substr($Item['detail'], 0, 140));
}
}
if (count($ToNotifyNeutralized) > 8) {
$MsgLines[] = '… و ' . Helper::toPersian((string)(count($ToNotifyNeutralized) - 8)) . ' مورد دیگر';
}
}

if ($ToNotify !== []) {
$MsgLines[] = '';
$MsgLines[] = ' <b>موارد مخرب یا ناسازگار نیازمند پاکسازی روی دستگاه:</b>';
foreach (array_slice($ToNotify, 0, 8) as $Item) {
$CatText = match($Item['category']) {
'conflicting_vpn' => 'فیلترشکن ناسازگار / رقیب',
'adware' => 'تبلیغ افزار مزاحم',
'suspicious' => 'فایل یا سرویس مشکوک',
'malicious_download' => 'فایل دانلودی آلوده',
'malicious_link' => 'لینک تروجانی / فیشینگ',
default => 'بدافزار / ابزار مخرب',
};
$MsgLines[] = '• <b>' . self::supportEsc($Item['name']) . '</b> (' . $CatText . ')';
if ($Item['target'] !== '') {
$MsgLines[] = ' مسیر/شناسه: <code>' . self::supportEsc(mb_substr($Item['target'], 0, 120)) . '</code>';
}
}
if (count($ToNotify) > 8) {
$MsgLines[] = '… و ' . Helper::toPersian((string)(count($ToNotify) - 8)) . ' مورد دیگر';
}
$MsgLines[] = '';
$MsgLines[] = ' برای محافظت از امنیت حساب و جلوگیری از تداخل شبکه، اتصال آمبرلا تا پاکسازی موارد فعال بالا مسدود است. از بخش <b>سپر امنیتی</b> داخل برنامه آمبرلا نسبت به حذف اقدام کنید.';
}

$Message = implode("\n", $MsgLines);
$Security_Rows = [
[['text' => 'گزارش کامل سپر امنیتی', 'callback_data' => 'user_security_shield']],
];
if (class_exists('Menu') && method_exists('Menu', 'userHome')) {
$Security_Rows[] = Menu::userHome();
}
try {
if (TelegramClient::sendReadableMessage($ChatId, null, $Message, TelegramClient::inlineKeyboard($Security_Rows))) {
$Notified = true;
}
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][SecurityAlert] telegram send failed: ' . $Error->getMessage());
}

if ($Notified) {
$NotifiedKeys = array_values(array_unique(array_merge(
array_column($ToNotify, 'key'),
array_column($ToNotifyNeutralized, 'key')
)));
if ($NotifiedKeys !== []) {
$Marks = implode(',', array_fill(0, count($NotifiedKeys), '?'));
$Db->execute(
"UPDATE `App_Security_Alerts` SET `Last_Notified_At` = ? WHERE `Device_ID` = ? AND `Threat_Key` IN ({$Marks})",
array_merge([$Now, $EffectiveDeviceId], $NotifiedKeys)
);
}
}
}

return [
'stored' => $StoredCount,
'new_threats' => count($ToNotify),
'neutralized_count' => count($ToNotifyNeutralized),
'notified' => $Notified,
];
}

private static function diag(): void {
$Env_Secret = Environment::getAppGatewaySecret();

$Key = (string)($_GET['key'] ?? '');

if ($Env_Secret === '' || !hash_equals($Env_Secret, $Key)) {
self::fail(403, 'diag_locked', 'ask the admin for the diag key');
}

$Env_File = dirname(__DIR__, 2) . '/.env';

$Out = [
'php' => PHP_VERSION_ID,
'pdo_mysql' => extension_loaded('pdo_mysql'),
'env_file' => is_file($Env_File),
'db_host_set' => Environment::getDatabaseHost() !== '',
'db_name_set' => Environment::getDatabaseName() !== '',
'db_user_set' => Environment::getDatabaseUser() !== '',
'app_secret_set' => AppSecret::get() !== '',
'app_secret_from_env' => AppSecret::fromEnvironment(),
'app_secret_stored' => AppSecret::stored() !== '',
];

try {
Database::getInstance()->fetch('SELECT 1 AS ok');
$Out['db'] = 'ok';
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway-Diag] connect: ' . $Error->getMessage());
$Out['db'] = 'error';
}

try {
$Probe = \ServerClient::listUsers();
$Probe_Status = (int)($Probe['StatusCode'] ?? 0);
$Out['panel'] = ($Probe_Status > 0 && $Probe_Status < 300 && is_array($Probe['Json'] ?? null)) ? 'ok' : 'http_' . $Probe_Status;
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway-Diag] panel probe: ' . $Error->getMessage());
$Out['panel'] = 'error';
}

if ($Out['db'] === 'ok') {
try {
$Row = Database::getInstance()->fetch("SHOW TABLES LIKE 'App_SignIn_Requests'");
$Out['signin_table'] = $Row ? 'ok' : 'missing';
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway-Diag] table: ' . $Error->getMessage());
$Out['signin_table'] = 'error';
}
}

self::ok($Out);
}

private static function otpGlobalCapClaim(): bool {
$Max = Environment::getAppOtpMaxHourly();

if ($Max <= 0) return true;
$Bucket = 'app_otp_hour_' . date('YmdH');
if (method_exists(Repository::class, 'incrementCounterBelowCap')) {
return Repository::incrementCounterBelowCap($Bucket, $Max);
}
$Current = (int)Repository::getSetting($Bucket, 0);
if ($Current >= $Max) return false;
Repository::setSetting($Bucket, (string)($Current + 1));
return true;
}

private static function sendConfirmation(array $Row, int $Telegram_Id, string $Rollback_Stage): bool {
$Challenge = (string)$Row['Challenge'];

try {
$Changed = Database::getInstance()->execute(
'UPDATE `App_SignIn_Requests` SET `Stage` = ?, `Confirmed_At` = ? WHERE `Challenge` = ? AND `Stage` = ?',
['awaiting_telegram', time(), $Challenge, $Rollback_Stage === 'needs_telegram' ? 'awaiting_telegram' : $Rollback_Stage]
)->rowCount();
if ($Changed === 0) return false;
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway] stage flip failed for ' . $Challenge . ': ' . $Error->getMessage());
return false;
}

try {
TelegramClient::sendSystemMessage(
$Telegram_Id,
self::deviceMessage($Row),
TelegramClient::inlineKeyboard([[
['text' => ' خودم بودم', 'callback_data' => 'app_approve:' . $Challenge],
['text' => ' نبودم', 'callback_data' => 'app_deny:' . $Challenge],
]])
);
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway] confirmation message failed: ' . $Error->getMessage());

try {
Database::getInstance()->execute(
'UPDATE `App_SignIn_Requests` SET `Stage` = ? WHERE `Challenge` = ? AND `Stage` = ?',
[$Rollback_Stage, $Challenge, 'awaiting_telegram']
);
}

catch (Throwable) {
}

return false;
}

Repository::logAdminAction(
0,
'app_signin_pending',
null,
'device=' . $Row['Device_ID'] . ' phone=' . $Row['Phone'],
self::clientIp()
);

return true;
}

private static function resolveAccount(string $Phone, string $Full_Name, int $Telegram_Id = 0, array $Device_Meta = []): array {
[$Account] = self::findCustomerAccount($Phone);

if (is_array($Account) && $Account !== []) {
$Existing_UUID = trim((string)($Account['uuid'] ?? ''));
if ($Existing_UUID !== '' && !self::isMeaningfulName((string)($Account['name'] ?? '')) && self::isMeaningfulName($Full_Name)) {
try {
$UpdatedName = PanelClient::update($Existing_UUID, ['name' => $Full_Name]);
if (is_array($UpdatedName) && !empty($UpdatedName['name'])) {
$Account['name'] = $UpdatedName['name'];
} else {
$Account['name'] = $Full_Name;
}
} catch (Throwable) {}
}
if ($Existing_UUID !== '' && $Telegram_Id > 0) {
self::syncBotUserClientId($Telegram_Id, $Existing_UUID);
self::syncLinkedBotUserFromPanel($Existing_UUID, $Telegram_Id, $Account);
}
return $Account;
}

if (PanelClient::lastListError() !== null) {
error_log('[Umbrella-Bot][Gateway] panel list degraded during resolveAccount; no local UUID found for masked-' . substr(md5($Phone), 0, 8) . ', attempting create: ' . PanelClient::lastListError());
}

$Created = PanelClient::create([
'name' => $Full_Name !== '' ? $Full_Name : 'کاربر آمبرلا',
'comment' => $Phone,
'telegram_id' => max(0, $Telegram_Id),
'usage_limit_GB' => self::FREE_PLAN_GB,
'package_days' => self::FREE_PLAN_DAYS,
'is_active' => true,
'enable' => true,
]);

if ($Created === null) {
error_log('[Umbrella-Bot][Gateway] account creation failed for ' . $Phone);
return [];
}

$New_UUID = trim((string)($Created['uuid'] ?? ''));
$Tehran = new DateTimeZone('Asia/Tehran');
$NowTehran = new DateTimeImmutable('now', $Tehran);
$StartDateStr = preg_match('/^\d{4}-\d{2}-\d{2}$/', substr(trim((string)($Created['start_date'] ?? '')), 0, 10)) === 1
? substr(trim((string)$Created['start_date']), 0, 10)
: $NowTehran->format('Y-m-d');
$ExpireStamp = $NowTehran->modify('+' . self::FREE_PLAN_DAYS . ' days')->getTimestamp();

if ($New_UUID !== '') {
try {
Repository::setSetting('App_Free_Claimed_' . $New_UUID, '1');
}
catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway] automatic free plan marker failed for masked-' . substr(md5($Phone), 0, 8) . ': ' . $Error->getMessage());
}
self::persistTimingForApp($New_UUID, $NowTehran->getTimestamp(), self::FREE_PLAN_DAYS, $StartDateStr);
}

if ($Telegram_Id > 0 && $New_UUID !== '') {
self::syncBotUserClientId($Telegram_Id, $New_UUID);
try { Repository::updateUser($Telegram_Id, ['Free_Plan_Claimed' => 1]); }
catch (Throwable $Error) { error_log('[Umbrella-Bot][Gateway] automatic free plan user flag failed: ' . $Error->getMessage()); }
try {
$FreeLimit = (float)max(self::FREE_PLAN_GB, (float)($Created['usage_limit_GB'] ?? self::FREE_PLAN_GB));
Repository::updateUser($Telegram_Id, [
'Subscription' => '۱ روزه',
'Package_Duration' => method_exists('Helper', 'durationLabel') ? Helper::durationLabel(self::FREE_PLAN_DAYS) : '۱ روز',
'Package_Start_Date' => method_exists('Helper', 'formatPersianDate') ? Helper::formatPersianDate($NowTehran->getTimestamp()) : $StartDateStr,
'Expiration_Date' => method_exists('Helper', 'formatExpiration') ? Helper::formatExpiration($ExpireStamp) : $StartDateStr,
'Expiration_Time_Stamp' => $ExpireStamp,
'Total_Usage_GB' => $FreeLimit,
'Used_Usage_GB' => 0.0,
'Remaining_Usage_GB' => $FreeLimit,
'Percent_Usage' => 0.0,
'Client_Status' => 'فعال',
'Server_Is_Active' => 1,
'Server_Enable' => 1,
'Channel_Client_Disabled_At' => null,
'Deactivation_Message' => null,
]);
if (method_exists('Repository', 'schedule')) {
Repository::schedule('منقضی اشتراک', $Telegram_Id, $ExpireStamp);
}
if (method_exists('Repository', 'addSubscriptionLog')) {
Repository::addSubscriptionLog($Telegram_Id, 'activate_free', '۱ روزه', self::FREE_PLAN_DAYS, $FreeLimit, $New_UUID, 'app', $Telegram_Id);
}
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway] automatic free plan user fields failed: ' . $Error->getMessage());
}
if ((int)($Created['telegram_id'] ?? 0) !== $Telegram_Id) {
try {
$LinkedCreated = method_exists(PanelClient::class, 'linkTelegramId')
? PanelClient::linkTelegramId($New_UUID, $Telegram_Id, $Created)
: PanelClient::update($New_UUID, ['telegram_id' => $Telegram_Id]);
if (is_array($LinkedCreated) && (int)($LinkedCreated['telegram_id'] ?? 0) === $Telegram_Id) {
$Created['telegram_id'] = $Telegram_Id;
}
}
catch (Throwable $Error) { error_log('[Umbrella-Bot][Gateway] telegram_id link after create failed for ' . $Phone . ': ' . $Error->getMessage()); }
}
self::syncLinkedBotUserFromPanel($New_UUID, $Telegram_Id, $Created);
self::notifyTelegramAppFreeSignup($Telegram_Id, $New_UUID, $Created, $NowTehran->getTimestamp(), $ExpireStamp, $Device_Meta);
}

Repository::addNotification(null, 'app_signup', 'حساب جدید ساخته شد', $Phone . ' - ' . $Full_Name);
self::notifyAdminNewAppSignup($Created, $Phone, $Full_Name, $Telegram_Id, $Device_Meta);
return $Created;
}

private static function syncBotUserClientId(int $Telegram_Id, string $UUID): void {
if ($Telegram_Id <= 0 || $UUID === '') return;

try {
Database::getInstance()->execute(
"UPDATE `Users` SET `Client_ID` = ? WHERE `Telegram_ID` = ? AND (`Client_ID` IS NULL OR `Client_ID` = '' OR `Client_ID` = '_')",
[$UUID, $Telegram_Id]
);
}
catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway] Users.Client_ID sync failed: ' . $Error->getMessage());
}
}

private static function notifyAdminNewAppSignup(
array $Account,
string $Phone,
string $Full_Name,
int $Telegram_Id = 0,
array $Device_Meta = []
): void {
try {
$Admin_Ids = Context::administratorIds();
if ($Admin_Ids === []) return;

$Display_Name = self::isMeaningfulName($Full_Name)
? $Full_Name
: trim((string)($Account['name'] ?? ''));
if (!self::isMeaningfulName($Display_Name)) {
$Display_Name = 'کاربر جدید آمبرلا';
}
$UUID = trim((string)($Account['uuid'] ?? ''));
$Platform_Raw = trim((string)($Device_Meta['platform'] ?? ''));
$Platform_Fa = $Platform_Raw !== ''
? (method_exists('Helper', 'formatPlatform') ? Helper::formatPlatform($Platform_Raw) : $Platform_Raw)
: 'اپلیکیشن آمبرلا';
$Device_Name = trim((string)($Device_Meta['device_name'] ?? ''));
$App_Version = trim((string)($Device_Meta['app_version'] ?? ''));
$Ip = trim((string)($Device_Meta['ip'] ?? self::clientIp()));
$Usage_GB = (float)($Account['usage_limit_GB'] ?? self::FREE_PLAN_GB);
$Days = (int)($Account['package_days'] ?? self::FREE_PLAN_DAYS);
$Gb_Fa = Helper::toPersian(rtrim(rtrim(number_format($Usage_GB, 2, '.', ''), '0'), '.'));
$Days_Fa = Helper::toPersian((string)$Days);
$Now_Label = method_exists('Helper', 'formatPersianDate')
? Helper::formatPersianDate(time(), true)
: Helper::toPersian(gmdate('Y-m-d H:i'));
$Tg_Label = $Telegram_Id > 0
? ('متصل (<code>' . (int)$Telegram_Id . '</code>)')
: 'در انتظار اولین اتصال ربات';
$SignupUsername = '';
if ($Telegram_Id > 0 && class_exists('Repository') && method_exists('Repository', 'getUser')) {
$TgSignupUser = Repository::getUser($Telegram_Id);
$CandSignupUname = ltrim(trim((string)($TgSignupUser['Username'] ?? '')), '@');
if (preg_match('/^[A-Za-z][A-Za-z0-9_]{2,63}$/', $CandSignupUname) === 1) {
$SignupUsername = $CandSignupUname;
}
}
$Admin_Name = (string)(Repository::getSetting('Admin_Full_Name') ?: Environment::getAdminFullName());

foreach ($Admin_Ids as $Admin_Id) {
$Lines = [
Helper::adminGreetingNamed($Admin_Name, 'ثبت نام کاربر جدید (اپلیکیشن)', (int)$Admin_Id),
' <b>اشتراک رایگان کاربر فعال شد</b>',
' <b>ثبت نام کاربر جدید از طریق برنامه آمبرلا</b>',
'',
' <b>نام و نام خانوادگی:</b> ' . self::supportEsc($Display_Name),
];
if ($SignupUsername !== '') {
$Lines[] = ' <b>نام کاربری:</b> @' . self::supportEsc($SignupUsername);
}
$Lines[] = ' <b>شماره موبایل:</b> <code>' . self::supportEsc($Phone) . '</code>';
$Lines[] = ' <b>پلتفرم / نسخه:</b> ' . self::supportEsc($Platform_Fa . ($App_Version !== '' ? ' · نسخه ' . Helper::toPersian($App_Version) : ''));
if ($Device_Name !== '') {
$Lines[] = ' <b>دستگاه:</b> ' . self::supportEsc($Device_Name);
}
if ($Ip !== '') {
$Lines[] = ' <b>آی پی:</b> <code>' . self::supportEsc($Ip) . '</code>';
}
$Lines[] = " <b>اشتراک فعال شده:</b> اشتراک رایگان ({$Gb_Fa} گیگابایت · {$Days_Fa} روز)";
$Lines[] = ' <b>حساب تلگرام:</b> ' . $Tg_Label;
if ($UUID !== '') {
$Lines[] = ' <b>شناسه کلاینت:</b> <code>' . self::supportEsc($UUID) . '</code>';
}
$Lines[] = ' <b>زمان ثبت نام:</b> ' . self::supportEsc($Now_Label);
$Lines[] = Helper::adminFooter();

$Markup = class_exists('Menu') && method_exists('Menu', 'adminHome')
? TelegramClient::inlineKeyboard([Menu::adminHome()])
: [];
TelegramClient::sendReadableMessage((int)$Admin_Id, null, implode("\n", $Lines), $Markup);
}
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway] notifyAdminNewAppSignup failed: ' . $Error->getMessage());
}
}

private static function storeSecurityDeviceState(string $Device_Id, array $Payload): void {
if ($Device_Id === '' || !class_exists('Repository') || !method_exists('Repository', 'setSetting')) return;
$Has_Shield = isset($Payload['security_status'])
|| isset($Payload['scanned_at_ms'])
|| isset($Payload['scanned_files'])
|| isset($Payload['scanned_apps'])
|| isset($Payload['scanned_processes']);
if (!$Has_Shield) return;
try {
$State = [
'status' => trim((string)($Payload['security_status'] ?? 'safe')),
'scanned_at_ms' => (int)($Payload['scanned_at_ms'] ?? (int)($Payload['timestamp'] ?? (time() * 1000))),
'scanned_files' => max(0, (int)($Payload['scanned_files'] ?? 0)),
'scanned_apps' => max(0, (int)($Payload['scanned_apps'] ?? 0)),
'scanned_processes' => max(0, (int)($Payload['scanned_processes'] ?? 0)),
'updated_at' => time(),
];
Repository::setSetting('App_Security_State_' . sha1($Device_Id), json_encode($State, JSON_UNESCAPED_UNICODE));
} catch (Throwable) {}
}

private static function findCustomerAccount(string $Phone): array {
$Linked = Repository::findUserByPhone($Phone);
$Client_Id = trim((string)($Linked['Client_ID'] ?? ''));
$Linked_Telegram = (int)($Linked['Telegram_ID'] ?? 0);
$Linked_Name = trim((string)($Linked['Full_Name'] ?? ($Linked['First_Name'] ?? '')));

if ($Client_Id !== '' && $Client_Id !== '_') {
$Account = PanelClient::get($Client_Id);

if (is_array($Account) && $Account !== []) {
return [$Account, 'bot_db'];
}

if (PanelClient::lastGetStatus() !== 404) {
error_log('[Umbrella-Bot][App-Auth] panel get transient failure for known bot Client_ID; preserving local UUID');
return [[
'uuid' => $Client_Id,
'name' => $Linked_Name,
'telegram_id' => $Linked_Telegram,
], 'bot_db_cached'];
}

error_log('[Umbrella-Bot][App-Auth] Client_ID stored in the bot DB no longer exists (404); falling back to phone scan');
}

$Prior_Device = Database::getInstance()->fetch(
"SELECT `User_UUID`, `Telegram_ID`, `Full_Name` FROM `App_Devices`
WHERE `Phone` = ? AND `User_UUID` IS NOT NULL AND `User_UUID` != ''
ORDER BY `ID` DESC LIMIT 1",
[$Phone]
);
$Prior_Request = $Prior_Device === null ? Database::getInstance()->fetch(
"SELECT `User_UUID`, `Telegram_ID`, `Full_Name` FROM `App_SignIn_Requests`
WHERE `Phone` = ? AND `User_UUID` IS NOT NULL AND `User_UUID` != ''
ORDER BY `ID` DESC LIMIT 1",
[$Phone]
) : null;

$Cached_Row = $Prior_Device ?? $Prior_Request;
$Cached_UUID = trim((string)($Cached_Row['User_UUID'] ?? ''));

if ($Cached_UUID !== '') {
$Account = PanelClient::get($Cached_UUID);

if (is_array($Account) && $Account !== []) {
return [$Account, 'app_db'];
}

if (PanelClient::lastGetStatus() !== 404) {
return [[
'uuid' => $Cached_UUID,
'name' => trim((string)($Cached_Row['Full_Name'] ?? $Linked_Name)),
'telegram_id' => (int)($Cached_Row['Telegram_ID'] ?? $Linked_Telegram),
], 'app_db_cached'];
}
}

$Account = PanelClient::findByPhone($Phone);

if (is_array($Account) && $Account !== []) {
return [$Account, 'panel'];
}

return [null, 'none'];
}

private static function request(string $Challenge): ?array {
if ($Challenge === '') return null;

$Row = Database::getInstance()->fetch(
'SELECT * FROM `App_SignIn_Requests` WHERE `Challenge` = ? LIMIT 1',
[$Challenge]
);

return $Row;
}

private static function requestFromQuery(): ?array {
return self::request(
preg_replace('/[^a-f0-9]/', '', (string)($_GET['challenge'] ?? '')) ?? ''
);
}

private static function isBlockedAccount(int $TelegramId = 0, string $UUID = '', string $Phone = ''): bool {
$Candidates = [];
if ($TelegramId > 0 && method_exists('Repository', 'getUser')) {
$Candidates[] = Repository::getUser($TelegramId);
}
$UUID = trim($UUID);
if ($UUID !== '' && $UUID !== '_' && method_exists('Repository', 'getUserByClientId')) {
$Candidates[] = Repository::getUserByClientId($UUID);
}
$Phone = trim($Phone);
if ($Phone !== '' && method_exists('Repository', 'findUserByPhone')) {
$Candidates[] = Repository::findUserByPhone($Phone);
}
foreach ($Candidates as $Candidate) {
if (is_array($Candidate) && (int)($Candidate['Is_Blocked'] ?? 0) === 1) return true;
}
return false;
}

private static function sessionRow(string $Token, bool $AllowBlocked = false): ?array {
if ($Token === '') return null;

$Row = Database::getInstance()->fetch(
'SELECT `S`.*, `D`.`Is_Trusted` AS `Device_Trusted`, `D`.`Telegram_ID` AS `Device_Telegram_ID`, `D`.`Phone` AS `Device_Phone`
FROM `App_Sessions` AS `S`
LEFT JOIN `App_Devices` AS `D` ON `D`.`Device_ID` = `S`.`Device_ID`
WHERE `S`.`Token_Hash` = ?
LIMIT 1',
[hash('sha256', $Token)]
);

if ($Row === null) return null;

if (($Row['Device_Trusted'] ?? null) === null && ($Row['Revoked_At'] ?? null) === null) {
try {
Database::getInstance()->execute(
'INSERT IGNORE INTO `App_Devices` (`Device_ID`, `User_UUID`, `Client_ID`, `Telegram_ID`, `Is_Trusted`, `Last_Seen_At`) VALUES (?, ?, ?, ?, 1, ?)',
[(string)$Row['Device_ID'], (string)$Row['User_UUID'], (string)$Row['User_UUID'], (int)($Row['Telegram_ID'] ?? 0) > 0 ? (int)$Row['Telegram_ID'] : null, self::tehranNow()]
);
$Row['Device_Trusted'] = 1;
error_log('[Umbrella-Bot][Gateway] restored missing trusted device row for active session');
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway] missing device restore failed: ' . $Error->getMessage());
}
}

if ((int)($Row['Device_Trusted'] ?? 0) !== 1) {
self::fail(403, 'device_revoked', 'مجوز این دستگاه لغو شده یا حساب پنلی حذف شده است. اتصال فیلترشکن قطع و از حساب خارج می شوید؛ برای استفاده دوباره وارد شوید.');
}

if (($Row['Revoked_At'] ?? null) !== null) return null;
$TelegramId = (int)($Row['Telegram_ID'] ?? 0);
if ($TelegramId <= 0) $TelegramId = (int)($Row['Device_Telegram_ID'] ?? 0);
if (!$AllowBlocked && self::isBlockedAccount($TelegramId, (string)($Row['User_UUID'] ?? ''), (string)($Row['Device_Phone'] ?? ''))) {
self::fail(403, 'account_blocked', 'حساب کاربری شما مسدود شده است؛ اتصال فیلترشکن قطع شد. برای پیگیری با پشتیبانی تماس بگیرید.');
}
return $Row;
}

private static function issueToken(array $Row): string {
$Token = bin2hex(random_bytes(32));
try {
Database::getInstance()->execute(
'INSERT INTO `App_Devices` (`Device_ID`, `User_UUID`, `Client_ID`, `Telegram_ID`, `Device_Name`, `Platform`, `App_Version`, `Phone`, `Is_Trusted`, `Last_Seen_At`) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 1, ?) '
. 'ON DUPLICATE KEY UPDATE `Is_Trusted` = 1, `User_UUID` = COALESCE(NULLIF(VALUES(`User_UUID`), \'\'), `User_UUID`), `Client_ID` = COALESCE(NULLIF(VALUES(`Client_ID`), \'\'), `Client_ID`), `Telegram_ID` = COALESCE(NULLIF(VALUES(`Telegram_ID`), 0), `Telegram_ID`), `Last_Seen_At` = VALUES(`Last_Seen_At`)',
[(string)$Row['Device_ID'], (string)($Row['User_UUID'] ?? ''), (string)($Row['User_UUID'] ?? ''), (int)($Row['Telegram_ID'] ?? 0) > 0 ? (int)$Row['Telegram_ID'] : null, mb_substr((string)($Row['Device_Name'] ?? ''), 0, 190), mb_substr((string)($Row['Platform'] ?? ''), 0, 190), mb_substr((string)($Row['App_Version'] ?? ''), 0, 40), (string)($Row['Phone'] ?? ''), self::tehranNow()]
);
} catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway] trusted device upsert on issueToken failed: ' . $Error->getMessage());
}

Database::getInstance()->execute(
'INSERT INTO `App_Sessions` (`Token_Hash`, `User_UUID`, `Device_ID`, `Telegram_ID`, `Last_Used_At`)
VALUES (?, ?, ?, ?, ?)',
[hash('sha256', $Token), (string)$Row['User_UUID'], (string)$Row['Device_ID'], (int)$Row['Telegram_ID'], self::tehranNow()]
);

return $Token;
}

private static function deviceMessage(array $Row): string {
$Name = trim((string)($Row['Full_Name'] ?? ''));
$Device = trim((string)($Row['Device_Name'] ?? 'دستگاه ناشناس'));
$Platform = trim((string)($Row['Platform'] ?? ''));
$IP = trim((string)($Row['IP'] ?? ''));
$Version = trim((string)($Row['App_Version'] ?? ''));
$At = \Helper::formatPersianDate(time(), true);
$Telegram_Id = (int)($Row['Telegram_ID'] ?? 0);

return \Helper::frame('کاربر', $Name, 'فیلترشکن آمبرلا', $Telegram_Id > 0 ? $Telegram_Id : null)
. " درخواست ورود به فیلترشکن آمبرلا\n"
. " نام: " . ($Name !== '' ? $Name : '—') . "\n"
. " دستگاه: {$Device}\n"
. ($Platform !== '' ? " سیستم عامل: " . (method_exists('Helper', 'formatPlatform') ? \Helper::formatPlatform($Platform) : $Platform) . "\n" : '')
. ($Version !== '' ? " نسخه برنامه: " . \Helper::toPersian($Version) . "\n" : '')
. ($IP !== '' ? " آی پی: " . \Helper::toPersian($IP) . "\n" : '')
. " زمان: {$At}\n"
. "\n"
. "اگر این درخواست از طرف خودتان است «خودم بودم» را بزنید؛ در غیر این صورت «نبودم» را بزنید تا ورود مسدود شود."
. \Helper::userFooter();
}

private static function signedInMessage(array $Row): string {
$Name = trim((string)($Row['Full_Name'] ?? ''));
$Device = trim((string)($Row['Device_Name'] ?? ''));
$Platform = trim((string)($Row['Platform'] ?? ''));
$IP = trim((string)($Row['IP'] ?? ''));
$Version = trim((string)($Row['App_Version'] ?? ''));
$Telegram_Id = (int)($Row['Telegram_ID'] ?? 0);

return \Helper::frame('کاربر', $Name, 'فیلترشکن آمبرلا', $Telegram_Id > 0 ? $Telegram_Id : null)
. " ورود به فیلترشکن آمبرلا انجام شد\n"
. " نام: " . ($Name !== '' ? $Name : '—') . "\n"
. " دستگاه: " . ($Device !== '' ? $Device : 'دستگاه ناشناس') . "\n"
. ($Platform !== '' ? " سیستم عامل: " . (method_exists('Helper', 'formatPlatform') ? \Helper::formatPlatform($Platform) : $Platform) . "\n" : '')
. ($Version !== '' ? " نسخه برنامه: " . \Helper::toPersian($Version) . "\n" : '')
. ($IP !== '' ? " آی پی: " . \Helper::toPersian($IP) . "\n" : '')
. " زمان: " . \Helper::formatPersianDate(time(), true) . "\n"
. "\n"
. "تأیید دومرحله ای خاموش است، بنابراین دستگاه بدون پرسش تأیید شد. اگر این ورود از طرف شما نبود، همین حالا از «دستگاه من» در منوی خدمات ربات آن دستگاه را حذف کنید و تأیید دومرحله ای را روشن کنید."
. \Helper::userFooter();
}

private static function notifyFailedLogin(string $Phone, string $Reason, array $Source = [], int $Telegram_Id = 0): void {
try {
if ($Telegram_Id <= 0) {
$Telegram_Id = (int)(Repository::findUserByPhone($Phone)['Telegram_ID'] ?? 0);
}

if ($Telegram_Id <= 0) {
return;
}

if (!Repository::claimDailyNotice('app_failed_login', $Telegram_Id)) {
return;
}

$Labels = [
'code_invalid' => 'کد تأیید اشتباه',
'too_many_attempts' => 'تلاش بیش از حد با کد تأیید',
'device_limit' => 'محدودیت تعداد دستگاه',
'expired' => 'پایان زمان تأیید',
];
$Device = trim((string)($Source['Device_Name'] ?? $Source['device_name'] ?? ''));
$Platform = trim((string)($Source['Platform'] ?? $Source['platform'] ?? ''));
$Version = trim((string)($Source['App_Version'] ?? $Source['app_version'] ?? ''));
$Name = trim((string)($Source['Full_Name'] ?? ''));
$IP = trim((string)($Source['IP'] ?? ''));

if ($IP === '') {
$IP = self::clientIp();
}

TelegramClient::sendSystemMessage(
$Telegram_Id,
\Helper::frame('کاربر', $Name, 'فیلترشکن آمبرلا', $Telegram_Id)
. " ورود ناموفق به فیلترشکن آمبرلا\n"
. " دستگاه: " . ($Device !== '' ? $Device : 'دستگاه ناشناس') . "\n"
. ($Platform !== '' ? " سیستم عامل: " . (method_exists('Helper', 'formatPlatform') ? \Helper::formatPlatform($Platform) : $Platform) . "\n" : '')
. ($Version !== '' ? " نسخه برنامه: " . \Helper::toPersian($Version) . "\n" : '')
. " آی پی: " . \Helper::toPersian($IP) . "\n"
. " زمان: " . \Helper::formatPersianDate(time(), true) . "\n"
. " دلیل: " . ($Labels[$Reason] ?? $Reason) . "\n"
. "\n"
. "**اگر این تلاش از طرف شما نبود، کد تأیید را برای کسی نفرستید و از «دستگاه من» در منوی خدمات ربات، دستگاه های ناشناس را حذف کنید.**"
. \Helper::userFooter(),
TelegramClient::inlineKeyboard([[
['text' => ' دستگاه من', 'callback_data' => 'app_devices'],
]])
);
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Gateway] failed-login notice failed: ' . $Error->getMessage());
}
}

private static function trackDevice(string $Device_Id, array $Body, string $Phone, string $Full_Name = ''): void {
$CleanName = self::isMeaningfulName($Full_Name) ? mb_substr(trim($Full_Name), 0, 190) : '';
Database::getInstance()->execute(
'INSERT INTO `App_Devices`
(`Device_ID`, `Device_Name`, `Full_Name`, `Platform`, `App_Version`, `Phone`, `Last_Seen_At`, `Last_IP`)
VALUES (?, ?, NULLIF(?, \'\'), ?, ?, ?, ?, ?)
ON DUPLICATE KEY UPDATE
`Device_Name` = VALUES(`Device_Name`),
`Full_Name` = COALESCE(NULLIF(`Full_Name`, \'\'), VALUES(`Full_Name`)),
`Platform` = VALUES(`Platform`),
`App_Version` = VALUES(`App_Version`), `Phone` = VALUES(`Phone`),
`Last_Seen_At` = VALUES(`Last_Seen_At`), `Last_IP` = VALUES(`Last_IP`)',
[
$Device_Id,
mb_substr((string)($Body['device_name'] ?? ''), 0, 190),
$CleanName,
mb_substr((string)($Body['platform'] ?? ''), 0, 190),
mb_substr((string)($Body['app_version'] ?? ''), 0, 40),
$Phone,
self::tehranNow(),
self::clientIp(),
]
);
}

private static function tehranNow(): string {
try {
return (new DateTimeImmutable('now', new DateTimeZone('Asia/Tehran')))->format('Y-m-d H:i:s');
} catch (Throwable) {
return gmdate('Y-m-d H:i:s');
}
}

private static function isMeaningfulName(string $Name): bool {
$Stripped = method_exists('Helper', 'stripZwnj') ? \Helper::stripZwnj($Name) : str_replace("\u{200C}", '', $Name);
$Clean = trim(preg_replace('/\s+/u', ' ', $Stripped) ?? $Name);
if ($Clean === '' || $Clean === '_' || $Clean === 'کاربر' || $Clean === 'کاربر آمبرلا') {
return false;
}
return preg_match('/^user-[0-9]+$/i', $Clean) !== 1;
}

private static function resolveBestUserName(string $Candidate = '', string $Phone = '', string $UUID = '', string $DeviceId = '', int $TelegramId = 0): string {
$Stripped = method_exists('Helper', 'stripZwnj') ? \Helper::stripZwnj($Candidate) : str_replace("\u{200C}", '', $Candidate);
$Candidate = trim(preg_replace('/\s+/u', ' ', $Stripped) ?? $Candidate);
if (self::isMeaningfulName($Candidate)) {
return mb_substr($Candidate, 0, 190);
}
try {
$Db = Database::getInstance();
if ($TelegramId > 0) {
$User = Repository::getUser($TelegramId);
$Name = trim((string)($User['Full_Name'] ?? ''));
if (self::isMeaningfulName($Name)) return mb_substr($Name, 0, 190);
}
if ($Phone !== '') {
$User = Repository::findUserByPhone($Phone);
$Name = trim((string)($User['Full_Name'] ?? ''));
if (self::isMeaningfulName($Name)) return mb_substr($Name, 0, 190);
}
if ($UUID !== '' && $UUID !== '_') {
$User = $Db->fetch('SELECT `Full_Name` FROM `Users` WHERE `Client_ID` = ? LIMIT 1', [$UUID]);
$Name = trim((string)($User['Full_Name'] ?? ''));
if (self::isMeaningfulName($Name)) return mb_substr($Name, 0, 190);
}
$DevConds = [];
$DevParams = [];
if ($DeviceId !== '') { $DevConds[] = '`Device_ID` = ?'; $DevParams[] = $DeviceId; }
if ($UUID !== '' && $UUID !== '_') { $DevConds[] = '`User_UUID` = ?'; $DevParams[] = $UUID; }
if ($Phone !== '') { $DevConds[] = '`Phone` = ?'; $DevParams[] = $Phone; }
if ($DevConds !== []) {
$Dev = $Db->fetch(
'SELECT `Full_Name` FROM `App_Devices` WHERE (' . implode(' OR ', $DevConds) . ') AND `Full_Name` IS NOT NULL AND LENGTH(TRIM(`Full_Name`)) > 0 ORDER BY `ID` DESC LIMIT 1',
$DevParams
);
$Name = trim((string)($Dev['Full_Name'] ?? ''));
if (self::isMeaningfulName($Name)) return mb_substr($Name, 0, 190);

$Req = $Db->fetch(
'SELECT `Full_Name` FROM `App_SignIn_Requests` WHERE (' . implode(' OR ', $DevConds) . ') AND `Full_Name` IS NOT NULL AND LENGTH(TRIM(`Full_Name`)) > 0 ORDER BY `ID` DESC LIMIT 1',
$DevParams
);
$Name = trim((string)($Req['Full_Name'] ?? ''));
if (self::isMeaningfulName($Name)) return mb_substr($Name, 0, 190);
}
} catch (Throwable) {}
return '';
}

private static function touchDeviceSeen(string $DeviceId, string $UUID = '', int $TelegramId = 0, string $FullName = '', string $TokenHash = ''): void {
$DeviceId = trim($DeviceId);
if ($DeviceId === '') return;
$NowStr = self::tehranNow();
$CleanName = self::isMeaningfulName($FullName) ? mb_substr(trim($FullName), 0, 190) : '';
$ClientIp = self::clientIp();
try {
Database::getInstance()->execute(
'UPDATE `App_Devices` SET `Last_Seen_At` = ?, '
. '`Last_IP` = COALESCE(NULLIF(?, \'\'), `Last_IP`), '
. '`User_UUID` = CASE WHEN (`User_UUID` IS NULL OR LENGTH(TRIM(`User_UUID`)) = 0) AND ? <> \'\' THEN ? ELSE `User_UUID` END, '
. '`Telegram_ID` = CASE WHEN COALESCE(`Telegram_ID`, 0) <= 0 AND ? > 0 THEN ? ELSE `Telegram_ID` END, '
. '`Full_Name` = CASE WHEN (`Full_Name` IS NULL OR LENGTH(TRIM(`Full_Name`)) = 0) AND ? <> \'\' THEN ? ELSE `Full_Name` END '
. 'WHERE `Device_ID` = ?',
[$NowStr, substr($ClientIp, 0, 45), $UUID, $UUID, $TelegramId, $TelegramId, $CleanName, $CleanName, $DeviceId]
);
} catch (Throwable) {}
if ($TokenHash !== '') {
try {
Database::getInstance()->execute('UPDATE `App_Sessions` SET `Last_Used_At` = ? WHERE `Token_Hash` = ?', [$NowStr, $TokenHash]);
} catch (Throwable) {}
}
}

private static function safeDeviceId(string $Raw): string {
return substr(preg_replace('/[^A-Za-z0-9_-]/', '', $Raw) ?? '', 0, 64);
}

private static function secret(): string {
return AppSecret::get();
}

private static function clientIp(): string {
$Keys = ['REMOTE_ADDR'];
$Trust_Proxy = filter_var((string)(getenv('TRUST_PROXY_HEADERS') ?: ''), FILTER_VALIDATE_BOOLEAN);

if ($Trust_Proxy) {
$Keys = ['HTTP_CF_CONNECTING_IP', 'HTTP_X_FORWARDED_FOR', 'REMOTE_ADDR'];
}

foreach ($Keys as $Key) {
$Value = trim((string)($_SERVER[$Key] ?? ''));
$Candidate = trim(explode(',', $Value)[0]);

if ($Candidate !== '' && filter_var($Candidate, FILTER_VALIDATE_IP) !== false) {
return mb_substr($Candidate, 0, 45);
}
}

return '';
}

private static function forceUpdatePayload(): array {
return [
'enabled' => BotConfig::forceUpdateEnabled(),
'min_version' => BotConfig::forceUpdateVersion(),
];
}

private static function occasionControlPayload(): array {
$Enabled = BotConfig::occasionEnabled();
$Key = BotConfig::occasionKey();
if (BotConfig::occasionTest() && $Key !== 'auto') {
$Token = self::bearer();
if ($Token === '') $Token = trim((string)(self::body()['token'] ?? ''));
$Session = self::sessionRow($Token, true);
if ($Session !== null && self::isAdministratorSession($Session)) {
return ['enabled' => true, 'key' => $Key, 'test' => true];
}
}
if (BotConfig::occasionTest() && $Key !== 'auto') {
return ['enabled' => $Enabled, 'key' => 'auto', 'test' => false];
}
return ['enabled' => $Enabled, 'key' => $Key, 'test' => false];
}

private static function bearer(): string {
$Candidates = [
(string)($_SERVER['HTTP_AUTHORIZATION'] ?? ''),
(string)($_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? ''),
];
if (function_exists('apache_request_headers')) {
foreach ((array)apache_request_headers() as $Name => $Value) {
if (strcasecmp((string)$Name, 'Authorization') === 0) $Candidates[] = (string)$Value;
if (strcasecmp((string)$Name, 'X-Umbrella-Token') === 0) $Candidates[] = 'Bearer ' . trim((string)$Value);
}
}
if (function_exists('getallheaders')) {
foreach ((array)getallheaders() as $Name => $Value) {
if (strcasecmp((string)$Name, 'Authorization') === 0) $Candidates[] = (string)$Value;
if (strcasecmp((string)$Name, 'X-Umbrella-Token') === 0) $Candidates[] = 'Bearer ' . trim((string)$Value);
}
}
$Custom = trim((string)($_SERVER['HTTP_X_UMBRELLA_TOKEN'] ?? ''));
if ($Custom !== '') $Candidates[] = 'Bearer ' . $Custom;
foreach ($Candidates as $Header) {
if (preg_match('/^Bearer\s+(\S+)$/iD', trim($Header), $Match) === 1) {
return trim($Match[1]);
}
}
return '';
}

private static function subscriptionUrl(array $Account, string $Base, string $UUID): string {
$UUID = trim($UUID);
$Direct = trim((string)($Account['subscription_url'] ?? ($Account['sub_link'] ?? '')));

if ($Direct !== '' && str_starts_with($Direct, 'http')) {
if (preg_match('#^(https?://[^/]+)(/.*?)?/([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})(?:/.*)?$#', $Direct, $Match) === 1) {
$Prefix = trim((string)($Match[2] ?? ''), '/');
$Target_Uuid = $UUID !== '' ? $UUID : $Match[3];
if ($Prefix !== '' && strtolower($Prefix) !== strtolower($Target_Uuid)) {
return $Match[1] . '/' . $Prefix . '/' . $Target_Uuid . '/auto/';
}
$Base_Path = $Base !== '' ? trim((string)(parse_url($Base, PHP_URL_PATH) ?? ''), '/') : '';
if ($Base_Path !== '' && strtolower($Base_Path) !== strtolower($Target_Uuid)) {
return rtrim($Base, '/') . '/' . $Target_Uuid . '/auto/';
}
return $Match[1] . '/' . $Target_Uuid . '/auto/';
}
return $Direct;
}

if ($Base === '' || $UUID === '') return '';

$Clean_Base = rtrim($Base, '/');
if (str_ends_with(strtolower($Clean_Base), '/' . strtolower($UUID))) {
return $Clean_Base . '/auto/';
}

return $Clean_Base . '/' . $UUID . '/auto/';
}

private static function subscriptionUrls(array $Account, string $Base, string $UUID): array {
$Auto = self::subscriptionUrl($Account, $Base, $UUID);
if ($Auto === '') return [];
$Urls = ['auto' => $Auto];
if (str_ends_with($Auto, '/auto/')) {
$Root = substr($Auto, 0, -strlen('auto/'));
foreach (['sub', 'sub64', 'xray', 'singbox', 'clashmeta'] as $Format) {
$Urls[$Format] = $Root . $Format . '/';
}
}
return $Urls;
}

private static function body(): array {
$Raw = file_get_contents('php://input') ?: '';
if (strlen($Raw) > 1048576) {
self::fail(413, 'payload_too_large', 'حجم درخواست بیش از حد مجاز است.');
}
if (str_starts_with($Raw, "\xEF\xBB\xBF")) {
$Raw = substr($Raw, 3);
}
$Json = json_decode($Raw, true);

if (is_array($Json)) return $Json;

$Wrapped = $_POST['_json'] ?? ($_GET['_json'] ?? null);
if (is_string($Wrapped) && $Wrapped !== '') {
$Decoded = json_decode($Wrapped, true);
if (is_array($Decoded)) return $Decoded;
}

return array_merge($_GET, $_POST);
}

private static function ok(array $Payload): void {
http_response_code(200);
echo json_encode(self::sanitizePayload($Payload) + ['ok' => true], self::JSON_FLAGS);
exit;
}

private static function fail(int $Status, string $Code, string $Message, array $Extra = []): void {
http_response_code($Status);
$Clean_Message = method_exists('Helper', 'repairMojibake') ? Helper::repairMojibake($Message) : $Message;
if (method_exists('Helper', 'stripZwnj')) $Clean_Message = Helper::stripZwnj($Clean_Message);
if (method_exists('Helper', 'digitsToPersian')) $Clean_Message = Helper::digitsToPersian($Clean_Message);
echo json_encode(
array_merge(['ok' => false, 'error' => $Code, 'message' => $Clean_Message], self::sanitizePayload($Extra)),
self::JSON_FLAGS
);
exit;
}

private static function sanitizePayload(array $Data): array {
if (!method_exists('Helper', 'repairMojibake')) {
return $Data;
}

$Opaque_Keys = [
'token' => true, 'secret' => true, 'challenge' => true, 'device_id' => true,
'uuid' => true, 'sub_url' => true, 'subscription_url' => true, 'account_base' => true,
'content' => true, 'url' => true, 'button_url' => true,
'emergency_url' => true, 'channel_url' => true, 'support_url' => true,
];
$Persian_Prose_Keys = [
'message' => true, 'title' => true, 'body' => true, 'label' => true,
];

foreach ($Data as $Key => $Value) {
if (is_string($Key) && isset($Opaque_Keys[$Key])) continue;

if (is_string($Value)) {
$Clean = Helper::repairMojibake($Value);
if (method_exists('Helper', 'stripZwnj')) $Clean = Helper::stripZwnj($Clean);
if (is_string($Key) && isset($Persian_Prose_Keys[$Key]) && method_exists('Helper', 'digitsToPersian')) {
$Clean = Helper::digitsToPersian($Clean);
}
$Data[$Key] = $Clean;
}

elseif (is_array($Value)) {
$Data[$Key] = self::sanitizePayload($Value);
}
}

return $Data;
}
}
?>
