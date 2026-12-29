<?php
declare(strict_types=1);

require_once dirname(__DIR__) . '/Config/Environment.php';
require_once dirname(__DIR__) . '/Core/Support/Helper.php';

final class Repository {
    public static array $Settings = [];
    public static function getSetting(string $key, mixed $default = null): mixed {
        return self::$Settings[$key] ?? $default;
    }
    public static function setSetting(string $key, string $value): void {
        self::$Settings[$key] = $value;
    }
}

$source = (string)file_get_contents(dirname(__DIR__) . '/Core/Support/Bot-Config.php');
$source = preg_replace('/^require_once .*;\s*$/m', '', $source) ?? $source;
$source = preg_replace('/^<\?php\s*declare\(strict_types=1\);/', '', $source) ?? $source;
eval($source);

function checkEmergency(bool $ok, string $message): void {
    if (!$ok) throw new RuntimeException($message);
}

unset($_SERVER['SHOW_EMERGENCY_CONFIG']);
putenv('SHOW_EMERGENCY_CONFIG');

Repository::$Settings['Emergency_Show'] = '1';
checkEmergency(!BotConfig::showEmergency(), 'a stale stored "on" value must not enable emergency');

Repository::$Settings['Emergency_Show'] = '0';
checkEmergency(!BotConfig::showEmergency(), 'emergency stays off when the environment is off');

$_SERVER['SHOW_EMERGENCY_CONFIG'] = 'true';
checkEmergency(BotConfig::showEmergency(), 'the environment setting turns emergency on');

Repository::$Settings['Emergency_Show'] = '0';
checkEmergency(BotConfig::showEmergency(), 'a stored "off" value does not override the environment');
unset($_SERVER['SHOW_EMERGENCY_CONFIG']);

checkEmergency(!method_exists('BotConfig', 'setShowEmergency'), 'the emergency toggle setter is removed');

echo "OK emergency follows the environment only\n";
