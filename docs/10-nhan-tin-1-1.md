# openZel: Làm sâu nhắn tin 1-1

Trạng thái: xong bốn nhóm, đang dùng thử.

Cột "Hiện tại":
- **Có test**: đã có kiểm thử tự động cho phần xử lý, chưa chắc giao diện đúng
- **Lỗi** / **Thiếu**: thấy khi đọc code, chưa tái hiện bằng tay
- **Chưa thử**: chưa biết đạt hay không

## Gửi tin
| # | Tình huống | Hiện tại |
|---|---|---|
| G1 | Tin đầu tiên với một người, đúng lúc mất mạng: chữ vừa gõ phải còn | **Đã sửa**, có test: tin nằm lại, ghi lỗi, bấm "Gửi lại" |
| G2 | Bấm "Gửi lại" mà vẫn lỗi: tin phải còn | **Đã sửa**, có test |
| G3 | Mất mạng ở hội thoại đã có: tin chờ rồi tự gửi khi có mạng | **Đạt**, có test |
| G4 | Tắt app khi đang gửi: mở lại vẫn gửi, không trùng | **Đạt**, có test: gửi đúng một lần |
| G5 | Gửi dồn dập quá 60 tin mỗi phút: tin chờ và tự gửi, người dùng hiểu vì sao | **Đã sửa**, có test: hết hạn mức thì tự gửi tiếp, đúng thứ tự |
| G6 | Tin dài quá 4000 ký tự: báo lỗi, giữ nguyên chữ | **Đạt** theo đọc code: kiểm độ dài trước khi xoá ô nhập; chưa thử tay |
| G7 | Gõ tiếng Việt rồi bấm Enter khi bộ gõ chưa chốt chữ | Chưa thử |

## Trạng thái tin
| # | Tình huống | Hiện tại |
|---|---|---|
| T1 | Đang gửi, đã gửi, đã xem, lỗi | Có, chưa thử trên giao diện |
| T2 | "Đã nhận" (máy người kia đã tải về, chưa mở) | **Đã làm** cho hội thoại 1-1, có test |
| T3 | Lỗi hiện ngay cạnh tin hoặc ô nhập | **Đã sửa** cho khung chat đang mở, cần thử tay |

## Ảnh và file
| # | Tình huống | Hiện tại |
|---|---|---|
| F1 | Dán ảnh từ bộ nhớ tạm bằng ⌘V | **Đã làm**, đã thử tay |
| F2 | Xem trước và xác nhận trước khi gửi | **Đã làm**: chọn, dán, kéo thả đều vào khung chờ gửi |
| F3 | Thấy tiến độ từng file, huỷ được | **Đã làm**, có test phần tiến độ và huỷ; cần thử tay |
| F4 | Tải lên lỗi: file nằm lại trong khung chat, gửi lại được | **Đã sửa**, có test |
| F5 | Chọn nhiều file, một file lỗi: các file còn lại vẫn gửi | **Đã sửa**, chưa có test (nằm ở tầng giao diện), cần thử tay |
| F6 | Kéo thả file từ Finder | Vào khung chờ gửi, đã thử tay |
| F7 | Tắt app khi file đang tải lên: mở lại file vẫn còn để gửi | **Đã sửa**, có test: file hiện lại thành tin lỗi, bấm "Gửi lại" |

## Đọc lại
| # | Tình huống | Hiện tại |
|---|---|---|
| D1 | Mở hội thoại có nhiều tin chưa đọc: đứng ở tin chưa đọc đầu tiên | **Đã làm**: chưa đọc nhiều thì mở tại vạch "Tin chưa đọc", ít thì vạch nằm ở cuối; đã kiểm bằng ảnh chụp |
| D2 | Đang xem tin cũ thì có tin mới: không bị kéo xuống, có nút nhảy xuống | **Đã làm** nút xuống tin mới và số tin vừa đến; cần thử tay khi cuộn thật |
| D3 | Lịch sử vài nghìn tin: mở và cuộn vẫn mượt | **Đã sửa phần gửi** (bản debug): 0,02 s ở 5.000 tin, 0,06 s ở 20.000. Nạp lúc mở app 0,4 s ở 20.000. Độ mượt khi cuộn chưa đo |
| D4 | Tìm trong hội thoại và nhảy tới tin cũ | Nhảy tới tin cũ đã kiểm bằng ảnh chụp; ô tìm kiếm chưa thử tay |

## Thao tác trên tin
| # | Tình huống | Hiện tại |
|---|---|---|
| M1 | Trả lời, cảm xúc, sửa, thu hồi, ghim | Có test |
| M2 | Bấm vào đoạn trích để nhảy tới tin gốc | Chưa thử |
| M3 | Chọn nhiều tin để chuyển tiếp hoặc xoá | **Đã làm**: chuyển tiếp, xoá ở máy này; cần thử tay |

## Nhiều thiết bị
| # | Tình huống | Hiện tại |
|---|---|---|
| N1 | Hai máy cùng tài khoản thấy cùng tin, cùng trạng thái đã đọc | Có test |
| N2 | Máy mới lấy tin cũ từ máy kia | Có test phần xử lý; nút trên hai cửa sổ chưa thử (`08`) |

## Thứ tự làm đề xuất
1. **Không được mất dữ liệu:** G1, G2, F4, F5, T3
2. **Dùng hằng ngày:** F1, F2, F3, D1, D2
3. **Thử các mục "Chưa thử"**, sửa cái nào hỏng
4. **Thêm:** T2, M3

Xong một nhóm thì dùng tay rồi mới sang nhóm sau.
