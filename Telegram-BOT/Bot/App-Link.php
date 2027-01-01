<?php
declare(strict_types=1);

require_once __DIR__ . '/Context.php';
require_once __DIR__ . '/../Core/App/System-Notifications.php';
require_once __DIR__ . '/Common.php';
require_once __DIR__ . '/../Core/App/App-Filter.php';
require_once __DIR__ . '/../Core/App/App-Bypass.php';
require_once __DIR__ . '/../Core/App/App-User-Settings.php';
require_once __DIR__ . '/../Core/App/App-Two-Step.php';
require_once __DIR__ . '/../Core/Database/Database.php';
require_once __DIR__ . '/../Core/Server/Umbrella-Panel.php';
require_once __DIR__ . '/../Core/Storage/Repository.php';
require_once __DIR__ . '/../Core/Telegram/Telegram.php';
require_once dirname(__DIR__) . '/Config/Environment.php';

final class AppFlow {
private function __construct() {
}

public static function menu(Context $Context): void {
$Account = self::account($Context);

if ($Account === null) {
$Text = \Helper::userGreeting($Context, 'فیلترشکن آمبرلا')
. \Helper::noticeBlock(
' اتصال برنامه به تلگرام',
'برای دیدن اطلاعات حساب و تنظیمات فیلتر، ابتدا در برنامه با همین شماره وارد شوید و ربات را باز کنید.',
'ℹ بعد از ورود اول، همه چیز به صورت خودکار اینجا نمایش داده می شود.'
) . \Helper::userFooter();
self::reply($Context, $Text, TelegramClient::inlineKeyboard([Menu::back('منوی قبلی', 'user_device_menu'), Menu::userHome()]));
return;
}

$Filter = AppFilter::load((string)$Account['uuid']);
$Summary = AppFilter::summary($Filter);
$Name = trim((string)($Account['name'] ?? '')) ?: 'کاربر آمبرلا';
$Usage = \Helper::formatGB((float)($Account['current_usage_GB'] ?? 0));
$Limit = \Helper::formatGB((float)($Account['usage_limit_GB'] ?? 0));
$Active = (bool)($Account['is_active'] ?? false);

$AccountPhone = (string)($Account['phone'] ?? '');
$AccountPhoneDisplay = method_exists('Helper', 'formatPhoneDisplay')
? \Helper::formatPhoneDisplay($AccountPhone)
: \Helper::toPersian($AccountPhone);
$Text = \Helper::userGreeting($Context, 'حساب آمبرلا')
. Menu::section('', 'حساب کاربری', [
'نام: ' . $Name,
'شماره: ' . $AccountPhoneDisplay,
'مصرف: ' . $Usage . ' از ' . $Limit,
'وضعیت: ' . ($Active ? 'فعال ' : 'غیرفعال '),
])
. $Summary
. \Helper::userFooter();
self::reply($Context, $Text, TelegramClient::inlineKeyboard([Menu::back('منوی قبلی', 'user_device_menu'), Menu::userHome()]));
}

public static function bypassMenu(Context $Context): void {
$Account = self::accountOrPrompt($Context);
if ($Account === null) return;
$Session = Repository::getUserSession($Context->UserId);
if (($Session['Flow'] ?? '') === 'app:bypass_domains') Repository::updateUserSession($Context->UserId, ['Flow' => null]);
$Settings = AppBypass::load((string)$Account['uuid']);
$Text = \Helper::userGreeting($Context, 'عبور مستقیم سایت ها')
. ' سایت های این فهرست از اینترنت عادی و خارج از فیلترشکن باز می شوند؛ نشانی واقعی شما برای آن ها قابل مشاهده است.' . "\n"
. 'سایت های ایرانی: ' . ($Settings['iran'] ? 'روشن' : 'خاموش') . "\n"
. 'تعداد دامنه: ' . count($Settings['domains']) . ' از ' . AppBypass::MAX_DOMAINS . "\n";
foreach (array_slice($Settings['domains'], 0, 20) as $Domain) $Text .= '• ' . self::safeDomainLabel($Domain) . "\n";
if (count($Settings['domains']) > 20) $Text .= '… بقیه در برنامه قابل مشاهده اند.' . "\n";
$Text .= 'کنترل محتوای فعال بر مسیر مستقیم اولویت دارد.' . \Helper::userFooter();
self::reply($Context, $Text, TelegramClient::inlineKeyboard([
[['text' => 'وارد کردن یا حذف لینک', 'callback_data' => 'app_bypass_add']],
[['text' => $Settings['iran'] ? 'سایت های ایرانی: روشن' : 'سایت های ایرانی: خاموش', 'callback_data' => 'app_bypass_iran']],
Menu::back('منوی قبلی', 'user_device_menu'), Menu::userHome(),
]));
}

public static function bypassIran(Context $Context): void {
$Account = self::accountOrPrompt($Context);
if ($Account === null) return;
$UUID = (string)$Account['uuid'];
$settings = AppBypass::load($UUID);
$settings['iran'] = !$settings['iran'];
AppBypass::save($UUID, $settings);
if ($Context->CallbackId !== null) TelegramClient::answerCallbackQuery($Context->CallbackId, 'ذخیره شد');
self::bypassMenu($Context);
}

public static function bypassDomainsStart(Context $Context): void {
if (self::accountOrPrompt($Context) === null) return;
Repository::updateUserSession($Context->UserId, ['Flow' => 'app:bypass_domains']);
self::reply($Context, \Helper::userGreeting($Context, 'وارد کردن لینک')
. "دامنه، لینک، IP یا CIDR را بفرستید. برای حذف، پیش از آن - بگذارید؛ نشانی های ثبت شده خارج از فیلترشکن باز می شوند.\nمثال: example.com یا 185.10.20.0/24 یا -example.com"
. \Helper::userFooter(), TelegramClient::inlineKeyboard([Menu::back('انصراف', 'app_bypass'), Menu::userHome()]));
}

public static function bypassDomainsInput(Context $Context, string $Text): void {
$Account = self::accountOrPrompt($Context);
if ($Account === null) return;
if (in_array(trim($Text), ['/cancel', 'انصراف', 'بازگشت'], true)) { self::bypassMenu($Context); return; }
$parsed = AppBypass::parseTargetsInput($Text);
if ($parsed['add'] === [] && $parsed['remove'] === []) {
TelegramClient::sendMessage($Context->ChatId, \Helper::userGreeting($Context, 'عبور مستقیم سایت ها') . 'دامنه یا IP معتبر پیدا نشد؛ دوباره بفرستید.' . \Helper::userFooter(), TelegramClient::inlineKeyboard([Menu::back('انصراف', 'app_bypass'), Menu::userHome()]));
return;
}
$UUID = (string)$Account['uuid'];
$settings = AppBypass::load($UUID);
$next = array_values(array_unique(array_merge(array_diff($settings['domains'], $parsed['remove']), $parsed['add'])));
if (count($next) > AppBypass::MAX_DOMAINS || $parsed['invalid'] !== []) {
TelegramClient::sendMessage($Context->ChatId, \Helper::userGreeting($Context, 'عبور مستقیم سایت ها') . 'دامنه نامعتبر یا تعداد بیش از ۲۰۰ است؛ هیچ تغییری ذخیره نشد.' . \Helper::userFooter(), TelegramClient::inlineKeyboard([Menu::back('انصراف', 'app_bypass'), Menu::userHome()]));
return;
}
$settings['domains'] = $next;
AppBypass::save($UUID, $settings);
self::bypassMenu($Context);
}

public static function nationalMenu(Context $Context): void {
$Account = self::accountOrPrompt($Context);
if ($Account === null) return;
$Settings = AppUserSettings::load((string)$Account['uuid']);
$On = !empty($Settings['national_internet_mode']);
$Text = \Helper::userGreeting($Context, 'حالت اینترنت ملی')
. 'وضعیت این انتخاب در حساب شما: ' . ($On ? 'روشن' : 'خاموش') . "\n\n"
. "این حالت برای زمانی است که اینترنت بین المللی محدود یا ناپایدار می شود. وقتی روشن باشد، برنامه هنگام اتصال مسیرهای جایگزین و آخرین پیکربندی سالمی را که پیش تر ذخیره کرده است هم امتحان می کند تا شانس برقراری اتصال بیشتر شود.\n\n"
. "*راهنمای استفاده:*\n"
. "• بهتر است پیش از شروع اختلال آن را روشن کنید تا برنامه فرصت ذخیره پیکربندی سالم را داشته باشد.\n"
. "• هنگام اختلال، اگر اتصال برقرار نشد یک بار اتصال را قطع و دوباره وصل کنید و کمی صبر کنید؛ تلاش دوباره برنامه ممکن است زمان ببرد.\n"
. "• برای سایت های داخلی می توانید از بخش «عبور مستقیم سایت ها» استفاده کنید تا بدون فیلترشکن باز شوند.\n\n"
. "محدودیت مهم: اگر اینترنت به طور کامل قطع شود یا فقط چند سایت داخلی مجاز باشند، هیچ برنامه ای نمی تواند به سرور خارجی وصل شود و این حالت هم در چنین وضعی اتصال ایجاد نمی کند.\n\n"
. 'این انتخاب در حساب شما ذخیره می شود و برنامه آن را در همگام سازی بعدی می خواند؛ کلید همین حالت داخل خود برنامه هم هست و هر دو یک انتخاب را نشان می دهند.'
. \Helper::userFooter();
self::reply($Context, $Text, TelegramClient::inlineKeyboard([
[['text' => $On ? 'خاموش کردن حالت اینترنت ملی' : 'روشن کردن حالت اینترنت ملی', 'callback_data' => 'app_national_toggle']],
[['text' => 'عبور مستقیم سایت ها', 'callback_data' => 'app_bypass']],
Menu::back('منوی قبلی', 'user_device_menu'), Menu::userHome(),
]));
}

public static function nationalToggle(Context $Context): void {
$Account = self::accountOrPrompt($Context);
if ($Account === null) return;
$UUID = (string)$Account['uuid'];
$Current = AppUserSettings::load($UUID);
$Saved = AppUserSettings::save($UUID, ['national_internet_mode' => empty($Current['national_internet_mode'])], 'bot');
if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, !empty($Saved['national_internet_mode']) ? 'حالت اینترنت ملی روشن و در حساب شما ذخیره شد.' : 'حالت اینترنت ملی خاموش و در حساب شما ذخیره شد.');
}
self::nationalMenu($Context);
}

