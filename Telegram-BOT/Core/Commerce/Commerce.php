<?php
declare(strict_types=1);

if (!class_exists('Database', false)) {
require_once __DIR__ . '/../Database/Database.php';
}
if (!class_exists('Repository', false)) {
require_once __DIR__ . '/../Storage/Repository.php';
}
if (!class_exists('Environment', false)) {
require_once dirname(__DIR__, 2) . '/Config/Environment.php';
}

final class Commerce {
private function __construct() {
}

private static function db(): Database {
return Database::getInstance();
}

public static function setting(string $Key, string $Default = ''): string {
try {
$Value = Repository::getSetting($Key, '');
if (is_string($Value) && trim($Value) !== '') return trim($Value);
} catch (Throwable) {
}
if (class_exists('Environment', false) && method_exists('Environment', 'get')) {
$Env = trim((string)Environment::get(strtoupper($Key)));
if ($Env !== '') return $Env;
}
return $Default;
}

public static function intSetting(string $Key, int $Default, int $Min, int $Max): int {
$Value = (int)self::setting($Key, (string)$Default);
return max($Min, min($Max, $Value));
}

public static function normalizeCode(string $Code): string {
$Code = strtoupper(trim($Code));
$Code = (string)preg_replace('/[^A-Z0-9_-]/', '', $Code);
return substr($Code, 0, 40);
}

public static function discountAmount(array $Discount, int $Price, ?int $Now = null): int {
$Now ??= time();
if ($Price <= 0 || (int)($Discount['Is_Active'] ?? 1) !== 1) return 0;
$Starts = (int)($Discount['Starts_At'] ?? 0);
$Ends = (int)($Discount['Ends_At'] ?? 0);
if ($Starts > 0 && $Now < $Starts) return 0;
if ($Ends > 0 && $Now > $Ends) return 0;
if ($Price < (int)($Discount['Min_Amount'] ?? 0)) return 0;
$Max_Uses = (int)($Discount['Max_Uses'] ?? 0);
if ($Max_Uses > 0 && (int)($Discount['Used_Count'] ?? 0) >= $Max_Uses) return 0;
$Value = (float)($Discount['Value'] ?? 0);
if (($Discount['Kind'] ?? 'percent') === 'fixed') {
return max(0, min($Price, (int)round($Value)));
}
$Percent = max(0.0, min(100.0, $Value));
return max(0, min($Price, (int)floor($Price * $Percent / 100.0)));
}

public static function loyaltyEarnPoints(int $Paid_Toman): int {
$Per = self::intSetting('Loyalty_Earn_Per_Toman', 10000, 100, 100000000);
return $Paid_Toman > 0 ? intdiv($Paid_Toman, $Per) : 0;
}

public static function loyaltyPointValue(): int {
return self::intSetting('Loyalty_Point_Value_Toman', 1000, 1, 1000000);
}

public static function loyaltyMaxPercent(): int {
return self::intSetting('Loyalty_Max_Percent', 20, 0, 100);
}

public static function loyaltyRedemption(int $Price_After_Discount, int $Available, int $Requested): array {
if ($Price_After_Discount <= 0 || $Available <= 0 || $Requested <= 0) return [0, 0];
$Cap_Toman = (int)floor($Price_After_Discount * self::loyaltyMaxPercent() / 100.0);
$Value = self::loyaltyPointValue();
$Max_Points = min($Available, $Requested, intdiv($Cap_Toman, max(1, $Value)));
if ($Max_Points <= 0) return [0, 0];
return [$Max_Points, $Max_Points * $Value];
}

public static function computeQuote(int $Price, ?array $Discount, int $Points_Available, int $Points_Requested, ?int $Now = null): array {
$Price = max(0, $Price);
$Discount_Amount = $Discount !== null ? self::discountAmount($Discount, $Price, $Now) : 0;
$After = $Price - $Discount_Amount;
[$Points, $Points_Value] = self::loyaltyRedemption($After, $Points_Available, $Points_Requested);
return [
'price' => $Price,
'discount_code' => $Discount !== null && $Discount_Amount > 0 ? (string)($Discount['Code'] ?? '') : '',
'discount_amount' => $Discount_Amount,
'loyalty_points' => $Points,
'loyalty_value' => $Points_Value,
'payable' => max(0, $After - $Points_Value),
'campaign_kind' => $Discount !== null && $Discount_Amount > 0 ? (string)($Discount['Campaign_Kind'] ?? 'discount') : '',
];
}

public static function expiryOffer(int $Expires_At, ?int $Now = null): array {
$Now ??= time();
$Left = $Expires_At - $Now;
if ($Expires_At <= 0 || $Left <= 0) {
return ['eligible' => false, 'days_left' => 0, 'percent' => 0];
}
$Days = (int)ceil($Left / 86400);
$Percent = $Days <= 1 ? 15 : ($Days <= 3 ? 10 : ($Days <= 7 ? 5 : 0));
return ['eligible' => $Percent > 0, 'days_left' => $Days, 'percent' => $Percent];
}

public static function referralRewards(): array {
return [
'referrer_toman' => self::intSetting('Referral_Reward_Toman', 20000, 0, 100000000),
'referee_toman' => self::intSetting('Referral_Referee_Bonus_Toman', 10000, 0, 100000000),
];
}

public static function familyLimit(): int {
return self::intSetting('Family_Max_Members', 5, 1, 50);
}

public static function findDiscount(string $Code): ?array {
$Code = self::normalizeCode($Code);
if ($Code === '') return null;
$Row = self::db()->fetch('SELECT * FROM `Commerce_Discount_Codes` WHERE `Code` = ? LIMIT 1', [$Code]);
return is_array($Row) && $Row !== [] ? $Row : null;
}

public static function quote(int $User_ID, int $Price, string $Discount_Code = '', int $Points_Requested = 0, ?int $Now = null): array {
$Discount = null;
if (trim($Discount_Code) !== '') {
$Discount = self::findDiscount($Discount_Code);
if ($Discount === null) throw new RuntimeException('discount_not_found');
if (self::discountAmount($Discount, $Price, $Now) <= 0) throw new RuntimeException('discount_not_applicable');
}
$Available = $User_ID > 0 ? self::loyaltyBalance($User_ID)['points'] : 0;
return self::computeQuote($Price, $Discount, $Available, max(0, $Points_Requested), $Now);
}

public static function createDiscount(int $Admin_ID, array $Fields): array {
$Code = self::normalizeCode((string)($Fields['code'] ?? ''));
if (strlen($Code) < 3) throw new RuntimeException('invalid_discount_code');
$Kind = ($Fields['kind'] ?? 'percent') === 'fixed' ? 'fixed' : 'percent';
$Campaign = (string)($Fields['campaign_kind'] ?? 'discount');
if (!in_array($Campaign, ['discount', 'seasonal', 'flash'], true)) $Campaign = 'discount';
$Value = (float)($Fields['value'] ?? 0);
if ($Value <= 0 || ($Kind === 'percent' && $Value > 100)) throw new RuntimeException('invalid_discount_value');
$Starts = max(0, (int)($Fields['starts_at'] ?? 0));
$Ends = max(0, (int)($Fields['ends_at'] ?? 0));
if ($Campaign === 'flash' && $Ends <= 0) $Ends = time() + 86400;
if ($Ends > 0 && $Starts > 0 && $Ends <= $Starts) throw new RuntimeException('invalid_discount_window');
self::db()->execute(
'INSERT INTO `Commerce_Discount_Codes`
(`Code`, `Title`, `Kind`, `Value`, `Campaign_Kind`, `Min_Amount`, `Max_Uses`, `Used_Count`, `Starts_At`, `Ends_At`, `Is_Active`, `Created_By`, `Created_At`)
VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?, ?, 1, ?, ?)
ON DUPLICATE KEY UPDATE `Title` = VALUES(`Title`), `Kind` = VALUES(`Kind`), `Value` = VALUES(`Value`),
`Campaign_Kind` = VALUES(`Campaign_Kind`), `Min_Amount` = VALUES(`Min_Amount`), `Max_Uses` = VALUES(`Max_Uses`),
`Starts_At` = VALUES(`Starts_At`), `Ends_At` = VALUES(`Ends_At`), `Is_Active` = 1',
[
$Code, mb_substr(trim((string)($Fields['title'] ?? '')), 0, 190), $Kind, $Value, $Campaign,
max(0, (int)($Fields['min_amount'] ?? 0)), max(0, (int)($Fields['max_uses'] ?? 0)),
$Starts, $Ends, $Admin_ID, time(),
]
);
return self::discountPayload(self::findDiscount($Code) ?? []);
}

