import SwiftUI

/// Colours of the tool tiles: a light card and a strong icon square per tool.
struct ToolColor {
    let card: Color
    let top: Color
    let bottom: Color

    static let blue = ToolColor(card: Color(hex: 0xEFF6FF), top: Color(hex: 0x3B82F6), bottom: Color(hex: 0x1D4ED8))
    static let green = ToolColor(card: Color(hex: 0xECFDF5), top: Color(hex: 0x34D399), bottom: Color(hex: 0x059669))
    static let orange = ToolColor(card: Color(hex: 0xFFF7ED), top: Color(hex: 0xFB923C), bottom: Color(hex: 0xEA580C))
    static let purple = ToolColor(card: Color(hex: 0xFAF5FF), top: Color(hex: 0xA78BFA), bottom: Color(hex: 0x7C3AED))
    static let pink = ToolColor(card: Color(hex: 0xFDF2F8), top: Color(hex: 0xF472B6), bottom: Color(hex: 0xDB2777))
    static let indigo = ToolColor(card: Color(hex: 0xEEF2FF), top: Color(hex: 0x818CF8), bottom: Color(hex: 0x4F46E5))
    static let teal = ToolColor(card: Color(hex: 0xF0FDFA), top: Color(hex: 0x2DD4BF), bottom: Color(hex: 0x0D9488))

