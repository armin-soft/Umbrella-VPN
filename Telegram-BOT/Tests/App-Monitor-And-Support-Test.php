<?php
declare(strict_types=1);

require_once dirname(__DIR__) . '/Bot/Menu.php';
if (!function_exists('mb_strlen')) {
function mb_strlen(string $S): int { return count(preg_split('//u', $S, -1, PREG_SPLIT_NO_EMPTY) ?: []); }
}
if (!function_exists('mb_substr')) {
function mb_substr(string $S, int $Start, ?int $Length = null): string { return implode('', array_slice(preg_split('//u', $S, -1, PREG_SPLIT_NO_EMPTY) ?: [], $Start, $Length)); }
}

final class Context {
public int $UserId = 99;
public int $ChatId = 99;
public ?int $MessageId = 55;
public ?string $CallbackId = 'cb';
public bool $IsCallback = true;
public ?string $CallbackData = '';
public function __construct(private bool $Admin = true) {}
public function isAdmin(): bool { return $this->Admin; }
}

final class Helper {
public static function repairMojibake(string $T): string { return $T; }
public static function stripZwnj(string $T): string { return str_replace("\u{200C}", '', $T); }
public static function digitsToPersian(string $T): string { return $T; }
public static function toPersian(string $T): string { return $T; }
public static function toEnglish(string $T): string { return $T; }
public static function normalizePhone(string $P): string { return trim($P); }
public static function validatePhone(string $P): bool { return str_starts_with(trim($P), '09'); }
public static function formatDateTimeText(string $T): string { return '1405-08-29 ' . $T; }
public static function formatPersianDate(int $Ts, bool $WithTime = false): string { return '1405/08/29 12:00'; }
public static function formatBytes(int $B): string { return (string)round($B / 1024, 1) . ' KB'; }
public static function formatPlatform(string $P): string { return $P !== '' ? $P : 'نامشخص'; }
public static function adminGreeting(Context $C, string $Title): string { return "🛡 {$Title}\n"; }
public static function userGreeting(Context $C, string $Title): string { return $Title . "\n"; }
public static function adminFooter(): string { return ''; }
public static function userFooter(): string { return ''; }
public static function frame(string $A, string $B, string $C, int $Id): string { return $C; }
}

final class Repository {
public static array $Settings = [];
public static array $Users = [];
public static array $Session = [];
public static array $Logs = [];
public static function getSetting(string $K, string $Default = ''): string { return (string)(self::$Settings[$K] ?? $Default); }
public static function setSetting(string $K, string $V): void { self::$Settings[$K] = $V; }
public static function getUser(int $Id): array { return self::$Users[$Id] ?? []; }
public static function findUserByIdentifier(string $Id): ?array {
foreach (self::$Users as $U) {
if ((string)($U['Telegram_ID'] ?? '') === $Id || (string)($U['Phone'] ?? '') === $Id) return $U;
}
return null;
}
public static function getUserSession(int $Id): array { return self::$Session; }
public static function updateUserSession(int $Id, array $F): void { self::$Session = array_replace(self::$Session, $F); }
public static function logAdminAction(int $Admin, string $Action, ?int $Target = null, ?string $Meta = null): void {
self::$Logs[] = [$Admin, $Action, $Target, $Meta];
}
}

