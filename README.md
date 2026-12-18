# Tự động tạo máy Oracle Cloud A1 (Always Free) bằng GitHub Actions

Thay cho **Bước 4** trong hướng dẫn: GitHub tự thử tạo máy, không cần mở máy tính hay Cloud Shell.

- **Repo Public (đang dùng):** mỗi lần chạy **tự lặp liên tục khoảng 55 phút**, cứ 3 phút thử 1 lượt. Hết 55 phút, nó tự kích hoạt lần chạy tiếp theo, nối nhau liên tục cho tới khi có máy. Lịch `*/10` chỉ là dự phòng. Nếu Oracle chặn ("Too Many Requests") thì nghỉ tăng dần 5 → 10 → 15 phút, gọi được bình thường lại thì quay về 3 phút. Repo Public không giới hạn số phút chạy.
- **Repo Private:** chỉ có 2.000 phút/tháng, không đủ để chạy liên tục. Nên để Public.

Sau **mỗi lần chạy**, Telegram nhắn cho bạn:
- ✅ **Tạo máy thành công**: kèm địa chỉ IP và lệnh SSH. Workflow tự tắt.
- ❌ **Gặp lỗi thật** (sai chìa khoá, hết hạn mức...): kèm nội dung lỗi. Workflow tự tạm dừng để không nhắn liên tục.

- ⏳ **Chưa có máy**: cứ 3 lượt thử (khoảng 9 phút, lâu hơn nếu bị chặn) gửi 1 tin tổng hợp: bao nhiêu lượt hết chỗ, bao nhiêu lượt bị chặn. Muốn ít tin hơn thì tăng `NOTIFY_EVERY` (ví dụ `"20"` ≈ mỗi giờ 1 tin).
- ⚠️ **Lỗi GitHub Actions** (cài đặt hỏng, bị huỷ, quá giờ...): kèm tên bước bị lỗi. Workflow vẫn bật.

Mỗi tin đều có link **Xem log** để mở thẳng lần chạy đó trên GitHub.

> Bạn vẫn phải làm xong **Bước 1, 2** trong hướng dẫn gốc (tạo SSH key, tạo mạng VCN). Bước 3 (Cloud Shell) thì bỏ qua.

---

## 1. Tạo bot Telegram

1. Trong Telegram, tìm **@BotFather** → gửi `/newbot` → đặt tên bất kỳ.
2. BotFather gửi lại một **token** dạng `123456789:AAH...`. Đây là `TELEGRAM_BOT_TOKEN`.
3. Mở bot vừa tạo, bấm **Start** và gửi một tin bất kỳ, ví dụ `hi`.
4. Mở trình duyệt, vào địa chỉ dưới đây (thay `<TOKEN>` bằng token của bạn):
   `https://api.telegram.org/bot<TOKEN>/getUpdates`
   Tìm đoạn `"chat":{"id":123456789`. Số đó là `TELEGRAM_CHAT_ID`.

## 2. Tạo chìa khoá API cho Oracle

1. Đăng nhập Oracle Cloud → bấm biểu tượng người ở góc trên bên phải → **My profile**.
2. Mục **Resources** (hoặc tab) **API keys** → **Add API key**.
3. Chọn **Generate API key pair** → bấm **Download private key** (file `.pem`) → **Add**.
4. Oracle hiện một khung **Configuration file preview**, giống như sau:
   ```
   user=ocid1.user.oc1..aaaa...
   fingerprint=12:34:ab:...
   tenancy=ocid1.tenancy.oc1..aaaa...
   region=ap-singapore-1
   ```
   Copy khung này ra Notepad.

## 3. Tạo repo GitHub và đưa file lên

1. Tạo một repo mới trên GitHub, chọn **Public**. Với repo Public, GitHub Actions miễn phí không giới hạn số phút chạy. Repo Private chỉ được 2.000 phút/tháng, không đủ để chạy mỗi 5 phút.
   Chìa khoá cất trong **Secrets** sẽ **không ai xem được**, kể cả khi repo là Public. IP và mã OCID cũng được ẩn khỏi log.
2. Đưa 2 file của dự án này lên repo, giữ nguyên đường dẫn:
   - `.github/workflows/launch-a1.yml`
   - `scripts/launch-a1.sh`

## 4. Thêm Secrets

Trong repo: **Settings** → **Secrets and variables** → **Actions** → **New repository secret**. Thêm lần lượt:

| Tên secret | Giá trị |
|---|---|
| `OCI_USER_OCID` | dòng `user=...` (chỉ phần sau dấu `=`) |
| `OCI_FINGERPRINT` | dòng `fingerprint=...` |
| `OCI_TENANCY_OCID` | dòng `tenancy=...` |
| `OCI_REGION` | dòng `region=...` (phải là **home region**) |
| `OCI_PRIVATE_KEY` | mở file `.pem` vừa tải bằng Notepad, copy **toàn bộ**, kể cả dòng `-----BEGIN...` và `-----END...` |
| `SSH_PUBLIC_KEY` | dòng `ssh-ed25519 AAAA...` ở Bước 1 của hướng dẫn gốc |
| `TELEGRAM_BOT_TOKEN` | token từ BotFather |
| `TELEGRAM_CHAT_ID` | số chat id |

## 5. Chạy

1. Vào tab **Actions** của repo. Nếu GitHub hỏi thì bấm **I understand my workflows, go ahead and enable them**.
2. Chọn **Tạo máy Oracle A1** → **Run workflow** để chạy thử ngay lần đầu.
3. Bấm vào lần chạy để xem log. Thấy `Oracle đang hết chỗ` nghĩa là mọi thứ đã đúng. Từ giờ GitHub tự chạy theo lịch (đôi khi trễ hơn, đó là bình thường). Muốn thử thêm thì cứ bấm **Run workflow** bằng tay lúc nào cũng được.

Khi có máy, Telegram nhắn IP cho bạn. Sau đó làm tiếp **Bước 5** của hướng dẫn gốc.

---

## Đổi cấu hình

Mở `.github/workflows/launch-a1.yml`, sửa phần `CẤU HÌNH`:

```yaml
DISPLAY_NAME: vm-a1
OCPUS: "2"        # ví dụ đổi "1" để dễ có chỗ hơn
MEMORY_GB: "12"   # và "6"
BOOT_GB: "200"    # tổng ổ cứng cả tài khoản không vượt 200 GB
```

## Khi nhận được tin ❌

Đọc nội dung lỗi trong tin nhắn (xem bảng **Lỗi thường gặp** trong hướng dẫn gốc), sửa xong thì vào **Actions** → **Tạo máy Oracle A1** → **Enable workflow**.

## Muốn dừng hẳn

**Actions** → **Tạo máy Oracle A1** → nút **⋯** → **Disable workflow**. Có máy rồi thì nên xoá API key trong Oracle (My profile → API keys) cho an toàn.
