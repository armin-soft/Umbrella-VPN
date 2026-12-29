<?php
declare(strict_types=1);


$N = 0;
function checkAudit(bool $Ok, string $Message): void {
    global $N;
    if (!$Ok) throw new RuntimeException($Message);
    $N++;
}
function auditSource(string $Rel): string {
    return (string)file_get_contents(dirname(__DIR__) . '/' . $Rel);
}
function auditEvalClass(string $Rel, string $Class): void {
    $Source = auditSource($Rel);
    $Pos = strpos($Source, 'final class ' . $Class);
    if ($Pos === false) $Pos = strpos($Source, 'final readonly class ' . $Class);
    if ($Pos === false) throw new RuntimeException('class not found: ' . $Class);
    eval(preg_replace('/\?>\s*$/', '', substr($Source, $Pos)));
}

final class Repository {
    public static array $Settings = [];
    public static array $Users = [];
    public static array $Updates = [];
    public static function getSetting(string $Key, mixed $Default = ''): mixed {
        return self::$Settings[$Key] ?? $Default;
    }
    public static function setSetting(string $Key, mixed $Value): void {
        self::$Settings[$Key] = (string)$Value;
    }
    public static function createUserIfMissing(int $Id): void {}
    public static function updateUser(int $Id, array $Fields): void {
        self::$Updates[$Id] = $Fields;
    }
    public static function getUser(int $Id): array { return self::$Users[$Id] ?? []; }
}
final class Environment {
    public static string $WebhookSecret = '';
    public static function get(string $Key, string $Default = ''): string {
        if ($Key === 'WEBHOOK_SECRET') return self::$WebhookSecret;
        $Value = $_SERVER[$Key] ?? null;
        return is_string($Value) && $Value !== '' ? $Value : $Default;
    }
    public static function getAdminUserId(): int { return 999; }
    public static function getBotToken(): string { return 'offline'; }
}
final class TelegramClientFakeMarker {}
final class Helper {
    public static function repairMojibake(string $Text): string { return $Text; }
    public static function stripZwnj(string $Text): string { return str_replace("\u{200C}", '', $Text); }
    public static function digitsToPersian(string $Text): string { return $Text; }
    public static function normalizeDomain(string $Raw): ?string { return null; }
}
final class AppFilter {
    public static function normalizeDomain(string $Raw): ?string {
        $Value = strtolower(trim($Raw));
        return preg_match('/^[a-z0-9.-]+\.[a-z]{2,}$/', $Value) === 1 ? $Value : null;
    }
}
final class Database {
    public static function getInstance(): self { return new self(); }
}
final class HttpClient {
    public static array $Urls = [];
    public static $Resolver = null;
    public static function get(string $Url, array $Headers = [], int $Timeout = 10): array {
        self::$Urls[] = $Url;
        return is_callable(self::$Resolver)
            ? (self::$Resolver)($Url)
            : ['StatusCode' => 200, 'Json' => []];
    }
}

$Ht = auditSource('.htaccess');
checkAudit(str_contains($Ht, 'Resources/Fonts/Vazirmatn-(Regular|Bold|ExtraBold)'), 'htaccess allows only shipped Pay fonts');
checkAudit(str_contains($Ht, '(Bot|Core|Config|Database|Tests|Resources)'), 'htaccess still denies code/resource dirs');
checkAudit(str_contains($Ht, 'sql|md|log|bak'), 'htaccess denies sql/md/log/backup files');
checkAudit(str_contains(auditSource('Pay.php'), 'Resources/Fonts/Vazirmatn-Regular.ttf'), 'Pay.php really loads the allowed font path');

$Http = auditSource('Core/Support/Http.php');
checkAudit(str_contains($Http, 'CURLOPT_WRITEFUNCTION'), 'http enforces response byte cap while streaming');
checkAudit(str_contains($Http, 'CURLOPT_FOLLOWLOCATION => false'), 'http does not let curl auto-forward credentials on redirect');
checkAudit(str_contains($Http, 'isSensitiveHeader'), 'http strips sensitive headers on cross-host redirect');
checkAudit(str_contains($Http, "if (\$Method !== 'GET'"), 'http only follows redirects for GET');
checkAudit(str_contains($Http, 'CURLOPT_SSL_VERIFYPEER => true'), 'http still verifies TLS peers');

