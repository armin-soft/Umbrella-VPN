<?php
declare(strict_types=1);


require_once dirname(__DIR__) . '/Bot/Menu.php';

if (!function_exists('mb_strlen')) {
eval('function mb_strlen(string $Text): int { return count(preg_split("//u", $Text, -1, PREG_SPLIT_NO_EMPTY) ?: []); }');
}

if (!function_exists('mb_substr')) {
eval('function mb_substr(string $Text, int $Start, ?int $Length = null): string { $Chars = preg_split("//u", $Text, -1, PREG_SPLIT_NO_EMPTY) ?: []; $Slice = $Length === null ? array_slice($Chars, $Start) : array_slice($Chars, $Start, $Length); return implode("", $Slice); }');
}

const TEST_SEPARATOR = '➖➖➖➖➖➖➖➖➖';

function test_admin_footer(): string {
return "\n" . TEST_SEPARATOR . "\n👌جهت استفاده از امکانات مدیریت بر روی منوی مورد نظر کلیک کنید.";
}

function test_user_footer(): string {
return "\n" . TEST_SEPARATOR . "\n👌جهت استفاده از امکانات ربات بر روی منوی مورد نظر کلیک کنید.";
}

function test_keyboard(array $Rows): array {
$Clean = [];

foreach ($Rows as $Row) {
if (is_array($Row) && $Row !== []) $Clean[] = $Row;
}

return ['inline_keyboard' => $Clean];
}

