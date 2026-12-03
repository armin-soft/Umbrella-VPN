# Umbrella VPN — 11 Product Acceptance Checks

This matrix keeps each product request independently testable. Automated CI verifies code and test behavior; it does not replace live panel/provider integration or real-device checks.

## 1. Last-connected time is accurate
- **Accept when:** timezone-less panel timestamps are interpreted as Asia/Tehran; explicit `Z`/UTC offsets preserve their instant; zero/invalid timestamps show as unknown; display uses Tehran-local date/time; “online” is shown only within the existing ±5-minute window.
- **Focused test:** `Telegram-BOT/Tests/Telegram-Id-Username-And-Active-Html-Test.php` (timestamp parser and `AdminFlow::processUpdatePair` display assertions).
- **Status:** PHP-WASM passed (52 assertions); native PHP 8.3/8.5 CI passed. Live panel timezone contract remains an integration check.

## 2. Idle notices offer four delivery methods
- **Accept when:** an admin can choose Telegram, SMS, app notification, or all; the preview shows the selected method; confirmation sends only through selected channels; blocked status is rechecked before each send; selected mode and preview state are cleared after sending.
- **Focused test:** `Telegram-BOT/Tests/Admin-Structure-Test.php` (idle menu, routing, blocked-user recheck, and per-channel guards).
- **Status:** PHP-WASM passed (1,801 assertions); native PHP 8.3/8.5 CI passed. Real provider/channel delivery was not exercised.

## 3. Subscription notices are automatic and deduplicated
- **Accept when:** configured expiry warnings and expiry/quota-exhaustion events reach the supported app, Telegram, and SMS channels, respect blocked/disabled-account rules, and are not duplicated for the same event.
- **Focused tests:** `Telegram-BOT/Tests/Expiry-Warnings-Test.php` and `Telegram-BOT/Tests/Daily-Once-Notifications-Test.php`.
- **Status:** PHP-WASM and native PHP 8.3/8.5 CI passed; the daily-once suite passed (28 checks), including exhausted-quota SMS. Real SMS-provider delivery remains unverified.

## 4. Ads are blocked without breaking official sites
- **Accept when:** known ad/tracker hosts are blocked while normal official Google properties and APIs are not classified as ad hosts; ordinary HTTPS browsing continues to work.
- **Focused tests:** `Android/test/security_announcement_and_routing_test.dart`, `Android/test/https_ad_filter_test.dart`, `Windows/test/content_control_and_settings_audit_test.dart`, and `Windows/test/https_ad_filter_test.dart`.
- **Status:** Android/Windows Flutter analyze and test jobs passed in CI. Opening official sites on real devices remains a manual acceptance check.

## 5. Deletion and account state stay synchronized
- **Accept when:** a panel deletion/revocation or blocked-account change prevents future app sessions, invalidates affected sessions/devices, is reflected by the bot and app, and cannot be undone by an ordinary activation action.
- **Focused tests:** `Telegram-BOT/Tests/App-Account-Revocation-Test.php`, `Telegram-BOT/Tests/App-Blocked-Session-Guard-Test.php`, `Telegram-BOT/Tests/Panel-Bot-Windows-Sync-Test.php`, and `Telegram-BOT/Tests/Usage-Sync-Empty-Panel-Reconciliation-Test.php`; app routing coverage is in the Android/Windows security-routing tests.
- **Status:** PHP 8.3/8.5 suites, Android/Windows Flutter tests, and the MySQL cancelled-payment integration job passed in CI. The new empty-list regression test and related PHP-WASM checks passed locally; the current working-tree diff still needs native CI. The reviewed OpenAPI 3.0.3/v2.2.0 spec defines the user-list response as an array (so a successful empty array is valid) and includes `is_active` in `PatchUser`; the separate Manager HTML calls that field read-only, so those sources conflict and the live panel behavior remains unverified. Full live panel → bot → Android/Windows propagation remains an integration check.

## 6. Nightly report has an on/off control in the message
- **Accept when:** each Telegram nightly report contains a callback button; pressing it toggles the preference, updates the same message’s button label, and synchronizes the app preference without replacing the report body.
- **Focused tests:** `Telegram-BOT/Tests/SMS-Once-Nightly-Test.php` and the nightly callback section of `Telegram-BOT/Tests/Admin-Structure-Test.php`.
- **Status:** PHP-WASM passed (73 assertions in the nightly test and 1,801 in the menu/routing test); native PHP 8.3/8.5 CI passed.

