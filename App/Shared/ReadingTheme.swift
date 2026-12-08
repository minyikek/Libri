import Foundation
import PDFKit
import SwiftUI
import Synchronization
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// How the page looks: the PDF as printed, three calm day tones, or a dim night page.
/// Libri repaints the page itself (the PDF file is never changed), so any PDF gets the tone.
enum ReadingTheme: String, CaseIterable, Identifiable, Sendable {
    case original, eInk, softWhite, sage, night

    var id: String { rawValue }

    /// Reads a saved choice; the old warm "paper" tone becomes E-ink grey.
    init?(saved: String?) {
        if saved == "paper" { self = .eInk; return }
        guard let saved, let theme = ReadingTheme(rawValue: saved) else { return nil }
        self = theme
    }

    var name: String {
        switch self {
        case .original: "Original"
        case .eInk: "E-ink"
        case .softWhite: "Soft White"
        case .sage: "Sage"
        case .night: "Night"
        }
    }

    var symbol: String {
        switch self {
        case .original: "doc"
        case .eInk: "book.pages"
        case .softWhite: "sun.max"
        case .sage: "leaf"
        case .night: "moon"
        }
    }

    var detail: String {
        switch self {
        case .original: "The PDF as it is: white page, black text."
        case .eInk: "Neutral light grey like an e-ink reader, with softer text and less glare."
        case .softWhite: "Almost white, slightly softened, like clean printed paper."
        case .sage: "A very faint green-grey that is easy on the eyes over long sessions."
        case .night: "Dim warm page with light sepia text, for reading in the dark."
        }
    }

    /// Page and text colours as RGB (0–1). Original keeps the PDF's own colours.
    nonisolated var page: (CGFloat, CGFloat, CGFloat) {
        switch self {
        case .original: (1, 1, 1)
        case .eInk: Self.rgb(0xE8E7E2)
        case .softWhite: Self.rgb(0xFAF9F6)
        case .sage: Self.rgb(0xECF0E8)
        case .night: Self.rgb(0x1F1A15)
        }
    }

    nonisolated var ink: (CGFloat, CGFloat, CGFloat) {
        switch self {
        case .original: (0, 0, 0)
        case .eInk: Self.rgb(0x262626)
        case .softWhite: Self.rgb(0x2A2A2A)
        case .sage: Self.rgb(0x263027)
        case .night: Self.rgb(0xCCBFA5)
        }
    }

    nonisolated private static func rgb(_ v: Int) -> (CGFloat, CGFloat, CGFloat) {
        (CGFloat((v >> 16) & 255) / 255, CGFloat((v >> 8) & 255) / 255, CGFloat(v & 255) / 255)
    }

    /// The area around the pages: a shade darker than the page.
    var surround: PlatformColor {
        switch self {
        #if os(macOS)
        case .original: .underPageBackgroundColor
        #else
        case .original: .secondarySystemBackground
        #endif
        case .eInk: PlatformColor(hex: "#D3D2CC")
        case .softWhite: PlatformColor(hex: "#E6E4DF")
        case .sage: PlatformColor(hex: "#D6DCD1")
        case .night: PlatformColor(hex: "#110E0B")
        }
    }

    nonisolated var isDark: Bool { self == .night }

    /// The page colour, for the bars around the book.
    var pageColor: Color { Color(red: page.0, green: page.1, blue: page.2) }
}

/// What the page renderer draws with. Pages are drawn on background threads, so this lives
/// behind a lock rather than on the main actor.
nonisolated enum PageStyle {
    struct Style: Sendable {
        var theme: ReadingTheme = .eInk
        var matte = true
    }
    private static let lock = Mutex(Style())
    static var current: Style {
        get { lock.withLock { $0 } }
        set { lock.withLock { $0 = newValue } }
    }
}

/// Makes PDFKit create `ThemedPage`s for a document.
nonisolated final class ThemedDocumentDelegate: NSObject, PDFDocumentDelegate {
    func classForPage() -> AnyClass { ThemedPage.self }
}

