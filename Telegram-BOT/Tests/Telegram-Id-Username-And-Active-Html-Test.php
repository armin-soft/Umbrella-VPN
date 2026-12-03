<?php
declare(strict_types=1);

/**
 * End-to-end unit and contract regression suite for:
 *  1. English ASCII Telegram numeric IDs preserved across Helper::digitsToPersian() and every bot/gateway flow.
 *  2. Conditional @username display everywhere user details appear (omitted completely when absent).
 *  3. Context::saveUser() clearing removed usernames without touching synthetic contexts.
 *  4. Active-users-only filtering in AdminFlow::renderMonitorHtmlReport().
 */

$Checks = 0;
function check(bool $Cond, string $Msg): void {
    global $Checks;
    $Checks++;
    if (!$Cond) {
        throw new RuntimeException('FAIL: ' . $Msg);
    }
}

function loadClassFrom(string $RelPath, string $ClassSignature): void {
    $Src = (string)file_get_contents(dirname(__DIR__) . '/' . $RelPath);
    $Pos = strpos($Src, $ClassSignature);
    if ($Pos === false) {
        throw new RuntimeException('Cannot locate ' . $ClassSignature . ' in ' . $RelPath);
    }
    eval(preg_replace('/\?>\s*$/', '', substr($Src, $Pos)));
}

$_SERVER['ADMIN_USER_ID'] = '99';
$_SERVER['ADMIN_FULL_NAME'] = 'مدیر سیستم';
$_SERVER['BOT_TOKEN'] = 'test-token';
$_SERVER['UMBRELLA_BASE_URL'] = '';
$_SERVER['DATE_TIME_API_URL'] = '';
$_SERVER['DATE_TIME_API_LICENSE'] = '';

require_once dirname(__DIR__) . '/Core/Support/Helper.php';
require_once dirname(__DIR__) . '/Bot/Menu.php';

final class BotConfig {
    public static function getChannelUrl(): string { return 'https://t.me/UmbrellaVPN_Channel'; }
    public static function getTelegramChannelId(): string { return ''; }
    public static function getSupportUrl(): string { return 'https://t.me/UmbrellaSupport'; }
    public static function showEmergency(): bool { return false; }
    public static function getPlanPrice(string $Plan): float { return 100000.0; }
    public static function robotVersion(): string { return '1.0.4'; }
    public static function getCustomMinDays(): int { return 1; }
    public static function getCustomMaxDays(): int { return 365; }
    public static function markNowruzClaimed(int $Uid = 0, string $Uuid = '', ?string $Season = null): void {}
}

final class Repository {
    public static array $Settings = [];
    public static array $Users = [];
    public static array $Updates = [];
    public static array $Session = [];
    public static array $Tickets = [];
    public static array $TicketMessages = [];
    public static array $Logs = [];
    public static array $Blocked = [];
    public static array $DueRenewRows = [];
    public static array $TopRecharge = [];
    public static array $SubLogs = [];

