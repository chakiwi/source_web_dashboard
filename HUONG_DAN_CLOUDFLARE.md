# Chạy Attenda trên laptop và đưa ra Internet bằng Cloudflare Tunnel

Kết quả: người ngoài mạng vào `https://<tên-miền-của-bạn>`, còn ESP32 vẫn gọi laptop qua IP nội bộ như cũ.

## 0. Chuẩn bị
- Laptop Windows 11, đã chạy được `setup.bat` rồi `start.bat`, mở được http://127.0.0.1:8000
- Một tài khoản Cloudflare (gói Free)
- Một người trong nhóm là công dân Việt Nam từ đủ 18 đến đủ 23 tuổi, có CCCD

## 1. Đăng ký tên miền .id.vn miễn phí
Theo Thông tư 149/2026/TT-BTC: miễn lệ phí đăng ký và duy trì 3 năm, mỗi người 1 tên miền,
áp dụng cho tên miền đăng ký từ 01/01/2027. Từ năm thứ 4 phải trả phí.
1. Chọn một nhà đăng ký tên miền .vn (iNET, Mắt Bão, Tenten, BKNS...).
2. Tìm tên còn trống, ví dụ `attenda-nhom9.id.vn`.
3. Tạo tài khoản, xác thực eKYC bằng CCCD của đúng người đứng tên.
4. Đặt đơn gói miễn phí. Kiểm tra tổng tiền là 0đ, bỏ chọn hosting/email kèm theo.
5. Đợi tên miền được kích hoạt.

## 2. Đưa tên miền về Cloudflare
1. Cloudflare Dashboard > Add a domain > nhập tên miền > chọn gói Free.
2. Cloudflare cho 2 nameserver (dạng `xxx.ns.cloudflare.com`).
3. Ở trang quản lý tên miền của nhà đăng ký, mục Nameserver/DNS: thay nameserver cũ bằng 2 cái đó.
4. Đợi Cloudflare báo tên miền **Active** (vài phút, có khi tới 24 giờ).

## 3. Tạo tunnel
1. Cloudflare Dashboard > Networking > Tunnels > Create Tunnel, đặt tên `attenda`.
2. Chọn Windows, đúng kiến trúc máy (thường là 64-bit).
3. Tải và cài `cloudflared` theo trang hướng dẫn hiện ra.
4. Mở Command Prompt bằng **Run as administrator**, dán lệnh Cloudflare đưa:
   `cloudflared.exe service install <TOKEN>`
   Token này là bí mật: không gửi vào nhóm chat, không đưa lên GitHub, không chụp vào báo cáo.
5. Trang Tunnels hiện **Healthy** là được. Tunnel chạy dạng dịch vụ, tự bật cùng Windows.

## 4. Gắn tên miền vào server
Trong tunnel vừa tạo: Routes > Add route > Published application
- Hostname: để trống subdomain (hoặc `app`), chọn tên miền của bạn
- Service URL: `http://localhost:8000`

## 5. Chạy và kiểm tra
1. Chạy `start.bat`, giữ cửa sổ đó mở.
2. Dùng điện thoại **tắt Wi-Fi** (dùng 4G) mở `https://<tên-miền>/api/v1/health`, phải thấy `"status":"ok"`.
3. Mở `https://<tên-miền>` và đăng nhập bằng tài khoản trong file `.env`.

## ESP32
Giữ nguyên `LAN_SERVER_URL "http://<IP-LAN-của-laptop>:8000"` trong `secrets.h`.
ESP32 và laptop cùng Wi-Fi, không phải sửa firmware, mất Internet vẫn điểm danh được.

## Lưu ý
- Laptop phải bật, không ngủ (Settings > System > Power), và `start.bat` đang chạy.
- Ai biết tên miền cũng vào được trang đăng nhập: giữ mật khẩu mạnh do setup sinh ra.
- Lỗi 502: `start.bat` chưa chạy. Lỗi 1033: dịch vụ `cloudflared` chưa chạy.
