<?php
declare(strict_types=1);

require_once __DIR__ . '/../../Config/Environment.php';
require_once __DIR__ . '/Telegram.php';
require_once __DIR__ . '/../Storage/Repository.php';

final class Webhook {
private const SECRET_KEY = 'Webhook_Secret';
private const STATE_KEY = 'Webhook_Registration';
private const REFRESH_SECONDS = 3600;
private const DEFAULT_WEBHOOK_URL = 'https://armin-soft.ir/Tools/Telegram-BOT/Umbrella-VPN/index.php';

private static string $Secret = '';
private static bool $Loaded = false;

private function __construct() {
}

public static function secret(): string {
if (self::$Loaded) {
return self::$Secret;
}
self::$Loaded = true;
$From_Env = trim(Environment::get('WEBHOOK_SECRET'));
if (self::isValidSecret($From_Env)) {
return self::$Secret = $From_Env;
}
if ($From_Env !== '') {
error_log('[Umbrella-Bot][Webhook] WEBHOOK_SECRET is invalid (32-256 chars, A-Z a-z 0-9 _ - only); ignoring it');
}

try {
$Stored = trim((string)Repository::getSetting(self::SECRET_KEY, ''));
}
catch (Throwable $Error) {
$Stored = '';
error_log('[Umbrella-Bot][Webhook] cannot read the stored secret: ' . $Error->getMessage());
}

if (!self::isValidSecret($Stored)) {
$Locked = false;
try {
if (method_exists(Repository::class, 'tryCronLock')) {
$Locked = Repository::tryCronLock('webhook_secret_init', 60);
if ($Locked) {
$Stored = trim((string)Repository::getSetting(self::SECRET_KEY, ''));
}
}
if (!self::isValidSecret($Stored)) {
$Stored = bin2hex(random_bytes(32));
Repository::setSetting(self::SECRET_KEY, $Stored);
}
}
catch (Throwable $Error) {
$Stored = '';
error_log('[Umbrella-Bot][Webhook] cannot store the webhook secret: ' . $Error->getMessage());
}
finally {
if ($Locked && method_exists(Repository::class, 'releaseCronLock')) {
Repository::releaseCronLock('webhook_secret_init');
}
}
}

self::$Secret = $Stored;
return self::$Secret;
}

private static function isValidSecret(string $Secret): bool {
return preg_match('/^[A-Za-z0-9_-]{32,256}$/D', $Secret) === 1;
}

public static function verify(string $Provided): bool {
$Secret = self::secret();

return $Secret !== '' && $Provided !== '' && hash_equals($Secret, $Provided);
}

public static function expectedUrl(): string {
$Url = trim(Environment::get('BOT_WEBHOOK_URL', self::DEFAULT_WEBHOOK_URL));
$Parts = parse_url($Url);

if (!is_array($Parts)
|| strtolower((string)($Parts['scheme'] ?? '')) !== 'https'
|| trim((string)($Parts['host'] ?? '')) === ''
|| isset($Parts['user'])
|| isset($Parts['pass'])
|| isset($Parts['query'])
|| isset($Parts['fragment'])) {
return self::DEFAULT_WEBHOOK_URL;
}

return rtrim($Url, '/');
}

public static function ensureRegistered(): void {
self::register(false);
}

public static function syncFromCli(): void {
if (PHP_SAPI !== 'cli') {
return;
}

self::register(true);
}

private static function register(bool $AllowUrlChange): void {
$Url = self::expectedUrl();

if ($Url === '') {
return;
}

$Secret = self::secret();

if ($Secret === '') {
return;
}

$Host = (string)parse_url($Url, PHP_URL_HOST);

if ($Host === '' || (filter_var($Host, FILTER_VALIDATE_IP) && !in_array($Host, ['127.0.0.1', '::1'], true))) {
return;
}

$Fingerprint = hash('sha256', $Url . '|' . $Secret . '|chat-member-v1');
$Now = time();
$State = self::readState();
$Known_Url = (string)($State['url'] ?? '');

if (!$AllowUrlChange && $Known_Url !== '' && $Known_Url !== $Url) {
return;
}

if (is_array($State)
&& (string)($State['fingerprint'] ?? '') === $Fingerprint
&& ($Now - (int)($State['at'] ?? 0)) < self::REFRESH_SECONDS) {
return;
}

$Info = TelegramClient::call('getWebhookInfo');
$Current = is_array($Info['result'] ?? null) ? $Info['result'] : [];
$Current_Url = (string)($Current['url'] ?? '');

if (is_array($State)
&& (string)($State['fingerprint'] ?? '') === $Fingerprint
&& $Current_Url === $Url) {
self::writeState($Fingerprint, $Url);
return;
}

$Result = TelegramClient::call('setWebhook', [
'url' => $Url,
'secret_token' => $Secret,
'max_connections' => 40,
'drop_pending_updates' => false,
'allowed_updates' => ['message', 'edited_message', 'callback_query', 'chat_member'],
]);

if (($Result['ok'] ?? false) === true) {
self::writeState($Fingerprint, $Url);
return;
}

error_log('[Umbrella-Bot][Webhook] setWebhook failed (' . $Url . '): '
. (string)($Result['description'] ?? 'unknown error'));
}

private static function readState(): array {
try {
$Raw = (string)Repository::getSetting(self::STATE_KEY, '');
}
catch (Throwable) {
return [];
}

if ($Raw === '') {
return [];
}

$State = json_decode($Raw, true);

return is_array($State) ? $State : [];
}

private static function writeState(string $Fingerprint, string $Url): void {
try {
Repository::setSetting(self::STATE_KEY, (string)json_encode([
'fingerprint' => $Fingerprint,
'url' => $Url,
'at' => time(),
]));
}
catch (Throwable $Error) {
error_log('[Umbrella-Bot][Webhook] cannot store the registration state: ' . $Error->getMessage());
}
}
}