final class Database {
public static array $Devices = [];
public static array $Activities = [];
public static array $Sessions = [];
public static function getInstance(): self { return new self(); }
private static function matchesActivity(array $Row, array $Params): bool {
foreach ($Params as $Param) {
if ($Param === ($Row['Device_ID'] ?? '') || $Param === (int)($Row['Telegram_ID'] ?? -1) || $Param === ($Row['User_UUID'] ?? '')) {
return true;
}
}
return false;
}
public function scalar(string $Q, array $P = [], mixed $Default = 0): mixed {
if (str_contains($Q, 'COUNT(*)') && str_contains($Q, 'App_User_Activity')) {
$Pool = str_contains($Q, "`Category` IN ('site', 'app', 'software', 'mobile')")
? array_filter(self::$Activities, static fn(array $A): bool => in_array($A['Category'] ?? '', ['site', 'app', 'software', 'mobile'], true))
: (str_contains($Q, "`Category` IN ('site', 'app')")
? array_filter(self::$Activities, static fn(array $A): bool => in_array($A['Category'] ?? '', ['site', 'app'], true))
: self::$Activities);
if (str_contains($Q, '`Device_ID` = ?') && !str_contains($Q, 'WHERE (')) {
return count(array_filter($Pool, static fn(array $A): bool => ($A['Device_ID'] ?? '') === ($P[0] ?? '')));
}
if (str_contains($Q, 'WHERE (')) {
$Matches = array_filter($Pool, static fn(array $A): bool => self::matchesActivity($A, $P));
return count($Matches);
}
if (str_contains($Q, 'AND (')) {
$Matches = array_filter($Pool, static fn(array $A): bool => self::matchesActivity($A, $P));
return count($Matches);
}
return count($Pool);
}
return $Default;
}
public function fetch(string $Q, array $P = []): ?array {
if (str_contains($Q, 'FROM `App_Sessions`')) {
foreach (self::$Sessions as $S) {
if (($S['Token_Hash'] ?? '') === ($P[0] ?? '')) return $S;
}
return null;
}
if (str_contains($Q, 'FROM `App_Devices`')) {
if (str_contains($Q, '`ID` = ?')) {
foreach (self::$Devices as $D) if ((int)($D['ID'] ?? 0) === (int)($P[0] ?? 0)) return $D;
}
if (str_contains($Q, '`Device_ID` = ?')) {
foreach (self::$Devices as $D) if (($D['Device_ID'] ?? '') === ($P[0] ?? '')) return $D;
}
}
return null;
}
public function fetchAll(string $Q, array $P = []): array {
if (str_contains($Q, 'FROM `App_Devices` AS `D`')) {
return array_map(static function (array $D): array {
$Tg = (int)($D['Telegram_ID'] ?? 0);
$U = $Tg > 0 ? (Repository::$Users[$Tg] ?? []) : [];
return $D + [
'Owner_Name' => $U['Full_Name'] ?? null,
'Owner_Phone' => $U['Phone'] ?? null,
'Matched_Tg_ID' => $Tg > 0 ? $Tg : null,
];
}, self::$Devices);
}
if (str_contains($Q, 'GROUP BY `Device_ID`, `Category`')) {
$Buckets = [];
foreach (self::$Activities as $A) {
$Key = $A['Device_ID'] . '|' . $A['Category'];
if (!isset($Buckets[$Key])) {
$Buckets[$Key] = ['Device_ID' => $A['Device_ID'], 'Category' => $A['Category'], 'Cnt' => 0, 'Last_At' => 0];
}
$Buckets[$Key]['Cnt']++;
$Buckets[$Key]['Last_At'] = max($Buckets[$Key]['Last_At'], (int)$A['Last_Seen_At']);
}
return array_values($Buckets);
}
if (str_contains($Q, 'FROM `App_Devices`')) {
return array_values(array_filter(self::$Devices, static function (array $D) use ($P): bool {
foreach ($P as $Param) {
if ($Param === (int)($D['Telegram_ID'] ?? -1) || $Param === ($D['User_UUID'] ?? '') || $Param === ($D['Phone'] ?? '') || $Param === (int)($D['ID'] ?? -1)) return true;
}
return false;
}));
}
if (str_contains($Q, 'FROM `App_User_Activity`')) {
if ($P === []) return self::$Activities;
return array_values(array_filter(self::$Activities, static function (array $A) use ($P): bool {
foreach ($P as $Param) {
if ($Param === ($A['Device_ID'] ?? '') || $Param === (int)($A['Telegram_ID'] ?? -1) || $Param === ($A['User_UUID'] ?? '')) return true;
}
return false;
}));
}
return [];
}
public function execute(string $Q, array $P = []): void {
if (str_contains($Q, 'DELETE FROM `App_User_Activity`')) {
if (str_contains($Q, '`Last_Seen_At` < ?')) {
$Cutoff = (int)($P[0] ?? 0);
$Cat = (string)($P[1] ?? '');
self::$Activities = array_values(array_filter(
self::$Activities,
static fn(array $A): bool => (int)($A['Last_Seen_At'] ?? 0) >= $Cutoff && ($A['Category'] ?? '') !== $Cat
));
} elseif (str_contains($Q, 'ORDER BY `Last_Seen_At` ASC LIMIT')) {
$Limit = (int)substr($Q, strrpos($Q, 'LIMIT') + 5);
$DevRows = array_values(array_filter(self::$Activities, static fn(array $A): bool => ($A['Device_ID'] ?? '') === ($P[0] ?? '')));
usort($DevRows, static fn(array $A, array $B): int => (int)$A['Last_Seen_At'] <=> (int)$B['Last_Seen_At']);
$Drop = array_slice($DevRows, 0, max(0, $Limit));
self::$Activities = array_values(array_filter(self::$Activities, static fn(array $A): bool => !in_array($A, $Drop, true)));
} elseif (str_contains($Q, 'WHERE (')) {
self::$Activities = array_values(array_filter(
self::$Activities,
static fn(array $A): bool => !self::matchesActivity($A, $P)
));
} else {
self::$Activities = [];
}
return;
}
if (str_contains($Q, 'INSERT INTO `App_User_Activity`')) {
[$Dev, $Uuid, $Tg, $Cat, $Target, $Hits, $Down, $Up, $Now] = $P;
foreach (self::$Activities as &$Row) {
if ($Row['Device_ID'] === $Dev && $Row['Category'] === $Cat && $Row['Target'] === $Target) {
$OwnerChanged = ((int)($Row['Telegram_ID'] ?? 0) > 0 && (int)($Tg ?? 0) > 0 && (int)$Row['Telegram_ID'] !== (int)$Tg)
|| (!empty($Row['User_UUID']) && !empty($Uuid) && $Row['User_UUID'] !== $Uuid);
if ($OwnerChanged) {
$Row['Hits'] = $Hits;
$Row['Bytes_Down'] = $Down;
$Row['Bytes_Up'] = $Up;
$Row['User_UUID'] = $Uuid;
$Row['Telegram_ID'] = $Tg;
} else {
$Row['Hits'] += $Hits;
$Row['Bytes_Down'] += $Down;
$Row['Bytes_Up'] += $Up;
if (empty($Row['User_UUID']) && !empty($Uuid)) $Row['User_UUID'] = $Uuid;
if ((int)($Row['Telegram_ID'] ?? 0) <= 0 && (int)($Tg ?? 0) > 0) $Row['Telegram_ID'] = $Tg;
}
$Row['Last_Seen_At'] = $Now;
return;
}
}
self::$Activities[] = [
'Device_ID' => $Dev, 'User_UUID' => $Uuid, 'Telegram_ID' => $Tg,
'Category' => $Cat, 'Target' => $Target, 'Hits' => $Hits,
'Bytes_Down' => $Down, 'Bytes_Up' => $Up, 'Last_Seen_At' => $Now,
];
}
}
}

final class TelegramClient {
public static string $LastText = '';
public static array $LastMarkup = [];
public static string $LastAlert = '';
public static array $ReadableSent = [];
public static array $LastDocument = [];
public static function inlineKeyboard(array $Rows): array { return ['inline_keyboard' => $Rows]; }
public static function sendMessage(int $ChatId, string $Text, array $Markup = []): array { self::$LastText = $Text; self::$LastMarkup = $Markup; return ['ok' => true]; }
public static function editOrSendMessage(int $ChatId, ?int $MessageId, string $Text, array $Markup = []): void { self::$LastText = $Text; self::$LastMarkup = $Markup; }
public static function editMessageText(int $ChatId, int $MessageId, string $Text, array $Markup = []): array { self::$LastText = $Text; self::$LastMarkup = $Markup; return ['ok' => true]; }
public static function answerCallbackQuery(?string $Id, string $Text, bool $Alert = false): void { self::$LastAlert = $Text; }
public static function sendReadableMessage(int $ChatId, ?int $MessageId, string $Text, array $Markup = []): bool {
self::$LastText = $Text;
self::$LastMarkup = $Markup;
self::$ReadableSent[] = [$ChatId, $Text, $Markup];
return true;
}
public static function sendDocument(int $ChatId, string $Path, string $Caption = '', array $Markup = []): array {
self::$LastDocument = [
'chat_id' => $ChatId,
'path' => $Path,
'caption' => $Caption,
'content' => is_file($Path) ? (string)file_get_contents($Path) : '',
];
return ['ok' => true];
}
}

