<?php
declare(strict_types=1);

final class FakeStatement {
public function __construct(private int $Rows) {}
public function rowCount(): int { return $this->Rows; }
}
final class Database {
public static array $Tables = [];
public static int $Auto = 1;
public static int $LastId = 0;
private static ?Database $Instance = null;
private const UNIQUES = [
'Commerce_Discount_Codes' => [['Code']],
'Commerce_Discount_Redemptions' => [['Code', 'Order_Ref']],
'Commerce_Pending_Quotes' => [['User_ID'], ['Quote_ID']],
'Commerce_Referral_Codes' => [['User_ID'], ['Code']],
'Commerce_Referrals' => [['Referee_ID']],
'Commerce_Gift_Codes' => [['Code_Hash']],
'Commerce_Loyalty' => [['User_ID']],
'Commerce_Loyalty_Ledger' => [['User_ID', 'Ref']],
'Commerce_Invoices' => [['User_ID', 'Ref']],
'Commerce_Family_Members' => [['Owner_ID', 'Phone']],
'App_Totp' => [['User_ID']],
];
public static function getInstance(): Database { return self::$Instance ??= new Database(); }
private static function &table(string $Name): array {
if (!isset(self::$Tables[$Name])) self::$Tables[$Name] = [];
return self::$Tables[$Name];
}
private static function eq(mixed $A, mixed $B): bool {
if (is_numeric($A) && is_numeric($B)) return (float)$A === (float)$B;
return (string)$A === (string)$B;
}
private static function matches(array $Row, string $Where, array $Params, int &$Pos): bool {
if (trim($Where) === '') return true;
foreach (preg_split('/\s+AND\s+/i', trim($Where)) as $Cond) {
$Cond = trim($Cond);
if (preg_match('/^\(\? = 0 OR `(\w+)` < \?\)$/', $Cond, $M)) {
$Max = $Params[$Pos++]; $Max2 = $Params[$Pos++];
if (!((int)$Max === 0 || (float)($Row[$M[1]] ?? 0) < (float)$Max2)) return false;
continue;
}
if (preg_match('/^`(\w+)` = (-?[0-9]+)$/', $Cond, $M)) {
if (!self::eq($Row[$M[1]] ?? null, (int)$M[2])) return false;
continue;
}
if (preg_match("/^`(\w+)` = '([^']*)'$/", $Cond, $M)) {
if (!self::eq($Row[$M[1]] ?? null, $M[2])) return false;
continue;
}
if (preg_match('/^`(\w+)` (>=|<=|>|<|=) \?$/', $Cond, $M)) {
$Value = $Params[$Pos++];
$Cell = $Row[$M[1]] ?? null;
$Ok = match ($M[2]) {
'=' => self::eq($Cell, $Value),
'>=' => (float)$Cell >= (float)$Value,
'<=' => (float)$Cell <= (float)$Value,
'>' => (float)$Cell > (float)$Value,
'<' => (float)$Cell < (float)$Value,
};
if (!$Ok) return false;
continue;
}
throw new RuntimeException('fake db: unsupported condition ' . $Cond);
}
return true;
}
private static function splitWhere(string $Sql): array {
$Parts = preg_split('/\s+WHERE\s+/i', $Sql, 2);
$Where = $Parts[1] ?? '';
$Where = (string)preg_replace('/\s+ORDER BY\s+.*$/i', '', $Where);
$Where = (string)preg_replace('/\s+LIMIT\s+\d+\s*$/i', '', $Where);
return [$Parts[0], trim($Where)];
}
public function execute(string $Sql, array $Params = []): FakeStatement {
$Sql = trim((string)preg_replace('/\s+/', ' ', $Sql));
if (preg_match('/^INSERT INTO `(\w+)` \(([^)]+)\) VALUES \(([^)]+)\)(.*)$/', $Sql, $M)) {
$Table = &self::table($M[1]);
$Cols = array_map(static fn(string $C): string => trim($C, " `"), explode(',', $M[2]));
$Tokens = array_map('trim', explode(',', $M[3]));
$Row = [];
$Pos = 0;
foreach ($Cols as $I => $Col) {
$Token = $Tokens[$I] ?? '?';
if ($Token === '?') $Row[$Col] = $Params[$Pos++] ?? null;
elseif (strtoupper($Token) === 'NULL') $Row[$Col] = null;
elseif (preg_match("/^'([^']*)'$/", $Token, $T)) $Row[$Col] = $T[1];
else $Row[$Col] = is_numeric($Token) ? $Token + 0 : $Token;
}
if (!isset($Row['ID']) && in_array($M[1], ['Commerce_Discount_Redemptions', 'Commerce_Loyalty_Ledger', 'Commerce_Invoices', 'Commerce_Family_Members', 'Commerce_Card_Payments', 'Commerce_Port_Requests'], true)) {
$Row = ['ID' => self::$Auto++] + $Row;
}
self::$LastId = (int)($Row['ID'] ?? 0);
foreach (self::UNIQUES[$M[1]] ?? [] as $Unique) {
foreach ($Table as $Index => $Existing) {
$Same = true;
foreach ($Unique as $Col) if (!self::eq($Existing[$Col] ?? null, $Row[$Col] ?? null)) $Same = false;
if (!$Same) continue;
if (!str_contains($M[4], 'ON DUPLICATE KEY UPDATE')) throw new RuntimeException('duplicate entry');
$Updates = trim(substr($M[4], strpos($M[4], 'UPDATE') + 6));
foreach (preg_split('/,\s*(?=`)/', $Updates) as $Assign) {
if (preg_match('/^`(\w+)` = `(\w+)` \+ VALUES\(`(\w+)`\)$/', trim($Assign), $A)) {
$Table[$Index][$A[1]] = (float)($Table[$Index][$A[2]] ?? 0) + (float)($Row[$A[3]] ?? 0);
} elseif (preg_match('/^`(\w+)` = VALUES\(`(\w+)`\)$/', trim($Assign), $A)) {
$Table[$Index][$A[1]] = $Row[$A[2]] ?? null;
} elseif (preg_match("/^`(\w+)` = (-?[0-9]+)$/", trim($Assign), $A)) {
$Table[$Index][$A[1]] = (int)$A[2];
} else {
throw new RuntimeException('fake db: unsupported upsert ' . $Assign);
}
}
return new FakeStatement(1);
}
}
$Table[] = $Row;
return new FakeStatement(1);
}
if (preg_match('/^UPDATE `(\w+)` SET (.+)$/', $Sql, $M)) {
[$Head, $Where] = self::splitWhere($M[2]);
$Assignments = [];
$Depth = 0; $Buffer = '';
foreach (str_split($Head) as $Char) {
if ($Char === '(') $Depth++;
if ($Char === ')') $Depth--;
if ($Char === ',' && $Depth === 0) { $Assignments[] = trim($Buffer); $Buffer = ''; continue; }
$Buffer .= $Char;
}
if (trim($Buffer) !== '') $Assignments[] = trim($Buffer);
$Table = &self::table($M[1]);
$Changed = 0;
foreach ($Table as $Index => $Row) {
$Pos = 0;
$New = $Row;
foreach ($Assignments as $Assign) {
if (preg_match('/^`(\w+)` = GREATEST\(0, `(\w+)` - 1\)$/', $Assign, $A)) {
$New[$A[1]] = max(0, (int)($Row[$A[2]] ?? 0) - 1);
} elseif (preg_match('/^`(\w+)` = `(\w+)` ([+-]) (-?[0-9]+)$/', $Assign, $A)) {
$New[$A[1]] = $A[3] === '+' ? (float)($Row[$A[2]] ?? 0) + (int)$A[4] : (float)($Row[$A[2]] ?? 0) - (int)$A[4];
} elseif (preg_match('/^`(\w+)` = `(\w+)` ([+-]) \?$/', $Assign, $A)) {
$Value = $Params[$Pos++];
$New[$A[1]] = $A[3] === '+' ? (float)($Row[$A[2]] ?? 0) + (float)$Value : (float)($Row[$A[2]] ?? 0) - (float)$Value;
} elseif (preg_match("/^`(\w+)` = '([^']*)'$/", $Assign, $A)) {
$New[$A[1]] = $A[2];
} elseif (preg_match('/^`(\w+)` = (-?[0-9]+)$/', $Assign, $A)) {
$New[$A[1]] = (int)$A[2];
} elseif (preg_match('/^`(\w+)` = NULL$/', $Assign, $A)) {
$New[$A[1]] = null;
} elseif (preg_match('/^`(\w+)` = \?$/', $Assign, $A)) {
$New[$A[1]] = $Params[$Pos++];
} else {
throw new RuntimeException('fake db: unsupported assignment ' . $Assign);
}
}
$WherePos = $Pos;
if (self::matches($Row, $Where, $Params, $WherePos)) {
$Table[$Index] = $New;
$Changed++;
}
}
return new FakeStatement($Changed);
}
if (preg_match('/^DELETE FROM `(\w+)`(?: WHERE (.+))?$/', $Sql, $M)) {
$Table = &self::table($M[1]);
$Before = count($Table);
$Table = array_values(array_filter($Table, static function (array $Row) use ($M, $Params): bool {
$Pos = 0;
return !Database::matchesPublic($Row, $M[2] ?? '', $Params, $Pos);
}));
return new FakeStatement($Before - count($Table));
}
throw new RuntimeException('fake db: unsupported SQL ' . $Sql);
}
public static function matchesPublic(array $Row, string $Where, array $Params, int &$Pos): bool {
return self::matches($Row, $Where, $Params, $Pos);
}
public function fetchAll(string $Sql, array $Params = []): array {
$Sql = trim((string)preg_replace('/\s+/', ' ', $Sql));
if (!preg_match('/^SELECT (.+) FROM `(\w+)`(.*)$/', $Sql, $M)) throw new RuntimeException('fake db: unsupported select ' . $Sql);
[, $Where] = self::splitWhere('x' . $M[3]);
if (str_starts_with(trim($M[3]), 'WHERE')) {
$Where = trim(substr(trim($M[3]), 5));
$Where = (string)preg_replace('/\s+ORDER BY\s+.*$/i', '', $Where);
$Where = (string)preg_replace('/\s+LIMIT\s+\d+\s*$/i', '', $Where);
} else {
$Where = '';
}
$Rows = [];
foreach (self::table($M[2]) as $Row) {
$Pos = 0;
if (self::matches($Row, $Where, $Params, $Pos)) $Rows[] = $Row;
}
if (preg_match('/ORDER BY `(\w+)` DESC/', $Sql, $O)) {
usort($Rows, static fn(array $A, array $B): int => ($B[$O[1]] ?? 0) <=> ($A[$O[1]] ?? 0));
}
if (preg_match('/LIMIT (\d+)/', $Sql, $L)) $Rows = array_slice($Rows, 0, (int)$L[1]);
return $Rows;
}
public function fetch(string $Sql, array $Params = []): ?array {
$Rows = $this->fetchAll($Sql, $Params);
return $Rows[0] ?? null;
}
public function scalar(string $Sql, array $Params = [], mixed $Default = null): mixed {
$Clean = trim((string)preg_replace('/\s+/', ' ', $Sql));
if (str_contains($Clean, 'LAST_INSERT_ID()')) return self::$LastId;
if (preg_match('/COUNT\(\*\)/', $Clean)) return count($this->fetchAll($Clean, $Params));
if (preg_match('/SUM\(`(\w+)`\)/', $Clean, $M)) {
$Sum = 0.0;
foreach ($this->fetchAll($Clean, $Params) as $Row) $Sum += (float)($Row[$M[1]] ?? 0);
return $Sum;
}
$Row = $this->fetch($Clean, $Params);
return $Row === null ? $Default : reset($Row);
}
}
final class Repository {
public static array $Settings = [];
public static array $Balances = [];
public static array $Phones = [];
public static function getSetting(string $Key, mixed $Default = null): mixed { return self::$Settings[$Key] ?? $Default; }
public static function setSetting(string $Key, mixed $Value): void { self::$Settings[$Key] = (string)$Value; }
public static function addMoney(int $User_ID, float $Amount, string $Description = '', string $Source = 'admin'): void {
self::$Balances[$User_ID] = (self::$Balances[$User_ID] ?? 0) + $Amount;
}
public static function removeMoney(int $User_ID, float $Amount, string $Description = '', string $Source = 'admin'): bool {
if ((self::$Balances[$User_ID] ?? 0) < $Amount) return false;
self::$Balances[$User_ID] -= $Amount;
return true;
}
public static function getBalance(int $User_ID): float { return (float)(self::$Balances[$User_ID] ?? 0); }
public static function findUserByPhone(string $Phone, int $Exclude = 0): array {
return isset(self::$Phones[$Phone]) ? ['Telegram_ID' => self::$Phones[$Phone]] : [];
}
public static function globalStatistics(): array {
return ['revenue_today' => 1000, 'revenue_week' => 2000, 'revenue_month' => 3000, 'revenue_total' => 4000,
'revenue_today_count' => 1, 'revenue_month_count' => 3, 'total_users' => 10, 'active_users' => 7,
'active_subscriptions' => 6, 'expiring_3days' => 2, 'total_balance' => 5000];
}
}
final class Environment { public static function get(string $Key, string $Default = ''): string { return $Default; } }
final class Helper { public static function normalizePhone(string $Phone): string { return $Phone; } }
final class AppSecret { public static function get(): string { return 'test-secret-for-totp-encryption'; } }
final class AppTwoStep { public static function enabled(int $Id): bool { return true; } }

