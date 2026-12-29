<?php
declare(strict_types=1);

final class HttpClient {
private const USER_AGENT = 'Umbrella-VPN-Bot/1.0';
private const MAX_REDIRECTS = 5;
private const MAX_RESPONSE_BYTES = 33554432;

private function __construct() {
}

public static function get(string $Url, array $Headers = [], int $Time_Out = 30): array {
return self::request('GET', $Url, null, $Headers, $Time_Out);
}

public static function post(string $Url, mixed $Body = null, array $Headers = [], int $Time_Out = 30): array {
return self::request('POST', $Url, $Body, $Headers, $Time_Out);
}

public static function postMultipart(string $Url, array $Fields, array $Headers = [], int $Time_Out = 60): array {
$Multipart = [];
foreach ($Fields as $Name => $Value) {
$Multipart[$Name] = $Value instanceof \CURLFile ? $Value : (string)$Value;
}
return self::request('POST', $Url, $Multipart, $Headers, $Time_Out, true);
}

public static function patch(string $Url, mixed $Body = null, array $Headers = [], int $Time_Out = 30): array {
return self::request('PATCH', $Url, $Body, $Headers, $Time_Out);
}

public static function delete(string $Url, array $Headers = [], int $Time_Out = 30): array {
return self::request('DELETE', $Url, null, $Headers, $Time_Out);
}

private static function request(string $Method, string $Url, mixed $Body, array $Headers, int $Time_Out, bool $Multipart = false): array {
if (!self::isAllowedUrl($Url)) {
return ['StatusCode' => 0, 'Body' => '', 'Json' => null, 'Error' => 'URL is not allowed (HTTPS required, HTTP only for localhost)'];
}
$Header_List = self::headerList($Headers);
if ($Header_List === null) {
return ['StatusCode' => 0, 'Body' => '', 'Json' => null, 'Error' => 'Invalid header'];
}

$Deadline = microtime(true) + max(1, min(120, $Time_Out));
$Current_Url = trim($Url);
$Redirects = 0;

while (true) {
$Remaining = (int)ceil($Deadline - microtime(true));
if ($Remaining < 1) {
return ['StatusCode' => 0, 'Body' => '', 'Json' => null, 'Error' => 'Request timed out'];
}

$Result = self::requestOnce($Method, $Current_Url, $Body, $Header_List, $Remaining, $Multipart);
$Status_Code = (int)$Result['StatusCode'];
$Location = trim((string)$Result['Location']);

if ($Method !== 'GET' || $Location === '' || !in_array($Status_Code, [301, 302, 303, 307, 308], true)) {
return [
'StatusCode' => $Status_Code,
'Body' => (string)$Result['Body'],
'Json' => json_decode((string)$Result['Body'], true),
'Error' => (string)$Result['Error'],
];
}

if ($Redirects >= self::MAX_REDIRECTS) {
return ['StatusCode' => 0, 'Body' => '', 'Json' => null, 'Error' => 'Too many redirects'];
}

$Next_Url = self::resolveRedirect($Current_Url, $Location);
if ($Next_Url === null || !self::isAllowedRedirect($Current_Url, $Next_Url)) {
return ['StatusCode' => 0, 'Body' => '', 'Json' => null, 'Error' => 'Redirect target is not allowed'];
}

if (!self::sameHost($Current_Url, $Next_Url)) {
$Header_List = array_values(array_filter(
$Header_List,
static fn(string $Header): bool => !self::isSensitiveHeader($Header)
));
}

$Current_Url = $Next_Url;
$Redirects++;
}
}

private static function requestOnce(string $Method, string $Url, mixed $Body, array $Header_List, int $Time_Out, bool $Multipart): array {
$Ch = curl_init($Url);
if ($Ch === false) {
return ['StatusCode' => 0, 'Body' => '', 'Error' => 'curl_init failed', 'Location' => ''];
}

$Raw_Body = '';
$Too_Large = false;
$Location = '';

$Options = [
CURLOPT_RETURNTRANSFER => false,
CURLOPT_FOLLOWLOCATION => false,
CURLOPT_TIMEOUT => max(1, min(120, $Time_Out)),
CURLOPT_CONNECTTIMEOUT => min(10, max(1, $Time_Out)),
CURLOPT_HTTPHEADER => $Header_List,
CURLOPT_SSL_VERIFYPEER => true,
CURLOPT_SSL_VERIFYHOST => 2,
CURLOPT_MAXFILESIZE => self::MAX_RESPONSE_BYTES,
CURLOPT_WRITEFUNCTION => static function ($Handle, string $Chunk) use (&$Raw_Body, &$Too_Large): int {
if (strlen($Raw_Body) + strlen($Chunk) > self::MAX_RESPONSE_BYTES) {
$Too_Large = true;
return 0;
}
$Raw_Body .= $Chunk;
return strlen($Chunk);
},
CURLOPT_HEADERFUNCTION => static function ($Handle, string $Line) use (&$Location): int {
if (stripos($Line, 'Location:') === 0) {
$Location = trim(substr($Line, strlen('Location:')));
}
return strlen($Line);
},
];
if (defined('CURLOPT_PROTOCOLS_STR')) {
$Options[CURLOPT_PROTOCOLS_STR] = 'https,http';
} else {
$Options[CURLOPT_PROTOCOLS] = CURLPROTO_HTTPS | CURLPROTO_HTTP;
}
$Bundle = self::certificateBundle();
if ($Bundle !== null) {
$Options[CURLOPT_CAINFO] = $Bundle;
}
if (!self::hasHeader($Header_List, 'User-Agent')) {
$Options[CURLOPT_USERAGENT] = self::USER_AGENT;
}
curl_setopt_array($Ch, $Options);

if ($Method === 'POST') {
curl_setopt($Ch, CURLOPT_POST, true);
} elseif ($Method !== 'GET') {
curl_setopt($Ch, CURLOPT_CUSTOMREQUEST, $Method);
}

if ($Multipart) {
curl_setopt($Ch, CURLOPT_POSTFIELDS, $Body);
} elseif (is_array($Body)) {
curl_setopt($Ch, CURLOPT_POSTFIELDS, json_encode($Body, JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE));
if (!self::hasHeader($Header_List, 'Content-Type')) {
$Header_List[] = 'Content-Type: application/json; charset=utf-8';
curl_setopt($Ch, CURLOPT_HTTPHEADER, $Header_List);
}
} elseif (is_string($Body) && $Body !== '') {
curl_setopt($Ch, CURLOPT_POSTFIELDS, $Body);
}

$Ok = curl_exec($Ch);
$Status_Code = (int)curl_getinfo($Ch, CURLINFO_RESPONSE_CODE);
$Error = curl_error($Ch);
unset($Ch);

if ($Too_Large) {
return [
'StatusCode' => 0,
'Body' => '',
'Error' => 'Response body exceeds ' . self::MAX_RESPONSE_BYTES . ' bytes',
'Location' => '',
];
}

return [
'StatusCode' => $Status_Code,
'Body' => $Ok === false ? '' : $Raw_Body,
'Error' => $Error,
'Location' => $Location,
];
}

private static function isAllowedUrl(string $Url): bool {
$Url = trim($Url);
if ($Url === '' || preg_match('/[\x00-\x20\x7F]/', $Url) === 1) {
return false;
}
$Parts = parse_url($Url);
if (!is_array($Parts) || empty($Parts['host']) || isset($Parts['user']) || isset($Parts['pass'])) {
return false;
}
$Scheme = strtolower((string)($Parts['scheme'] ?? ''));
if ($Scheme === 'https') {
return true;
}
if ($Scheme !== 'http') {
return false;
}
$Host = strtolower(trim((string)$Parts['host'], '[]'));
return in_array($Host, ['localhost', '127.0.0.1', '::1'], true);
}

private static function isAllowedRedirect(string $From_Url, string $To_Url): bool {
if (!self::isAllowedUrl($To_Url)) {
return false;
}
$From_Scheme = strtolower((string)(parse_url($From_Url, PHP_URL_SCHEME) ?? ''));
$To_Scheme = strtolower((string)(parse_url($To_Url, PHP_URL_SCHEME) ?? ''));
if ($From_Scheme === 'https') {
return $To_Scheme === 'https';
}
return self::sameHost($From_Url, $To_Url);
}

private static function sameHost(string $A, string $B): bool {
$Host_A = strtolower(trim((string)(parse_url($A, PHP_URL_HOST) ?? ''), '[]'));
$Host_B = strtolower(trim((string)(parse_url($B, PHP_URL_HOST) ?? ''), '[]'));
$Port_A = (int)(parse_url($A, PHP_URL_PORT) ?? 0);
$Port_B = (int)(parse_url($B, PHP_URL_PORT) ?? 0);
return $Host_A !== '' && $Host_A === $Host_B && $Port_A === $Port_B;
}

private static function isSensitiveHeader(string $Header): bool {
$Name = strtolower(trim(explode(':', $Header, 2)[0]));
return in_array($Name, ['authorization', 'cookie', 'proxy-authorization'], true)
|| str_contains($Name, 'api-key')
|| str_contains($Name, 'apikey')
|| str_contains($Name, 'auth')
|| str_contains($Name, 'token')
|| str_contains($Name, 'secret')
|| str_contains($Name, 'password');
}

private static function resolveRedirect(string $Base_Url, string $Location): ?string {
$Location = trim($Location);
if ($Location === '' || preg_match('/[\x00-\x20\x7F]/', $Location) === 1) {
return null;
}
if (preg_match('#^[a-z][a-z0-9+.-]*://#i', $Location) === 1) {
return $Location;
}
$Parts = parse_url($Base_Url);
if (!is_array($Parts) || empty($Parts['scheme']) || empty($Parts['host'])) {
return null;
}
$Scheme = strtolower((string)$Parts['scheme']);
$Host = (string)$Parts['host'];
$Port = isset($Parts['port']) ? ':' . (int)$Parts['port'] : '';
if (str_starts_with($Location, '//')) {
return $Scheme . ':' . $Location;
}
if (str_starts_with($Location, '/')) {
return $Scheme . '://' . $Host . $Port . $Location;
}
$Path = (string)($Parts['path'] ?? '/');
$Directory = str_ends_with($Path, '/') ? $Path : substr($Path, 0, (int)strrpos($Path, '/') + 1);
if ($Directory === '') {
$Directory = '/';
}
return $Scheme . '://' . $Host . $Port . $Directory . $Location;
}

private static function headerList(array $Headers): ?array {
$List = [];
foreach ($Headers as $Key => $Value) {
if (!is_scalar($Value) && $Value !== null) {
return null;
}
$Name = trim((string)$Key);
$Text = (string)$Value;
if (preg_match("/^[!#$%&'*+.^_`|~0-9A-Za-z-]+$/D", $Name) !== 1
|| preg_match('/[\r\n\0]/', $Text) === 1) {
return null;
}
$List[] = $Name . ': ' . $Text;
}
return $List;
}

private static function hasHeader(array $Headers, string $Target): bool {
foreach ($Headers as $Header) {
if (stripos($Header, $Target . ':') === 0) return true;
}
return false;
}

private static function certificateBundle(): ?string {
static $Cached = false;
static $Path = null;
if ($Cached) return $Path;
$Cached = true;
$Ini = (string)(ini_get('curl.cainfo') ?: ini_get('openssl.cafile') ?: '');
if ($Ini !== '' && is_file($Ini)) {
return $Path = $Ini;
}
return $Path = null;
}
}
?>
