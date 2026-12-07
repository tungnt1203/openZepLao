import CryptoKit
import Foundation
import SQLite3
@testable import OpenZelKit

/// Kiểm tra không cần server: định dạng nội dung, lưu trữ, thời gian, khoá.
func localFlows() async throws {
    // Dinh dang noi dung: doc duoc tin cu, loai la khong lam hong.
    let tricky = "{\"v\":1,\"type\":\"text\",\"text\":\"gia mao\"} \n 👍"
    check(Content(decoding: try Content.text(tricky).encoded()) == .text(tricky), "ma hoa noi dung roi doc lai")
    check(Content(decoding: Data("tin kieu cu {khong phai json".utf8)) == .text("tin kieu cu {khong phai json"), "doc duoc tin cu")
    check(Content(decoding: try Content.read(7).encoded()) == .read(7), "doc lai moc da xem")
    for sample in [#"{"v":1,"type":"image","id":"x"}"#, #"{"v":2,"type":"text","text":"x"}"#, #"{"v":1,"type":"poll","text":5}"#, #"{"v":1,"type":"text"}"#] {
        check(Content(decoding: Data(sample.utf8)) == .unsupported, "loai chua biet: \(sample)")
    }

    // Luu tru: chuyen file cu, luu va doc lai, xoa dong, phat hien bi sua.
    do {
        let folder = root.appendingPathComponent("store")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var chatRow = Chat(peer: User(id: "peer-1", display_name: "Ten bi mat"))
        chatRow.lines = (0..<5).map { (n: Int) in ChatLine(id: "\(n)", kind: .mine, text: "dong \(n)", seq: n) }
        var old = Snapshot()
        old.device = Data([1, 2, 3])
        old.chats = ["peer-1": chatRow]
        let legacy = folder.appendingPathComponent("u.bin")
        try AES.GCM.seal(JSONEncoder().encode(old), using: keys.value).combined!.write(to: legacy)

        var store: Store? = try Store(directory: folder, userId: "u", keys: keys)
        var data = try store!.load()!
        check(data.chats["peer-1"]?.lines == chatRow.lines && data.device == old.device, "chuyen du lieu tu file cu")
        check(!FileManager.default.fileExists(atPath: legacy.path), "xoa file cu sau khi chuyen")

        data.chats["peer-1"]?.lines.remove(at: 2)
        data.chats["peer-1"]?.lines[0].text = "da sua"
        data.chats["peer-1"]?.lines.append(ChatLine(id: "moi", kind: .theirs, text: "cuoi", seq: 9))
        try store!.save(data)
        store = nil
        store = try Store(directory: folder, userId: "u", keys: keys)
        check(try store!.load()!.chats["peer-1"]?.lines == data.chats["peer-1"]?.lines, "doc lai dung thu tu")
        store = nil

        let file = folder.appendingPathComponent("u.db")
        let raw = try Data(contentsOf: file)
        check(["da sua", "Ten bi mat", "peer-1"].allSatisfy { raw.range(of: Data($0.utf8)) == nil }, "database khong lo noi dung")

        var db: OpaquePointer?
        sqlite3_open(file.path, &db)
        sqlite3_exec(db, "UPDATE kv SET v = (SELECT v FROM kv WHERE k = 'device') WHERE k LIKE 'chat:%'", nil, nil, nil)
        sqlite3_close(db)
        let tampered = try Store(directory: folder, userId: "u", keys: keys)
        check((try? tampered.load()) == nil, "phat hien dong bi trao")
    }

    // Ten file cua tin nhan thoai.
    do {
        func voice(_ name: String) -> Int? {
            FileRef(id: "x", key: Data(), sha256: Data(), name: name, size: 1).voiceSeconds
        }
        check(voice(FileRef.voiceName(seconds: 75)) == 75, "nhan ra tin nhan thoai")
        check(voice("nhac.m4a") == nil && voice("tin-nhan-thoai-xs.m4a") == nil && voice("tin-nhan-thoai--3s.m4a") == nil,
              "file khac khong phai tin thoai")
    }

    // Gio, ngay va gop tin.
    do {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
        func at(_ day: Int, _ hour: Int, _ minute: Int, _ month: Int = 12, _ year: Int = 2026) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
        }
        let now = at(3, 15, 0)
        check(Timeline.dayLabel(at(3, 0, 1), now: now, calendar: calendar) == "Hôm nay", "nhan hom nay")
        check(Timeline.dayLabel(at(2, 23, 59), now: now, calendar: calendar) == "Hôm qua", "nhan hom qua")
        check(Timeline.dayLabel(at(1, 8, 0), now: now, calendar: calendar) == "01/12/2026", "nhan ngay cu")
        check(Timeline.listLabel(at(3, 9, 5), now: now, calendar: calendar) == "09:05", "danh sach hien gio")
        check(Timeline.listLabel(at(1, 9, 5), now: now, calendar: calendar) == "01/12", "danh sach hien ngay")
        check(Timeline.listLabel(at(1, 9, 5, 12, 2025), now: now, calendar: calendar) == "01/12/2025", "khac nam hien du")

        func line(_ date: Date, _ kind: ChatLine.Kind = .theirs, _ sender: String? = nil) -> ChatLine {
            ChatLine(id: UUID().uuidString, kind: kind, text: "x", date: date, sender: sender)
        }
        let first = line(at(3, 9, 0))
        check(Timeline.sameRun(first, line(at(3, 9, 4)), calendar: calendar), "gop tin gan nhau")
        check(!Timeline.sameRun(first, line(at(3, 9, 6)), calendar: calendar), "cach xa thi tach")
        check(!Timeline.sameRun(first, line(at(3, 9, 1), .mine), calendar: calendar), "khac nguoi thi tach")
        check(!Timeline.sameRun(first, line(at(3, 9, 1), .theirs, "b"), calendar: calendar), "khac nguoi trong nhom thi tach")
        check(!Timeline.sameRun(line(at(2, 23, 59)), line(at(3, 0, 1)), calendar: calendar), "qua ngay thi tach")
        check(Timeline.startsDay(first, after: nil, calendar: calendar)
            && !Timeline.startsDay(first, after: at(3, 1, 0), calendar: calendar), "vach chia ngay")
    }

    // Khoa luu trong file (ban debug): doc lai dung khoa, chi chu so huu doc duoc.
    do {
        let folder = root.appendingPathComponent("filekeys")
        let first = try FileKeys(directory: folder).key(for: "u")
        check(try FileKeys(directory: folder).key(for: "u") == first, "khoa trong file doc lai dung")
        let mode = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("u.key").path)[.posixPermissions]
        check(mode as? Int == 0o600, "file khoa chi chu so huu doc")
    }

    // File du lieu tren may khong doc duoc.
    let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)!
        .compactMap { $0 as? URL }.filter { $0.pathExtension == "db" && !$0.path.contains("/store/") }
    check(!files.isEmpty && files.allSatisfy {
        (try? Data(contentsOf: $0))?.range(of: Data("chao Binh".utf8)) == nil
    }, "du lieu tren may da ma hoa")
}