$Code = (string)file_get_contents(__DIR__ . '/../Core/Commerce/Commerce.php');
eval(substr($Code, strpos($Code, 'final class Commerce {')));

$n = 0;
function check(bool $Ok, string $Why): void { global $n; $n++; if (!$Ok) throw new RuntimeException($Why); }
function fails(callable $Fn, string $Expected): void {
try { $Fn(); } catch (Throwable $E) { check($E->getMessage() === $Expected, 'expected ' . $Expected . ' got ' . $E->getMessage()); return; }
throw new RuntimeException('expected failure ' . $Expected);
}
$Now = time();

Commerce::createDiscount(1, ['code' => 'welcome10', 'kind' => 'percent', 'value' => 10, 'campaign_kind' => 'seasonal', 'title' => 'فصلی']);
Commerce::createDiscount(1, ['code' => 'FLASH50', 'kind' => 'fixed', 'value' => 50000, 'campaign_kind' => 'flash', 'max_uses' => 1]);
Commerce::createDiscount(1, ['code' => 'OLD', 'kind' => 'percent', 'value' => 90, 'ends_at' => $Now - 10]);
check(count(Commerce::activeCampaigns()) === 2, 'seasonal + flash campaigns active, expired excluded');
$Flash = Commerce::findDiscount('FLASH50');
check((int)$Flash['Ends_At'] > $Now && (int)$Flash['Ends_At'] <= $Now + 86400, 'flash sale gets a 24h window by default');
$Quote = Commerce::quote(100, 400000, 'WELCOME10', 0);
check($Quote['discount_amount'] === 40000 && $Quote['payable'] === 360000, 'percent discount quote');
fails(fn() => Commerce::quote(100, 400000, 'NOPE'), 'discount_not_found');
fails(fn() => Commerce::quote(100, 400000, 'OLD'), 'discount_not_applicable');
fails(fn() => Commerce::createDiscount(1, ['code' => 'X', 'value' => 10]), 'invalid_discount_code');
fails(fn() => Commerce::createDiscount(1, ['code' => 'BAD', 'kind' => 'percent', 'value' => 150]), 'invalid_discount_value');

