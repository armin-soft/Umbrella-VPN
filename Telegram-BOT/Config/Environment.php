<?php
declare(strict_types=1);

final class Environment {
private static bool $Loaded = false;

public static function get(string $Key, string $Default = ''): string {
self::loadDotEnv();

$Value = $_SERVER[$Key] ?? getenv($Key);
return is_string($Value) && $Value !== '' ? trim($Value) : $Default;
}

private static function loadDotEnv(): void {
if (self::$Loaded) return;
self::$Loaded = true;
$Override = getenv('UMBRELLA_ENV_FILE');
$Candidates = is_string($Override) && $Override !== '' ? [$Override] : [dirname(__DIR__, 2) . '/.env', dirname(__DIR__, 1) . '/.env'];
$File = '';
foreach ($Candidates as $Candidate) {
if (is_file($Candidate)) { $File = $Candidate; break; }
}

if ($File === '' || !is_file($File)) return;
foreach (file($File, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) ?: [] as $Line) {
if (str_starts_with($Line, "\xEF\xBB\xBF")) {
$Line = substr($Line, 3);
}

$Line = trim($Line);

if ($Line === '' || str_starts_with($Line, '#') || !str_contains($Line, '=')) continue;
[$Name, $Value] = explode('=', $Line, 2);
$Name = trim($Name);
$Value = trim($Value);

if ($Value !== '' && str_starts_with($Value, "\xEF\xBB\xBF")) {
$Value = trim(substr($Value, 3));
}
if (strlen($Value) >= 2 && (($Value[0] === '"' && $Value[-1] === '"') || ($Value[0] === "'" && $Value[-1] === "'"))) {
$Value = substr($Value, 1, -1);
}

if (preg_match('/^[A-Za-z_][A-Za-z0-9_]*$/D', $Name) === 1 && !array_key_exists($Name, $_SERVER)) {
$_SERVER[$Name] = $Value;
}
}
}

public static function getInt(string $Key, int $Default = 0): int {
return (int)(self::get($Key, (string)$Default) ?: $Default);
}

public static function getDatabaseHost(): string {
return self::get('DB_HOST', self::get('MYSQL_HOST'));
}

public static function getDatabasePort(): int {
$Port = self::getInt('DB_PORT', 3306);
return $Port >= 1 && $Port <= 65535 ? $Port : 3306;
}

public static function getDatabaseName(): string {
return self::get('DB_NAME', self::get('MYSQL_DATABASE'));
}

public static function getDatabaseUser(): string {
return self::get('DB_USER', self::get('MYSQL_USER'));
}

public static function getDatabasePassword(): string {
return self::get('DB_PASSWORD', self::get('MYSQL_PASSWORD', ''));
}

public static function getOtpPatternCode(): string {
return self::get('IPPANEL_OTP_PATTERN');
}

public static function getAppGatewaySecret(): string {
return self::get('APP_GATEWAY_SECRET');
}

public static function getAppOtpMaxHourly(): int {
return max(0, self::getInt('APP_OTP_MAX_HOURLY', 500));
}

public static function getSignInTtl(): int {
return max(60, min(3600, self::getInt('APP_SIGNIN_TTL', 300)));
}

public static function getOtpCooldown(): int {
return max(30, min(3600, self::getInt('APP_OTP_COOLDOWN', 120)));
}

public static function getBotToken(): string {
return self::get('BOT_TOKEN');
}

public static function getBotUsername(): string {
$Username = self::get('BOT_USERNAME');
return ltrim($Username, '@');
}

public static function getAdminUserId(): int {
return (int)self::get('ADMIN_USER_ID');
}

public static function getChannelUrl(): string {
$Url = trim(self::get('CHANNEL_URL'));
return $Url !== '' ? $Url : 'https://t.me/UmbrellaVPN_Channel';
}

public static function getChannelGraceSeconds(): int {
return max(60, self::getInt('CHANNEL_GRACE_SECONDS', 300));
}

public static function getSupportUrl(): string {
return self::get('SUPPORT_URL');
}

public static function getUmbrellaBaseUrl(): string {
return self::get('UMBRELLA_BASE_URL');
}

public static function getUmbrellaApiKey(): string {
return self::get('UMBRELLA_API_KEY');
}

public static function getSmsUrl(): string {
return self::get('IPPANEL_API_BASE_URL', self::get('SMS_URL', 'https://edge.ippanel.com/v1/api/send'));
}

public static function getSmsApiKey(): string {
return self::get('IPPANEL_API_KEY', self::get('SMS_API_KEY'));
}

public static function getSmsSender(): string {
return self::get('IPPANEL_SENDER', self::get('SMS_SENDER'));
}

public static function getOtpSender(): string {
return self::get('IPPANEL_OTP_SENDER', self::getSmsSender());
}

public static function getTelegramChannelId(): string {
return self::get('TELEGRAM_CHANNEL_ID');
}

public static function getZarinpalMerchantId(): string {
return self::get('ZARINPAL_MERCHANT_ID');
}

public static function getZarinpalMode(): string {
$Mode = strtolower(trim(self::get('ZARINPAL_MODE', 'production')));
return in_array($Mode, ['sandbox', 'test', 'sandbox.zarinpal.com'], true) ? 'sandbox' : 'production';
}

public static function isZarinpalSandbox(): bool {
return self::getZarinpalMode() === 'sandbox';
}

public static function getPaymentCallbackUrl(): string {
return rtrim(self::get('PAYMENT_CALLBACK_URL'), '?&');
}

public static function getPlanPrice(int|string $Months): float {
return max(0.0, (float)self::get('PLAN_PRICE_' . $Months));
}

public static function clampCustomMinDays(int $Value): int {
return max(1, min(3650, $Value));
}

public static function clampCustomMaxDays(int $Value, int $MinDays): int {
return max(self::clampCustomMinDays($MinDays), min(3650, $Value));
}

public static function clampCustomMinGB(float $Value): float {
return max(0.1, min(100000.0, $Value));
}

public static function clampCustomMaxGB(float $Value, float $MinGB): float {
return max(self::clampCustomMinGB($MinGB), min(100000.0, $Value));
}

public static function getMinimumPaymentAmount(): float {
return 20000.0;
}

public static function getCustomDayRate(): float {
$Month_Price = self::getPlanPrice(1);
return $Month_Price > 0 ? $Month_Price / 30.0 : 13333.0;
}

public static function getCustomMinDays(): int {
return self::clampCustomMinDays(self::getInt('CUSTOM_MIN_DAYS', 1));
}

public static function getCustomMaxDays(): int {
return self::clampCustomMaxDays(self::getInt('CUSTOM_MAX_DAYS', 365), self::getCustomMinDays());
}

public static function getCustomMinGB(): float {
return self::clampCustomMinGB((float)self::get('CUSTOM_MIN_GB', '1'));
}

public static function getCustomMaxGB(): float {
return self::clampCustomMaxGB((float)self::get('CUSTOM_MAX_GB', '1000'), self::getCustomMinGB());
}

public static function getAdminFullName(): string {
return self::get('ADMIN_FULL_NAME');
}

public static function getRobotVersion(): string {
return self::get('ROBOT_VERSION');
}

public static function getSubscriptionLinkBase(): string {
return self::get('SUBSCRIPTION_LINK_BASE');
}

public static function getDateTimeApiUrl(): string {
return self::get('DATE_TIME_API_URL', 'https://api.armin-soft.ir/Date-Time/');
}

public static function getDateTimeApiLicense(): string {
return self::get('DATE_TIME_API_LICENSE');
}

public static function showEmergencyConfig(): bool {
$Val = strtolower(self::get('SHOW_EMERGENCY_CONFIG', 'false'));
return $Val === 'true' || $Val === '1';
}

}
?>