public static function discountPayload(array $Row): array {
$Now = time();
return [
'code' => (string)($Row['Code'] ?? ''),
'title' => (string)($Row['Title'] ?? ''),
'kind' => (string)($Row['Kind'] ?? 'percent'),
'value' => (float)($Row['Value'] ?? 0),
'campaign_kind' => (string)($Row['Campaign_Kind'] ?? 'discount'),
'min_amount' => (int)($Row['Min_Amount'] ?? 0),
'max_uses' => (int)($Row['Max_Uses'] ?? 0),
'used_count' => (int)($Row['Used_Count'] ?? 0),
'starts_at' => (int)($Row['Starts_At'] ?? 0),
'ends_at' => (int)($Row['Ends_At'] ?? 0),
'active' => (int)($Row['Is_Active'] ?? 0) === 1
&& ((int)($Row['Starts_At'] ?? 0) === 0 || $Now >= (int)$Row['Starts_At'])
&& ((int)($Row['Ends_At'] ?? 0) === 0 || $Now <= (int)$Row['Ends_At'])
&& ((int)($Row['Max_Uses'] ?? 0) === 0 || (int)($Row['Used_Count'] ?? 0) < (int)$Row['Max_Uses']),
];
}

public static function listDiscounts(bool $Only_Active = false): array {
$Rows = self::db()->fetchAll('SELECT * FROM `Commerce_Discount_Codes` ORDER BY `Created_At` DESC LIMIT 200');
$Out = array_map(static fn(array $Row): array => self::discountPayload($Row), is_array($Rows) ? $Rows : []);
if ($Only_Active) $Out = array_values(array_filter($Out, static fn(array $Row): bool => $Row['active']));
return $Out;
}

public static function activeCampaigns(): array {
return array_values(array_filter(
self::listDiscounts(true),
static fn(array $Row): bool => in_array($Row['campaign_kind'], ['seasonal', 'flash'], true)
));
}

public static function ensureExpiryOfferCode(int $User_ID, int $Expires_At): ?array {
$Offer = self::expiryOffer($Expires_At);
if (!$Offer['eligible'] || $User_ID <= 0) return null;
$Code = 'EXP' . strtoupper(substr(hash('sha256', $User_ID . ':' . $Expires_At), 0, 10));
$Existing = self::findDiscount($Code);
if ($Existing !== null && (int)$Existing['Used_Count'] >= 1) return null;
self::createDiscount(0, [
'code' => $Code,
'title' => 'پیشنهاد تمدید اشتراک',
'kind' => 'percent',
'value' => $Offer['percent'],
'campaign_kind' => 'seasonal',
'max_uses' => 1,
'starts_at' => time(),
'ends_at' => $Expires_At + 2 * 86400,
]);
$Existing = self::findDiscount($Code);
return $Existing !== null ? self::discountPayload($Existing) + ['percent' => $Offer['percent'], 'days_left' => $Offer['days_left']] : null;
}

public static function loyaltyBalance(int $User_ID): array {
$Row = self::db()->fetch('SELECT * FROM `Commerce_Loyalty` WHERE `User_ID` = ? LIMIT 1', [$User_ID]);
return [
'points' => (int)($Row['Points'] ?? 0),
'lifetime_points' => (int)($Row['Lifetime_Points'] ?? 0),
'point_value_toman' => self::loyaltyPointValue(),
'max_percent' => self::loyaltyMaxPercent(),
];
}

private static function loyaltyLedger(int $User_ID, int $Delta, string $Reason, string $Ref): bool {
if ($User_ID <= 0 || $Delta === 0 || $Ref === '') return false;
$Existing = self::db()->fetch(
'SELECT `ID` FROM `Commerce_Loyalty_Ledger` WHERE `User_ID` = ? AND `Ref` = ? LIMIT 1',
[$User_ID, $Ref]
);
if (is_array($Existing) && $Existing !== []) return false;
try {
self::db()->execute(
'INSERT INTO `Commerce_Loyalty_Ledger` (`User_ID`, `Delta`, `Reason`, `Ref`, `Created_At`) VALUES (?, ?, ?, ?, ?)',
[$User_ID, $Delta, mb_substr($Reason, 0, 190), mb_substr($Ref, 0, 190), time()]
);
} catch (Throwable) {
return false; // unique(user, ref) lost a race: already applied
}
return true;
}

public static function earnLoyalty(int $User_ID, int $Paid_Toman, string $Ref, string $Reason = 'خرید اشتراک'): int {
$Points = self::loyaltyEarnPoints($Paid_Toman);
if ($Points <= 0) return 0;
return self::addLoyaltyPoints($User_ID, $Points, 'earn:' . $Ref, $Reason) ? $Points : 0;
}

public static function addLoyaltyPoints(int $User_ID, int $Points, string $Ref, string $Reason): bool {
if ($Points <= 0) return false;
if (!self::loyaltyLedger($User_ID, $Points, $Reason, $Ref)) return false;
self::db()->execute(
'INSERT INTO `Commerce_Loyalty` (`User_ID`, `Points`, `Lifetime_Points`, `Updated_At`) VALUES (?, ?, ?, ?)
ON DUPLICATE KEY UPDATE `Points` = `Points` + VALUES(`Points`),
`Lifetime_Points` = `Lifetime_Points` + VALUES(`Lifetime_Points`), `Updated_At` = VALUES(`Updated_At`)',
[$User_ID, $Points, $Points, time()]
);
return true;
}

public static function redeemLoyalty(int $User_ID, int $Points, string $Ref): bool {
if ($User_ID <= 0 || $Points <= 0) return false;
$Changed = self::db()->execute(
'UPDATE `Commerce_Loyalty` SET `Points` = `Points` - ?, `Updated_At` = ? WHERE `User_ID` = ? AND `Points` >= ?',
[$Points, time(), $User_ID, $Points]
)->rowCount();
if ($Changed === 0) return false;
if (!self::loyaltyLedger($User_ID, -$Points, 'استفاده در خرید', 'redeem:' . $Ref)) {
self::db()->execute('UPDATE `Commerce_Loyalty` SET `Points` = `Points` + ? WHERE `User_ID` = ?', [$Points, $User_ID]);
return false;
}
return true;
}

public static function refundLoyalty(int $User_ID, int $Points, string $Ref): bool {
if ($Points <= 0) return false;
if (!self::loyaltyLedger($User_ID, $Points, 'بازگشت امتیاز', 'refund:' . $Ref)) return false;
self::db()->execute(
'INSERT INTO `Commerce_Loyalty` (`User_ID`, `Points`, `Lifetime_Points`, `Updated_At`) VALUES (?, ?, 0, ?)
ON DUPLICATE KEY UPDATE `Points` = `Points` + VALUES(`Points`), `Updated_At` = VALUES(`Updated_At`)',
[$User_ID, $Points, time()]
);
return true;
}