    public static function getSetting(string $K, mixed $Default = ''): mixed { return self::$Settings[$K] ?? $Default; }
    public static function setSetting(string $K, string $V): void { self::$Settings[$K] = $V; }
    public static function createUserIfMissing(int $Id): void {
        if (!isset(self::$Users[$Id])) {
            self::$Users[$Id] = ['Telegram_ID' => $Id, 'Chat_ID' => $Id, 'Balance' => 0.0, 'Is_Blocked' => 0];
        }
    }
    public static function getUser(int $Id): array { return self::$Users[$Id] ?? []; }
    public static function updateUser(int $Id, array $Fields): void {
        self::$Updates[] = [$Id, $Fields];
        self::$Users[$Id] = array_replace(self::$Users[$Id] ?? ['Telegram_ID' => $Id], $Fields);
    }
    public static function touchUserTime(int $Id, string $Col): void {}
    public static function findUserByPhone(string $P, int $Exclude = 0): ?array { return null; }
    public static function findUserByIdentifier(string $Id): ?array { return null; }
    public static function getUserByClientId(string $Uuid): ?array { return null; }
    public static function getUserSession(int $Id): array { return self::$Session; }
    public static function updateUserSession(int $Id, array $Fields): void { self::$Session = array_replace(self::$Session, $Fields); }
    public static function getBalance(int $Id): float { return (float)(self::$Users[$Id]['Balance'] ?? 500000); }
    public static function addMoney(int $Id, float $Amount, string $Note = '', string $Source = ''): void {
        self::$Users[$Id]['Balance'] = self::getBalance($Id) + $Amount;
    }
    public static function removeMoney(int $Id, float $Amount, string $Note = '', string $Source = ''): bool {
        $Bal = self::getBalance($Id);
        if ($Bal < $Amount) return false;
        self::$Users[$Id]['Balance'] = $Bal - $Amount;
        return true;
    }
    public static function setBlocked(int $Id, bool $Block): void {
        if (isset(self::$Users[$Id])) self::$Users[$Id]['Is_Blocked'] = $Block ? 1 : 0;
    }
    public static function getBlockedUsers(int $Limit = 50, int $Offset = 0): array { return self::$Blocked; }
    public static function getTicket(int $Id): ?array { return self::$Tickets[$Id] ?? null; }
    public static function getTicketMessages(int $Id): array { return self::$TicketMessages[$Id] ?? []; }
    public static function createTicket(int $Uid, string $Subj, string $Cat, string $Prio): int {
        $Id = count(self::$Tickets) + 1;
        self::$Tickets[$Id] = ['ID' => $Id, 'User_ID' => $Uid, 'Subject' => $Subj, 'Category' => $Cat, 'Priority' => $Prio, 'Status' => 'open'];
        return $Id;
    }
    public static function addTicketMessage(int $Tid, int $Uid, string $Type, string $Msg, ?string $File = null, ?string $Media = null): void {
        self::$TicketMessages[$Tid][] = ['Sender_Type' => $Type, 'Message' => $Msg, 'Media_JSON' => $Media];
    }
    public static function addNotification(int $Uid, string $Type, string $Title, string $Body): void {}
    public static function seedUsageSnapshot(int $Uid): void {}
    public static function addSubscriptionLog(...$Args): void { self::$SubLogs[] = $Args; }
    public static function countSubscriptionLogs(int $Uid): int { return count(self::$SubLogs); }
    public static function getSubscriptionLogs(int $Uid, int $Page = 1, int $PerPage = 5): array { return self::$SubLogs; }
    public static function getSmsTemplate(string $Code): ?string { return null; }
    public static function schedule(string $Kind, int $Uid, int $Ts): void {}
    public static function logAdminAction(...$Args): void { self::$Logs[] = $Args; }
    public static function claimDailyNotice(string $Kind, string|int $Target): bool { return true; }
    public static function getPendingGatewayOrder(string $Authority): ?array {
        return ['Authority' => $Authority, 'User_ID' => 777001, 'Amount' => 100000, 'Plan_Key' => '1', 'Status' => 'pending'];
    }
    public static function globalStatistics(): array {
        return [
            'total_users' => 2, 'active_users' => 2,
            'revenue_today' => 100000, 'revenue_today_count' => 1, 'revenue_week' => 100000,
            'revenue_month' => 100000, 'revenue_month_count' => 1, 'revenue_total' => 100000,
            'total_recharge' => 100000, 'total_balance' => 50000, 'avg_balance' => 50000,
            'users_with_balance' => 1, 'total_spent' => 100000, 'total_transactions' => 1,
            'server_quota' => 100, 'server_used' => 10, 'active_subscriptions' => 1,
        ];
    }
}

final class Database {
    public static array $Devices = [];
    public static array $Activities = [];
    public static array $DueRenewRows = [];
    public static array $TopRecharge = [];
    public static function getInstance(): self { return new self(); }
    public function scalar(string $Q, array $P = [], mixed $Default = 0): mixed {
        if (str_contains($Q, 'FROM `App_Devices`')) return count(self::$Devices);
        if (str_contains($Q, 'FROM `Users`')) return count(Repository::$Users);
        return $Default;
    }
    public function fetch(string $Q, array $P = []): ?array {
        if (str_contains($Q, 'FROM `App_Sessions`')) {
            return ['User_UUID' => 'uuid-777001', 'Device_ID' => 'dev-1', 'Telegram_ID' => 777001];
        }
        if (str_contains($Q, 'FROM `App_Devices`')) {
            foreach (self::$Devices as $D) {
                if (($P[0] ?? null) === ($D['ID'] ?? null) || ($P[0] ?? null) === ($D['Device_ID'] ?? null) || ($P[0] ?? null) === ($D['Telegram_ID'] ?? null)) return $D;
            }
            return self::$Devices[0] ?? null;
        }
        return null;
    }
    public function fetchOne(string $Q, array $P = []): ?array { return $this->fetch($Q, $P); }
    public function fetchAll(string $Q, array $P = []): array {
        if (str_contains($Q, 'Auto_Renew_Plan')) return self::$DueRenewRows;
        if (str_contains($Q, 'Total_Recharge')) return self::$TopRecharge;
        if (str_contains($Q, 'FROM `App_Devices`')) {
            if ((str_contains($Q, '`Telegram_ID` = ?') || str_contains($Q, 'Telegram_ID = ?')) && isset($P[0])) {
                return array_values(array_filter(self::$Devices, static fn(array $D): bool => (int)($D['Telegram_ID'] ?? 0) === (int)$P[0]));
            }
            return self::$Devices;
        }
        if (str_contains($Q, 'FROM `App_User_Activity`')) return self::$Activities;
        if (str_contains($Q, 'FROM `Users`')) return array_values(Repository::$Users);
        return [];
    }
    public function execute(string $Q, array $P = []): object {
        return new class { public function rowCount(): int { return 1; } };
    }
    public function transaction(callable $Cb): mixed { return $Cb($this); }
}

loadClassFrom('Bot/Context.php', 'final readonly class Context {');