final class Environment {
public static function getAdminUserId(): int { return 99; }
public static function getUmbrellaBaseUrl(): string { return ''; }
}
final class BotConfig {
public static function getChannelUrl(): string { return 'https://t.me/UmbrellaVPN_Channel'; }
public static function showEmergency(): bool { return false; }
}
final class SystemNotifications {
public static function formatForWindowsApp(string $Title, string $Body, string $Level = 'info'): array {
return ['title' => $Title, 'body' => $Body, 'level' => $Level === 'manual' ? 'info' : $Level];
}
}
final class PanelClient {
public static function get(string $Uuid): ?array { return ['uuid' => $Uuid]; }
public static function lastGetStatus(): int { return 200; }
}
final class AppFilter {}
final class AppBypass {}
final class AppSchema { public static function ensureInstalled(): void {} }
final class Common {
public static function greet(Context $C, string $S): string { return $S; }
public static function isRobotOn(): bool { return true; }
}
final class AppAccountRevocation { public static function revoke(string $U): bool { return true; } }
final class AppDeviceLimit {}
final class AppTwoStep {}
final class AppSecret {}
final class AppBotLink {}
final class BotIdentity { public static function link(): string { return 'https://t.me/UmbrellaBot'; } }
final class IppanelClient { public static function send(...$A): bool { return true; } }
final class ServerClient { public static function getUser(string $U): array { return ['StatusCode' => 200, 'Json' => []]; } public static function liveUsers(): array { return []; } public static function listUsers(): array { return ['StatusCode' => 200, 'Json' => []]; } }
final class SubscriptionFlow {}
final class UserFlow {}
final class AppFlow {}
final class Zarinpal {}
final class TicketMedia {}
final class DeviceDeletion {}
final class Scheduler {
public static function purgeUserActivityIfDue(): void {
$Now = time();
$Last = (int)Repository::getSetting('Last_User_Activity_Reset_At', '0');
if ($Last > 0 && ($Now - $Last) < 3600) return;
Database::getInstance()->execute('DELETE FROM `App_User_Activity` WHERE `Last_Seen_At` < ? OR `Category` = ?', [$Now - 86400, 'screen']);
Repository::setSetting('Last_User_Activity_Reset_At', (string)$Now);
}
}

foreach ([
'Core/App/App-Gateway.php' => 'AppGateway',
'Bot/Admin.php' => 'AdminFlow',
'Bot/Dispatcher.php' => 'Dispatcher',
] as $Path => $Class) {
$Src = (string)file_get_contents(dirname(__DIR__) . '/' . $Path);
$Start = strpos($Src, 'final class ' . $Class . ' {');
if ($Start === false) throw new RuntimeException('Cannot locate ' . $Class);
eval(preg_replace('/\?>\s*$/', '', substr($Src, $Start)));
}

$Checks = 0;
function check(bool $Cond, string $Msg): void {
global $Checks;
$Checks++;
if (!$Cond) throw new RuntimeException('FAIL: ' . $Msg);
}

$SchemaApp = (string)file_get_contents(dirname(__DIR__) . '/Core/Database/Schema-App.php');
$SchemaSql = (string)file_get_contents(dirname(__DIR__) . '/Database/Schema.SQL');
check(str_contains($SchemaApp, "'App_User_Activity' =>"), 'Schema-App defines App_User_Activity');
check(str_contains($SchemaSql, 'CREATE TABLE IF NOT EXISTS `App_User_Activity`'), 'Schema.SQL defines App_User_Activity');

$GatewayCode = (string)file_get_contents(dirname(__DIR__) . '/Core/App/App-Gateway.php');
check(str_contains($GatewayCode, "if (\$Route === 'app/activity')"), 'AppGateway exposes app/activity route');
check(str_contains($GatewayCode, "if (\$Route === 'app/support-report')"), 'AppGateway exposes app/support-report route');
check(str_contains($GatewayCode, "\$LevelCondition = \$AdminOnlyManual ? \" AND `Level` = 'manual'\" : '';"), 'Admin sessions only receive manual test pushes while automated notifications stay suppressed');
check(str_contains($GatewayCode, "'activity_monitor'") && str_contains($GatewayCode, "'support_report'"), 'AppGateway ping advertises activity_monitor and support_report');