public static function reserveQuote(int $User_ID, array $Quote, string $Purpose = 'purchase'): array {
$Quote_ID = 'q' . bin2hex(random_bytes(12));
$Code = self::normalizeCode((string)($Quote['discount_code'] ?? ''));
$Points = (int)($Quote['loyalty_points'] ?? 0);
$Existing = self::pendingQuote($User_ID);
if ($Existing !== null && (string)$Existing['Status'] === 'reserved') {
throw new RuntimeException('quote_pending');
}
$Fields = [
mb_substr($Purpose, 0, 40), (int)($Quote['price'] ?? 0), $Code,
(int)($Quote['discount_amount'] ?? 0), $Points, (int)($Quote['loyalty_value'] ?? 0),
(int)($Quote['payable'] ?? 0), time(),
];
if ($Existing === null) {
try {
self::db()->execute(
'INSERT INTO `Commerce_Pending_Quotes`
(`Quote_ID`, `User_ID`, `Purpose`, `Price`, `Discount_Code`, `Discount_Amount`, `Loyalty_Points`, `Loyalty_Value`, `Payable`, `Status`, `Created_At`)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
[$Quote_ID, $User_ID, $Fields[0], $Fields[1], $Fields[2], $Fields[3], $Fields[4], $Fields[5], $Fields[6], 'reserved', $Fields[7]]
);
} catch (Throwable) {
throw new RuntimeException('quote_pending');
}
} else {
$Claimed = self::db()->execute(
"UPDATE `Commerce_Pending_Quotes` SET `Quote_ID` = ?, `Purpose` = ?, `Price` = ?, `Discount_Code` = ?,
`Discount_Amount` = ?, `Loyalty_Points` = ?, `Loyalty_Value` = ?, `Payable` = ?, `Status` = 'reserved', `Created_At` = ?
WHERE `User_ID` = ? AND `Status` = ?",
[$Quote_ID, ...$Fields, $User_ID, (string)$Existing['Status']]
)->rowCount();
if ($Claimed === 0) throw new RuntimeException('quote_pending');
}
$Release_Claim = static function () use ($User_ID, $Quote_ID): void {
try {
self::db()->execute(
"UPDATE `Commerce_Pending_Quotes` SET `Status` = 'released'
WHERE `User_ID` = ? AND `Quote_ID` = ? AND `Status` = 'reserved'",
[$User_ID, $Quote_ID]
);
} catch (Throwable) {}
};
if ($Points > 0 && !self::redeemLoyalty($User_ID, $Points, $Quote_ID)) {
$Release_Claim();
throw new RuntimeException('loyalty_changed');
}
if ($Code !== '') {
$Discount = self::findDiscount($Code);
$Max = (int)($Discount['Max_Uses'] ?? 0);
$Changed = self::db()->execute(
'UPDATE `Commerce_Discount_Codes` SET `Used_Count` = `Used_Count` + 1
WHERE `Code` = ? AND `Is_Active` = 1 AND (? = 0 OR `Used_Count` < ?)',
[$Code, $Max, $Max]
)->rowCount();
if ($Changed === 0) {
if ($Points > 0) self::refundLoyalty($User_ID, $Points, $Quote_ID);
$Release_Claim();
throw new RuntimeException('discount_exhausted');
}
self::db()->execute(
'INSERT INTO `Commerce_Discount_Redemptions` (`Code`, `User_ID`, `Order_Ref`, `Amount`, `Created_At`) VALUES (?, ?, ?, ?, ?)',
[$Code, $User_ID, $Quote_ID, (int)($Quote['discount_amount'] ?? 0), time()]
);
}
return ['quote_id' => $Quote_ID] + $Quote;
}

public static function pendingQuote(int $User_ID): ?array {
$Row = self::db()->fetch('SELECT * FROM `Commerce_Pending_Quotes` WHERE `User_ID` = ? LIMIT 1', [$User_ID]);
return is_array($Row) && $Row !== [] ? $Row : null;
}

public static function releasePendingQuote(int $User_ID): bool {
$Row = self::pendingQuote($User_ID);
if ($Row === null || (string)$Row['Status'] !== 'reserved') return false;
$Changed = self::db()->execute(
"UPDATE `Commerce_Pending_Quotes` SET `Status` = 'released' WHERE `User_ID` = ? AND `Quote_ID` = ? AND `Status` = 'reserved'",
[$User_ID, (string)$Row['Quote_ID']]
)->rowCount();
if ($Changed === 0) return false;
$Points = (int)$Row['Loyalty_Points'];
if ($Points > 0) self::refundLoyalty($User_ID, $Points, (string)$Row['Quote_ID']);
$Code = self::normalizeCode((string)$Row['Discount_Code']);
if ($Code !== '') {
self::db()->execute(
'UPDATE `Commerce_Discount_Codes` SET `Used_Count` = GREATEST(0, `Used_Count` - 1) WHERE `Code` = ?',
[$Code]
);
self::db()->execute(
'DELETE FROM `Commerce_Discount_Redemptions` WHERE `Code` = ? AND `Order_Ref` = ?',
[$Code, (string)$Row['Quote_ID']]
);
}
return true;
}

public static function issueInvoice(int $User_ID, string $Kind, string $Description, int $Amount, int $Discount, int $Payable, string $Method, string $Ref): array {
$Ref = mb_substr(trim($Ref), 0, 190);
if ($Ref === '') $Ref = 'inv-' . bin2hex(random_bytes(10));
if ($Ref !== '') {
$Existing = self::db()->fetch(
'SELECT * FROM `Commerce_Invoices` WHERE `User_ID` = ? AND `Ref` = ? LIMIT 1',
[$User_ID, $Ref]
);
if (is_array($Existing) && $Existing !== []) return self::invoicePayload($Existing);
}
try {
self::db()->execute(
'INSERT INTO `Commerce_Invoices`
(`Invoice_No`, `User_ID`, `Kind`, `Description`, `Amount`, `Discount`, `Payable`, `Method`, `Ref`, `Status`, `Created_At`)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
[
'', $User_ID, mb_substr($Kind, 0, 40), mb_substr($Description, 0, 500),
max(0, $Amount), max(0, $Discount), max(0, $Payable), mb_substr($Method, 0, 40),
$Ref, 'paid', time(),
]
);
} catch (Throwable) {
$Existing = self::db()->fetch(
'SELECT * FROM `Commerce_Invoices` WHERE `User_ID` = ? AND `Ref` = ? LIMIT 1',
[$User_ID, $Ref]
);
if (is_array($Existing) && $Existing !== []) return self::invoicePayload($Existing);
throw new RuntimeException('invoice_failed');
}
$ID = (int)self::db()->scalar('SELECT LAST_INSERT_ID()');
$No = 'UMB-' . gmdate('Y') . '-' . str_pad((string)$ID, 6, '0', STR_PAD_LEFT);
self::db()->execute('UPDATE `Commerce_Invoices` SET `Invoice_No` = ? WHERE `ID` = ?', [$No, $ID]);
$Row = self::db()->fetch('SELECT * FROM `Commerce_Invoices` WHERE `ID` = ? LIMIT 1', [$ID]);
return self::invoicePayload(is_array($Row) ? $Row : ['ID' => $ID, 'Invoice_No' => $No]);
}

public static function invoicePayload(array $Row): array {
return [
'id' => (int)($Row['ID'] ?? 0),
'invoice_no' => (string)($Row['Invoice_No'] ?? ''),
'kind' => (string)($Row['Kind'] ?? ''),
'description' => (string)($Row['Description'] ?? ''),
'amount' => (int)($Row['Amount'] ?? 0),
'discount' => (int)($Row['Discount'] ?? 0),
'payable' => (int)($Row['Payable'] ?? 0),
'method' => (string)($Row['Method'] ?? ''),
'ref' => (string)($Row['Ref'] ?? ''),
'status' => (string)($Row['Status'] ?? 'paid'),
'created_at' => (int)($Row['Created_At'] ?? 0),
'currency' => 'IRT',
];
}

public static function listInvoices(int $User_ID, int $Limit = 20): array {
$Limit = max(1, min(100, $Limit));
$Rows = self::db()->fetchAll(
'SELECT * FROM `Commerce_Invoices` WHERE `User_ID` = ? ORDER BY `ID` DESC LIMIT ' . $Limit,
[$User_ID]
);
return array_map(static fn(array $Row): array => self::invoicePayload($Row), is_array($Rows) ? $Rows : []);
}

public static function referralCodeFor(int $User_ID): string {
$Row = self::db()->fetch('SELECT `Code` FROM `Commerce_Referral_Codes` WHERE `User_ID` = ? LIMIT 1', [$User_ID]);
if (is_array($Row) && trim((string)($Row['Code'] ?? '')) !== '') return (string)$Row['Code'];
for ($Try = 0; $Try < 5; $Try++) {
$Code = 'UMB' . strtoupper(substr(bin2hex(random_bytes(4)), 0, 7));
try {
self::db()->execute(
'INSERT INTO `Commerce_Referral_Codes` (`User_ID`, `Code`, `Created_At`) VALUES (?, ?, ?)',
[$User_ID, $Code, time()]
);
return $Code;
} catch (Throwable) {
$Row = self::db()->fetch('SELECT `Code` FROM `Commerce_Referral_Codes` WHERE `User_ID` = ? LIMIT 1', [$User_ID]);
if (is_array($Row) && trim((string)($Row['Code'] ?? '')) !== '') return (string)$Row['Code'];
}
}
throw new RuntimeException('referral_code_failed');
}