final class TelegramClient {
    public static array $Sent = [];
    public static string $LastText = '';
    public static array $LastDocument = [];
    public static function inlineKeyboard(array $Rows): array { return ['inline_keyboard' => $Rows]; }
    public static function sendChatAction(int $ChatId): void {}
    public static function answerCallbackQuery(?string $Id, string $Text = '', bool $Alert = false): void {}
    public static function channelMemberStatus(int $Uid, string $Name, string $Id): string { return 'member'; }
    private static function record(int $ChatId, string $Text): array {
        $Rendered = Helper::digitsToPersian(Helper::stripZwnj($Text));
        self::$LastText = $Rendered;
        self::$Sent[] = ['chat_id' => $ChatId, 'raw' => $Text, 'rendered' => $Rendered];
        return ['ok' => true];
    }
    public static function sendMessage(int $ChatId, string $Text, array $Markup = []): array { return self::record($ChatId, $Text); }
    public static function sendSystemMessage(int $ChatId, string $Text, array $Markup = []): array { return self::record($ChatId, $Text); }
    public static function editMessageText(int $ChatId, int $MsgId, string $Text, array $Markup = []): array { return self::record($ChatId, $Text); }
    public static function editOrSendMessage(int $ChatId, ?int $MsgId, string $Text, array $Markup = []): void { self::record($ChatId, $Text); }
    public static function sendReadableMessage(int $ChatId, ?int $MsgId, string $Text, array $Markup = []): bool { self::record($ChatId, $Text); return true; }
    public static function sendDocument(int $ChatId, string $Path, string $Caption = '', array $Markup = []): array {
        self::$LastDocument = ['chat_id' => $ChatId, 'path' => $Path, 'caption' => $Caption, 'content' => is_file($Path) ? (string)file_get_contents($Path) : ''];
        return ['ok' => true];
    }
}

final class Common {
    public static function greet(Context $C, string $Title): string { return $Title . "\n"; }
    public static function isRobotOn(): bool { return true; }
    public static function backTo(string $L, string $C): array { return [Menu::button($L, $C)]; }
    public static function mainButton(): array { return Menu::userHome(); }
    public static function liveUser(array $U): array { return $U; }
    public static function syncSubscriptionFromServer(array $U, ?array $P = null): array { return $U; }
    public static function subscriptionFieldsFromServer(array $Row, array $Local = []): array { return []; }
    public static function recordSubscriptionTiming(string $Uuid, int $Start, int $Days, string $Day): void {}
    public static function resolveServerSubscriptionTiming(array $Srv, ?array $User = null): array { return ['expires_at' => (int)($Srv['expires_at'] ?? 0)]; }
}

final class ServerClient {
    public static array $Live = [];
    public static array $UpdatePayloads = [];
    public static ?array $GetOverride = null;
    public static function liveUsers(): array { return self::$Live; }
    public static function getUser(string $Uuid): array { return self::$GetOverride ?? ['StatusCode' => 200, 'Json' => ['uuid' => $Uuid, 'is_active' => true, 'enable' => true, 'usage_limit_GB' => 50, 'current_usage_GB' => 5]]; }
    public static function updateUser(string $Uuid, array $Data): array {
        self::$UpdatePayloads[] = [$Uuid, $Data];
        return ['StatusCode' => 200, 'Json' => ['uuid' => $Uuid] + $Data];
    }
    public static function addUser(array $Data): array { return ['StatusCode' => 200, 'Json' => array_merge($Data, ['uuid' => 'srv-uuid-1'])]; }
}

final class PanelClient {
    public static function get(string $Uuid): ?array { return ['uuid' => $Uuid, 'telegram_id' => 0]; }
    public static function findByPhone(string $Phone): ?array { return null; }
    public static function update(string $Uuid, array $D): ?array { return ['uuid' => $Uuid]; }
    public static function linkTelegramId(string $Uuid, int $Uid, array $Cur = []): ?array { return ['uuid' => $Uuid, 'telegram_id' => $Uid]; }
    public static function lastGetStatus(): int { return 200; }
}

final class IppanelClient {
    public static function send(int $Uid, string $Phone, string $Msg): bool { return true; }
    public static function sendOnce(int $Uid, string $Phone, string $Msg, string $Event = ''): bool { return true; }
    public static function subscriptionEvent(string $Kind, array $User): string { return $Kind; }
}

final class AppFilter {
    public static function accountPayload(array $A): array { return $A; }
}
final class AppBypass {}
final class AppSchema { public static function ensureInstalled(): void {} public static function deduplicateTrustedDevices(Database $D): void {} }
final class AppDeviceLimit {
    public static function maxDevices(int $Uid): int { return 2; }
    public static function trustedDevices(string $Phone, int $Uid): array { return []; }
}
final class AppTwoStep { public static function enabled(int $Uid): bool { return false; } public static function globalEnabled(): bool { return true; } }
final class AppAccountRevocation { public static function revoke(string $U): bool { return true; } }
final class AppSecret {}
final class AppBotLink { public static function resumePendingById(int $Uid, int $Cid, string $Name): void {} }
final class BotIdentity { public static function link(): string { return 'https://t.me/UmbrellaBot'; } }
final class ChannelMembership {}
final class TicketMedia {
    public static function decode(array $Msg): ?array { return null; }
    public static function extract(Context $C): ?array { return null; }
    public static function send(int $ChatId, array $M): bool { return true; }
}
final class Zarinpal {
    public static function validAuthority(string $A): bool { return $A !== ''; }
    public static function payLink(array $P): string { return 'https://zarinpal.test/pay'; }
}
final class DeviceDeletion {}
final class Scheduler { public static function purgeUserActivityIfDue(): void {} }
final class SystemNotifications {}
final class AppFlow {}
final class ReleaseCatalog {}

