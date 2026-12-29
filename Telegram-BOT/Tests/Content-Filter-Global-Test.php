<?php
declare(strict_types=1);

$Root = dirname(__DIR__);

final class Database {
private static ?self $Instance = null;
public array $FilterRows = [];
public array $Settings = [];

public static function getInstance(): self {
return self::$Instance ??= new self();
}

public function fetch(string $Sql, array $Params = []): ?array {
if (str_contains($Sql, 'App_Filter_Settings')) {
return $this->FilterRows[(string)($Params[0] ?? '')] ?? null;
}
return null;
}

public function scalar(string $Sql, array $Params = [], mixed $Default = null): mixed {
if (str_contains($Sql, '`Settings`')) {
return $this->Settings[(string)($Params[0] ?? '')] ?? $Default;
}
return $Default;
}

public function execute(string $Sql, array $Params = []): bool {
if (str_contains($Sql, 'INSERT INTO `Settings`')) {
$this->Settings[(string)$Params[0]] = (string)$Params[1];
return true;
}
if (!str_contains($Sql, 'INSERT INTO `App_Filter_Settings`')
|| preg_match('/INSERT INTO `App_Filter_Settings` \(([^)]+)\)/', $Sql, $Match) !== 1) {
throw new RuntimeException('Unexpected SQL: ' . $Sql);
}
$Columns = array_map(static fn(string $Column): string => trim($Column, " `"), explode(',', $Match[1]));
$Row = [];
foreach ($Columns as $Index => $Column) $Row[$Column] = $Params[$Index] ?? null;
$Uuid = (string)$Row['User_UUID'];
$Row['Updated_At'] = gmdate('Y-m-d H:i:s');
$this->FilterRows[$Uuid] = $Row;
return true;
}
}

$Source = (string)file_get_contents($Root . '/Core/App/App-Filter.php');
$Source = preg_replace('/^<\?php\s*declare\(strict_types=1\);\s*/', '', $Source) ?? $Source;
$Source = preg_replace('/require_once\s+[^;]+;/', '', $Source) ?? $Source;
$Source = preg_replace('/\?>\s*$/', '', $Source) ?? $Source;
eval($Source);

$Passed = 0;
$Check = static function (bool $Ok, string $Message) use (&$Passed): void {
if (!$Ok) throw new RuntimeException($Message);
$Passed++;
};

$Global = AppFilter::saveGlobal([
'enabled' => true,
'categories' => ['adult', 'social', 'gambling', 'ads'],
'custom_domains' => ['https://www.global.example/path'],
]);
$Check($Global['enabled'] === true, 'global policy is enabled when it has rules');
$Check($Global['categories'] === ['adult', 'gambling', 'ads'], 'global categories accept the three supported categories and drop dead legacy ones');
$Check($Global['custom_domains'] === ['global.example'], 'global domains are normalized');

$Personal = AppFilter::save('account-one', [
'enabled' => true,
'categories' => ['ads', 'dating'],
'custom_domains' => ['personal.example'],
], 'app');
$Effective = AppFilter::loadEffective('account-one');
$Check($Effective['enabled'] === true, 'effective filter is enabled');
$Check($Effective['categories'] === ['adult', 'gambling', 'ads'], 'global and active personal categories are merged and dead legacy dating is dropped');
$Check($Effective['custom_domains'] === ['global.example', 'personal.example'], 'global domains are placed first');
$Check($Effective['global']['enabled'] === true && $Effective['personal']['enabled'] === true, 'response carries global and personal snapshots');

$Edit = $Effective;
$Edit['categories'][] = 'messaging'; // dead legacy category must be dropped
$Edit['custom_domains'][] = 'new-personal.example';
$Saved = AppFilter::saveFromApp('account-one', $Edit);
$Personal_After = AppFilter::load('account-one');
$Check(!in_array('adult', $Personal_After['categories'], true), 'admin category is not copied into per-account storage');
$Check(!in_array('messaging', $Personal_After['categories'], true), 'dead legacy categories are dropped instead of preserved-but-hidden');
$Check(!in_array('global.example', $Personal_After['custom_domains'], true), 'admin domain is not copied into per-account storage');
$Check(in_array('new-personal.example', $Personal_After['custom_domains'], true), 'app can still save personal domains');
$Check(in_array('adult', $Saved['categories'], true) && in_array('global.example', $Saved['custom_domains'], true), 'saved response still enforces global policy');

$Check(array_key_exists('ads', AppFilter::BOT_CATEGORIES), 'ads is an optional bot category');
$Windows_View = AppFilter::loadEffective('account-one');
$Windows_View['categories'] = array_values(array_intersect($Windows_View['categories'], array_keys(AppFilter::BOT_CATEGORIES)));
$Windows_View['personal']['categories'] = array_values(array_intersect($Windows_View['personal']['categories'], array_keys(AppFilter::BOT_CATEGORIES)));
AppFilter::saveFromApp('account-one', $Windows_View);
$Check(in_array('ads', AppFilter::load('account-one')['categories'], true), 'Windows save preserves the selected ads category');
$Check(!in_array('messaging', AppFilter::load('account-one')['categories'], true), 'Windows save does not resurrect dead legacy categories');

