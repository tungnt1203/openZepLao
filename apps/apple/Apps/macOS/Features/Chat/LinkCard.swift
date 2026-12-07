import AppKit
import OpenZelKit
import SwiftUI

/// Thẻ xem trước link trong bong bóng và trên ô nhập.
struct LinkCard: View {
    let preview: LinkPreview

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let image = preview.image.flatMap(NSImage.init(data:)) {
                Image(nsImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            Text(preview.title).font(.callout.bold()).lineLimit(2)
            // Luôn hiện tên miền thật, vì tiêu đề do trang web hoặc người gửi đặt.
            Text(URL(string: preview.url)?.host() ?? preview.url).font(.caption).foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(width: 220, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}