loadClassFrom('Bot/Admin.php', 'final class AdminFlow {');
loadClassFrom('Bot/User.php', 'final class UserFlow {');
loadClassFrom('Bot/Subscription.php', 'final class SubscriptionFlow {');
loadClassFrom('Core/App/App-Gateway.php', 'final class AppGateway {');
loadClassFrom('Core/Subscription/Auto-Renew.php', 'final class AutoRenew {');
loadClassFrom('Bot/Dispatcher.php', 'final class Dispatcher {');

// 1. Context::saveUser() updates username when present and clears it when removed from Telegram
$CtxWith = Context::fromUpdate(['message' => ['from' => ['id' => 777001, 'first_name' => 'Ali', 'username' => 'Ali_Real'], 'chat' => ['id' => 777001], 'text' => '/start']]);
$CtxWith->saveUser();
check((Repository::$Users[777001]['Username'] ?? null) === 'Ali_Real', 'Context::saveUser saves Telegram username');

$CtxRemoved = Context::fromUpdate(['message' => ['from' => ['id' => 777001, 'first_name' => 'Ali'], 'chat' => ['id' => 777001], 'text' => '/start']]);
$CtxRemoved->saveUser();
check(array_key_exists('Username', Repository::$Users[777001]) && Repository::$Users[777001]['Username'] === null, 'Context::saveUser clears Username to null when user deletes it on Telegram');

$CtxSynthetic = new Context([], 777001, 777001, 'Ali', false, null, null, null, null);
Repository::$Users[777001]['Username'] = 'Ali_Kept';
$CtxSynthetic->saveUser();
check((Repository::$Users[777001]['Username'] ?? null) === 'Ali_Kept', 'Synthetic Context with null Username does not overwrite stored Username');

// 2. UserFlow: profile(), registerNewUserFeedback(), onAutoChannelJoinedById(), accountSubscriptionHistory(), ticketUserSubmit(), ticketUserReplySend()
Repository::$Users[777001] = [
    'Telegram_ID' => 777001, 'Chat_ID' => 777001, 'Full_Name' => 'علی تست', 'First_Name' => 'Ali',
    'Username' => 'ali_tester', 'Phone' => '09123456789', 'Balance' => 250000,
    'Client_ID' => 'uuid-777001', 'Subscription' => '۱ ماهه', 'Expiration_Time_Stamp' => time() + 864000,
    'Total_Usage_GB' => 50, 'Used_Usage_GB' => 10, 'Client_Status' => '✅فعال', 'Server_Is_Active' => 1, 'Server_Enable' => 1,
    'Created_At' => '2026-10-01 10:00:00',
];
Repository::$Users[777002] = [
    'Telegram_ID' => 777002, 'Chat_ID' => 777002, 'Full_Name' => 'سارا بدون یوزرنیم', 'First_Name' => 'Sara',
    'Username' => '', 'Phone' => '09120007772', 'Balance' => 100000,
    'Client_ID' => 'uuid-777002', 'Subscription' => '۱ ماهه', 'Expiration_Time_Stamp' => time() + 864000,
    'Total_Usage_GB' => 50, 'Used_Usage_GB' => 5, 'Client_Status' => '✅فعال', 'Server_Is_Active' => 1, 'Server_Enable' => 1,
    'Created_At' => '2026-10-01 10:00:00',
];

$UserCtx1 = new Context([], 777001, 777001, 'Ali', true, null, 'cb1', 10, null, null, null, 'ali_tester');
TelegramClient::$Sent = [];
UserFlow::profile($UserCtx1);
$Out1 = end(TelegramClient::$Sent)['rendered'];
check(str_contains($Out1, '@ali_tester') && str_contains($Out1, '`777001`') && !str_contains($Out1, '۷۷۷۰۰۱'), 'profile displays @username and English Telegram ID');

$UserCtx2 = new Context([], 777002, 777002, 'Sara', true, null, 'cb2', 11, null, null, null, '');
TelegramClient::$Sent = [];
UserFlow::profile($UserCtx2);
$Out2 = end(TelegramClient::$Sent)['rendered'];
check(!str_contains($Out2, 'نام کاربری:') && str_contains($Out2, '`777002`') && !str_contains($Out2, '۷۷۷۰۰۲'), 'profile omits username line when absent and preserves English Telegram ID');

TelegramClient::$Sent = [];
$RegMethod = new ReflectionMethod(UserFlow::class, 'registerNewUserFeedback');
$RegMethod->invoke(null, $UserCtx1);
$RegWith = end(TelegramClient::$Sent)['rendered'];
check(str_contains($RegWith, '@ali_tester') && str_contains($RegWith, '`777001`') && !str_contains($RegWith, '۷۷۷۰۰۱'), 'new-user admin notice shows @username and English ID');

TelegramClient::$Sent = [];
$RegMethod->invoke(null, $UserCtx2);
$RegWithout = end(TelegramClient::$Sent)['rendered'];
check(!str_contains($RegWithout, 'نام کاربری:') && str_contains($RegWithout, '`777002`') && !str_contains($RegWithout, '۷۷۷۰۰۲'), 'new-user admin notice omits username line when absent and keeps English ID');