public static function applyReferral(int $Referee_ID, string $Code): array {
$Code = self::normalizeCode($Code);
$Owner = self::db()->fetch('SELECT `User_ID` FROM `Commerce_Referral_Codes` WHERE `Code` = ? LIMIT 1', [$Code]);
if (!is_array($Owner) || (int)($Owner['User_ID'] ?? 0) <= 0) throw new RuntimeException('referral_not_found');
$Referrer_ID = (int)$Owner['User_ID'];
if ($Referrer_ID === $Referee_ID) throw new RuntimeException('referral_self');
$Existing = self::db()->fetch('SELECT * FROM `Commerce_Referrals` WHERE `Referee_ID` = ? LIMIT 1', [$Referee_ID]);
if (is_array($Existing) && $Existing !== []) {
if ((int)$Existing['Referrer_ID'] === $Referrer_ID) return self::referralPayload($Existing);
throw new RuntimeException('referral_already_applied');
}
self::db()->execute(
'INSERT INTO `Commerce_Referrals` (`Referrer_ID`, `Referee_ID`, `Code`, `Status`, `Reward_Toman`, `Created_At`)
VALUES (?, ?, ?, ?, 0, ?)',
[$Referrer_ID, $Referee_ID, $Code, 'pending', time()]
);
$Row = self::db()->fetch('SELECT * FROM `Commerce_Referrals` WHERE `Referee_ID` = ? LIMIT 1', [$Referee_ID]);
return self::referralPayload(is_array($Row) ? $Row : []);
}

public static function referralPayload(array $Row): array {
return [
'referrer_id' => (int)($Row['Referrer_ID'] ?? 0),
'referee_id' => (int)($Row['Referee_ID'] ?? 0),
'code' => (string)($Row['Code'] ?? ''),
'status' => (string)($Row['Status'] ?? 'pending'),
'reward_toman' => (int)($Row['Reward_Toman'] ?? 0),
'created_at' => (int)($Row['Created_At'] ?? 0),
'rewarded_at' => (int)($Row['Rewarded_At'] ?? 0),
];
}

public static function referralStatus(int $User_ID): array {
$Code = self::referralCodeFor($User_ID);
$Invited = (int)self::db()->scalar('SELECT COUNT(*) FROM `Commerce_Referrals` WHERE `Referrer_ID` = ?', [$User_ID]);
$Rewarded = (int)self::db()->scalar(
"SELECT COUNT(*) FROM `Commerce_Referrals` WHERE `Referrer_ID` = ? AND `Status` = 'rewarded'",
[$User_ID]
);
$Earned = (int)self::db()->scalar(
'SELECT COALESCE(SUM(`Reward_Toman`), 0) FROM `Commerce_Referrals` WHERE `Referrer_ID` = ?',
[$User_ID]
);
$Mine = self::db()->fetch('SELECT * FROM `Commerce_Referrals` WHERE `Referee_ID` = ? LIMIT 1', [$User_ID]);
return [
'code' => $Code,
'invited' => $Invited,
'rewarded' => $Rewarded,
'earned_toman' => $Earned,
'rewards' => self::referralRewards(),
'applied' => is_array($Mine) && $Mine !== [] ? self::referralPayload($Mine) : null,
];
}

public static function rewardReferralOnPurchase(int $Referee_ID, int $Paid_Toman): ?array {
if ($Paid_Toman <= 0) return null;
$Row = self::db()->fetch('SELECT * FROM `Commerce_Referrals` WHERE `Referee_ID` = ? LIMIT 1', [$Referee_ID]);
if (!is_array($Row) || $Row === [] || (string)$Row['Status'] !== 'pending') return null;
$Rewards = self::referralRewards();
$Changed = self::db()->execute(
"UPDATE `Commerce_Referrals` SET `Status` = 'rewarded', `Reward_Toman` = ?, `Rewarded_At` = ?
WHERE `Referee_ID` = ? AND `Status` = 'pending'",
[$Rewards['referrer_toman'], time(), $Referee_ID]
)->rowCount();
if ($Changed === 0) return null;
$Referrer_ID = (int)$Row['Referrer_ID'];
if ($Rewards['referrer_toman'] > 0) {
Repository::addMoney($Referrer_ID, (float)$Rewards['referrer_toman'], 'پاداش معرفی دوست', 'referral');
self::addLoyaltyPoints($Referrer_ID, 5, 'referral:' . $Referee_ID, 'پاداش معرفی');
}
if ($Rewards['referee_toman'] > 0) {
Repository::addMoney($Referee_ID, (float)$Rewards['referee_toman'], 'پاداش ورود با کد معرف', 'referral');
}
$Fresh = self::db()->fetch('SELECT * FROM `Commerce_Referrals` WHERE `Referee_ID` = ? LIMIT 1', [$Referee_ID]);
return self::referralPayload(is_array($Fresh) ? $Fresh : $Row);
}

public static function createGift(int $Creator_ID, string $Plan_Month, int $Days, float $GB, int $Price): array {
$Plain = 'GIFT-' . strtoupper(bin2hex(random_bytes(8)));
self::db()->execute(
'INSERT INTO `Commerce_Gift_Codes`
(`Code_Hash`, `Creator_ID`, `Plan_Month`, `Days`, `GB`, `Price`, `Status`, `Expires_At`, `Created_At`)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
[
hash('sha256', $Plain), $Creator_ID, mb_substr($Plan_Month, 0, 20), max(0, $Days), max(0.0, $GB),
max(0, $Price), 'active', time() + 180 * 86400, time(),
]
);
return ['gift_code' => $Plain, 'plan_month' => $Plan_Month, 'days' => $Days, 'gb' => $GB, 'price' => $Price, 'expires_at' => time() + 180 * 86400];
}

public static function claimGift(string $Plain_Code, int $Redeemer_ID): array {
$Plain_Code = strtoupper(trim($Plain_Code));
$Hash = hash('sha256', $Plain_Code);
$Row = self::db()->fetch('SELECT * FROM `Commerce_Gift_Codes` WHERE `Code_Hash` = ? LIMIT 1', [$Hash]);
if (!is_array($Row) || $Row === []) throw new RuntimeException('gift_not_found');
if ((string)$Row['Status'] !== 'active') throw new RuntimeException('gift_used');
if ((int)$Row['Expires_At'] > 0 && (int)$Row['Expires_At'] < time()) throw new RuntimeException('gift_expired');
$Changed = self::db()->execute(
"UPDATE `Commerce_Gift_Codes` SET `Status` = 'redeeming', `Redeemed_By` = ?
WHERE `Code_Hash` = ? AND `Status` = 'active'",
[$Redeemer_ID, $Hash]
)->rowCount();
if ($Changed === 0) throw new RuntimeException('gift_used');
$Row['Status'] = 'redeeming';
$Row['Redeemed_By'] = $Redeemer_ID;
return $Row;
}

public static function completeGift(string $Plain_Code, int $Redeemer_ID): void {
self::db()->execute(
"UPDATE `Commerce_Gift_Codes` SET `Status` = 'redeemed', `Redeemed_At` = ?
WHERE `Code_Hash` = ? AND `Redeemed_By` = ? AND `Status` = 'redeeming'",
[time(), hash('sha256', strtoupper(trim($Plain_Code))), $Redeemer_ID]
);
}

public static function releaseGift(string $Plain_Code, int $Redeemer_ID): void {
self::db()->execute(
"UPDATE `Commerce_Gift_Codes` SET `Status` = 'active', `Redeemed_By` = NULL
WHERE `Code_Hash` = ? AND `Redeemed_By` = ? AND `Status` = 'redeeming'",
[hash('sha256', strtoupper(trim($Plain_Code))), $Redeemer_ID]
);
}