    var gradient: LinearGradient {
        LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

enum Brand {
    static var gradient: LinearGradient {
        LinearGradient(colors: [Palette.blueBright, Palette.blueDark], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static var heroGradient: LinearGradient {
        LinearGradient(colors: [Color(hex: 0x3B82F6), Color(hex: 0x1E40AF)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// The Scanly mark: a dark blue page inside four blue scan corners, on a pale blue rounded square.
/// tools/make-icon.mjs draws the same shapes for the app icon.
struct BrandMark: View {
    var side: CGFloat = 44

    var body: some View {
        Canvas { context, size in
            let unit: CGFloat = size.width / 100
            var ctx = context
            ctx.scaleBy(x: unit, y: unit)
            // Four scan corners, one drawn and turned round the middle.
            for turn in 0..<4 {
                var part = ctx
                part.translateBy(x: 50, y: 50)
                part.rotate(by: .degrees(Double(turn) * 90))
                var corner = Path()
                corner.move(to: CGPoint(x: -30, y: -15))
                corner.addLine(to: CGPoint(x: -30, y: -24))
                corner.addQuadCurve(to: CGPoint(x: -24, y: -30), control: CGPoint(x: -30, y: -30))
                corner.addLine(to: CGPoint(x: -15, y: -30))
                part.stroke(corner, with: .color(Palette.blue), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
            }
            // The page with its folded corner.
            var page = Path()
            page.move(to: CGPoint(x: 37, y: 30))
            page.addLine(to: CGPoint(x: 55, y: 30))
            page.addLine(to: CGPoint(x: 65, y: 40))
            page.addLine(to: CGPoint(x: 65, y: 66))
            page.addQuadCurve(to: CGPoint(x: 61, y: 70), control: CGPoint(x: 65, y: 70))
            page.addLine(to: CGPoint(x: 39, y: 70))
            page.addQuadCurve(to: CGPoint(x: 35, y: 66), control: CGPoint(x: 35, y: 70))
            page.addLine(to: CGPoint(x: 35, y: 32))
            page.addQuadCurve(to: CGPoint(x: 37, y: 30), control: CGPoint(x: 35, y: 30))
            page.closeSubpath()
            ctx.fill(page, with: .color(Palette.blueDeep))
            var fold = Path()
            fold.move(to: CGPoint(x: 55, y: 30))
            fold.addLine(to: CGPoint(x: 55, y: 40))
            fold.addLine(to: CGPoint(x: 65, y: 40))
            fold.closeSubpath()
            ctx.fill(fold, with: .color(Color(hex: 0x93C5FD)))
            // Two text lines.
            ctx.fill(Path(roundedRect: CGRect(x: 41, y: 47, width: 18, height: 5), cornerRadius: 2.5), with: .color(Color.white))
            ctx.fill(Path(roundedRect: CGRect(x: 41, y: 57, width: 13, height: 5), cornerRadius: 2.5), with: .color(Color.white))
        }
        .frame(width: side, height: side)
        .background(Palette.blueTint, in: RoundedRectangle(cornerRadius: side * 0.24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: side * 0.24, style: .continuous)
                .strokeBorder(Palette.blueMist, lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

/// The name as it is written beside the mark: "Scan" in ink and "ly" in blue. Read out as one word.
struct BrandName: View {
    var font: Font = Typo.screenTitle

    var body: some View {
        (Text("Scan").foregroundColor(Palette.ink) + Text("ly").foregroundColor(Palette.blue))
            .font(font)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityLabel("Scanly")
    }
}

/// A small picture for empty lists: two sheets of paper on a soft blue shape, with a few sparks.
struct EmptyArt: View {
    var width: CGFloat = 210
    /// A star on the front sheet (Favorites) instead of the scan corners.
    var star: Bool = false

    var body: some View {
        Canvas { context, size in
            let unit: CGFloat = size.width / 210
            var ctx = context
            ctx.scaleBy(x: unit, y: unit)
            ctx.fill(Path(ellipseIn: CGRect(x: 25, y: 10, width: 160, height: 140)), with: .color(Palette.blueTint))
            ctx.fill(Path(ellipseIn: CGRect(x: 150, y: 14, width: 34, height: 34)), with: .color(Palette.blueLight))
            ctx.fill(Path(ellipseIn: CGRect(x: 22, y: 104, width: 22, height: 22)), with: .color(Palette.blueLight))
            // The sheet at the back, turned a little.
            var back = ctx
            back.translateBy(x: 86, y: 80)
            back.rotate(by: .degrees(-10))
            let backRect = CGRect(x: -38, y: -50, width: 76, height: 100)
            back.fill(Path(roundedRect: backRect, cornerRadius: 10), with: .color(Palette.blueMist))
            // The sheet in front.
            var front = ctx
            front.translateBy(x: 112, y: 84)
            front.rotate(by: .degrees(6))
            let frontRect = CGRect(x: -40, y: -52, width: 80, height: 104)
            front.fill(Path(roundedRect: frontRect.offsetBy(dx: 0, dy: 4), cornerRadius: 11), with: .color(Palette.blue.opacity(0.12)))
            front.fill(Path(roundedRect: frontRect, cornerRadius: 11), with: .color(Color.white))
            front.stroke(Path(roundedRect: frontRect, cornerRadius: 11), with: .color(Palette.blueMist), lineWidth: 1.5)
            front.fill(Path(roundedRect: CGRect(x: -28, y: -38, width: 34, height: 6), cornerRadius: 3), with: .color(Palette.blue))
            front.fill(Path(roundedRect: CGRect(x: -28, y: -24, width: 56, height: 5), cornerRadius: 2.5), with: .color(Palette.soft))
            front.fill(Path(roundedRect: CGRect(x: -28, y: -13, width: 48, height: 5), cornerRadius: 2.5), with: .color(Palette.soft))
            front.fill(Path(roundedRect: CGRect(x: -28, y: -2, width: 54, height: 5), cornerRadius: 2.5), with: .color(Palette.soft))
            front.fill(Path(roundedRect: CGRect(x: -28, y: 9, width: 30, height: 5), cornerRadius: 2.5), with: .color(Palette.soft))
            // The round badge at the sheet's corner.
            front.fill(Path(ellipseIn: CGRect(x: 14, y: 22, width: 40, height: 40)), with: .color(Palette.blue))
            front.stroke(Path(ellipseIn: CGRect(x: 14, y: 22, width: 40, height: 40)), with: .color(Color.white), lineWidth: 3)
            // Sparks.
            ctx.fill(EmptyArt.spark(at: CGPoint(x: 44, y: 40), size: 9), with: .color(Palette.blueSky))
            ctx.fill(EmptyArt.spark(at: CGPoint(x: 176, y: 96), size: 7), with: .color(Palette.blueSky))
            ctx.fill(Path(ellipseIn: CGRect(x: 60, y: 22, width: 6, height: 6)), with: .color(Palette.blueMist))
        }
        .frame(width: width, height: width * 160 / 210)
        .overlay {
            // The badge's glyph, placed over the round badge of the front sheet.
            Image(systemName: star ? "star.fill" : "viewfinder")
                .font(.system(size: width * 0.085, weight: .bold))
                .foregroundStyle(Color.white)
                .offset(x: width * 0.19, y: width * 0.215)
        }
        .accessibilityHidden(true)
    }

    /// A four-point spark.
    static func spark(at center: CGPoint, size: CGFloat) -> Path {
        var path = Path()
        let thin: CGFloat = size * 0.28
        path.move(to: CGPoint(x: center.x, y: center.y - size))
        path.addLine(to: CGPoint(x: center.x + thin, y: center.y - thin))
        path.addLine(to: CGPoint(x: center.x + size, y: center.y))
        path.addLine(to: CGPoint(x: center.x + thin, y: center.y + thin))
        path.addLine(to: CGPoint(x: center.x, y: center.y + size))
        path.addLine(to: CGPoint(x: center.x - thin, y: center.y + thin))
        path.addLine(to: CGPoint(x: center.x - size, y: center.y))
        path.addLine(to: CGPoint(x: center.x - thin, y: center.y - thin))
        path.closeSubpath()
        return path
    }
}

/// The page being scanned, for the blue hero card: a white sheet inside four scan corners.
struct HeroArt: View {
    var body: some View {
        Canvas { context, size in
            let unit: CGFloat = size.width / 120
            var ctx = context
            ctx.scaleBy(x: unit, y: unit)
            ctx.fill(Path(ellipseIn: CGRect(x: 4, y: 10, width: 112, height: 112)), with: .color(Color.white.opacity(0.12)))
            var sheet = ctx
            sheet.translateBy(x: 60, y: 66)
            sheet.rotate(by: .degrees(-7))
            let rect = CGRect(x: -30, y: -40, width: 60, height: 80)
            sheet.fill(Path(roundedRect: rect.offsetBy(dx: 3, dy: 5), cornerRadius: 8), with: .color(Color.black.opacity(0.14)))
            sheet.fill(Path(roundedRect: rect, cornerRadius: 8), with: .color(Color.white))
            sheet.fill(Path(roundedRect: CGRect(x: -20, y: -28, width: 24, height: 5), cornerRadius: 2.5), with: .color(Palette.blue))
            sheet.fill(Path(roundedRect: CGRect(x: -20, y: -16, width: 40, height: 4), cornerRadius: 2), with: .color(Palette.soft))
            sheet.fill(Path(roundedRect: CGRect(x: -20, y: -7, width: 34, height: 4), cornerRadius: 2), with: .color(Palette.soft))
            sheet.fill(Path(roundedRect: CGRect(x: -20, y: 11, width: 38, height: 4), cornerRadius: 2), with: .color(Palette.soft))
            sheet.fill(Path(roundedRect: CGRect(x: -20, y: 20, width: 22, height: 4), cornerRadius: 2), with: .color(Palette.soft))
            sheet.fill(Path(roundedRect: CGRect(x: -38, y: 0, width: 76, height: 4), cornerRadius: 2), with: .color(Color(hex: 0x93C5FD)))
            // Scan corners around the sheet.
            let corner: CGFloat = 14
            let box = CGRect(x: 14, y: 14, width: 92, height: 104)
            var marks = Path()
            marks.move(to: CGPoint(x: box.minX, y: box.minY + corner))
            marks.addLine(to: CGPoint(x: box.minX, y: box.minY))
            marks.addLine(to: CGPoint(x: box.minX + corner, y: box.minY))
            marks.move(to: CGPoint(x: box.maxX - corner, y: box.minY))
            marks.addLine(to: CGPoint(x: box.maxX, y: box.minY))
            marks.addLine(to: CGPoint(x: box.maxX, y: box.minY + corner))
            marks.move(to: CGPoint(x: box.maxX, y: box.maxY - corner))
            marks.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
            marks.addLine(to: CGPoint(x: box.maxX - corner, y: box.maxY))
            marks.move(to: CGPoint(x: box.minX + corner, y: box.maxY))
            marks.addLine(to: CGPoint(x: box.minX, y: box.maxY))
            marks.addLine(to: CGPoint(x: box.minX, y: box.maxY - corner))
            ctx.stroke(marks, with: .color(Color.white), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        }
        .aspectRatio(120.0 / 132.0, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The blue card at the top of Home: the one thing most people came for.
struct ScanHero: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Scan a document")
                        .font(Typo.font(21, .bold))
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.leading)
                    Text("Paper to a clean PDF")
                        .font(Typo.meta)
                        .foregroundStyle(Color.white.opacity(0.88))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    HStack(spacing: 7) {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Start scan")
                            .font(Typo.metaStrong)
                            .lineLimit(1)
                    }
                    .foregroundStyle(Palette.blueDark)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 40)
                    .background(Color.white, in: Capsule())
                    .padding(.top, 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HeroArt()
                    .frame(width: 104)
            }
            .padding(.leading, 20)
            .padding(.trailing, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(Brand.heroGradient, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .shadow(color: Palette.blue.opacity(0.28), radius: 14, y: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Scan a document")
        .accessibilityIdentifier("heroScan")
    }
}
