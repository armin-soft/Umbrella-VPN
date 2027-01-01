<?php
declare(strict_types=1);

require_once __DIR__ . '/../Support/Http.php';
require_once __DIR__ . '/../Support/Helper.php';
require_once dirname(__DIR__, 2) . '/Config/Environment.php';

final class TelegramClient {
private const API_BASE = 'https://api.telegram.org/bot';
private function __construct() {
}

private static function token(): string {
return Environment::getBotToken();
}

private static function url(string $Method): string {
return self::API_BASE . self::token() . '/' . $Method;
}

public static function call(string $Method, array $Payload = []): array {
if (self::token() === '' || preg_match('/^[A-Za-z][A-Za-z0-9_]*$/D', $Method) !== 1) {
return ['ok' => false, 'description' => 'bot token or method is not configured'];
}
$Response = HttpClient::post(self::url($Method), $Payload);

return $Response['Json'] ?? ['ok' => false];
}

private static function normalizeStars(string $Text): string {
if (substr_count($Text, '*') % 2 === 1) {
$Last = strrpos($Text, '*');

if ($Last !== false) {
$Text = substr_replace($Text, '', $Last, 1);
}
}

return $Text;
}

private static function normalizeLayout(string $Text): string {
$Separator = str_repeat('☂️', 9);
$Text = preg_replace('/\s*(?:☂️\s*){5,}/u', "\n" . $Separator . "\n", $Text) ?? $Text;
$Text = preg_replace('/\n{3,}/u', "\n\n", $Text) ?? $Text;
return trim($Text);
}

public static function md(string $Text): string {
if ($Text === '') return $Text;
if (method_exists('Helper', 'repairMojibake')) {
$Text = Helper::repairMojibake($Text);
}
if (method_exists('Helper', 'stripZwnj')) {
$Text = Helper::stripZwnj($Text);
}
$Text = str_replace(["\r\n", "\r"], "\n", $Text);
$Text = self::decorateLines($Text);
$Text = Helper::digitsToPersian($Text);
$Text = static::normalizeStars($Text);
$Text = static::normalizeLayout($Text);
$Link_Map = [];
$Link_Index = 0;
$Text = preg_replace_callback('/\[([^\]\n]+?)\]\(([^\)\n]+?)\)/u', static function(array $M) use (&$Link_Map, &$Link_Index): string {
if (!self::isAllowedLinkUrl(trim($M[2]))) {
return $M[0];
}
$Key = "\x01\x02LNK" . $Link_Index . "\x02\x01";
$Link_Map[$Key] = '<a href="' . htmlspecialchars(trim($M[2]), ENT_QUOTES, 'UTF-8') . '">' . htmlspecialchars($M[1], ENT_QUOTES, 'UTF-8') . '</a>';
$Link_Index++;
return $Key;
}, $Text) ?? $Text;
$Text = preg_replace('/\*\*(.+?)\*\*/su', '<b>$1</b>', $Text) ?? $Text;
$Text = preg_replace('/(?<![\*\w])\*(.+?)\*(?![\*\w])/su', '<b>$1</b>', $Text) ?? $Text;
$Text = preg_replace('/`([^`\n]+?)`/u', '<code>$1</code>', $Text) ?? $Text;

foreach ($Link_Map as $Key => $Replacement) {
$Text = str_replace($Key, $Replacement, $Text);
}

$Text = static::sanitizeHtml($Text);
$Text = preg_replace('/&(?!(?:amp|lt|gt|quot|#039);)/', '&amp;', $Text) ?? $Text;
$Text = str_replace(['<b>', '</b>'], '', $Text);
return self::boldProse($Text);
}

private static function boldProse(string $Text): string {
$Parts = preg_split('/(<[^>]+>)/s', $Text, -1, PREG_SPLIT_DELIM_CAPTURE) ?: [];
$CodeDepth = 0;
$Result = '';
foreach ($Parts as $Part) {
if ($Part === '') continue;
if ($Part[0] === '<') {
if (preg_match('/^<(pre|code)>$/', $Part)) $CodeDepth++;
if (preg_match('/^<\/(pre|code)>$/', $Part)) $CodeDepth = max(0, $CodeDepth - 1);
$Result .= $Part;
} else {
$Result .= $CodeDepth > 0 || trim($Part) === '' ? $Part : '<b>' . $Part . '</b>';
}
}
return $Result;
}

private static function isAllowedLinkUrl(string $Url): bool {
if (preg_match('/[\s<>"\']/', $Url) === 1) return false;
return preg_match('#^tg://user\?id=[1-9][0-9]*$#D', $Url) === 1
|| preg_match('#^https://t\.me/[A-Za-z][A-Za-z0-9_]{2,63}(?:/[0-9]+)?$#D', $Url) === 1;
}

private static function sanitizeHtml(string $Text): string {
$Text = (string)preg_replace_callback('/<[^>]*>/s', static function (array $M): string {
$Tag = $M[0];

if (preg_match('/^<\s*(\/?)\s*(b|code|pre|i|u|s|tg-spoiler|blockquote)\s*>$/i', $Tag, $M2)) {
return '<' . ($M2[1] === '/' ? '/' : '') . strtolower($M2[2]) . '>';
}

if (preg_match('/^<\s*blockquote\s+expandable\s*>$/i', $Tag)) {
return '<blockquote expandable>';
}

if (preg_match('/^<\s*\/\s*a\s*>$/i', $Tag)) {
return '</a>';
}

if (preg_match('/^<\s*a\s+href="([^"]*)"\s*>$/i', $Tag, $M2)) {
$Url = $M2[1];
$Decoded = html_entity_decode($Url, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8');

if (self::isAllowedLinkUrl($Decoded)) {
return '<a href="' . $Url . '">';
}
}

return htmlspecialchars($Tag, ENT_QUOTES, 'UTF-8');
}, $Text);
$Text = (string)preg_replace('/<(?![^>]*>)/', '&lt;', $Text);
return self::balanceTags($Text);
}

private static function balanceTags(string $Text): string {
$Out = '';
$Stack = [];
$Pos = 0;
$Pattern = '/<(\/?)(b|code|pre|i|u|s|tg-spoiler|blockquote|a)(?:\s[^>]*)?>/i';

while (preg_match($Pattern, $Text, $M, PREG_OFFSET_CAPTURE, $Pos)) {
$Tag = $M[0][0];
$Start = $M[0][1];
$Out .= substr($Text, $Pos, $Start - $Pos);
$Pos = $Start + strlen($Tag);
$Name = strtolower($M[2][0]);
$Is_Close = $M[1][0] === '/';

if (!$Is_Close) {
$Stack[] = $Name;
$Out .= $Tag;
continue;
}

$Index = null;

for ($I = count($Stack) - 1; $I >= 0; $I--) {
if ($Stack[$I] === $Name) { $Index = $I; break; }
}

if ($Index === null) {
$Out .= htmlspecialchars($Tag, ENT_QUOTES, 'UTF-8');
continue;
}

for ($I = count($Stack) - 1; $I >= $Index; $I--) {
$Out .= '</' . array_pop($Stack) . '>';
}
}

$Out .= substr($Text, $Pos);

while ($Stack !== []) {
$Out .= '</' . array_pop($Stack) . '>';
}

return $Out;
}

private static function trimFooterWithoutKeyboard(string $Text, array $Markup): string {
if ($Text === '') return $Text;
if ($Markup !== [] && !self::hasOnlyNavigationButtons($Markup)) return $Text;
return self::stripFooter($Text);
}

private static function stripFooter(string $Text): string {
if (!class_exists('Menu', false)) return $Text;

return Menu::stripFooter($Text);
}

private static function hasOnlyNavigationButtons(array $Markup): bool {
if (!class_exists('Menu', false)) return false;
return Menu::isNavigationOnly($Markup);
}


private static function decorateLines(string $Text): string {
$Lines = explode("\n", $Text);
$InCode = false;
foreach ($Lines as $I => $Line) {
$Trimmed = ltrim($Line);
if (str_starts_with($Trimmed, '```')) { $InCode = !$InCode; continue; }
if ($InCode || $Trimmed === '') continue;
if (preg_match('/^(?:☂️\s*){3,}$/u', $Trimmed) === 1) continue;
if (preg_match('/^(?:<[^>]+>\s*)*[\x{1F000}-\x{1FAFF}\x{2600}-\x{27BF}\x{1F1E6}-\x{1F1FF}]/u', $Trimmed) === 1) continue;
if (preg_match('/^(?:`|<code>|<pre>|https?:\/\/|tg:\/\/|vless:\/\/|vmess:\/\/|trojan:\/\/|ss:\/\/|hysteria2?:\/\/|tuic:\/\/|wireguard:\/\/|\[)/iu', $Trimmed) === 1) continue;
$Indent = substr($Line, 0, strlen($Line) - strlen($Trimmed));
$Lines[$I] = $Indent . self::emojiFor($Trimmed) . ' ' . $Trimmed;
}
return implode("\n", $Lines);
}
private static function emojiFor(string $Text): string {
$Map = [
'قیمت' => '💰', 'مبلغ' => '💰', 'تاریخ' => '📅', 'زمان' => '🕘', 'فصل' => '🍂', 'جهت استفاده' => '👇', 'علت' => '📌', 'نکته' => '💡', 'خطا' => '⚠️', 'هشدار' => '⚠️', 'سلام' => '👋', 'خوش آمدید' => '☂️', 'حجم' => '📦', 'انقضا' => '⏳', 'روز' => '📅', 'شماره' => '🔢', 'نام' => '👤', 'ایمیل' => '✉️', 'موبایل' => '📱', 'تلفن' => '📱',
'بازگشت به منوی اصلی' => '🏠', 'بازگشت به منوی مدیریت' => '🛠', 'بازگشت' => '🔙', 'صفحه قبل' => '⬅️', 'صفحه بعد' => '➡️',
'خرید' => '🛒', 'تمدید' => '🔄', 'اشتراک' => '☂️', 'پرداخت' => '💳', 'کیف پول' => '👛', 'شارژ' => '💰', 'اعتبار' => '💰',
'پروفایل' => '👤', 'کاربر' => '👤', 'پشتیبانی' => '🎧', 'تیکت' => '🎫', 'پاسخ' => '💬', 'کانال' => '📣', 'عضویت' => '✅',
'دانلود' => '⬇️', 'نصب' => '📲', 'برنامه' => '📱', 'دستگاه' => '📱', 'تنظیمات' => '⚙️', 'مدیریت' => '🛠', 'آمار' => '📊',
'گزارش' => '📋', 'مصرف' => '📈', 'سرور' => '🖥', 'وضعیت' => '📡', 'امنیت' => '🛡', 'سپر' => '🛡', 'کنترل محتوا' => '🛡',
'اینترنت ملی' => '🇮🇷', 'رله' => '🌐', 'دامنه' => '🌐', 'عبور مستقیم' => '🚀', 'انتخاب سرور' => '🎯', 'هش پایدار' => '📌',
'خودکار' => '🤖', 'پروکسی پیش' => '☂️', 'سریع' => '⚡', 'پایدارترین' => '🛡', 'پخش بار' => '⚖️', 'اولین سالم' => '✅', 'بازی' => '🎮', 'استریم' => '▶️', 'حالت اتصال' => '🔌', 'اتصال' => '🔌', 'روشن' => '🟢', 'خاموش' => '🔴', 'فعال' => '✅', 'غیرفعال' => '⛔', 'حذف' => '🗑', 'لغو' => '❌',
'انصراف' => '❌', 'تأیید' => '✅', 'بله' => '✅', 'افزودن' => '➕', 'ویرایش' => '✏️', 'ثبت' => '📝', 'بررسی' => '🔍',
'تلاش مجدد' => '🔁', 'بروزرسانی' => '🔄', 'به روزرسانی' => '🔄', 'بروز رسانی' => '🔄', 'پشتیبان' => '💾', 'مالی' => '💵',
'رتبه' => '🏆', 'اطلاع رسانی' => '🔔', 'گزارش شبانه' => '🌙', 'تأیید دومرحله' => '🔐', 'رمز' => '🔑', 'لینک' => '🔗',
'مشاهده' => '👁', 'فهرست' => '📜', 'لیست' => '📜', 'سابقه' => '🕘', 'تراکنش' => '🧾', 'فاکتور' => '🧾', 'هدیه' => '🎁',
'تخفیف' => '🏷', 'خانواده' => '👨‍👩‍👧', 'دعوت' => '✉️', 'پیام' => '✉️', 'ارسال' => '📤', 'دریافت' => '📥', 'راهنما' => '❓',
'منوی خدمات' => '☂️', 'منو' => '☰', 'ادامه' => '▶️', 'شروع' => '▶️', 'بستن' => '✖️', 'باز کردن' => '🔓', 'قفل' => '🔒',
];
foreach ($Map as $Word => $Emoji) if (str_contains($Text, $Word)) return $Emoji;
return '☂️';
}
private static function decorateText(string $Text): string {
$Text = trim($Text);
if ($Text === '' || preg_match('/^[\x{1F000}-\x{1FAFF}\x{2600}-\x{27BF}\x{1F1E6}-\x{1F1FF}]/u', $Text) === 1) return $Text;
return self::emojiFor($Text) . ' ' . $Text;
}
private static function decorateMarkup(array $Markup): array {
$Rows = $Markup['inline_keyboard'] ?? null;
if (!is_array($Rows)) return $Markup;
foreach ($Rows as $I => $Row) {
if (!is_array($Row)) continue;
foreach ($Row as $J => $Button) {
if (is_array($Button) && isset($Button['text']) && is_string($Button['text'])) {
$Rows[$I][$J]['text'] = self::decorateText($Button['text']);
}
}
}
$Markup['inline_keyboard'] = $Rows;
return $Markup;
}
public static function sendSystemMessage(int $Chat_ID, string $Text, array $Markup = []): array {
require_once __DIR__ . '/../App/System-Notifications.php';
SystemNotifications::mirrorChat($Chat_ID, $Text);
return self::sendMessage($Chat_ID, $Text, $Markup);
}

public static function sendMessage(int $Chat_ID, string $Text, array $Markup = [], string $Parse_Mode = 'HTML', ?int $Reply_To = null): array {
$Payload = [
'chat_id' => $Chat_ID,
'text' => self::md(self::trimFooterWithoutKeyboard($Text, $Markup)),
'parse_mode' => $Parse_Mode,
'disable_web_page_preview' => true,
];

if (!empty($Markup)) $Payload['reply_markup'] = self::decorateMarkup($Markup);
if ($Reply_To !== null) $Payload['reply_to_message_id'] = $Reply_To;
return self::call('sendMessage', $Payload);
}

public static function sendReadableMessage(int $ChatId, ?int $MessageId, string $Text, array $Markup = []): bool {
$Html = self::md(self::trimFooterWithoutKeyboard($Text, $Markup));
$FallbackHtml = preg_replace_callback('/<a href="([^"]*)">(.*?)<\/a>/su', static fn(array $M): string => $M[2] . ' (' . $M[1] . ')', $Html) ?? $Html;
$Plain = html_entity_decode(strip_tags($FallbackHtml), ENT_QUOTES | ENT_HTML5, 'UTF-8');
if (mb_strlen($Plain) <= 3000) {
try {
$Result = $MessageId !== null ? self::editMessageText($ChatId, $MessageId, $Text, $Markup) : self::sendMessage($ChatId, $Text, $Markup);
if (($Result['ok'] ?? false) === true || str_contains((string)($Result['description'] ?? ''), 'message is not modified')) return true;
} catch (Throwable) {}
}
$Parts = [];
while (mb_strlen($Plain) > 1800) {
$Head = mb_substr($Plain, 0, 1800);
$Cut = mb_strrpos($Head, "\n");
if ($Cut === false || $Cut < 500) $Cut = 1800;
$Parts[] = mb_substr($Plain, 0, $Cut);
$Plain = mb_substr($Plain, $Cut);
}
$Parts[] = $Plain;
foreach ($Parts as $Index => $Part) {
$Part = trim($Part);
if ($Part !== '' && preg_match('/^[\x{1F000}-\x{1FAFF}\x{2600}-\x{27BF}]/u', $Part) !== 1) $Part = self::emojiFor($Part) . ' ' . $Part;
$Payload = ['chat_id' => $ChatId, 'text' => $Part, 'disable_web_page_preview' => true];
$Payload['reply_markup'] = $Index === count($Parts) - 1 ? self::decorateMarkup($Markup) : ['inline_keyboard' => []];
try {
if ($Index === 0 && $MessageId !== null) {
try { $Result = self::call('editMessageText', $Payload + ['message_id' => $MessageId]); }
catch (Throwable) { $Result = ['ok' => false]; }
if (str_contains((string)($Result['description'] ?? ''), 'message is not modified')) $Result = ['ok' => true];
if (($Result['ok'] ?? false) !== true) $Result = self::call('sendMessage', $Payload);
} else { $Result = self::call('sendMessage', $Payload); }
} catch (Throwable) { $Result = ['ok' => false]; }
if (($Result['ok'] ?? false) !== true) {
error_log('[Umbrella-Telegram][Readable] delivery failed code=' . (int)($Result['error_code'] ?? 0));
return false;
}
}
return true;
}

public static function editMessageText(int $Chat_ID, int $Message_ID, string $Text, array $Markup = []): array {
$Payload = [
'chat_id' => $Chat_ID,
'message_id' => $Message_ID,
'text' => self::md(self::trimFooterWithoutKeyboard($Text, $Markup)),
'parse_mode' => 'HTML',
'disable_web_page_preview' => true,
];

if (!empty($Markup)) $Payload['reply_markup'] = self::decorateMarkup($Markup);
return self::call('editMessageText', $Payload);
}

public static function editMessageReplyMarkup(int $Chat_ID, int $Message_ID, array $Markup): array {
return self::call('editMessageReplyMarkup', [
'chat_id' => $Chat_ID,
'message_id' => $Message_ID,
'reply_markup' => self::decorateMarkup($Markup),
]);
}

public static function deleteMessage(int $Chat_ID, int $Message_ID): array {
return self::call('deleteMessage', ['chat_id' => $Chat_ID, 'message_id' => $Message_ID]);
}

public static function editOrSendMessage(int $Chat_ID, ?int $Message_ID, string $Text, array $Markup = []): void {
$Markup = self::decorateMarkup(self::sanitizeMarkup($Markup));

if ($Message_ID !== null) {
$Result = self::editMessageText($Chat_ID, $Message_ID, $Text, $Markup);

if (is_array($Result) && ($Result['ok'] ?? false) === true) return;
try { self::deleteMessage($Chat_ID, $Message_ID); } catch (Throwable) {}
$Send_Result = self::sendMessage($Chat_ID, $Text, $Markup);

if (is_array($Send_Result) && ($Send_Result['ok'] ?? false) !== true) {
error_log('[Umbrella-Telegram][editOrSendMessage] sendMessage failed after edit+delete: ' . json_encode($Send_Result));
}

return;
}

self::sendMessage($Chat_ID, $Text, $Markup);
}

private static function sanitizeMarkup(array $Markup): array {
$Rows = $Markup['inline_keyboard'] ?? null;

if (!is_array($Rows) || $Rows === []) return [];
$Clean = [];

foreach ($Rows as $Row) {
if (!is_array($Row)) continue;
$Buttons = [];

foreach ($Row as $Button) {
if (!is_array($Button)) continue;
if (!isset($Button['text']) || !is_string($Button['text']) || trim($Button['text']) === '') continue;
if (!isset($Button['callback_data']) && !isset($Button['url']) && !isset($Button['web_app'])) continue;
$Buttons[] = $Button;
}

if ($Buttons !== []) $Clean[] = $Buttons;
}

return $Clean === [] ? [] : ['inline_keyboard' => $Clean];
}

public static function answerCallbackQuery(string $Callback_Query_ID, string $Text = '', bool $Show_Alert = false): array {
$Payload = ['callback_query_id' => $Callback_Query_ID, 'show_alert' => $Show_Alert];

if ($Text !== '') {
if (method_exists('Helper', 'repairMojibake')) {
$Text = Helper::repairMojibake($Text);
}
if (method_exists('Helper', 'stripZwnj')) {
$Text = Helper::stripZwnj($Text);
}
$Text = Helper::digitsToPersian(trim($Text));
if ($Text !== '' && preg_match('/^[\x{1F000}-\x{1FAFF}\x{2600}-\x{27BF}]/u', $Text) !== 1) $Text = self::emojiFor($Text) . ' ' . $Text;
$Payload['text'] = $Text;
}
return self::call('answerCallbackQuery', $Payload);
}

public static function sendChatAction(int $Chat_ID, string $Action = 'typing'): array {
return self::call('sendChatAction', ['chat_id' => $Chat_ID, 'action' => $Action]);
}

public static function sendPhoto(int $Chat_ID, string $PhotoUrl, string $Caption = '', array $Markup = []): array {
$Is_Local = is_file($PhotoUrl);

if ($Is_Local) {
$Fields = [
'chat_id' => $Chat_ID,
'photo' => new \CURLFile($PhotoUrl),
'caption' => self::md(self::trimFooterWithoutKeyboard($Caption, $Markup)),
'parse_mode' => 'HTML',
'disable_web_page_preview' => true,
];

if (!empty($Markup)) $Fields['reply_markup'] = json_encode(self::decorateMarkup($Markup), JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE);
$Response = HttpClient::postMultipart(self::url('sendPhoto'), $Fields);
return $Response['Json'] ?? ['ok' => false];
}

$Payload = ['chat_id' => $Chat_ID, 'photo' => $PhotoUrl, 'caption' => self::md(self::trimFooterWithoutKeyboard($Caption, $Markup)), 'parse_mode' => 'HTML', 'disable_web_page_preview' => true];

if (!empty($Markup)) $Payload['reply_markup'] = self::decorateMarkup($Markup);
return self::call('sendPhoto', $Payload);
}

public static function downloadFile(string $FileId, int $MaxBytes = 4194304): ?array {
$Token = self::token();
$CleanId = trim($FileId);
if ($Token === '' || $CleanId === '' || $MaxBytes <= 0) return null;

$Meta = self::call('getFile', ['file_id' => $CleanId]);
if (($Meta['ok'] ?? false) !== true || !is_array($Meta['result'] ?? null)) {
return null;
}

$FilePath = trim((string)($Meta['result']['file_path'] ?? ''));
$FileSize = (int)($Meta['result']['file_size'] ?? 0);
if ($FilePath === '' || str_contains($FilePath, '..') || ($FileSize > 0 && $FileSize > $MaxBytes)) {
return null;
}

$Url = 'https://api.telegram.org/file/bot' . $Token . '/' . implode('/', array_map('rawurlencode', explode('/', ltrim($FilePath, '/'))));
$Resp = HttpClient::get($Url, [], 25);
$Status = (int)($Resp['StatusCode'] ?? 0);
$Bytes = (string)($Resp['Body'] ?? '');
if ($Status < 200 || $Status >= 300 || $Bytes === '' || strlen($Bytes) > $MaxBytes) {
return null;
}

$Info = @getimagesizefromstring($Bytes);
$Mime = is_array($Info) ? strtolower((string)($Info['mime'] ?? '')) : '';
if (!in_array($Mime, ['image/jpeg', 'image/png', 'image/webp', 'image/gif'], true)) {
return null;
}

return ['bytes' => $Bytes, 'mime' => $Mime];
}

public static function sendDocument(int $Chat_ID, string $Document_Path, string $Caption = '', array $Markup = []): array {
if (!is_file($Document_Path)) return ['ok' => false, 'description' => 'document not found'];
$Fields = [
'chat_id' => $Chat_ID,
'document' => new \CURLFile($Document_Path),
'caption' => self::md(self::trimFooterWithoutKeyboard($Caption, $Markup)),
'parse_mode' => 'HTML',
'disable_web_page_preview' => true,
];

if (!empty($Markup)) $Fields['reply_markup'] = json_encode(self::decorateMarkup($Markup), JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE);
$Response = HttpClient::postMultipart(self::url('sendDocument'), $Fields);
return $Response['Json'] ?? ['ok' => false];
}

public static function channelMemberStatus(int $User_ID, string $Channel_Username, ?string $Channel_ID = null): string {
$Token = self::token();

if ($Token === '' || ($Channel_Username === '' && $Channel_ID === null)) return 'unknown';
$Configured_Channel_ID = trim((string)$Channel_ID);
$Chat_ID = $Configured_Channel_ID !== '' && preg_match('/^-?\d+$/', $Configured_Channel_ID) === 1
? $Configured_Channel_ID
: '@' . ltrim($Channel_Username, '@');
$Url = self::API_BASE . $Token . '/getChatMember?chat_id=' . urlencode($Chat_ID) . '&user_id=' . $User_ID;
$Response = HttpClient::get($Url);
$Status = self::parseChatMemberStatus($User_ID, $Response, true);

if ($Status === 'unknown_participant') {
usleep(1000000);
$Status = self::parseChatMemberStatus($User_ID, HttpClient::get($Url), false);
}

return $Status;
}

private static function parseChatMemberStatus(int $User_ID, array $Response, bool $Log_Errors): string {
$Json = $Response['Json'] ?? null;

if (!is_array($Json) || ($Json['ok'] ?? false) !== true) {
$Description = mb_strtolower((string)($Json['description'] ?? $Response['Body'] ?? ''));
$Is_NotMember = str_contains($Description, 'user_not_participant')
|| str_contains($Description, 'user_is_not_a_member')
|| str_contains($Description, 'user is not a member');

if ($Is_NotMember) return 'not_member';
if (str_contains($Description, 'participant_id_invalid') || str_contains($Description, 'user_id_invalid')) return 'unknown_participant';

if ($Log_Errors && str_contains($Description, 'participant_id_invalid') === false) {
$Code = (int)($Response['StatusCode'] ?? 0);
error_log('[Umbrella-Bot][ChannelCheck] getChatMember failed | User=' . $User_ID . ' HTTP=' . $Code . ' Body=' . mb_substr((string)($Response['Body'] ?? ''), 0, 200));
}

return 'unknown';
}
$Status = (string)($Json['result']['status'] ?? '');

if (in_array($Status, ['member', 'creator', 'administrator'], true)) return 'member';
if ($Status === 'restricted') return ((bool)($Json['result']['is_member'] ?? false)) ? 'member' : 'not_member';
if (in_array($Status, ['left', 'kicked'], true)) return 'not_member';
return 'unknown';
}

public static function inlineKeyboard(array $Rows): array {
$Clean = [];

foreach ($Rows as $Row) {
if (!is_array($Row)) continue;
$Buttons = [];

foreach ($Row as $Button) {
if (!is_array($Button)) continue;
if (!isset($Button['text']) || !is_string($Button['text']) || trim($Button['text']) === '') continue;
if (!isset($Button['callback_data']) && !isset($Button['url']) && !isset($Button['web_app'])) continue;

if (isset($Button['callback_data'])) {
$Data = (string)$Button['callback_data'];

if ($Data === '') continue;

if (strlen($Data) > 64) {
error_log('[Umbrella-Bot][Keyboard] callback_data longer than 64 bytes dropped: ' . mb_substr($Data, 0, 40));
continue;
}
}

$Raw_Button_Text = method_exists('Helper', 'repairMojibake') ? Helper::repairMojibake($Button['text']) : $Button['text'];
if (method_exists('Helper', 'stripZwnj')) {
$Raw_Button_Text = Helper::stripZwnj($Raw_Button_Text);
}
$Text = self::decorateText(Helper::digitsToPersian($Raw_Button_Text));

if (mb_strlen($Text) > 64) $Text = mb_substr($Text, 0, 61) . '…';

$Button['text'] = $Text;
$Buttons[] = $Button;
}

if ($Buttons !== []) $Clean[] = $Buttons;
}

return ['inline_keyboard' => $Clean];
}
}
?>
