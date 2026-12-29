# KZ Movies — iOS Native (SwiftUI • iOS 15.0+ • TrollStore)

Bản iOS thuần SwiftUI của **KZ Movies**, tối ưu riêng cho **iPhone 7** (4.7", 375×667pt, 16:9, không tai thỏ, A10 Fusion / 2GB RAM, iOS 15.0 → 15.8.x).

## Điểm nổi bật kỹ thuật
- **Deployment Target**: `iOS 15.0`, kiến trúc `arm64`, dùng `NavigationView` (không dùng `NavigationStack`, `SwiftData` hay API chỉ có trên iOS 16+).
- **Tối ưu hiệu năng & RAM 2GB**:
  - Lưới 3 cột poster gọn đẹp (lề 12pt, khoảng cách 8pt).
  - Không dùng blur dày đặc trong danh sách cuộn.
  - `CinemaImageCache` giới hạn RAM **24 MB / 68 ảnh**, cache ổ đĩa **40 MB**, downsample bằng `ImageIO` đúng kích thước hiển thị và tự xả bộ nhớ khi nhận cảnh báo RAM.
- **Đầy đủ tính năng giống Android**:
  - **Trang chủ**: Spotlight 16:9, Tiếp tục xem, Top Thịnh Hành (5 tab riêng biệt + đồng bộ web), Mới cập nhật, Chiếu rạp, Phim bộ, Phim lẻ, Hoạt hình, TV Shows, Top IMDb/TMDB, Thuyết minh, Lồng tiếng.
  - **Khám phá**: Tìm kiếm có debounce, từ khóa hot, bộ lọc nâng cao đa thể loại / danh mục / quốc gia / năm, cuộn tự tải thêm.
  - **Chi tiết phim**: Backdrop + metadata, Xem tiếp/Xem ngay, Lưu yêu thích, chọn Server, sắp xếp/tìm kiếm tập, Phim tương tự.
  - **Thư viện**: Lịch sử xem (thanh tiến độ, xem tiếp, xóa từng mục / xóa tất cả) + Yêu thích (lưới 3 cột, chế độ xóa nhanh).
  - **Cài đặt**: Tài khoản & Đồng bộ Supabase, Accent Color Studio (6 màu có sẵn + nhập HEX), nguồn API + kiểm tra kết nối, cấu hình trình phát (tự chuyển tập, bỏ qua intro, tốc độ mặc định), xóa cache ảnh.
- **Trình phát `AVPlayer` gốc**:
  - Phát HLS `.m3u8`, truyền `Referer`/`Origin`/`User-Agent` qua `AVURLAssetHTTPHeaderFieldsKey`.
  - Hỗ trợ xoay ngang full 16:9 (lock/unlock orientation chuẩn iOS 15), tự lưu & khôi phục đúng giây xem dở.
  - Có dự phòng nguồn mirror (OPhim / NguonC), hẹn giờ tắt, tỷ lệ khung hình, tốc độ phát, khóa màn hình, bỏ qua intro.
- **Đồng bộ Supabase 100% chung DB với Android**:
  - Dùng bảng `public.watch_history` và `public.favorite_movies` (`supabase/schema.sql`).
  - Thuật toán **Last-Write-Wins (LWW) + tombstone** bám sát `CloudSyncManager.kt`.
  - REST thuần qua `URLSession` + `Codable`, token và custom anon key lưu an toàn trong **Keychain**.

## Cấu hình Supabase (không hardcode bí mật)
- **Trên GitHub Actions**: dùng chung 2 secret hiện có của repo (`Settings → Secrets and variables → Actions`):
  - `SUPABASE_URL`
  - `SUPABASE_ANON_KEY`
- **Build local trên Mac**:
  ```bash
  cp ios/Config/Secrets.xcconfig.example ios/Config/Secrets.xcconfig
  # Sửa file Secrets.xcconfig (lưu ý escape // thành :/$()/ vì .xcconfig hiểu // là comment)
  cd ios && xcodegen generate
  ```
- Nếu build IPA không truyền secret, vẫn có thể nhập trực tiếp trong app: **Cài đặt → Tài khoản & Đồng bộ đám mây → Cấu hình máy chủ Supabase**.

## Xuất file `.ipa` và cài qua TrollStore
1. Push thay đổi lên nhánh `main` (hoặc vào tab **Actions → Build iOS IPA (TrollStore) → Run workflow**).
2. Tải artifact **`KZ-Movies-v...-iOS-TrollStore-IPA`** về iPhone 7.
3. Giải nén để lấy file `KZ-Movies-v...-unsigned-trollstore.ipa`.
4. Mở file bằng **TrollStore → Install**. Do là IPA unsigned build cho `arm64 / iOS 15.0+`, TrollStore cài trực tiếp không cần chứng chỉ và không hết hạn 7 ngày.
