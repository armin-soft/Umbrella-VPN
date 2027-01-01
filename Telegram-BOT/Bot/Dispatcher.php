<?php
declare(strict_types=1);

require_once __DIR__ . '/Context.php';
require_once __DIR__ . '/../Core/App/System-Notifications.php';
require_once __DIR__ . '/Ticket-Media.php';
require_once __DIR__ . '/Common.php';
require_once __DIR__ . '/Admin.php';
require_once __DIR__ . '/User.php';
require_once __DIR__ . '/Profile.php';
require_once __DIR__ . '/App-Link.php';
require_once __DIR__ . '/../Core/App/App-Gateway.php';
require_once __DIR__ . '/Subscription.php';
require_once __DIR__ . '/../Core/Storage/Repository.php';
require_once __DIR__ . '/../Core/Support/Bot-Config.php';

final class Dispatcher {
private const ROUTES = [
'منوی خدمات ربات' => [UserFlow::class, 'serviceMenu'],
'user_subscriptions_menu' => [UserFlow::class, 'subscriptionsMenu'],
'user_wallet_menu' => [UserFlow::class, 'walletMenu'],
'user_commerce_menu' => [UserFlow::class, 'commerceMenu'],
'user_account_menu' => [UserFlow::class, 'accountMenu'],
'user_device_menu' => [UserFlow::class, 'deviceMenu'],
'user_security_shield' => [UserFlow::class, 'securityShieldMenu'],
'user_security_menu' => [UserFlow::class, 'accountMenu'],
'user_stats_menu' => [UserFlow::class, 'statsMenu'],
'app_download_menu' => [UserFlow::class, 'appDownloadMenu'],
'app_download_windows' => [UserFlow::class, 'appDownloadWindows'],
'app_download_android' => [UserFlow::class, 'appDownloadAndroid'],
'app_download_macos' => [UserFlow::class, 'appDownloadMenu'],
'منوی پشتیبانی' => [UserFlow::class, 'supportMenu'],
'گزارش مصرف' => [UserFlow::class, 'usageAnalytics'],
'ویرایش و ثبت پروفایل' => [ProfileFlow::class, 'begin'],
'ویرایش پروفایل' => [ProfileFlow::class, 'begin'],
'اشتراک من' => [UserFlow::class, 'subscriptionsMenu'],
'اشتراک رایگان اول' => [SubscriptionFlow::class, 'freePlan'],
'اشتراک نوروزی اول' => [SubscriptionFlow::class, 'nowruzPlan'],
'اشتراک آماده' => [SubscriptionFlow::class, 'readyPlansMenu'],
'اشتراک دلخواه' => [SubscriptionFlow::class, 'customPlansMenu'],
'ساخت اشتراک دلخواه' => [SubscriptionFlow::class, 'startCustomPlan'],
'حجم اشتراک دلخواه' => [SubscriptionFlow::class, 'startCustomPlanGB'],
'تایید اشتراک دلخواه' => [SubscriptionFlow::class, 'confirmCustomPlanCallback'],
'مدیریت' => [AdminFlow::class, 'menu'],
'admin_devices_menu' => [AdminFlow::class, 'devicesMenu'],
'admin_user_monitor' => [AdminFlow::class, 'userMonitorList'],
'admin_content_filter' => [AdminFlow::class, 'globalContentFilterMenu'],
'admin_gfilter_domains' => [AdminFlow::class, 'globalContentFilterDomainsMenu'],
'admin_gfilter_add' => [AdminFlow::class, 'globalContentFilterDomainsStart'],
'admin_gfilter_clear' => [AdminFlow::class, 'globalContentFilterClearAsk'],
'admin_gfilter_clear_ok' => [AdminFlow::class, 'globalContentFilterClearConfirm'],
'admin_accounts_menu' => [AdminFlow::class, 'accountsMenu'],
'admin_support_menu' => [AdminFlow::class, 'supportMenu'],
'admin_subscriptions_menu' => [AdminFlow::class, 'subscriptionsMenu'],
'admin_app_announcement' => [AdminFlow::class, 'appAnnouncementMenu'],
'admin_ann_toggle' => [AdminFlow::class, 'appAnnouncementToggle'],
'admin_ann_republish' => [AdminFlow::class, 'appAnnouncementRepublish'],
'admin_ann_reset' => [AdminFlow::class, 'appAnnouncementReset'],
'admin_ann_schedule' => [AdminFlow::class, 'appAnnouncementScheduleMenu'],
'admin_ann_start_now' => [AdminFlow::class, 'appAnnouncementStartNow'],
'admin_promo_announcement' => [AdminFlow::class, 'promoAnnouncementMenu'],
'admin_promo_toggle' => [AdminFlow::class, 'promoAnnouncementToggle'],
'admin_promo_republish' => [AdminFlow::class, 'promoAnnouncementRepublish'],
'admin_promo_reset' => [AdminFlow::class, 'promoAnnouncementReset'],
'admin_promo_schedule' => [AdminFlow::class, 'promoAnnouncementScheduleMenu'],
'admin_promo_start_now' => [AdminFlow::class, 'promoAnnouncementStartNow'],
'admin_promo_clear_image' => [AdminFlow::class, 'promoAnnouncementClearImage'],
'admin_promo_preview' => [AdminFlow::class, 'promoAnnouncementPreview'],
'admin_promo_editor' => [AdminFlow::class, 'promoAnnouncementEditorMenu'],
'admin_promo_new' => [AdminFlow::class, 'promoAnnouncementNew'],
'admin_promo_delete_ask' => [AdminFlow::class, 'promoAnnouncementDeleteAsk'],
'admin_promo_delete' => [AdminFlow::class, 'promoAnnouncementDelete'],
'آمار کلی' => [AdminFlow::class, 'globalStats'],
'تنظیمات' => [AdminFlow::class, 'menu'],
'اعتبار حساب کاربری' => [AdminFlow::class, 'creditMenu'],
'پیکربندی سرور' => [AdminFlow::class, 'serverConfig'],
'اطلاعات سرور' => [AdminFlow::class, 'serverHealthMenu'],
'همگام سازی سرور' => [AdminFlow::class, 'serverSyncMenu'],
'عملیات کلاینت سرور' => [AdminFlow::class, 'serverClientsMenu'],
'بروز رسانی' => [AdminFlow::class, 'updateMenu'],
'جرایم' => [AdminFlow::class, 'crimes'],
'رتبه بندی' => [AdminFlow::class, 'userRanking'],
'گزارش روزانه' => [AdminFlow::class, 'dailyReport'],
];
private function __construct() {
}

public static function dispatch(Context $Context): void {
if (isset($Context->Raw['chat_member'])) {
require_once __DIR__ . '/Scheduler.php';
Scheduler::channelMembershipChanged($Context->Raw);
return;
}
if ($Context->UserId <= 0) return;
if (isset($Context->Raw['edited_message']) && !isset($Context->Raw['message'])) return;
if (!$Context->IsPrivateChat) return;
$Context->saveUser();

if (!$Context->isAdmin() && Repository::isBlocked($Context->UserId)) {
self::blockNotice($Context);
return;
}

if (!$Context->isAdmin() && Common::isRobotOn()) {
$Callback = trim((string)$Context->CallbackData);
$Text = trim((string)$Context->Text);
$Is_Start = $Callback === 'start' || $Callback === '/start'
|| mb_strtolower($Callback) === 'start'
|| $Text === '/start' || mb_strtolower($Text) === 'start'
|| preg_match('/^\/start(?:@\w+)? app_[a-f0-9]{32}$/D', $Text) === 1
|| $Callback === 'بررسی عضویت کانال'
|| str_starts_with($Callback, 'app_approve:')
|| str_starts_with($Callback, 'app_deny:');

if (!$Is_Start && !UserFlow::checkChannelMembershipCached($Context->UserId)) {
self::channelGuard($Context);
return;
}
}

if (!$Context->isAdmin() && !Common::isRobotOn()) {
self::robotOffNotice($Context);
return;
}

if ($Context->IsCallback) {
try {
self::routeCallback($Context);
}

catch (Throwable $Error) {
self::reportDispatchError($Context, 'Callback', $Error);
}

return;
}

try {
self::routeMessage($Context);
}

catch (Throwable $Error) {
self::reportDispatchError($Context, 'Message', $Error);
}
}

private static function reportDispatchError(Context $Context, string $Type, Throwable $Error): void {
error_log('[Umbrella-Bot][Dispatch-' . $Type . '] ' . get_class($Error) . ': ' . $Error->getMessage() . ' @ ' . basename($Error->getFile()) . ':' . $Error->getLine());

if ($Context->ChatId > 0) {
try {
TelegramClient::sendMessage($Context->ChatId, Helper::userGreeting($Context, 'خطا') . "خطای موقت در پردازش درخواست رخ داد.\n\nلطفاً چند لحظه دیگر دوباره تلاش کنید." . Helper::userFooter());
}

catch (Throwable) {
}
}
}

private static function channelGuard(Context $Context): void {
$Channel_Url = BotConfig::getChannelUrl();
$Greeting = Common::greet($Context, 'عضویت در کانال');
$User = Repository::getUser($Context->UserId);
$Client_ID = (string)($User['Client_ID'] ?? '');
$Has_Client = $Client_ID !== '' && $Client_ID !== '_';
$Markup = TelegramClient::inlineKeyboard([
[['text' => 'عضویت در کانال', 'url' => $Channel_Url]],
]);
if (class_exists('ChannelMembership') && method_exists('ChannelMembership', 'markPendingJoin')) {
ChannelMembership::markPendingJoin(
$Context->UserId,
$Context->ChatId,
($Context->IsCallback && $Context->MessageId !== null) ? $Context->MessageId : null
);
}

if (!$Has_Client) {
$Text = $Greeting . Helper::noticeBlock(
'جهت استفاده از امکانات ربات باید عضو کانال شوید.',
'علت:عدم عضویت در کانال اطلاع رسانی',
'پس از عضویت در کانال، ربات به صورت خودکار عضویت شما را بررسی و دسترسی را فعال می کند.'
) . Helper::userFooter();
}

else {
$Grace_Seconds = Environment::getChannelGraceSeconds();
$Grace_Started_At = (int)($User['Channel_Grace_Started_At'] ?? 0);

if ($Grace_Started_At <= 0) {
Repository::updateUser($Context->UserId, ['Channel_Grace_Started_At' => time()]);
$Grace_Started_At = time();
}

$Elapsed = time() - $Grace_Started_At;
$Remaining = $Grace_Seconds - $Elapsed;
$Minutes = (int)ceil(max(0, $Remaining) / 60);
$Hours = (int)floor($Minutes / 60);
$Mins = $Minutes % 60;
$Remaining_Label = $Hours > 0
? Helper::toPersian((string)$Hours) . " ساعت و " . Helper::toPersian((string)$Mins) . " دقیقه"
: Helper::toPersian((string)$Minutes) . " دقیقه";
$Text = $Greeting . Helper::noticeBlock(
'شما از کانال اطلاع رسانی خارج شده اید.',
"علت:عدم عضویت در کانال اطلاع رسانی\n"
. "مهلت باقیمانده: *{$Remaining_Label}*\n"
. 'پس از عضویت مجدد، ربات خودش به صورت خودکار دسترسی شما را فعال می کند؛ در غیر این صورت کلاینت شما به طور خودکار قطع خواهد شد.'
) . Helper::userFooter();
}

if (!method_exists(Repository::class, 'claimDailyNotice') || Repository::claimDailyNotice('channel_warn_app', $Context->UserId)) {
SystemNotifications::queue($Context->UserId, 'عضویت کانال', 'شما عضو کانال اطلاع رسانی نیستید؛ برای جلوگیری از قطع سرویس عضو شوید.', 'channel-warning:' . (int)($Grace_Started_At ?? 0) . ':first', 'warning');
}
if ($Context->IsCallback && $Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'ابتدا عضو کانال شوید.', true);
}

if ($Context->IsCallback && $Context->MessageId !== null) {
try { TelegramClient::editMessageText($Context->ChatId, $Context->MessageId, $Text, $Markup); } catch (Throwable) {
TelegramClient::sendMessage($Context->ChatId, $Text, $Markup);
}

return;
}

TelegramClient::sendMessage($Context->ChatId, $Text, $Markup);
}