TelegramClient::$Sent = [];
UserFlow::onAutoChannelJoinedById(777001, 777001, 'علی تست');
$JoinWith = end(TelegramClient::$Sent)['rendered'];
check(str_contains($JoinWith, '@ali_tester') && str_contains($JoinWith, '`777001`') && !str_contains($JoinWith, '۷۷۷۰۰۱'), 'auto-channel join admin notice shows @username and English ID');

Repository::$SubLogs = [['Created_At' => '2026-11-28 12:00:00', 'Action' => 'admin_update', 'Source' => 'admin', 'Actor_ID' => 998877, 'Days' => 30, 'Plan_Name' => '۱ ماهه', 'Usage_GB' => 50]];
TelegramClient::$Sent = [];
UserFlow::subscriptionHistory($UserCtx1);
$HistOut = end(TelegramClient::$Sent)['rendered'];
check(str_contains($HistOut, '`998877`') && !str_contains($HistOut, '۹۹۸۸۷۷'), 'subscription history preserves English admin ID');

Repository::$Session = ['Ticket_Subject' => 'مشکل اتصال', 'Ticket_Description' => 'توضیحات تست', 'Ticket_Category' => 'tech', 'Ticket_Priority' => 'high'];
TelegramClient::$Sent = [];
UserFlow::ticketMediaInput($UserCtx1);
$TicketAdminMsg = TelegramClient::$Sent[0]['rendered'];
check(str_contains($TicketAdminMsg, '@ali_tester') && str_contains($TicketAdminMsg, '`777001`'), 'ticket submission admin alert displays @username and English ID');

TelegramClient::$Sent = [];
Repository::$Tickets[2] = ['ID' => 2, 'User_ID' => 777002, 'Subject' => 'تیکت بدون یوزرنیم', 'Category' => 'other', 'Priority' => 'low', 'Status' => 'open'];
Repository::$Session = ['Temp_Ticket_ID' => 2];
UserFlow::ticketUserReplySend($UserCtx2, 'پاسخ بدون یوزرنیم');
$ReplyAdminMsg = TelegramClient::$Sent[0]['rendered'];
check(!str_contains($ReplyAdminMsg, 'نام کاربری:') && str_contains($ReplyAdminMsg, '`777002`'), 'ticket reply admin alert omits missing username and displays English ID');

// 3. SubscriptionFlow notices
$SubAct = new ReflectionMethod(SubscriptionFlow::class, 'activateSubscription');
TelegramClient::$Sent = [];
$SubAct->invoke(null, $UserCtx1, ['uuid' => 'uuid-777001', 'telegram_id' => 777001], '۱ ماهه', 50, 30);
$SubAdminMsg = TelegramClient::$Sent[1]['rendered'];
check(str_contains($SubAdminMsg, '@ali_tester') && str_contains($SubAdminMsg, '`777001`') && !str_contains($SubAdminMsg, '۷۷۷۰۰۱'), 'subscription activation admin notice renders @username and English ID');

TelegramClient::$Sent = [];
Repository::$Session = ['Pending_Payment' => '1|100000|auth-cancel-1'];
SubscriptionFlow::handleGatewayCallback(777001, 'NOK', 'auth-cancel-1');
$CancelAdminMsg = TelegramClient::$Sent[1]['rendered'];
check(str_contains($CancelAdminMsg, '@ali_tester') && str_contains($CancelAdminMsg, '`777001`') && !str_contains($CancelAdminMsg, '۷۷۷۰۰۱'), 'cancelled gateway admin notice renders @username and English ID');

// 4. AppGateway notices: notifyTelegramAppClaim & notifyAdminNewAppSignup
$ClaimMethod = new ReflectionMethod(AppGateway::class, 'notifyTelegramAppClaim');
TelegramClient::$Sent = [];
$ClaimMethod->invoke(null, 777001, 'uuid-777001', 'nowruz', 'هدیه نوروزی', 5, 13, 5.0, time(), time() + 86400, 'dev-1');
$ClaimAdminMsg = end(TelegramClient::$Sent)['rendered'];
check(str_contains($ClaimAdminMsg, '@ali_tester') && str_contains($ClaimAdminMsg, '`777001`') && !str_contains($ClaimAdminMsg, '۷۷۷۰۰۱'), 'notifyTelegramAppClaim admin notice shows @username and English ID');

$NewAppMethod = new ReflectionMethod(AppGateway::class, 'notifyAdminNewAppSignup');
TelegramClient::$Sent = [];
$NewAppMethod->invoke(null, ['uuid' => 'uuid-777001', 'usage_limit_GB' => 3, 'package_days' => 1], '09123456789', 'علی تست', 777001, ['platform' => 'Android', 'app_version' => '1.0.4', 'ip' => '1.2.3.4']);
$NewAppMsg = end(TelegramClient::$Sent)['rendered'];
check(str_contains($NewAppMsg, '@ali_tester') && str_contains($NewAppMsg, '<code>777001</code>') && !str_contains($NewAppMsg, '۷۷۷۰۰۱'), 'notifyAdminNewAppSignup shows @username and English ID');

