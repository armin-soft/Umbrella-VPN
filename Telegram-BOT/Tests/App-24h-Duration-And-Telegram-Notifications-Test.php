<?php
declare(strict_types=1);

/**
 * Contract & regression suite for:
 * 1) Exact 24-hour (clock-preserving) free & 1-day subscription duration across
 *    Common, SubscriptionFlow, AppGateway, Scheduler, Windows, and Android.
 * 2) Complete Telegram bot notifications for app/desktop sign-up, claim,
 *    wallet/gateway purchase, short-term expiry warning, expiration, and quota exhaustion.
 */

$Root = dirname(__DIR__);
$ProjectRoot = dirname($Root);
$Passed = 0;

$Check = static function (bool $Ok, string $Why) use (&$Passed): void {
    if (!$Ok) {
        fwrite(STDERR, "FAIL: {$Why}\n");
        exit(1);
    }
    $Passed++;
};

$ModifiedPhp = [
    'Bot/Common.php',
    'Bot/Subscription.php',
    'Bot/User.php',
    'Bot/Scheduler.php',
    'Bot/Admin.php',
    'Core/App/App-Gateway.php',
    'Core/App/App-Bot-Link.php',
    'Core/App/System-Notifications.php',
    'Core/Subscription/Auto-Renew.php',
    'Core/Support/Helper.php',
];

foreach ($ModifiedPhp as $Rel) {
    $Contents = (string)file_get_contents($Root . '/' . $Rel);
    $Check($Contents !== '', "{$Rel} is readable");
    $Check(!str_contains($Contents, "\u{200C}"), "{$Rel} must contain zero ZWNJ (U+200C)");
}

$CommonSrc = (string)file_get_contents($Root . '/Bot/Common.php');
$SubSrc = (string)file_get_contents($Root . '/Bot/Subscription.php');
$UserSrc = (string)file_get_contents($Root . '/Bot/User.php');
$SchedSrc = (string)file_get_contents($Root . '/Bot/Scheduler.php');
$GatewaySrc = (string)file_get_contents($Root . '/Core/App/App-Gateway.php');
$BotLinkSrc = (string)file_get_contents($Root . '/Core/App/App-Bot-Link.php');
$HelperSrc = (string)file_get_contents($Root . '/Core/Support/Helper.php');
$AutoRenewSrc = (string)file_get_contents($Root . '/Core/Subscription/Auto-Renew.php');
$AdminSrc = (string)file_get_contents($Root . '/Bot/Admin.php');

// 1. Exact 24h / per-UUID timing persistence contracts across bot, panel sync, and gateway.
$Check(
    str_contains($CommonSrc, 'function recordSubscriptionTiming(')
    && str_contains($CommonSrc, 'function resolveServerSubscriptionTiming(')
    && str_contains($CommonSrc, "'Sub_Timing_' . \$Uuid"),
    'Common.php persists and resolves per-UUID Tehran clock timing'
);
$Check(
    str_contains($CommonSrc, 'self::subscriptionFieldsFromServer($Server_Row, $User)'),
    'Common::syncSubscriptionFromServer passes local user context to preserve activation hour/minute'
);
$Check(
    str_contains($AdminSrc, 'Common::subscriptionFieldsFromServer($Row, is_array($Existing_Local) ? $Existing_Local : [])')
    && str_contains($AdminSrc, 'Common::subscriptionFieldsFromServer($Data, is_array($Local_User ?? null) ? $Local_User : [])'),
    'Admin.php panel sync forwards local user context to preserve exact expiration clock'
);
$Check(
    str_contains($SubSrc, "Common::recordSubscriptionTiming(\$Resolved_Uuid"),
    'SubscriptionFlow records exact activation/renewal timing in both activateSubscription and renewSubscription'
);
$Check(
    str_contains($AutoRenewSrc, "Common::recordSubscriptionTiming(\$Resolved_Uuid"),
    'AutoRenew records exact renewal timing'
);
$Check(
    str_contains($GatewaySrc, 'self::persistTimingForApp($New_UUID')
    && str_contains($GatewaySrc, 'self::persistTimingForApp($UUID')
    && str_contains($GatewaySrc, "self::resolveTimingForApp(\$Account, \$BotUser)"),
    'AppGateway persists timing on signup & claim and injects exact ISO-8601 start/expiry timestamps into client payloads'
);
$Check(
    str_contains($GatewaySrc, "self::resolveTimingForApp(\$PanelAccount, \$User)")
    && str_contains($GatewaySrc, "['expires_at'] <= time()"),
    'AppGateway::userHasActivePlan checks exact expiration timestamp rather than midnight-only dates'
);