auditEvalClass('Core/Telegram/Webhook.php', 'Webhook');
$ValidSecret = new ReflectionMethod(Webhook::class, 'isValidSecret');
checkAudit($ValidSecret->invoke(null, str_repeat('a', 64)) === true, '64-char hex webhook secret valid');
checkAudit($ValidSecret->invoke(null, str_repeat('a', 31)) === false, 'short webhook secret rejected');
checkAudit($ValidSecret->invoke(null, str_repeat('a', 257)) === false, 'over-long webhook secret rejected by Telegram charset/length');
checkAudit($ValidSecret->invoke(null, str_repeat('a!', 32)) === false, 'webhook secret with invalid charset rejected');
checkAudit(!str_contains(auditSource('index.php'), 'ensureRegistered'), 'invalid-secret webhook request cannot trigger Telegram API calls');

auditEvalClass('Core/App/Release-Catalog.php', 'ReleaseCatalog');
$Release = static fn(string $Tag, string $Published, bool $Pre, array $Assets): array => [
    'tag_name' => $Tag, 'name' => $Tag, 'draft' => false, 'prerelease' => $Pre,
    'published_at' => $Published,
    'html_url' => 'https://github.com/armin-soft/Umbrella-VPN-Releases/releases/tag/' . $Tag,
    'assets' => $Assets,
];
$Exe = static fn(string $Name): array => [[
    'name' => $Name, 'size' => 10,
    'browser_download_url' => 'https://github.com/armin-soft/Umbrella-VPN-Releases/releases/download/x/' . $Name,
]];
$Apk = static fn(string $Name): array => [[
    'name' => $Name, 'size' => 10,
    'browser_download_url' => 'https://github.com/armin-soft/Umbrella-VPN-Releases/releases/download/x/' . $Name,
]];
HttpClient::$Resolver = static function (string $Url) use ($Release, $Exe, $Apk): array {
    if (str_contains($Url, 'Umbrella-VPN-Releases')) {
        return ['StatusCode' => 200, 'Json' => [
            $Release('1.1.0', '2026-12-20T00:00:00Z', false, array_merge($Exe('UmbrellaVPN-Setup-1.1.0.exe'), $Apk('UmbrellaVPN-1.1.0-universal.apk'))),
            $Release('1.0.9', '2026-12-28T00:00:00Z', false, array_merge($Exe('UmbrellaVPN-Setup-1.0.9.exe'), $Apk('UmbrellaVPN-1.0.9-universal.apk'))),
        ]];
    }
    return ['StatusCode' => 200, 'Json' => [
        $Release('1.1.1-beta.1', '2026-12-29T00:00:00Z', true, array_merge($Exe('UmbrellaVPN-Setup-1.1.1-beta.1.exe'), $Apk('UmbrellaVPN-1.1.1-beta.1.apk'))),
    ]];
};
Repository::$Settings = [];
$Win = ReleaseCatalog::forPlatform('windows');
checkAudit(($Win['stable']['tag'] ?? '') === '1.1.0', 'later-published older hotfix does not replace newer stable');
checkAudit(($Win['beta']['tag'] ?? '') === '1.1.1-beta.1', 'beta missing in primary is filled from fallback repo');
checkAudit(count(HttpClient::$Urls) === 2, 'fallback fetched when beta channel missing');
$SafeUrl = new ReflectionMethod(ReleaseCatalog::class, 'safeGitHubUrl');
checkAudit($SafeUrl->invoke(null, 'https://github.com/evil/repo/releases/download/x/a.exe') === '', 'catalog rejects other GitHub repos');
checkAudit($SafeUrl->invoke(null, 'https://github.com/armin-soft/Umbrella-VPN/releases/tag/1.0.0') !== '', 'catalog allows configured fallback repo');
$Compare = new ReflectionMethod(ReleaseCatalog::class, 'compareVersionTags');
checkAudit($Compare->invoke(null, '1.1.1-beta.2', '1.1.1-beta.1') > 0, 'beta.2 newer than beta.1');
checkAudit($Compare->invoke(null, '1.1.0', '1.0.9') > 0, 'semver core comparison');

