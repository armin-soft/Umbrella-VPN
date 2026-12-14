<?php
declare(strict_types=1);


$Root = dirname(__DIR__);
$Dispatcher = (string)file_get_contents($Root . '/Bot/Dispatcher.php');

$Routes = [];

preg_match_all("/^\s*'([^']+)'\s*=>\s*\[/mu", $Dispatcher, $Route_Match);

foreach ($Route_Match[1] as $Key) {
$Routes[$Key] = true;
}

preg_match_all("/^\s*'([^']+)'\s*=>\s*[A-Z][A-Za-z]+::/mu", $Dispatcher, $Match_Match);

foreach ($Match_Match[1] as $Key) {
$Routes[$Key] = true;
}

preg_match_all("/str_starts_with\(\\\$Data,\s*'([^']+)'\)/u", $Dispatcher, $Prefix_Match);
$Prefixes = $Prefix_Match[1];
preg_match_all("~preg_match\\('/\\^([a-z][a-z0-9_]*):~u", $Dispatcher, $Regex_Prefix_Match);
$Prefixes = array_merge($Prefixes, $Regex_Prefix_Match[1]);

$Early = ['start', '/start'];

preg_match_all('/\\$Data === \'([^\']+)\'/u', $Dispatcher, $Early_Match);

foreach ($Early_Match[1] as $Key) {
$Early[] = $Key;
}

$Handled = static function (string $Call) use ($Routes, $Prefixes, $Early): bool {
if (in_array($Call, $Early, true)) return true;
if (isset($Routes[$Call])) return true;

foreach ($Prefixes as $Prefix) {
if ($Prefix !== '' && str_starts_with($Call, $Prefix)) return true;
}

return false;
};

$Balanced = static function (string $Source, int $Open_Paren): ?string {
$Depth = 0;
$Length = strlen($Source);

for ($Index = $Open_Paren; $Index < $Length; $Index++) {
$Char = $Source[$Index];

if ($Char === '(') {
$Depth++;
continue;
}

if ($Char === ')') {
$Depth--;

if ($Depth === 0) {
return substr($Source, $Open_Paren + 1, $Index - $Open_Paren - 1);
}
}
}

return null;
};

$Buttons = [];
$Checked = 0;
$Failures = [];

foreach (glob($Root . '/Bot/*.php') ?: [] as $File) {
$Name = basename($File);

if ($Name === 'Dispatcher.php') continue;

$Source = (string)file_get_contents($File);
$Found = [];

preg_match_all("/'callback_data'\s*=>\s*'([^']+)'/u", $Source, $Literal);
$Found = array_merge($Found, $Literal[1]);

preg_match_all("/Menu::(?:button|back)\('([^']*)',\s*'([^']+)'\)/u", $Source, $Named);
$Found = array_merge($Found, $Named[2]);

$Offset = 0;

while (($Start = strpos($Source, 'Menu::rows(', $Offset)) !== false) {
$Open = $Start + strlen('Menu::rows');
$Block = $Balanced($Source, $Open);
$Offset = $Start + strlen('Menu::rows(');

if ($Block === null) continue;

preg_match_all("/\[\s*'([^']*)'\s*,\s*'([^']+)'\s*\]/u", $Block, $Pairs);
$Found = array_merge($Found, $Pairs[2]);
}

foreach (array_unique($Found) as $Call) {
$Checked++;
$Buttons[$Call][] = $Name;

if (strlen($Call) > 64) {
$Failures[] = $Name . ': callback_data longer than 64 bytes: ' . mb_substr($Call, 0, 40);
}

if (!$Handled($Call)) {
$Failures[] = $Name . ': no handler in Dispatcher for callback «' . $Call . '»';
}
}
}

$Required = [
'مدیریت',
'منوی کاربران',
'منوی سیستم',
'اطلاعات سرور',
'همگام سازی سرور',
'عملیات کلاینت سرور',
'منوی خدمات ربات',
'منوی پشتیبانی',
'اعتبار حساب کاربری',
'جرایم',
'پیکربندی سرور',
'منوی گزارش',
'منوی پیامک',
'مدیریت تیکت ها',
'device_limit_menu',
'admin_content_filter',
'تنظیمات ربات',
'cfg_pricing',
'cfg_links',
'پروفایل کاربری',
'اشتراک من',
];

foreach ($Required as $Call) {
if (!isset($Routes[$Call])) {
$Failures[] = 'Dispatcher: required route is missing: «' . $Call . '»';
}
}

$Expected_Routes = [
"'منوی پشتیبانی' => [UserFlow::class, 'supportMenu']",
"'اشتراک من' => [UserFlow::class, 'subscriptionsMenu']",
"'منوی تمدید خودکار' => UserFlow::autoRenewMenu(\$Context)",
"'toggle_auto_renew' => UserFlow::toggleAutoRenew(\$Context)",
"'اشتراک دلخواه' => [SubscriptionFlow::class, 'customPlansMenu']",
"'ساخت اشتراک دلخواه' => [SubscriptionFlow::class, 'startCustomPlan']",
];
foreach ($Expected_Routes as $Route) {
if (!str_contains($Dispatcher, $Route)) $Failures[] = 'Incorrect menu route: ' . $Route;
}
$User = (string)file_get_contents($Root . '/Bot/User.php');
$Subscription = (string)file_get_contents($Root . '/Bot/Subscription.php');
$Aliases = [
[$User, 'ticketMenu', 'ticketUserList'],
[$Subscription, 'startCustomPlan', 'customPlansMenu'],
];
foreach ($Aliases as [$Source, $Old, $New]) {
$Expected = 'public static function ' . $Old . '(Context $Context): void {' . "\n"
. 'self::' . $New . '($Context);';
if (!str_contains($Source, $Expected)) $Failures[] = 'Legacy alias must directly delegate: ' . $Old;
}
$Start = strpos($Subscription, 'public static function customPlansMenu(');
$End = strpos($Subscription, 'public static function startCustomPlan(', $Start);
$Custom = substr($Subscription, $Start, $End - $Start);
if (!str_contains($Custom, "['Flow' => 'custom_plan_days']") || str_contains($Custom, '➕ساخت اشتراک دلخواه')) {
$Failures[] = 'Custom subscription must immediately start the days input, without an intro submenu';
}

foreach ($Failures as $Failure) {
fwrite(STDERR, 'FAIL ' . $Failure . "\n");
}

echo $Checked . ' distinct button callbacks checked, ' . count($Failures) . " failures\n";
exit($Failures === [] ? 0 : 1);
