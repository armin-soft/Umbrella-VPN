<?php
declare(strict_types=1);

require_once __DIR__ . '/../Database/Database.php';

final class AppUserSettings {
public const SELECTION_AUTO = 'auto';
public const SELECTION_STABLE_HASH = 'stable_hash';
public const SELECTION_DEFAULT_PROXY = 'default_proxy';
public const SELECTION_FASTEST = 'fastest';
public const SELECTION_MOST_STABLE = 'most_stable';
public const SELECTION_LOAD_BALANCE = 'load_balance';
public const SELECTION_FIRST_HEALTHY = 'first_healthy';
public const SELECTION_GAMING = 'gaming';
public const SELECTION_STREAMING = 'streaming';
public const SELECTION_MODES = [self::SELECTION_DEFAULT_PROXY, self::SELECTION_FASTEST, self::SELECTION_MOST_STABLE, self::SELECTION_LOAD_BALANCE, self::SELECTION_FIRST_HEALTHY, self::SELECTION_GAMING, self::SELECTION_STREAMING, self::SELECTION_AUTO, self::SELECTION_STABLE_HASH];
public const SELECTION_LABELS = [
self::SELECTION_DEFAULT_PROXY => 'پروکسی پیش‌فرض',
self::SELECTION_FASTEST => 'سریع‌ترین',
self::SELECTION_MOST_STABLE => 'پایدارترین',
self::SELECTION_LOAD_BALANCE => 'پخش بار',
self::SELECTION_FIRST_HEALTHY => 'اولین سالم',
self::SELECTION_GAMING => 'بازی',
self::SELECTION_STREAMING => 'استریم',
self::SELECTION_AUTO => 'خودکار',
self::SELECTION_STABLE_HASH => 'هش پایدار',
];

private function __construct() {
}

public static function defaults(): array {
return [
'national_internet_mode' => false,
'server_selection_mode' => self::SELECTION_AUTO,
'updated_by' => 'app',
];
}

public static function normalizeSelectionMode(mixed $Value): string {
$Mode = strtolower(trim((string)$Value));
$Mode = str_replace(['-', ' '], '_', $Mode);
$Aliases = ['stablehash' => self::SELECTION_STABLE_HASH, 'hash' => self::SELECTION_STABLE_HASH, 'stable' => self::SELECTION_STABLE_HASH, 'defaultproxy' => self::SELECTION_DEFAULT_PROXY, 'moststable' => self::SELECTION_MOST_STABLE, 'loadbalance' => self::SELECTION_LOAD_BALANCE, 'firsthealthy' => self::SELECTION_FIRST_HEALTHY, 'game' => self::SELECTION_GAMING, 'stream' => self::SELECTION_STREAMING, 'round_robin' => self::SELECTION_LOAD_BALANCE, 'sticky' => self::SELECTION_MOST_STABLE];
if (isset($Aliases[$Mode])) return $Aliases[$Mode];
return in_array($Mode, self::SELECTION_MODES, true) ? $Mode : self::SELECTION_AUTO;
}

public static function selectionLabel(string $Mode): string {
return self::SELECTION_LABELS[self::normalizeSelectionMode($Mode)] ?? 'خودکار';
}

private static function boolValue(mixed $Value): bool {
if (is_bool($Value)) return $Value;
if (is_int($Value) || is_float($Value)) return (int)$Value !== 0;
return !in_array(strtolower(trim((string)$Value)), ['0', 'false', 'off', 'no', ''], true);
}

public static function load(string $UUID): array {
$UUID = trim($UUID);
if ($UUID === '' || $UUID === '_') return self::defaults();
try {
$Row = Database::getInstance()->fetch(
'SELECT `National_Internet_Mode`, `Server_Selection_Mode`, `Updated_By` FROM `App_User_Settings` WHERE `User_UUID` = ? LIMIT 1',
[$UUID]
);
} catch (Throwable) {
return self::defaults();
}
if ($Row === null) return self::defaults();
return [
'national_internet_mode' => (int)($Row['National_Internet_Mode'] ?? 0) === 1,
'server_selection_mode' => self::normalizeSelectionMode($Row['Server_Selection_Mode'] ?? self::SELECTION_AUTO),
'updated_by' => trim((string)($Row['Updated_By'] ?? '')) ?: 'app',
];
}

public static function save(string $UUID, array $Input, string $Source = 'app'): array {
$UUID = trim($UUID);
if ($UUID === '' || $UUID === '_') throw new InvalidArgumentException('Invalid account');
$Current = self::load($UUID);
$National = $Current['national_internet_mode'];
foreach (['national_internet_mode', 'national_mode'] as $Key) {
if (array_key_exists($Key, $Input)) {
$National = self::boolValue($Input[$Key]);
break;
}
}
$Mode = array_key_exists('server_selection_mode', $Input)
? self::normalizeSelectionMode($Input['server_selection_mode'])
: $Current['server_selection_mode'];
$Source = in_array($Source, ['app', 'bot', 'admin'], true) ? $Source : 'app';
Database::getInstance()->execute(
'INSERT INTO `App_User_Settings` (`User_UUID`, `National_Internet_Mode`, `Server_Selection_Mode`, `Updated_By`) VALUES (?, ?, ?, ?) ON DUPLICATE KEY UPDATE `National_Internet_Mode` = VALUES(`National_Internet_Mode`), `Server_Selection_Mode` = VALUES(`Server_Selection_Mode`), `Updated_By` = VALUES(`Updated_By`)',
[$UUID, $National ? 1 : 0, $Mode, $Source]
);
return [
'national_internet_mode' => $National,
'server_selection_mode' => $Mode,
'updated_by' => $Source,
];
}

public static function reset(string $UUID): array {
$UUID = trim($UUID);
if ($UUID === '' || $UUID === '_') throw new InvalidArgumentException('Invalid account');
Database::getInstance()->execute('DELETE FROM `App_User_Settings` WHERE `User_UUID` = ?', [$UUID]);
return self::defaults();
}
}
?>
