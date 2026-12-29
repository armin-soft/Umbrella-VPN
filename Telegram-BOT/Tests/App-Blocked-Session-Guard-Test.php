<?php
declare(strict_types=1);

final class Database {
    public static ?array $Session = null;
    public static function getInstance(): Database { return new Database(); }
    public function fetch(string $Query, array $Params = []): ?array { return self::$Session; }
}

final class Repository {
    public static array $Users = [];
    public static array $ByUuid = [];
    public static array $ByPhone = [];
    public static function getUser(int $Id): array { return self::$Users[$Id] ?? []; }
    public static function getUserByClientId(string $Uuid): array { return self::$ByUuid[$Uuid] ?? []; }
    public static function findUserByPhone(string $Phone, int $Exclude = 0): ?array { return self::$ByPhone[$Phone] ?? null; }
}

final class BlockedSessionAbort extends RuntimeException {
    public function __construct(public int $status, public string $errorCode, string $message) { parent::__construct($message); }
}

$Gateway = (string)file_get_contents(dirname(__DIR__) . '/Core/App/App-Gateway.php');
$Start = strpos($Gateway, 'private static function isBlockedAccount(');
$End = $Start === false ? false : strpos($Gateway, 'private static function issueToken(', $Start);
if ($Start === false || $End === false || $End <= $Start) throw new RuntimeException('Cannot locate blocked session guard methods');
$Methods = substr($Gateway, $Start, $End - $Start);
$Methods = preg_replace('/private static function (isBlockedAccount|sessionRow)/', 'public static function $1', $Methods) ?? $Methods;
eval('final class BlockedSessionGuardHarness { '
    . 'public static function fail(int $Status, string $Code, string $Message): never { throw new BlockedSessionAbort($Status, $Code, $Message); } '
    . $Methods . ' }');

$Checks = 0;
$Check = static function (bool $Ok, string $Message) use (&$Checks): void {
    if (!$Ok) throw new RuntimeException('FAIL: ' . $Message);
    $Checks++;
};
$Abort = static function (callable $Call, string $Code): void {
    try { $Call(); }
    catch (BlockedSessionAbort $Error) {
        if ($Error->status !== 403 || $Error->errorCode !== $Code) throw $Error;
        return;
    }
    throw new RuntimeException('Expected gateway rejection: ' . $Code);
};

Database::$Session = [
    'ID' => 11, 'Token_Hash' => hash('sha256', 'token'), 'User_UUID' => 'uuid-1',
    'Telegram_ID' => 7, 'Device_Telegram_ID' => 7, 'Device_ID' => 'device-1',
    'Device_Trusted' => 1, 'Revoked_At' => null,
];
Repository::$Users = [7 => ['Telegram_ID' => 7, 'Is_Blocked' => 0]];
Repository::$ByUuid = ['uuid-1' => ['Telegram_ID' => 7, 'Is_Blocked' => 0]];
$Check(BlockedSessionGuardHarness::sessionRow('token')['ID'] === 11, 'trusted unblocked session remains usable');

Repository::$Users[7]['Is_Blocked'] = 1;
$Abort(static fn() => BlockedSessionGuardHarness::sessionRow('token'), 'account_blocked');
$Check(BlockedSessionGuardHarness::sessionRow('token', true)['ID'] === 11, 'blocked users can still retrieve the queued notice history');

Repository::$Users = [];
Repository::$ByUuid['uuid-1']['Is_Blocked'] = 1;
Database::$Session['Telegram_ID'] = 0;
Database::$Session['Device_Telegram_ID'] = 0;
$Abort(static fn() => BlockedSessionGuardHarness::sessionRow('token'), 'account_blocked');