$Norm = new ReflectionMethod(AppGateway::class, 'normalizeActivityTarget');
check($Norm->invoke(null, 'site', 'https://www.YouTube.com:443/') === 'youtube.com', 'site normalization strips scheme, www, port and lowercases');
check($Norm->invoke(null, 'site', 'https://www.example.com/private/path?token=must-not-be-stored') === 'example.com', 'server stores only the host from a full URL and discards path and query');
check($Norm->invoke(null, 'site', 'localhost') === '' && $Norm->invoke(null, 'site', '127.0.0.1') === '' && $Norm->invoke(null, 'site', '192.168.1.10') === '' && $Norm->invoke(null, 'site', '142.250.185.78') === '' && $Norm->invoke(null, 'site', '2606:4700::1') === '', 'loopback, private and public raw IPs are ignored');
check($Norm->invoke(null, 'app', 'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe') === 'Google Chrome', 'Windows process path resolves exact application name');
check($Norm->invoke(null, 'app', 'com.instagram.android') === 'Instagram', 'Android package name resolves exact app name');
check(AppGateway::isPackageIdentifier('com.example.reader') && AppGateway::isPackageIdentifier('ir.eitaa.messenger:push'), 'package identifiers are detected');
check(!AppGateway::isPackageIdentifier('WhatsApp') && !AppGateway::isPackageIdentifier('Google Chrome') && !AppGateway::isPackageIdentifier('Node.js'), 'human application names are never treated as package identifiers');
check($Norm->invoke(null, 'app', 'in.amazon.mShop.android.shopping') === 'Amazon Mshop' && $Norm->invoke(null, 'app', '/data/app/~~abc123/com.example.reader-XyZ_1234==/base.apk') === 'Example Reader' && $Norm->invoke(null, 'app', 'base.apk') === '', 'unknown Android package IDs and APK process paths become readable labels rather than raw IDs');
check($Norm->invoke(null, 'app', '10284') === '' && $Norm->invoke(null, 'app', 'svchost.exe') === '', 'numeric UIDs and Windows background noise excluded');
check($Norm->invoke(null, 'app', 'sing-box.exe') === '' && $Norm->invoke(null, 'app', 'ir.umbrella.vpn') === '', 'VPN core processes excluded from app monitoring');
check($Norm->invoke(null, 'app', 'msedgewebview2.exe') === '' && $Norm->invoke(null, 'app', 'Microsoft Edge WebView2') === '', 'WebView2 background helper excluded both raw and friendly');
check($Norm->invoke(null, 'app', 'com.google.android.gms') === '' && $Norm->invoke(null, 'app', 'com.qualcomm.qti.telephonyservice') === '' && $Norm->invoke(null, 'app', 'com.miui.daemon') === '', 'Android system and OEM telemetry daemons excluded');
check($Norm->invoke(null, 'app', 'ir.eitaa.messenger:push') === 'ایتا', 'Android process suffix strips cleanly to real app name');
check($Norm->invoke(null, 'site', 'ntp.msn.com') === '' && $Norm->invoke(null, 'site', 'safebrowsing.googleapis.com') === '' && $Norm->invoke(null, 'site', 'api.ipify.org') === '', 'OS telemetry and IP-check background domains excluded');
check($Norm->invoke(null, 'site', 'cdn.yektanet.com') === '' && $Norm->invoke(null, 'site', 'tapsell.ir') === '' && $Norm->invoke(null, 'site', 'doubleclick.net') === '', 'Ad and tracker subresource domains excluded');
check($Norm->invoke(null, 'site', 'm.youtube.com') === 'youtube.com' && $Norm->invoke(null, 'site', 'mail.google.com') === 'mail.google.com', 'Mobile/subdomains normalize to main site while preserving web apps');
check($Norm->invoke(null, 'screen', 'اتصال') === '', 'in-app screens are no longer recorded');

$StoreAct = new ReflectionMethod(AppGateway::class, 'storeActivity');
$Stored = $StoreAct->invoke(null, 'dev-1', 'uuid-1', 101, [
'current_screen' => 'اتصال',
'activity' => [
['category' => 'site', 'target' => 'github.com', 'hits' => 2, 'down' => 2048, 'up' => 512],
['category' => 'app', 'target' => 'C:\\Users\\Ali\\Telegram.exe', 'hits' => 1, 'down' => 1024, 'up' => 256],
['category' => 'app', 'target' => 'sing-box.exe', 'hits' => 5, 'down' => 999, 'up' => 999],
['category' => 'app', 'target' => '10244', 'hits' => 3],
['category' => 'site', 'target' => '142.250.185.78', 'hits' => 4],
['category' => 'site', 'target' => '127.0.0.1', 'hits' => 4],
],
]);
check($Stored === 2 && count(Database::$Activities) === 2, 'storeActivity saves site and exact app names while filtering IPs, UIDs, screens and core noise');

$StoreAct->invoke(null, 'dev-1', 'uuid-1', 101, [
'activity' => [['category' => 'site', 'target' => 'github.com', 'hits' => 3, 'down' => 1024, 'up' => 256]],
]);
check(count(Database::$Activities) === 2 && Database::$Activities[0]['Hits'] === 5 && Database::$Activities[0]['Bytes_Down'] === 3072, 'activity upsert aggregates repeated visits per device');
check($Norm->invoke(null, 'software', 'Telegram') === '' && $Norm->invoke(null, 'mobile', 'Instagram') === '', 'legacy software/mobile categories are rejected at normalization');
$LegacyStored = $StoreAct->invoke(null, 'dev-legacy', 'uuid-legacy', 103, [
'activity' => [
['category' => 'software', 'target' => 'Telegram', 'hits' => 1, 'down' => 100, 'up' => 10],
['category' => 'mobile', 'target' => 'Instagram', 'hits' => 1, 'down' => 100, 'up' => 10],
['category' => 'app', 'target' => 'Telegram', 'hits' => 1, 'down' => 100, 'up' => 10],
],
]);
check($LegacyStored === 1 && count(array_filter(Database::$Activities, static fn(array $A): bool => $A['Device_ID'] === 'dev-legacy' && $A['Category'] === 'app')) === 1, 'storeActivity rejects client-asserted software/mobile and stores only app');
Database::$Activities = array_values(array_filter(Database::$Activities, static fn(array $A): bool => $A['Device_ID'] !== 'dev-legacy'));
$CapStored = $StoreAct->invoke(null, 'dev-cap', 'uuid-cap', 104, [
'activity' => [
['category' => 'site', 'target' => 'huge.example', 'hits' => 999999, 'down' => 999999999999, 'up' => 999999999999],
['category' => 'site', 'target' => 'huge.example', 'hits' => 999999, 'down' => 999999999999, 'up' => 1],
['category' => 'app', 'target' => 'Telegram', 'hits' => 0, 'down' => 2048, 'up' => 0],
['category' => 'app', 'target' => 'WhatsApp', 'hits' => 0, 'down' => 0, 'up' => 0],
],
]);
$CapRows = array_values(array_filter(Database::$Activities, static fn(array $A): bool => $A['Device_ID'] === 'dev-cap'));
check($CapStored === 2 && count($CapRows) === 2, 'duplicate batch items merge and empty items are skipped');
check($CapRows[0]['Hits'] === 10000 && $CapRows[0]['Bytes_Down'] === 26843545600 && $CapRows[0]['Bytes_Up'] === 26843545600, 'hits and bytes are capped per item');
check($CapRows[1]['Hits'] === 0 && $CapRows[1]['Bytes_Down'] === 2048, 'bytes-only delta keeps hits at zero instead of inflating to one');
Database::$Activities = array_values(array_filter(Database::$Activities, static fn(array $A): bool => $A['Device_ID'] !== 'dev-cap'));
$StoreAct->invoke(null, 'dev-owner', 'uuid-a', 201, ['activity' => [['category' => 'site', 'target' => 'owner.example', 'hits' => 5, 'down' => 1000, 'up' => 100]]]);
$StoreAct->invoke(null, 'dev-owner', 'uuid-b', 202, ['activity' => [['category' => 'site', 'target' => 'owner.example', 'hits' => 2, 'down' => 50, 'up' => 5]]]);
$OwnerRow = array_values(array_filter(Database::$Activities, static fn(array $A): bool => $A['Device_ID'] === 'dev-owner'))[0];
check($OwnerRow['Hits'] === 2 && $OwnerRow['Bytes_Down'] === 50 && $OwnerRow['User_UUID'] === 'uuid-b' && $OwnerRow['Telegram_ID'] === 202, 'owner change resets counters instead of reattributing old activity to the new owner');
$StoreAct->invoke(null, 'dev-owner', 'uuid-b', 202, ['activity' => [['category' => 'site', 'target' => 'owner.example', 'hits' => 1, 'down' => 10, 'up' => 1]]]);
$OwnerRow = array_values(array_filter(Database::$Activities, static fn(array $A): bool => $A['Device_ID'] === 'dev-owner'))[0];
check($OwnerRow['Hits'] === 3 && $OwnerRow['Bytes_Down'] === 60, 'same owner keeps aggregating after an owner change');
Database::$Activities = array_values(array_filter(Database::$Activities, static fn(array $A): bool => $A['Device_ID'] !== 'dev-owner'));
$RateResults = [];
for ($I = 1; $I <= 7; $I++) {
$RateResults[] = $StoreAct->invoke(null, 'dev-rate', 'uuid-rate', 105, ['activity' => [['category' => 'site', 'target' => 'rate' . $I . '.example', 'hits' => 1, 'down' => 10, 'up' => 1]]]);
}
check($RateResults === [1, 1, 1, 1, 1, 1, 0], 'per-device activity rate limit drops batches beyond six per minute');
Database::$Activities = array_values(array_filter(Database::$Activities, static fn(array $A): bool => $A['Device_ID'] !== 'dev-rate'));

