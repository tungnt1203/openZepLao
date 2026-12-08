import Foundation

/// Tin được trả lời. `from` là id người gửi tin gốc.
public struct Quote: Codable, Hashable, Sendable {
    public var id: String
    public var from: String
    public var text: String
}

public struct Poll: Codable, Hashable, Sendable {
    public var question: String
    public var options: [String]
    /// Các mục đã chọn theo id người bỏ phiếu.
    public var votes: [String: [Int]] = [:]

    /// 2 đến 10 mục, không rỗng, câu hỏi và mục không quá dài.
    public static func valid(_ question: String, _ options: [String]) -> Bool {
        (1...200).contains(question.count) && (2...10).contains(options.count)
            && options.allSatisfy { (1...100).contains($0.count) }
    }

    public func count(_ option: Int) -> Int { votes.values.filter { $0.contains(option) }.count }
}

/// Bản xem trước link do máy người gửi tải, đi kèm trong tin đã mã hoá.
public struct LinkPreview: Codable, Hashable, Sendable {
    public let url: String
    public let title: String
    /// Ảnh JPEG nhỏ.
    public var image: Data?

    static let maxTitle = 200
    static let maxImage = 12 * 1024

    /// Thu nhỏ ảnh; không có tiêu đề thì không có bản xem trước.
    public init?(url: String, title: String, image: Data?) {
        let title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxTitle))
        guard !title.isEmpty else { return nil }
        self.url = url
        self.title = title
        self.image = image.flatMap { try? Files.linkThumbnail($0) }.flatMap { $0.count <= Self.maxImage ? $0 : nil }
    }

    /// Người gửi khai gì cũng được: chỉ nhận khi link đúng là link có trong tin và dữ liệu không quá cỡ.
    func fits(_ text: String) -> Bool {
        Timeline.links(in: text).contains { $0.url.absoluteString == url }
            && (1...Self.maxTitle).contains(title.count) && (image?.count ?? 0) <= Self.maxImage
    }
}

/// Nội dung nằm trong phần mã hoá. Server không thấy. Xem docs/03.
enum Content: Equatable {
    case text(String)
    /// "Đã xem" tới `seq` này.
    case read(Int)
    /// "Đã nhận": máy đã tải tin tới `seq` này, chưa chắc đã mở xem.
    case delivered(Int)
    case file(FileRef)
    case reply(String, Quote)
    /// Tin chữ kèm bản xem trước link. Trên dây vẫn là loại "text" nên app cũ đọc được chữ.
    case linked(String, LinkPreview, Quote?)
    /// Thả cảm xúc vào tin `target`; `emoji` rỗng là bỏ.
    case react(target: String, emoji: String)
    /// Người gửi thu hồi tin `target` của chính mình.
    case recall(target: String)
    /// Ghim hoặc bỏ ghim tin `target` cho mọi người.
    case pin(target: String, on: Bool)
    case poll(question: String, options: [String])
    /// Chọn các mục của bình chọn `target`; rỗng là bỏ phiếu.
    case vote(target: String, choices: [Int])
    /// Người gửi sửa chữ của tin `target` của chính mình.
    case edit(target: String, text: String)
    /// Một biểu tượng hiện cỡ lớn.
    case sticker(String)
    /// Loại hoặc phiên bản do app mới hơn gửi.
    case unsupported

    private struct Wire: Codable {
        let v: Int
        let type: String
        var text: String?
        var seq: Int?
        var file: FileRef?
        var reply: Quote?
        var target: String?
        var emoji: String?
        var on: Bool?
        var question: String?
        var options: [String]?
        var choices: [Int]?
        var sticker: String?
        var preview: LinkPreview?
    }

    private struct Header: Decodable {
        let v: Int
        let type: String
    }

