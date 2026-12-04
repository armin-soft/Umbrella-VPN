<?php
declare(strict_types=1);

error_reporting(E_ALL);
set_error_handler(static function (int $Severity, string $Message, string $File, int $Line): never {
    throw new ErrorException($Message, 0, $Severity, $File, $Line);
});

final class Context {
    public function __construct(public int $UserId, public int $ChatId, public ?string $CallbackId = null) {}
}

final class BotIdentity {
    public static function username(): string { return 'test_bot'; }
}

final class Helper {
    public static function normalizePhone(string $p): string { return $p; }
    public static function validatePhone(string $p): bool { return preg_match('/^09[0-9]{9}$/', $p) === 1; }
    public static function toPersian(string $p): string { return $p; }
}

final class UserFlow {
    public static string $member = 'member';
    public static function membershipStatus(int $id): string { return self::$member; }
    public static function start(Context $c): void {}
}

final class TelegramClient {
    public static array $messages = [];
    public static function inlineKeyboard(array $a): array { return $a; }
    public static function sendMessage(int $id, string $text, array $rows = []): void { self::$messages[] = $text; }
    public static function answerCallbackQuery(?string $x): void {}
}

final class Repository {
    public static array $locks = [];
    public static array $Settings = [];
    public static array $Users = [];

    public static function tryCronLock(string $key, int $ttl): bool {
        if (isset(self::$locks[$key])) return false;
        self::$locks[$key] = true;
        return true;
    }

    public static function releaseCronLock(string $key): void { unset(self::$locks[$key]); }
    public static function findUserByPhone(string $phone, int $id): array { return []; }

    public static function getSetting(string $key, mixed $default = ''): mixed {
        return self::$Settings[$key] ?? $default;
    }

    public static function setSetting(string $key, mixed $value): void {
        self::$Settings[$key] = (string)$value;
    }

    public static function nightlyReportEnabled(int $userId): bool {
        return (string)self::getSetting('Nightly_Report_User_' . $userId, '1') !== '0';
    }

    public static function setNightlyReportEnabled(int $userId, bool $enabled): void {
        self::setSetting('Nightly_Report_User_' . $userId, $enabled ? '1' : '0');
    }

    public static function getUser(int $id): array {
        return self::$Users[$id] ?? ['Telegram_ID' => $id, 'Client_ID' => 'uuid-nightly-1'];
    }
}

final class PanelClient {
    public static int $id = 0;
    public static function findByTelegramId(int $id): ?array { return null; }
    public static function lastListError(): ?string { return null; }
    public static function get(string $uuid): ?array { return ['uuid' => $uuid, 'telegram_id' => self::$id]; }
    public static function update(string $uuid, array $v): ?array {
        self::$id = (int)$v['telegram_id'];
        return ['uuid' => $uuid, 'telegram_id' => self::$id];
    }
}

final class Database {
    public static ?self $instance = null;
    public array $link = [];
    public array $user = ['Client_ID' => '', 'Phone' => '', 'Is_Blocked' => 0];

    public static function getInstance(): self { return self::$instance ??= new self(); }
    public function transaction(callable $fn): mixed { return $fn($this); }

    public function execute(string $sql, array $a): object {
        if (str_starts_with($sql, 'DELETE FROM `App_Bot')) {
            $this->link = [];
        } elseif (str_starts_with($sql, 'INSERT INTO `App_Bot')) {
            $this->link = [
                'Token_Hash' => $a[0],
                'Session_Hash' => $a[1],
                'User_UUID' => $a[2],
                'Device_ID' => $a[3],
                'Phone' => $a[4],
                'Expires_At' => $a[5],
                'Telegram_ID' => null,
                'Used_At' => null,
            ];
        } elseif (str_starts_with($sql, 'UPDATE `App_Bot_Link_Requests` SET `Telegram_ID`')) {
            $this->link['Telegram_ID'] = $a[0];
        } elseif (str_starts_with($sql, 'UPDATE `App_Bot_Link_Requests` SET `Used_At`')) {
            $this->link['Used_At'] = $a[0];
        } elseif (str_starts_with($sql, 'UPDATE `Users`')) {
            $this->user['Client_ID'] = $a[0];
            $this->user['Phone'] = $a[2];
        }
        return new stdClass();
    }

    public function fetch(string $sql, array $a): ?array {
        if (str_contains($sql, 'FROM `App_Devices` WHERE')) {
            return ['Phone' => '09123456789', 'Is_Trusted' => 1, 'User_UUID' => 'uuid-nightly-1'];
        }
        if (str_contains($sql, 'FROM `App_Bot_Link_Requests`')) {
            return $this->link ?: null;
        }
        if (str_contains($sql, 'FROM `App_Sessions`')) {
            return ['User_UUID' => 'uuid-nightly-1', 'Device_UUID' => 'uuid-nightly-1', 'Revoked_At' => null, 'Is_Trusted' => 1];
        }
        if (str_contains($sql, 'FROM `App_SignIn_Requests`')) {
            return ['Full_Name' => 'Test User', 'Phone' => '09123456789'];
        }
        if (str_contains($sql, 'FROM `Users` WHERE `Telegram_ID`')) {
            return $this->user;
        }
        if (str_contains($sql, 'FROM `Users` WHERE `Client_ID`')) {
            return null;
        }
        return null;
    }
}

require_once dirname(__DIR__) . '/Core/App/App-Bot-Link.php';

