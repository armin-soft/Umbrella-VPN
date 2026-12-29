<?php
declare(strict_types=1);

require_once __DIR__ . '/../Database/Database.php';
require_once __DIR__ . '/../Storage/Repository.php';
require_once dirname(__DIR__, 2) . '/Config/Environment.php';

final class AppSecret {
private const ENV_KEY = 'APP_GATEWAY_SECRET';
private const SETTING_KEY = 'App_Gateway_Secret';
private static ?string $Cached = null;

private function __construct() {
}

public static function get(): string {
if (self::$Cached !== null) {
return self::$Cached;
}

$From_Env = Environment::get(self::ENV_KEY);

if ($From_Env !== '') {
return self::$Cached = $From_Env;
}

try {
$Stored = self::stored();

if ($Stored !== '') {
return self::$Cached = $Stored;
}

Database::getInstance()->execute(
'INSERT IGNORE INTO `Settings` (`Key`, `Value`) VALUES (?, ?)',
[self::SETTING_KEY, bin2hex(random_bytes(32))]
);
$Stored = self::stored();

if ($Stored !== '') {
return self::$Cached = $Stored;
}
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][App-Secret] falling back to a derived key: ' . $Error->getMessage());
}

return self::$Cached = self::derived();
}

private static function derived(): string {
$Token = Environment::getBotToken();
if (strlen($Token) < 20) {
throw new RuntimeException('APP_GATEWAY_SECRET is not configured and no stored secret is available');
}
return hash('sha256', 'umbrella-app-gateway|' . $Token . '|' . Environment::getDatabaseName());
}

public static function fromEnvironment(): bool {
return Environment::get(self::ENV_KEY) !== '';
}

public static function stored(): string {
try {
$Value = Repository::getSetting(self::SETTING_KEY, '');
}

catch (Throwable) {
return '';
}

return is_string($Value) ? trim($Value) : '';
}
}
?>