TelegramClient::$Sent = [];
$NewAppMethod->invoke(null, ['uuid' => 'uuid-777002', 'usage_limit_GB' => 3, 'package_days' => 1], '09120007772', 'سارا بدون یوزرنیم', 777002, ['platform' => 'Android', 'app_version' => '1.0.4', 'ip' => '1.2.3.5']);
$NewAppNoUname = end(TelegramClient::$Sent)['rendered'];
check(!str_contains($NewAppNoUname, 'نام کاربری:') && str_contains($NewAppNoUname, '<code>777002</code>') && !str_contains($NewAppNoUname, '۷۷۷۰۰۲'), 'notifyAdminNewAppSignup omits missing username and keeps English ID');

// Check Helper::digitsToPersian preserves numeric usernames like @ali_123 and all Telegram ID formats while localizing channel IDs and counters
$PreservedMsg = Helper::digitsToPersian("🆔آیدی: `777001`\n🆔شناسه تلگرام: <code>777002</code>\n🏷نام کاربری: @ali_123\n📢کانال: `-1001234567890`\n📤ارسال موفق: 5 نفر");
check(str_contains($PreservedMsg, '`777001`') && str_contains($PreservedMsg, '<code>777002</code>') && str_contains($PreservedMsg, '@ali_123'), 'Helper::digitsToPersian keeps numeric Telegram IDs and numeric usernames in English');
check(str_contains($PreservedMsg, '`-1001234567890`') === false && str_contains($PreservedMsg, '۵ نفر'), 'Helper::digitsToPersian still localizes negative channel IDs and Persian counters');

// 5. AutoRenew admin notice + current_usage_GB=0 reset on panel renewal
Database::$DueRenewRows = [['Telegram_ID' => 777001, 'Auto_Renew_Plan' => '1', 'Balance' => 500000]];
Repository::$Users[777001]['Expiration_Time_Stamp'] = time() + 3600;
TelegramClient::$Sent = [];
Repository::$SubLogs = [];
ServerClient::$UpdatePayloads = [];
AutoRenew::processDue(3);
$AutoAdminMsg = end(TelegramClient::$Sent)['rendered'];
check(str_contains($AutoAdminMsg, '@ali_tester') && str_contains($AutoAdminMsg, '`777001`') && !str_contains($AutoAdminMsg, '۷۷۷۰۰۱'), 'AutoRenew admin notice displays @username and English ID');
check(count(Repository::$SubLogs) === 1 && Repository::$SubLogs[0][0] === 777001 && Repository::$SubLogs[0][1] === 'renew' && Repository::$SubLogs[0][6] === 'auto_renew', 'AutoRenew::processDue records renew subscription log with auto_renew source');
check(count(ServerClient::$UpdatePayloads) >= 1 && (ServerClient::$UpdatePayloads[0][1]['current_usage_GB'] ?? -1) === 0, 'AutoRenew::processDue sends current_usage_GB=0 to reset prior panel usage');

// 5b. SubscriptionFlow::renewSubscription resets current_usage_GB=0 & UserFlow::hasActiveMenuSubscription rejects spaced inactive states
ServerClient::$UpdatePayloads = [];
$RenewMethod = new ReflectionMethod(SubscriptionFlow::class, 'renewSubscription');
$RenewSucceeded = false;
$RenewMethod->invokeArgs(null, [$UserCtx1, '۱ ماهه', 100, 30, 'uuid-777001', 'paid', 0.0, &$RenewSucceeded]);
check($RenewSucceeded === true && count(ServerClient::$UpdatePayloads) === 1 && (ServerClient::$UpdatePayloads[0][1]['current_usage_GB'] ?? -1) === 0, 'SubscriptionFlow::renewSubscription sends current_usage_GB=0 to reset panel usage');

foreach (['🚫غیر فعال', 'غیر فعال', '🚫غیرفعال', 'غیرفعال'] as $InactiveStatus) {
    check(UserFlow::hasActiveMenuSubscription([
        'Client_ID' => 'uuid-inact',
        'Subscription' => '۱ ماهه',
        'Expiration_Time_Stamp' => time() + 86400,
        'Client_Status' => $InactiveStatus,
    ]) === false, "hasActiveMenuSubscription returns false for status: {$InactiveStatus}");
}

// 5c. AdminFlow::processUpdatePair parses server last_online in Asia/Tehran with bounded [-300, 300]s online check
$TehranTz = new DateTimeZone('Asia/Tehran');
$ExpectedLastOnline = (new DateTimeImmutable('2026-11-22 15:30:00', $TehranTz))->getTimestamp();
check(Helper::parseServerTimeSafe('2026-11-22 15:30:00') === $ExpectedLastOnline, 'timezone-less panel timestamps retain the established Asia/Tehran interpretation');
check(Helper::parseServerTimeSafe('2026-11-22T12:00:00Z') === $ExpectedLastOnline, 'UTC last_online timestamps are converted by their explicit Z offset');
check(Helper::parseServerTimeSafe('2026-11-22T15:30:00+03:30') === $ExpectedLastOnline, 'RFC3339 Tehran-offset last_online timestamps preserve their instant');
check(Helper::parseServerTimeSafe('0001-01-01 00:00:00') === 0, 'panel zero-date last_online is ignored');
$AdminPairCtx = new Context([], 99, 99, 'Admin', true, null, 'cb-pair', 19, null);
$PairMethod = new ReflectionMethod(AdminFlow::class, 'processUpdatePair');
$MakePairPayload = static fn(int $Stamp): array => [
    'StatusCode' => 200,
    'Json' => [
        'uuid' => 'uuid-777001',
        'telegram_id' => 777001,
        'name' => 'علی تست',
        'usage_limit_GB' => 50,
        'current_usage_GB' => 5,
        'package_days' => 30,
        'start_date' => date('Y-m-d'),
        'is_active' => true,
        'enable' => true,
        'last_online' => (new DateTimeImmutable('@' . $Stamp))->setTimezone($TehranTz)->format('Y-m-d H:i:s'),
    ],
];

