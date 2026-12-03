# Umbrella VPN — 11 Product Acceptance Checks

This matrix keeps each product request independently testable. Passing the PHP-WASM suite is evidence only for the PHP scenarios listed below; it does not substitute for Flutter tests, device checks, or live panel/Telegram integration.

## 1. Last-connected time is accurate
- **Accept when:** timezone-less panel timestamps are interpreted as Asia/Tehran; explicit `Z`/UTC offsets preserve their instant; zero/invalid timestamps show as unknown; display uses Tehran-local date/time; “online” is shown only within the existing ±5-minute window.
- **Focused test:** `Telegram-BOT/Tests/Telegram-Id-Username-And-Active-Html-Test.php` (timestamp parser and `AdminFlow::processUpdatePair` display assertions).
- **Status:** PHP-WASM passed (52 assertions). Live panel timezone contract remains an integration check.

## 2. Idle notices offer four delivery methods
- **Accept when:** an admin can choose Telegram, SMS, app notification, or all; the preview shows the selected method; confirmation sends only through selected channels; blocked status is rechecked before each send; selected mode and preview state are cleared after sending.
- **Focused test:** `Telegram-BOT/Tests/Admin-Structure-Test.php` (idle menu, routing, blocked-user recheck, and per-channel guards).
- **Status:** PHP-WASM passed (1,801 assertions). Provider delivery is not exercised by the in-memory test.

## 3. Subscription notices are automatic and deduplicated
- **Accept when:** configured expiry warnings and expiry/quota-exhaustion events reach the supported app, Telegram, and SMS channels, respect blocked/disabled-account rules, and are not duplicated for the same event.
- **Focused tests:** `Telegram-BOT/Tests/Expiry-Warnings-Test.php` and `Telegram-BOT/Tests/Daily-Once-Notifications-Test.php`.
- **Status:** PHP-WASM passed; the additional daily-once suite passed (28 checks), including the exhausted-quota SMS path. Real SMS-provider delivery remains outside the test environment.

## 4. Ads are blocked without breaking official sites
- **Accept when:** known ad/tracker hosts are blocked while normal official Google properties and APIs are not classified as ad hosts; ordinary HTTPS browsing continues to work.
- **Focused tests:** `Android/test/security_announcement_and_routing_test.dart`, `Android/test/https_ad_filter_test.dart`, `Windows/test/content_control_and_settings_audit_test.dart`, and `Windows/test/https_ad_filter_test.dart`.
- **Status:** tests are present but were not run here (Flutter/Dart unavailable). Opening official sites on real devices remains a manual acceptance check.

## 5. Deletion and account state stay synchronized
- **Accept when:** a panel deletion/revocation or blocked-account change prevents future app sessions, invalidates affected sessions/devices, is reflected by the bot and app, and cannot be undone by an ordinary activation action.
- **Focused tests:** `Telegram-BOT/Tests/App-Account-Revocation-Test.php`, `Telegram-BOT/Tests/App-Blocked-Session-Guard-Test.php`, and `Telegram-BOT/Tests/Panel-Bot-Windows-Sync-Test.php`; app routing coverage is in the Android/Windows security-routing tests.
- **Status:** the PHP-WASM tests passed (including 21 blocked-session checks and 30 panel/bot sync checks). Full live panel → bot → Android/Windows propagation remains an integration check; sync changes must continue to follow the reviewed Watashi OpenAPI v2.2.0 contract.

## 6. Nightly report has an on/off control in the message
- **Accept when:** each Telegram nightly report contains a callback button; pressing it toggles the preference, updates the same message’s button label, and synchronizes the app preference without replacing the report body.
- **Focused tests:** `Telegram-BOT/Tests/SMS-Once-Nightly-Test.php` and the nightly callback section of `Telegram-BOT/Tests/Admin-Structure-Test.php`.
- **Status:** PHP-WASM passed (73 assertions in the nightly test and 1,801 in the menu/routing test).