public static function selectionMenu(Context $Context): void {
$Account = self::accountOrPrompt($Context);
if ($Account === null) return;
$Settings = AppUserSettings::load((string)$Account['uuid']);
$Mode = AppUserSettings::normalizeSelectionMode($Settings['server_selection_mode']);
$Text = \Helper::userGreeting($Context, 'حالت اتصال')
. 'حالت فعلی: ' . AppUserSettings::selectionLabel($Mode) . "\n\n"
. "*پروکسی پیش‌فرض:* پروکسی پیش‌فرض اشتراک بدون جابه‌جایی خودکار استفاده می‌شود.\n"
. "*سریع‌ترین:* سرور با کمترین پینگ انتخاب می‌شود.\n"
. "*پایدارترین:* پایدارترین سرور با کمترین نوسان انتخاب می‌شود.\n"
. "*پخش بار:* اتصال‌ها بین سرورهای سالم پخش می‌شوند.\n"
. "*اولین سالم:* اولین سرور سالم فهرست اشتراک انتخاب می‌شود.\n"
. "*بازی:* کمترین پینگ و نوسان برای بازی انتخاب می‌شود.\n"
. "*استریم:* سرور پایدار مناسب پخش ویدیو انتخاب می‌شود.\n"
. "*خودکار:* برنامه سرور پاسخ‌گوتر را انتخاب می‌کند.\n"
. "*هش پایدار:* همان سرور قبلی تا جای ممکن نگه داشته می‌شود.\n\n"
. 'این انتخاب در حساب شما ذخیره می‌شود و برنامه آن را در همگام‌سازی بعدی می‌خواند؛ اثر آن از اتصال بعدی دیده می‌شود.'
. \Helper::userFooter();
$Rows = [];
foreach (AppUserSettings::SELECTION_LABELS as $Key => $Label) {
$Rows[] = [['text' => $Label . ($Mode === $Key ? ' (فعلی)' : ''), 'callback_data' => 'app_selection:' . $Key]];
}
$Rows[] = Menu::back('منوی قبلی', 'user_device_menu');
$Rows[] = Menu::userHome();
self::reply($Context, $Text, TelegramClient::inlineKeyboard($Rows));
}