check(Commerce::earnLoyalty(100, 400000, 'order-1') === 40, 'earn 1 point per 10000 toman');
check(Commerce::earnLoyalty(100, 400000, 'order-1') === 0, 'earn is idempotent per order ref');
check(Commerce::loyaltyBalance(100)['points'] === 40, 'loyalty balance');
$Quote = Commerce::quote(100, 100000, '', 1000);
check($Quote['loyalty_points'] === 20 && $Quote['loyalty_value'] === 20000 && $Quote['payable'] === 80000, 'loyalty redemption capped at 20 percent');
check(!Commerce::redeemLoyalty(100, 999, 'too-many'), 'cannot redeem more than balance');

$Quote = Commerce::quote(100, 400000, 'FLASH50', 10);
check($Quote['payable'] === 340000, 'fixed discount plus loyalty quote');
$Reserved = Commerce::reserveQuote(100, $Quote, 'purchase');
check(Commerce::loyaltyBalance(100)['points'] === 30, 'points held on reserve');
check((int)Commerce::findDiscount('FLASH50')['Used_Count'] === 1, 'discount use held on reserve');
fails(fn() => Commerce::quote(101, 400000, 'FLASH50'), 'discount_not_applicable');
check(Commerce::releasePendingQuote(100), 'release reserved quote');
check(Commerce::loyaltyBalance(100)['points'] === 40, 'points refunded on release');
check((int)Commerce::findDiscount('FLASH50')['Used_Count'] === 0, 'discount use restored on release');
check(!Commerce::releasePendingQuote(100), 'release is idempotent');
$Reserved = Commerce::reserveQuote(100, Commerce::quote(100, 400000, 'FLASH50', 10), 'purchase');
$Final = Commerce::finalizePendingQuote(100, 'zarinpal:A1', 'خرید اشتراک ۱ ماهه', 'zarinpal');
check($Final !== null && $Final['invoice']['payable'] === 340000 && $Final['invoice']['discount'] === 60000, 'invoice issued on finalize');
check(str_starts_with($Final['invoice']['invoice_no'], 'UMB-'), 'invoice number format');
check($Final['loyalty_earned'] === 34, 'loyalty earned on paid amount');
check(Commerce::finalizePendingQuote(100, 'zarinpal:A1', 'خرید', 'zarinpal') === null, 'finalize is idempotent');
$Invoice = Commerce::issueInvoice(100, 'purchase', 'خرید', 340000, 0, 340000, 'zarinpal', 'zarinpal:A1');
check($Invoice['invoice_no'] === $Final['invoice']['invoice_no'], 'invoice idempotent per ref');
check(count(Commerce::listInvoices(100)) === 1, 'invoice list');

