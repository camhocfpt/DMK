# Đổi MK Nhanh (Hải Tặc Tí Hon - iOS)

App iOS gọn nhẹ giúp đổi mật khẩu nhanh tài khoản [haitactihon.com](https://haitactihon.com/forum/change-password.html) mà không cần lên web thao tác lại nhiều lần. Phù hợp cho nhu cầu **đổi qua lại giữa MK Chơi và MK Treo thuê** chỉ bằng 1 chạm.

## Tính năng chính
- **Gọi HTTP API trực tiếp siêu nhanh (~0.5–1 giây)**: Gửi request thuần qua `URLSession`, không tải giao diện web/JS/CSS/ảnh và không hiện bước đăng nhập trên màn hình chính (tự dự phòng ngầm qua `WKWebView` nếu Cloudflare kiểm tra).
- **Lưu danh sách tài khoản** (an toàn qua Keychain, có fallback tự động khi ký lại trên ESign): lưu sẵn `MK hiện tại`, `MK Chơi`, `MK Treo`.
- **Đổi nhanh 1 chạm**: Bấm nút **MK Chơi** hoặc **MK Treo** ngay trên màn hình chính để đổi ngay lập tức.
- **Đổi tùy chỉnh siêu gọn**: Chỉ cần nhập MK cũ & MK mới (app tự điền cả ô *Nhập lại mật khẩu mới* trên web), có nút tạo MK ngẫu nhiên & copy MK mới.
- **Hỗ trợ cả 3 kiểu phản hồi**: Trang reload thông thường, AJAX không reload, và popup `alert(...)` / `confirm(...)` JavaScript.

---

## Cách build ra file `.ipa` (không cần máy Mac)

1. Tạo một repository mới trên **GitHub** (để **Public** hoặc **Private** đều chạy miễn phí được GitHub Actions).
2. Tải toàn bộ thư mục project này (kể cả thư mục ẩn `.github/workflows/build-ipa.yml`) lên nhánh `main`.
3. Vào tab **Actions** trên GitHub → chọn workflow **Build Unsigned IPA** (nếu chưa tự chạy thì bấm **Run workflow**).
4. Đợi khoảng 2–4 phút cho đến khi hiện dấu tick xanh.
5. Bấm vào lần chạy đó → mục **Artifacts** → tải **DoiMKNhanh-IPA** → giải nén ra sẽ được file **`DoiMKNhanh.ipa`**.

---

## Cách cài lên iPhone bằng ESign

1. Chuyển file `DoiMKNhanh.ipa` sang iPhone (qua Telegram, Zalo, iCloud Drive hoặc Safari).
2. Mở **ESign** → vào mục **Tệp (File)** → chọn **Nhập (Import)** → chọn `DoiMKNhanh.ipa`.
3. Vào mục **Ứng dụng (Apps)** → chạm vào **Đổi MK Nhanh** → chọn **Ký (Signature)** → chọn chứng chỉ đang dùng → bấm **Ký**.
4. Sau khi ký xong, bấm **Cài đặt (Install)** để cài app ra màn hình chính.

---

## Cách sử dụng

1. Mở app **Đổi MK Nhanh** → bấm dấu **`+`** góc trên phải (hoặc nút **Thêm**) để lưu tài khoản:
   - **Tên gợi nhớ**: ví dụ `Acc Chính`
   - **Tên tài khoản**: tên đăng nhập / email / SĐT
   - **Mật khẩu hiện tại (MK cũ)**: mật khẩu đang dùng hiện tại
   - **Mật khẩu Chơi**: mật khẩu dùng khi bạn tự vào chơi
   - **Mật khẩu Treo**: mật khẩu dùng khi giao cho người treo thuê
2. Quay lại màn hình chính → bấm **MK Chơi** hoặc **MK Treo** để đổi qua lại chỉ với 1 chạm (app gọi thẳng HTTP API phía dưới nền, tự dự phòng `WKWebView` nếu Cloudflare kiểm tra). Khi đổi xong, bấm **Copy MK mới** để dán thẳng vào game.

> **Lưu ý**: Nếu sau này web đổi mật khẩu từ bên ngoài (không qua app), bạn chỉ cần cập nhật lại ô **Mật khẩu cũ**. Trình duyệt phụ trợ chỉ tự bật lên nếu máy chủ bất ngờ yêu cầu xác nhận bảo mật (CAPTCHA).