## 7. App notifications preserve and display multiline text
- **Accept when:** the full multiline body survives API parsing, model serialization, local storage/round-trip, and expanded notification UI; the collapsed preview remains available.
- **Focused tests:** `Android/test/android_contract_and_widgets_test.dart` and `Windows/test/ui_contract_test.dart`.
- **Status:** tests are present but were not run here (Flutter/Dart unavailable); device rendering still needs confirmation.

## 8. CAPTCHA remains a manual, accessible challenge
- **Accept when:** supported CAPTCHA challenge hosts are not TLS-intercepted or classified as ads; the user can solve the challenge normally. No solver or bypass is permitted.
- **Focused tests:** the CAPTCHA-host cases in `Android/test/https_ad_filter_test.dart` and `Windows/test/https_ad_filter_test.dart`.
- **Status:** tests are present but were not run here (Flutter/Dart unavailable). No CAPTCHA bypass/solver was implemented or run; challenge completion on devices remains a manual check.

## 9. HTML report is readable in Telegram mobile
- **Accept when:** the HTML export has responsive breakpoints and narrow-screen cards/labels, without requiring desktop-width scrolling; links and report data remain legible in Telegram’s mobile viewer.
- **Focused test:** `Telegram-BOT/Tests/App-Monitor-Split-And-HTML-Test.php` (responsive CSS and stacked-card structure assertions).
- **Status:** PHP-WASM passed (30 assertions). Actual rendering in Telegram on a phone remains a manual acceptance check.

## 10. Updates are discovered and applied safely
- **Accept when:** the app checks for updates automatically, validates the release/asset, presents the correct update path, and does not install without required OS/user authorization; Windows uses its elevated installer path and Android hands installation to the system when permission is needed.
- **Focused tests:** `Android/test/models_and_device_test.dart`, `Android/test/android_contract_and_widgets_test.dart`, `Windows/test/update_controller_auto_check_test.dart`, and `Windows/test/connect_feedback_test.dart`.
- **Status:** tests are present but were not run here (Flutter/Dart unavailable). Actual Windows elevation and Android package-install confirmation require platform-device checks.

## 11. Shared LAN/Local profile name is exactly `Umbrella`
- **Accept when:** Android and Windows use the exact name `Umbrella` in generated share links and QR titles, while generated credentials retain the expected format.
- **Focused tests:** `Android/test/android_contract_and_widgets_test.dart` and `Windows/test/release_v1039_test.dart`.
- **Status:** tests are present but were not run here (Flutter/Dart unavailable).

## Verification limits for this workspace
- PHP-WASM syntax lint passed for all 93 PHP files. The focused suites passed: the configured 11-test runner (`11/11`), `Daily-Once-Notifications-Test.php` (`28` checks), and `SMS-Once-Nightly-Test.php` (`73` assertions). These are PHP-side checks only.
- I also attempted all 51 PHP files matching the CI `*-Test.php` glob, each in an isolated PHP-WASM process. 48 returned exit code zero; three cannot be considered green under this runtime, and one of the zero-exit tests printed an internal failure. The runtime reports `PHP_INT_SIZE=4` and `PHP_SAPI=embed`: `Admin-Bulk-User-Sync-Test.php` and `Version-Update-Announcement-Test.php` depend on 64-bit Telegram IDs, `Moderation-Operator-Logging-Test.php` requires CLI SAPI, and `UTF8-Mojibake-Test.php` needs process forking (`proc_open`/fork is unavailable). `Bot-Fixes-Regression-Test.php` had a stale source assertion after the timestamp fix; that assertion was updated and the test now passes (70 assertions).
- I attempted `flutter analyze` and `flutter test` in both `Android/` and `Windows/`; all four invocations returned `flutter: command not found` (exit 127). A filesystem search found no Flutter/Dart executable, so those tests/analyzers remain unverified here.
- No live panel mutation, external SMS send, real-device update/install, Telegram-mobile HTML render, or CAPTCHA solving/bypass was performed. The GitHub Actions workflows use the remote branch revision, not these uncommitted workspace edits, so they were not presented as validation of this patch.