AppFilter::save('account-hidden-disabled', [
'enabled' => false,
'categories' => ['messaging'],
'custom_domains' => [],
], 'app');
$Hidden_Disabled = AppFilter::loadEffective('account-hidden-disabled');
$Hidden_Disabled['categories'] = array_values(array_intersect($Hidden_Disabled['categories'], array_keys(AppFilter::BOT_CATEGORIES)));
$Hidden_Disabled['personal']['categories'] = [];
AppFilter::saveFromApp('account-hidden-disabled', $Hidden_Disabled);
$Hidden_Personal = AppFilter::load('account-hidden-disabled');
$Check(!$Hidden_Personal['enabled'] && $Hidden_Personal['categories'] === [], 'dead-only personal settings read as off with no categories');

AppFilter::save('account-two', [
'enabled' => false,
'categories' => ['dating'],
'custom_domains' => ['disabled-personal.example'],
], 'app');
$Disabled_Personal = AppFilter::loadEffective('account-two');
$Check($Disabled_Personal['enabled'] === true, 'global policy applies to a user with personal filtering off');
$Check($Disabled_Personal['categories'] === ['adult', 'gambling', 'ads'], 'only the selected global categories apply when personal filtering is disabled');
$Check($Disabled_Personal['personal']['enabled'] === false, 'personal disabled state remains separately available');
$Unchanged = AppFilter::saveFromApp('account-two', $Disabled_Personal);
$Check(AppFilter::load('account-two')['enabled'] === false, 'saving an unchanged effective view does not enable personal filtering');
$Check($Unchanged['enabled'] === true, 'global filter remains active after a personal save');

$Edit_Personal = $Disabled_Personal;
$Edit_Personal['custom_domains'][] = 'added-personal.example';
$Enabled_Personal = AppFilter::saveFromApp('account-two', $Edit_Personal);
$Check(AppFilter::load('account-two')['enabled'] === false, 'master switch is sticky: adding a personal rule does not enable a disabled personal policy');
$Check(in_array('added-personal.example', AppFilter::load('account-two')['custom_domains'], true) && !in_array('added-personal.example', $Enabled_Personal['custom_domains'], true), 'added personal rule is saved but inactive while the personal master switch is off');
$Enable_Personal = AppFilter::loadEffective('account-two');
$Enable_Personal['personal']['enabled'] = true;
$Enabled_View = AppFilter::saveFromApp('account-two', $Enable_Personal);
$Check(AppFilter::load('account-two')['enabled'] === true && in_array('added-personal.example', $Enabled_View['custom_domains'], true), 'explicit personal master switch in the snapshot enables the saved personal rules');

AppFilter::saveGlobal([
'enabled' => false,
'categories' => ['adult', 'gambling'],
'custom_domains' => ['global.example'],
]);
$After_Global_Off = AppFilter::loadEffective('account-one');
$Check($After_Global_Off['enabled'] === true, 'personal filter continues after the administrator disables global rules');
$Check(!in_array('adult', $After_Global_Off['categories'], true), 'disabled global rules are removed from effective output');
$Check(!in_array('global.example', $After_Global_Off['custom_domains'], true), 'disabled global domains are removed from effective output');

$Sticky_Global = AppFilter::toggleGlobalCategory('ads');
$Check($Sticky_Global['enabled'] === false && $Sticky_Global['categories'] === ['adult', 'gambling', 'ads'], 'global master switch is sticky: toggling a category does not re-enable global filtering');
$Sticky_Global_Domain = AppFilter::applyGlobalDomainChanges(['sticky-global.example']);
$Check($Sticky_Global_Domain['settings']['enabled'] === false && in_array('sticky-global.example', $Sticky_Global_Domain['settings']['custom_domains'], true), 'global master switch is sticky: adding a global domain does not re-enable global filtering');
$Global_On = AppFilter::saveGlobal(['enabled' => true, 'categories' => $Sticky_Global_Domain['settings']['categories'], 'custom_domains' => $Sticky_Global_Domain['settings']['custom_domains']]);
$Check($Global_On['enabled'] === true, 'explicit global master switch turns global filtering on');
$Global_Still_On = AppFilter::toggleGlobalCategory('adult');
$Check($Global_Still_On['enabled'] === true && $Global_Still_On['categories'] === ['gambling', 'ads'], 'toggling a category while global filtering is on keeps it on');

$Empty = AppFilter::saveGlobal(['enabled' => true, 'categories' => [], 'custom_domains' => []]);
$Check($Empty['enabled'] === false, 'empty global policy cannot be enabled');

fwrite(STDOUT, "OK global content filter tests ({$Passed} assertions)\n");