public static function selectionSet(Context $Context, string $Mode): void {
$Account = self::accountOrPrompt($Context);
if ($Account === null) return;
if (!in_array($Mode, AppUserSettings::SELECTION_MODES, true)) {
self::selectionMenu($Context);
return;
}
$Saved = AppUserSettings::save((string)$Account['uuid'], ['server_selection_mode' => $Mode], 'bot');
if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'شیوه انتخاب سرور روی «' . AppUserSettings::selectionLabel($Saved['server_selection_mode']) . '» ذخیره شد.');
}
self::selectionMenu($Context);
}

public static function resetSettingsAsk(Context $Context): void {
$Account = self::accountOrPrompt($Context);
if ($Account === null) return;
$UUID = (string)$Account['uuid'];
$Settings = AppUserSettings::load($UUID);
$Filter = AppFilter::load($UUID);
$Bypass = AppBypass::load($UUID);
$Text = \Helper::userGreeting($Context, 'بازنشانی تنظیمات')
. "با تأیید، تنظیمات همگام شده حساب شما به حالت پیش فرض برمی گردد:\n"
. '• حالت اینترنت ملی: خاموش (اکنون ' . (!empty($Settings['national_internet_mode']) ? 'روشن' : 'خاموش') . ")\n"
. '• شیوه انتخاب سرور: خودکار (اکنون ' . AppUserSettings::selectionLabel($Settings['server_selection_mode']) . ")\n"
. '• کنترل محتوا: خاموش و دسته ها و دامنه های سفارشی حذف می شوند (اکنون ' . \Helper::toPersian((string)count($Filter['custom_domains'])) . " دامنه سفارشی)\n"
. '• عبور مستقیم سایت ها: خاموش و فهرست آن حذف می شود (اکنون ' . \Helper::toPersian((string)count($Bypass['domains'])) . " مقصد)\n\n"
. "اشتراک، کیف پول، دستگاه های مجاز و تأیید دومرحله ای دست نمی خورند. تنظیمات محلی هر دستگاه، مانند پوسته برنامه، از داخل خود برنامه تغییر می کند و این بازنشانی آن ها را تغییر نمی دهد.\n\n"
. 'آیا بازنشانی انجام شود؟'
. \Helper::userFooter();
self::reply($Context, $Text, TelegramClient::inlineKeyboard([
[['text' => 'بله، بازنشانی شود', 'callback_data' => 'app_reset_settings_ok'], ['text' => 'انصراف', 'callback_data' => 'user_device_menu']],
Menu::userHome(),
]));
}

public static function resetSettingsConfirm(Context $Context): void {
$Account = self::accountOrPrompt($Context);
if ($Account === null) return;
$UUID = (string)$Account['uuid'];
AppUserSettings::reset($UUID);
AppFilter::save($UUID, ['enabled' => false, 'categories' => [], 'custom_domains' => ''], 'bot');
AppBypass::save($UUID, ['iran' => false, 'domains' => []]);
if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'تنظیمات همگام شده حساب شما بازنشانی شد.');
}
$Text = \Helper::userGreeting($Context, 'بازنشانی تنظیمات')
. "تنظیمات همگام شده حساب شما به حالت پیش فرض برگشت: حالت اینترنت ملی خاموش، شیوه انتخاب سرور خودکار، کنترل محتوا خاموش و عبور مستقیم بدون قانون.\n\n"
. 'برنامه این وضعیت را در همگام سازی بعدی می خواند؛ برای دیدن اثر آن، برنامه را باز کنید و اتصال را دوباره برقرار کنید.'
. \Helper::userFooter();
self::reply($Context, $Text, TelegramClient::inlineKeyboard([
Menu::back('منوی قبلی', 'user_device_menu'), Menu::userHome(),
]));
}

public static function settingsGuide(Context $Context): void {
$Text = \Helper::userGreeting($Context, 'راهنمای تنظیمات برنامه')
. "در ربات فقط تنظیماتی را می توانید تغییر دهید که به حساب شما مربوط اند و بین برنامه و ربات همگام می شوند:\n"
. "• کنترل محتوا و دامنه های سفارشی آن\n"
. "• عبور مستقیم سایت ها\n"
. "• حالت اینترنت ملی\n"
. "• شیوه انتخاب سرور (خودکار یا هش پایدار)\n"
. "• تأیید دومرحله ای ورود و دستگاه های مجاز\n"
. "• بازنشانی همین تنظیمات همگام شده\n\n"
. "تنظیمات مربوط به خود دستگاه، مانند پوسته و رنگ بندی، اجرای خودکار، اعلان ها و صدا، دی ان اس و جزئیات شبکه، فقط از صفحه تنظیمات داخل برنامه روی همان دستگاه تغییر می کنند و در ربات دکمه ای برای آن ها نیست؛ چون ربات به دستگاه شما دسترسی ندارد.\n\n"
. 'اگر برنامه وصل نمی شود، نخست حالت اینترنت ملی را روشن کنید، سپس اتصال را یک بار قطع و وصل کنید. اگر باز هم وصل نشد، از بخش پشتیبانی تیکت بفرستید و نام سیستم عامل و متن خطای برنامه را بنویسید.'
. \Helper::userFooter();
self::reply($Context, $Text, TelegramClient::inlineKeyboard([
[['text' => 'حالت اینترنت ملی', 'callback_data' => 'app_national']],
[['text' => 'حالت اتصال', 'callback_data' => 'app_selection']],
Menu::back('منوی قبلی', 'user_device_menu'), Menu::userHome(),
]));
}