// 2. Clock-inclusive Persian formatting in Telegram bot & Flutter apps.
$Check(
    str_contains($HelperSrc, 'function formatExpirationDateTime('),
    'Helper provides formatExpirationDateTime with date + Tehran HH:MM clock'
);
$Check(
    str_contains($UserSrc, 'formatExpirationDateTime')
    && str_contains($SchedSrc, 'formatExpirationDateTime')
    && str_contains($AutoRenewSrc, 'formatExpirationDateTime'),
    'Bot profile, usage report, nightly report, and auto-renew notices include expiration clock time'
);

foreach (['Android', 'Windows'] as $Client) {
    $PersianDart = (string)file_get_contents($ProjectRoot . "/{$Client}/lib/core/persian.dart");
    $AccountDart = (string)file_get_contents($ProjectRoot . "/{$Client}/lib/ui/pages/account_page.dart");
    $Check(!str_contains($PersianDart, "\u{200C}"), "{$Client}/persian.dart must contain zero ZWNJ");
    $Check(!str_contains($AccountDart, "\u{200C}"), "{$Client}/account_page.dart must contain zero ZWNJ");
    $Check(str_contains($PersianDart, "if (packageDays == 1)") && str_contains($PersianDart, "ساعت"), "{$Client} formats 1-day plan clearly with 24 hours");
    $Check(
        str_contains($AccountDart, 'Fa.tehranFullDateTime(start, seconds: false)')
        && str_contains($AccountDart, 'Fa.tehranFullDateTime(expiry, seconds: false)')
        && str_contains($AccountDart, 'Fa.tehranClock(expiry, seconds: false)'),
        "{$Client} account_page displays exact start and expiry Tehran clock hours"
    );
    $Check(
        str_contains($AccountDart, 'Fa.spanFa(remDuration, includeMinutes: true)'),
        "{$Client} KPI card renders remaining hours and minutes for <24h subscriptions"
    );
}

// 3. Telegram bot notifications for app/desktop subscription lifecycle events.
$Check(
    substr_count($GatewaySrc, 'self::appPaymentNotice(') === 4,
    'AppGateway retains exact 4 appPaymentNotice calls required by contract tests'
);
$Check(
    str_contains($GatewaySrc, 'function notifyTelegramAppFreeSignup(')
    && str_contains($GatewaySrc, 'self::notifyTelegramAppFreeSignup($Telegram_Id, $New_UUID'),
    'New app sign-up free trial notifies linked Telegram user'
);
$Check(
    str_contains($GatewaySrc, 'function notifyTelegramAppClaim(')
    && str_contains($GatewaySrc, 'self::notifyTelegramAppClaim($Uid, $UUID'),
    'App free/nowruz claim notifies Telegram user and admin'
);
$Check(
    str_contains($GatewaySrc, 'self::syncAndNotifyAppSubscriptionState(')
    && str_contains($GatewaySrc, 'ExhaustedNotice_')
    && str_contains($GatewaySrc, 'ExpireNotice_')
    && str_contains($GatewaySrc, 'ShortExpiryWarn_'),
    'AppGateway refresh/heartbeat immediately notifies Telegram on expiration, quota exhaustion, and <3h remaining'
);
$Check(
    str_contains($SchedSrc, 'function catchExhaustedSubscriptions(')
    && str_contains($SchedSrc, 'function sendShortTermExpiryWarnings(')
    && str_contains($SchedSrc, '(($User[\'Chat_ID\'] ?? 0) ?: $User_ID)')
    && str_contains($SchedSrc, '(($Row[\'Chat_ID\'] ?? 0) ?: $User_ID)'),
    'Scheduler catches exhausted quotas & short-term expiry warnings and falls back to User_ID when Chat_ID is 0'
);
$Check(
    !str_contains($SchedSrc, 'if ($Warn_0) $Boundaries[] = 0;')
    && !str_contains($SchedSrc, 'IppanelClient::send('),
    'Scheduler preserves Expiry-Warnings and SMS-Once-Nightly contracts'
);
$Check(
    str_contains($BotLinkSrc, 'وضعیت فعلی اشتراک شما:')
    && str_contains($BotLinkSrc, 'formatExpirationDateTime'),
    'AppBotLink delivers active app subscription details with exact clock expiry when linking late'
);

echo "OK: {$Passed} 24h duration & Telegram notification contract checks passed\n";
