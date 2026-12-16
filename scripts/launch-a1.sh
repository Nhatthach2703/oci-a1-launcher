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
INTERVAL="${INTERVAL:-90}"
BACKOFF_429="${BACKOFF_429:-600}"   # bị Oracle báo Too Many Requests thì nghỉ bao nhiêu giây
RUN_EVERY_MIN="${RUN_EVERY_MIN:-60}"            # workflow chạy mỗi bao nhiêu phút (khớp với cron)
WAITING_NOTIFY_EVERY_MIN="${WAITING_NOTIFY_EVERY_MIN:-60}"  # tin "chưa có máy" gửi mỗi bao nhiêu phút (0 = mỗi lần chạy)
SSH_KEY_FILE="${SSH_KEY_FILE:-$HOME/.ssh/oci_vps.pub}"
COMPARTMENT_ID="${OCI_TENANCY:?Thiếu secret OCI_TENANCY_OCID}"
OUT_FILE="${GITHUB_OUTPUT:-/dev/null}"

# shellcheck source=tg.sh
source "$(dirname "$0")/tg.sh"

# Ẩn thông tin nhạy cảm khỏi log
mask() { [[ -n "${1:-}" && "${1:-}" != "null" ]] && echo "::add-mask::$1"; return 0; }
mask "$COMPARTMENT_ID"

SPEC="${OCPUS} CPU · ${MEMORY_GB} GB RAM · ${BOOT_GB} GB"

next_run() {
  local pause="${1:-0}"
  if (( pause > 0 )); then echo "khoảng $(( pause / 60 + RUN_EVERY_MIN )) phút nữa (tạm nghỉ để Oracle bớt chặn)"; return; fi
  if (( RUN_EVERY_MIN >= 60 )); then echo "khoảng $(( RUN_EVERY_MIN / 60 )) giờ nữa"
  else echo "khoảng ${RUN_EVERY_MIN} phút nữa (liên tục)"; fi
}