    func encoded() throws -> Data {
        let wire: Wire
        switch self {
        case .text(let text): wire = Wire(v: 1, type: "text", text: text)
        case .read(let seq): wire = Wire(v: 1, type: "read", seq: seq)
        case .delivered(let seq): wire = Wire(v: 1, type: "delivered", seq: seq)
        case .file(let file): wire = Wire(v: 1, type: "file", file: file)
        case .reply(let text, let quote): wire = Wire(v: 1, type: "text", text: text, reply: quote)
        case .linked(let text, let preview, let quote):
            var linked = Wire(v: 1, type: "text", text: text, reply: quote, preview: preview)
            // Tin quá dài thì bỏ ảnh để không vượt giới hạn của server.
            if try JSONEncoder().encode(linked).count > 28 * 1024 { linked.preview?.image = nil }
            wire = linked
        case .react(let target, let emoji): wire = Wire(v: 1, type: "react", target: target, emoji: emoji)
        case .recall(let target): wire = Wire(v: 1, type: "recall", target: target)
        case .pin(let target, let on): wire = Wire(v: 1, type: "pin", target: target, on: on)
        case .poll(let question, let options):
            wire = Wire(v: 1, type: "poll", question: question, options: options)
        case .vote(let target, let choices): wire = Wire(v: 1, type: "vote", target: target, choices: choices)
        case .edit(let target, let text): wire = Wire(v: 1, type: "edit", text: text, target: target)
        case .sticker(let sticker): wire = Wire(v: 1, type: "sticker", sticker: sticker)
        case .unsupported: throw APIError("unsupported_content")
        }
        return try JSONEncoder().encode(wire)
    }

    init(decoding data: Data) {
        let decoder = JSONDecoder()
        // Chỉ đọc `v` và `type` trước: loại mới có thể dùng trường khác kiểu.
        guard let header = try? decoder.decode(Header.self, from: data) else {
            // Bản trước gửi chuỗi UTF-8 trần.
            self = .text(String(decoding: data, as: UTF8.self))
            return
        }
        let wire = header.v == 1 ? try? decoder.decode(Wire.self, from: data) : nil
        switch (header.type, wire?.text, wire?.seq) {
        case ("text", let text?, _) where wire?.preview?.fits(text) == true:
            self = .linked(text, wire!.preview!, wire?.reply)
        case ("text", let text?, _): self = wire?.reply.map { .reply(text, $0) } ?? .text(text)
        case ("react", _, _) where wire?.target != nil && wire?.emoji != nil:
            self = .react(target: wire!.target!, emoji: wire!.emoji!)
        case ("pin", _, _) where wire?.target != nil && wire?.on != nil:
            self = .pin(target: wire!.target!, on: wire!.on!)
        case ("poll", _, _) where wire?.question != nil && Poll.valid(wire!.question!, wire!.options ?? []):
            self = .poll(question: wire!.question!, options: wire!.options!)
        case ("vote", _, _) where wire?.target != nil && wire?.choices != nil:
            self = .vote(target: wire!.target!, choices: wire!.choices!)
        case ("edit", let text?, _) where wire?.target != nil: self = .edit(target: wire!.target!, text: text)
        case ("sticker", _, _) where wire?.sticker?.count == 1: self = .sticker(wire!.sticker!)
        case ("recall", _, _) where wire?.target != nil: self = .recall(target: wire!.target!)
        case ("read", _, let seq?): self = .read(seq)
        case ("delivered", _, let seq?): self = .delivered(seq)
        case ("file", _, _) where wire?.file != nil: self = .file(wire!.file!)
        default: self = .unsupported
        }
    }

    var file: FileRef? {
        if case .file(let file) = self { file } else { nil }
    }

    var poll: Poll? {
        if case .poll(let question, let options) = self { Poll(question: question, options: options) } else { nil }
    }

    var isSticker: Bool? {
        if case .sticker = self { true } else { nil }
    }

    var quote: Quote? {
        switch self {
        case .reply(_, let quote): quote
        case .linked(_, _, let quote): quote
        default: nil
        }
    }

    var preview: LinkPreview? {
        if case .linked(_, let preview, _) = self { preview } else { nil }
    }

    /// Sửa một tin đã có, không tạo dòng mới.
    var isControl: Bool {
        switch self {
        case .react, .recall, .pin, .vote, .edit: true
        default: false
        }
    }

    /// Chữ hiện trong khung chat.
    var display: String {
        switch self {
        case .text(let text), .reply(let text, _), .linked(let text, _, _): text
        case .read, .delivered, .react, .recall, .pin, .vote, .edit: ""
        case .poll(let question, _): "Bình chọn: \(question)"
        case .file(let file): file.name
        case .sticker(let sticker): sticker
        case .unsupported: "Tin này cần phiên bản app mới hơn để xem"
        }
    }
}

/// Chữ thay cho tin đã bị thu hồi.
let recalledText = "Tin nhắn đã được thu hồi"
