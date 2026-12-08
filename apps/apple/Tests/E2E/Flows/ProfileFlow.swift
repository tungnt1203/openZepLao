import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import OpenZelKit

/// Hồ sơ, ảnh, trạng thái hoạt động, mã QR, mật khẩu, danh bạ.
func profileFlow(_ world: World, group: User) async throws {
    let a = world.a, b = world.b
    // Ho so va anh dai dien.
    try await a.updateProfile(name: "An Moi", bio: "xin chao", gender: "female", birthday: "2000-01-31")
    var seen = try await b.profiles([a.me.id, group.id])
    check(seen.count == 1 && seen[0].display_name == "An Moi" && seen[0].birthday == "2000-01-31", "ban be thay ho so")
    let big = jpegWithLocation()
    try await a.setAvatar(big)
    seen = try await b.profiles([a.me.id])
    check(seen[0].avatar != nil, "co phien ban anh")
    let picture = try await b.avatar(a.me.id)
    let pictureSource = CGImageSourceCreateWithData(picture as CFData, nil)!
    let pictureInfo = CGImageSourceCopyPropertiesAtIndex(pictureSource, 0, nil) as! [CFString: Any]
    check(pictureInfo[kCGImagePropertyPixelWidth] as? Int == 256 && pictureInfo[kCGImagePropertyPixelHeight] as? Int == 256,
          "anh dai dien vuong 256")
    check(!hasLocation(picture), "anh dai dien khong con vi tri")
    do {
        try await a.setAvatar(Data("khong phai anh".utf8))
        check(false, "file khong phai anh bi tu choi")
    } catch { check((error as? APIError)?.code == "invalid_avatar", "file khong phai anh bi tu choi") }
    try await a.setAvatar(nil)
    seen = try await b.profiles([a.me.id])
    check(seen[0].avatar == nil, "xoa anh dai dien")
    check((try? await b.avatar(a.me.id)) == nil, "anh da xoa khong tai duoc")
    // Anh bia, trang thai hoat dong, ma ket ban, doi mat khau.
    try await a.setCover(jpegWithLocation())
    let banner = try await b.cover(a.me.id)
    let bannerSource = CGImageSourceCreateWithData(banner as CFData, nil)!
    let bannerInfo = CGImageSourceCopyPropertiesAtIndex(bannerSource, 0, nil) as! [CFString: Any]
    check(bannerInfo[kCGImagePropertyPixelWidth] as? Int == 960 && bannerInfo[kCGImagePropertyPixelHeight] as? Int == 360,
          "anh bia dung co")
    check(!hasLocation(banner), "anh bia khong con vi tri")
    try await a.setCover(nil)
    check((try? await b.cover(a.me.id)) == nil, "xoa anh bia")

    try await a.connect()
    await eventually("ban be thay dang hoat dong") { (try? await b.profiles([a.me.id]))?.first?.online == true }
    try await a.setShowOnline(false)
    let hidden = try await b.profiles([a.me.id])[0]
    check(!hidden.online && hidden.last_seen == nil && hidden.show_online == nil, "tat thi khong ai thay")
    check(try await a.profiles([a.me.id])[0].show_online == false, "minh thay cai dat cua minh")
    try await a.setShowOnline(true)
    let lines = [("1", ChatLine.Kind.theirs), ("2", .mine), ("3", .theirs), ("4", .mine), ("5", .theirs)]
        .map { ChatLine(id: $0.0, kind: $0.1, text: "", date: Date()) }
    check(Timeline.firstUnread(lines, unread: 2) == "3" && Timeline.firstUnread(lines, unread: 0) == nil
        && Timeline.firstUnread(lines, unread: 9) == "1", "tim tin chua doc dau tien")
    check(Timeline.lastSeen(Date(timeIntervalSinceNow: -30)) == "Vừa truy cập"
        && Timeline.lastSeen(Date(timeIntervalSinceNow: -7200)) == "Hoạt động 2 giờ trước", "nhan lan truy cap cuoi")

    let qr = NSMutableData()
    let qrOutput = CGImageDestinationCreateWithData(qr, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(qrOutput, FriendCode.qrImage(of: FriendCode.text(for: a.me.id))!, nil)
    CGImageDestinationFinalize(qrOutput)
    check(FriendCode.texts(inImage: qr as Data).first.flatMap(FriendCode.userId(from:)) == a.me.id, "doc lai ma QR")
    check(FriendCode.userId(from: " openzel:user:\(a.me.id) ") == a.me.id
        && FriendCode.userId(from: "openzel:user:../x") == nil, "chi nhan ma dung dang")

    do {
        try await a.changePassword(old: "sai-mat-khau", new: "mat-khau-moi")
        check(false, "sai mat khau cu phai bi tu choi")
    } catch { check((error as? APIError)?.code == "wrong_password", "sai mat khau cu bi tu choi") }
    try await a.changePassword(old: "mat-khau-thu", new: "mat-khau-moi")
    check((try? await a.friends()) != nil, "phien dang dung van con")

    // Danh ba xep theo ten goi, chu cai tieng Viet.
    let contactNames = ["Trần Văn Đức", "Lê Thị Dung", "Phạm Ánh", "Nguyễn An", "Võ Ân", "123"]
    let sorted = Contacts.grouped(contactNames.map { User(id: $0, display_name: $0) })
    check(sorted.map(\.id) == ["A", "Â", "D", "Đ", "#"], "nhom danh ba theo chu cai: \(sorted.map(\.id))")
    check(sorted.first?.users.map(\.display_name) == ["Nguyễn An", "Phạm Ánh"], "trong nhom xep theo ten goi")
}