public static function listGifts(int $Creator_ID): array {
$Rows = self::db()->fetchAll(
'SELECT `Plan_Month`, `Days`, `GB`, `Price`, `Status`, `Expires_At`, `Created_At`, `Redeemed_At`
FROM `Commerce_Gift_Codes` WHERE `Creator_ID` = ? ORDER BY `Created_At` DESC LIMIT 50',
[$Creator_ID]
);
return array_map(static fn(array $Row): array => [
'plan_month' => (string)$Row['Plan_Month'], 'days' => (int)$Row['Days'], 'gb' => (float)$Row['GB'],
'price' => (int)$Row['Price'], 'status' => (string)$Row['Status'],
'expires_at' => (int)$Row['Expires_At'], 'created_at' => (int)$Row['Created_At'],
'redeemed_at' => (int)($Row['Redeemed_At'] ?? 0),
], is_array($Rows) ? $Rows : []);
}

public static function normalizePhone(string $Phone): string {
if (class_exists('Helper', false) && method_exists('Helper', 'normalizePhone')) {
$Normalized = trim((string)Helper::normalizePhone($Phone));
if ($Normalized !== '') return $Normalized;
}
$Digits = (string)preg_replace('/[^0-9]/', '', $Phone);
if (str_starts_with($Digits, '98') && strlen($Digits) === 12) $Digits = '0' . substr($Digits, 2);
return $Digits;
}

public static function familyList(int $Owner_ID): array {
$Rows = self::db()->fetchAll(
'SELECT * FROM `Commerce_Family_Members` WHERE `Owner_ID` = ? ORDER BY `Created_At` ASC LIMIT 50',
[$Owner_ID]
);
return array_map(static fn(array $Row): array => self::familyPayload($Row), is_array($Rows) ? $Rows : []);
}

public static function familyPayload(array $Row): array {
return [
'id' => (int)($Row['ID'] ?? 0),
'name' => (string)($Row['Name'] ?? ''),
'phone' => (string)($Row['Phone'] ?? ''),
'member_user_id' => (int)($Row['Member_User_ID'] ?? 0),
'linked' => (int)($Row['Member_User_ID'] ?? 0) > 0,
'status' => (string)($Row['Status'] ?? 'active'),
'created_at' => (int)($Row['Created_At'] ?? 0),
];
}

public static function familyAdd(int $Owner_ID, string $Name, string $Phone): array {
$Name = mb_substr(trim($Name), 0, 120);
$Phone = self::normalizePhone($Phone);
if ($Name === '' || preg_match('/^09[0-9]{9}$/D', $Phone) !== 1) throw new RuntimeException('invalid_family_member');
$Count = (int)self::db()->scalar('SELECT COUNT(*) FROM `Commerce_Family_Members` WHERE `Owner_ID` = ?', [$Owner_ID]);
if ($Count >= self::familyLimit()) throw new RuntimeException('family_limit');
$Member_ID = 0;
try {
$Found = Repository::findUserByPhone($Phone);
$Member_ID = (int)($Found['Telegram_ID'] ?? 0);
} catch (Throwable) {
}
if ($Member_ID === $Owner_ID) throw new RuntimeException('family_self');
try {
self::db()->execute(
'INSERT INTO `Commerce_Family_Members` (`Owner_ID`, `Member_User_ID`, `Name`, `Phone`, `Status`, `Created_At`)
VALUES (?, ?, ?, ?, ?, ?)',
[$Owner_ID, $Member_ID > 0 ? $Member_ID : null, $Name, $Phone, 'active', time()]
);
} catch (Throwable) {
throw new RuntimeException('family_duplicate');
}
$ID = (int)self::db()->scalar('SELECT LAST_INSERT_ID()');
$Row = self::db()->fetch('SELECT * FROM `Commerce_Family_Members` WHERE `ID` = ? LIMIT 1', [$ID]);
return self::familyPayload(is_array($Row) ? $Row : []);
}

public static function familyRemove(int $Owner_ID, int $Member_Row_ID): bool {
return self::db()->execute(
'DELETE FROM `Commerce_Family_Members` WHERE `ID` = ? AND `Owner_ID` = ?',
[$Member_Row_ID, $Owner_ID]
)->rowCount() > 0;
}

public static function cardDestination(): ?array {
$Number = (string)preg_replace('/[^0-9]/', '', self::setting('Card_To_Card_Number'));
$Holder = self::setting('Card_To_Card_Holder');
if (strlen($Number) !== 16) return null;
return ['card_number' => $Number, 'holder' => $Holder, 'method' => 'card_to_card', 'review' => 'manual_admin'];
}

public static function submitCardPayment(int $User_ID, int $Amount, string $Purpose, string $Plan_Month, int $Days, float $GB, string $Tracking_Code, string $Last4): array {
if (self::cardDestination() === null) throw new RuntimeException('card_not_configured');
if ($Amount <= 0) throw new RuntimeException('invalid_amount');
$Tracking_Code = mb_substr(trim($Tracking_Code), 0, 64);
$Last4 = (string)preg_replace('/[^0-9]/', '', $Last4);
if (strlen($Tracking_Code) < 4 || strlen($Last4) !== 4) throw new RuntimeException('invalid_card_receipt');
$Purpose = in_array($Purpose, ['wallet', 'plan'], true) ? $Purpose : 'wallet';
$Duplicate = self::db()->fetch(
'SELECT `ID` FROM `Commerce_Card_Payments`
WHERE `User_ID` = ? AND `Tracking_Code` = ? AND `Last4` = ? AND `Status` = ? LIMIT 1',
[$User_ID, $Tracking_Code, $Last4, 'pending']
) ?? self::db()->fetch(
'SELECT `ID` FROM `Commerce_Card_Payments`
WHERE `User_ID` = ? AND `Tracking_Code` = ? AND `Last4` = ? AND `Status` = ? LIMIT 1',
[$User_ID, $Tracking_Code, $Last4, 'approved']
);
if (is_array($Duplicate) && $Duplicate !== []) throw new RuntimeException('invalid_card_receipt');
self::db()->execute(
'INSERT INTO `Commerce_Card_Payments`
(`User_ID`, `Amount`, `Purpose`, `Plan_Month`, `Days`, `GB`, `Tracking_Code`, `Last4`, `Status`, `Created_At`)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
[$User_ID, $Amount, $Purpose, mb_substr($Plan_Month, 0, 20), max(0, $Days), max(0.0, $GB), $Tracking_Code, $Last4, 'pending', time()]
);
$ID = (int)self::db()->scalar('SELECT LAST_INSERT_ID()');
return self::cardPayload(self::db()->fetch('SELECT * FROM `Commerce_Card_Payments` WHERE `ID` = ? LIMIT 1', [$ID]) ?? []);
}

public static function cardPayload(array $Row): array {
return [
'id' => (int)($Row['ID'] ?? 0),
'user_id' => (int)($Row['User_ID'] ?? 0),
'amount' => (int)($Row['Amount'] ?? 0),
'purpose' => (string)($Row['Purpose'] ?? 'wallet'),
'plan_month' => (string)($Row['Plan_Month'] ?? ''),
'days' => (int)($Row['Days'] ?? 0),
'gb' => (float)($Row['GB'] ?? 0),
'tracking_code' => (string)($Row['Tracking_Code'] ?? ''),
'last4' => (string)($Row['Last4'] ?? ''),
'status' => (string)($Row['Status'] ?? 'pending'),
'created_at' => (int)($Row['Created_At'] ?? 0),
'reviewed_at' => (int)($Row['Reviewed_At'] ?? 0),
];
}

public static function listCardPayments(?int $User_ID = null, string $Status = ''): array {
$Where = [];
$Params = [];
if ($User_ID !== null) { $Where[] = '`User_ID` = ?'; $Params[] = $User_ID; }
if (in_array($Status, ['pending', 'approved', 'rejected'], true)) { $Where[] = '`Status` = ?'; $Params[] = $Status; }
$Sql = 'SELECT * FROM `Commerce_Card_Payments`'
. ($Where !== [] ? ' WHERE ' . implode(' AND ', $Where) : '')
. ' ORDER BY `ID` DESC LIMIT 100';
$Rows = self::db()->fetchAll($Sql, $Params);
return array_map(static fn(array $Row): array => self::cardPayload($Row), is_array($Rows) ? $Rows : []);
}

