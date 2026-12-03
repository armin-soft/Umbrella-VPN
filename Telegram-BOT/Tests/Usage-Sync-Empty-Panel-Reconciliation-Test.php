<?php
declare(strict_types=1);

error_reporting(E_ALL);

final class ServerClient {
    public static array $ListResponse = ['StatusCode' => 200, 'Json' => []];

    public static function listUsers(): array {
        return self::$ListResponse;
    }
}

final class Repository {
    public static array $Users = [];
    public static array $Settings = [];
    public static int $SnapshotRotations = 0;
    public static int $UsageSnapshotUpdates = 0;

    public static function rotateUsageSnapshots(): void {
        self::$SnapshotRotations++;
    }

    public static function allUserIds(): array {
        return array_keys(self::$Users);
    }

    public static function getUser(int $Id): array {
        return self::$Users[$Id] ?? [];
    }

    public static function getUserByClientId(string $Uuid): array {
        foreach (self::$Users as $User) {
            if ((string)($User['Client_ID'] ?? '') === $Uuid) return $User;
        }
        return [];
    }

    public static function findUserByPhone(string $Phone, int $Exclude = 0): array {
        return [];
    }

    public static function setSetting(string $Key, string $Value): void {
        self::$Settings[$Key] = $Value;
    }

    public static function updateUsageSnapshotValues(): void {
        self::$UsageSnapshotUpdates++;
    }
}

final class Common {
    public static array $SyncCalls = [];

    public static function syncSubscriptionFromServer(array $User, ?array $Server_Row = null): array {
        self::$SyncCalls[] = ['user' => $User, 'row' => $Server_Row];
        return $User;
    }
}

function extractSchedulerMethod(string $Source, string $Name): string {
    $Tokens = token_get_all($Source);
    $Function_Index = null;

    for ($I = 0, $Count = count($Tokens); $I < $Count; $I++) {
        $Token = $Tokens[$I];
        if (!is_array($Token) || $Token[0] !== T_FUNCTION) continue;

        $Next = $I + 1;
        while ($Next < $Count && is_array($Tokens[$Next]) && $Tokens[$Next][0] === T_WHITESPACE) {
            $Next++;
        }
        if (isset($Tokens[$Next]) && is_array($Tokens[$Next]) && $Tokens[$Next][0] === T_STRING && $Tokens[$Next][1] === $Name) {
            $Function_Index = $I;
            break;
        }
    }

    if ($Function_Index === null) throw new RuntimeException('Scheduler method not found: ' . $Name);

    $Method = 'public static ';
    $Depth = 0;
    $Started = false;

    for ($I = $Function_Index; $I < count($Tokens); $I++) {
        $Token = $Tokens[$I];
        $Text = is_array($Token) ? $Token[1] : $Token;
        $Method .= $Text;

        if ($Text === '{') {
            $Depth++;
            $Started = true;
        } elseif ($Text === '}' && $Started) {
            $Depth--;
            if ($Depth === 0) return $Method;
        }
    }

    throw new RuntimeException('Unclosed Scheduler method: ' . $Name);
}

$Scheduler_Source = (string)file_get_contents(dirname(__DIR__) . '/Bot/Scheduler.php');
$Refresh_Method = extractSchedulerMethod($Scheduler_Source, 'refreshUsagesNow');
eval('final class SchedulerSyncHarness {'
    . 'private static function alertUsageSyncFailure(int $Status, string $Detail): void {} '
    . $Refresh_Method
    . '}');

function assertEmptyPanelSync(bool $Condition, string $Message): void {
    if (!$Condition) throw new RuntimeException('FAIL: ' . $Message);
}

Repository::$Users = [
    592526230 => [
        'Telegram_ID' => 592526230,
        'Client_ID' => 'deleted-panel-uuid',
        'Full_Name' => 'کاربر حذف‌شده از پنل',
    ],
];
ServerClient::$ListResponse = ['StatusCode' => 200, 'Json' => []];

$Synced = SchedulerSyncHarness::refreshUsagesNow();

assertEmptyPanelSync($Synced === 0, 'a valid empty array has no live rows to count as updated');
assertEmptyPanelSync(count(Common::$SyncCalls) === 1, 'a successful empty panel list still reconciles each previously linked local user');
assertEmptyPanelSync(
    (string)(Common::$SyncCalls[0]['user']['Client_ID'] ?? '') === 'deleted-panel-uuid'
    && Common::$SyncCalls[0]['row'] === null,
    'the missing UUID is checked through the normal per-user sync path so 404 revocation can run'
);
assertEmptyPanelSync(Repository::$SnapshotRotations === 1 && Repository::$UsageSnapshotUpdates === 1, 'normal usage snapshot maintenance still runs for an empty list');
assertEmptyPanelSync(preg_match('/^\d{4}-\d{2}-\d{2} \d{2}$/', (string)(Repository::$Settings['Last_Usage_Sync'] ?? '')) === 1, 'valid empty response records a successful hourly sync');

echo "usage_sync_empty_panel_reconciliation_test: 5 checks passed\n";
