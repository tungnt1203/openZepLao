import LinkPresentation
import OpenZelKit
import UniformTypeIdentifiers

/// Tải tiêu đề và ảnh của một trang, trên máy người gửi.
@MainActor
enum LinkFetcher {
    static func preview(of link: String) async -> LinkPreview? {
        guard let url = URL(string: link) else { return nil }
        let provider = LPMetadataProvider()
        provider.timeout = 8
        guard let found = try? await provider.startFetchingMetadata(for: url) else { return nil }
        var image: Data?
        if let source = found.imageProvider {
            image = await withCheckedContinuation { done in
                _ = source.loadDataRepresentation(for: .image) { data, _ in done.resume(returning: data) }
            }
        }
        return LinkPreview(url: link, title: found.title ?? "", image: image)
    }
}
