#!/usr/bin/env bash
# Thử tạo máy chủ ARM miễn phí (Always Free) trên Oracle Cloud.
# Chạy trên GitHub Actions: mỗi lần chạy thử tối đa MAX_ATTEMPTS lần, cách nhau INTERVAL giây.
# Báo Telegram sau mỗi lần chạy: thành công, vẫn hết chỗ, hoặc gặp lỗi.
set -u

DISPLAY_NAME="${DISPLAY_NAME:-vm-a1}"
OCPUS="${OCPUS:-2}"
MEMORY_GB="${MEMORY_GB:-12}"
BOOT_GB="${BOOT_GB:-200}"
MAX_ATTEMPTS="${MAX_ATTEMPTS:-4}"
INTERVAL="${INTERVAL:-60}"
SSH_KEY_FILE="${SSH_KEY_FILE:-$HOME/.ssh/oci_vps.pub}"
COMPARTMENT_ID="${OCI_TENANCY:?Thiếu secret OCI_TENANCY_OCID}"
OUT_FILE="${GITHUB_OUTPUT:-/dev/null}"

# Ẩn thông tin nhạy cảm khỏi log (repo public ai cũng xem được log)
mask() { [[ -n "${1:-}" && "${1:-}" != "null" ]] && echo "::add-mask::$1"; return 0; }
mask "$COMPARTMENT_ID"

# Gửi tin nhắn Telegram (nếu đã cài secret TELEGRAM_BOT_TOKEN và TELEGRAM_CHAT_ID)
tg() {
  [[ -n "${TELEGRAM_BOT_TOKEN:-}" && -n "${TELEGRAM_CHAT_ID:-}" ]] || return 0
  curl -sS -m 20 -o /dev/null "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
    --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" --data-urlencode "text=$1" \
    || echo "(Không gửi được tin Telegram)"
}

# status: created | waiting | error
finish() { echo "status=$1" >> "$OUT_FILE"; exit "${2:-0}"; }
fail() { echo "❌ $1"; tg "❌ Oracle A1: $1
Workflow đã tạm dừng. Sửa xong, vào tab Actions → \"Tạo máy Oracle A1\" → Enable workflow."; finish error 1; }

HOME_REGION=$(oci iam region-subscription list --tenancy-id "$COMPARTMENT_ID" \
  --query 'data[?"is-home-region"] | [0]."region-name"' --raw-output) \
  || fail "Không gọi được Oracle API - kiểm tra lại các secret OCI_*"
[[ -n "$HOME_REGION" ]] || fail "Không xác định được home region"
export OCI_CLI_REGION="$HOME_REGION"
echo "Home region : $HOME_REGION"

[[ -s "$SSH_KEY_FILE" ]] || fail "Thiếu secret SSH_PUBLIC_KEY"
# Làm sạch key: bỏ ký tự xuống dòng Windows, dấu ngoặc, khoảng trắng thừa; lấy dòng ssh-... đầu tiên
CLEAN_KEY=$(tr -d '\r"'"'"'' < "$SSH_KEY_FILE" | sed 's/^[[:space:]]*//' \
  | grep -m1 -E '^(ssh-(ed25519|rsa)|ecdsa-sha2-nistp(256|384|521)) AAAA[0-9A-Za-z+/=]+' || true)
if [[ -z "$CLEAN_KEY" ]]; then
  grep -q "PRIVATE KEY" "$SSH_KEY_FILE" \
    && fail "Secret SSH_PUBLIC_KEY đang chứa CHÌA KHOÁ RIÊNG. Hãy dán dòng trong file ocracle_vps.pub (bắt đầu bằng ssh-ed25519 AAAA...)" \
    || fail "Secret SSH_PUBLIC_KEY sai định dạng. Phải là 1 dòng bắt đầu bằng ssh-ed25519 AAAA... (lấy bằng lệnh: Get-Content \"\$HOME\\.ssh\\ocracle_vps.pub\")"
fi
printf '%s\n' "$CLEAN_KEY" > "$SSH_KEY_FILE"
echo "SSH key     : ${CLEAN_KEY%% *} (hợp lệ)"

EXISTING=$(oci compute instance list --compartment-id "$COMPARTMENT_ID" --display-name "$DISPLAY_NAME" \
  --query 'data[?"lifecycle-state"!=`TERMINATED`] | [0].id' --raw-output 2>/dev/null)
if [[ "$EXISTING" == ocid1.instance* ]]; then
  echo "✅ Máy $DISPLAY_NAME đã tồn tại, không tạo thêm"
  tg "ℹ️ Oracle A1: máy $DISPLAY_NAME đã có sẵn, workflow tự tắt."
  finish created
fi

