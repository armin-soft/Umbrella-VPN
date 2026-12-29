<?php
declare(strict_types=1);

$Gateway_Path = dirname(__DIR__) . '/Core/App/App-Gateway.php';
$Panel_Path = dirname(__DIR__) . '/Core/Server/Umbrella-Panel.php';
$Server_Path = dirname(__DIR__) . '/Core/Server/Umbrella-Server.php';
$Subscription_Path = dirname(__DIR__) . '/Bot/Subscription.php';
$Common_Path = dirname(__DIR__) . '/Bot/Common.php';
$User_Path = dirname(__DIR__) . '/Bot/User.php';

$Gateway_Code = (string)file_get_contents($Gateway_Path);
$Panel_Code = (string)file_get_contents($Panel_Path);
$Server_Code = (string)file_get_contents($Server_Path);
$Subscription_Code = (string)file_get_contents($Subscription_Path);
$Common_Code = (string)file_get_contents($Common_Path);
$User_Code = (string)file_get_contents($User_Path);

$Assert = static function (bool $Condition, string $Message): void {
if (!$Condition) {
fwrite(STDERR, "FAIL: {$Message}\n");
exit(1);
}
};

foreach ([
'App-Gateway.php' => $Gateway_Code,
'Umbrella-Panel.php' => $Panel_Code,
'Umbrella-Server.php' => $Server_Code,
] as $Name => $Contents) {
$Assert(!str_contains($Contents, "\u{200C}"), "{$Name} must not contain ZWNJ (U+200C)");
}

$Assert(str_contains($Gateway_Code, "\$_POST['_json']"), 'AppGateway::body() must accept form-encoded _json fallback');
$Assert(str_contains($Gateway_Code, '"\xEF\xBB\xBF"'), 'AppGateway::body() must strip UTF-8 BOM');

$Assert(
!str_contains($Gateway_Code, 'refusing needs-profile while panel list is failing'),
'start() must not refuse new users when panel list temporarily fails'
);
$Assert(
str_contains($Gateway_Code, 'proceeding with new-user flow'),
'start() must log and continue new-user sign-in when panel list degrades'
);

$Assert(str_contains($Gateway_Code, 'FROM `App_Devices`'), 'findCustomerAccount() must check App_Devices');
$Assert(str_contains($Gateway_Code, 'FROM `App_SignIn_Requests`'), 'findCustomerAccount() must check App_SignIn_Requests');
$Assert(str_contains($Gateway_Code, 'PanelClient::lastGetStatus() !== 404'), 'findCustomerAccount() must preserve local UUID on non-404 panel errors');
$Assert(str_contains($Gateway_Code, 'AppAccountRevocation::revoke($UUID)'), 'deleted panel accounts revoke all app sessions');
$Assert(str_contains($Gateway_Code, "self::fail(403, 'device_revoked'"), 'deleted panel account forces the normal VPN disconnect and sign-out path');
$Session_Start = strpos($Gateway_Code, 'private static function session(): void {');
$Session_End = $Session_Start === false ? false : strpos($Gateway_Code, 'private static function resend(', $Session_Start);
$Session_Code = $Session_Start === false || $Session_End === false
? ''
: substr($Gateway_Code, $Session_Start, $Session_End - $Session_Start);
$Assert(
str_contains($Session_Code, "if (PanelClient::lastGetStatus() === 404)")
&& str_contains($Session_Code, "self::fail(403, 'device_revoked'")
&& str_contains($Session_Code, "self::fail(502, 'panel_unavailable'")
&& strpos($Session_Code, "self::fail(502, 'panel_unavailable'") < strpos($Session_Code, '$Token =')
&& !str_contains($Session_Code, "'is_active' => true"),
'login must revoke deleted panel accounts and fail closed on all other panel errors'
);
$Assert(str_contains($Gateway_Code, "if (\$UUID === '' || \$UUID === '_')"), 'refresh rejects empty and placeholder panel account IDs');
$Assert(str_contains($Gateway_Code, '$PanelAccount = PanelClient::get($UUID);')
    && str_contains($Gateway_Code, "\$Payload['offers'] = self::offersPayload(\$UUID, \$LinkedTg, \$PanelAccount);"), 'heartbeat checks and passes the panel account to the offers payload');
$Assert(str_contains($Gateway_Code, 'syncBotUserClientId'), 'AppGateway must sync newly minted UUID back to Users.Client_ID');

$Assert(str_contains($Panel_Code, "unset(\$Payload['phone'])"), 'PanelClient::create() must not send unsupported phone key');
$Assert(str_contains($Panel_Code, "'start_date' => \$Today"), 'PanelClient::create() must include start_date');
$Assert(str_contains($Panel_Code, "'added_by_uuid' => Environment::getUmbrellaApiKey()"), 'PanelClient::create() must include added_by_uuid');
$Assert(str_contains($Panel_Code, "'current_usage_GB' => 0"), 'PanelClient::create() must include current_usage_GB');
$Assert(str_contains($Panel_Code, "'results'"), 'PanelClient::fullClientList() must support results wrapper');
$Assert(str_contains($Panel_Code, "'records'"), 'PanelClient::fullClientList() must support records wrapper');
$Assert(str_contains($Panel_Code, "'usage_limit_GB' => 3") && str_contains($Panel_Code, "'package_days' => 1"), 'new app-created panel users default to the free 3 GB / 1 day plan, not 30 days');