final class MenuFooterTest {
private int $Passed = 0;
private array $Failures = [];

public function run(): void {
$this->test_footer_is_dropped_without_keyboard();
$this->test_footer_is_kept_with_real_menu();
$this->test_footer_is_dropped_for_navigation_only_keyboard();
$this->test_footer_is_kept_for_link_buttons();
$this->test_separator_length_is_uniform();
$this->test_navigation_button_labels_are_uniform();
$this->test_key_texts_keep_their_emoji();

if ($this->Failures !== []) {
fwrite(STDERR, "FAILURES (menu footer)\n");

foreach ($this->Failures as $Failure) {
fwrite(STDERR, ' - ' . $Failure . "\n");
}

fwrite(STDERR, count($this->Failures) . " failed, {$this->Passed} passed\n");
exit(1);
}

echo "OK menu footer tests ({$this->Passed} assertions)\n";
}

private function check(bool $Condition, string $Message): void {
if ($Condition) {
$this->Passed++;
return;
}

$this->Failures[] = $Message;
}

private function trim(string $Text, array $Markup): string {
if ($Text === '') return $Text;
if ($Markup !== [] && !Menu::isNavigationOnly($Markup)) return $Text;

return Menu::stripFooter($Text);
}

private function test_footer_is_dropped_without_keyboard(): void {
$Text = "🌹مدیریت گرامی آرمین اسکندری به بخش مجوز دستگاه کاربران خوش آمدید.\n📱چند دستگاه؟" . test_admin_footer();
$Out = $this->trim($Text, []);

$this->check(!str_contains($Out, 'جهت استفاده از امکانات'), 'footer removed when there is no keyboard');
$this->check(!str_contains($Out, TEST_SEPARATOR), 'separator removed together with the footer');
$this->check(str_contains($Out, 'چند دستگاه؟'), 'body content is untouched');
}

private function test_footer_is_kept_with_real_menu(): void {
$Text = "🌹مدیریت گرامی … خوش آمدید.\n🗂گروه های منو" . test_admin_footer();
$Markup = test_keyboard(Menu::rows([
[['👥کاربران و اعتبار', 'اعتبار حساب کاربری'], ['🚫مسدودیت کاربران', 'جرایم']],
]));

$Out = $this->trim($Text, $Markup);

$this->check(str_contains($Out, 'جهت استفاده از امکانات مدیریت'), 'footer kept when the keyboard has real options');
}

private function test_footer_is_dropped_for_navigation_only_keyboard(): void {
$Text = "🌹مدیریت گرامی … خوش آمدید.\n👌شناسه عددی یا شماره موبایل را بفرستید." . test_admin_footer();
$Home_Only = test_keyboard([Menu::adminHome()]);
$Back_And_Home = test_keyboard([
Menu::back('گزارش ها', 'منوی گزارش'),
Menu::adminHome(),
]);

foreach (['home only' => $Home_Only, 'back and home' => $Back_And_Home] as $Name => $Markup) {
$Out = $this->trim($Text, $Markup);
$this->check(!str_contains($Out, 'جهت استفاده از امکانات'), $Name . ': footer dropped');
$this->check(!str_contains($Out, TEST_SEPARATOR), $Name . ': separator dropped');
$this->check(str_contains($Out, 'شناسه عددی'), $Name . ': body kept');
}
}

private function test_footer_is_kept_for_link_buttons(): void {
$Text = "🌹کاربر گرامی … خوش آمدید.\n📣کانال ما" . test_user_footer();
$Markup = test_keyboard([
Menu::link('📣کانال تلگرام', 'https://t.me/umbrella'),
Menu::userHome()[0],
]);

$this->check(str_contains($this->trim($Text, $Markup), 'جهت استفاده از امکانات ربات'), 'link-only keyboard keeps the footer');
}

private function test_navigation_button_labels_are_uniform(): void {
$this->check(Menu::BACK_LABEL === '🔙بازگشت به منوی قبل', 'Menu::BACK_LABEL is «🔙بازگشت به منوی قبل»');
$this->check(Menu::HOME_LABEL === '🏠بازگشت به منوی اصلی', 'Menu::HOME_LABEL is «🏠بازگشت به منوی اصلی»');

$Files = glob(dirname(__DIR__) . '/Bot/*.php') ?: [];
$Allowed = ['🏠بازگشت به منوی مدیریت', '🔙بازگشت به منوی قبل', '🏠بازگشت به منوی اصلی', "'بازگشت به منوی اصلی'"];

foreach ($Files as $File) {
$Source = (string)file_get_contents($File);
$Lines = explode("\n", $Source);

foreach ($Lines as $Index => $Line) {
$Trimmed = trim($Line);
if (str_starts_with($Trimmed, '*') || str_starts_with($Trimmed, '//') || str_starts_with($Trimmed, '/*')) {
continue;
}

if (str_contains($Line, "'🔙بازگشت'") || str_contains($Line, '🏠منوی مدیریت') || str_contains($Line, '🏠منوی اصلی')) {
$this->check(false, basename($File) . ':' . ($Index + 1) . ': legacy back/home button label remains');
}

if (str_contains($Line, 'بازگشت به ')) {
$Cleaned = str_replace($Allowed, '', $Line);
if (str_contains($Cleaned, 'بازگشت به ')) {
$this->check(false, basename($File) . ':' . ($Index + 1) . ': a back button names a custom destination');
}
}
}
}
}

private function test_key_texts_keep_their_emoji(): void {
$Bot = '';

foreach (glob(dirname(__DIR__) . '/Bot/*.php') ?: [] as $File) {
$Bot .= (string)file_get_contents($File);
}

$Expect = [
'چند دستگاه برای هر کاربر مجاز باشد؟',
'👇شناسه را همین حالا بفرستید:',
'👌شناسه عددی تلگرام یا شماره موبایل کاربر را بفرستید.',
'ℹ️به صورت پیش فرض هر کاربر فقط روی یک دستگاه فعال است.',
'📲*دستگاه های فعال:*',
'👇چند دستگاه برای این حساب مجاز باشد؟',
'✅*انجام شد.*',
'🧑نام: ',
'📞شماره: ',
'📊مصرف: ',
'🚦وضعیت: ',
'💎*پلن های ثابت:*',
'📆حداقل روز: ',
'📦حداقل حجم: ',
'💰قیمت هر روز: ',
'🧮محاسبه بر اساس پلن ۱ ماهه',
'🙏با عرض پوزش اعتبار شما کافی نیست.',
'👛اعتبار کنونی: ',
'🎫تیکت ایجاد شد',
'✏️📝پاسخ خود را وارد کنید:',
'📝موضوع تیکت را وارد کنید:',
'📝توضیحات یا عکس، ویدیو، فایل',
'🇮🇷ایران - تومان',
'🪫📴با عرض پوزش ربات در دسترس نمی باشد.',
'🔒برای استفاده از امکانات ربات باید عضو کانال شوید.',
'💳موجودی کیف پول: ',
'⏳زمان باقیمانده اشتراک: ',
'📌وضعیت فعلی: ',
'⏳برای جلوگیری از قطع',
'⏳اشتراک شما به صورت خودکار',
'🔁لطفاً چند لحظه دیگر دوباره تلاش کنید.',
'⌛️این درخواست',
'🚫⭕️هیچ کاربر فعالی وجود ندارد',
];

foreach ($Expect as $Text) {
$this->check(str_contains($Bot, $Text), 'the emoji of «' . mb_substr($Text, 0, 32) . '» is still there');
}
}

private function test_separator_length_is_uniform(): void {
$Files = glob(dirname(__DIR__) . '/Bot/*.php') ?: [];
$Files[] = dirname(__DIR__) . '/Core/Support/Helper.php';

foreach ($Files as $File) {
$Source = (string)file_get_contents($File);

if (preg_match('/➖{10,}/u', $Source) === 1) {
$this->check(false, basename($File) . ': a separator longer than nine dashes is left');
}
}

$this->check(substr_count(test_admin_footer(), '➖') === 9, 'admin footer uses the nine-dash separator');
}
}

(new MenuFooterTest())->run();