# Có nên gửi tin "chưa có máy" lần này không (tránh spam khi chạy dày)
should_notify_waiting() {
  (( WAITING_NOTIFY_EVERY_MIN <= RUN_EVERY_MIN )) && return 0
  local m=$(( 10#$(date +%H) * 60 + 10#$(date +%M) ))
  (( m % WAITING_NOTIFY_EVERY_MIN < RUN_EVERY_MIN ))
}

# status: created | waiting | error
finish() { echo "status=$1" >> "$OUT_FILE"; exit "${2:-0}"; }

# fail "<lỗi>" "<cách sửa>"
fail() {
  echo "❌ $1"
  tg_send "❌ <b>LỖI – ĐÃ TẠM DỪNG</b>
${LINE}
📝 <b>Lỗi:</b> $(esc "$1")
🛠 <b>Cách sửa:</b> $(esc "${2:-Xem log để biết chi tiết.}")
${LINE}
▶️ Sửa xong: <i>Actions → Tạo máy Oracle A1 → Enable workflow</i>"
  finish error 1
}

# waiting "<lý do>" [số giây tạm nghỉ trước khi kết thúc]
waiting() {
  local pause="${2:-0}"
  echo "   $1"
  if ! should_notify_waiting; then
    echo "   (Không nhắn Telegram lần này, chỉ nhắn khoảng mỗi ${WAITING_NOTIFY_EVERY_MIN} phút)"
  else
  tg_send "⏳ <b>CHƯA CÓ MÁY</b>
${LINE}
📍 <b>Oracle:</b> $(esc "$1")
⚙️ <b>Cấu hình:</b> ${SPEC}
🕒 <b>Lúc thử:</b> $(now_vn)
⏭ <b>Thử lại:</b> $(next_run "$pause")$( (( WAITING_NOTIFY_EVERY_MIN > RUN_EVERY_MIN )) && printf '\n🔕 <i>Tin này gửi khoảng mỗi %s phút; có máy sẽ báo ngay.</i>' "$WAITING_NOTIFY_EVERY_MIN")"
  fi
  if (( pause > 0 )); then
    echo "   Tạm nghỉ $(( pause / 60 )) phút để Oracle bớt chặn..."
    sleep "$pause"
  fi
  finish waiting
}

HOME_REGION=$(oci iam region-subscription list --tenancy-id "$COMPARTMENT_ID" \
  --query 'data[?"is-home-region"] | [0]."region-name"' --raw-output) \
  || fail "Không gọi được Oracle API." "Kiểm tra lại các secret OCI_USER_OCID, OCI_FINGERPRINT, OCI_TENANCY_OCID, OCI_REGION, OCI_PRIVATE_KEY."
[[ -n "$HOME_REGION" ]] || fail "Không xác định được home region." "Kiểm tra secret OCI_TENANCY_OCID."
export OCI_CLI_REGION="$HOME_REGION"
echo "Home region : $HOME_REGION"

[[ -s "$SSH_KEY_FILE" ]] || fail "Thiếu secret SSH_PUBLIC_KEY." "Thêm secret SSH_PUBLIC_KEY (dòng ssh-ed25519 AAAA...)."
# Làm sạch key: bỏ ký tự xuống dòng Windows, dấu ngoặc, khoảng trắng thừa; lấy dòng ssh-... đầu tiên
CLEAN_KEY=$(tr -d '\r"'"'"'' < "$SSH_KEY_FILE" | sed 's/^[[:space:]]*//' \
  | grep -m1 -E '^(ssh-(ed25519|rsa)|ecdsa-sha2-nistp(256|384|521)) AAAA[0-9A-Za-z+/=]+' || true)
if [[ -z "$CLEAN_KEY" ]]; then
  if grep -q "PRIVATE KEY" "$SSH_KEY_FILE"; then
    fail "Secret SSH_PUBLIC_KEY đang chứa CHÌA KHOÁ RIÊNG." \
         "Dán dòng trong file ocracle_vps.pub (bắt đầu bằng ssh-ed25519 AAAA...)."
  fi
  fail "Secret SSH_PUBLIC_KEY sai định dạng." \
       "Phải là 1 dòng bắt đầu bằng ssh-ed25519 AAAA... Lấy bằng lệnh PowerShell: Get-Content \"\$HOME\\.ssh\\ocracle_vps.pub\""
fi
printf '%s\n' "$CLEAN_KEY" > "$SSH_KEY_FILE"
echo "SSH key     : ${CLEAN_KEY%% *} (hợp lệ)"

EXISTING=$(oci compute instance list --compartment-id "$COMPARTMENT_ID" --display-name "$DISPLAY_NAME" \
  --query 'data[?"lifecycle-state"!=`TERMINATED`] | [0].id' --raw-output 2>/dev/null)
if [[ "$EXISTING" == ocid1.instance* ]]; then
  echo "✅ Máy $DISPLAY_NAME đã tồn tại, không tạo thêm"
  tg_send "ℹ️ <b>MÁY ĐÃ CÓ SẴN</b>
${LINE}
🖥 Máy <b>$(esc "$DISPLAY_NAME")</b> đã tồn tại, không tạo thêm.
⏹ Workflow đã tự tắt."
  finish created
fi

SUBNET_ID=$(oci network subnet list --compartment-id "$COMPARTMENT_ID" \
  --query 'data[?"prohibit-public-ip-on-vnic"==`false`] | [0].id' --raw-output)
mask "$SUBNET_ID"
[[ "$SUBNET_ID" == ocid1.subnet* ]] || fail "Chưa có mạng public (VCN)." "Làm lại Bước 2 trong hướng dẫn: Create VCN with Internet Connectivity."

AD=$(oci iam availability-domain list --compartment-id "$COMPARTMENT_ID" \
  --query 'data[0].name' --raw-output)
IMAGE_ID=$(oci compute image list --compartment-id "$COMPARTMENT_ID" \
  --operating-system "Canonical Ubuntu" --operating-system-version "24.04" \
  --shape "VM.Standard.A1.Flex" --sort-by TIMECREATED --sort-order DESC \
  --query 'data[0].id' --raw-output)
[[ -n "$AD" && -n "$IMAGE_ID" ]] || fail "Không lấy được thông tin hệ điều hành." "Kiểm tra home region có hỗ trợ máy A1."
echo "Cấu hình    : $SPEC"

for attempt in $(seq 1 "$MAX_ATTEMPTS"); do
  echo "[$(date '+%F %T')] Lần thử #$attempt/$MAX_ATTEMPTS ..."

  # --no-retry: không để OCI CLI tự gọi lại liên tục (dễ bị Too Many Requests)
  out=$(oci compute instance launch --no-retry \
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
    [[ "$PUBLIC_IP" == "null" ]] && PUBLIC_IP=""
    mask "$PUBLIC_IP"
    echo "   IP đã được gửi qua Telegram (ẩn trong log). Cũng xem được ở Compute → Instances."
    tg_send "✅ <b>ĐÃ TẠO MÁY THÀNH CÔNG!</b>
${LINE}
🖥 <b>Máy:</b> $(esc "$DISPLAY_NAME")
⚙️ <b>Cấu hình:</b> ${SPEC}
🌐 <b>IP:</b> <code>${PUBLIC_IP:-chưa có, xem trong Oracle Cloud}</code>
🕒 <b>Lúc:</b> $(now_vn)

🔑 <b>Kết nối</b> (chạm để copy):
<code>ssh -i \"\$HOME\\.ssh\\ocracle_vps\" ubuntu@${PUBLIC_IP:-IP}</code>
${LINE}
⏹ Workflow đã tự tắt."
    finish created
  elif echo "$out" | grep -qi "capacity"; then
    echo "   Oracle đang hết chỗ"
    [[ "$attempt" -eq "$MAX_ATTEMPTS" ]] && waiting "Hết chỗ (Out of capacity)"
  elif echo "$out" | grep -qi "TooManyRequests"; then
    waiting "Gọi quá nhiều lần (Too Many Requests)" "$BACKOFF_429"
  elif echo "$out" | grep -qE '"status": 5[0-9][0-9]|timed out|RequestException|ConnectionError'; then
    waiting "Lỗi tạm thời từ Oracle/mạng"
  else
    code=$(echo "$out" | grep -oE '"code": "[^"]*"' | head -1 | cut -d'"' -f4)
    msg=$(echo "$out" | grep -oE '"message": "[^"]*"' | head -1 | cut -d'"' -f4)
    echo "$out" | grep -E '"(code|message)"'
    case "$code" in
      LimitExceeded|QuotaExceeded) hint="Tài khoản đã dùng hết hạn mức miễn phí (4 CPU / 24 GB). Kiểm tra Compute → Instances, hoặc giảm OCPUS/MEMORY_GB." ;;
      NotAuthorizedOrNotFound)     hint="Sai region hoặc thiếu quyền. OCI_REGION phải là home region." ;;
      InvalidParameter)            hint="Thông số không hợp lệ, xem nội dung lỗi ở trên." ;;
      *)                           hint="Xem log để biết chi tiết." ;;
    esac
    fail "${code:-Lỗi không rõ}: ${msg:-$(echo "$out" | tail -n 1)}" "$hint"
  fi

  [[ "$attempt" -lt "$MAX_ATTEMPTS" ]] && sleep "$INTERVAL"
done

waiting "Hết chỗ (Out of capacity)"
