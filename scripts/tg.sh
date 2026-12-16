#!/usr/bin/env bash
# Gửi tin nhắn Telegram dạng HTML. Dùng:  source scripts/tg.sh  rồi  tg_send "<b>...</b>"
# Hoặc chạy trực tiếp:  bash scripts/tg.sh "<b>...</b>"
# Cần biến môi trường TELEGRAM_BOT_TOKEN, TELEGRAM_CHAT_ID (không có thì bỏ qua, không báo lỗi).

# Thoát ký tự đặc biệt của HTML (dùng cho nội dung lỗi, tên máy...)
esc() { local s="${1-}"; s=${s//&/&amp;}; s=${s//</&lt;}; s=${s//>/&gt;}; printf '%s' "$s"; }

# Giờ Việt Nam
now_vn() { TZ=Asia/Ho_Chi_Minh date '+%H:%M %d/%m/%Y'; }

LINE="━━━━━━━━━━━━━━━━"

tg_send() {
  [[ -n "${TELEGRAM_BOT_TOKEN:-}" && -n "${TELEGRAM_CHAT_ID:-}" ]] || return 0
  local text="$1"
  if [[ -n "${GITHUB_RUN_ID:-}" ]]; then
    local url="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
    text+=$'\n'"🔗 <a href=\"${url}\">Xem log lần chạy #${GITHUB_RUN_NUMBER:-?}</a>"
  fi
  local resp
  resp=$(curl -sS -m 20 "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
    --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" \
    --data-urlencode "parse_mode=HTML" \
    --data-urlencode "disable_web_page_preview=true" \
    --data-urlencode "text=${text}" 2>&1)
  if ! grep -q '"ok":true' <<<"$resp"; then
    echo "(Không gửi được tin Telegram: $(grep -o '"description":"[^"]*"' <<<"$resp" || echo "$resp"))"
  fi
  return 0
}

# Chạy trực tiếp: gửi tham số đầu tiên
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  tg_send "${1:?Thiếu nội dung tin nhắn}"
fi