public static function reviewCardPayment(int $ID, int $Admin_ID, bool $Approve): array {
$Row = self::db()->fetch('SELECT * FROM `Commerce_Card_Payments` WHERE `ID` = ? LIMIT 1', [$ID]);
if (!is_array($Row) || $Row === []) throw new RuntimeException('card_payment_not_found');
if ((string)$Row['Status'] !== 'pending') return self::cardPayload($Row);
$Status = $Approve ? 'approved' : 'rejected';
$Changed = self::db()->execute(
"UPDATE `Commerce_Card_Payments` SET `Status` = ?, `Reviewed_By` = ?, `Reviewed_At` = ?
WHERE `ID` = ? AND `Status` = 'pending'",
[$Status, $Admin_ID, time(), $ID]
)->rowCount();
if ($Changed === 0) {
return self::cardPayload(self::db()->fetch('SELECT * FROM `Commerce_Card_Payments` WHERE `ID` = ? LIMIT 1', [$ID]) ?? $Row);
}
if ($Approve) {
Repository::addMoney((int)$Row['User_ID'], (float)$Row['Amount'], 'پرداخت کارت به کارت تأییدشده', 'card');
self::onPaidPurchase((int)$Row['User_ID'], (int)$Row['Amount'], 'card:' . $ID, 'پرداخت کارت به کارت', 'card_to_card', (int)$Row['Amount'], 0);
}
return self::cardPayload(self::db()->fetch('SELECT * FROM `Commerce_Card_Payments` WHERE `ID` = ? LIMIT 1', [$ID]) ?? $Row);
}

public static function portForwardingSupported(): bool {
return false;
}

public static function createPortRequest(int $User_ID, string $Protocol, int $Port, string $Purpose): array {
$Protocol = strtolower(trim($Protocol));
if (!in_array($Protocol, ['tcp', 'udp'], true) || $Port < 1024 || $Port > 65535) {
throw new RuntimeException('invalid_port_request');
}
self::db()->execute(
'INSERT INTO `Commerce_Port_Requests` (`User_ID`, `Protocol`, `Port`, `Purpose`, `Status`, `Created_At`)
VALUES (?, ?, ?, ?, ?, ?)',
[$User_ID, $Protocol, $Port, mb_substr(trim($Purpose), 0, 255), 'pending_manual', time()]
);
$ID = (int)self::db()->scalar('SELECT LAST_INSERT_ID()');
return self::portPayload(self::db()->fetch('SELECT * FROM `Commerce_Port_Requests` WHERE `ID` = ? LIMIT 1', [$ID]) ?? []);
}

public static function portPayload(array $Row): array {
return [
'id' => (int)($Row['ID'] ?? 0),
'user_id' => (int)($Row['User_ID'] ?? 0),
'protocol' => (string)($Row['Protocol'] ?? 'tcp'),
'port' => (int)($Row['Port'] ?? 0),
'purpose' => (string)($Row['Purpose'] ?? ''),
'status' => (string)($Row['Status'] ?? 'pending_manual'),
'panel_supported' => self::portForwardingSupported(),
'note' => 'پنل واتاشی در API فعلی endpoint فوروارد پورت ندارد؛ درخواست برای بررسی دستی مدیریت ثبت شد و تا تأیید دستی فعال نیست.',
'created_at' => (int)($Row['Created_At'] ?? 0),
'reviewed_at' => (int)($Row['Reviewed_At'] ?? 0),
];
}

public static function listPortRequests(?int $User_ID = null): array {
$Rows = $User_ID !== null
? self::db()->fetchAll('SELECT * FROM `Commerce_Port_Requests` WHERE `User_ID` = ? ORDER BY `ID` DESC LIMIT 100', [$User_ID])
: self::db()->fetchAll('SELECT * FROM `Commerce_Port_Requests` ORDER BY `ID` DESC LIMIT 100');
return array_map(static fn(array $Row): array => self::portPayload($Row), is_array($Rows) ? $Rows : []);
}

public static function reviewPortRequest(int $ID, int $Admin_ID, bool $Approve): array {
$Row = self::db()->fetch('SELECT * FROM `Commerce_Port_Requests` WHERE `ID` = ? LIMIT 1', [$ID]);
if (!is_array($Row) || $Row === []) throw new RuntimeException('port_request_not_found');
$Status = $Approve ? 'approved_manual' : 'rejected';
self::db()->execute(
"UPDATE `Commerce_Port_Requests` SET `Status` = ?, `Reviewed_By` = ?, `Reviewed_At` = ?
WHERE `ID` = ? AND `Status` = 'pending_manual'",
[$Status, $Admin_ID, time(), $ID]
);
return self::portPayload(self::db()->fetch('SELECT * FROM `Commerce_Port_Requests` WHERE `ID` = ? LIMIT 1', [$ID]) ?? $Row);
}

public static function onPaidPurchase(int $User_ID, int $Paid_Toman, string $Ref, string $Description, string $Method, int $Amount = 0, int $Discount = 0): array {
$Invoice = self::issueInvoice(
$User_ID, 'purchase', $Description,
$Amount > 0 ? $Amount : $Paid_Toman + $Discount, $Discount, $Paid_Toman, $Method, $Ref
);
$Points = self::earnLoyalty($User_ID, $Paid_Toman, $Ref);
$Referral = self::rewardReferralOnPurchase($User_ID, $Paid_Toman);
return ['invoice' => $Invoice, 'loyalty_earned' => $Points, 'referral' => $Referral];
}

public static function finalizePendingQuote(int $User_ID, string $Ref, string $Description, string $Method): ?array {
$Row = self::pendingQuote($User_ID);
if ($Row === null) return null;
if ((string)$Row['Status'] === 'finalized') return null;
$Changed = self::db()->execute(
"UPDATE `Commerce_Pending_Quotes` SET `Status` = 'finalized'
WHERE `User_ID` = ? AND `Quote_ID` = ? AND `Status` = 'reserved'",
[$User_ID, (string)$Row['Quote_ID']]
)->rowCount();
if ($Changed === 0) return null;
$Discount = (int)$Row['Discount_Amount'] + (int)$Row['Loyalty_Value'];
return self::onPaidPurchase(
$User_ID, (int)$Row['Payable'], $Ref !== '' ? $Ref : (string)$Row['Quote_ID'],
$Description, $Method, (int)$Row['Price'], $Discount
);
}

