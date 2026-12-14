<?php
declare(strict_types=1);

require_once __DIR__ . '/../Storage/Repository.php';

final class AppTwoStep {
private const PREFIX = 'AppTwoStep_';
private const GLOBAL_KEY = 'App_Two_Step_Global';

private function __construct() {
}

public static function globalEnabled(): bool {
$Value = Repository::getSetting(self::GLOBAL_KEY, '');

if ($Value === null || $Value === '') {
return true;
}

return (string)$Value !== '0';
}

public static function setGlobal(bool $Enabled): void {
Repository::setSetting(self::GLOBAL_KEY, $Enabled ? '1' : '0');
}

public static function userEnabled(int $Telegram_Id): bool {
if ($Telegram_Id <= 0) {
return true;
}

$Value = Repository::getSetting(self::key($Telegram_Id), '');

if ($Value === null || $Value === '') {
return true;
}

return (string)$Value !== '0';
}

public static function enabled(int $Telegram_Id): bool {
if (!self::globalEnabled()) {
return false;
}

return self::userEnabled($Telegram_Id);
}

public static function set(int $Telegram_Id, bool $Enabled): void {
if ($Telegram_Id <= 0) {
return;
}

Repository::setSetting(self::key($Telegram_Id), $Enabled ? '1' : '0');
}

private static function key(int $Telegram_Id): string {
return self::PREFIX . $Telegram_Id;
}
}
?>