ServerClient::$GetOverride = $MakePairPayload(time() + 7200);
TelegramClient::$Sent = [];
$PairMethod->invoke(null, $AdminPairCtx, '777001', 'uuid-777001');
$FutureOut = implode("\n", array_column(TelegramClient::$Sent, 'rendered'));
check(!str_contains($FutureOut, '🟢آنلاین'), 'processUpdatePair rejects future/UTC-skewed last_online timestamp');

ServerClient::$GetOverride = $MakePairPayload(time() - 7200);
TelegramClient::$Sent = [];
$PairMethod->invoke(null, $AdminPairCtx, '777001', 'uuid-777001');
$StaleOut = implode("\n", array_column(TelegramClient::$Sent, 'rendered'));
check(!str_contains($StaleOut, '🟢آنلاین'), 'processUpdatePair rejects 2-hour-old last_online timestamp');

ServerClient::$GetOverride = $MakePairPayload(time() - 60);
TelegramClient::$Sent = [];
$PairMethod->invoke(null, $AdminPairCtx, '777001', 'uuid-777001');
$LiveOut = implode("\n", array_column(TelegramClient::$Sent, 'rendered'));
check(str_contains($LiveOut, '🟢آنلاین'), 'processUpdatePair detects recent Asia/Tehran last_online within 5 minutes');
$OffsetStamp = (new DateTimeImmutable('2024-03-05 18:25:30', new DateTimeZone('UTC')))->getTimestamp();
$OffsetPayload = $MakePairPayload($OffsetStamp);
$OffsetPayload['Json']['last_online'] = '2024-03-05T18:25:30Z';
ServerClient::$GetOverride = $OffsetPayload;
TelegramClient::$Sent = [];
$PairMethod->invoke(null, $AdminPairCtx, '777001', 'uuid-777001');
$OffsetOut = implode("\n", array_column(TelegramClient::$Sent, 'rendered'));
$OffsetTehran = (new DateTimeImmutable('@' . $OffsetStamp))->setTimezone($TehranTz);
$OffsetExpected = Helper::digitsToPersian(
    Helper::gregorianToJalali($OffsetTehran->format('Y-m-d')) . ' - '
    . Helper::formatTime($OffsetTehran->format('H:i:s'))
);
check(str_contains($OffsetOut, $OffsetExpected) && !str_contains($OffsetOut, '2024-03-05T18:25:30Z'), 'admin user details render offset-aware Tehran time instead of slicing the raw timestamp');
ServerClient::$GetOverride = null;

// 6. AdminFlow views: userMonitorList, userMonitorView, blockedList, deviceLimitUserView, financialReport, ticketAdminView
$AdminCtx = new Context([], 99, 99, 'Admin', true, null, 'cb-adm', 20, null);
Database::$Devices = [
    ['ID' => 1, 'Device_ID' => 'dev-1', 'Device_Name' => 'Phone1', 'Platform' => 'Android', 'Phone' => '09123456789', 'Telegram_ID' => 777001, 'User_UUID' => 'uuid-777001', 'Is_Trusted' => 1, 'Last_Seen_At' => '2026-11-28 12:00:00', 'Owner_Name' => 'علی تست', 'Owner_Username' => 'ali_tester', 'Matched_Tg_ID' => 777001, 'Owner_Row_ID' => 1, 'Owner_Is_Blocked' => 0, 'Owner_Client_ID' => 'uuid-777001', 'Owner_Client_Status' => '✅فعال', 'Owner_Subscription' => '۱ ماهه', 'Owner_Expiration_Time_Stamp' => time() + 86400, 'Owner_Total_Usage_GB' => 50, 'Owner_Used_Usage_GB' => 10, 'Owner_Server_Is_Active' => 1, 'Owner_Server_Enable' => 1],
    ['ID' => 2, 'Device_ID' => 'dev-2', 'Device_Name' => 'Phone2', 'Platform' => 'Windows', 'Phone' => '09120007772', 'Telegram_ID' => 777002, 'User_UUID' => 'uuid-777002', 'Is_Trusted' => 1, 'Last_Seen_At' => '2026-11-28 12:00:00', 'Owner_Name' => 'سارا بدون یوزرنیم', 'Owner_Username' => '', 'Matched_Tg_ID' => 777002, 'Owner_Row_ID' => 2, 'Owner_Is_Blocked' => 0, 'Owner_Client_ID' => 'uuid-777002', 'Owner_Client_Status' => '✅فعال', 'Owner_Subscription' => '۱ ماهه', 'Owner_Expiration_Time_Stamp' => time() + 86400, 'Owner_Total_Usage_GB' => 50, 'Owner_Used_Usage_GB' => 5, 'Owner_Server_Is_Active' => 1, 'Owner_Server_Enable' => 1],
];
TelegramClient::$Sent = [];
AdminFlow::userMonitorList($AdminCtx, 0);
$MonList = end(TelegramClient::$Sent)['rendered'];
check(str_contains($MonList, '<code>777001</code>') && str_contains($MonList, '<code>777002</code>') && str_contains($MonList, '@ali_tester') && substr_count($MonList, 'نام کاربری:') === 1, 'userMonitorList renders English IDs and conditional @username');

