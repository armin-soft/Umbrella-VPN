<?php
declare(strict_types=1);

final class Menu {
public const BACK_LABEL = '🔙 بازگشت به منوی قبل';

public const HOME_LABEL = '🏠 بازگشت به منوی اصلی';
public const ADMIN_HOME_LABEL = '🛠 بازگشت به منوی مدیریت';

private function __construct() {
}

public const ADMIN_HOME_CALL = 'مدیریت';

public const USER_HOME_CALL = 'منوی خدمات ربات';

public const ROW_LIMIT = 2;

public static function button(string $Label, string $Call): array {
return ['text' => trim($Label), 'callback_data' => trim($Call)];
}

public static function link(string $Label, string $Url): array {
return ['text' => trim($Label), 'url' => trim($Url)];
}

public static function rows(array $Rows): array {
$Out = [];

foreach ($Rows as $Row) {
if (!is_array($Row)) {
continue;
}

$Buttons = [];

foreach ($Row as $Pair) {
if (!is_array($Pair) || count($Pair) < 2) {
continue;
}

$Label = trim((string)$Pair[0]);
$Call = trim((string)$Pair[1]);

if ($Label === '' || $Call === '') {
continue;
}

$Buttons[] = self::button($Label, $Call);

if (count($Buttons) >= self::ROW_LIMIT) {
break;
}
}

if ($Buttons !== []) {
$Out[] = $Buttons;
}
}

return $Out;
}

public static function back(string $Title, string $Call): array {
unset($Title);

return [self::button(self::BACK_LABEL, $Call)];
}

public static function adminHome(): array {
return [self::button(self::ADMIN_HOME_LABEL, self::ADMIN_HOME_CALL)];
}

public static function userHome(): array {
return [self::button(self::HOME_LABEL, self::USER_HOME_CALL)];
}

public static function adminNav(string $Back_Title, string $Back_Call): array {
if (trim($Back_Call) === self::ADMIN_HOME_CALL) {
return [self::adminHome()];
}

return [self::back($Back_Title, $Back_Call), self::adminHome()];
}

public static function userNav(string $Back_Title, string $Back_Call): array {
if (trim($Back_Call) === self::USER_HOME_CALL) {
return [self::userHome()];
}

return [self::back($Back_Title, $Back_Call), self::userHome()];
}

public static function pages(int $Page, int $PageCount, string $Prefix): array {
$Rows = [];
if ($Page > 0) $Rows[] = [self::button('⬅️ صفحه قبل', $Prefix . ($Page - 1))];
if ($Page + 1 < $PageCount) $Rows[] = [self::button('➡️ صفحه بعد', $Prefix . ($Page + 1))];
return $Rows;
}

public static function textPage(string $Text, int $Page): array {
$Count = max(1, (int)ceil(mb_strlen($Text) / 1800));
$Page = max(0, min($Page, $Count - 1));
$Part = mb_substr($Text, $Page * 1800, 1800);
$Part = str_replace(['*', '`', '[', ']'], ['＊', '｀', '［', '］'], $Part);
return [htmlspecialchars($Part, ENT_NOQUOTES | ENT_SUBSTITUTE, 'UTF-8'), $Page, $Count];
}

public static function pageLabel(int $Page, int $PageCount): string {
return "\nصفحه " . Helper::toPersian((string)($Page + 1)) . ' از ' . Helper::toPersian((string)$PageCount) . "\n";
}

public static function bullets(array $Items): string {
$Items = array_values(array_filter(array_map(static fn ($Item): string => trim((string)$Item), $Items), static fn (string $Item): bool => $Item !== ''));
$Last = count($Items) - 1;
$Out = '';

foreach ($Items as $Index => $Item) {
$Out .= ($Index === $Last ? '☂️ ' : '🔹 ') . $Item . "\n";
}

return $Out;
}

public static function section(string $Icon, string $Title, array $Items = []): string {
$Text = "\n" . trim($Icon . ' ' . $Title) . "\n";

if ($Items !== []) {
$Text .= self::bullets($Items);
}

return $Text;
}

public static function isNavigationOnly(array $Markup): bool {
$Rows = $Markup['inline_keyboard'] ?? $Markup;

if (!is_array($Rows) || $Rows === []) return false;
$Seen = 0;

foreach ($Rows as $Row) {
if (!is_array($Row)) continue;

foreach ($Row as $Button) {
if (!is_array($Button)) continue;
$Text = trim((string)($Button['text'] ?? ''));
$Call = trim((string)($Button['callback_data'] ?? ''));

if ($Text === '') continue;
$Seen++;

if (isset($Button['url']) || isset($Button['web_app'])) return false;
if (str_contains($Text, '')) continue;
if (str_contains($Text, 'بازگشت')) continue;
if (str_contains($Text, 'انصراف')) continue;
if (str_contains($Text, 'لغو')) continue;
if (in_array($Call, [self::ADMIN_HOME_CALL, self::USER_HOME_CALL], true)) continue;

return false;
}
}

return $Seen > 0;
}

public static function stripFooter(string $Text): string {
$Stripped = (string)preg_replace('/\n*[—\-]{3,}\s*\n+\s*\s*جهت استفاده از امکانات[^\n]*/u', '', $Text);
$Stripped = (string)preg_replace('/\n*(?:[—\-]{3,}\s*)+$/u', '', $Stripped);
$Stripped = rtrim($Stripped, " \t\n*");

return $Stripped === '' ? $Text : $Stripped;
}

public static function problems(array $Rows): array {
$Problems = [];
$Seen = [];

foreach ($Rows as $Row_Index => $Row) {
if (!is_array($Row) || $Row === []) {
$Problems[] = 'ردیف ' . ($Row_Index + 1) . ' خالی است.';
continue;
}

foreach ($Row as $Button) {
if (!is_array($Button)) {
$Problems[] = 'ردیف ' . ($Row_Index + 1) . ' دکمه نامعتبر دارد.';
continue;
}

$Text = trim((string)($Button['text'] ?? ''));
$Data = trim((string)($Button['callback_data'] ?? ''));

if ($Text === '') {
$Problems[] = 'ردیف ' . ($Row_Index + 1) . ' دکمه بدون متن دارد.';
continue;
}

if (mb_strlen($Text) > 64) {
$Problems[] = 'متن دکمه «' . mb_substr($Text, 0, 20) . '…» بیش از ۶۴ نویسه است.';
}

if ($Data === '') {
continue;
}

if (strlen($Data) > 64) {
$Problems[] = 'شناسه فراخوان دکمه «' . $Text . '» بیش از ۶۴ بایت است.';
}

if (isset($Seen[$Data])) {
$Problems[] = 'دکمه تکراری در همین صفحه: ' . $Data;
}

$Seen[$Data] = true;
}
}

return $Problems;
}
}