$Code = Commerce::referralCodeFor(200);
check(Commerce::referralCodeFor(200) === $Code, 'referral code is stable');
fails(fn() => Commerce::applyReferral(200, $Code), 'referral_self');
fails(fn() => Commerce::applyReferral(201, 'UMBXXXXXXX'), 'referral_not_found');
Commerce::applyReferral(201, $Code);
check(Commerce::applyReferral(201, $Code)['status'] === 'pending', 're-applying same code is harmless');
$Other = Commerce::referralCodeFor(202);
fails(fn() => Commerce::applyReferral(201, $Other), 'referral_already_applied');
check(Commerce::rewardReferralOnPurchase(201, 0) === null, 'no reward for free purchase');
$Reward = Commerce::rewardReferralOnPurchase(201, 300000);
check($Reward !== null && $Reward['status'] === 'rewarded', 'referral rewarded on first paid purchase');
check(Repository::$Balances[200] === 20000.0 && Repository::$Balances[201] === 10000.0, 'referrer and referee wallet bonuses');
check(Commerce::rewardReferralOnPurchase(201, 300000) === null, 'referral reward paid exactly once');
check(Commerce::referralStatus(200)['rewarded'] === 1, 'referral status counts');

$Gift = Commerce::createGift(300, '1', 30, 1000, 400000);
check(str_starts_with($Gift['gift_code'], 'GIFT-'), 'gift code issued');
fails(fn() => Commerce::claimGift('GIFT-WRONG', 301), 'gift_not_found');
$Claimed = Commerce::claimGift($Gift['gift_code'], 301);
check((int)$Claimed['Days'] === 30, 'gift claimed');
fails(fn() => Commerce::claimGift($Gift['gift_code'], 302), 'gift_used');
Commerce::releaseGift($Gift['gift_code'], 301);
Commerce::claimGift($Gift['gift_code'], 302);
Commerce::completeGift($Gift['gift_code'], 302);
fails(fn() => Commerce::claimGift($Gift['gift_code'], 303), 'gift_used');
check(Commerce::listGifts(300)[0]['status'] === 'redeemed', 'gift list status');

