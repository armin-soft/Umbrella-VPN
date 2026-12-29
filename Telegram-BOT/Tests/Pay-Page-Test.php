<?php
declare(strict_types=1);

$source = file_get_contents(__DIR__ . '/../Pay.php');
if (!is_string($source)) {
    throw new RuntimeException('Pay.php could not be read');
}

$checks = 0;
function checkPayPage(bool $condition, string $message): void {
    global $checks;
    $checks++;
    if (!$condition) {
        throw new RuntimeException($message);
    }
}

checkPayPage(str_contains($source, 'color-scheme:dark;--bg:#07080B;--surface:#12141B;--surface-high:#1A1D26;--border:#272B37;--text:#F3F5F9;--muted:#9AA2B4'), 'payment page uses the app dark palette');
checkPayPage(str_contains($source, '@media(prefers-color-scheme:light){:root{color-scheme:light;--bg:#F5F6FA;--surface:#FFFFFF;'), 'payment page follows the system light palette');
checkPayPage(str_contains($source, '--border:#E1E5EF;--text:#10131C;--muted:#5B6478;--primary:#D21027'), 'payment light tokens match the app');
checkPayPage(str_contains($source, '.cta{position:relative;display:flex;') && str_contains($source, 'min-height:56px') && str_contains($source, '.back{display:inline-flex;') && str_contains($source, 'min-height:48px'), 'payment touch targets are at least 48px');
checkPayPage(!str_contains($source, 'style="'), 'payment page has no inline styles');
checkPayPage(str_contains($source, '--primary:#E11D2E'), 'payment accent matches Umbrella red');
checkPayPage(str_contains($source, '--primary-deep:#8E0E1B'), 'payment gradient matches Umbrella deep red');
checkPayPage(!str_contains($source, 'cdn.jsdelivr.net'), 'payment page has no third-party font dependency');
checkPayPage(str_contains($source, "src:url('Resources/Fonts/Vazirmatn-Regular.ttf')"), 'payment page loads the local Persian font');
checkPayPage(str_contains($source, 'src="Logo.png"') && is_file(__DIR__ . '/../Logo.png'), 'payment page uses the real Umbrella logo');
foreach (['Vazirmatn-Regular.ttf', 'Vazirmatn-Bold.ttf', 'Vazirmatn-ExtraBold.ttf', 'OFL.txt'] as $fontAsset) {
    checkPayPage(is_file(__DIR__ . '/../Resources/Fonts/' . $fontAsset), 'local font asset exists: ' . $fontAsset);
}
checkPayPage(str_contains($source, 'prefers-reduced-motion:reduce'), 'payment animations respect reduced motion');
checkPayPage(str_contains($source, 'location.replace'), 'automatic checkout redirect remains in place');
checkPayPage(str_contains($source, 'Zarinpal::validAuthority($Authority)'), 'payment authority validation remains in place');
checkPayPage(str_contains($source, 'Zarinpal::startPayUrl($Authority)'), 'validated orders still use the provider redirect');
checkPayPage(str_contains($source, 'X-Robots-Tag'), 'payment page remains hidden from search indexing');
checkPayPage(str_contains($source, 'Cache-Control: no-store'), 'payment page remains non-cacheable');
checkPayPage(str_contains($source, 'aria-label="مراحل پرداخت"'), 'payment progress has an accessible label');

echo "pay_page_test: {$checks} checks passed\n";
