import AppKit
import OpenZelKit
import SwiftUI

/// Ảnh hoặc file đã chọn, chờ người dùng bấm gửi.
struct Attachment: Identifiable {
    let id = UUID()
    let name: String
    let data: Data
    let thumbnail: NSImage?

    static let limit = 20

    init(name: String, data: Data) {
        self.name = name
        self.data = data
        thumbnail = NSImage(data: data)
    }

    /// Đọc file ngay lúc chọn; xem kích thước trước để không đọc cả file quá lớn.
    static func read(_ url: URL) -> Attachment? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey]),
              values.isDirectory != true, let size = values.fileSize, (1...maxFileSize).contains(size),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return Attachment(name: url.lastPathComponent, data: data)
    }

    /// Những gì ⌘V đưa vào khung chờ gửi. `nil` thì để ô nhập dán chữ như thường.
    static func pasted(_ board: NSPasteboard) -> (files: [URL], image: Data?)? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = board.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty {
            return (urls, nil)
        }
        // Chép từ trình soạn thảo hay có cả chữ lẫn ảnh của chữ: ưu tiên chữ.
        if board.string(forType: .string) != nil { return nil }
        if let png = board.data(forType: .png) { return ([], png) }
        if let tiff = board.data(forType: .tiff),
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            return ([], png)
        }
        return nil
    }
}

/// Dải xem trước phía trên ô nhập.
struct AttachmentTray: View {
    let items: [Attachment]
    let remove: (Attachment) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(items) { item in
                    Group {
                        if let image = item.thumbnail {
                            Image(nsImage: image).resizable().scaledToFill()
                        } else {
                            VStack(spacing: 4) {
                                Image(systemName: "doc").font(.title2)
                                Text(item.name).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
                            }
                            .padding(4)
                        }
                    }
                    .frame(width: 84, height: 84)
                    .background(Theme.field)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .help("\(item.name), \(ByteCountFormatter.string(fromByteCount: Int64(item.data.count), countStyle: .file))")
                    .overlay(alignment: .topTrailing) {
                        Button { remove(item) } label: {
                            Image(systemName: "xmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.6))
                                .font(.title3)
                        }
                        .buttonStyle(.plain)
                        .padding(3)
                        .accessibilityLabel("Bỏ \(item.name)")
                    }
                }
            }
            .padding(.horizontal, 12).padding(.top, 8)
        }
    }
}

/// Một file đang tải lên hoặc chờ tới lượt.
struct Upload: Identifiable {
    let id = UUID()
    let peerId: String
    let name: String
    let cancellable: Bool
    var progress = 0.0
    /// Bản đã ghi trên máy của file đang chờ.
    var staged: String?
    var task: Task<Void, Error>?
}

struct UploadList: View {
    let uploads: [Upload]
    let cancel: (UUID) -> Void

    var body: some View {
        if !uploads.isEmpty {
            // Nhiều file thì cuộn, không đẩy mất khung chat.
            ScrollView {
                VStack(spacing: 4) { ForEach(uploads, content: row) }
            }
            .frame(height: CGFloat(min(uploads.count, 4)) * 24)
            .padding(.horizontal, 12).padding(.top, 6)
        }
    }

    private func row(_ upload: Upload) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.up.circle").foregroundStyle(.secondary)
            Text(upload.name).lineLimit(1).truncationMode(.middle).frame(width: 180, alignment: .leading)
            ProgressView(value: upload.progress)
            Text(upload.task == nil ? "Đang chờ" : upload.progress >= 1 ? "Sắp xong" : "\(Int(upload.progress * 100))%")
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
            Button { cancel(upload.id) } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain)
                .opacity(upload.cancellable && upload.progress < 1 ? 1 : 0)
                .disabled(!upload.cancellable || upload.progress >= 1)
                .help("Huỷ gửi file")
                .accessibilityLabel("Huỷ gửi \(upload.name)")
        }
        .font(.caption)
        .frame(height: 20)
    }
}