Repository::$Users[101] = ['Telegram_ID' => 101, 'Full_Name' => 'سارا محمدی', 'Phone' => '09121112233', 'Client_ID' => 'uuid-1', 'Subscription' => 'یک ماهه'];
Database::$Devices = [
['ID' => 7, 'Device_ID' => 'dev-1', 'Device_Name' => 'Laptop <Win>', 'Platform' => 'Windows', 'App_Version' => '1.0.5', 'Phone' => '09121112233', 'Telegram_ID' => 101, 'User_UUID' => 'uuid-1', 'Is_Trusted' => 1, 'Last_Seen_At' => time(), 'Last_IP' => '203.0.113.5'],
['ID' => 8, 'Device_ID' => 'dev-android', 'Device_Name' => 'Galaxy A54', 'Platform' => 'Android', 'App_Version' => '1.0.2', 'Phone' => '09120009988', 'Telegram_ID' => 0, 'User_UUID' => 'uuid-2', 'Is_Trusted' => 1, 'Last_Seen_At' => time() - 60, 'Last_IP' => '198.51.100.8'],
];
Database::$Activities[] = ['Device_ID' => 'dev-android', 'User_UUID' => 'uuid-2', 'Telegram_ID' => 0, 'Category' => 'app', 'Target' => 'Google Chrome', 'Hits' => 4, 'Bytes_Down' => 4096, 'Bytes_Up' => 512, 'Last_Seen_At' => time()];

$ResolveSender = new ReflectionMethod(AppGateway::class, 'resolveSupportSender');
$Resolved = $ResolveSender->invoke(null, '', 'dev-1', '');
check($Resolved['telegram_id'] === 101 && ($Resolved['user']['Full_Name'] ?? '') === 'سارا محمدی', 'support sender resolves user profile from Device_ID when logged out');

$AdminCtx = new Context(true);
AdminFlow::userMonitorList($AdminCtx, 0);
check(str_contains(TelegramClient::$LastText, 'سارا محمدی') && str_contains(TelegramClient::$LastText, 'Galaxy A54'), 'userMonitorList shows both Telegram-linked and app-only users');
check(!str_contains(TelegramClient::$LastText, 'بخش') && str_contains(TelegramClient::$LastText, 'نگهداری چرخشی') && str_contains(TelegramClient::$LastText, '۲۴ ساعت اخیر'), 'userMonitorList omits screen count and documents rolling 24h retention');
check(str_contains(TelegramClient::$LastText, 'سایت |') && str_contains(TelegramClient::$LastText, 'نرم افزار |') && str_contains(TelegramClient::$LastText, 'اپلیکیشن'), 'userMonitorList separates site, desktop software and mobile application counters');
$AllMonitorBtns = array_merge(...(TelegramClient::$LastMarkup['inline_keyboard'] ?? []));
$MonitorCallbacks = array_column($AllMonitorBtns, 'callback_data');
check(in_array('admin_monitor_view:t:101:0:all:0', $MonitorCallbacks, true) && in_array('admin_monitor_view:d:8:0:all:0', $MonitorCallbacks, true), 'user monitor exposes clickable user detail callbacks');
check(in_array('admin_monitor_html:all', $MonitorCallbacks, true), 'userMonitorList exposes HTML export callback');

$Route = new ReflectionMethod(Dispatcher::class, 'routeCallbackInner');
$AdminCtx->CallbackData = 'admin_monitor_view:t:101:0:all:0';
$Route->invoke(null, $AdminCtx);
check(str_contains(TelegramClient::$LastText, 'github.com') && str_contains(TelegramClient::$LastText, 'Telegram') && str_contains(TelegramClient::$LastText, 'اتصال'), 'userMonitorView describes observed network connections and readable software names');
check(str_contains(TelegramClient::$LastText, 'Laptop &lt;Win&gt;'), 'userMonitorView HTML-escapes client device names');

$ViewAllCbs = array_column(array_merge(...(TelegramClient::$LastMarkup['inline_keyboard'] ?? [])), 'callback_data');
check(in_array('admin_monitor_tab:t:101:0:app', $ViewAllCbs, true) && !in_array('admin_monitor_tab:t:101:0:software', $ViewAllCbs, true) && !in_array('admin_monitor_tab:t:101:0:mobile', $ViewAllCbs, true), 'userMonitorView provides one combined app and software tab without the separate mobile tab');
check(in_array('admin_monitor_html:t:101', $ViewAllCbs, true), 'userMonitorView provides per-user HTML export callback');