public static function filterMenu(Context $Context): void {
$Account = self::accountOrPrompt($Context);

if ($Account === null) return;

self::clearFilterDomainFlow($Context);

$Settings = AppFilter::load((string)$Account['uuid']);
$Rows = [];
$Row = [];

foreach (AppFilter::BOT_CATEGORIES as $Key => $Label) {
$On = in_array($Key, $Settings['categories'], true);
$Row[] = ['text' => ($On ? ' ' : ' ') . $Label, 'callback_data' => 'app_filter_toggle:' . $Key];

if (count($Row) === 2) {
$Rows[] = $Row;
$Row = [];
}
}

if ($Row !== []) $Rows[] = $Row;

$Domain_Count = count($Settings['custom_domains']);
$Domain_Button = $Domain_Count > 0
? ' دامنه های سفارشی (' . $Domain_Count . ')'
: ' دامنه های سفارشی';
$Rows[] = [['text' => $Domain_Button, 'callback_data' => 'app_filter_domains']];

$Has_Rules = $Settings['categories'] !== [] || $Domain_Count > 0;
$Active = !empty($Settings['enabled']) && $Has_Rules;
$Rows[] = [[
'text' => $Active ? 'خاموش کردن کنترل محتوا' : 'روشن کردن کنترل محتوا',
'callback_data' => 'app_filter_toggle:enabled',
]];
$Rows[] = Menu::back('منوی قبلی', 'user_device_menu');
$Rows[] = Menu::userHome();

$Text = \Helper::userGreeting($Context, 'کنترل محتوا')
. AppFilter::summary($Settings)
. "\n\n"
. "ℹ دسته ها و دامنه های سفارشی ذخیره می شوند و فقط وقتی کلید اصلی کنترل محتوا روشن باشد روی اتصال برنامه اعمال می شوند؛ تغییر دسته یا دامنه کلید اصلی را روشن نمی کند."
. \Helper::userFooter();

self::reply($Context, $Text, TelegramClient::inlineKeyboard($Rows));
}

public static function filterToggle(Context $Context, string $Category): void {
$Account = self::accountOrPrompt($Context);

if ($Account === null) return;

$UUID = (string)$Account['uuid'];
if ($Category !== 'enabled' && !isset(AppFilter::BOT_CATEGORIES[$Category])) {
self::filterMenu($Context);
return;
}

if ($Category === 'enabled') {
$Current = AppFilter::load($UUID);
$Has_Rules = $Current['categories'] !== [] || $Current['custom_domains'] !== [];
$Want_Enable = empty($Current['enabled']) || !$Has_Rules;

if ($Want_Enable && !$Has_Rules) {
if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery(
$Context->CallbackId,
'ابتدا یک دسته را انتخاب کنید یا دامنه سفارشی اضافه کنید.',
true
);
}
self::filterMenu($Context);
return;
}

AppFilter::save($UUID, [
'enabled' => empty($Current['enabled']),
'categories' => $Current['categories'],
'custom_domains' => implode("\n", $Current['custom_domains']),
], 'bot');
}

else {
AppFilter::toggle($UUID, $Category, 'bot');
}

if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'ذخیره شد ');
}

self::filterMenu($Context);
}

public static function filterDomainsMenu(Context $Context, int $Page = 0, string $Notice = ''): void {
$Account = self::accountOrPrompt($Context, 'app_filter');

if ($Account === null) return;

self::clearFilterDomainFlow($Context);

$Settings = AppFilter::load((string)$Account['uuid']);
$Domains = array_values($Settings['custom_domains']);
$Total = count($Domains);
$Per_Page = AppFilter::DOMAINS_PER_PAGE;
$Page_Count = max(1, (int)ceil($Total / $Per_Page));
$Page = max(0, min($Page, $Page_Count - 1));
$Slice = array_slice($Domains, $Page * $Per_Page, $Per_Page);

$Text = \Helper::userGreeting($Context, 'دامنه های سفارشی کنترل محتوا')
. Menu::pageLabel($Page, $Page_Count);

if ($Notice !== '') {
$Text .= $Notice . "\n\n";
}

$Status_Line = !empty($Settings['enabled']) ? 'فعال روی اتصال' : 'ذخیره شده (کنترل محتوا خاموش)';
$Text .= "وضعیت: {$Status_Line}\n"
. "تعداد ثبت شده: {$Total} از " . AppFilter::MAX_CUSTOM_DOMAINS . " دامنه\n"
. "\n";

if ($Slice === []) {
$Text .= "هنوز دامنه سفارشی ثبت نشده است.\n"
. "با زدن « افزودن دامنه»، هر سایت دلخواه را همراه با تمام زیردامنه هایش مسدود کنید.\n";
} else {
$Start_Index = $Page * $Per_Page;
foreach ($Slice as $Offset => $Domain) {
$Safe_Domain = self::safeDomainLabel($Domain);
$Text .= ($Start_Index + $Offset + 1) . ". {$Safe_Domain}\n";
}
$Text .= "\nℹ برای حذف هر دامنه، دکمه  همان دامنه را بزنید.\n";
}

$Text .= \Helper::userFooter();

$Rows = [];
$Rows[] = [['text' => ' افزودن دامنه جدید', 'callback_data' => 'app_fdom_add']];

foreach ($Slice as $Domain) {
$Token = AppFilter::domainToken($Domain);
$Label = strlen($Domain) > 34 ? substr($Domain, 0, 31) . '...' : $Domain;
$Rows[] = [[
'text' => ' حذف ' . $Label,
'callback_data' => 'app_fdom_del:' . $Token . ':' . $Page,
]];
}

if ($Page_Count > 1) {
$Rows = array_merge($Rows, Menu::pages($Page, $Page_Count, 'app_fdom_page:'));
}

if ($Total > 0) {
$Rows[] = [['text' => ' حذف همه دامنه ها', 'callback_data' => 'app_fdom_clear']];
}

$Rows[] = Menu::back('منوی قبلی', 'app_filter');
$Rows[] = Menu::userHome();

self::reply($Context, $Text, TelegramClient::inlineKeyboard($Rows));
}

public static function filterDomainsStart(Context $Context): void {
$Account = self::accountOrPrompt($Context, 'app_filter');

if ($Account === null) return;

$Settings = AppFilter::load((string)$Account['uuid']);
if (count($Settings['custom_domains']) >= AppFilter::MAX_CUSTOM_DOMAINS) {
if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery(
$Context->CallbackId,
'ظرفیت دامنه های سفارشی پر شده است؛ ابتدا چند مورد را حذف کنید.',
true
);
}
self::filterDomainsMenu($Context);
return;
}

Repository::updateUserSession($Context->UserId, ['Flow' => 'app:filter_domains']);

if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'دامنه مورد نظر را ارسال کنید');
}

$Text = \Helper::userGreeting($Context, 'افزودن دامنه سفارشی')
. " دامنه یا نشانی سایتی که می خواهید در اتصال مسدود شود را ارسال کنید:\n"
. "\n"
. "• نمونه تکی: example.com\n"
. "• نمونه چندتایی: هر دامنه در یک خط یا جداشده با ویرگول\n"
. "• برای حذف سریع با متن، پیش از دامنه علامت - بگذارید (مانند -example.com)\n"
. "• هر دامنه همراه با تمام زیردامنه های آن مسدود و با برنامه ویندوز همگام می شود."
. \Helper::userFooter();

