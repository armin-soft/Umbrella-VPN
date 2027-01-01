<?php
declare(strict_types=1);

require_once __DIR__ . '/../Database/Database.php';

final class AppUserSettings {
public const SELECTION_AUTO = 'auto';
public const SELECTION_STABLE_HASH = 'stable_hash';
public const SELECTION_MODES = [self::SELECTION_AUTO, self::SELECTION_STABLE_HASH];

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
if (in_array($Mode, ['stable_hash', 'stablehash', 'hash', 'stable'], true)) {
return self::SELECTION_STABLE_HASH;
}
return self::SELECTION_AUTO;
}

public static function selectionLabel(string $Mode): string {
return self::normalizeSelectionMode($Mode) === self::SELECTION_STABLE_HASH
? 'هش پایدار'
: 'خودکار';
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
