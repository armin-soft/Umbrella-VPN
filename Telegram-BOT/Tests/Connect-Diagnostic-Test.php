<?php
declare(strict_types=1);

$Checks = 0;
function check(bool $Cond, string $Msg): void {
global $Checks;
$Checks++;
if (!$Cond) throw new RuntimeException('FAIL: ' . $Msg);
}

$GatewayCode = (string)file_get_contents(dirname(__DIR__) . '/Core/App/App-Gateway.php');

check(
str_contains($GatewayCode, "if (\$Route === 'app/connect-diagnostic') { self::connectDiagnostic(self::body()); return; }"),
'AppGateway exposes app/connect-diagnostic route'
);
check(str_contains($GatewayCode, 'private static function connectDiagnostic(array $Body): void {'), 'connectDiagnostic handler is defined');
check(str_contains($GatewayCode, "self::fail(422, 'empty_diagnostic'"), 'empty diagnostic payload is rejected');
check(str_contains($GatewayCode, "'app_conn_diag_' . md5("), 'connect diagnostic has its own rate-limit key');
check(str_contains($GatewayCode, "claimCooldown(\$RateKey, 60)"), 'connect diagnostic is rate-limited to one per minute (atomic IP claim)');
check(str_contains($GatewayCode, 'self::administratorTelegramIds()'), 'connect diagnostic is delivered only to administrators');
check(str_contains($GatewayCode, "TelegramClient::sendReadableMessage(\$AdminId, null, \$Message"), 'connect diagnostic is sent through the Telegram client');
check(str_contains($GatewayCode, "'🧪 <b>تشخیص اتصال ناموفق از برنامه آمبرلا</b>'"), 'admin message has a clear title');

$Start = strpos($GatewayCode, 'private static function connectDiagnostic(array $Body): void {');
$End = strpos($GatewayCode, 'private static function resolveSupportSender(', (int)$Start);
check($Start !== false && $End !== false && $End > $Start, 'connectDiagnostic body can be located');
$Body = substr($GatewayCode, (int)$Start, (int)$End - (int)$Start);
check(!str_contains($Body, "['params']"), 'connect diagnostic does not read node params');
check(!str_contains($Body, 'uuid') && !str_contains($Body, 'password'), 'connect diagnostic does not mention node secrets');

$Helper = substr($GatewayCode, (int)strpos($GatewayCode, 'private static function connectDiagOutcome('), 900);
foreach (['ok', 'timeout', 'reset', 'refused', 'unreachable', 'dns_failed', 'skipped', 'error'] as $Outcome) {
check(str_contains($Helper, "'{$Outcome}' =>"), "outcome label exists for {$Outcome}");
}

foreach (['no_internet', 'likely_filtered', 'tcp_open_protocol_failed', 'server_refused', 'dns_issue'] as $Verdict) {
check(str_contains($Body, "'{$Verdict}' =>"), "verdict label exists for {$Verdict}");
}

$GatewayClient = (string)file_get_contents(dirname(__DIR__, 2) . '/Windows/lib/data/gateway_client.dart');
check(str_contains($GatewayClient, "_post('app/connect-diagnostic'"), 'Windows client posts to the diagnostic route');
check(str_contains($GatewayClient, "'diagnostic': diagnostic"), 'Windows client sends the diagnostic payload');

echo "OK connect diagnostic tests ({$Checks} assertions)\n";