self::reply(
$Context,
$Text,
TelegramClient::inlineKeyboard([
Menu::back('انصراف و بازگشت', 'app_filter_domains'),
Menu::userHome(),
])
);
}

public static function filterDomainsInput(Context $Context, string $Text): void {
$Account = self::accountOrPrompt($Context, 'app_filter');

if ($Account === null) {
self::clearFilterDomainFlow($Context);
return;
}

$Trimmed = trim($Text);
if ($Trimmed === 'انصراف' || $Trimmed === 'بازگشت' || $Trimmed === '/cancel') {
self::filterDomainsMenu($Context);
return;
}

$Parsed = AppFilter::parseDomainsInput($Trimmed);
if ($Parsed['add'] === [] && $Parsed['remove'] === []) {
$Hint = \Helper::userGreeting($Context, 'دامنه نامعتبر')
. " هیچ دامنه معتبری در پیام شما شناسایی نشد.\n"
. "لطفاً نام دامنه را به صورت استاندارد ارسال کنید (مانند example.com یا site.org)."
. \Helper::userFooter();
TelegramClient::sendMessage(
$Context->ChatId,
$Hint,
TelegramClient::inlineKeyboard([
Menu::back('انصراف و بازگشت', 'app_filter_domains'),
Menu::userHome(),
])
);
return;
}

$Result = AppFilter::applyDomainChanges(
(string)$Account['uuid'],
$Parsed['add'],
$Parsed['remove'],
'bot'
);
self::clearFilterDomainFlow($Context);

$Lines = [];
if ($Result['added'] !== []) {
$Lines[] = ' ' . count($Result['added']) . ' دامنه اضافه شد: '
. implode('، ', array_map([self::class, 'safeDomainLabel'], array_slice($Result['added'], 0, 5)))
. (count($Result['added']) > 5 ? ' و ...' : '');
}
if ($Result['removed'] !== []) {
$Lines[] = ' ' . count($Result['removed']) . ' دامنه حذف شد: '
. implode('، ', array_map([self::class, 'safeDomainLabel'], array_slice($Result['removed'], 0, 5)))
. (count($Result['removed']) > 5 ? ' و ...' : '');
}
if ($Result['duplicates'] !== []) {
$Lines[] = 'ℹ ' . count($Result['duplicates']) . ' مورد از قبل در فهرست وجود داشت.';
}
if ($Result['skipped_limit'] !== []) {
$Lines[] = ' ' . count($Result['skipped_limit']) . ' مورد به دلیل پر شدن سقف ' . AppFilter::MAX_CUSTOM_DOMAINS . ' دامنه ثبت نشد.';
}
if ($Parsed['invalid'] !== []) {
$Lines[] = ' ' . count($Parsed['invalid']) . ' مورد نامعتبر نادیده گرفته شد.';
}
if ($Lines === []) {
$Lines[] = 'ℹ تغییری در فهرست دامنه ها ایجاد نشد (دامنه مورد نظر در فهرست نبود).';
}

self::filterDomainsMenu($Context, 0, implode("\n", $Lines));
}

public static function filterDomainDelete(Context $Context, string $Token, int $Page = 0): void {
$Account = self::accountOrPrompt($Context, 'app_filter');

if ($Account === null) return;

$Clean_Token = preg_replace('/[^a-f0-9]/', '', strtolower($Token)) ?? '';
$Result = $Clean_Token !== ''
? AppFilter::removeDomainByToken((string)$Account['uuid'], $Clean_Token, 'bot')
: ['removed' => null, 'settings' => AppFilter::load((string)$Account['uuid'])];

$Removed = $Result['removed'];
if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery(
$Context->CallbackId,
$Removed !== null ? "دامنه {$Removed} حذف شد " : 'این دامنه قبلاً حذف شده بود.',
false
);
}

self::filterDomainsMenu($Context, max(0, $Page));
}

public static function filterDomainsClearAsk(Context $Context): void {
$Account = self::accountOrPrompt($Context, 'app_filter');

if ($Account === null) return;

$Settings = AppFilter::load((string)$Account['uuid']);
$Count = count($Settings['custom_domains']);
if ($Count === 0) {
self::filterDomainsMenu($Context);
return;
}

if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'تأیید حذف همه دامنه ها');
}

$Text = \Helper::userGreeting($Context, 'تأیید حذف همه دامنه ها')
. " آیا مطمئن هستید تمام {$Count} دامنه سفارشی حذف شوند؟\n"
. "این تغییر بلافاصله با برنامه ویندوز همگام می شود."
. \Helper::userFooter();

self::reply(
$Context,
$Text,
TelegramClient::inlineKeyboard([
[
['text' => ' بله، همه حذف شوند', 'callback_data' => 'app_fdom_clear_ok'],
['text' => 'انصراف', 'callback_data' => 'app_filter_domains'],
],
Menu::userHome(),
])
);
}

public static function filterDomainsClearConfirm(Context $Context): void {
$Account = self::accountOrPrompt($Context, 'app_filter');

if ($Account === null) return;

AppFilter::clearDomains((string)$Account['uuid'], 'bot');
if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'تمام دامنه های سفارشی حذف شدند ');
}
self::filterDomainsMenu($Context, 0, ' تمام دامنه های سفارشی حذف شدند.');
}

private static function clearFilterDomainFlow(Context $Context): void {
$Session = Repository::getUserSession($Context->UserId);
if (is_array($Session) && (string)($Session['Flow'] ?? '') === 'app:filter_domains') {
Repository::updateUserSession($Context->UserId, ['Flow' => null]);
}
}

private static function safeDomainLabel(string $Domain): string {
return str_replace(['*', '_', '`', '[', ']'], ['＊', '＿', '｀', '［', '］'], $Domain);
}