Repository::$ByUuid['uuid-1']['Is_Blocked'] = 0;
Repository::$ByPhone['09123456789'] = ['Telegram_ID' => 7, 'Client_ID' => 'uuid-1', 'Is_Blocked' => 1];
$Check(BlockedSessionGuardHarness::isBlockedAccount(0, '', '09123456789'), 'phone-based sign-in also recognizes a blocked bot account');
Database::$Session['Device_Phone'] = '09123456789';
$Abort(static fn() => BlockedSessionGuardHarness::sessionRow('token'), 'account_blocked');
Repository::$ByPhone = [];
Database::$Session['Device_Phone'] = '';
Database::$Session['Device_Trusted'] = 0;
$Abort(static fn() => BlockedSessionGuardHarness::sessionRow('token', true), 'device_revoked');

Database::$Session['Device_Trusted'] = 1;
Database::$Session['Revoked_At'] = '2026-11-22 10:00:00';
$Check(BlockedSessionGuardHarness::sessionRow('token') === null, 'revoked token stays invalid');
$Check(BlockedSessionGuardHarness::sessionRow('') === null, 'empty token remains invalid');

$NotificationsStart = strpos($Gateway, 'private static function notifications(): void {');
$NotificationsEnd = $NotificationsStart === false ? false : strpos($Gateway, 'private static function saveFilter(', $NotificationsStart);
$Notifications = $NotificationsStart === false || $NotificationsEnd === false ? '' : substr($Gateway, $NotificationsStart, $NotificationsEnd - $NotificationsStart);
$Check(str_contains($Notifications, 'self::sessionRow(self::bearer(), true)'), 'notifications route explicitly allows blocked-account notice retrieval');
$Check(str_contains($Gateway, "self::fail(403, 'account_blocked'"), 'gateway consistently reports blocked account status');
$StartRouteStart = strpos($Gateway, 'private static function start(array $Body): void {');
$StartRouteEnd = $StartRouteStart === false ? false : strpos($Gateway, 'private static function verify(array $Body): void {', $StartRouteStart);
$VerifyStart = $StartRouteEnd;
$VerifyEnd = $VerifyStart === false ? false : strpos($Gateway, 'private static function cancelSignIn(', $VerifyStart);
$SessionStart = strpos($Gateway, 'private static function session(): void {');
$SessionEnd = $SessionStart === false ? false : strpos($Gateway, 'private static function resend(', $SessionStart);
$StartCode = $StartRouteStart === false || $StartRouteEnd === false ? '' : substr($Gateway, $StartRouteStart, $StartRouteEnd - $StartRouteStart);
$Check(str_contains($StartCode, 'self::isBlockedAccount('), 'blocked users are denied before an app sign-in SMS is sent');
$PhoneBlockPosition = strpos($StartCode, "self::isBlockedAccount(0, '', \$Phone)");
$DeviceLimitPosition = strpos($StartCode, 'AppDeviceLimit::check(');
$Check($PhoneBlockPosition !== false && $DeviceLimitPosition !== false && $PhoneBlockPosition < $DeviceLimitPosition, 'known blocked phones receive the block error before unrelated device-limit failures');
$Check($VerifyStart !== false && $VerifyEnd !== false
    && str_contains(substr($Gateway, $VerifyStart, $VerifyEnd - $VerifyStart), 'self::isBlockedAccount('), 'pending sign-in challenges recheck block status before approval');
$Check($SessionStart !== false && $SessionEnd !== false
    && str_contains(substr($Gateway, $SessionStart, $SessionEnd - $SessionStart), 'self::isBlockedAccount('), 'approved challenges cannot mint a session for a blocked user');

$AdminSource = (string)file_get_contents(dirname(__DIR__) . '/Bot/Admin.php');
$StatusStart = strpos($AdminSource, 'private static function clientStatusStep(');
$StatusEnd = $StatusStart === false ? false : strpos($AdminSource, 'private static function clientDeactivateMessage(', $StatusStart);
$StatusCode = $StatusStart === false || $StatusEnd === false ? '' : substr($AdminSource, $StatusStart, $StatusEnd - $StatusStart);
$Check(str_contains($StatusCode, "if (\$Activate && (int)(\$User['Is_Blocked'] ?? 0) === 1)")
    && strpos($StatusCode, 'Is_Blocked') < strpos($StatusCode, 'ServerClient::updateUser($Client_ID, $Payload)'), 'an admin cannot re-enable a blocked account through the panel activation route');