public static function salesStats(): array {
$Base = [];
try {
if (method_exists('Repository', 'globalStatistics')) $Base = Repository::globalStatistics();
} catch (Throwable) {
}
$Count = static function (string $Sql): int {
try { return (int)Commerce::db()->scalar($Sql); } catch (Throwable) { return 0; }
};
$Sum = static function (string $Sql): int {
try { return (int)Commerce::db()->scalar($Sql); } catch (Throwable) { return 0; }
};
return [
'revenue_today' => (float)($Base['revenue_today'] ?? 0),
'revenue_week' => (float)($Base['revenue_week'] ?? 0),
'revenue_month' => (float)($Base['revenue_month'] ?? 0),
'revenue_total' => (float)($Base['revenue_total'] ?? 0),
'sales_today_count' => (int)($Base['revenue_today_count'] ?? 0),
'sales_month_count' => (int)($Base['revenue_month_count'] ?? 0),
'total_users' => (int)($Base['total_users'] ?? 0),
'active_users' => (int)($Base['active_users'] ?? 0),
'active_subscriptions' => (int)($Base['active_subscriptions'] ?? 0),
'expiring_3days' => (int)($Base['expiring_3days'] ?? 0),
'total_balance' => (float)($Base['total_balance'] ?? 0),
'invoices_total' => $Count('SELECT COUNT(*) FROM `Commerce_Invoices`'),
'invoices_payable_total' => $Sum('SELECT COALESCE(SUM(`Payable`), 0) FROM `Commerce_Invoices`'),
'discount_codes' => $Count('SELECT COUNT(*) FROM `Commerce_Discount_Codes`'),
'discount_redemptions' => $Count('SELECT COUNT(*) FROM `Commerce_Discount_Redemptions`'),
'discount_amount_total' => $Sum('SELECT COALESCE(SUM(`Amount`), 0) FROM `Commerce_Discount_Redemptions`'),
'gifts_active' => $Count("SELECT COUNT(*) FROM `Commerce_Gift_Codes` WHERE `Status` = 'active'"),
'gifts_redeemed' => $Count("SELECT COUNT(*) FROM `Commerce_Gift_Codes` WHERE `Status` = 'redeemed'"),
'referrals_pending' => $Count("SELECT COUNT(*) FROM `Commerce_Referrals` WHERE `Status` = 'pending'"),
'referrals_rewarded' => $Count("SELECT COUNT(*) FROM `Commerce_Referrals` WHERE `Status` = 'rewarded'"),
'loyalty_points_outstanding' => $Sum('SELECT COALESCE(SUM(`Points`), 0) FROM `Commerce_Loyalty`'),
'card_payments_pending' => $Count("SELECT COUNT(*) FROM `Commerce_Card_Payments` WHERE `Status` = 'pending'"),
'card_payments_approved_amount' => $Sum("SELECT COALESCE(SUM(`Amount`), 0) FROM `Commerce_Card_Payments` WHERE `Status` = 'approved'"),
'port_requests_pending' => $Count("SELECT COUNT(*) FROM `Commerce_Port_Requests` WHERE `Status` = 'pending_manual'"),
'family_members' => $Count('SELECT COUNT(*) FROM `Commerce_Family_Members`'),
'campaigns_active' => count(self::activeCampaigns()),
];
}

public static function transparencyReport(): array {
return [
'scope' => 'telegram_bot_and_app_gateway',
'kept' => [
['data' => 'account_profile', 'detail' => 'نام، شماره موبایل، آیدی تلگرام و شناسه کلاینت پنل برای ساخت و تمدید اشتراک'],
['data' => 'wallet_and_payments', 'detail' => 'موجودی کیف پول، تراکنش ها، سفارش های پرداخت زرین پال و کد رهگیری، فاکتورها'],
['data' => 'subscription_usage', 'detail' => 'حجم مصرفی و سقف حجم، تاریخ شروع/پایان و آخرین آنلاین بودن از پنل واتاشی'],
['data' => 'app_devices', 'detail' => 'شناسه دستگاه، مدل/پلتفرم، نسخه برنامه، آخرین آی پی و زمان آخرین مشاهده'],
['data' => 'signin_requests', 'detail' => 'درخواست ورود با شماره موبایل، آی پی و هش کد پیامکی (خود کد ذخیره نمی شود)'],
['data' => 'app_activity_aggregates', 'detail' => 'آمار تجمیعی دسته/هدف فعالیت برنامه که خود برنامه ارسال می کند؛ رکوردهای قدیمی تر از ۲۴ ساعت به صورت دوره ای حذف می شوند'],
['data' => 'security_alerts', 'detail' => 'هشدارهای امنیتی گزارش شده توسط برنامه'],
['data' => 'support_tickets_and_sms_logs', 'detail' => 'تیکت های پشتیبانی و سابقه ارسال پیامک'],
['data' => 'admin_action_logs', 'detail' => 'اقدام های مدیریت روی حساب ها'],
['data' => 'commerce_records', 'detail' => 'کد تخفیف و مصرف آن، معرفی دوست، هدیه، امتیاز وفاداری، اعضای خانواده و درخواست های کارت به کارت/پورت'],
],
'not_kept_by_bot' => [
['data' => 'vpn_traffic_content', 'detail' => 'محتوای ترافیک VPN در ربات ذخیره نمی شود'],
['data' => 'card_number_and_passwords', 'detail' => 'شماره کامل کارت بانکی و رمزها ذخیره نمی شوند؛ از درگاه فقط کد رهگیری و کارت ماسک شده برمی گردد'],
['data' => 'totp_secret_plaintext', 'detail' => 'کلید تأیید دومرحله ای رمزنگاری شده ذخیره می شود'],
],
'unknown_or_external' => [
['data' => 'watashi_panel_logs', 'detail' => 'لاگ های داخلی سرور/پنل واتاشی خارج از ربات است و این گزارش آن را تأیید یا رد نمی کند؛ برای ادعای کامل باید تنظیمات لاگ سرور جداگانه بررسی شود'],
['data' => 'zarinpal_and_sms_provider', 'detail' => 'زرین پال و ارائه دهنده پیامک طبق قوانین خودشان داده نگه می دارند'],
],
'retention' => [
'app_activity' => 'حذف دوره ای رکوردهای با آخرین مشاهده قدیمی تر از ۲۴ ساعت',
'financial_and_account' => 'تا زمانی که حساب و الزام حسابداری/پشتیبانی وجود دارد؛ حذف خودکار زمان بندی شده ای در ربات تعریف نشده است',
],
'generated_at' => time(),
];
}

public static function serverLoadPayload(?array $Json, int $Status = 200): array {
if (!is_array($Json) || $Status < 200 || $Status >= 300) {
return ['available' => false, 'reason' => 'panel_unavailable', 'http_status' => $Status];
}
$System = is_array($Json['stats']['system'] ?? null) ? $Json['stats']['system'] : [];
$History = is_array($Json['usage_history'] ?? null) ? $Json['usage_history'] : [];
if ($System === [] && $History === []) {
return ['available' => false, 'reason' => 'panel_response_missing_stats', 'http_status' => $Status];
}
$Cpu = max(0.0, min(100.0, (float)($System['cpu_percent'] ?? 0)));
$Ram_Total = max(0.0, (float)($System['ram_total'] ?? 0));
$Ram_Used = max(0.0, (float)($System['ram_used'] ?? 0));
$Disk_Total = max(0.0, (float)($System['disk_total'] ?? 0));
$Disk_Used = max(0.0, (float)($System['disk_used'] ?? 0));
$Ram_Percent = $Ram_Total > 0 ? round($Ram_Used / $Ram_Total * 100, 1) : 0.0;
$Disk_Percent = $Disk_Total > 0 ? round($Disk_Used / $Disk_Total * 100, 1) : 0.0;
$Num_Cpus = max(0, (int)($System['num_cpus'] ?? 0));
$Load1 = max(0.0, (float)($System['load_avg_1min'] ?? 0));
$Load_Per_Cpu = $Num_Cpus > 0 ? round($Load1 / $Num_Cpus, 2) : null;
$Pressure = max($Cpu, $Ram_Percent, $Disk_Percent);
$Health = $Pressure >= 90 ? 'critical' : ($Pressure >= 75 ? 'busy' : ($Pressure >= 50 ? 'moderate' : 'healthy'));
return [
'available' => true,
'source' => 'watashi_server_status',
'health' => $Health,
'cpu_percent' => $Cpu,
'num_cpus' => $Num_Cpus,
'load_avg_1min' => $Load1,
'load_avg_5min' => max(0.0, (float)($System['load_avg_5min'] ?? 0)),
'load_avg_15min' => max(0.0, (float)($System['load_avg_15min'] ?? 0)),
'load_per_cpu' => $Load_Per_Cpu,
'ram_used_gb' => $Ram_Used,
'ram_total_gb' => $Ram_Total,
'ram_percent' => $Ram_Percent,
'disk_used_gb' => $Disk_Used,
'disk_total_gb' => $Disk_Total,
'disk_percent' => $Disk_Percent,
'total_connections' => max(0, (int)($System['total_connections'] ?? 0)),
'unique_ips' => max(0, (int)($System['total_unique_ips'] ?? 0)),
'online_today' => max(0, (int)($History['today']['online'] ?? 0)),
'online_24h' => max(0, (int)($History['h24']['online'] ?? 0)),
'total_users_panel' => max(0, (int)($History['total']['users'] ?? 0)),
'capacity_note' => 'ظرفیت قطعی کاربر از API پنل اعلام نمی شود؛ سلامت بر اساس فشار CPU/RAM/Disk محاسبه شده است.',
'checked_at' => time(),
];
}