SUBNET_ID=$(oci network subnet list --compartment-id "$COMPARTMENT_ID" \
  --query 'data[?"prohibit-public-ip-on-vnic"==`false`] | [0].id' --raw-output)
mask "$SUBNET_ID"
[[ "$SUBNET_ID" == ocid1.subnet* ]] || fail "Chưa có mạng public - làm lại Bước 2 trong hướng dẫn"

AD=$(oci iam availability-domain list --compartment-id "$COMPARTMENT_ID" \
  --query 'data[0].name' --raw-output)
IMAGE_ID=$(oci compute image list --compartment-id "$COMPARTMENT_ID" \
  --operating-system "Canonical Ubuntu" --operating-system-version "24.04" \
  --shape "VM.Standard.A1.Flex" --sort-by TIMECREATED --sort-order DESC \
  --query 'data[0].id' --raw-output)
[[ -n "$AD" && -n "$IMAGE_ID" ]] || fail "Không lấy được thông tin hệ điều hành"
echo "Cấu hình    : $OCPUS CPU / $MEMORY_GB GB RAM / $BOOT_GB GB ổ cứng"

for attempt in $(seq 1 "$MAX_ATTEMPTS"); do
  echo "[$(date '+%F %T')] Lần thử #$attempt/$MAX_ATTEMPTS ..."

  out=$(oci compute instance launch \
    --compartment-id "$COMPARTMENT_ID" \
    --availability-domain "$AD" \
    --shape "VM.Standard.A1.Flex" \
    --shape-config "{\"ocpus\": $OCPUS, \"memoryInGBs\": $MEMORY_GB}" \
    --subnet-id "$SUBNET_ID" \
    --assign-public-ip true \
    --image-id "$IMAGE_ID" \
    --boot-volume-size-in-gbs "$BOOT_GB" \
    --display-name "$DISPLAY_NAME" \
    --ssh-authorized-keys-file "$SSH_KEY_FILE" 2>&1)

  if echo "$out" | grep -q '"lifecycle-state"'; then
    echo "✅ Đã tạo máy chủ $DISPLAY_NAME! Đang đợi máy khởi động..."
    INSTANCE_ID=$(echo "$out" | jq -r '.data.id')
    mask "$INSTANCE_ID"
    oci compute instance get --instance-id "$INSTANCE_ID" --wait-for-state RUNNING \
      --max-wait-seconds 600 >/dev/null 2>&1
    PUBLIC_IP=$(oci compute instance list-vnics --instance-id "$INSTANCE_ID" \
                 --query 'data[0]."public-ip"' --raw-output 2>/dev/null)
    mask "$PUBLIC_IP"
    echo "   IP đã được gửi qua Telegram (ẩn trong log). Cũng xem được ở Compute → Instances."
    tg "✅ Oracle A1: đã tạo máy $DISPLAY_NAME ($OCPUS CPU / $MEMORY_GB GB RAM) sau lần thử #$attempt.
🌐 IP: ${PUBLIC_IP:-chưa có, xem trong Oracle Cloud}
Kết nối: ssh -i \"\$HOME\\.ssh\\ocracle_vps\" ubuntu@${PUBLIC_IP:-IP}
Workflow đã tự tắt."
    finish created
  elif echo "$out" | grep -qi "capacity"; then
    echo "   Oracle đang hết chỗ"
    [[ "$attempt" -eq "$MAX_ATTEMPTS" ]] && tg "⏳ Oracle A1: $(TZ=Asia/Ho_Chi_Minh date '+%H:%M %d/%m') vẫn hết chỗ ($OCPUS CPU / $MEMORY_GB GB). Sẽ tự thử lại sau khoảng 1 giờ."
  elif echo "$out" | grep -qi "TooManyRequests"; then
    echo "   Thử quá nhiều lần, để lần chạy sau"
    tg "⏳ Oracle A1: Oracle báo gọi quá nhiều lần, sẽ thử lại ở lần chạy sau."
    finish waiting
  elif echo "$out" | grep -qE '"status": 5[0-9][0-9]|timed out|RequestException|ConnectionError'; then
    echo "   Lỗi tạm thời từ Oracle/mạng, để lần chạy sau"
    tg "⏳ Oracle A1: lỗi tạm thời từ Oracle/mạng, sẽ thử lại ở lần chạy sau."
    finish waiting
  else
    detail=$(echo "$out" | grep -E '"(code|message)"' | sed 's/^ *//' | head -n 2)
    echo "$detail"
    fail "Gặp lỗi khác khi tạo máy:
${detail:-$(echo "$out" | tail -n 3)}"
  fi

  [[ "$attempt" -lt "$MAX_ATTEMPTS" ]] && sleep "$INTERVAL"
done

echo "Chưa có chỗ, lần chạy kế tiếp sẽ thử tiếp."
finish waiting