private static function robotOffNotice(Context $Context): void {
$Text = Helper::userGreeting($Context, 'وضعیت ربات')
. Helper::noticeBlock(
'ربات در دسترس نمی باشد.',
'علت:ربات جهت بروزرسانی موقتاً خاموش می باشد.',
'ℹلطفاً کمی بعد دوباره تلاش کنید.'
) . Helper::userFooter();
$Markup = TelegramClient::inlineKeyboard([
[['text' => '‍ارتباط با پشتیبانی (آرمین سافت)', 'url' => BotConfig::getSupportUrl()]],
]);

if ($Context->IsCallback && $Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'ربات خاموش است.', true);
}

if ($Context->IsCallback && $Context->MessageId !== null) {
try { TelegramClient::editMessageText($Context->ChatId, $Context->MessageId, $Text, $Markup); return; } catch (Throwable) {}
}

TelegramClient::sendMessage($Context->ChatId, $Text, $Markup);
}

private static function blockNotice(Context $Context): void {
$User = Repository::getUser($Context->UserId);
$Name = trim((string)($User['Full_Name'] ?? ''));

if ($Name === '') {
$Name = $Context->profileName();
}

$Text = Helper::userGreeting($Context, 'وضعیت حساب کاربری')
. Helper::noticeBlock(
'با عرض پوزش کاربر ' . $Name . ' به طور دائمی مسدود شده اید.',
'علت:ارسال کلمات رکیک و نقض قوانین اخلاقی',
'ℹاگر فکر می کنید اشتباهی رخ داده است به پشتیبانی مراجعه کنید.'
) . Helper::userFooter();

$Markup = TelegramClient::inlineKeyboard([
[['text' => '‍ارتباط با پشتیبانی (آرمین سافت)', 'url' => BotConfig::getSupportUrl()]],
]);

if ($Context->IsCallback && $Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'شما مسدود شده اید.', true);
}