Repository::$Phones['09120000002'] = 402;
$Member = Commerce::familyAdd(400, 'مادر', '09120000002');
check($Member['linked'] && $Member['member_user_id'] === 402, 'family member linked to existing account');
fails(fn() => Commerce::familyAdd(400, 'تکراری', '09120000002'), 'family_duplicate');
fails(fn() => Commerce::familyAdd(400, 'بد', '123'), 'invalid_family_member');
Repository::$Settings['Family_Max_Members'] = '1';
fails(fn() => Commerce::familyAdd(400, 'دوم', '09120000003'), 'family_limit');
unset(Repository::$Settings['Family_Max_Members']);
check(Commerce::familyRemove(400, $Member['id']), 'family remove');
check(!Commerce::familyRemove(400, $Member['id']), 'family remove idempotent-ish');
check(Commerce::familyList(400) === [], 'family list empty after remove');

fails(fn() => Commerce::submitCardPayment(500, 100000, 'wallet', '', 0, 0, '123456', '1234'), 'card_not_configured');
Repository::$Settings['Card_To_Card_Number'] = '6037991234567890';
Repository::$Settings['Card_To_Card_Holder'] = 'آمبرلا';
check(Commerce::cardDestination()['card_number'] === '6037991234567890', 'card destination from settings');
fails(fn() => Commerce::submitCardPayment(500, 100000, 'wallet', '', 0, 0, '12', '1234'), 'invalid_card_receipt');
$Card = Commerce::submitCardPayment(500, 150000, 'plan', '1', 30, 1000, '987654', '4321');
check($Card['status'] === 'pending', 'card payment pending manual review');
$Reviewed = Commerce::reviewCardPayment($Card['id'], 1, true);
check($Reviewed['status'] === 'approved' && Repository::$Balances[500] === 150000.0, 'approval credits wallet');
Commerce::reviewCardPayment($Card['id'], 1, true);
check(Repository::$Balances[500] === 150000.0, 'card approval credits exactly once');
$Card2 = Commerce::submitCardPayment(500, 50000, 'wallet', '', 0, 0, '111222', '4321');
check(Commerce::reviewCardPayment($Card2['id'], 1, false)['status'] === 'rejected', 'card rejection');
check(Repository::$Balances[500] === 150000.0, 'rejection does not credit');