$Root = dirname(__DIR__);
$GatewaySrc = (string)file_get_contents($Root . '/Core/App/App-Gateway.php');
$UserSrc = (string)file_get_contents($Root . '/Bot/User.php');
$LinkSrc = (string)file_get_contents($Root . '/Core/App/App-Bot-Link.php');
$SchedulerSrc = (string)file_get_contents($Root . '/Bot/Scheduler.php');

$Checks = 0;
function assertSync(bool $Cond, string $Msg): void {
    global $Checks;
    $Checks++;
    if (!$Cond) {
        fwrite(STDERR, "FAIL: {$Msg}\n");
        exit(1);
    }
}

// 1. Contract checks across gateway, bot menu, bot link, and nightly scheduler.
assertSync(str_contains($GatewaySrc, "\$Route === 'account/nightly-report'"), 'gateway exposes account/nightly-report route');
assertSync(str_contains($GatewaySrc, "'nightly_report'"), 'gateway ping advertises nightly_report feature');
assertSync(str_contains($GatewaySrc, "\$Profile['nightly_report_enabled'] = self::isNightlyReportEnabled(\$UUID, \$LinkedTg);"), 'account payload includes nightly_report_enabled');
assertSync(str_contains($GatewaySrc, "Repository::setSetting('Nightly_Report_App_' . \$UUID"), 'gateway persists app-scoped nightly toggle');
assertSync(str_contains($GatewaySrc, 'Repository::setNightlyReportEnabled($TelegramId, $Enabled);'), 'gateway syncs linked Telegram user setting');

assertSync(str_contains($UserSrc, "'Nightly_Report_App_' . \$Client_ID"), 'bot setNightlyReport and accountMenu synchronize app-scoped setting');
assertSync(str_contains($LinkSrc, "Repository::getSetting('Nightly_Report_App_' . \$UUID"), 'bot link confirm migrates app nightly setting to user');
assertSync(str_contains($SchedulerSrc, "Repository::getSetting('Nightly_Report_App_' . \$U_Client"), 'scheduler honors unlinked app nightly opt-out before resolving user');
assertSync(str_contains($SchedulerSrc, "Repository::getSetting('Nightly_Report_App_' . \$Client_Key"), 'scheduler honors app nightly opt-out before dispatch');
assertSync(!str_contains($SchedulerSrc, "SystemNotifications::queue(\$User_ID, 'گزارش شبانه مصرف'"), 'nightly report is never queued to Windows/Android app notifications');

// 2. Runtime harness extracting isNightlyReportEnabled directly from App-Gateway.php.
$Start = strpos($GatewaySrc, 'private static function isNightlyReportEnabled(');
$End = strpos($GatewaySrc, 'private static function updateNightlyReport(');
assertSync($Start !== false && $End !== false && $End > $Start, 'extract isNightlyReportEnabled from App-Gateway.php');
$MethodBody = substr($GatewaySrc, (int)$Start, (int)$End - (int)$Start);
$PublicMethod = str_replace('private static function isNightlyReportEnabled', 'public static function isNightlyReportEnabled', $MethodBody);
eval('final class NightlyGatewayHarness { ' . $PublicMethod . ' }');

// Default enabled when nothing is stored.
Repository::$Settings = [];
assertSync(NightlyGatewayHarness::isNightlyReportEnabled('uuid-nightly-1', 0) === true, 'default nightly report is enabled for unlinked app');
assertSync(NightlyGatewayHarness::isNightlyReportEnabled('uuid-nightly-1', 5) === true, 'default nightly report is enabled for linked user');

// App opt-out before linking survives in gateway and migrates during AppBotLink::confirm.
Repository::setSetting('Nightly_Report_App_uuid-nightly-1', '0');
assertSync(NightlyGatewayHarness::isNightlyReportEnabled('uuid-nightly-1', 0) === false, 'app opt-out reflected before link');
assertSync(NightlyGatewayHarness::isNightlyReportEnabled('uuid-nightly-1', 5) === false, 'app opt-out takes effect when Telegram setting unset');

$Issued = AppBotLink::issue([
    'User_UUID' => 'uuid-nightly-1',
    'Device_ID' => 'device-1',
    'Token_Hash' => str_repeat('b', 64),
]);
assertSync(preg_match('/app_([a-f0-9]{32})/', $Issued['url'], $M) === 1, 'bot link issued');
$Token = $M[1];
AppBotLink::begin(new Context(5, 5), $Token);
AppBotLink::confirm(new Context(5, 5), $Token);
assertSync(Repository::nightlyReportEnabled(5) === false, 'confirming bot link migrates app nightly opt-out to Telegram user');

// Linked Telegram user setting overrides stale app setting (bot <-> app sync).
Repository::setNightlyReportEnabled(5, true);
assertSync(NightlyGatewayHarness::isNightlyReportEnabled('uuid-nightly-1', 5) === true, 'bot re-enable turns nightly report on in gateway payload');

Repository::setSetting('Nightly_Report_App_uuid-nightly-1', '0');
Repository::setNightlyReportEnabled(5, false);
assertSync(NightlyGatewayHarness::isNightlyReportEnabled('uuid-nightly-1', 5) === false, 'linked opt-out synchronized');

// Unlinked app still respects its own UUID toggle independently.
Repository::setSetting('Nightly_Report_App_uuid-other', '0');
assertSync(NightlyGatewayHarness::isNightlyReportEnabled('uuid-other', 0) === false, 'unlinked app opt-out respected');
Repository::setSetting('Nightly_Report_App_uuid-other', '1');
assertSync(NightlyGatewayHarness::isNightlyReportEnabled('uuid-other', 0) === true, 'unlinked app re-enable respected');

echo "app_nightly_report_sync_test: {$Checks} checks passed\n";