public static function devices(Context $Context, int $Page = 0): void {
$Account = self::accountOrPrompt($Context, 'user_device_menu');

if ($Account === null) return;

$Database = \Database::getInstance();
if (class_exists('AppSchema') && method_exists('AppSchema', 'deduplicateTrustedDevices')) {
try {
\AppSchema::deduplicateTrustedDevices($Database, '', (string)$Account['uuid'], $Context->UserId);
} catch (\Throwable) {}
}
$Parameters = [(string)$Account['uuid'], $Context->UserId];
$Total = (int)$Database->scalar(
'SELECT COUNT(*) FROM `App_Devices` WHERE `Is_Trusted` = 1 AND (`User_UUID` = ? OR `Telegram_ID` = ?)',
$Parameters,
0
);

if ($Total <= 0) {
self::reply(
$Context,
\Helper::userGreeting($Context, 'دستگاه های من')
. 'هیچ دستگاه تایید شده ای ثبت نشده است.' . \Helper::userFooter(),
TelegramClient::inlineKeyboard([Menu::back('منوی قبلی', 'user_device_menu'), Menu::userHome()])
);
return;
}

$PageSize = 5;
$PageCount = max(1, (int)ceil($Total / $PageSize));
$Page = max(0, min($Page, $PageCount - 1));
$Offset = $Page * $PageSize;
$Rows = $Database->fetchAll(
'SELECT * FROM `App_Devices`
WHERE `Is_Trusted` = 1 AND (`User_UUID` = ? OR `Telegram_ID` = ?)
ORDER BY `Last_Seen_At` DESC LIMIT ? OFFSET ?',
[...$Parameters, $PageSize, $Offset]
);

$Text = \Helper::userGreeting($Context, 'دستگاه های من');
if ($PageCount > 1) {
$Text .= 'صفحه ' . \Helper::toPersian((string)($Page + 1))
. ' از ' . \Helper::toPersian((string)$PageCount) . "\n\n";
}

foreach ($Rows as $Index => $Row) {
$Platform_Raw = (string)($Row['Platform'] ?? '');
$Platform_Label = method_exists('Helper', 'formatPlatform') ? \Helper::formatPlatform($Platform_Raw) : $Platform_Raw;
$Ip_Label = \Helper::toPersian((string)($Row['Last_IP'] ?? ''));
$Text .= (\Helper::toPersian((string)($Offset + $Index + 1))) . ') '
. ' ' . (string)($Row['Device_Name'] ?? 'دستگاه')
. "\n  " . $Platform_Label
. ($Ip_Label !== '' ? "\n  " . $Ip_Label : '')
. "\n  تایید شده"
. "\n\n";
}

$Text .= 'ℹ برای لغو اعتماد یک دستگاه، دکمه آن را بزنید.' . \Helper::userFooter();
$Buttons = [];

foreach ($Rows as $Row) {
$Id = (string)$Row['Device_ID'];
$Buttons[] = [[
'text' => ' لغو اعتماد ' . mb_substr((string)($Row['Device_Name'] ?? $Id), 0, 20),
'callback_data' => 'app_device_revoke:' . substr($Id, 0, 24) . ':' . $Page,
]];
}

if ($PageCount > 1) {
$Navigation = [];
if ($Page > 0) {
$Navigation[] = ['text' => 'صفحه قبل', 'callback_data' => 'app_devices_page:' . ($Page - 1)];
}
if ($Page + 1 < $PageCount) {
$Navigation[] = ['text' => 'صفحه بعد', 'callback_data' => 'app_devices_page:' . ($Page + 1)];
}
$Buttons[] = $Navigation;
}

$Buttons[] = Menu::back('منوی قبلی', 'user_device_menu');
$Buttons[] = Menu::userHome();

self::reply($Context, $Text, TelegramClient::inlineKeyboard($Buttons));
}

public static function removeRevokedDevice(Context $Context, string $Device_Prefix, int $Page = 0): void {
$Account = self::accountOrPrompt($Context, 'user_device_menu');

if ($Account === null) return;

$Prefix = preg_replace('/[^A-Za-z0-9_-]/', '', $Device_Prefix) ?? '';

if ($Prefix === '') {
if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'شناسه دستگاه معتبر نیست', true);
}
return;
}

$Database = \Database::getInstance();
$Devices = $Database->fetchAll(
'SELECT `Device_ID` FROM `App_Devices`
WHERE `Device_ID` LIKE ? AND `Is_Trusted` = 0 AND (`User_UUID` = ? OR `Telegram_ID` = ?)',
[$Prefix . '%', (string)$Account['uuid'], $Context->UserId]
);

if ($Devices !== []) {
$Database->transaction(static function (\Database $Database) use ($Devices): void {
foreach ($Devices as $Device) {
$Device_Id = (string)$Device['Device_ID'];
$Database->execute('DELETE FROM `App_SignIn_Requests` WHERE `Device_ID` = ?', [$Device_Id]);
$Database->execute(
'UPDATE `App_Sessions` SET `Revoked_At` = CURRENT_TIMESTAMP
WHERE `Device_ID` = ? AND `Revoked_At` IS NULL',
[$Device_Id]
);
$Database->execute('DELETE FROM `App_Notifications` WHERE `Device_ID` = ?', [$Device_Id]);
$Database->execute(
'DELETE FROM `App_Devices` WHERE `Device_ID` = ? AND `Is_Trusted` = 0',
[$Device_Id]
);
}
});
}

if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery(
$Context->CallbackId,
$Devices !== [] ? ' دستگاه لغو اعتمادشده حذف شد.' : 'دستگاه از فهرست حذف شده است.'
);
}

self::devices($Context, $Page);
}

public static function revokeDevice(Context $Context, string $Device_Prefix, int $Page = 0): void {
$Account = self::accountOrPrompt($Context);

if ($Account === null) return;

$Prefix = preg_replace('/[^A-Za-z0-9_-]/', '', $Device_Prefix) ?? '';

if ($Prefix === '') {
if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'شناسه دستگاه معتبر نیست', true);
}
return;
}

if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'برای لغو دسترسی، تأیید نهایی لازم است.');
}

self::reply(
$Context,
\Helper::userGreeting($Context, 'تأیید لغو دستگاه')
. "آیا مطمئن هستید دسترسی این دستگاه را لغو کنید؟\n"
. "با تأیید، برنامه از حساب خارج می شود و برای استفاده دوباره باید مجدداً وارد شوید."
. \Helper::userFooter(),
TelegramClient::inlineKeyboard([[
['text' => ' بله، لغو دسترسی', 'callback_data' => 'app_device_revoke_confirm:' . $Prefix . ':' . $Page],
['text' => 'انصراف', 'callback_data' => 'app_devices_page:' . $Page],
], Menu::userHome()])
);
}