$Assert(str_contains($Gateway_Code, 'private const FREE_PLAN_GB = 3;') && str_contains($Gateway_Code, 'private const FREE_PLAN_DAYS = 1;'), 'the app free plan matches the 3 GB / 1 day offer');
$Resolve_Start = strpos($Gateway_Code, 'private static function resolveAccount(');
$Resolve_End = $Resolve_Start === false ? false : strpos($Gateway_Code, 'private static function syncBotUserClientId(', $Resolve_Start);
$Resolve_Code = $Resolve_Start === false || $Resolve_End === false ? '' : substr($Gateway_Code, $Resolve_Start, $Resolve_End - $Resolve_Start);
$Assert(
str_contains($Resolve_Code, "'usage_limit_GB' => self::FREE_PLAN_GB")
&& str_contains($Resolve_Code, "'package_days' => self::FREE_PLAN_DAYS")
&& str_contains($Resolve_Code, "'is_active' => true")
&& str_contains($Resolve_Code, "'enable' => true")
&& str_contains($Resolve_Code, "Repository::setSetting('App_Free_Claimed_' . \$New_UUID, '1')"),
'new verified app sign-ups are activated on the one-time free plan'
);
$Assert(str_contains($Resolve_Code, "['Free_Plan_Claimed' => 1]"), 'new app free plans are synchronized to an already linked bot user');
$Assert(str_contains($Subscription_Code, "App_Free_Claimed_' . \$Client_ID"), 'Telegram rejects a second free-plan claim for app-awarded accounts');
$Assert(str_contains($Common_Code, "App_Free_Claimed_' . \$Client"), 'Telegram profile sync marks app-awarded free plans as claimed');
$Assert(str_contains($User_Code, "App_Free_Claimed_' . \$Client_Uuid"), 'Telegram subscription menu hides the already-awarded free plan');

$Assert(str_contains($Server_Code, 'public static function listUsers(int $Attempts = 2'), 'ServerClient::listUsers() must retry transient failures');

require_once dirname(__DIR__) . '/Core/Support/Helper.php';
require_once $Gateway_Path;

$Body_Method = new ReflectionMethod(AppGateway::class, 'body');

$_GET = ['AppApi' => 'auth/start'];
$_POST = [
'_json' => json_encode([
'phone' => '09123456789',
'device_id' => 'win64-device-01',
'first_name' => 'امیر حسین',
'last_name' => 'رضایی',
], JSON_UNESCAPED_UNICODE),
];

$Parsed = $Body_Method->invoke(null);
$Assert(is_array($Parsed) && ($Parsed['phone'] ?? '') === '09123456789', 'body() must decode _json phone');
$Assert(($Parsed['device_id'] ?? '') === 'win64-device-01', 'body() must decode _json device_id');
$Assert(($Parsed['first_name'] ?? '') === 'امیر حسین', 'body() must decode UTF-8 Persian first_name');

$_GET = [];
$_POST = [];

$Assert(
str_contains($Gateway_Code, "if (\$Route === 'subscription/fetch')"),
'AppGateway must expose authenticated subscription/fetch route'
);
$Assert(
str_contains($Gateway_Code, "'subscription_fetch'"),
'AppGateway::ping() must advertise subscription_fetch feature'
);
$Assert(
str_contains($Panel_Code, 'public static function subscriptionLinkBase(): string'),
'PanelClient must resolve configured Subscription_Link_Base'
);

$Sub_Method = new ReflectionMethod(AppGateway::class, 'subscriptionUrl');
$Sample_Uuid = '11111111-2222-4333-8444-555555555555';
$Secret_Base = 'https://user.umbrella-server.ir/D6qnVQXRwa/';

$Assert(
$Sub_Method->invoke(null, [], $Secret_Base, $Sample_Uuid) === "{$Secret_Base}{$Sample_Uuid}/auto/",
'subscriptionUrl() must build automatic <secret_base><uuid>/auto/'
);
$Assert(
$Sub_Method->invoke(
null,
['subscription_url' => "https://user.umbrella-server.ir/{$Sample_Uuid}/auto/"],
$Secret_Base,
$Sample_Uuid
) === "{$Secret_Base}{$Sample_Uuid}/auto/",
'subscriptionUrl() must inject secret base when direct link omits it'
);
$Assert(
$Sub_Method->invoke(
null,
['subscription_url' => "https://user.umbrella-server.ir/{$Sample_Uuid}/{$Sample_Uuid}/auto/"],
$Secret_Base,
$Sample_Uuid
) === "{$Secret_Base}{$Sample_Uuid}/auto/",
'subscriptionUrl() must collapse duplicated UUID into <secret_base><uuid>/auto/'
);
$Assert(
$Sub_Method->invoke(null, [], "https://user.umbrella-server.ir/{$Sample_Uuid}/", $Sample_Uuid)
=== "https://user.umbrella-server.ir/{$Sample_Uuid}/auto/",
'subscriptionUrl() must never double <uuid> when base already ends with <uuid>'
);
$Assert(
$Sub_Method->invoke(null, [], $Secret_Base, '') === '',
'subscriptionUrl() must return empty when no user UUID is provided (no public fallback)'
);

echo "app_gateway_new_user_test: OK\n";
