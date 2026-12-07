import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import OpenZelKit

func jpegWithLocation() -> Data {
    let context = CGContext(
        data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let output = NSMutableData()
    let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)!
    let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 21.0, kCGImagePropertyGPSLatitudeRef: "N"]
    CGImageDestinationAddImage(
        destination, context.makeImage()!, [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
    CGImageDestinationFinalize(destination)
    return output as Data
}
func hasLocation(_ data: Data) -> Bool {
    let source = CGImageSourceCreateWithData(data as CFData, nil)!
    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
    return properties[kCGImagePropertyGPSDictionary] != nil
}
func lastFile(_ session: Session, _ peer: String) async -> FileRef? {
    await chat(session, peer)?.lines.last { $0.file != nil }?.file
}

func notices(_ session: Session, _ peer: String) async -> [String] {
    await chat(session, peer)?.lines.filter { $0.kind == .notice }.map(\.text) ?? []
}

func line(_ session: Session, _ peer: String, _ id: String) async -> ChatLine? {
    await chat(session, peer)?.lines.first { $0.id == id }
}

/// Nội dung file mẫu, đủ lớn để thử mã hoá.
let secret = Data(String(repeating: "noi dung file bi mat ", count: 50_000).utf8)