check(Commerce::portForwardingSupported() === false, 'panel has no port-forward endpoint');
fails(fn() => Commerce::createPortRequest(600, 'tcp', 80, 'x'), 'invalid_port_request');
fails(fn() => Commerce::createPortRequest(600, 'sctp', 8080, 'x'), 'invalid_port_request');
$Port = Commerce::createPortRequest(600, 'udp', 51820, 'بازی');
check($Port['status'] === 'pending_manual' && $Port['panel_supported'] === false, 'port request pending manual handling');
check(Commerce::reviewPortRequest($Port['id'], 1, true)['status'] === 'approved_manual', 'port request manual approval');
check(count(Commerce::listPortRequests(600)) === 1, 'port request list');

check(Commerce::expiryOffer($Now + 3600, $Now)['percent'] === 15, 'expiry offer 1 day = 15 percent');
check(Commerce::expiryOffer($Now + 2 * 86400, $Now)['percent'] === 10, 'expiry offer 3 days = 10 percent');
check(Commerce::expiryOffer($Now + 6 * 86400, $Now)['percent'] === 5, 'expiry offer 7 days = 5 percent');
check(!Commerce::expiryOffer($Now + 30 * 86400, $Now)['eligible'], 'no offer far from expiry');
$Offer = Commerce::ensureExpiryOfferCode(700, $Now + 86400);
check($Offer !== null && Commerce::quote(700, 100000, $Offer['code'])['discount_amount'] === 15000, 'personal expiry code is redeemable');
check(Commerce::ensureExpiryOfferCode(700, $Now + 86400)['code'] === $Offer['code'], 'expiry code stable per expiry');
$Held = Commerce::reserveQuote(701, Commerce::quote(701, 100000, '', 0), 'purchase');
fails(fn() => Commerce::reserveQuote(701, Commerce::quote(701, 100000, '', 0), 'gift'), 'quote_pending');
Commerce::releasePendingQuote(701);
$Used_Offer = Commerce::reserveQuote(700, Commerce::quote(700, 100000, $Offer['code'], 0), 'purchase');
check(Commerce::ensureExpiryOfferCode(700, $Now + 86400) === null, 'used expiry code is not re-advertised');
Commerce::releasePendingQuote(700);

$Report = Commerce::transparencyReport();
$Kept = array_column($Report['kept'], 'data');
check(in_array('app_devices', $Kept, true) && in_array('app_activity_aggregates', $Kept, true), 'transparency lists kept device/activity data');
check(array_column($Report['not_kept_by_bot'], 'data') !== [], 'transparency lists not-kept data');
check(in_array('watashi_panel_logs', array_column($Report['unknown_or_external'], 'data'), true), 'transparency admits panel logs are external/unknown');
$Load = Commerce::serverLoadPayload(['stats' => ['system' => ['cpu_percent' => 20, 'ram_total' => 8, 'ram_used' => 2, 'disk_total' => 100, 'disk_used' => 40, 'num_cpus' => 4, 'load_avg_1min' => 1.0, 'total_connections' => 50]], 'usage_history' => ['today' => ['online' => 9]]], 200);
check($Load['available'] && $Load['health'] === 'healthy' && $Load['ram_percent'] === 25.0 && $Load['load_per_cpu'] === 0.25, 'server load normalised from panel payload');
$Busy = Commerce::serverLoadPayload(['stats' => ['system' => ['cpu_percent' => 95]]], 200);
check($Busy['health'] === 'critical', 'server load critical pressure');
check(Commerce::serverLoadPayload(null, 502)['available'] === false, 'server load unavailable is honest, no fake numbers');
check(Commerce::serverLoadPayload(['x' => 1], 200)['available'] === false, 'missing panel stats is unavailable');