$AdminCtx->CallbackData = 'admin_monitor_tab:t:101:0:app';
$Route->invoke(null, $AdminCtx);
check(str_contains(TelegramClient::$LastText, 'Telegram') && !str_contains(TelegramClient::$LastText, 'github.com'), 'app and software tab isolates applications from websites');

$AdminCtx->CallbackData = 'admin_monitor_tab:d:8:0:mobile';
$Route->invoke(null, $AdminCtx);
check(str_contains(TelegramClient::$LastText, 'Google Chrome') && !str_contains(TelegramClient::$LastText, 'github.com'), 'legacy mobile tab callback maps to the combined app and software tab');

TelegramClient::$LastDocument = [];
$AdminCtx->CallbackData = 'admin_monitor_html:all';
$Route->invoke(null, $AdminCtx);
check(!empty(TelegramClient::$LastDocument['content']) && str_contains(TelegramClient::$LastDocument['content'], '<!DOCTYPE html>') && str_contains(TelegramClient::$LastDocument['content'], 'دامنه های ثبت شده') && str_contains(TelegramClient::$LastDocument['content'], 'پردازش های کامپیوتر ثبت شده') && str_contains(TelegramClient::$LastDocument['content'], 'پردازش های موبایل ثبت شده'), 'HTML export generates complete separated RTL report and sends document');
check(str_contains(TelegramClient::$LastDocument['content'], 'Laptop &lt;Win&gt;') && !is_file(TelegramClient::$LastDocument['path']), 'HTML export escapes device names and deletes temp file after send');
check(str_contains(TelegramClient::$LastDocument['content'], 'name="viewport"') && str_contains(TelegramClient::$LastDocument['content'], 'monitor-note') && str_contains(TelegramClient::$LastDocument['content'], 'ثبت ترافیک به تنهایی اثبات نمی کند') && str_contains(TelegramClient::$LastDocument['content'], 'scheme، مسیر و query string') && str_contains(TelegramClient::$LastDocument['content'], 'Usage Access') && str_contains(TelegramClient::$LastDocument['content'], '@media(max-width:960px)'), 'HTML report includes mobile layout and states that traffic is not proof of active use and never includes full URLs');

Database::$Devices[1]['Full_Name'] = 'زهرا کریمی';
AdminFlow::userMonitorList($AdminCtx, 0);
check(str_contains(TelegramClient::$LastText, 'زهرا کریمی'), 'userMonitorList displays Full_Name for app-registered user without Telegram');
Database::$Devices[1]['Full_Name'] = '';

$AdminCtx->CallbackData = 'admin_monitor_view:t:101:0:all:0';
$Route->invoke(null, $AdminCtx);

$AdminCtx->CallbackData = 'admin_monitor_view:d:8:0:app:0';
$Route->invoke(null, $AdminCtx);
check(str_contains(TelegramClient::$LastText, 'Google Chrome') && !str_contains(TelegramClient::$LastText, 'github.com'), 'category filter isolates Android apps from sites accurately');
$ViewCallbacks = array_column(array_merge(...(TelegramClient::$LastMarkup['inline_keyboard'] ?? [])), 'callback_data');
check(Menu::problems(TelegramClient::$LastMarkup['inline_keyboard'] ?? []) === [], 'user monitor view has zero duplicate callbacks on page 0');
check(in_array('admin_monitor_tab:d:8:0:all', $ViewCallbacks, true), 'user monitor view uses distinct tab callbacks');
check(in_array('admin_monitor_refresh:d:8:0:app:0', $ViewCallbacks, true), 'user monitor view uses distinct refresh callback');
check(in_array('admin_monitor_clr:d:8:0:app', $ViewCallbacks, true), 'user monitor view exposes clear-user-history button');
check(!in_array('admin_monitor_view:d:8:0:screen:0', $ViewCallbacks, true), 'screen filter button is removed from user monitor view');
check(in_array('admin_monitor_clrall:0', $MonitorCallbacks, true), 'user monitor list exposes clear-all-history button');

$AdminCtx->CallbackData = 'admin_monitor_clr:t:101:0:all';
$Route->invoke(null, $AdminCtx);
$ConfirmUserCallbacks = array_column(array_merge(...(TelegramClient::$LastMarkup['inline_keyboard'] ?? [])), 'callback_data');
check(in_array('admin_monitor_clrok:t:101:0:all', $ConfirmUserCallbacks, true), 'user clear prompt requires confirmation before deleting');
check(count(Database::$Activities) === 3, 'user clear prompt does not delete rows before confirmation');

$GuestCtx = new Context(false);
$GuestCtx->CallbackData = 'admin_monitor_clrok:t:101:0:all';
$Route->invoke(null, $GuestCtx);
$GuestCtx->CallbackData = 'admin_monitor_clrall_ok:0';
$Route->invoke(null, $GuestCtx);
check(count(Database::$Activities) === 3, 'non-admin cannot clear monitoring history');

$AdminCtx->CallbackData = 'admin_monitor_clrok:t:101:0:all';
$Route->invoke(null, $AdminCtx);
check(count(Database::$Activities) === 1 && Database::$Activities[0]['Target'] === 'Google Chrome', 'confirming per-user clear deletes only that user activities');
check(count(Database::$Devices) === 2, 'per-user monitor clear preserves trusted devices');
check(str_contains(TelegramClient::$LastText, 'تاریخچه رصد'), 'per-user monitor clear returns to user view with notice');

$AdminCtx->CallbackData = 'admin_monitor_clrall:0';
$Route->invoke(null, $AdminCtx);
$ConfirmAllCallbacks = array_column(array_merge(...(TelegramClient::$LastMarkup['inline_keyboard'] ?? [])), 'callback_data');
check(in_array('admin_monitor_clrall_ok:0', $ConfirmAllCallbacks, true), 'clear-all prompt requires confirmation');
check(count(Database::$Activities) === 1, 'clear-all prompt does not delete remaining history before confirmation');