public static function confirmRevokeDevice(Context $Context, string $Device_Prefix, int $Page = 0): void {
$Account = self::accountOrPrompt($Context);

if ($Account === null) return;

$Prefix = preg_replace('/[^A-Za-z0-9_-]/', '', $Device_Prefix) ?? '';

if ($Prefix === '') {
if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'شناسه دستگاه معتبر نیست', true);
}
return;
}

$Database = \Database::getInstance();
$Devices = $Database->fetchAll(
'SELECT `Device_ID`, `User_UUID` FROM `App_Devices`
WHERE `Device_ID` LIKE ? AND `Is_Trusted` = 1 AND (`User_UUID` = ? OR `Telegram_ID` = ?)',
[$Prefix . '%', (string)$Account['uuid'], $Context->UserId]
);

if ($Devices === []) {
if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'دستگاه مجاز پیدا نشد یا قبلاً لغو شده است', true);
}
self::devices($Context, $Page);
return;
}

$Title = 'مجوز این دستگاه لغو شد';
$Body = 'به درخواست شما از تلگرام، دسترسی این دستگاه به نرم افزار آمبرلا لغو شد. از حساب خارج می شوید؛ برای استفاده دوباره باید با شماره موبایل و تایید تلگرام وارد شوید.';

$Notify_App = !method_exists($Context, 'isAdmin') || !$Context->isAdmin();
$Database->transaction(static function (\Database $Database) use ($Devices, $Title, $Body, $Notify_App): void {
foreach ($Devices as $Device) {
$Device_Id = (string)$Device['Device_ID'];
$User_UUID = (string)($Device['User_UUID'] ?? '');
if ($Notify_App) {
$Database->execute(
'INSERT INTO `App_Notifications` (`User_UUID`, `Device_ID`, `Title`, `Body`, `Level`)
VALUES (?, ?, ?, ?, ?)',
[$User_UUID !== '' ? $User_UUID : null, $Device_Id, $Title, $Body, 'warning']
);
}
$Database->execute(
'UPDATE `App_Devices` SET `Is_Trusted` = 0 WHERE `Device_ID` = ? AND `Is_Trusted` = 1',
[$Device_Id]
);
$Database->execute(
'UPDATE `App_Sessions` SET `Revoked_At` = CURRENT_TIMESTAMP
WHERE `Device_ID` = ? AND `Revoked_At` IS NULL',
[$Device_Id]
);
}
});

SystemNotifications::queue($Context->UserId, 'امنیت دستگاه', 'مجوز یکی از دستگاه های حساب شما لغو شد. اگر کار شما نبود، حساب را بررسی کنید.');
if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'مجوز لغو شد؛ برنامه از حساب خارج خواهد شد.');
}

self::devices($Context, $Page);
}

public static function notifications(Context $Context, int $Page = 0): void {
$Database = Database::getInstance();
$Where = 'WHERE `Device_ID` IN (SELECT `Device_ID` FROM `App_Devices` WHERE `Telegram_ID` = ?)';
$Total = (int)$Database->scalar('SELECT COUNT(*) FROM `App_Notifications` ' . $Where, [$Context->UserId], 0);
$PageCount = max(1, (int)ceil($Total / 3));
$Page = max(0, min($Page, $PageCount - 1));
$Rows = $Database->fetchAll('SELECT `ID`, `Title`, `Body`, `Level`, `Sent_At` FROM `App_Notifications` ' . $Where . ' ORDER BY `ID` DESC LIMIT ? OFFSET ?', [$Context->UserId, 3, $Page * 3]);
$Text = Helper::userGreeting($Context, 'اعلان های برنامه') . Menu::pageLabel($Page, $PageCount);
$Buttons = [];
if ($Rows === []) $Text .= 'اعلانی برای برنامه شما ثبت نشده است.';
foreach ($Rows as $Row) {
$Body = (string)($Row['Body'] ?? '');
$Text .= self::notificationText($Row, mb_substr($Body, 0, 650) . (mb_strlen($Body) > 650 ? '…' : ''));
if (mb_strlen($Body) > 650) {
$Buttons[] = [Menu::button('متن کامل اعلان #' . Helper::toPersian((string)$Row['ID']), 'app_notification:' . $Row['ID'] . ':' . $Page . ':0')];
}
}
$Buttons = array_merge($Buttons, Menu::pages($Page, $PageCount, 'app_notifications_page:'));
$Buttons[] = Menu::back('منوی قبلی', 'user_device_menu');
$Buttons[] = Menu::userHome();
self::reply($Context, $Text . Helper::userFooter(), TelegramClient::inlineKeyboard($Buttons));
}

public static function notificationView(Context $Context, int $Id, int $ListPage = 0, int $Part = 0): void {
$Row = Database::getInstance()->fetch('SELECT `ID`, `Title`, `Body`, `Level`, `Sent_At` FROM `App_Notifications` WHERE `ID` = ? AND `Device_ID` IN (SELECT `Device_ID` FROM `App_Devices` WHERE `Telegram_ID` = ?) LIMIT 1', [$Id, $Context->UserId]);
if ($Row === null) { self::notifications($Context, $ListPage); return; }
$Body = (string)($Row['Body'] ?? '');
$Count = max(1, (int)ceil(mb_strlen($Body) / 2200));
$Part = max(0, min($Part, $Count - 1));
$ListPage = max(0, $ListPage);
$Text = Helper::userGreeting($Context, 'متن اعلان') . Menu::pageLabel($Part, $Count)
. self::notificationText($Row, mb_substr($Body, $Part * 2200, 2200));
$Buttons = Menu::pages($Part, $Count, 'app_notification:' . $Id . ':' . $ListPage . ':');
$Buttons[] = Menu::back('اعلان ها', 'app_notifications_page:' . $ListPage);
$Buttons[] = Menu::userHome();
self::reply($Context, $Text, TelegramClient::inlineKeyboard($Buttons));
}

private static function notificationText(array $Row, string $Body): string {
$Safe = static fn(string $Value): string => htmlspecialchars(str_replace(['*', '`', '[', ']'], ['＊', '｀', '［', '］'], $Value), ENT_NOQUOTES | ENT_SUBSTITUTE, 'UTF-8');
$Icon = match((string)($Row['Level'] ?? '')) { 'warning' => '', 'error' => '', 'success' => '', default => '' };
$Sent_Raw = (string)($Row['Sent_At'] ?? '');
$Sent_Label = method_exists('Helper', 'formatDateTimeText') ? \Helper::formatDateTimeText($Sent_Raw) : \Helper::toPersian($Sent_Raw);
return $Icon . ' ' . $Safe(mb_substr((string)($Row['Title'] ?? ''), 0, 190)) . "\n"
. $Safe($Body) . "\n " . $Safe($Sent_Label) . "\n\n";
}