foreach (['Android', 'Windows'] as $Client) {
    $Auth = (string)file_get_contents(dirname(__DIR__, 2) . '/' . $Client . '/lib/state/auth_controller.dart');
    $Check(str_contains($Auth, "error.code == 'account_blocked'")
        && str_contains($Auth, 'current.account.copyWith(enable: false, isActive: false)')
        && str_contains($Auth, 'onAccessRevoked?.call(message)'), $Client . ' blocks local VPN access and reacts to the gateway block response');
    $HeartbeatStart = strpos($Auth, 'Future<void> _checkDeviceAccess() async {');
    $BlockedHandlerStart = $HeartbeatStart === false ? false : strpos($Auth, 'Future<void> _handleAccountBlocked(', $HeartbeatStart);
    $Heartbeat = $HeartbeatStart === false || $BlockedHandlerStart === false ? '' : substr($Auth, $HeartbeatStart, $BlockedHandlerStart - $HeartbeatStart);
    $Check(str_contains($Heartbeat, 'if (_session?.token != session.token) return;')
        && strpos($Heartbeat, 'if (_session?.token != session.token) return;') < strpos($Heartbeat, '_accountBlocked = false;')
        && str_contains($Auth, 'expectedToken != null && current.token != expectedToken'), $Client . ' ignores stale heartbeat responses before clearing blocked-account state');
}

$RepositorySource = (string)file_get_contents(dirname(__DIR__) . '/Core/Storage/Repository.php');
$SchemaSource = (string)file_get_contents(dirname(__DIR__) . '/Core/Database/Schema.php');
$AppSchemaSource = (string)file_get_contents(dirname(__DIR__) . '/Core/Database/Schema-App.php');
$InstallSource = (string)file_get_contents(dirname(__DIR__) . '/Database/Schema.SQL');
$Check(str_contains($RepositorySource, "'SELECT `Telegram_ID`, `Full_Name`, `Phone`, `Is_Blocked`, `Client_ID`")
    && str_contains($Gateway, "`D`.`Phone` AS `Device_Phone`"), 'phone-based blocked account checks receive the stored block flag and verified device phone');
$Check(str_contains($AppSchemaSource, "column_name = 'Phone'")
    && str_contains($AppSchemaSource, 'ALTER TABLE `App_Devices` ADD COLUMN `Phone` VARCHAR(20) NULL AFTER `App_Version`'), 'legacy app-device tables gain the phone column used by blocked-session lookups');
$Check(str_contains($RepositorySource, "'Idle_Notify_Mode'")
    && str_contains($SchemaSource, "'column' => 'Idle_Notify_Mode'")
    && str_contains($InstallSource, '`Idle_Notify_Mode` VARCHAR(20) NULL'), 'idle delivery mode is persisted by repository, fresh schema, and migration');

$SupportStart = strpos($Gateway, 'private static function resolveSupportSender(');
$SupportEnd = $SupportStart === false ? false : strpos($Gateway, 'private static function supportEsc(', $SupportStart);
$SupportSource = $SupportStart === false || $SupportEnd === false ? '' : substr($Gateway, $SupportStart, $SupportEnd - $SupportStart);
$Check(str_contains($SupportSource, 'self::sessionRow($Token, true)')
    && !str_contains($SupportSource, 'FROM `App_Sessions` WHERE `Token_Hash`'), 'authenticated support reports validate trust and revocation while allowing blocked users to appeal');

$TelegramSource = (string)file_get_contents(dirname(__DIR__) . '/Core/Telegram/Telegram.php');
$Check(str_contains($TelegramSource, 'SystemNotifications::mirrorChat($Chat_ID, $Text)'), 'system block notices are mirrored to trusted app devices');

echo "app_blocked_session_guard_test: {$Checks} checks passed\n";
