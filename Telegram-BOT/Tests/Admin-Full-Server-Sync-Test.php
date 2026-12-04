<?php
declare(strict_types=1);

// Static contract checks for the database "full sync with server" button.
// The behavioural path needs the live Database/ServerClient, so these checks
// pin the wiring, the safety guards, and the no-delete upsert contract.

$Failures = 0;
function ok(bool $Cond, string $Label): void {
    global $Failures;
    if ($Cond) {
        echo "PASS: {$Label}\n";
        return;
    }
    $Failures++;
    echo "FAIL: {$Label}\n";
}

$Root = dirname(__DIR__);
$Admin = (string)file_get_contents($Root . '/Bot/Admin.php');
$Dispatch = (string)file_get_contents($Root . '/Bot/Dispatcher.php');

// Menu wiring
ok(str_contains($Admin, "[['🔁همگام سازی کامل با سرور', 'admin_db_full_sync']]"), 'database menu has the full-sync button');
ok(str_contains($Dispatch, "'admin_db_full_sync' => AdminFlow::askFullServerSync("), 'dispatcher routes the confirmation step');
ok(str_contains($Dispatch, "'admin_db_full_sync_go' => AdminFlow::runFullServerSync("), 'dispatcher routes the confirmed run');

// Extract function bodies to check their contracts.
function bodyOf(string $Source, string $Signature): string {
    $Start = strpos($Source, $Signature);
    if ($Start === false) return '';
    // Methods in Admin.php start at column 0, so match with or without indentation.
    if (preg_match('/\n[ \t]*(?:public |private |protected )?static function /', $Source, $M, PREG_OFFSET_CAPTURE, $Start + 1) === 1) {
        $End = (int)$M[0][1];
    } else {
        $End = strlen($Source);
    }
    return substr($Source, $Start, $End - $Start);
}

$Run = bodyOf($Admin, 'public static function runFullServerSync(');
$Prune = bodyOf($Admin, 'private static function pruneLocalUsersMissingOnServer(');
$Fetch = bodyOf($Admin, 'private static function fetchServerUserIdsForSync(');
$AutoUpdate = bodyOf($Admin, 'public static function autoUpdateAllUsers(');

ok($Run !== '' && $Prune !== '' && $Fetch !== '', 'new sync functions exist');

// Safety guards: nothing is deleted when the server list is unusable.
ok(str_contains($Fetch, "'error' => 'فهرست دریافتی از سرور خالی بود"), 'empty server list aborts before any change');
ok(str_contains($Fetch, "if (\$Rows === null || \$Status < 200 || \$Status >= 300)"), 'failed server fetch aborts before any change');
ok(str_contains($Fetch, "if (\$Ids === [])"), 'server list without client IDs aborts');
ok(str_contains($Prune, 'count($Orphans) * 2 > max(1, $Result[\'checked\'])'), 'more than half missing aborts the prune');
ok(str_contains($Run, "if (\$Fetch['error'] !== '')") && str_contains($Run, 'self::pruneLocalUsersMissingOnServer('), 'run stops on fetch error before pruning');

// Deletion is scoped: revoke sessions, clear account fields, keep transactions.
ok(str_contains($Prune, 'AppAccountRevocation::revoke('), 'orphan prune revokes app sessions');
ok(str_contains($Prune, 'Repository::clearUsersByClientId('), 'orphan prune clears account fields by client ID');
ok(!str_contains($Prune, "'skipped'") && !str_contains($Prune, "Telegram_ID'] <= 0"), 'orphan prune no longer skips rows without a Telegram ID');
$RepoSrc = (string)file_get_contents($Root . '/Core/Storage/Repository.php');
ok(str_contains($RepoSrc, 'public static function clearUsersByClientId(') && str_contains($RepoSrc, 'WHERE TRIM(`Client_ID`) = ?'), 'repository clears users by client ID with the same column whitelist');
ok(str_contains($Run, "'admin_db_full_sync'") && str_contains($Run, "Menu::adminNav('مدیریت دیتابیس', 'منوی سیستم')"), 'sync result is a submenu under the database section');
ok(!str_contains($Run, 'skipped'), 'sync summary no longer reports skipped rows');
ok(!preg_match('/DELETE\s+FROM\s+`?(Transactions|Payments|Wallet)/i', $Prune), 'orphan prune never deletes transaction or payment rows');

// The upsert stays delete-free, as the existing contract requires.
ok($AutoUpdate !== '' && !str_contains(strtoupper($AutoUpdate), 'DELETE FROM'), 'autoUpdateAllUsers still contains zero DELETE statements');

echo $Failures === 0 ? "ALL PASSED\n" : "{$Failures} FAILED\n";
exit($Failures === 0 ? 0 : 1);