public static function fetchServerLoad(): array {
if (!class_exists('ServerClient', false)) {
if (is_file(__DIR__ . '/../Server/Umbrella-Server.php')) {
require_once __DIR__ . '/../Server/Umbrella-Server.php';
}
}
if (!class_exists('ServerClient', false) || !method_exists('ServerClient', 'serverStatus')) {
return ['available' => false, 'reason' => 'panel_client_unavailable', 'http_status' => 0];
}
try {
$Response = ServerClient::serverStatus();
} catch (Throwable) {
return ['available' => false, 'reason' => 'panel_unavailable', 'http_status' => 0];
}
$Json = $Response['Json'] ?? null;
return self::serverLoadPayload(is_array($Json) ? $Json : null, (int)($Response['StatusCode'] ?? 0));
}

public static function base32Encode(string $Bytes): string {
$Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
$Bits = 0;
$Value = 0;
$Out = '';
foreach (str_split($Bytes) as $Char) {
$Value = ($Value << 8) | ord($Char);
$Bits += 8;
while ($Bits >= 5) {
$Out .= $Alphabet[($Value >> ($Bits - 5)) & 31];
$Bits -= 5;
}
}
if ($Bits > 0) $Out .= $Alphabet[($Value << (5 - $Bits)) & 31];
return $Out;
}

public static function base32Decode(string $Text): string {
$Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
$Text = strtoupper((string)preg_replace('/[^A-Z2-7]/', '', $Text));
$Bits = 0;
$Value = 0;
$Out = '';
foreach (str_split($Text) as $Char) {
$Index = strpos($Alphabet, $Char);
if ($Index === false) continue;
$Value = ($Value << 5) | $Index;
$Bits += 5;
if ($Bits >= 8) {
$Out .= chr(($Value >> ($Bits - 8)) & 255);
$Bits -= 8;
}
}
return $Out;
}

public static function totpCode(string $Secret_Base32, ?int $Time = null, int $Period = 30): string {
$Counter = intdiv($Time ?? time(), max(1, $Period));
return self::hotpCode($Secret_Base32, $Counter);
}

public static function hotpCode(string $Secret_Base32, int $Counter): string {
$Key = self::base32Decode($Secret_Base32);
$Binary = pack('J', $Counter);
$Hash = hash_hmac('sha1', $Binary, $Key, true);
$Offset = ord($Hash[19]) & 15;
$Code = ((ord($Hash[$Offset]) & 127) << 24)
| ((ord($Hash[$Offset + 1]) & 255) << 16)
| ((ord($Hash[$Offset + 2]) & 255) << 8)
| (ord($Hash[$Offset + 3]) & 255);
return str_pad((string)($Code % 1000000), 6, '0', STR_PAD_LEFT);
}

public static function verifyTotp(string $Secret_Base32, string $Code, ?int $Time = null, int $Last_Counter = -1): ?int {
$Code = (string)preg_replace('/[^0-9]/', '', $Code);
if (strlen($Code) !== 6) return null;
$Counter = intdiv($Time ?? time(), 30);
foreach ([$Counter - 1, $Counter, $Counter + 1] as $Candidate) {
if ($Candidate <= $Last_Counter) continue;
if (hash_equals(self::hotpCode($Secret_Base32, $Candidate), $Code)) return $Candidate;
}
return null;
}

private static function totpKey(): string {
$Secret = '';
if (class_exists('AppSecret', false) && method_exists('AppSecret', 'get')) {
try { $Secret = (string)AppSecret::get(); } catch (Throwable) { $Secret = ''; }
}
if ($Secret === '') $Secret = self::setting('App_Gateway_Secret');
if ($Secret === '') throw new RuntimeException('totp_key_unavailable');
return hash('sha256', 'umbrella-totp|' . $Secret, true);
}

private static function encryptSecret(string $Plain): string {
$Iv = random_bytes(12);
$Tag = '';
$Cipher = openssl_encrypt($Plain, 'aes-256-gcm', self::totpKey(), OPENSSL_RAW_DATA, $Iv, $Tag);
if ($Cipher === false) throw new RuntimeException('totp_encrypt_failed');
return base64_encode($Iv . $Tag . $Cipher);
}

private static function decryptSecret(string $Stored): string {
$Raw = base64_decode($Stored, true);
if ($Raw === false || strlen($Raw) < 29) return '';
$Plain = openssl_decrypt(substr($Raw, 28), 'aes-256-gcm', self::totpKey(), OPENSSL_RAW_DATA, substr($Raw, 0, 12), substr($Raw, 12, 16));
return $Plain === false ? '' : $Plain;
}

public static function totpStatus(int $User_ID): array {
$Row = self::db()->fetch('SELECT `Enabled`, `Created_At` FROM `App_Totp` WHERE `User_ID` = ? LIMIT 1', [$User_ID]);
return [
'enabled' => is_array($Row) && (int)($Row['Enabled'] ?? 0) === 1,
'enrolled' => is_array($Row) && $Row !== [],
'telegram_confirmation' => class_exists('AppTwoStep', false) && method_exists('AppTwoStep', 'enabled')
? AppTwoStep::enabled($User_ID) : null,
];
}

public static function totpEnroll(int $User_ID, string $Account_Label): array {
$Secret = self::base32Encode(random_bytes(20));
self::db()->execute(
'INSERT INTO `App_Totp` (`User_ID`, `Secret_Enc`, `Enabled`, `Last_Counter`, `Created_At`)
VALUES (?, ?, 0, -1, ?)
ON DUPLICATE KEY UPDATE `Secret_Enc` = VALUES(`Secret_Enc`), `Enabled` = 0,
`Last_Counter` = -1, `Created_At` = VALUES(`Created_At`)',
[$User_ID, self::encryptSecret($Secret), time()]
);
$Label = rawurlencode('Umbrella:' . ($Account_Label !== '' ? $Account_Label : (string)$User_ID));
return [
'secret' => $Secret,
'otpauth_url' => 'otpauth://totp/' . $Label . '?secret=' . $Secret . '&issuer=Umbrella&period=30&digits=6',
'enabled' => false,
];
}

public static function totpConfirm(int $User_ID, string $Code): bool {
$Row = self::db()->fetch('SELECT * FROM `App_Totp` WHERE `User_ID` = ? LIMIT 1', [$User_ID]);
if (!is_array($Row) || $Row === []) return false;
$Secret = self::decryptSecret((string)$Row['Secret_Enc']);
if ($Secret === '') return false;
$Counter = self::verifyTotp($Secret, $Code, null, (int)$Row['Last_Counter']);
if ($Counter === null) return false;
self::db()->execute(
'UPDATE `App_Totp` SET `Enabled` = 1, `Last_Counter` = ? WHERE `User_ID` = ?',
[$Counter, $User_ID]
);
return true;
}

public static function totpEnabled(int $User_ID): bool {
if ($User_ID <= 0) return false;
try {
$Row = self::db()->fetch('SELECT `Enabled` FROM `App_Totp` WHERE `User_ID` = ? LIMIT 1', [$User_ID]);
return is_array($Row) && (int)($Row['Enabled'] ?? 0) === 1;
} catch (Throwable) {
return false;
}
}

public static function totpVerifyAndConsume(int $User_ID, string $Code): bool {
$Row = self::db()->fetch('SELECT * FROM `App_Totp` WHERE `User_ID` = ? AND `Enabled` = 1 LIMIT 1', [$User_ID]);
if (!is_array($Row) || $Row === []) return false;
$Secret = self::decryptSecret((string)$Row['Secret_Enc']);
if ($Secret === '') return false;
$Counter = self::verifyTotp($Secret, $Code, null, (int)$Row['Last_Counter']);
if ($Counter === null) return false;
return self::db()->execute(
'UPDATE `App_Totp` SET `Last_Counter` = ? WHERE `User_ID` = ? AND `Last_Counter` < ?',
[$Counter, $User_ID, $Counter]
)->rowCount() > 0;
}

public static function totpDisable(int $User_ID, string $Code): bool {
if (!self::totpVerifyAndConsume($User_ID, $Code)) return false;
self::db()->execute('DELETE FROM `App_Totp` WHERE `User_ID` = ?', [$User_ID]);
return true;
}
}
