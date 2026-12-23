import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import TorqueCore
import UIKit
import Vision

/// Text aus geteilten Bildern und PDFs, auf dem Gerät gelesen.
enum SharedText {
    nonisolated static func read(_ data: Data, kind: SharedKind, limit: Int, pages: Int = 40) throws -> String {
        var out = ""
        if kind == .pdf {
            guard let pdf = PDFDocument(data: data), !pdf.isLocked else { return "" }
            for i in 0..<min(pages, pdf.pageCount) where out.count < limit {
                autoreleasepool {
                    guard let page = pdf.page(at: i) else { return }
                    let text = page.string ?? ""
                    if text.filter(\.isLetter).count > 20 { out += text + "\n\n" }
                    else if let image = page.thumbnail(of: CGSize(width: 1400, height: 1980), for: .mediaBox).cgImage { out += ((try? recognize(image)) ?? "") + "\n\n" }
                }
            }
        } else if let image = small(data) { out = try recognize(image) }
        return String(out.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Verkleinert beim Lesen, sonst sprengt ein großes Foto den Speicher der Erweiterung.
    nonisolated static func small(_ data: Data, side: Int = 2000) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }
    private nonisolated static func recognize(_ image: CGImage) throws -> String {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate; r.usesLanguageCorrection = true; r.recognitionLanguages = ["de-DE", "en-US"]
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([r])
        return (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
