import UIKit
import ImageIO
import UniformTypeIdentifiers

// Redraw oriented pixels into an opaque, bounded raster. ImageIO can add
// ancillary chunks even without input metadata, so retain only IHDR/IDAT/IEND.
@MainActor
enum ProfilePNG {
    static let maxBytes = 5 * 1024 * 1024

    static func encode(_ image: UIImage) throws -> Data {
        let size = image.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            throw FoundationAPIError.invalidResponse
        }
        // Technical client limit (not a product policy). Shrink again for
        // high-entropy images rather than sending an oversized body.
        for bound in [2048, 1536, 1024, 768, 512] {
            let scale = min(1, CGFloat(bound) / max(size.width, size.height))
            let width = max(1, Int(size.width * scale))
            let height = max(1, Int(size.height * scale))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            format.preferredRange = .standard
            let raster = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                image.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            guard let cg = raster.cgImage,
                  let output = CFDataCreateMutable(nil, 0),
                  let writer = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
            else { throw FoundationAPIError.invalidResponse }
            CGImageDestinationAddImage(writer, cg, nil)
            guard CGImageDestinationFinalize(writer) else { throw FoundationAPIError.invalidResponse }
            let data = try stripMetadata(output as Data)
            if data.count <= maxBytes { return data }
        }
        throw FoundationAPIError.server(code: "VALIDATION_FAILED", status: 422)
    }

    static func stripMetadata(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        let signature: [UInt8] = [137,80,78,71,13,10,26,10]
        guard bytes.starts(with: signature) else { throw FoundationAPIError.invalidResponse }
        var result = Data(signature)
        var offset = 8
        var ended = false
        while offset + 12 <= bytes.count {
            let length = bytes[offset..<(offset+4)].reduce(0) { ($0 << 8) | Int($1) }
            guard length <= bytes.count - offset - 12 else { throw FoundationAPIError.invalidResponse }
            let type = String(decoding: bytes[(offset+4)..<(offset+8)], as: UTF8.self)
            let next = offset + 12 + length
            if offset == 8 {
                guard type == "IHDR", length == 13, [0,2,4,6].contains(bytes[offset+17]),
                      bytes[offset+16] == 8, bytes[offset+20] == 0 else { throw FoundationAPIError.invalidResponse }
            }
            if ["IHDR", "IDAT", "IEND"].contains(type) { result.append(contentsOf: bytes[offset..<next]) }
            if type == "IEND" { ended = true; break }
            offset = next
        }
        guard ended else { throw FoundationAPIError.invalidResponse }
        return result
    }
}

#if DEBUG
typealias LocalProfilePNG = ProfilePNG
#endif
