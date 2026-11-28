<?php
declare(strict_types=1);

error_reporting(E_ALL);
set_error_handler(static function (int $Severity, string $Message, string $File, int $Line): never {
    throw new ErrorException($Message, 0, $Severity, $File, $Line);
});

require_once dirname(__DIR__) . '/Bot/Menu.php';

final class Environment {
    public static function getUmbrellaBaseUrl(): string { return ''; }
    public static function getUmbrellaApiKey(): string { return ''; }
    public static function getDateTimeApiUrl(): string { return ''; }
    public static function getDateTimeApiLicense(): string { return ''; }
}

final class HttpClient {
    public static function get(string $Url, array $Headers = [], int $Timeout = 15): array {
        return ['StatusCode' => 404, 'Body' => '', 'Json' => null, 'Error' => ''];
    }
    public static function post(string $Url, array $Payload = [], array $Headers = [], int $Timeout = 15): array {
        return ['StatusCode' => 404, 'Body' => '', 'Json' => null, 'Error' => ''];
    }
}

final class Context {
    public int $UserId = 1;
    public int $ChatId = 1;
}

final class BotConfig {
    public static function getChannelUrl(): string { return 'https://t.me/test'; }
}

final class TelegramClient {
    public static function inlineKeyboard(array $Rows): array { return ['inline_keyboard' => $Rows]; }
    public static function sendMessage(int $ChatId, string $Text, array $Markup = []): void {}
}

final class Repository {
    public static array $Users = [];
    public static array $Settings = [];

    public static function getUser(int $Id): array { return self::$Users[$Id] ?? []; }
    public static function getUserByClientId(string $Client): array {
        foreach (self::$Users as $User) {
            if (($User['Client_ID'] ?? '') === $Client) return $User;
        }
        return [];
    }
    public static function findUserByPhone(string $Phone, int $ExcludeId = 0): array { return []; }
    public static function updateUser(int $Id, array $Fields): void {
        self::$Users[$Id] = array_merge(self::$Users[$Id] ?? ['Telegram_ID' => $Id], $Fields);
    }
    public static function getSetting(string $Key, mixed $Default = ''): mixed { return self::$Settings[$Key] ?? $Default; }
    public static function setSetting(string $Key, mixed $Value): void { self::$Settings[$Key] = (string)$Value; }
}

final class ServerClient {
    public static array $GetResponse = ['StatusCode' => 200, 'Json' => null];
    public static array $ListResponse = ['StatusCode' => 200, 'Json' => []];
    public static function getUser(string $Client): array { return self::$GetResponse; }
    public static function listUsers(): array { return self::$ListResponse; }
    public static function updateUser(string $Client, array $Fields): array {
        return ['StatusCode' => 200, 'Json' => array_merge(['uuid' => $Client], $Fields)];
    }
}

final class PanelClient {
    public static function findByTelegramId(int $Id): ?array { return null; }
    public static function findByPhone(string $Phone): ?array { return null; }
}

final class AppAccountRevocation {
    public static function revoke(string $Client): bool { return true; }
}

final class IppanelClient {}

$HelperSrc = (string)file_get_contents(dirname(__DIR__) . '/Core/Support/Helper.php');
$HelperClass = substr($HelperSrc, (int)strpos($HelperSrc, 'final class Helper {'));
eval((string)preg_replace('/\?>\s*$/', '', $HelperClass));

$CommonSrc = (string)file_get_contents(dirname(__DIR__) . '/Bot/Common.php');
$CommonClass = substr($CommonSrc, (int)strpos($CommonSrc, 'final class Common {'));
eval((string)preg_replace('/\?>\s*$/', '', $CommonClass));

$Passed = 0;
function check24h(bool $Ok, string $Message): void {
    global $Passed;
    if (!$Ok) {
        fwrite(STDERR, "FAIL: {$Message}\n");
        exit(1);
    }
    $Passed++;
}