/// A Libri highlight. It draws nothing itself: `ThemedPage` draws highlights after the page,
/// so they keep their true colour on every theme instead of being toned with the text.
nonisolated final class LibriHighlight: PDFAnnotation {
    override func draw(with box: PDFDisplayBox, in context: CGContext) {}
}

/// Draws the page in the current reading theme, then the matte grain, then the highlights.
nonisolated final class ThemedPage: PDFPage {
    override func draw(with box: PDFDisplayBox, to context: CGContext) {
        let style = PageStyle.current
        let theme = style.theme
        let rect = bounds(for: box)
        let toBox = transform(for: box)

        context.saveGState()
        if theme == .original && !style.matte {
            inPageSpace(context, toBox) {
                context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
                context.fill(rect)
            }
            super.draw(with: box, to: context)
        } else {
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            inPageSpace(context, toBox) {
                context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
                context.fill(rect)
            }
            super.draw(with: box, to: context)
            inPageSpace(context, toBox) {
                Self.tone(context, rect: rect, theme: theme)
                if style.matte { Self.grain(context, rect: rect, dark: theme.isDark) }
            }
            context.endTransparencyLayer()
        }
        inPageSpace(context, toBox) {
            drawHighlights(context, dark: theme.isDark)
        }
        context.restoreGState()
    }

    private func inPageSpace(_ context: CGContext, _ transform: CGAffineTransform, _ body: () -> Void) {
        context.saveGState()
        context.concatenate(transform)
        body()
        context.restoreGState()
    }

    /// Maps the printed page (white paper, black ink) onto the theme's paper and ink colours:
    /// white becomes the page colour and black the ink colour, with everything in between kept in
    /// proportion. Night first inverts, so the page goes dark and the text light.
    static func tone(_ context: CGContext, rect: CGRect, theme: ReadingTheme) {
        guard theme != .original else { return }
        if theme == .night {
            context.setBlendMode(.difference)
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(rect)
        }
        // After a night inversion, text is white and the page black, so swap the targets.
        let (white, black) = theme == .night ? (theme.ink, theme.page) : (theme.page, theme.ink)
        context.setBlendMode(.multiply)
        context.setFillColor(red: white.0 - black.0, green: white.1 - black.1, blue: white.2 - black.2, alpha: 1)
        context.fill(rect)
        context.setBlendMode(.plusLighter)
        context.setFillColor(red: black.0, green: black.1, blue: black.2, alpha: 1)
        context.fill(rect)
        context.setBlendMode(.normal)
    }

    /// A fine paper grain that takes the glare off the flat colour.
    static func grain(_ context: CGContext, rect: CGRect, dark: Bool) {
        guard let image = grainImage else { return }
        context.saveGState()
        context.clip(to: rect)
        context.setBlendMode(.softLight)
        context.setAlpha(dark ? 0.35 : 0.55)
        context.draw(image, in: CGRect(x: rect.minX, y: rect.minY, width: 96, height: 96), byTiling: true)
        context.restoreGState()
    }

    private func drawHighlights(_ context: CGContext, dark: Bool) {
        for case let highlight as LibriHighlight in annotations {
            guard let color = highlight.color.cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
                  let c = color.components, c.count >= 4 else { continue }
            let path = CGPath(roundedRect: highlight.bounds, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
            context.saveGState()
            if dark {
                // On a dark page, a multiply highlight disappears; lay the colour over it instead,
                // so the band shows and the light text stays readable through it.
                context.setBlendMode(.normal)
                context.setFillColor(red: c[0], green: c[1], blue: c[2], alpha: min(1, c[3] * 0.95))
            } else {
                // Like a real highlighter: the colour tints the paper and the ink stays dark.
                context.setBlendMode(.multiply)
                context.setFillColor(red: c[0], green: c[1], blue: c[2], alpha: min(1, c[3] * 1.25))
            }
            context.addPath(path)
            context.fillPath()
            context.restoreGState()
        }
    }

    /// 192×192 grey noise, made once.
    static let grainImage: CGImage? = {
        let size = 192
        var generator = SystemRandomNumberGenerator()
        var pixels = [UInt8](repeating: 0, count: size * size)
        for i in pixels.indices { pixels[i] = UInt8(clamping: 104 + Int(generator.next() % 48)) }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: size,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()
}