## 7. App notifications preserve and display multiline text
- **Accept when:** the full multiline body survives API parsing, model serialization, local storage/round-trip, and expanded notification UI; the collapsed preview remains available.
- **Focused tests:** `Android/test/android_contract_and_widgets_test.dart` and `Windows/test/ui_contract_test.dart`.
- **Status:** Android and Windows Flutter test jobs passed in CI. Device notification rendering still needs confirmation.

## 8. CAPTCHA remains a manual, accessible challenge
- **Accept when:** supported CAPTCHA challenge hosts are not TLS-intercepted or classified as ads; the user can solve the challenge normally. No solver or bypass is permitted.
- **Focused tests:** the CAPTCHA-host cases in `Android/test/https_ad_filter_test.dart` and `Windows/test/https_ad_filter_test.dart`.
- **Status:** Android/Windows Flutter tests passed in CI. No CAPTCHA bypass/solver was implemented or run; challenge completion on an actual device remains a manual check.

## 9. HTML report is readable in Telegram mobile
- **Accept when:** the HTML export has responsive breakpoints and narrow-screen cards/labels, without requiring desktop-width scrolling; links and report data remain legible in Telegram’s mobile viewer.
- **Focused test:** `Telegram-BOT/Tests/App-Monitor-Split-And-HTML-Test.php` (responsive CSS and stacked-card structure assertions).
- **Status:** PHP-WASM passed (30 assertions) and native PHP CI passed. Actual rendering in Telegram on a phone remains a manual acceptance check.

## 10. Updates are discovered and applied safely
- **Accept when:** the app checks for updates automatically, validates the release/asset, presents the correct update path, and does not install without required OS/user authorization; Windows uses its elevated installer path and Android hands installation to the system when permission is needed.
- **Focused tests:** `Android/test/models_and_device_test.dart`, `Android/test/android_contract_and_widgets_test.dart`, `Windows/test/update_controller_auto_check_test.dart`, `Windows/test/connect_feedback_test.dart`, and `Windows/test/login_and_shutdown_test.dart` (installer Mark-of-the-Web preservation).
- **Status:** Earlier Android/Windows Flutter jobs passed on their then-current revisions. The Android updater now accepts only an exact ABI match or an explicitly marked universal APK; otherwise it reports no compatible release. Windows preserves `Zone.Identifier` so SmartScreen can evaluate downloaded installers. The new Android/Windows regression tests and native builds still need CI; actual package installation and OS permission flows on devices remain unverified.

## 11. Shared LAN/Local profile name is exactly `Umbrella LAN`
- **Accept when:** Android and Windows use the exact name `Umbrella LAN` for LAN and local sharing; the standard `socks://` share URI carries the encoded `#Umbrella%20LAN` fragment and the QR payload carries the matching title. The naming applies to Umbrella's generated share output, not just a Hiddify-only title.
- **Focused tests:** `Android/test/android_contract_and_widgets_test.dart` and `Windows/test/release_v1039_test.dart`.
- **Status:** Android and Windows Flutter analyze/tests passed on commit `3fcd1e4` (runs `47057772177` and `47057772134`); assertions verify the generic SOCKS URI fragment and QR title are `Umbrella LAN`.

## Verification record and remaining limits
- CI for commit `3fcd1e4` passed: Android analyze + full Flutter tests + APK build (`Android APK build`, run `47057772177`); Windows Flutter analyze + tests + Windows app/core/installer build, PHP 8.3 and 8.5 lint/test suites, and MySQL integration (`Windows installer draft`, run `47057772134`). The initial CI run identified stale QR/name and time-dependent test expectations; these were corrected before the passing run. `[skip-draft]` prevented release publication.
- PHP-WASM syntax lint passed for all 93 PHP files. Focused PHP-WASM suites passed: the configured runner (`11/11`), `Daily-Once-Notifications-Test.php` (28 checks), and `SMS-Once-Nightly-Test.php` (73 assertions).
- Attempting all 51 PHP test files under PHP-WASM produced runtime-specific limitations: it reports `PHP_INT_SIZE=4` and `PHP_SAPI=embed`, so tests depending on 64-bit Telegram IDs or CLI SAPI cannot be certified there; the fork-based UTF-8 test also cannot run in WASM. The native PHP 8.3/8.5 CI suites passed.
- No live panel mutation, external SMS send, real-device update/install, Telegram-mobile HTML render, or CAPTCHA challenge was performed.
