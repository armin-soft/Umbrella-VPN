<?php
declare(strict_types=1);

if (PHP_VERSION_ID < 80200) {
error_log('[Umbrella-Bot][PHP-Version] PHP >= 8.2 is required but the server runs PHP ' . PHP_VERSION . ' in ' . basename(__FILE__) . '. Set the domain PHP version to 8.2 or newer (cPanel MultiPHP Manager).');
http_response_code(503);
header('Content-Type: text/plain; charset=UTF-8');
echo 'برای اجرای این بخش نسخه ۸.۲ یا جدیدتر پی اچ پی لازم است.';
exit;
}

@ini_set('default_charset', 'UTF-8');
if (function_exists('mb_internal_encoding')) {
mb_internal_encoding('UTF-8');
}

require_once __DIR__ . '/Bot/Dispatcher.php';
require_once __DIR__ . '/Core/Database/Schema.php';
require_once __DIR__ . '/Config/Environment.php';
require_once __DIR__ . '/Core/Storage/Repository.php';
require_once __DIR__ . '/Core/Telegram/Webhook.php';
require_once __DIR__ . '/Core/Telegram/Bot-Identity.php';

header('Content-Type: text/plain; charset=UTF-8');

try {
\Schema::ensureInstalled();
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Schema-AutoInstall] ' . $Error->getMessage());
}

if (PHP_SAPI === 'cli') {
$Command = strtolower(trim((string)($argv[1] ?? '')));

if ($Command === 'runscheduler' || $Command === 'nightlydiag') {
require_once __DIR__ . '/Bot/Scheduler.php';
header('Content-Type: text/plain; charset=UTF-8');

if ($Command === 'nightlydiag') {
echo implode(PHP_EOL, \Scheduler::diagnoseNightly()) . PHP_EOL;
}

else {
\Scheduler::run(trim((string)($argv[2] ?? 'all')) ?: 'all');
echo "SCHEDULER DONE\n";
}

exit;
}

if ($Command === 'syncwebhook') {
\Webhook::syncFromCli();
echo "WEBHOOK SYNCED\n";
exit;
}
}

try {
\Webhook::ensureRegistered();
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Webhook] bootstrap failed: ' . $Error->getMessage());
}

require_once __DIR__ . '/Config/Environment.php';
require_once __DIR__ . '/Core/Database/Database.php';
require_once __DIR__ . '/Core/Storage/Repository.php';
require_once __DIR__ . '/Core/Database/Schema-App.php';

$App_Path = '';

if (isset($_GET['AppApi'])) {
$App_Path = (string)$_GET['AppApi'];
}

elseif (isset($_SERVER['PATH_INFO']) && is_string($_SERVER['PATH_INFO'])) {
$App_Path = trim((string)$_SERVER['PATH_INFO'], '/');

if (str_starts_with($App_Path, 'app/')) {
$App_Path = substr($App_Path, 4);
}
}

if ($App_Path !== '') {
require_once __DIR__ . '/Core/App/App-Gateway.php';

try {
AppSchema::ensureInstalled();
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][App-Schema] ' . $Error->getMessage());
}

\AppGateway::handle($App_Path);
exit;
}

if (($_SERVER['REQUEST_METHOD'] ?? 'GET') === 'GET' && isset($_GET['Authority'])) {
$Status = is_string($_GET['Status'] ?? null) ? strtoupper($_GET['Status']) : '';
$User_ID = is_string($_GET['Uid'] ?? null) && ctype_digit($_GET['Uid']) ? (int)$_GET['Uid'] : 0;

try {
if (is_string($_GET['Authority'])) \SubscriptionFlow::handleGatewayCallback($User_ID, $Status, (string)$_GET['Authority']);
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Zarinpal-Callback] ' . $Error->getMessage());
}

$Bot_Link = \BotIdentity::link();
header('Location: ' . $Bot_Link, true, 302);
header('Content-Type: text/html; charset=UTF-8');
exit;
}

$Is_Post = ($_SERVER['REQUEST_METHOD'] ?? 'GET') === 'POST';

if (!$Is_Post) {
register_shutdown_function(static function (): void {
require_once __DIR__ . '/Bot/Scheduler.php';
\Scheduler::tick();
});

$Visitor_Bot_Link = \BotIdentity::link();
header('Location: ' . $Visitor_Bot_Link, true, 302);
exit;
}

$Provided_Secret = (string)($_SERVER['HTTP_X_TELEGRAM_BOT_API_SECRET_TOKEN'] ?? '');

if (!\Webhook::verify($Provided_Secret)) {
try {
\Webhook::ensureRegistered();
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][Webhook] re-registration failed: ' . $Error->getMessage());
}
}

if (!\Webhook::verify($Provided_Secret)) {
http_response_code(403);
header('Content-Type: text/plain; charset=UTF-8');
error_log('[Umbrella-Bot][Webhook] rejected: invalid X-Telegram-Bot-Api-Secret-Token from ' . ($_SERVER['REMOTE_ADDR'] ?? '-'));
echo 'Forbidden';
exit;
}

$Raw_Input = file_get_contents('php://input') ?: '';
$Update = json_decode($Raw_Input, true);

if (!is_array($Update)) {
http_response_code(200);
echo 'OK';
exit;
}

try {
\Dispatcher::dispatch(\Context::fromUpdate($Update));
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot] ' . $Error->getMessage());
}

echo 'OK';

if (function_exists('fastcgi_finish_request')) {
fastcgi_finish_request();
}

else {
while (ob_get_level() > 0) {
@ob_end_flush();
}

@flush();
}

ignore_user_abort(true);
@set_time_limit(0);

require_once __DIR__ . '/Bot/Scheduler.php';
\Scheduler::tick();
?>