$AdminCtx->CallbackData = 'admin_monitor_clrall_ok:0';
$Route->invoke(null, $AdminCtx);
check(Database::$Activities === [] && count(Database::$Devices) === 2, 'confirming clear-all empties App_User_Activity while keeping App_Devices intact');
check(str_contains(TelegramClient::$LastText, 'کل تاریخچه رصد کاربران'), 'clear-all returns to userMonitorList with confirmation notice');

TelegramClient::$LastAlert = '';
$AdminCtx->CallbackData = 'admin_monitor_clrall:0';
$Route->invoke(null, $AdminCtx);
check(str_contains(TelegramClient::$LastAlert, 'وجود ندارد'), 'clear-all warns when history is already empty');

for ($I = 1; $I <= 25; $I++) {
Database::$Activities[] = [
'Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101,
'Category' => $I % 2 === 0 ? 'site' : 'app',
'Target' => 'target-' . $I . '.example',
'Hits' => $I, 'Bytes_Down' => 1024, 'Bytes_Up' => 256,
'Last_Seen_At' => time() - $I,
];
}
foreach ([0, 1, 2] as $PageIdx) {
$AdminCtx->CallbackData = 'admin_monitor_view:t:101:0:all:' . $PageIdx;
$Route->invoke(null, $AdminCtx);
$Kb = TelegramClient::$LastMarkup['inline_keyboard'] ?? [];
check(Menu::problems($Kb) === [], 'userMonitorView has zero duplicate buttons on page ' . $PageIdx);
$Cbs = array_column(array_merge(...$Kb), 'callback_data');
check(in_array('admin_monitor_tab:t:101:0:all', $Cbs, true), 'tab button distinct on page ' . $PageIdx);
check(in_array('admin_monitor_refresh:t:101:0:all:' . $PageIdx, $Cbs, true), 'refresh button distinct on page ' . $PageIdx);
}
$AdminCtx->CallbackData = 'admin_monitor_tab:t:101:0:site';
$Route->invoke(null, $AdminCtx);
check(Menu::problems(TelegramClient::$LastMarkup['inline_keyboard'] ?? []) === [], 'tab callback renders clean keyboard');
$AdminCtx->CallbackData = 'admin_monitor_refresh:t:101:0:site:1';
$Route->invoke(null, $AdminCtx);
check(Menu::problems(TelegramClient::$LastMarkup['inline_keyboard'] ?? []) === [], 'refresh callback renders clean keyboard');
Database::$Activities = [
['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'site', 'Target' => 'm.youtube.com', 'Hits' => 2, 'Bytes_Down' => 2048, 'Bytes_Up' => 256, 'Last_Seen_At' => time() - 20],
['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'site', 'Target' => 'youtube.com', 'Hits' => 3, 'Bytes_Down' => 4096, 'Bytes_Up' => 512, 'Last_Seen_At' => time() - 5],
['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'site', 'Target' => 'ntp.msn.com', 'Hits' => 9, 'Bytes_Down' => 2048, 'Bytes_Up' => 256, 'Last_Seen_At' => time()],
['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'app', 'Target' => 'Microsoft Edge WebView2', 'Hits' => 6, 'Bytes_Down' => 4096, 'Bytes_Up' => 512, 'Last_Seen_At' => time()],
['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'app', 'Target' => 'Telegram', 'Hits' => 1, 'Bytes_Down' => 2048, 'Bytes_Up' => 256, 'Last_Seen_At' => time()],
];
$AdminCtx->CallbackData = 'admin_monitor_view:t:101:0:all:0';
$Route->invoke(null, $AdminCtx);
check(str_contains(TelegramClient::$LastText, 'youtube.com') && !str_contains(TelegramClient::$LastText, 'ntp.msn.com') && !str_contains(TelegramClient::$LastText, 'WebView2'), 'userMonitorView retroactively strips stored telemetry sites and helper processes');
check(substr_count(TelegramClient::$LastText, 'youtube.com') === 1 && str_contains(TelegramClient::$LastText, '🌐 1 سایت | 💻 1 نرم افزار'), 'userMonitorView merges duplicate normalized subdomains per device');
Database::$Activities = [
['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'site', 'Target' => 'm.youtube.com', 'Hits' => 2, 'Bytes_Down' => 100, 'Bytes_Up' => 10, 'Last_Seen_At' => time() - 20],
['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'site', 'Target' => 'youtube.com', 'Hits' => 3, 'Bytes_Down' => 100, 'Bytes_Up' => 10, 'Last_Seen_At' => time() - 5],
['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'site', 'Target' => 'ntp.msn.com', 'Hits' => 9, 'Bytes_Down' => 100, 'Bytes_Up' => 10, 'Last_Seen_At' => time()],
['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'app', 'Target' => 'Telegram', 'Hits' => 1, 'Bytes_Down' => 100, 'Bytes_Up' => 10, 'Last_Seen_At' => time()],
['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'mobile', 'Target' => 'Telegram', 'Hits' => 4, 'Bytes_Down' => 100, 'Bytes_Up' => 10, 'Last_Seen_At' => time()],
['Device_ID' => 'dev-android', 'User_UUID' => 'uuid-2', 'Telegram_ID' => 0, 'Category' => 'software', 'Target' => 'Instagram', 'Hits' => 6, 'Bytes_Down' => 100, 'Bytes_Up' => 10, 'Last_Seen_At' => time()],
['Device_ID' => 'dev-android', 'User_UUID' => 'uuid-2', 'Telegram_ID' => 0, 'Category' => 'site', 'Target' => 'example.com', 'Hits' => 1, 'Bytes_Down' => 100, 'Bytes_Up' => 10, 'Last_Seen_At' => time()],
];
AdminFlow::userMonitorList($AdminCtx, 0);
check(str_contains(TelegramClient::$LastText, '🌐 1 سایت | 💻 1 نرم افزار | 📱 0 اپلیکیشن') && str_contains(TelegramClient::$LastText, '🌐 1 سایت | 💻 0 نرم افزار | 📱 1 اپلیکیشن'), 'userMonitorList cleans, merges and platform-classifies exactly like detail and HTML');
$AdminCtx->CallbackData = 'admin_monitor_view:t:101:0:all:0';
$Route->invoke(null, $AdminCtx);
check(str_contains(TelegramClient::$LastText, '🌐 1 سایت | 💻 1 نرم افزار | 📱 0 اپلیکیشن') && str_contains(TelegramClient::$LastText, 'اتصال تازه مشاهده شده'), 'userMonitorView counts match the list and labels hits as newly observed connections');
$UnifiedReport = AdminFlow::renderMonitorHtmlReport('all');
check((int)$UnifiedReport['summary']['site'] === 2 && (int)$UnifiedReport['summary']['software'] === 1 && (int)$UnifiedReport['summary']['mobile'] === 1, 'HTML summary counts match list and detail totals');
check(str_contains((string)$UnifiedReport['html'], 'نگهداری چرخشی') && str_contains((string)$UnifiedReport['html'], 'اتصال تازه» تعداد اتصال های تازه مشاهده شده است'), 'HTML report documents rolling retention and honest hits semantics');
Database::$Activities = [];

Database::$Activities = [
['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'site', 'Target' => 'fresh.example', 'Hits' => 2, 'Bytes_Down' => 500, 'Bytes_Up' => 100, 'Last_Seen_At' => time() - 60],
['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'site', 'Target' => 'old.example', 'Hits' => 2, 'Bytes_Down' => 500, 'Bytes_Up' => 100, 'Last_Seen_At' => time() - 86401],
['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'screen', 'Target' => 'اتصال', 'Hits' => 2, 'Bytes_Down' => 0, 'Bytes_Up' => 0, 'Last_Seen_At' => time()],
];
Repository::setSetting('Last_User_Activity_Reset_At', (string)(time() - 86405));
Scheduler::purgeUserActivityIfDue();
check(count(Database::$Activities) === 1 && Database::$Activities[0]['Target'] === 'fresh.example' && count(Database::$Devices) === 2, 'rolling 24h purge deletes only old and screen rows, never fresh rows, and preserves App_Devices');
check((int)Repository::getSetting('Last_User_Activity_Reset_At', '0') >= time() - 5, 'rolling purge updates Last_User_Activity_Reset_At');
Database::$Activities[] = ['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'site', 'Target' => 'old2.example', 'Hits' => 1, 'Bytes_Down' => 1, 'Bytes_Up' => 1, 'Last_Seen_At' => time() - 90000];
Scheduler::purgeUserActivityIfDue();
check(count(Database::$Activities) === 2, 'rolling purge is throttled to at most once an hour');
Repository::setSetting('Last_User_Activity_Reset_At', (string)(time() - 3601));
Scheduler::purgeUserActivityIfDue();
check(count(Database::$Activities) === 1 && Database::$Activities[0]['Target'] === 'fresh.example', 'rolling purge runs again after an hour and deletes newly old rows');
$SchedulerSrc = (string)file_get_contents(dirname(__DIR__) . '/Bot/Scheduler.php');
$GatewaySrc = (string)file_get_contents(dirname(__DIR__) . '/Core/App/App-Gateway.php');
check(!str_contains($SchedulerSrc, "DELETE FROM `App_User_Activity`', []") && !str_contains($GatewaySrc, "DELETE FROM `App_User_Activity`', []"), 'neither Scheduler nor gateway mirror wipes the whole activity table');
Database::$Activities = [];
$SchedulerCode = (string)file_get_contents(dirname(__DIR__) . '/Bot/Scheduler.php');
check(str_contains($SchedulerCode, 'self::purgeUserActivityIfDue();'), 'Scheduler::run invokes purgeUserActivityIfDue');

$AdminSrc = (string)file_get_contents(dirname(__DIR__) . '/Bot/Admin.php');
$AppLinkSrc = (string)file_get_contents(dirname(__DIR__) . '/Bot/App-Link.php');
check(!str_contains($AdminSrc, 'اتصال VPN') && !str_contains($AppLinkSrc, 'خارج از VPN') && !str_contains($GatewayCode, 'اتصال VPN'), 'Persian VPN notices avoid raw English VPN wording');
check(str_contains($SchemaApp, '`Full_Name` VARCHAR(190) NULL') && str_contains($SchemaSql, '`Full_Name` VARCHAR(190) NULL'), 'App_Devices schema defines Full_Name column');
check(str_contains($GatewayCode, 'private static function tehranNow(): string') && !str_contains($GatewayCode, "[time(), \$Telegram_Id"), 'AppGateway uses formatted datetime strings for TIMESTAMP columns instead of raw Unix integer timestamps');

Database::$Activities = [
['Device_ID' => 'dev-1', 'User_UUID' => 'uuid-1', 'Telegram_ID' => 101, 'Category' => 'software', 'Target' => 'Telegram Desktop', 'Hits' => 1, 'Bytes_Down' => 500, 'Bytes_Up' => 100, 'Last_Seen_At' => time()],
['Device_ID' => 'dev-2', 'User_UUID' => 'uuid-2', 'Telegram_ID' => 102, 'Category' => 'mobile', 'Target' => 'Instagram', 'Hits' => 1, 'Bytes_Down' => 500, 'Bytes_Up' => 100, 'Last_Seen_At' => time()],
];
$AdminCtx->CallbackData = 'admin_monitor_clr:t:101:0:all';
$Route->invoke(null, $AdminCtx);
$UserClearButtons = array_merge(...(TelegramClient::$LastMarkup['inline_keyboard'] ?? []));
check(
    str_contains(TelegramClient::$LastText, '1 مورد ثبت شده')
    && in_array('admin_monitor_clrok:t:101:0:all', array_column($UserClearButtons, 'callback_data'), true),
    'user clear prompt counts software-only activities'
);
$AdminCtx->CallbackData = 'admin_monitor_clrall:0';
$Route->invoke(null, $AdminCtx);
$AllClearButtons = array_merge(...(TelegramClient::$LastMarkup['inline_keyboard'] ?? []));
check(
    str_contains(TelegramClient::$LastText, '2 مورد ثبت شده')
    && in_array('admin_monitor_clrall_ok:0', array_column($AllClearButtons, 'callback_data'), true),
    'clear-all prompt counts software and mobile activities'
);
Database::$Activities = [];

echo "OK monitor and support tests ({$Checks} assertions)\n";
