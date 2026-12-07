# openZel: Rà soát trước đợt 6

Ngày 2026-12-07. Cách làm: đọc code phần gửi, đồng bộ, lưu trữ và server. Chưa đo tải, lúc rà soát chưa tái hiện lỗi bằng test (L1, L6, M1 đã tái hiện khi sửa). Chưa đọc kỹ: giao diện, nhóm (`groups/manage`, `links`), đăng nhập mật khẩu.

## Tính năng
Đợt 1–5 trong `06` đã có (gồm xem trước link). Còn thiếu so với một app nhắn tin dùng thật:

| Thiếu | Ghi chú |
|---|---|
| Thông báo khi app đã tắt | Hiện chỉ báo khi app đang mở |
| Quên mật khẩu | Cần OTP trước |
| Xoá tài khoản | Bắt buộc nếu lên App Store |
| Báo cáo người dùng, nội dung | Cần khi có Nhật ký và người lạ nhắn được |
| Bản iPhone | Mới có khung |

Chưa được kiểm chứng: gửi file vào "Cloud của tôi"; tải xem trước từ trang thật; bấm các nút chuyển lịch sử trên hai cửa sổ.

## Lỗi
| # | Mức | Lỗi | Chỗ |
|---|---|---|---|
| L1 | cao | **Đã sửa.** `group_info` giữ một kết nối database rồi xin thêm kết nối nữa. Pool mặc định 10, nhiều yêu cầu cùng lúc có thể kẹt tới khi hết giờ chờ | `chat/conversations.rs`, hàm `group_info` |
| L2 | cao | **Đã sửa một phần:** xoá file khi thu hồi hoặc hội thoại bị xoá; chưa xoá theo thời hạn và file tải lên mà không gửi. File tải lên không bao giờ bị xoá, kể cả khi không tin nào dùng hay hội thoại đã bị xoá. Hạn mức 1 GB mỗi người chỉ tăng, không giảm. `05` có ghi việc dọn nhưng chưa làm | `files.rs` |
| L3 | vừa | **Đã sửa.** Hàng chờ gửi dùng chung mọi hội thoại. Một hội thoại chưa vào lại được nhóm (`not_joined`) giữ tin của các hội thoại khác | `Session+Send.swift`, `flush` và `reencrypt` |
| L4 | vừa | **Đã sửa.** Sau reverse proxy (cần cho TLS), mọi người chung một IP: cả server chỉ được 10 lượt đăng ký mỗi giờ, và 5 lần sai mật khẩu của một người chặn tất cả | `auth.rs`, `client_ip` |
| L5 | vừa | **Đã sửa.** Giới hạn đăng nhập sai chỉ theo IP, không theo tài khoản: đổi IP là dò tiếp được | `auth.rs`, `login` |
| L6 | thấp | **Đã sửa.** Sau khi chuyển lịch sử, dòng "Có tin không đọc được trên thiết bị này" vẫn còn | `Models/History.swift` |
| L7 | thấp | Phiên hết hạn và KeyPackage đã dùng nằm lại trong database | server |

## Mở rộng
| # | Giới hạn | Hệ quả |
|---|---|---|
| M1 | **Đã sửa.** Mỗi tin đẩy tới làm app đồng bộ lại tất cả: 2 yêu cầu danh sách, cộng một yêu cầu tin nhắn cho **mỗi** hội thoại, kể cả hội thoại không đổi | 100 hội thoại là khoảng 102 yêu cầu cho một tin |
| M2 | **Đã sửa.** App hỏi lại 6 thứ mỗi 5 giây | 1.000 người đang mở app là khoảng 1.200 yêu cầu mỗi giây dù không ai làm gì |
| M3 | Mỗi tin nhận về: xuất lại toàn bộ trạng thái MLS, tính mã an toàn mọi hội thoại, so toàn bộ lịch sử | Càng nhiều lịch sử càng chậm |
| M4 | Toàn bộ lịch sử nạp vào bộ nhớ khi mở app | Mở chậm dần |
| M5 | **Đã sửa.** Danh sách nhóm truy vấn database theo từng nhóm | Chậm khi vào nhiều nhóm |
| M6 | Kết nối WebSocket và hạn mức nằm trong bộ nhớ một server; mỗi lượt kiểm tra hạn mức duyệt mọi người dùng | Không chạy được hai server; một server chậm dần khi đông |
| M7 | File nằm trên đĩa của server; ảnh bài đăng nằm trong database | Khó tách máy, database phình |

## Đề xuất thứ tự
1. **Sửa nhanh, lợi nhiều:** M1 (bỏ qua hội thoại không có tin mới), L1, L6
2. **Trước khi đông:** M2 (đẩy qua WebSocket, hỏi thưa lại), L2, L3, M5
3. **Trước khi có người dùng thật:** L4, L5, cùng các việc trong `05` (OTP, TLS, lưu trữ MLS, `openmls` ổn định)
4. **Đợt 6**
5. **Khi thật sự cần:** M3, M4, M6, M7
