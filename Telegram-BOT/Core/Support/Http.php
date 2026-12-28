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

$Ch = curl_init($Url);
if ($Ch === false) {
return ['StatusCode' => 0, 'Body' => '', 'Json' => null, 'Error' => 'curl_init failed'];
}

$Options = [
CURLOPT_RETURNTRANSFER => true,
CURLOPT_FOLLOWLOCATION => true,
CURLOPT_MAXREDIRS => self::MAX_REDIRECTS,
CURLOPT_TIMEOUT => max(1, min(120, $Time_Out)),
CURLOPT_CONNECTTIMEOUT => 10,
CURLOPT_HTTPHEADER => $Header_List,
CURLOPT_SSL_VERIFYPEER => true,
CURLOPT_SSL_VERIFYHOST => 2,
CURLOPT_MAXFILESIZE => self::MAX_RESPONSE_BYTES,
];
if (defined('CURLOPT_PROTOCOLS_STR')) {
$Options[CURLOPT_PROTOCOLS_STR] = 'https,http';
$Options[CURLOPT_REDIR_PROTOCOLS_STR] = 'https';
} else {
$Options[CURLOPT_PROTOCOLS] = CURLPROTO_HTTPS | CURLPROTO_HTTP;
$Options[CURLOPT_REDIR_PROTOCOLS] = CURLPROTO_HTTPS;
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

$Raw_Body = curl_exec($Ch);
$Status_Code = (int)curl_getinfo($Ch, CURLINFO_RESPONSE_CODE);
$Error = curl_error($Ch);
unset($Ch);

return [
'StatusCode' => $Status_Code,
'Body' => $Raw_Body === false ? '' : (string)$Raw_Body,
'Json' => $Raw_Body === false ? null : json_decode((string)$Raw_Body, true),
'Error' => $Error,
];
}

private static function isAllowedUrl(string $Url): bool {
$Parts = parse_url(trim($Url));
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

private static function headerList(array $Headers): ?array {
$List = [];
foreach ($Headers as $Key => $Value) {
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
