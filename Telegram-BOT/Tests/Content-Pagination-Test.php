<?php
declare(strict_types=1);
require_once dirname(__DIR__) . '/Bot/Menu.php';
if (!function_exists('mb_strlen')) {
function mb_strlen(string $Text): int { return count(preg_split('//u', $Text, -1, PREG_SPLIT_NO_EMPTY) ?: []); }
}
if (!function_exists('mb_substr')) {
function mb_substr(string $Text, int $Start, ?int $Length = null): string { return implode('', array_slice(preg_split('//u', $Text, -1, PREG_SPLIT_NO_EMPTY) ?: [], $Start, $Length)); }
}
final class Context {
public int $UserId = 1;
public int $ChatId = 1;
public ?int $MessageId = 10;
public ?string $CallbackId = 'test';
public bool $IsCallback = true;
}
final class Helper {
public static function userGreeting(Context $Context, string $Section): string { return $Section . "\n"; }
public static function userFooter(): string { return ''; }
public static function toPersian(string $Value): string { return $Value; }
public static function normalizePhone(string $Value): string { return $Value; }
public static function noticeBlock(string $Title, array $Lines = []): string { return $Title . "\n" . implode("\n", $Lines); }
}
final class Repository {
public static array $State = [];
public static function getUser(int $Id): array { return self::$State; }
public static function getUserSession(int $Id): array { return self::$State; }
public static function updateUserSession(int $Id, array $Fields): void { self::$State = array_merge(self::$State, $Fields); }
}
final class PanelClient {
public static function findByTelegramId(int $Id): array { return ['uuid' => 'owner-' . $Id]; }
}
final class UserFlow {
public static int $AccountVisits = 0;
public static function accountMenu(Context $Context): void { self::$AccountVisits++; }
}
final class TelegramClient {
public static array $Rows = [];
public static string $Text = '';
public static function inlineKeyboard(array $Rows): array { return ['inline_keyboard' => $Rows]; }
public static function editMessageText(int $Chat, ?int $Id, string $Text, array $Markup): void { self::$Rows = $Markup['inline_keyboard']; self::$Text = $Text; }
public static function sendMessage(int $Chat, string $Text, array $Markup): void { self::editMessageText($Chat, null, $Text, $Markup); }
public static function answerCallbackQuery(?string $Id, string $Text): void {}
}
final class Database {
public static array $Notices = [];
public static array $Queries = [];
public static int $Writes = 0;
public static array $Filter = ['Enabled' => 1, 'Adult' => 1, 'Social' => 1, 'Custom_Domains' => 'old.example'];
public static function getInstance(): self { return new self(); }
private function notices(int $User): array { return array_values(array_filter(self::$Notices, static fn(array $Row): bool => $Row['Owner'] === $User)); }
public function scalar(string $Query, array $Params, int $Default): int { self::$Queries[] = [$Query, $Params]; return count($this->notices($Params[0])); }
public function fetchAll(string $Query, array $Params): array { self::$Queries[] = [$Query, $Params]; return array_slice($this->notices($Params[0]), $Params[2], $Params[1]); }
public function fetch(string $Query, array $Params): ?array {
self::$Queries[] = [$Query, $Params];
if (str_contains($Query, 'App_Filter_Settings')) return self::$Filter;
foreach ($this->notices($Params[1]) as $Row) if ($Row['ID'] === $Params[0]) return $Row;
return null;
}
public function execute(string $Query, array $Params): void {
self::$Writes++;
preg_match('/INSERT INTO `App_Filter_Settings` \(`User_UUID`, (.*?)\)/s', $Query, $Match);
preg_match_all('/`([^`]+)`/', $Match[1], $Columns);
foreach ($Columns[1] as $Index => $Column) self::$Filter[$Column] = $Params[$Index + 1];
}
}
foreach (['Core/App/App-Filter.php' => 'AppFilter', 'Bot/App-Link.php' => 'AppFlow'] as $File => $Class) {
$Source = (string)file_get_contents(dirname(__DIR__) . '/' . $File);
eval(preg_replace('/\?>\s*$/', '', substr($Source, strpos($Source, 'final class ' . $Class . ' {'))));
}
$Checks = 0;
function check(bool $Pass, string $Message): void { global $Checks; if (!$Pass) throw new RuntimeException($Message); $Checks++; }
function calls(): array {
check(Menu::problems(TelegramClient::$Rows) === [], 'valid keyboard');
return TelegramClient::$Rows === [] ? [] : array_column(array_merge(...TelegramClient::$Rows), 'callback_data');
}
$Context = new Context();
AppFlow::filterMenu($Context);
$Menu_Calls = calls();
check($Menu_Calls === ['app_filter_toggle:adult', 'app_filter_toggle:gambling', 'app_filter_toggle:ads', 'app_filter_domains', 'app_filter_toggle:enabled', 'user_device_menu', 'منوی خدمات ربات'], 'all three bot categories including optional ads, custom domains, master switch and navigation');
check(in_array('app_filter_toggle:ads', $Menu_Calls, true), 'ads toggle is exposed in Telegram bot content filter');
check(array_map('count', TelegramClient::$Rows) === [2, 1, 1, 1, 1, 1], 'categories are paired; custom domains, switch and navigation remain separate');
check(str_contains(TelegramClient::$Text, 'دامنه') && !str_contains(TelegramClient::$Text, 'اجتماعی'), 'custom domain count shown and removed social absent from summary');
$Before = Database::$Filter;
AppFlow::filterToggle($Context, 'social');
check(Database::$Writes === 0 && Database::$Filter === $Before, 'old removed category cannot be toggled from bot');
AppFlow::filterToggle($Context, 'ads');
check(Database::$Filter['Ads'] === 1 && Database::$Filter['Social'] === 0 && Database::$Filter['Enabled'] === 1, 'ads button persists, dead legacy social column is dropped on save, master switch stays on');
AppFlow::filterToggle($Context, 'gambling');
check(Database::$Filter['Gambling'] === 1 && Database::$Filter['Social'] === 0 && Database::$Filter['Ads'] === 1 && Database::$Filter['Custom_Domains'] === 'old.example', 'visible category toggles preserve supported settings and keep dead legacy categories dropped');
AppFlow::filterDomainsStart($Context);
check((Repository::$State['Flow'] ?? '') === 'app:filter_domains', 'domain prompt sets flow');
AppFlow::filterDomainsInput($Context, 'https://www.New.Example/path');
check((Repository::$State['Flow'] ?? '') === '' && str_contains((string)Database::$Filter['Custom_Domains'], 'old.example') && str_contains((string)Database::$Filter['Custom_Domains'], 'new.example'), 'custom domain input adds normalized domain and clears flow');
AppFlow::filterDomainDelete($Context, AppFilter::domainToken('new.example'), 0);
check((string)Database::$Filter['Custom_Domains'] === 'old.example', 'token-based delete removes selected custom domain safely');
AppFlow::filterToggle($Context, 'enabled');
check(Database::$Filter['Enabled'] === 0, 'master switch works');
check(Menu::adminHome()[0]['text'] === '🏠بازگشت به منوی مدیریت', 'admin home label');
check(Menu::userHome()[0]['text'] === '🏠بازگشت به منوی اصلی', 'user home label');
check(Menu::pages(0, 1, 'test:') === [], 'one page has no pagination controls');
for ($Id = 1; $Id <= 8; $Id++) Database::$Notices[] = ['ID' => $Id, 'Owner' => 1, 'Title' => '<b>title</b>', 'Body' => $Id === 1 ? str_repeat('الف', 2000) : 'متن کوتاه', 'Sent_At' => '2026-11-16', 'Level' => 'success'];
Database::$Notices[] = ['ID' => 99, 'Owner' => 2, 'Title' => 'PRIVATE', 'Body' => 'SECRET', 'Sent_At' => '', 'Level' => ''];
AppFlow::notifications($Context, -99);
$Calls = calls();
check(in_array('app_notifications_page:1', $Calls, true) && !in_array('app_notifications_page:-1', $Calls, true), 'first page next only');
check(in_array('app_notification:1:0:0', $Calls, true), 'long notification has full text link');
check(substr_count(TelegramClient::$Text, 'title') === 3 && !str_contains(TelegramClient::$Text, 'SECRET'), 'bounded page and no other user content');
check(str_contains(TelegramClient::$Text, '&lt;b&gt;title&lt;/b&gt;'), 'notification markup is escaped');
AppFlow::notifications($Context, 1);
check(in_array('app_notifications_page:0', calls(), true) && in_array('app_notifications_page:2', calls(), true), 'middle page previous and next');
AppFlow::notifications($Context, 99);
check(in_array('app_notifications_page:1', calls(), true) && !in_array('app_notifications_page:3', calls(), true), 'oversized page clamps to last');
check(substr_count(TelegramClient::$Text, 'title') === 2, 'last page remainder');
AppFlow::notificationView($Context, 1, 0, 0);
check(in_array('app_notification:1:0:1', calls(), true), 'long full text has next part');
check(mb_strlen(strip_tags(TelegramClient::$Text)) < 4096, 'full-text page fits Telegram limit');
AppFlow::notificationView($Context, 1, 0, 99);
check(in_array('app_notification:1:0:1', calls(), true) && !in_array('app_notification:1:0:3', calls(), true), 'full text last part clamped');
check(in_array('app_notifications_page:0', calls(), true), 'detail returns to original list page');
AppFlow::notificationView($Context, 99);
check(!str_contains(TelegramClient::$Text, 'SECRET'), 'forged detail ID cannot reveal another user notification');
foreach (Database::$Queries as [$Query, $Params]) {
if (str_contains($Query, 'App_Notifications')) check(str_contains($Query, '`Telegram_ID` = ?'), 'all notification queries owner-scoped');
}
Database::$Notices = [];
AppFlow::notifications($Context, 100);
check(calls() === ['user_device_menu', 'منوی خدمات ربات'], 'empty list has parent and home only');
check(str_contains(TelegramClient::$Text, 'اعلانی'), 'empty notification text');
$Original = str_repeat('متن آزمایشی <unsafe> & ', 250);
$Rebuilt = '';
for ($Page = 0; ; $Page++) {
[$Part, $Current, $Count] = Menu::textPage($Original, $Page);
check($Page === $Current && mb_strlen(html_entity_decode($Part)) <= 1800, 'thread page is bounded');
check(!str_contains($Part, '<unsafe>'), 'thread page escapes HTML');
$Rebuilt .= html_entity_decode($Part);
if ($Page + 1 === $Count) break;
}
check($Rebuilt === $Original, 'all thread pages preserve the complete message text');
[, $Page, $Count] = Menu::textPage($Original, 999);
check($Page === $Count - 1, 'thread clamps high page');
[, $Page] = Menu::textPage($Original, -1);
check($Page === 0, 'thread clamps negative page');
$Dispatcher = (string)file_get_contents(dirname(__DIR__) . '/Bot/Dispatcher.php');
foreach (['app_notifications_page:', 'app_notification:', 'user_tickets_page:', 'admin_tickets_page:', 'admin_blocked_page:', 'admin_ranking_page:', 'user_ticket_messages:', 'admin_ticket_messages:'] as $Prefix) check(str_contains($Dispatcher, "str_starts_with(\$Data, '" . $Prefix . "')"), 'pagination handler: ' . $Prefix);
check(!str_contains($Dispatcher, 'user_ranking_page:') && !str_contains($Dispatcher, 'usageRanking'), 'user ranking routes are removed');
check(str_contains($Dispatcher, "'رتبه بندی' => [AdminFlow::class, 'userRanking']") && str_contains($Dispatcher, 'admin_ranking_page:'), 'administrator ranking remains available');
$User = (string)file_get_contents(dirname(__DIR__) . '/Bot/User.php');
foreach (['سابقه تراکنش', 'سابقه اشتراک'] as $Prefix) check(str_contains($User, "'{$Prefix}|' . (\$Page - 1)"), $Prefix . ' has previous page');
echo "OK content and pagination tests ({$Checks} assertions)\n";