TelegramClient::$Sent = [];
AdminFlow::userMonitorView($AdminCtx, 't:777001', 0);
$MonViewWith = end(TelegramClient::$Sent)['rendered'];
check(str_contains($MonViewWith, '<code>777001</code>') && str_contains($MonViewWith, '@ali_tester'), 'userMonitorView renders English ID and @username');

TelegramClient::$Sent = [];
AdminFlow::userMonitorView($AdminCtx, 't:777002', 0);
$MonViewWithout = end(TelegramClient::$Sent)['rendered'];
check(str_contains($MonViewWithout, '<code>777002</code>') && !str_contains($MonViewWithout, 'نام کاربری:'), 'userMonitorView omits username line when absent');

Repository::$Blocked = [
    ['Telegram_ID' => 777001, 'Full_Name' => 'علی تست', 'First_Name' => 'Ali', 'Username' => 'ali_tester'],
    ['Telegram_ID' => 777002, 'Full_Name' => 'سارا بدون یوزرنیم', 'First_Name' => 'Sara', 'Username' => ''],
];
TelegramClient::$Sent = [];
AdminFlow::blockedList($AdminCtx, 0);
$BlkOut = end(TelegramClient::$Sent)['rendered'];
check(str_contains($BlkOut, '`777001`') && str_contains($BlkOut, '(@ali_tester)') && str_contains($BlkOut, '`777002`') && !str_contains($BlkOut, '777002` (@'), 'blockedList renders English IDs and conditional @username');

TelegramClient::$Sent = [];
AdminFlow::ticketAdminView($AdminCtx, 1, 0);
$TView = end(TelegramClient::$Sent)['rendered'];
check(str_contains($TView, '<code>777001</code>') && str_contains($TView, '@ali_tester'), 'ticketAdminView renders user English ID and @username');

Database::$TopRecharge = [
    ['Telegram_ID' => 777001, 'First_Name' => 'Ali', 'Full_Name' => 'علی تست', 'Username' => 'ali_tester', 'Total_Recharge' => 100000],
    ['Telegram_ID' => 777002, 'First_Name' => 'Sara', 'Full_Name' => 'سارا بدون یوزرنیم', 'Username' => '', 'Total_Recharge' => 50000],
];
TelegramClient::$Sent = [];
AdminFlow::financialReport($AdminCtx);
$FinOut = end(TelegramClient::$Sent)['rendered'];
check(str_contains($FinOut, '@ali_tester') && substr_count($FinOut, '(@') === 1, 'financialReport top-5 renders @username only when present');

// 7. Dispatcher profanity auto-ban admin notice preserves English ID and conditional @username
$RouteMethod = new ReflectionMethod(Dispatcher::class, 'routeMessage');
TelegramClient::$Sent = [];
$ProfaneWithUname = new Context([], 777001, 777001, 'Ali', false, null, null, 30, 'بی شرف', null, null, 'ali_tester');
$RouteMethod->invoke(null, $ProfaneWithUname);
$BanMsgWith = TelegramClient::$Sent[0]['rendered'];
check(str_contains($BanMsgWith, '`777001 | @ali_tester`') && !str_contains($BanMsgWith, '۷۷۷۰۰۱'), 'Dispatcher auto-ban admin notice shows English ID and @username');

TelegramClient::$Sent = [];
$ProfaneNoUname = new Context([], 777002, 777002, 'Sara', false, null, null, 31, 'بی شرف', null, null, '');
$RouteMethod->invoke(null, $ProfaneNoUname);
$BanMsgWithout = TelegramClient::$Sent[0]['rendered'];
check(str_contains($BanMsgWithout, '(`777002`)') && !str_contains($BanMsgWithout, '| @') && !str_contains($BanMsgWithout, '۷۷۷۰۰۲'), 'Dispatcher auto-ban admin notice keeps English ID when username is absent');

// 8. Zero ZWNJ invariant across modified bot and core files
foreach ([
    'Core/Support/Helper.php',
    'Core/Storage/Repository.php',
    'Core/App/App-Gateway.php',
    'Core/Subscription/Auto-Renew.php',
    'Bot/Context.php',
    'Bot/Admin.php',
    'Bot/User.php',
    'Bot/Subscription.php',
    'Bot/Dispatcher.php',
    'Bot/Scheduler.php',
] as $Rel) {
    $Content = (string)file_get_contents(dirname(__DIR__) . '/' . $Rel);
    check(!str_contains($Content, "\u{200C}"), "Zero ZWNJ in {$Rel}");
}

echo "OK telegram_id_username_and_active_html_test ({$Checks} assertions)\n";
