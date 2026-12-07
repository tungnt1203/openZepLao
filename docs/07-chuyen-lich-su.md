# openZel: Chuyển lịch sử sang máy mới

Trạng thái: đã duyệt ngày 2026-12-07, cả 4 bước xong code, chờ người dùng thử. Thay quyết định "thiết bị mới chưa nhận lịch sử cũ" ở `05`.

## Mục tiêu
Đăng nhập máy mới, bấm xác nhận trên máy cũ, máy mới có lịch sử chat, kể cả "Cloud của tôi".

Ngoài phạm vi: sao lưu lên server. Mất hết thiết bị vẫn mất lịch sử.

## Luồng
1. Máy mới đăng nhập, vào Cài đặt > Thiết bị, chọn "Lấy tin nhắn từ máy khác"
2. Các máy cũ đang mở hiện yêu cầu, kèm tên máy mới
3. Hai máy trao khoá tạm (X25519) qua server và cùng hiện một mã 6 số
4. Người dùng thấy hai mã giống nhau thì bấm đồng ý trên cả hai máy (máy mới cũng phải xác nhận, để không nhận gói giả)
5. Máy cũ đóng gói lịch sử, mã hoá, tải lên; máy mới tải về, giải mã, gộp
6. Server xoá gói sau khi máy mới nhận xong, hoặc sau 1 giờ

## Chống server tráo khoá
Server chuyển khoá tạm nên có thể đứng giữa. Mã 6 số chỉ chặn được nếu không bên nào chọn khoá sau khi đã biết khoá kia:
1. Máy mới gửi mã băm của khoá công khai
2. Máy cũ gửi khoá công khai của mình
3. Máy mới gửi khoá công khai; máy cũ kiểm tra khớp mã băm
4. Mã 6 số tính từ cả hai khoá

## Gói gồm gì
| Có | Không |
|---|---|
| Hội thoại và tin nhắn (trả lời, cảm xúc, bình chọn, trạng thái sửa và thu hồi) | Khoá và trạng thái MLS |
| Thông tin file (id, khoá, mã băm); máy mới tải file từ server khi mở | Bản file lưu trên máy |
| Ghim hội thoại, tin ghim, tắt thông báo, nhãn | Bản nháp, nhắc hẹn, hàng chờ gửi, dòng thông báo hệ thống |
| | Dấu đã so mã an toàn (máy mới tự so lại) |

## Gộp
- Tin trùng id thì giữ bản đang có trên máy mới, trừ khi bản kia đã thu hồi
- Tin cũ chèn theo `seq`, không đổi mốc đồng bộ và số chưa đọc
- Chỉ nhận hội thoại mà tài khoản hiện còn thấy trên server

## Server cần thêm
- API tạo yêu cầu, trao khoá, tải gói lên và xuống; chỉ giữa các thiết bị của cùng một người
- Mỗi người một yêu cầu đang mở, hết hạn sau 10 phút nếu không được đồng ý
- Gói tối đa 25 MB mỗi phần, tối đa 20 phần; giữ trong database

## Các bước làm
| Bước | Việc | Xong khi |
|---|---|---|
| 1 | Đóng gói và gộp lịch sử trong `OpenZelKit` | test gộp không cần server đạt |
| 2 | Server: yêu cầu, trao khoá, giữ gói tạm | test Rust: người khác không đọc được, gói bị xoá |
| 3 | Trao khoá và mã 6 số | E2E: khoá không khớp mã băm thì dừng |
| 4 | Giao diện trên cả hai máy | E2E hai máy, ảnh chụp màn hình |

## Đã chốt
- Chuyển toàn bộ lịch sử
- Không báo thêm cho người đang chat; họ đã được báo khi có thiết bị mới