if ($Context->IsCallback && $Context->MessageId !== null) {
try { TelegramClient::editMessageText($Context->ChatId, $Context->MessageId, $Text, $Markup); } catch (Throwable) {
TelegramClient::sendMessage($Context->ChatId, $Text, $Markup);
}

return;
}

TelegramClient::sendMessage($Context->ChatId, $Text, $Markup);
}

private static function routeCallback(Context $Context): void {
try {
self::routeCallbackInner($Context);
}

catch (Throwable $E) {
error_log('[Umbrella-Bot][Callback] ' . $E->getMessage());
TelegramClient::sendMessage($Context->ChatId, Helper::userGreeting($Context, 'خطا') . "خطایی در پردازش درخواست رخ داد.\n\nلطفاً چند لحظه دیگر دوباره تلاش کنید." . Helper::userFooter());
}
}

private static function routeCallbackInner(Context $Context): void {
$Data = trim((string)$Context->CallbackData);
$SessionFlow = (string)(Repository::getUserSession($Context->UserId)['Flow'] ?? '');
if (str_starts_with($SessionFlow, 'app:device_photo:') || in_array($SessionFlow, ['user:ticket_reply_text', 'admin:ticket_reply_text'], true)) {
Repository::updateUserSession($Context->UserId, ['Flow' => null, 'Temp_Ticket_ID' => null]);
}

if ($Data === '' || $Data === 'start' || $Data === '/start') {
UserFlow::start($Context);
return;
}

if (preg_match('/^app_link:([a-f0-9]{32})$/D', $Data, $Match) === 1) {
AppBotLink::confirm($Context, $Match[1]);
return;
}

if (str_starts_with($Data, 'app_approve:') || str_starts_with($Data, 'app_deny:')) {
self::answerAppChallenge($Context, $Data);
return;
}

if (in_array($Data, ['اشتراک رایگان اول', 'اشتراک نوروزی اول', 'اشتراک آماده', 'اشتراک دلخواه', 'ساخت اشتراک دلخواه', 'حجم اشتراک دلخواه', 'تایید اشتراک دلخواه'], true)
|| str_starts_with($Data, 'خرید اشتراک ')
|| str_starts_with($Data, 'حجم اشتراک دلخواه|')) {
$Current_User = Repository::getUser($Context->UserId) ?? [];
if (UserFlow::hasActiveMenuSubscription($Current_User)) {
UserFlow::subscriptionsMenu($Context);
return;
}
}

if (isset(self::ROUTES[$Data])) {
call_user_func(self::ROUTES[$Data], $Context);
return;
}

if (str_starts_with($Data, 'خرید اشتراک ')) {
SubscriptionFlow::payPlan($Context);
return;
}

$Matched = match($Data) {
'ایجاد کلاینت' => SubscriptionFlow::retryCreation($Context),
'بررسی پرداخت' => SubscriptionFlow::verifyPayment($Context),
'پرداخت کسری کیف پول' => SubscriptionFlow::payTopup($Context),
'شارژ اعتبار حساب کاربری' => SubscriptionFlow::walletTopupStart($Context),
'لغو شارژ اعتبار' => SubscriptionFlow::walletTopupCancel($Context),
'افزایش اعتبار اول' => AdminFlow::startInput($Context, 'admin:credit_add_uid', 'شناسه عددی یا شماره موبایل کاربر مورد نظر را وارد کنید.'),
'کسر اعتبار اول' => AdminFlow::startInput($Context, 'admin:credit_sub_uid', 'شناسه عددی یا شماره موبایل کاربر مورد نظر را وارد کنید.'),
'مشاهده اعتبار اول' => AdminFlow::startInput($Context, 'admin:view_uid', 'شناسه عددی یا شماره موبایل کاربر مورد نظر را وارد کنید.'),
'مشاهده مسدودی ها' => AdminFlow::blockedList($Context),
'مسدودیت اول' => AdminFlow::startInput($Context, 'admin:block_uid', 'شناسه عددی یا شماره موبایل کاربر مورد نظر را وارد کنید.'),
'رفع مسدودیت اول' => AdminFlow::startInput($Context, 'admin:unblock_uid', 'شناسه عددی یا شماره موبایل کاربر مورد نظر را وارد کنید.'),
'فعالسازی کلاینت اول' => AdminFlow::startInput($Context, 'admin:activate_uid', 'شناسه عددی یا شماره موبایل کاربر مورد نظر را وارد کنید.'),
'غیر فعالسازی کلاینت اول' => AdminFlow::startInput($Context, 'admin:deactivate_uid', 'شناسه عددی یا شماره موبایل کاربر مورد نظر را وارد کنید.'),
'حذف کاربر اول' => AdminFlow::startInput($Context, 'admin:delete_uid', 'شناسه عددی یا شماره موبایل کاربر مورد نظر را وارد کنید.'),
'تایید حذف کاربر' => AdminFlow::deleteUserConfirm($Context),
'بروز رسانی داده های کاربران اول' => AdminFlow::askUpdateUserData($Context),
'admin_users_auto_sync' => AdminFlow::autoUpdateAllUsers($Context),
'admin_db_full_sync' => AdminFlow::askFullServerSync($Context),
'admin_db_full_sync_go' => AdminFlow::runFullServerSync($Context),
'admin_users_single_sync' => AdminFlow::askSingleUserData($Context),
'ارسال پیامک همگانی اول' => AdminFlow::broadcastMenu($Context),
'پیام همگانی' => AdminFlow::broadcastMenu($Context),
'اطلاع رسانی همگانی اول' => AdminFlow::broadcastMenu($Context),
'ارسال پیامک همگانی تلگرام اول' => AdminFlow::startInputBroadcast($Context, 'telegram', 'متن ارسال پیامک همگانی (تلگرام) را وارد کنید.'),
'ارسال پیامک همگانی پیامک اول' => AdminFlow::startInputBroadcast($Context, 'sms', 'متن ارسال پیامک همگانی (پیامک) را وارد کنید.'),
'ارسال پیامک همگانی هر دو اول' => AdminFlow::startInputBroadcast($Context, 'both', 'متن ارسال پیامک همگانی (تلگرام + پیامک) را وارد کنید.'),
'ارسال پیامک تکی تلگران اول' => AdminFlow::startInputSingleSmsUid($Context, 'telegram'),
'ارسال پیامک تکی پیامک اول' => AdminFlow::startInputSingleSmsUid($Context, 'sms'),
'ارسال پیامک تکی هر دو اول' => AdminFlow::startInputSingleSmsUid($Context, 'both'),
'اطلاع رسانی تلگران اول' => AdminFlow::startInputNotifyUid($Context, 'telegram'),
'اطلاع رسانی پیامک اول' => AdminFlow::startInputNotifyUid($Context, 'sms'),
'اطلاع رسانی هر دو اول' => AdminFlow::startInputNotifyUid($Context, 'both'),
'افزودن نسخه جدید اول' => AdminFlow::startInput($Context, 'admin:version_number', 'شماره نسخه جدید ربات را وارد کنید.'),
'اطلاع رسانی اول' => AdminFlow::notifySingleMenu($Context),
'اطلاع رسانی سرور' => AdminFlow::serverNotifyMenu($Context),
'اطلاع رسانی' => AdminFlow::serverNotifyMenu($Context),
'اطلاع رسانی سفارشی اول' => AdminFlow::serverNotifyCustomStart($Context),
'اطلاع رسانی عدم استفاده' => AdminFlow::serverNotifyIdle($Context),
'تایید اطلاع رسانی غیرفعال' => AdminFlow::serverNotifyIdleSend($Context),
'منوی کاربران' => AdminFlow::usersMenu($Context),
'admin_devices' => AdminFlow::appDevicesMenu($Context),
'admin_users' => AdminFlow::accountUsers($Context),
'منوی سیستم' => AdminFlow::systemMenu($Context),
'دیتابیس' => AdminFlow::databaseMenu($Context),
'پشتیبان گیری دیتابیس' => AdminFlow::databaseBackup($Context),
'تنظیم مجدد دیتابیس' => AdminFlow::databaseReset($Context),
'تایید تنظیم مجدد دیتابیس' => AdminFlow::databaseResetConfirm($Context),
'منوی گزارش' => AdminFlow::reportMenu($Context),
'منوی پیامک' => AdminFlow::smsMenu($Context),
'گزارش مالی' => AdminFlow::financialReport($Context),
'مدیریت تیکت ها' => AdminFlow::ticketAdminMenu($Context),
'لیست تیکت باز' => AdminFlow::ticketAdminList($Context),
'ارسال پیامک تکی اول' => AdminFlow::singleSmsMenu($Context),
'منقضی اشتراک اول' => AdminFlow::startInput($Context, 'admin:expire_uid', 'شناسه عددی یا شماره موبایل کاربر مورد نظر را وارد کنید.'),
'بروز رسانی میزان استفاده اول' => AdminFlow::updateAllUsages($Context),
'وضعیت سرور' => AdminFlow::serverStatus($Context),
'سرویس های سرور' => AdminFlow::serverServices($Context),
'بررسی عضویت کانال' => UserFlow::recheckChannelMembership($Context),
'حساب آمبرلا' => AppFlow::menu($Context),
'برنامه آمبرلا' => AppFlow::menu($Context),
'app_menu' => AppFlow::menu($Context),
'app_device_info' => UserFlow::deviceMenu($Context),
'app_filter' => AppFlow::filterMenu($Context),
'app_national' => AppFlow::nationalMenu($Context),
'app_national_toggle' => AppFlow::nationalToggle($Context),
'app_selection' => AppFlow::selectionMenu($Context),
'app_reset_settings' => AppFlow::resetSettingsAsk($Context),
'app_reset_settings_ok' => AppFlow::resetSettingsConfirm($Context),
'app_settings_guide' => AppFlow::settingsGuide($Context),
'app_2fa' => AppFlow::twoStepMenu($Context),
'app_2fa_on' => AppFlow::setTwoStep($Context, true),
'app_2fa_off' => AppFlow::setTwoStep($Context, false),
'admin_2fa_menu' => AdminFlow::twoStepMenu($Context),
'admin_2fa_on' => AdminFlow::setTwoStep($Context, true),
'admin_2fa_off' => AdminFlow::setTwoStep($Context, false),
'app_devices' => AppFlow::devices($Context),
'app_notifications' => AppFlow::notifications($Context),
'nightly_report_on' => UserFlow::setNightlyReport($Context, true),
'nightly_report_off' => UserFlow::setNightlyReport($Context, false),
'nightly_message_toggle' => UserFlow::toggleNightlyReportFromMessage($Context),
'app_bypass' => AppFlow::bypassMenu($Context),
'app_bypass_add' => AppFlow::bypassDomainsStart($Context),
'app_bypass_iran' => AppFlow::bypassIran($Context),
'app_filter_domains' => AppFlow::filterDomainsMenu($Context),
'app_fdom_add' => AppFlow::filterDomainsStart($Context),
'app_fdom_clear' => AppFlow::filterDomainsClearAsk($Context),
'app_fdom_clear_ok' => AppFlow::filterDomainsClearConfirm($Context),
'device_limit_menu' => AdminFlow::deviceLimitMenu($Context),
'admin_devices_delete_all_menu' => AdminFlow::deleteAllDevicesMenu($Context),
'تنظیمات ربات' => AdminFlow::serverConfig($Context),
'occasion_menu' => AdminFlow::occasionMenu($Context),
'occasion_toggle' => AdminFlow::toggleOccasion($Context),
'occasion_test_toggle' => AdminFlow::toggleOccasionTest($Context),
'force_update_menu' => AdminFlow::forceUpdateMenu($Context),
'force_update_toggle' => AdminFlow::toggleForceUpdate($Context),
'force_update_latest' => AdminFlow::setForceUpdateLatest($Context),
'emergency_url_start' => AdminFlow::serverConfig($Context),
'cfg_pricing' => AdminFlow::pricingMenu($Context),
'cfg_links' => AdminFlow::linksMenu($Context),
'device_limit_set_1' => AdminFlow::deviceLimitSet($Context, 1),
'device_limit_set_2' => AdminFlow::deviceLimitSet($Context, 2),
'device_limit_set_3' => AdminFlow::deviceLimitSet($Context, 3),
'device_limit_set_5' => AdminFlow::deviceLimitSet($Context, 5),
'device_limit_set_10' => AdminFlow::deviceLimitSet($Context, 10),
'روشن کردن ربات' => AdminFlow::toggleRobot($Context, true),
'خاموش کردن ربات' => AdminFlow::toggleRobot($Context, false),
'سابقه تراکنش' => UserFlow::transactionHistory($Context),
'سابقه اشتراک' => UserFlow::subscriptionHistory($Context),
'تیکت جدید' => UserFlow::ticketNewStart($Context),
'ویرایش توضیحات تیکت' => UserFlow::ticketDescriptionStart($Context),
'انتخاب دسته تیکت' => UserFlow::ticketCategoryMenu($Context),
'لیست تیکت های من' => UserFlow::ticketUserList($Context),
'تیکت های من' => UserFlow::ticketMenu($Context),
'پروفایل کاربری' => UserFlow::profile($Context),
'toggle_auto_renew' => UserFlow::toggleAutoRenew($Context),
'منوی تمدید خودکار' => UserFlow::autoRenewMenu($Context),
'auto_renew_off' => UserFlow::disableAutoRenew($Context),
'تغییرات نسخه' => UserFlow::changes($Context),
default => '__unmatched__',
};

if (str_starts_with($Data, 'auto_renew_on_')) {
UserFlow::enableAutoRenew($Context);
return;
}

if (str_starts_with($Data, 'دسته تیکت:')) {
UserFlow::ticketCategoryCallback($Context, substr($Data, strlen('دسته تیکت:')));
return;
}

if (str_starts_with($Data, 'اولویت تیکت:')) {
UserFlow::ticketPriorityCallback($Context, substr($Data, strlen('اولویت تیکت:')));
return;
}

if (str_starts_with($Data, 'تیکت بدون تغییر')) {
UserFlow::ticketCategoryMenu($Context);
return;
}

if (str_starts_with($Data, 'حجم اشتراک دلخواه|')) {
SubscriptionFlow::customPlanGBCallback($Context, substr($Data, strlen('حجم اشتراک دلخواه|')));
return;
}

if (str_starts_with($Data, 'سابقه تراکنش|')) {
UserFlow::transactionHistory($Context);
return;
}

if (str_starts_with($Data, 'سابقه اشتراک|')) {
UserFlow::subscriptionHistory($Context);
return;
}

if (str_starts_with($Data, 'ticket_view:')) {
$ID = (int)substr($Data, strlen('ticket_view:'));

if ($ID > 0) AdminFlow::ticketAdminView($Context, $ID);
return;
}

if (str_starts_with($Data, 'ticket_reply:')) {
$ID = (int)substr($Data, strlen('ticket_reply:'));

if ($ID > 0) AdminFlow::ticketAdminReplyStart($Context, $ID);
return;
}

if (str_starts_with($Data, 'ticket_close:')) {
$ID = (int)substr($Data, strlen('ticket_close:'));

if ($ID > 0) AdminFlow::ticketAdminClose($Context, $ID);
return;
}

if (str_starts_with($Data, 'ticket_attachment:')) {
TicketMedia::show($Context, (int)substr($Data, strlen('ticket_attachment:')));
return;
}
if (str_starts_with($Data, 'ticket_attachments:')) {
$Parts = explode(':', $Data);
UserFlow::ticketAttachments($Context, (int)($Parts[1] ?? 0), (int)($Parts[2] ?? 0));
return;
}

if (str_starts_with($Data, 'ticket_user_view:')) {
$ID = (int)substr($Data, strlen('ticket_user_view:'));

if ($ID > 0) UserFlow::ticketUserView($Context, $ID);
return;
}

if (str_starts_with($Data, 'ticket_user_reply:')) {
$ID = (int)substr($Data, strlen('ticket_user_reply:'));

if ($ID > 0) UserFlow::ticketUserReplyStart($Context, $ID);
return;
}

if (str_starts_with($Data, 'cfg_set:')) {
AdminFlow::cfgStart($Context, substr($Data, strlen('cfg_set:')));
return;
}

if (str_starts_with($Data, 'admin_ann_edit:')) {
AdminFlow::appAnnouncementEditStart($Context, substr($Data, strlen('admin_ann_edit:')));
return;
}

if (str_starts_with($Data, 'admin_ann_interval:')) {
AdminFlow::appAnnouncementSetInterval($Context, max(0, (int)substr($Data, strlen('admin_ann_interval:'))));
return;
}

if (str_starts_with($Data, 'admin_promo_select:')) {
AdminFlow::promoAnnouncementSelect($Context, substr($Data, strlen('admin_promo_select:')));
return;
}

if (str_starts_with($Data, 'admin_promo_edit:')) {
AdminFlow::promoAnnouncementEditStart($Context, substr($Data, strlen('admin_promo_edit:')));
return;
}

if (str_starts_with($Data, 'admin_promo_interval:')) {
AdminFlow::promoAnnouncementSetInterval($Context, max(0, (int)substr($Data, strlen('admin_promo_interval:'))));
return;
}

if (str_starts_with($Data, 'admin_gfilter_toggle:')) {
AdminFlow::globalContentFilterToggle($Context, substr($Data, strlen('admin_gfilter_toggle:')));
return;
}

if (str_starts_with($Data, 'admin_gfilter_page:')) {
$Rest = substr($Data, strlen('admin_gfilter_page:'));
if (preg_match('/^[0-9]+$/D', $Rest) === 1) {
AdminFlow::globalContentFilterDomainsMenu($Context, (int)$Rest);
}
return;
}

if (str_starts_with($Data, 'admin_gfilter_del:')) {
$Rest = substr($Data, strlen('admin_gfilter_del:'));
if (preg_match('/^([a-f0-9]{12}):([0-9]+)$/D', $Rest, $Match) === 1) {
AdminFlow::globalContentFilterDomainDelete($Context, $Match[1], (int)$Match[2]);
}
return;
}

if (preg_match('/^app_selection:(auto|stable_hash|default_proxy|fastest|most_stable|load_balance|first_healthy|gaming|streaming)$/D', $Data, $Match) === 1) {
AppFlow::selectionSet($Context, $Match[1]);
return;
}

if (preg_match('/^admin_unat:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match) === 1) {
AdminFlow::userAppNationalToggle($Context, (int)$Match[1], (int)$Match[2]);
return;
}

if (preg_match('/^admin_usel:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match) === 1) {
AdminFlow::userAppSelectionCycle($Context, (int)$Match[1], (int)$Match[2]);
return;
}

if (str_starts_with($Data, 'app_filter_toggle:')) {
AppFlow::filterToggle($Context, substr($Data, strlen('app_filter_toggle:')));
return;
}

if (str_starts_with($Data, 'app_fdom_page:')) {
$Rest = substr($Data, strlen('app_fdom_page:'));
if (preg_match('/^[0-9]+$/D', $Rest) === 1) {
AppFlow::filterDomainsMenu($Context, (int)$Rest);
}
return;
}

if (str_starts_with($Data, 'app_fdom_del:')) {
$Rest = substr($Data, strlen('app_fdom_del:'));
if (preg_match('/^([a-f0-9]{12}):([0-9]+)$/D', $Rest, $Match) === 1) {
AppFlow::filterDomainDelete($Context, $Match[1], (int)$Match[2]);
}
return;
}

if (str_starts_with($Data, 'user_security_shield:')) {
$Rest = substr($Data, strlen('user_security_shield:'));
if (preg_match('/^[0-9]+$/D', $Rest) === 1) {
UserFlow::securityShieldMenu($Context, (int)$Rest);
}
return;
}

if (preg_match('/^admin_device_delete:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::deleteDevicesPrompt($Context, (int)$Match[1], (int)$Match[2]); return;
}
if (preg_match('/^admin_devices_delete_page:([0-9]+)$/D', $Data, $Match)) {
AdminFlow::deleteDevicesPrompt($Context, 0, (int)$Match[1]); return;
}
if (preg_match('/^admin_devices_delete_cancel:([a-f0-9]{24})$/D', $Data, $Match)) {
AdminFlow::deleteDevicesConfirm($Context, $Match[1], true); return;
}
if (preg_match('/^admin_devices_delete_confirm:([a-f0-9]{24})$/D', $Data, $Match)) {
AdminFlow::deleteDevicesConfirm($Context, $Match[1]); return;
}
if (preg_match('/^admin_users_page:([0-9]+)$/D', $Data, $Match)) {
AdminFlow::accountUsers($Context, (int)$Match[1]); return;
}
if (preg_match('/^admin_user_view:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::accountUserView($Context, (int)$Match[1], (int)$Match[2]); return;
}
if (preg_match('/^admin_uapp:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userAppSettingsMenu($Context, (int)$Match[1], (int)$Match[2]); return;
}
if (preg_match('/^admin_uaf_menu:([1-9][0-9]*)$/D', $Data, $Match)) {
AdminFlow::userAppFilterMenu($Context, (int)$Match[1]); return;
}
if (preg_match('/^admin_uaf_toggle:([1-9][0-9]*):([a-z]+)$/D', $Data, $Match)) {
AdminFlow::userAppFilterToggle($Context, (int)$Match[1], $Match[2]); return;
}
if (preg_match('/^admin_uafd:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userAppFilterDomainsMenu($Context, (int)$Match[1], (int)$Match[2]); return;
}
if (preg_match('/^admin_uafd_add:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userAppFilterDomainsStart($Context, (int)$Match[1], (int)$Match[2]); return;
}
if (preg_match('/^admin_uafd_page:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userAppFilterDomainsMenu($Context, (int)$Match[1], (int)$Match[2]); return;
}
if (preg_match('/^admin_uafd_del:([1-9][0-9]*):([a-f0-9]{12}):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userAppFilterDomainDelete($Context, (int)$Match[1], $Match[2], (int)$Match[3]); return;
}
if (preg_match('/^admin_uafd_clear:([1-9][0-9]*)$/D', $Data, $Match)) {
AdminFlow::userAppFilterDomainsClearAsk($Context, (int)$Match[1]); return;
}
if (preg_match('/^admin_uafd_clear_ok:([1-9][0-9]*)$/D', $Data, $Match)) {
AdminFlow::userAppFilterDomainsClearConfirm($Context, (int)$Match[1]); return;
}
if (preg_match('/^admin_ubp:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userAppBypassMenu($Context, (int)$Match[1], (int)$Match[2]); return;
}
if (preg_match('/^admin_ubp_iran:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userAppBypassToggleIran($Context, (int)$Match[1], (int)$Match[2]); return;
}
if (preg_match('/^admin_ubp_add:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userAppBypassDomainsStart($Context, (int)$Match[1], (int)$Match[2]); return;
}
if (preg_match('/^admin_ubp_page:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userAppBypassMenu($Context, (int)$Match[1], (int)$Match[2]); return;
}
if (preg_match('/^admin_ubp_del:([1-9][0-9]*):([a-f0-9]{12}):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userAppBypassDomainDelete($Context, (int)$Match[1], $Match[2], (int)$Match[3]); return;
}
if (preg_match('/^admin_ubp_clear:([1-9][0-9]*)$/D', $Data, $Match)) {
AdminFlow::userAppBypassClearAsk($Context, (int)$Match[1]); return;
}
if (preg_match('/^admin_ubp_clear_ok:([1-9][0-9]*)$/D', $Data, $Match)) {
AdminFlow::userAppBypassClearConfirm($Context, (int)$Match[1]); return;
}
if (preg_match('/^admin_u2fa:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userAppTwoStepToggle($Context, (int)$Match[1], (int)$Match[2]); return;
}
if (preg_match('/^admin_udev:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userAppDevicesMenu($Context, (int)$Match[1], (int)$Match[2]); return;
}
if (preg_match('/^admin_udev_page:([1-9][0-9]*):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userAppDevicesMenu($Context, (int)$Match[1], (int)$Match[2]); return;
}
if (preg_match('/^admin_udu:([1-9][0-9]*):([A-Za-z0-9_-]+):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::toggleUserAppDevice($Context, (int)$Match[1], $Match[2], (int)$Match[3]); return;
}
if (preg_match('/^occasion_pick:([a-z_]+)$/D', $Data, $Match)) {
AdminFlow::pickOccasion($Context, $Match[1]); return;
}
if (preg_match('/^admin_user_monitor_page:([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userMonitorList($Context, (int)$Match[1]); return;
}
if (str_starts_with($Data, 'admin_monitor_html:')) {
$Scope = substr($Data, strlen('admin_monitor_html:'));
AdminFlow::userMonitorExportHtml($Context, $Scope); return;
}
if (preg_match('/^admin_monitor_view:(t:[1-9][0-9]*|d:[1-9][0-9]*):([0-9]+):(all|site|software|mobile|app|screen):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userMonitorView($Context, $Match[1], (int)$Match[2], $Match[3], (int)$Match[4]); return;
}
if (preg_match('/^admin_monitor_tab:(t:[1-9][0-9]*|d:[1-9][0-9]*):([0-9]+):(all|site|software|mobile|app|screen)$/D', $Data, $Match)) {
AdminFlow::userMonitorView($Context, $Match[1], (int)$Match[2], $Match[3], 0); return;
}
if (preg_match('/^admin_monitor_refresh:(t:[1-9][0-9]*|d:[1-9][0-9]*):([0-9]+):(all|site|software|mobile|app|screen):([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userMonitorView($Context, $Match[1], (int)$Match[2], $Match[3], (int)$Match[4]); return;
}
if (preg_match('/^admin_monitor_clrall:([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userMonitorClearAllAsk($Context, (int)$Match[1]); return;
}
if (preg_match('/^admin_monitor_clrall_ok:([0-9]+)$/D', $Data, $Match)) {
AdminFlow::userMonitorClearAllConfirm($Context, (int)$Match[1]); return;
}
if (preg_match('/^admin_monitor_clr:(t:[1-9][0-9]*|d:[1-9][0-9]*):([0-9]+):(all|site|software|mobile|app|screen)$/D', $Data, $Match)) {
AdminFlow::userMonitorClearUserAsk($Context, $Match[1], (int)$Match[2], $Match[3]); return;
}
if (preg_match('/^admin_monitor_clrok:(t:[1-9][0-9]*|d:[1-9][0-9]*):([0-9]+):(all|site|software|mobile|app|screen)$/D', $Data, $Match)) {
AdminFlow::userMonitorClearUserConfirm($Context, $Match[1], (int)$Match[2], $Match[3]); return;
}

if (str_starts_with($Data, 'admin_devices_page:')) {
AdminFlow::appDevicesMenu($Context, (int)substr($Data, strlen('admin_devices_page:')));
return;
}

if (str_starts_with($Data, 'admin_device_toggle:')) {
[$Prefix, $Page] = array_pad(explode(':', substr($Data, strlen('admin_device_toggle:')), 2), 2, '0');
AdminFlow::toggleAppDevice($Context, $Prefix, (int)$Page);
return;
}

if (str_starts_with($Data, 'admin_ranking_page:')) {
AdminFlow::userRanking($Context, (int)substr($Data, strlen('admin_ranking_page:')));
return;
}

if (str_starts_with($Data, 'user_ticket_messages:')) {
$Parts = explode(':', $Data);
UserFlow::ticketUserView($Context, (int)($Parts[1] ?? 0), (int)($Parts[2] ?? 0));
return;
}

if (str_starts_with($Data, 'admin_ticket_messages:')) {
$Parts = explode(':', $Data);
AdminFlow::ticketAdminView($Context, (int)($Parts[1] ?? 0), (int)($Parts[2] ?? 0));
return;
}

if (str_starts_with($Data, 'delivery_mode:')) {
$Parts = explode(':', $Data);
AdminFlow::selectDeliveryMode($Context, $Parts[1] ?? '', $Parts[2] ?? '');
return;
}

if (str_starts_with($Data, 'app_notifications_page:')) {
AppFlow::notifications($Context, (int)substr($Data, strlen('app_notifications_page:')));
return;
}

if (str_starts_with($Data, 'user_tickets_page:')) {
UserFlow::ticketUserList($Context, (int)substr($Data, strlen('user_tickets_page:')));
return;
}

if (str_starts_with($Data, 'admin_blocked_page:')) {
AdminFlow::blockedList($Context, (int)substr($Data, strlen('admin_blocked_page:')));
return;
}

if (str_starts_with($Data, 'admin_tickets_page:')) {
AdminFlow::ticketAdminMenu($Context, (int)substr($Data, strlen('admin_tickets_page:')));
return;
}

if (str_starts_with($Data, 'app_notification:')) {
$Parts = explode(':', $Data);
AppFlow::notificationView($Context, (int)($Parts[1] ?? 0), (int)($Parts[2] ?? 0), (int)($Parts[3] ?? 0));
return;
}

if (str_starts_with($Data, 'app_device_card:')
|| str_starts_with($Data, 'app_device_photo:')
|| str_starts_with($Data, 'app_device_art:')) {
Repository::updateUserSession($Context->UserId, ['Flow' => null]);
UserFlow::deviceMenu($Context);
return;
}

if (str_starts_with($Data, 'app_device_status:')) {
[$Prefix, $Page] = array_pad(explode(':', substr($Data, strlen('app_device_status:')), 2), 2, '0');
AppFlow::removeRevokedDevice($Context, $Prefix, (int)$Page);
return;
}

if (str_starts_with($Data, 'app_devices_page:')) {
AppFlow::devices($Context, (int)substr($Data, strlen('app_devices_page:')));
return;
}

if (str_starts_with($Data, 'app_device_revoke_confirm:')) {
[$Prefix, $Page] = array_pad(explode(':', substr($Data, strlen('app_device_revoke_confirm:')), 2), 2, '0');
AppFlow::confirmRevokeDevice($Context, $Prefix, (int)$Page);
return;
}

if (str_starts_with($Data, 'app_device_revoke:')) {
[$Prefix, $Page] = array_pad(explode(':', substr($Data, strlen('app_device_revoke:')), 2), 2, '0');
AppFlow::revokeDevice($Context, $Prefix, (int)$Page);
return;
}

if (($Matched ?? null) === '__unmatched__' && $Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery($Context->CallbackId, 'این دکمه دیگر فعال نیست؛ لطفاً از منوی اصلی ادامه دهید.', true);
}
}

private static function answerAppChallenge(Context $Context, string $Data): void {
$Approved = str_starts_with($Data, 'app_approve:');
$Raw = str_starts_with($Data, 'app_approve:')
? substr($Data, strlen('app_approve:'))
: substr($Data, strlen('app_deny:'));
$Challenge = preg_replace('/[^a-f0-9]/', '', $Raw) ?? '';

try {
$Ok = AppGateway::decide($Challenge, $Approved, $Context->UserId);
}

catch (Throwable $Error) {
error_log('[Umbrella-Bot][AppChallenge] ' . $Error->getMessage());
$Ok = false;
}

if ($Context->CallbackId !== null) {
TelegramClient::answerCallbackQuery(
$Context->CallbackId,
$Ok
? ($Approved ? ' ورود تأیید شد' : ' ورود مسدود شد')
: 'این درخواست معتبر نیست یا منقضی شده است.',
!$Ok
);
}

$Section = 'تأیید دستگاه';
$Text = $Ok
? ($Approved
? Helper::userGreeting($Context, $Section) . "ورود شما به برنامه تأیید شد.\n\nحالا برنامه به صورت خودکار وارد می شود." . Helper::userFooter()
: Helper::userGreeting($Context, $Section) . "ورود شما به برنامه مسدود شد.\n\nاگر خودتان نبودید، حتماً در ربات پشتیبانی را خبر کنید." . Helper::userFooter())
: Helper::userGreeting($Context, $Section) . "این درخواست دیگر معتبر نیست.\n\nاز برنامه دوباره وارد شوید." . Helper::userFooter();

$Markup = TelegramClient::inlineKeyboard([
Menu::userHome(),
]);

if ($Context->MessageId !== null) {
try {
TelegramClient::editMessageText($Context->ChatId, $Context->MessageId, $Text, $Markup);
return;
}

catch (Throwable) {
}
}

TelegramClient::sendMessage($Context->ChatId, $Text, $Markup);
}

private static function routeMessage(Context $Context): void {
$Text = trim((string)($Context->Text ?? $Context->Caption ?? ''));
$Has_Media = TicketMedia::extract($Context) !== null;

if (!$Has_Media && $Text === '') {
$InputFlow = (string)(Repository::getUserSession($Context->UserId)['Flow'] ?? '');
if (str_contains($InputFlow, 'ticket')) {
TelegramClient::sendMessage($Context->ChatId, Helper::userGreeting($Context, 'تیکت پشتیبانی') . 'این نوع پیام قابل ثبت در تیکت نیست؛ آن را به صورت عکس، فایل یا متن ارسال کنید.' . Helper::userFooter());
}
return;
}
if (!$Has_Media && preg_match('/^\/start(?:@\w+)? app_([a-f0-9]{32})$/D', $Text, $Match) === 1) {
AppBotLink::begin($Context, $Match[1]);
return;
}
if (!$Has_Media && ($Text === '/start' || mb_strtolower($Text) === 'start')) {
UserFlow::start($Context);
return;
}

$CleanText = preg_replace('/[\x{200B}-\x{200F}\x{2060}\x{FEFF}]/u', '', $Text);
$CleanText = trim((string)$CleanText);

if (!$Context->isAdmin() && Helper::containsProfanity($CleanText)) {
try { Repository::setBlocked($Context->UserId, true); } catch (Throwable $E) {
error_log('[Umbrella-Bot][Profanity-Block] setBlocked failed: ' . $E->getMessage());
TelegramClient::sendMessage($Context->ChatId, Helper::userGreeting($Context, 'هشدار سیستم') . 'این پیام قابل پردازش نیست؛ خطای موقت در ثبت وضعیت حساب رخ داد.' . Helper::userFooter());
return;
}

$Name = $Context->profileName();
$Safe_Name = str_replace(['[', ']', "\r", "\n"], '', $Name);
$Name_Mention = ($Safe_Name !== '') ? ('[' . $Safe_Name . '](tg://user?id=' . $Context->UserId . ')') : $Name;
$Admin = (int)Repository::getSetting('Administrator', (string)Environment::getAdminUserId());

if ($Admin > 0 && $Admin !== $Context->UserId) {
try {
$BlockRow = Repository::getUser($Context->UserId);
$BlockUname = ltrim(trim((string)($Context->Username ?? ($BlockRow['Username'] ?? ''))), '@');
$BlockUname = preg_match('/^[A-Za-z][A-Za-z0-9_]{2,63}$/', $BlockUname) === 1 ? $BlockUname : '';
$BlockMeta = (int)$Context->UserId . ($BlockUname !== '' ? ' | @' . $BlockUname : '');
TelegramClient::sendMessage($Admin, Helper::adminGreetingNamed((string)(Repository::getSetting('Admin_Full_Name') ?: Environment::getAdminFullName()), 'مسدودیت خودکار', $Admin)
. "کاربر {$Name_Mention} (`{$BlockMeta}`) به دلیل ارسال کلمات رکیک به طور خودکار مسدود شد.\nمتن ارسالی: " . mb_substr($CleanText, 0, 100) . Helper::adminFooter());
}

catch (Throwable) {}
}

TelegramClient::sendSystemMessage($Context->ChatId, Helper::userGreeting($Context, 'وضعیت حساب کاربری')
. "با عرض پوزش به دلیل رعایت نکردن اصول اخلاقی، حساب کاربری شما به طور دائمی مسدود شد.\n\nنکته:اگر فکر می کنید اشتباهی رخ داده است به پشتیبانی مراجعه کنید." . Helper::userFooter(),
TelegramClient::inlineKeyboard([
[['text' => '‍ارتباط با پشتیبانی (آرمین سافت)', 'url' => BotConfig::getSupportUrl()]],
]));
return;
}

if (!$Has_Media && ($CleanText === 'مدیریت' || mb_strtolower($CleanText) === '/admin' || mb_strtolower($CleanText) === '/panel' || $CleanText === 'admin' || $CleanText === 'panel')) {
if ($Context->isAdmin()) {
try {
AdminFlow::menu($Context);
}

catch (Throwable $E) {
error_log('[Umbrella-Bot][AdminMenu-Error] ' . $E->getMessage());
TelegramClient::sendMessage($Context->ChatId, Helper::adminGreeting($Context, 'منوی مدیریت') . "خطا در بارگذاری منوی مدیریت: " . mb_substr($E->getMessage(), 0, 200) . Helper::adminFooter());
}
}

else {
TelegramClient::sendMessage($Context->ChatId, Helper::userGreeting($Context, 'منوی مدیریت') . "شما دسترسی به این بخش ندارید." . Helper::userFooter());
}

return;
}

$Session = Repository::getUserSession($Context->UserId);
$Flow = (string)($Session['Flow'] ?? '');

if ($Flow !== '') {
if (!$Has_Media && $Context->isAdmin() && in_array($CleanText, ['مدیریت', '/admin', '/panel', 'admin', 'panel'], true)) {
AdminFlow::menu($Context);
return;
}

if (!$Has_Media && !str_starts_with($Flow, 'admin:') && in_array($CleanText, ['لغو', 'انصراف', '/cancel', 'cancel'], true)) {
Repository::updateUserSession($Context->UserId, ['Flow' => null, 'Temp_Ticket_ID' => null, 'Ticket_Subject' => null, 'Ticket_Description' => null]);
UserFlow::serviceMenu($Context);
return;
}

if (str_starts_with($Flow, 'admin:')) {
if (!$Context->isAdmin()) { return; }

try {
AdminFlow::handleInput($Context, $Flow, $Text);
}

catch (Throwable $E) {
error_log('[Umbrella-Bot][Admin-Input] Flow=' . $Flow . ' | ' . $E->getMessage());
TelegramClient::sendMessage($Context->ChatId, Helper::adminGreeting($Context, 'خطای ورودی') . 'خطا در پردازش ورودی مدیریتی؛ لطفاً دوباره تلاش کنید.' . Helper::adminFooter(), TelegramClient::inlineKeyboard([
Menu::adminHome(),
]));
}

return;
}

if ($Flow === 'profile_name') { ProfileFlow::processName($Context, $Text); return; }
if ($Flow === 'profile_phone') { ProfileFlow::processPhone($Context, $Text); return; }
if ($Flow === 'profile_phone_code') { ProfileFlow::processPhoneCode($Context, $Text); return; }
if (str_starts_with($Flow, 'app:device_photo:')) {
Repository::updateUserSession($Context->UserId, ['Flow' => null]);
UserFlow::deviceMenu($Context);
return;
}
if ($Flow === 'app:bypass_domains') { AppFlow::bypassDomainsInput($Context, $Text); return; }
if ($Flow === 'app:filter_domains') { AppFlow::filterDomainsInput($Context, $Text); return; }
if ($Flow === 'custom_plan_days' || $Flow === 'custom_plan_gb') { SubscriptionFlow::handleCustomPlanInput($Context, $Text); return; }
if ($Flow === 'wallet_topup_amount') { SubscriptionFlow::handleWalletTopupInput($Context, $Text); return; }
if ($Flow === 'user:ticket_subject') { UserFlow::ticketCreate($Context, $Text); return; }
if ($Flow === 'user:ticket_description') { UserFlow::ticketDescriptionInput($Context, $Text); return; }
if ($Flow === 'user:ticket_media') { UserFlow::ticketMediaInput($Context); return; }
if ($Flow === 'user:ticket_reply_text') { UserFlow::ticketUserReplySend($Context, $Text); return; }
if ($Flow === 'user:ticket_category') {
if ($Has_Media) UserFlow::ticketDescriptionInput($Context, $Text);
else UserFlow::ticketCategoryMenu($Context);
return;
}
}

if (!$Has_Media) {
$Typed = preg_replace('/[\x{200B}-\x{200F}\x{2060}\x{FEFF}]/u', '', $Text);
$Typed = trim((string)$Typed);
$Typed_Routes = [
'مدیریت اشتراک' => fn() => UserFlow::subscriptionsMenu($Context),
'کیف پول و مالی' => fn() => UserFlow::walletMenu($Context),
'حساب کاربری' => fn() => UserFlow::accountMenu($Context),
'دستگاه من' => fn() => UserFlow::deviceMenu($Context),
'امنیت' => fn() => UserFlow::accountMenu($Context),
'سوابق و آمار' => fn() => UserFlow::statsMenu($Context),
'نرم افزار/اپلیکیشن' => fn() => UserFlow::appDownloadMenu($Context),
'اشتراک من' => fn() => UserFlow::subscriptionsMenu($Context),
'منوی خدمات کاربری' => fn() => UserFlow::serviceMenu($Context),
'منوی اصلی' => fn() => UserFlow::serviceMenu($Context),
'بازگشت به منوی اصلی' => fn() => UserFlow::serviceMenu($Context),
'پروفایل کاربری' => fn() => UserFlow::profile($Context),
'شارژ اعتبار حساب کاربری' => fn() => SubscriptionFlow::walletTopupStart($Context),
'سابقه اشتراک' => fn() => UserFlow::subscriptionHistory($Context),
'گزارش مصرف' => fn() => UserFlow::usageAnalytics($Context),
'پشتیبانی' => fn() => UserFlow::supportMenu($Context),
'تیکت ها و پشتیبانی' => fn() => UserFlow::supportMenu($Context),
'تیکت های من' => fn() => UserFlow::ticketUserList($Context),
'تغییرات نسخه' => fn() => UserFlow::changes($Context),
'حساب آمبرلا' => fn() => AppFlow::menu($Context),
'کنترل محتوا' => fn() => AppFlow::filterMenu($Context),
'حالت اینترنت ملی' => fn() => AppFlow::nationalMenu($Context),
'شیوه انتخاب سرور' => fn() => AppFlow::selectionMenu($Context),
'بازنشانی تنظیمات' => fn() => AppFlow::resetSettingsAsk($Context),
'راهنمای تنظیمات برنامه' => fn() => AppFlow::settingsGuide($Context),
];

foreach ($Typed_Routes as $Phrase => $Handler) {
if ($Typed === $Phrase) { $Handler(); return; }
}
}
}
}
?>