$Secret = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ'; // base32 of 12345678901234567890
check(Commerce::totpCode($Secret, 59) === '287082', 'TOTP RFC6238 vector');
check(Commerce::verifyTotp($Secret, '287082', 59) === 1, 'TOTP verify');
check(Commerce::verifyTotp($Secret, '287082', 59, 1) === null, 'TOTP replay rejected');
check(Commerce::verifyTotp($Secret, '000000', 59) === null, 'TOTP wrong code rejected');
$Enroll = Commerce::totpEnroll(800, '09120000008');
check(str_starts_with($Enroll['otpauth_url'], 'otpauth://totp/'), 'otpauth url issued');
check(!Commerce::totpEnabled(800), 'TOTP not enabled before confirm');
check(!Commerce::totpConfirm(800, '000000') || Commerce::totpCode($Enroll['secret']) === '000000', 'wrong confirm code rejected');
check(Commerce::totpConfirm(800, Commerce::totpCode($Enroll['secret'])), 'TOTP confirm enables');
check(Commerce::totpEnabled(800), 'TOTP enabled');
check(!Commerce::totpVerifyAndConsume(800, Commerce::totpCode($Enroll['secret'])), 'same TOTP code cannot be replayed at sign-in');
$Next = Commerce::totpCode($Enroll['secret'], time() + 30);
check(Commerce::totpDisable(800, $Next), 'TOTP disable with fresh code');
check(!Commerce::totpEnabled(800), 'TOTP disabled');

$Stats = Commerce::salesStats();
check($Stats['revenue_total'] === 4000.0 && $Stats['active_users'] === 7, 'sales stats reuse revenue infra');
check($Stats['invoices_total'] >= 2 && $Stats['referrals_rewarded'] === 1 && $Stats['gifts_redeemed'] === 1, 'sales stats commerce aggregates');
check($Stats['card_payments_pending'] === 0 && $Stats['campaigns_active'] === 2, 'sales stats pending/campaigns');

$Gateway = (string)file_get_contents(__DIR__ . '/../Core/App/App-Gateway.php');
foreach (['commerce/campaigns', 'commerce/referral/apply', 'commerce/gift/purchase', 'commerce/gift/redeem',
'commerce/family/add', 'commerce/card/submit', 'commerce/port/request', 'transparency', 'server/load',
'account/2fa/enroll', 'admin/sales-stats', 'admin/discounts/create', 'admin/card/review',
'subscription/quote', 'subscription/renewal-offer'] as $Route) {
check(str_contains($Gateway, "'" . $Route . "'"), 'gateway route ' . $Route);
}
check(str_contains($Gateway, "'payment_method'") && str_contains($Gateway, 'Commerce::reserveQuote'), 'direct purchase supports payment method + quote reservation');
check(str_contains($Gateway, 'totp_required'), 'sign-in enforces TOTP when enabled');
$Scheduler = (string)file_get_contents(__DIR__ . '/../Bot/Scheduler.php');
check(str_contains($Scheduler, 'ensureExpiryOfferCode'), 'expiry warning carries renewal offer code');
$Admin = (string)file_get_contents(__DIR__ . '/../Bot/Admin.php');
check(str_contains($Admin, 'commerceStatsText'), 'admin panel shows commerce sales stats');
$SchemaApp = (string)file_get_contents(__DIR__ . '/../Core/Database/Schema-App.php');
$SchemaSql = (string)file_get_contents(__DIR__ . '/../Database/Schema.SQL');
foreach (['Commerce_Discount_Codes', 'Commerce_Referrals', 'Commerce_Gift_Codes', 'Commerce_Loyalty',
'Commerce_Invoices', 'Commerce_Family_Members', 'Commerce_Card_Payments', 'Commerce_Port_Requests', 'App_Totp'] as $Table) {
check(str_contains($SchemaApp, $Table) && str_contains($SchemaSql, $Table), 'schema table ' . $Table . ' in both install paths');
}

echo "commerce_features_test: $n checks passed\n";