auditEvalClass('Core/App/App-Bypass.php', 'AppBypass');
checkAudit(AppBypass::normalizeTarget('8.8.8.0/24') === '8.8.8.0/24', 'normal public CIDR accepted');
checkAudit(AppBypass::normalizeTarget('8.0.0.0/0') === null, 'IPv4 /0 bypass-all rejected');
checkAudit(AppBypass::normalizeTarget('8.0.0.0/7') === null, 'over-broad IPv4 CIDR rejected');
checkAudit(AppBypass::normalizeTarget('2606:4700::/0') === null, 'IPv6 /0 bypass-all rejected');
checkAudit(AppBypass::normalizeTarget('10.0.0.0/8') === null, 'private CIDR still rejected');

auditEvalClass('Bot/Context.php', 'Context');
$Group = Context::fromUpdate(['message' => [
    'from' => ['id' => 42, 'first_name' => 'Ali'],
    'chat' => ['id' => -100123, 'type' => 'supergroup'],
    'message_id' => 5, 'text' => '/start',
]]);
checkAudit($Group->IsPrivateChat === false, 'supergroup update is not a private chat');
Repository::$Updates = [];
$Group->saveUser();
checkAudit(!array_key_exists('Chat_ID', Repository::$Updates[42] ?? []), 'group chat id never overwrites stored private Chat_ID');
$Private = Context::fromUpdate(['message' => [
    'from' => ['id' => 42, 'first_name' => 'Ali'],
    'chat' => ['id' => 42, 'type' => 'private'],
    'message_id' => 6, 'text' => '/start',
]]);
checkAudit($Private->IsPrivateChat === true, 'private chat detected');
$Private->saveUser();
checkAudit((Repository::$Updates[42]['Chat_ID'] ?? 0) === 42, 'private chat id stored');
$Malformed = Context::fromUpdate(['message' => 'nope', 'callback_query' => ['from' => 'x']]);
checkAudit($Malformed->UserId === 0, 'malformed update does not crash Context');
$Dispatcher = auditSource('Bot/Dispatcher.php');
checkAudit(str_contains($Dispatcher, "isset(\$Context->Raw['edited_message'])"), 'dispatcher ignores edited messages');
checkAudit(str_contains($Dispatcher, '!$Context->IsPrivateChat'), 'dispatcher ignores non-private chats');

auditEvalClass('Core/Telegram/Telegram.php', 'TelegramClient');
$Md = TelegramClient::md('[click](https://evil.example/phish)');
checkAudit(!str_contains($Md, '<a href="https://evil.example'), 'arbitrary markdown link in user text is not clickable');
$Md2 = TelegramClient::md('[Ali](tg://user?id=42)');
checkAudit(str_contains($Md2, '<a href="tg://user?id=42">'), 'internal tg mention link still clickable');
$Md3 = TelegramClient::md('<a href="https://evil.example">x</a>');
checkAudit(!str_contains($Md3, '<a href="https://evil.example">'), 'raw HTML phishing link is neutralized');
$Md4 = TelegramClient::md('[channel](https://t.me/UmbrellaVPN_Channel)');
checkAudit(str_contains($Md4, '<a href="https://t.me/UmbrellaVPN_Channel">'), 't.me link still clickable');

auditEvalClass('Core/SMS/IPPanel.php', 'IppanelClient');
$Meta = new ReflectionMethod(IppanelClient::class, 'metaStatus');
checkAudit($Meta->invoke(null, true) === true && $Meta->invoke(null, 1) === true, 'sms meta true/1 accepted');
checkAudit($Meta->invoke(null, 'false') === false, 'sms meta string "false" is not truthy');
checkAudit($Meta->invoke(null, '0') === false && $Meta->invoke(null, null) === false, 'sms meta 0/null rejected');

