import Foundation
@testable import OpenZelKit

/// Nhật ký và khoảnh khắc.
func postFlow(_ world: World) async throws {
    let a = world.a, b = world.b
    // Nhat ky va khoanh khac (khong ma hoa dau cuoi).
    try await a.createPost("bai dau tien", images: [jpegWithLocation()])
    let feed = try await b.posts()
    check(feed.first?.text == "bai dau tien" && feed.first?.image_count == 1, "ban be thay bai")
    let postId = feed[0].id
    let postPhoto = try await b.postImage(postId, 0)
    check(!hasLocation(postPhoto) && postPhoto.count <= 512 * 1024, "anh dang bai khong con vi tri")
    try await b.like(true, postId: postId)
    try await b.comment("hay qua", postId: postId)
    let liked = try await a.posts()[0]
    check(liked.likes == 1 && liked.comments == 1 && !liked.liked, "chu bai thay thich va binh luan")
    let said = try await a.comments(postId)
    check(said.map(\.text) == ["hay qua"] && said[0].date != nil, "doc duoc binh luan")
    let news = try await a.activity()
    check(news.count == 2 && news.allSatisfy { $0.unread && $0.post_id == postId }, "chu bai duoc bao")
    check(news.first?.comment == "hay qua" && news.last?.comment == nil, "phan biet thich va binh luan")
    try await a.markActivitySeen(until: news[0].created_at)
    check(try await a.activity().allSatisfy { !$0.unread }, "xem roi thi het moi")
    check(try await b.post(postId).comments == 1, "mo bai theo id")
    check(try await b.posts(author: a.me.id).count == 1, "xem nhat ky rieng mot nguoi")
    check(try await b.posts(author: b.me.id).isEmpty, "loc dung nguoi dang")

    try await a.createPost("khoanh khac", images: [], moment: true)
    check(try await b.posts(moment: true).map(\.text) == ["khoanh khac"], "ban be thay khoanh khac")
    check(try await b.posts().map(\.text) == ["bai dau tien"], "khoanh khac khong vao nhat ky")
    try await a.deletePost(postId)
    check(try await b.posts().isEmpty, "xoa bai")
}
