<?php
declare(strict_types=1);

require_once __DIR__ . '/../Core/Storage/Repository.php';
require_once __DIR__ . '/../Config/Environment.php';

final readonly class Context {
public function __construct(
public array $Raw,
public int $UserId,
public int $ChatId,
public string $FirstName,
public bool $IsCallback,
public ?string $CallbackData,
public ?string $CallbackId,
public ?int $MessageId,
public ?string $Text,
public ?string $Photo = null,
public ?string $Caption = null,
public ?string $Username = null,
public bool $IsPrivateChat = true,
) {
}

public static function fromUpdate(array $Update): self {
$Callback = is_array($Update['callback_query'] ?? null) ? $Update['callback_query'] : null;
$Message = is_array($Update['message'] ?? null) ? $Update['message']
: (is_array($Update['edited_message'] ?? null) ? $Update['edited_message'] : null);

if ($Callback !== null) {
$From = is_array($Callback['from'] ?? null) ? $Callback['from'] : [];
$Callback_Message = is_array($Callback['message'] ?? null) ? $Callback['message'] : [];
$Chat = is_array($Callback_Message['chat'] ?? null) ? $Callback_Message['chat'] : [];
$User_Id = (int)($From['id'] ?? 0);
$Chat_Id = (int)($Chat['id'] ?? $User_Id);

return new self(
$Update,
$User_Id,
$Chat_Id,
is_string($From['first_name'] ?? null) ? $From['first_name'] : '',
true,
isset($Callback['data']) && is_string($Callback['data']) ? $Callback['data'] : null,
isset($Callback['id']) && is_scalar($Callback['id']) ? (string)$Callback['id'] : null,
isset($Callback_Message['message_id']) ? (int)$Callback_Message['message_id'] : null,
null,
Username: is_string($From['username'] ?? null) ? $From['username'] : '',
IsPrivateChat: self::isPrivateChat($Chat, $User_Id, $Chat_Id),
);
}

$Message = is_array($Message) ? $Message : [];
$Chat = is_array($Message['chat'] ?? null) ? $Message['chat'] : [];
$From = is_array($Message['from'] ?? null) ? $Message['from'] : $Chat;
$User_Id = (int)($From['id'] ?? 0);
$Chat_Id = (int)($Chat['id'] ?? 0);
$Photo = null;

if (isset($Message['photo']) && is_array($Message['photo']) && $Message['photo'] !== []) {
$PhotoArray = $Message['photo'];
$Last = $PhotoArray[count($PhotoArray) - 1];

if (is_array($Last) && isset($Last['file_id']) && is_string($Last['file_id'])) {
$Photo = $Last['file_id'];
}
}

return new self(
$Update,
$User_Id,
$Chat_Id,
is_string($From['first_name'] ?? null) && $From['first_name'] !== '' ? $From['first_name'] : 'کاربر',
false,
null,
null,
isset($Message['message_id']) ? (int)$Message['message_id'] : null,
isset($Message['text']) && is_string($Message['text']) ? $Message['text'] : null,
$Photo,
isset($Message['caption']) && is_string($Message['caption']) ? $Message['caption'] : null,
Username: is_string($From['username'] ?? null) ? $From['username'] : '',
IsPrivateChat: self::isPrivateChat($Chat, $User_Id, $Chat_Id),
);
}

private static function isPrivateChat(array $Chat, int $User_Id, int $Chat_Id): bool {
$Type = is_string($Chat['type'] ?? null) ? strtolower($Chat['type']) : '';
if ($Type !== '') return $Type === 'private';
return $User_Id > 0 && $Chat_Id === $User_Id;
}

public static function administratorIds(int $Extra_Admin = 0): array {
$Ids = $Extra_Admin > 0 ? [$Extra_Admin] : [];
$Env_Admin = Environment::getAdminUserId();
if ($Env_Admin > 0) $Ids[] = $Env_Admin;
try {
$Configured = (int)Repository::getSetting('Administrator', (string)$Env_Admin);
if ($Configured > 0) $Ids[] = $Configured;
} catch (Throwable) {}
return array_values(array_unique($Ids));
}

public static function administratorUuids(array $Admin_Ids): array {
$Uuids = [];
foreach ($Admin_Ids as $Id) {
$User = Repository::getUser((int)$Id);
$Uuid = trim((string)($User['Client_ID'] ?? ''));
if ($Uuid !== '' && $Uuid !== '_') $Uuids[] = $Uuid;
}
return array_values(array_unique($Uuids));
}

public function isAdmin(): bool {
return $this->UserId > 0 && in_array($this->UserId, self::administratorIds(), true);
}

public function saveUser(): void {
Repository::createUserIfMissing($this->UserId);
$Fields = [
'First_Name' => $this->FirstName,
];
if ($this->IsPrivateChat && $this->ChatId > 0) {
$Fields['Chat_ID'] = $this->ChatId;
}

if ($this->Username !== null) {
$Username = ltrim(trim((string)$this->Username), '@');
$Fields['Username'] = preg_match('/^[A-Za-z][A-Za-z0-9_]{2,63}$/', $Username) === 1 ? $Username : null;
}

Repository::updateUser($this->UserId, $Fields);
}

public function profileName(): string {
$Full = trim((string)(Repository::getUser($this->UserId)['Full_Name'] ?? ''));
$Display = $Full !== '' ? $Full : $this->FirstName;
return $Display !== '' ? $Display : 'کاربر';
}

}
?>