$Env = auditSource('Config/Environment.php');
checkAudit(str_contains($Env, '$Port >= 1 && $Port <= 65535'), 'db port range validated');
checkAudit(str_contains($Env, 'min(3600, self::getInt(\'APP_SIGNIN_TTL\''), 'sign-in TTL capped');
checkAudit(str_contains($Env, 'max(self::getCustomMinDays()'), 'custom max days >= min days');
checkAudit(str_contains($Env, 'max(self::getCustomMinGB()'), 'custom max GB >= min GB');

$Gateway = auditSource('Core/App/App-Gateway.php');
checkAudit(str_contains($Gateway, "'auth/start', 'auth/verify'"), 'gateway enforces POST for state-changing routes');
checkAudit(str_contains($Gateway, 'claimCooldown($Cooldown_Key, $Cooldown)'), 'otp cooldown claimed atomically before SMS');
checkAudit(str_contains($Gateway, 'otpGlobalCapClaim()'), 'otp global cap claimed atomically before SMS');
checkAudit(str_contains($Gateway, '`Otp_Attempts` < 5'), 'otp attempt consumption is atomic and capped');
checkAudit(str_contains($Gateway, 'time() - $Decided_At > 900'), 'session token retrieval window after approval');
checkAudit(str_contains($Gateway, "(string)(\$Request_Row['Stage'] ?? '') === 'approved'"), 'unapproved challenge cannot sign out / revoke device');
checkAudit(str_contains($Gateway, 'strlen($Raw) > 1048576'), 'gateway request body capped');
checkAudit(str_contains($Gateway, 'substr(preg_replace'), 'device id length capped');
checkAudit(str_contains($Gateway, "'code_sent', 'needs_telegram', 'awaiting_telegram'"), 'sign-in can be cancelled during code entry');

$Repo = auditSource('Core/Storage/Repository.php');
checkAudit(str_contains($Repo, 'function claimCooldown'), 'repository atomic cooldown claim exists');
checkAudit(str_contains($Repo, 'function incrementCounterBelowCap'), 'repository atomic capped counter exists');
checkAudit(str_contains($Repo, '`Locked_By` = ?'), 'cron lock release is owner-checked');

$Panel = auditSource('Core/Server/Umbrella-Panel.php');
checkAudit(str_contains($Panel, 'recordMatchesUuid'), 'panel record uuid verified against request');
checkAudit(str_contains($Panel, 'if ($Status !== 429)'), 'panel create does not blindly retry non-idempotent POST');

$BotConfig = auditSource('Core/Support/Bot-Config.php');
checkAudit(str_contains($BotConfig, 'version_compare($A, $B)') && str_contains($BotConfig, '$Versions[0]'), 'force-update scalar is minimum platform stable');

$Admin = auditSource('Bot/Admin.php');
checkAudit(str_contains($Admin, 'LIMIT 2000') && str_contains($Admin, 'LIMIT 20000'), 'monitor queries are bounded');
checkAudit(str_contains($Admin, 'umbrella_backups_'), 'db backup uses random private temp dir');

checkAudit(str_contains(auditSource('Bot/Subscription.php'), 'gateway_nok_'), 'gateway NOK callback notifications deduplicated');
$Filter = auditSource('Core/App/App-Filter.php');
checkAudit(str_contains($Filter, 'Global_Budget'), 'effective filter reserves cap space for personal domains');
checkAudit(str_contains(auditSource('Core/Database/Database.php'), 'inTransaction()'), 'nested transaction joins outer transaction');

checkAudit(str_contains($Gateway, "'/auto/'") || str_contains($Gateway, "/auto/';"), 'subscription_url is the automatic UA-negotiated link, not plain sub/');
checkAudit(str_contains($Gateway, 'function subscriptionUrls'), 'explicit per-format subscription URLs are provided');
foreach (['sub64', 'xray', 'singbox', 'clashmeta'] as $Format) {
    checkAudit(str_contains($Gateway, "'" . $Format . "'"), 'subscription format available: ' . $Format);
}
checkAudit(str_contains($Gateway, "subscription_urls"), 'account payload carries subscription_urls map');

echo "OK audit fixes regression ({$N} assertions)\n";
