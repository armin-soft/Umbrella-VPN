<?php
declare(strict_types=1);

require_once __DIR__ . '/../Support/Http.php';
require_once __DIR__ . '/../Support/Helper.php';
require_once __DIR__ . '/../Storage/Repository.php';

final class ReleaseCatalog {
private const CACHE_KEY = 'App_Release_Catalog_Multi_v1';
private const CACHE_TTL = 900;
private const PRIMARY_SOURCE = 'armin-soft/Umbrella-VPN-Releases';
private const FALLBACK_SOURCE = 'armin-soft/Umbrella-VPN';
private const PLATFORM_EXTENSIONS = [
'windows' => ['.exe'],
'android' => ['.apk'],
];
private const PLATFORMS = ['windows', 'android'];
private static ?array $Catalog = null;

private function __construct() {
}

public static function forPlatform(string $Platform): array {
$Platform = strtolower(trim($Platform));
if (!in_array($Platform, self::PLATFORMS, true)) return ['stable' => null, 'beta' => null];
$Catalog = self::catalog();
return $Catalog[$Platform] ?? ['stable' => null, 'beta' => null];
}

private static function catalog(): array {
if (self::$Catalog !== null) return self::$Catalog;
$Cached = self::cachedCatalog();

if (is_array($Cached) && (time() - (int)($Cached['fetched_at'] ?? 0)) < self::CACHE_TTL) {
self::$Catalog = $Cached['releases'];
return self::$Catalog;
}

$Fresh = self::fetchCatalog();
if ($Fresh !== null && self::hasAnyRelease($Fresh)) {
self::$Catalog = $Fresh;
Repository::setSetting(self::CACHE_KEY, json_encode([
'fetched_at' => time(),
'releases' => $Fresh,
], JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_INVALID_UTF8_SUBSTITUTE));
return self::$Catalog;
}

if (is_array($Cached) && self::hasAnyRelease($Cached['releases'])) {
self::$Catalog = $Cached['releases'];
return self::$Catalog;
}

self::$Catalog = $Fresh ?? self::emptyCatalog();
return self::$Catalog;
}

private static function hasAnyRelease(array $Catalog): bool {
foreach (self::PLATFORMS as $Platform) {
foreach (['stable', 'beta'] as $Channel) {
if (is_array($Catalog[$Platform][$Channel] ?? null)) return true;
}
}
return false;
}

private static function cachedCatalog(): ?array {
$Raw = Repository::getSetting(self::CACHE_KEY, '');
if (!is_string($Raw) || $Raw === '') return null;
$Decoded = json_decode($Raw, true);
if (!is_array($Decoded) || !is_array($Decoded['releases'] ?? null)) return null;
return [
'fetched_at' => (int)($Decoded['fetched_at'] ?? 0),
'releases' => self::normalizeCatalog($Decoded['releases']),
];
}

private static function fetchCatalog(): ?array {
$Headers = [
'Accept' => 'application/vnd.github+json',
'X-GitHub-Api-Version' => '2022-11-28',
'User-Agent' => 'Umbrella-VPN-Telegram-Bot',
];

$Primary = self::fetchSourceReleases(self::PRIMARY_SOURCE, $Headers);
if ($Primary === null) {
$Fallback = self::fetchSourceReleases(self::FALLBACK_SOURCE, $Headers);
if ($Fallback === null) return null;
$Catalog = self::emptyCatalog();
self::mergeSourceReleases($Catalog, $Fallback, true);
return $Catalog;
}

$Catalog = self::emptyCatalog();
self::mergeSourceReleases($Catalog, $Primary, true);

$Missing_Channel = false;
foreach (self::PLATFORMS as $Platform) {
foreach (['stable', 'beta'] as $Channel) {
if ($Catalog[$Platform][$Channel] === null) {
$Missing_Channel = true;
break 2;
}
}
}
if ($Missing_Channel) {
$Fallback = self::fetchSourceReleases(self::FALLBACK_SOURCE, $Headers);
if ($Fallback !== null) {
self::mergeSourceReleases($Catalog, $Fallback, true);
}
}

return $Catalog;
}

private static function fetchSourceReleases(string $Source, array $Headers): ?array {
try {
$Response = HttpClient::get('https://api.github.com/repos/' . $Source . '/releases?per_page=100', $Headers, 10);
if ((int)($Response['StatusCode'] ?? 0) !== 200 || !is_array($Response['Json'] ?? null)) return null;
return array_values(array_filter($Response['Json'], static fn($Release): bool => is_array($Release)));
}
catch (Throwable $Error) {
error_log('[Umbrella-Bot][Release-Catalog] ' . $Error->getMessage());
return null;
}
}

private static function mergeSourceReleases(array &$Catalog, array $Rows, bool $Replace_Newer): void {
foreach ($Rows as $Release) {
if (!empty($Release['draft'])) continue;
$Tag = trim((string)($Release['tag_name'] ?? ''));
if ($Tag === '' || !self::isSupportedVersionTag($Tag)) continue;
$Assets = self::normalizeAssets($Release['assets'] ?? []);
$Platforms = self::platformsForRelease($Tag, $Assets);
if ($Platforms === []) continue;
$Is_Beta = !empty($Release['prerelease'])
|| preg_match('/(?:^|[-.])(?:alpha|beta|rc|pre|preview|dev|nightly|canary)(?:[.-]|$)/i', $Tag) === 1;
$Channel = $Is_Beta ? 'beta' : 'stable';
$Published = trim((string)($Release['published_at'] ?? $Release['created_at'] ?? ''));
$Timestamp = $Published !== '' ? (strtotime($Published) ?: 0) : 0;

foreach ($Platforms as $Platform) {
$Platform_Assets = self::assetsForPlatform($Assets, $Platform);
if ($Platform_Assets === [] && $Catalog[$Platform][$Channel] !== null) continue;
$Entry = [
'platform' => $Platform,
'channel' => $Channel,
'tag' => $Tag,
'name' => trim((string)($Release['name'] ?? '')) ?: $Tag,
'url' => self::safeGitHubUrl((string)($Release['html_url'] ?? '')),
'published_at' => $Published,
'timestamp' => $Timestamp,
'notes' => mb_substr(trim((string)($Release['body'] ?? '')), 0, 4000),
'assets' => $Platform_Assets,
];
$Current = $Catalog[$Platform][$Channel];
$Current_Assets = is_array($Current) ? ($Current['assets'] ?? []) : [];
if ($Current === null) {
$Catalog[$Platform][$Channel] = $Entry;
} elseif ($Current_Assets === [] && $Platform_Assets !== []) {
$Catalog[$Platform][$Channel] = $Entry;
} elseif ($Replace_Newer && self::isNewerRelease($Tag, $Timestamp, $Current) && ($Platform_Assets !== [] || $Current_Assets === [])) {
$Catalog[$Platform][$Channel] = $Entry;
}
}
}
}

private static function isNewerRelease(string $Tag, int $Timestamp, array $Current): bool {
$Compare = self::compareVersionTags($Tag, (string)($Current['tag'] ?? ''));
if ($Compare !== 0) return $Compare > 0;
return $Timestamp > (int)($Current['timestamp'] ?? 0);
}

private static function compareVersionTags(string $A, string $B): int {
$Parse = static function (string $Tag): ?array {
$Version = preg_replace('/^v/i', '', trim($Tag)) ?? trim($Tag);
$Version = preg_replace('/-(?:windows|android)$/i', '', $Version) ?? $Version;
if (preg_match('/^(\d+)\.(\d+)\.(\d+)(?:[-.](alpha|beta|rc|pre|preview|dev|nightly|canary)(?:[.-]?(\d+))?)?$/iD', $Version, $M) !== 1) {
return null;
}
$Ranks = ['dev' => 0, 'nightly' => 1, 'canary' => 2, 'alpha' => 3, 'beta' => 4, 'pre' => 5, 'preview' => 5, 'rc' => 6];
$Label = strtolower((string)($M[4] ?? ''));
return [
'core' => [(int)$M[1], (int)$M[2], (int)$M[3]],
'rank' => $Label === '' ? 100 : ($Ranks[$Label] ?? 4),
'num' => (int)($M[5] ?? 0),
];
};
$Left = $Parse($A);
$Right = $Parse($B);
if ($Left === null || $Right === null) return 0;
for ($I = 0; $I < 3; $I++) {
if ($Left['core'][$I] !== $Right['core'][$I]) return $Left['core'][$I] <=> $Right['core'][$I];
}
if ($Left['rank'] !== $Right['rank']) return $Left['rank'] <=> $Right['rank'];
return $Left['num'] <=> $Right['num'];
}

private static function isSupportedVersionTag(string $Tag): bool {
$Version = preg_replace('/^v/i', '', trim($Tag)) ?? trim($Tag);
$Version = preg_replace('/-(?:windows|android)$/i', '', $Version) ?? $Version;
return preg_match('/^\d+\.\d+\.\d+(?:[-.](?:alpha|beta|rc|pre|preview|dev|nightly|canary)(?:[.-]?\d+)?)?$/i', $Version) === 1;
}

private static function platformsForRelease(string $Tag, array $Assets): array {
$Platforms = [];
foreach (self::PLATFORM_EXTENSIONS as $Platform => $_Extensions) {
if (self::assetsForPlatform($Assets, $Platform) !== []) $Platforms[] = $Platform;
}

if (preg_match('/-(windows|android)$/i', $Tag, $Match) === 1) {
$Tag_Platform = strtolower($Match[1]);
if (!in_array($Tag_Platform, $Platforms, true)) $Platforms[] = $Tag_Platform;
}

return $Platforms;
}

private static function assetsForPlatform(array $Assets, string $Platform): array {
$Extensions = self::PLATFORM_EXTENSIONS[$Platform] ?? [];
if ($Extensions === []) return [];

$Matched = array_values(array_filter($Assets, static function (array $Asset) use ($Extensions): bool {
$Name = strtolower(trim((string)($Asset['name'] ?? '')));
foreach ($Extensions as $Extension) {
if (str_ends_with($Name, $Extension)) return true;
}
return false;
}));

if ($Platform === 'windows' && count($Matched) > 1) {
$Installers = array_values(array_filter($Matched, static function (array $Asset): bool {
$Name = strtolower((string)($Asset['name'] ?? ''));
return !str_contains($Name, 'uninstall') && !str_contains($Name, 'unins');
}));
if ($Installers !== []) $Matched = $Installers;
usort($Matched, static function (array $A, array $B): int {
$Rank = static function (string $Name): int {
$Lower = strtolower($Name);
if (str_contains($Lower, 'setup') || str_contains($Lower, 'installer') || str_contains($Lower, 'install')) return 0;
if (str_contains($Lower, 'helper') || str_contains($Lower, 'update')) return 2;
return 1;
};
$Diff = $Rank((string)($A['name'] ?? '')) <=> $Rank((string)($B['name'] ?? ''));
return $Diff !== 0 ? $Diff : strcmp((string)($A['name'] ?? ''), (string)($B['name'] ?? ''));
});
}

if ($Platform === 'android' && count($Matched) > 1) {
usort($Matched, static function (array $A, array $B): int {
$Rank = static function (string $Name): int {
$Lower = strtolower($Name);
if (str_contains($Lower, 'universal')) return 0;
if (str_contains($Lower, 'arm64')) return 1;
if (str_contains($Lower, 'armeabi')) return 2;
if (str_contains($Lower, 'x86_64')) return 3;
return 4;
};
$Diff = $Rank((string)($A['name'] ?? '')) <=> $Rank((string)($B['name'] ?? ''));
return $Diff !== 0 ? $Diff : strcmp((string)($A['name'] ?? ''), (string)($B['name'] ?? ''));
});
}

return $Matched;
}

private static function emptyCatalog(): array {
$Catalog = [];
foreach (self::PLATFORMS as $Platform) $Catalog[$Platform] = ['stable' => null, 'beta' => null];
return $Catalog;
}

private static function normalizeCatalog(array $Catalog): array {
$Normalized = self::emptyCatalog();
foreach (self::PLATFORMS as $Platform) {
foreach (['stable', 'beta'] as $Channel) {
$Entry = $Catalog[$Platform][$Channel] ?? null;
if (!is_array($Entry)) continue;
$Tag = trim((string)($Entry['tag'] ?? ''));
if (!self::isSupportedVersionTag($Tag)) continue;
$Normalized[$Platform][$Channel] = [
'platform' => $Platform,
'channel' => $Channel,
'tag' => $Tag,
'name' => mb_substr(trim((string)($Entry['name'] ?? '')), 0, 255),
'url' => self::safeGitHubUrl((string)($Entry['url'] ?? '')),
'published_at' => trim((string)($Entry['published_at'] ?? '')),
'timestamp' => (int)($Entry['timestamp'] ?? 0),
'notes' => mb_substr((string)($Entry['notes'] ?? ''), 0, 4000),
'assets' => self::assetsForPlatform(self::normalizeAssets($Entry['assets'] ?? []), $Platform),
];
}
}
return $Normalized;
}

private static function normalizeAssets(mixed $Assets): array {
if (!is_array($Assets)) return [];
$Normalized = [];
foreach ($Assets as $Asset) {
if (!is_array($Asset)) continue;
$Name = mb_substr(trim((string)($Asset['name'] ?? '')), 0, 255);
$Url = self::safeGitHubUrl((string)($Asset['browser_download_url'] ?? $Asset['url'] ?? ''));
if ($Name === '' || $Url === '') continue;
if (count($Normalized) >= 50) break;
$Normalized[] = [
'name' => $Name,
'url' => $Url,
'size' => max(0, (int)($Asset['size'] ?? 0)),
];
}
return $Normalized;
}

private static function safeGitHubUrl(string $Url): string {
$Url = trim($Url);
$Parts = parse_url($Url);
if (!is_array($Parts) || strtolower((string)($Parts['scheme'] ?? '')) !== 'https'
|| strtolower((string)($Parts['host'] ?? '')) !== 'github.com'
|| isset($Parts['user']) || isset($Parts['pass'])
|| (isset($Parts['port']) && (int)$Parts['port'] !== 443)) return '';
$Path = (string)($Parts['path'] ?? '');
foreach ([self::PRIMARY_SOURCE, self::FALLBACK_SOURCE] as $Source) {
if (str_starts_with($Path, '/' . $Source . '/')) return $Url;
}
return '';
}
}
?>