<?php
declare(strict_types=1);

require_once __DIR__ . '/../Database/Database.php';
require_once __DIR__ . '/../Storage/Repository.php';
require_once __DIR__ . '/Telegram.php';
require_once dirname(__DIR__, 2) . '/Config/Environment.php';

final class BotIdentity {
private const KEY_USERNAME = 'Bot_Username';
private const KEY_AT = 'Bot_Username_At';
private const KEY_FAILED_AT = 'Bot_Username_Fail_At';

private const MAX_AGE = 604800;
private const RETRY_AFTER_FAILURE = 600;

private static ?string $Cached = null;

private function __construct() {
}

public static function username(): string {
if (self::$Cached !== null) {
return self::$Cached;
}

try {
$Stored = self::stored();

if ($Stored !== '') {
$At = (int)Repository::getSetting(self::KEY_AT, 0);

if (time() - $At > self::MAX_AGE) {
$Fresh = self::fetch();

if ($Fresh !== '') {
$Stored = $Fresh;
}
}

return self::$Cached = $Stored;
}

if (self::mayRetry()) {
$Fresh = self::fetch();

if ($Fresh !== '') {
return self::$Cached = $Fresh;
}
}
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Bot-Identity] lookup failed: ' . $Error->getMessage());
}

$Env_Username = ltrim(trim(Environment::getBotUsername()), '@');
return self::$Cached = preg_match('/^[A-Za-z0-9_]{5,32}$/D', $Env_Username) === 1 ? $Env_Username : '';
}

public static function link(): string {
$Username = self::username();

return $Username !== '' ? 'https://t.me/' . $Username : 'https://t.me/';
}

public static function stored(): string {
try {
$Value = Repository::getSetting(self::KEY_USERNAME, '');
}

catch (Throwable) {
return '';
}

$Clean = is_string($Value) ? ltrim(trim($Value), '@') : '';
return preg_match('/^[A-Za-z0-9_]{5,32}$/D', $Clean) === 1 ? $Clean : '';
}

private static function fetch(): string {
try {
$Response = TelegramClient::call('getMe');
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Bot-Identity] getMe threw: ' . $Error->getMessage());
self::markFailed();

return '';
}

$Username = '';

if (($Response['ok'] ?? false) === true) {
$Username = ltrim(trim((string)($Response['result']['username'] ?? '')), '@');
if (preg_match('/^[A-Za-z0-9_]{5,32}$/D', $Username) !== 1) $Username = '';
}

if ($Username === '') {
error_log('[Umbrella-Bot][Bot-Identity] getMe returned no username');
self::markFailed();

return '';
}

try {
Repository::setSetting(self::KEY_USERNAME, $Username);
Repository::setSetting(self::KEY_AT, time());
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Bot-Identity] storing the username failed: ' . $Error->getMessage());
}

return $Username;
}

private static function markFailed(): void {
try {
Repository::setSetting(self::KEY_FAILED_AT, time());
}

catch (Throwable) {
}
}

private static function mayRetry(): bool {
try {
$Failed_At = (int)Repository::getSetting(self::KEY_FAILED_AT, 0);
}

catch (Throwable) {
return false;
}

return $Failed_At <= 0 || (time() - $Failed_At) > self::RETRY_AFTER_FAILURE;
}
}
?>