$Zone = new DateTimeZone('Asia/Tehran');
$ActivatedAt = (new DateTimeImmutable('today 16:00:00', $Zone))->getTimestamp();
$TodayDate = (new DateTimeImmutable('@' . $ActivatedAt))->setTimezone($Zone)->format('Y-m-d');
$ExpectedExpiryDt = (new DateTimeImmutable('@' . $ActivatedAt))->setTimezone($Zone)->modify('+1 day');
$ExpectedExpiry = $ExpectedExpiryDt->getTimestamp();

// 1. Exact 24h free plan recorded at 16:00 Tehran survives date-only Hiddify sync.
Repository::$Settings = [];
Repository::$Users = [
    501 => [
        'Telegram_ID' => 501,
        'Client_ID' => 'uuid-free-24h',
        'Full_Name' => 'کاربر تست',
        'Subscription' => '۱ روزه',
        'Package_Duration' => '۱ روز',
        'Expiration_Time_Stamp' => $ExpectedExpiry,
    ],
];

$Recorded = Common::recordSubscriptionTiming('uuid-free-24h', $ActivatedAt, 1, $TodayDate);
check24h((int)($Recorded['expires_at'] ?? 0) === $ExpectedExpiry, 'recordSubscriptionTiming stores exact +1 day (24h) timestamp');

// Panel only returns date-only start_date = YYYY-MM-DD and package_days = 1.
ServerClient::$GetResponse = [
    'StatusCode' => 200,
    'Json' => [
        'uuid' => 'uuid-free-24h',
        'name' => 'کاربر تست',
        'telegram_id' => 501,
        'start_date' => $TodayDate,
        'package_days' => 1,
        'usage_limit_GB' => 3,
        'current_usage_GB' => 0.1,
        'is_active' => true,
        'enable' => true,
    ],
];

$Synced = Common::syncSubscriptionFromServer(Repository::$Users[501]);
check24h(
    (int)($Synced['Expiration_Time_Stamp'] ?? 0) === $ExpectedExpiry,
    'syncSubscriptionFromServer preserves exact 16:00 next-day expiry instead of truncating to midnight'
);
check24h(
    ($ExpectedExpiry - $ActivatedAt) === 86400,
    '1-day plan lasts exact 86400 seconds (24 hours)'
);

// 2. Helper::formatExpirationDateTime outputs Jalali date + Persian 16:00 clock.
$Formatted = Helper::formatExpirationDateTime($ExpectedExpiry);
check24h(
    str_contains($Formatted, 'ساعت ۱۶:۰۰') && str_contains($Formatted, Helper::gregorianToJalali($ExpectedExpiryDt->format('Y-m-d'))),
    'Helper::formatExpirationDateTime formats Jalali date and exact 16:00 clock in Persian digits'
);

// 3. Recovery from existing Users.Expiration_Time_Stamp when Sub_Timing setting is absent.
Repository::$Settings = [];
$ResolvedFromUser = Common::resolveServerSubscriptionTiming(ServerClient::$GetResponse['Json'], Repository::$Users[501]);
check24h(
    (int)($ResolvedFromUser['expires_at'] ?? 0) === $ExpectedExpiry && !empty($ResolvedFromUser['exact']),
    'resolveServerSubscriptionTiming recovers exact hour/minute from Users.Expiration_Time_Stamp and backfills Sub_Timing'
);
check24h(
    trim((string)(Repository::$Settings['Sub_Timing_uuid-free-24h'] ?? '')) !== '',
    'Sub_Timing setting is backfilled on recovery'
);

// 4. Historical past start dates without tracked timing still fall back to midnight consistently.
Repository::$Settings = [];
$Historical = Common::subscriptionFieldsFromServer([
    'uuid' => 'uuid-old',
    'start_date' => '2025-01-10',
    'package_days' => 30,
]);
$ExpectedHistoricalMidnight = DateTimeImmutable::createFromFormat('!Y-m-d', '2025-01-10', $Zone)->modify('+30 days')->getTimestamp();
check24h(
    (int)($Historical['Expiration_Time_Stamp'] ?? 0) === $ExpectedHistoricalMidnight,
    'historical untracked past start dates preserve legacy midnight compatibility'
);

echo "OK: {$Passed} 24h runtime timing checks passed\n";