public static function twoStepMenu(Context $Context): void {
if (self::accountOrPrompt($Context, 'user_device_menu') === null) {
return;
}

self::renderTwoStep($Context);
}

public static function setTwoStep(Context $Context, bool $Enabled): void {
if (!AppTwoStep::globalEnabled()) {
if ($Context->IsCallback && $Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'تأیید دومرحله ای از پنل مدیریت غیرفعال شده است.', true);
}
self::renderTwoStep($Context);
return;
}

$Changed = AppTwoStep::enabled($Context->UserId) !== $Enabled;

if ($Changed) {
AppTwoStep::set($Context->UserId, $Enabled);
}

if ($Context->IsCallback && $Context->CallbackId !== null) {
$Message = $Changed
? ($Enabled ? 'تأیید دومرحله ای روشن شد.' : 'تأیید دومرحله ای خاموش شد.')
: 'ℹوضعیت تغییری نکرد.';
TelegramClient::answerCallbackQuery($Context->CallbackId, $Message, false);
}

self::renderTwoStep($Context);
}

private static function renderTwoStep(Context $Context): void {
$Global_On = AppTwoStep::globalEnabled();
if (!$Global_On) {
$Text = \Helper::userGreeting($Context, 'تأیید دومرحله ای ورود')
. " *تأیید دومرحله ای ورود به برنامه*\n"
. "وضعیت: غیرفعال (تنظیم شده از پنل مدیریت)\n"
. "\n"
. "ℹ در حال حاضر تأیید دومرحله ای تلگرامی از سوی مدیریت غیرفعال است و ورود به برنامه تنها با کد پیامکی انجام می شود؛ پس از هر ورود، اطلاعیه آن به تلگرام شما ارسال می گردد."
. \Helper::userFooter();

$Rows = [
Menu::back('منوی قبلی', 'user_device_menu'),
Menu::userHome(),
];
self::reply($Context, $Text, TelegramClient::inlineKeyboard($Rows));
return;
}

$On = AppTwoStep::enabled($Context->UserId);
$Text = \Helper::userGreeting($Context, 'تأیید دومرحله ای ورود')
. " *تأیید دومرحله ای ورود به برنامه*\n"
. 'وضعیت: ' . ($On ? 'فعال' : 'غیرفعال') . "\n"
. "\n"
. " فعال: بعد از کد پیامکی، جزئیات دستگاه (نام، سیستم عامل، آی پی و زمان) همین جا به تلگرام شما می آید و ورود فقط با زدن «خودم بودم» کامل می شود.\n\n"
. " غیرفعال: فقط کد پیامکی کافی است و دستگاه بلافاصله تأیید می شود؛ بعد از هر ورود، نتیجه به تلگرام شما اطلاع داده می شود.\n\n"
. ($On
? 'ℹ پیشنهاد می شود این گزینه روشن بماند.'
: ' با خاموش بودن این گزینه، هر کسی که کد پیامکی را ببیند می تواند وارد حساب شود.')
. \Helper::userFooter();

$Rows = $On
? [[['text' => 'غیرفعال کردن تأیید دومرحله ای', 'callback_data' => 'app_2fa_off']]]
: [[['text' => 'فعال کردن تأیید دومرحله ای', 'callback_data' => 'app_2fa_on']]];
$Rows[] = Menu::back('منوی قبلی', 'user_device_menu');
$Rows[] = Menu::userHome();
self::reply($Context, $Text, TelegramClient::inlineKeyboard($Rows));
}

public static function account(Context $Context): ?array {
$By_Telegram = \PanelClient::findByTelegramId($Context->UserId);
if ($By_Telegram !== null) return $By_Telegram;

$User = Repository::getUser($Context->UserId);
$Client_ID = trim((string)($User['Client_ID'] ?? ''));
if ($Client_ID !== '' && $Client_ID !== '_') {
return ['uuid' => $Client_ID, 'name' => (string)($User['Full_Name'] ?? ''), 'phone' => (string)($User['Phone'] ?? ''), 'telegram_id' => $Context->UserId, 'is_active' => true];
}
$Phone = \Helper::normalizePhone((string)($User['Phone'] ?? ''));
if ($Phone === '') return null;

$Found = \PanelClient::findByPhone($Phone);
if ($Found === null) return null;

$Panel_Telegram = (int)($Found['telegram_id'] ?? 0);
if ($Panel_Telegram > 0 && $Panel_Telegram !== $Context->UserId) return null;
$Uuid = trim((string)($Found['uuid'] ?? ''));
if ($Uuid !== '' && $Uuid !== '_') {
$Owner_ID = (int)(Repository::getUserByClientId($Uuid)['Telegram_ID'] ?? 0);
if ($Owner_ID > 0 && $Owner_ID !== $Context->UserId) return null;
}
return $Found;
}

private static function accountOrPrompt(Context $Context, string $Parent = 'user_device_menu'): ?array {
$Account = self::account($Context);

if ($Account === null) {
self::reply(
$Context,
\Helper::userGreeting($Context, 'حساب آمبرلا')
. \Helper::noticeBlock(
' حسابی پیدا نشد',
'برای دیدن این بخش، شماره موبایل شما باید در برنامه یا پنل ثبت شده باشد.'
) . \Helper::userFooter(),
TelegramClient::inlineKeyboard(Menu::userNav('منوی قبلی', $Parent))
);
}

return $Account;
}

private static function reply(Context $Context, string $Text, array $Markup = []): void {
if ($Context->IsCallback && $Context->MessageId !== null) {
try {
$EditMarkup = $Markup === [] ? ['inline_keyboard' => []] : $Markup;
$Result = TelegramClient::editMessageText($Context->ChatId, $Context->MessageId, $Text, $EditMarkup);
if (($Result['ok'] ?? false) === true || str_contains((string)($Result['description'] ?? ''), 'message is not modified')) return;
}

catch (Throwable) {
}
}

TelegramClient::sendMessage($Context->ChatId, $Text, $Markup);
}
}
?>
