#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
Env_File=".env"
declare -A Values=()
if [ -f "$Env_File" ]; then
  while IFS='=' read -r Key Value || [ -n "$Key" ]; do
    case "$Key" in ''|'#'*) continue ;; esac
    Value="${Value%$'\r'}"
    case "$Value" in
      \'*\') Value="${Value:1:-1}"; Value="${Value//\'\\\'\'/\'}" ;;
      \"*\") Value="${Value:1:-1}" ;;
    esac
    Values["$Key"]="$Value"
  done < "$Env_File"
fi
ask() {
  local Key="$1" Label="$2" Default="${3:-}" Secret="${4:-}" Current Input
  Current="${!Key:-${Values[$Key]:-$Default}}"
  if [ -n "${!Key:-}" ]; then
    Values["$Key"]="$Current"
    return
  fi
  if [ "$Secret" = "secret" ]; then
    if [ -n "$Current" ]; then
      printf '%s [مقدار فعلی حفظ می‌شود]: ' "$Label"
    else
      printf '%s: ' "$Label"
    fi
    IFS= read -r -s Input || Input=""
    printf '\n'
  elif [ -n "$Current" ]; then
    printf '%s [%s]: ' "$Label" "$Current"
    IFS= read -r Input || Input=""
  else
    printf '%s: ' "$Label"
    IFS= read -r Input || Input=""
  fi
  Values["$Key"]="${Input:-$Current}"
}
generate_secret() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 32
  else
    head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n'
    printf '\n'
  fi
}
echo "تنظیم Umbrella Telegram-BOT — برای حفظ مقدار فعلی Enter بزنید."
ask BOT_TOKEN "توکن ربات تلگرام (BOT_TOKEN)" "" secret
ask BOT_USERNAME "نام کاربری ربات بدون @ (BOT_USERNAME)"
ask BOT_WEBHOOK_URL "آدرس وب‌هوک (BOT_WEBHOOK_URL)" "https://armin-soft.ir/Tools/Telegram-BOT/Umbrella-VPN/index.php"
ask WEBHOOK_SECRET "رمز وب‌هوک؛ خالی = ساخت خودکار (WEBHOOK_SECRET)" "" secret
ask ADMIN_USER_ID "آیدی عددی ادمین (ADMIN_USER_ID)"
ask ADMIN_FULL_NAME "نام کامل ادمین (ADMIN_FULL_NAME)"
ask DB_HOST "هاست دیتابیس (DB_HOST)" "localhost"
ask DB_PORT "پورت دیتابیس (DB_PORT)" "3306"
ask DB_NAME "نام دیتابیس (DB_NAME)"
ask DB_USER "کاربر دیتابیس (DB_USER)"
ask DB_PASSWORD "رمز دیتابیس (DB_PASSWORD)" "" secret
ask UMBRELLA_BASE_URL "آدرس پایه پنل واتاشی (UMBRELLA_BASE_URL)"
ask UMBRELLA_API_KEY "کلید API پنل (UMBRELLA_API_KEY)" "" secret
ask SUBSCRIPTION_LINK_BASE "آدرس پایه لینک اشتراک (SUBSCRIPTION_LINK_BASE)"
ask APP_GATEWAY_SECRET "رمز گیت‌وی اپ؛ خالی = ساخت خودکار (APP_GATEWAY_SECRET)" "" secret
ask CHANNEL_URL "لینک کانال (CHANNEL_URL)" "https://t.me/UmbrellaVPN_Channel"
ask TELEGRAM_CHANNEL_ID "آیدی عددی کانال (TELEGRAM_CHANNEL_ID)"
ask CHANNEL_GRACE_SECONDS "مهلت خروج از کانال به ثانیه (CHANNEL_GRACE_SECONDS)" "300"
ask SUPPORT_URL "لینک پشتیبانی (SUPPORT_URL)"
ask ZARINPAL_MERCHANT_ID "مرچنت زرین‌پال (ZARINPAL_MERCHANT_ID)" "" secret
ask ZARINPAL_MODE "حالت زرین‌پال production/sandbox (ZARINPAL_MODE)" "production"
ask PAYMENT_CALLBACK_URL "آدرس بازگشت پرداخت (PAYMENT_CALLBACK_URL)"
ask IPPANEL_API_BASE_URL "آدرس API پیامک (IPPANEL_API_BASE_URL)" "https://edge.ippanel.com/v1/api/send"
ask IPPANEL_API_KEY "کلید API پیامک (IPPANEL_API_KEY)" "" secret
ask IPPANEL_SENDER "شماره فرستنده پیامک (IPPANEL_SENDER)"
ask IPPANEL_OTP_SENDER "شماره فرستنده کد تأیید (IPPANEL_OTP_SENDER)"
ask IPPANEL_OTP_PATTERN "کد پترن پیامک تأیید (IPPANEL_OTP_PATTERN)"
ask PLAN_PRICE_1 "قیمت پلن ۱ ماهه تومان (PLAN_PRICE_1)"
ask PLAN_PRICE_2 "قیمت پلن ۲ ماهه تومان (PLAN_PRICE_2)"
ask PLAN_PRICE_3 "قیمت پلن ۳ ماهه تومان (PLAN_PRICE_3)"
ask PLAN_PRICE_6 "قیمت پلن ۶ ماهه تومان (PLAN_PRICE_6)"
ask PLAN_PRICE_12 "قیمت پلن ۱۲ ماهه تومان (PLAN_PRICE_12)"
ask CUSTOM_MIN_DAYS "حداقل روزهای پلن سفارشی (CUSTOM_MIN_DAYS)" "1"
ask CUSTOM_MAX_DAYS "حداکثر روزهای پلن سفارشی (CUSTOM_MAX_DAYS)" "365"
ask CUSTOM_MIN_GB "حداقل گیگ پلن سفارشی (CUSTOM_MIN_GB)" "1"
ask CUSTOM_MAX_GB "حداکثر گیگ پلن سفارشی (CUSTOM_MAX_GB)" "1000"
ask APP_OTP_MAX_HOURLY "سقف ساعتی کد تأیید اپ (APP_OTP_MAX_HOURLY)" "500"
ask APP_SIGNIN_TTL "اعتبار ورود اپ به ثانیه (APP_SIGNIN_TTL)" "300"
ask APP_OTP_COOLDOWN "فاصله کد تأیید به ثانیه (APP_OTP_COOLDOWN)" "120"
ask DATE_TIME_API_URL "آدرس API تاریخ (DATE_TIME_API_URL)" "https://api.armin-soft.ir/Date-Time/"
ask DATE_TIME_API_LICENSE "لایسنس API تاریخ (DATE_TIME_API_LICENSE)" "" secret
ask ROBOT_VERSION "نسخه ربات (ROBOT_VERSION)"
ask SHOW_EMERGENCY_CONFIG "نمایش کانفیگ اضطراری true/false (SHOW_EMERGENCY_CONFIG)" "false"
[ -n "${Values[WEBHOOK_SECRET]:-}" ] || Values[WEBHOOK_SECRET]="$(generate_secret)"
[ -n "${Values[APP_GATEWAY_SECRET]:-}" ] || Values[APP_GATEWAY_SECRET]="$(generate_secret)"
Missing=""
for Key in BOT_TOKEN ADMIN_USER_ID DB_HOST DB_NAME DB_USER DB_PASSWORD; do
  [ -n "${Values[$Key]:-}" ] || Missing="$Missing $Key"
