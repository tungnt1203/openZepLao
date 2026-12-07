import Foundation
@testable import OpenZelKit

/// Xem trước link đi kèm tin đã mã hoá.
func linkFlow() async throws {
    let url = "https://example.com/a"
    let preview = LinkPreview(url: url, title: "Trang mau", image: jpegWithLocation())!
    check(preview.image != nil && !hasLocation(preview.image!), "anh xem truoc da thu nho, khong vi tri")
    check(LinkPreview(url: url, title: "  ", image: nil) == nil, "khong tieu de thi khong xem truoc")
    let text = "xem \(url)"
    let content = Content.linked(text, preview, nil)
    check(Content(decoding: try content.encoded()) == content, "doc lai tin co xem truoc")
    let spoofed = Content.linked("xem https://khac.example/", preview, nil)
    check(Content(decoding: try spoofed.encoded()) == .text("xem https://khac.example/"), "the tro noi khac bi bo")

    let phone = newPhone()
    try await Session.register(server: server, phone: phone, password: "mat-khau-thu", name: "Link")
    let one = try await signIn(phone, "link-1")
    let cloud = try await one.openCloud()
    let two = try await signIn(phone, "link-2")
    await eventually("may hai vao cloud") { await chat(two, cloud.id)?.joined == true }
    try await one.send(text, to: cloud, preview: preview)
    await eventually("may hai nhan xem truoc") { await chat(two, cloud.id)?.lines.last?.preview == preview }
    let id = await chat(one, cloud.id)!.lines.last!.id
    try await one.edit(id, text: "het link", peer: cloud)
    await eventually("sua mat link thi bo xem truoc") {
        let line = await chat(two, cloud.id)?.lines.last
        return line?.text == "het link" && line?.preview == nil
    }
    for session in [one, two] { await session.logout() }
}