done
if [ -n "$Missing" ]; then
  echo "خطا: این مقادیر لازم خالی هستند:$Missing" >&2
  echo "فایل .env نوشته نشد." >&2
  exit 1
fi
Tmp_File="$(mktemp .env.tmp.XXXXXX)"
trap 'rm -f "$Tmp_File"' EXIT
chmod 600 "$Tmp_File"
for Key in BOT_TOKEN BOT_USERNAME BOT_WEBHOOK_URL WEBHOOK_SECRET ADMIN_USER_ID ADMIN_FULL_NAME DB_HOST DB_PORT DB_NAME DB_USER DB_PASSWORD UMBRELLA_BASE_URL UMBRELLA_API_KEY SUBSCRIPTION_LINK_BASE APP_GATEWAY_SECRET CHANNEL_URL TELEGRAM_CHANNEL_ID CHANNEL_GRACE_SECONDS SUPPORT_URL ZARINPAL_MERCHANT_ID ZARINPAL_MODE PAYMENT_CALLBACK_URL IPPANEL_API_BASE_URL IPPANEL_API_KEY IPPANEL_SENDER IPPANEL_OTP_SENDER IPPANEL_OTP_PATTERN PLAN_PRICE_1 PLAN_PRICE_2 PLAN_PRICE_3 PLAN_PRICE_6 PLAN_PRICE_12 CUSTOM_MIN_DAYS CUSTOM_MAX_DAYS CUSTOM_MIN_GB CUSTOM_MAX_GB APP_OTP_MAX_HOURLY APP_SIGNIN_TTL APP_OTP_COOLDOWN DATE_TIME_API_URL DATE_TIME_API_LICENSE ROBOT_VERSION SHOW_EMERGENCY_CONFIG; do
  Value="${Values[$Key]:-}"
  Value="${Value//\'/\'\\\'\'}"
  printf "%s='%s'\n" "$Key" "$Value" >> "$Tmp_File"
done
mv "$Tmp_File" "$Env_File"
trap - EXIT
chmod 600 "$Env_File"
echo "فایل .env با دسترسی 600 نوشته شد."
if command -v php >/dev/null 2>&1; then
  php -r 'if (PHP_VERSION_ID < 80500) { fwrite(STDERR, "هشدار: PHP ".PHP_VERSION." است؛ این پروژه PHP 8.5 یا بالاتر می‌خواهد.\n"); } foreach (["curl","json","mbstring","openssl","pdo","pdo_mysql"] as $e) { if (!extension_loaded($e)) fwrite(STDERR, "هشدار: افزونه PHP گمشده: $e\n"); }'
else
  echo "هشدار: php پیدا نشد؛ نسخه PHP 8.5+ و افزونه‌های curl/json/mbstring/openssl/pdo_mysql لازم است." >&2
fi
