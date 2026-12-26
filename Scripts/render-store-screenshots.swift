// Frames, captions and annotates the raw captures from UITests/StoreScreenshots.swift.
// Run through Scripts/store-screenshots.sh, which compiles and calls this.
//
// Usage: render-store-screenshots <raw captures> <output folder> <monkey.svg> [name filter ...]
//
// The look comes from the app icon: green keycaps with a dark outline and a lip, on teal. The
// headline sits on one big keycap and the device slides out from under it, which keeps the
// keyboard large. Annotations point at key positions saved with each capture, not at fixed pixels.
import AppKit
import SwiftUI

// MARK: - Palette and type

private extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }

    static let ink = Color(hex: 0x121417)
    static let monkeyGreen = Color(hex: 0x7CFF8A)
    static let teal = Color(hex: 0x14756C)
    static let deepTeal = Color(hex: 0x0B3F3B)
    static let mist = Color(hex: 0xE6FBE9)
}

private func display(_ size: CGFloat, _ weight: Font.Weight = .heavy) -> Font {
    .system(size: size, weight: weight, design: .rounded)
}

/// The largest size up to `size` at which every line fits, so no headline wraps on its own.
private func fitted(_ text: String, _ size: CGFloat, width: CGFloat) -> CGFloat {
    let base = NSFont.systemFont(ofSize: size, weight: .heavy)
    let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    let widest = text.split(separator: "\n").map {
        (String($0) as NSString).size(withAttributes: [.font: font, .kern: -size * 0.02]).width
    }.max() ?? 0
    return min(size, size * width / max(1, widest) * 0.99)
}

struct Look {
    let ground: Color
    let cap: Color
    let capText: Color

    static let icon = Look(ground: .teal, cap: .monkeyGreen, capText: .ink)
    static let bright = Look(ground: .monkeyGreen, cap: .teal, capText: .white)
    static let night = Look(ground: .deepTeal, cap: .mist, capText: .ink)
}

// MARK: - Captures

struct Capture {
    let image: NSImage
    /// Pixel size of the capture.
    let size: CGSize
    /// Key and control frames, in capture pixels.
    let elements: [String: CGRect]
    /// Where the finger went, in capture pixels.
    let touches: [CGPoint]

    init(_ folder: URL, _ name: String) throws {
        struct Marks: Decodable {
            let scale: CGFloat
            let elements: [String: [CGFloat]]
            let touches: [[CGFloat]]
        }
        let data = try Data(contentsOf: folder.appendingPathComponent("\(name).png"))
        guard let bitmap = NSBitmapImageRep(data: data) else { throw Problem("\(name).png is not an image") }
        size = CGSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        bitmap.size = size
        image = NSImage(size: size)
        image.addRepresentation(bitmap)
        let marks = try JSONDecoder().decode(Marks.self, from: Data(contentsOf: folder.appendingPathComponent("\(name).json")))
        elements = marks.elements.mapValues {
            CGRect(x: $0[0] * marks.scale, y: $0[1] * marks.scale, width: $0[2] * marks.scale, height: $0[3] * marks.scale)
        }
        touches = marks.touches.map { CGPoint(x: $0[0] * marks.scale, y: $0[1] * marks.scale) }
    }

    /// The part of `area` that has something drawn on its background, such as the lines of a message.
    func content(in area: CGRect) -> CGRect {
        guard let bitmap = image.representations.first as? NSBitmapImageRep,
              let background = bitmap.colorAt(x: Int(area.maxX) - 2, y: Int(area.maxY) - 2) else { return area }
        var found = CGRect.null
        for y in stride(from: Int(area.minY), to: Int(area.maxY), by: 2) {
            for x in stride(from: Int(area.minX), to: Int(area.maxX), by: 2) {
                guard let color = bitmap.colorAt(x: x, y: y) else { continue }
                let difference = abs(color.redComponent - background.redComponent)
                    + abs(color.greenComponent - background.greenComponent) + abs(color.blueComponent - background.blueComponent)
                if difference > 0.3 { found = found.union(CGRect(x: x, y: y, width: 2, height: 2)) }
            }
        }
        return found.isNull ? area : found
    }

    subscript(_ id: String) -> CGRect {
        guard let rect = elements[id] else {
            fatalError("The capture has no \(id). It has \(elements.keys.sorted().joined(separator: ", "))")
        }
        return rect
    }
}

struct Problem: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

// MARK: - Building blocks

/// A keycap like the ones in the icon: a face, a dark outline and a lip below it.
struct Keycap: View {
    let color: Color
    let radius: CGFloat
    let line: CGFloat
    let lip: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            shape.fill(color).overlay(shape.fill(Color.black.opacity(0.16)))
                .overlay(shape.strokeBorder(Color.ink, lineWidth: line))
                .offset(y: lip)
            shape.fill(color).overlay(shape.strokeBorder(Color.ink, lineWidth: line))
        }
    }
}

/// A short label on a keycap.
struct Callout: View {
    let text: String
    let size: CGFloat
    var color = Color.monkeyGreen
    var textColor = Color.ink

    var body: some View {
        Text(text)
            .font(display(size, .bold))
            .foregroundStyle(textColor)
            .multilineTextAlignment(.center)
            .lineSpacing(-size * 0.04)
            .fixedSize()
            .padding(.horizontal, size * 0.62)
            .padding(.vertical, size * 0.4)
            .background(Keycap(color: color, radius: size * 0.55, line: size * 0.11, lip: size * 0.2))
    }
}

/// Shows where a finger is touching the screen.
struct Finger: View {
    let size: CGFloat
    var body: some View {
        Circle().fill(Color.ink.opacity(0.14))
            .overlay(Circle().strokeBorder(Color.white, lineWidth: size * 0.07))
            .overlay(Circle().inset(by: -size * 0.035).strokeBorder(Color.ink, lineWidth: size * 0.05))
            .frame(width: size, height: size)
    }
}

/// A curved pointer that ends in a dot.
struct Pointer: View {
    let from: CGPoint
    let to: CGPoint
    var bend: CGFloat = 0
    let width: CGFloat
    /// Green with a dark edge, for captures in dark mode.
    var onDark = false

    var body: some View {
        let middle = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        let length = max(1, hypot(to.x - from.x, to.y - from.y))
        let control = CGPoint(x: middle.x - (to.y - from.y) / length * bend, y: middle.y + (to.x - from.x) / length * bend)
        let line = Path { path in
            path.move(to: from)
            path.addQuadCurve(to: to, control: control)
        }
        let color = onDark ? Color.monkeyGreen : .ink, edge = onDark ? Color.ink : .white
        ZStack {
            line.stroke(edge, style: StrokeStyle(lineWidth: width * 2.2, lineCap: .round))
            Circle().fill(edge).frame(width: width * 4.6, height: width * 4.6).position(to)
            line.stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
            Circle().fill(color).frame(width: width * 3.2, height: width * 3.2).position(to)
        }
    }
}

/// An outline around something on screen.
struct Highlight: View {
    let rect: CGRect
    let line: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(rect.height * 0.36, line * 5), style: .continuous)
        ZStack {
            shape.strokeBorder(Color.ink, lineWidth: line * 2)
            shape.inset(by: line * 0.5).strokeBorder(Color.monkeyGreen, lineWidth: line)
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
    }
}

/// An arrow for a drag along the keyboard.
struct Drag: View {
    let from: CGPoint
    let to: CGPoint
    let width: CGFloat

    var body: some View {
        let direction: CGFloat = to.x > from.x ? 1 : -1
        let arrow = Path { path in
            path.move(to: from)
            path.addLine(to: to)
            path.move(to: CGPoint(x: to.x - width * 2 * direction, y: to.y - width * 2))
            path.addLine(to: to)
            path.addLine(to: CGPoint(x: to.x - width * 2 * direction, y: to.y + width * 2))
        }
        ZStack {
            arrow.stroke(Color.ink, style: StrokeStyle(lineWidth: width * 1.9, lineCap: .round, lineJoin: .round))
            arrow.stroke(Color.monkeyGreen, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
    }
}

/// The icon's monkey, whose eyes are two keycaps.
struct Monkey: View {
    let image: NSImage
    let width: CGFloat
    /// The artwork fills 794 of the drawing's 1024 units, from 115 to 909.
    var body: some View {
        Image(nsImage: image).resizable().interpolation(.high)
            .frame(width: width * 1024 / 794, height: width * 1024 / 794)
    }
}

// MARK: - Page

struct Format {
    let canvas: CGSize
    /// Width of the screen on the page.
    let screenWidth: CGFloat
    let bottom: CGFloat
    let corner: CGFloat
    let capHeight: CGFloat
    let headline: CGFloat
    let callout: CGFloat

    var portrait: Bool { canvas.width < canvas.height }
    var line: CGFloat { callout * 0.13 }
    var bezel: CGFloat { callout * 0.36 }

    static let phone = Format(canvas: CGSize(width: 1320, height: 2868), screenWidth: 1168, bottom: 78, corner: 156,
                              capHeight: 704, headline: 152, callout: 60)
    static let medium = Format(canvas: CGSize(width: 1206, height: 2622), screenWidth: 1067, bottom: 71, corner: 143,
                               capHeight: 644, headline: 139, callout: 55)
    static let pad = Format(canvas: CGSize(width: 2752, height: 2064), screenWidth: 2440, bottom: 78, corner: 66,
                            capHeight: 462, headline: 172, callout: 68)
    static let duo = Format(canvas: CGSize(width: 2853, height: 2007), screenWidth: 2420, bottom: 78, corner: 150,
                            capHeight: 452, headline: 172, callout: 70)
}

/// Maps capture pixels to the page.
struct Placement {
    let origin: CGPoint
    let scale: CGFloat

    func callAsFunction(_ point: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + point.x * scale, y: origin.y + point.y * scale)
    }

    func callAsFunction(_ rect: CGRect) -> CGRect {
        CGRect(origin: self(rect.origin), size: CGSize(width: rect.width * scale, height: rect.height * scale))
    }
}

struct Device: View {
    let capture: Capture
    let place: Placement
    let corner: CGFloat
    let bezel: CGFloat

    var body: some View {
        let rect = place(CGRect(origin: .zero, size: capture.size))
        let body = RoundedRectangle(cornerRadius: corner + bezel, style: .continuous)
        ZStack {
            body.fill(Color.ink)
                .overlay(body.strokeBorder(Color.white.opacity(0.22), lineWidth: bezel * 0.14))
                .frame(width: rect.width + bezel * 2, height: rect.height + bezel * 2)
                .compositingGroup()
                .shadow(color: .black.opacity(0.3), radius: bezel * 1.6, y: bezel * 1.1)
            Image(nsImage: capture.image).resizable().interpolation(.high)
                .frame(width: rect.width, height: rect.height)
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        }
        .position(x: rect.midX, y: rect.midY)
    }
}

/// Marks what needs MonkeyBoard Pro, as App Review asks of screenshots.
struct ProBadge: View {
    let size: CGFloat
    let look: Look
    var body: some View {
        Text("With MonkeyBoard Pro")
            .font(display(size, .bold))
            .foregroundStyle(look.cap)
            .padding(.horizontal, size * 0.7)
            .padding(.vertical, size * 0.32)
            .background(Capsule().fill(look.capText))
    }
}

struct Caption {
    let title: String
    let detail: String

    // Newlines mark the preferred break on portrait screens.
    func title(for format: Format) -> String {
        format.portrait ? title : title.replacingOccurrences(of: "\n", with: " ")
    }
}

struct CaptionView: View {
    let caption: Caption
    let format: Format
    let width: CGFloat
    let pro: Bool

    var body: some View {
        let small = format.portrait
        let title = caption.title(for: format)
        let sub = caption.detail
        let size = fitted(title, format.headline * (small ? 0.91 : pro ? 0.84 : 0.98), width: width)
        let detail = fitted(sub, format.callout * (small ? 0.95 : 1.08), width: width)
        VStack(spacing: format.callout * 0.39) {
            Text(title).font(display(size)).tracking(-size * 0.026).lineSpacing(-size * 0.12)
            Text(sub).font(display(detail, .semibold)).lineSpacing(-detail * 0.04)
        }
        .multilineTextAlignment(.center)
        .fixedSize()
    }
}

struct HeadlineCap: View {
    let text: Caption
    let pro: Bool
    let look: Look
    let format: Format

    var body: some View {
        let lip = format.callout * 0.5
        let width = format.canvas.width - format.callout * 2.4
        ZStack(alignment: .bottom) {
            Keycap(color: look.cap, radius: format.callout * 1.7, line: format.line * 1.5, lip: lip)
                .frame(width: format.canvas.width + format.line * 6, height: format.capHeight + 400)
                .compositingGroup()
                .shadow(color: .black.opacity(0.28), radius: format.callout * 0.5, y: format.callout * 0.7)
            VStack(spacing: format.callout * 0.38) {
                CaptionView(caption: text, format: format, width: width, pro: pro)
                    .foregroundStyle(look.capText)
                if pro { ProBadge(size: format.callout * 0.72, look: look) }
            }
            .frame(width: format.canvas.width, height: format.capHeight - format.callout * 0.5)
            .padding(.bottom, format.callout * 0.1)
        }
        .frame(width: format.canvas.width, height: format.capHeight, alignment: .bottom)
    }
}

/// A headline, a device, and whatever points at it.
struct Page<Notes: View>: View {
    let headline: Caption
    var pro = false
    let look: Look
    let format: Format
    let capture: Capture
    @ViewBuilder let notes: (Placement) -> Notes

    static func placement(_ format: Format, _ capture: Capture) -> Placement {
        let scale = format.screenWidth / capture.size.width
        return Placement(origin: CGPoint(
            x: (format.canvas.width - format.screenWidth) / 2,
            y: format.canvas.height - format.bottom - capture.size.height * scale
        ), scale: scale)
    }

    var body: some View {
        let place = Self.placement(format, capture)
        ZStack(alignment: .topLeading) {
            look.ground
            Device(capture: capture, place: place, corner: format.corner, bezel: format.bezel)
            HeadlineCap(text: headline, pro: pro, look: look, format: format)
            notes(place)
        }
    }
}

// MARK: - Shots

@MainActor
struct Shots {
    let raw: URL
    let output: URL
    let monkey: NSImage
    /// Only files whose name contains all of these.
    let filters: [String]

    private func wants(_ file: String) -> Bool {
        filters.allSatisfy { $0.isEmpty || file.contains($0) }
    }

    func capture(_ device: String, _ name: String) throws -> Capture {
        try Capture(raw.appendingPathComponent(device), name)
    }

    func save(_ name: String, _ size: CGSize, _ view: some View) throws {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped().environment(\.colorScheme, .light))
        renderer.scale = 1
        renderer.isOpaque = true
        guard let image = renderer.cgImage, image.width == Int(size.width), image.height == Int(size.height),
              // App Store Connect rejects an alpha channel.
              let page = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Problem("Couldn't render \(name)") }
        page.draw(image, in: CGRect(origin: .zero, size: size))
        let data = NSBitmapImageRep(cgImage: page.makeImage()!).representation(using: .png, properties: [:])!
        try data.write(to: output.appendingPathComponent("\(name).png"))
        print("\(name).png")
    }

    /// The first thing people see: the icon's monkey looking over its keycap.
    func symbols(_ file: String, _ device: String, _ format: Format, _ headline: Caption, monkeyWidth: CGFloat) throws {
        guard wants(file) else { return }
        let capture = try capture(device, "symbols")
        let rise = monkeyWidth * 0.46
        let hero = Format(canvas: format.canvas, screenWidth: format.screenWidth * (format.portrait ? 0.92 : 0.86),
                          bottom: format.bottom, corner: format.corner * 0.92, capHeight: format.capHeight * (format.portrait ? 0.88 : 0.94),
                          headline: format.headline, callout: format.callout)
        let place = Page<EmptyView>.placement(hero, capture)
        let look = Look.icon
        let popup = place(capture["key.k"])
        let dollar = place(capture["key.d"])
        let size = format.callout
        let capTop = rise + size * 0.9
        let held = place(capture["key.m"])
        let notes = place(capture["editor"]).maxY - size
        let hold = CGPoint(x: min(popup.midX - size, format.canvas.width - size * 5), y: notes - size * 2.4)
        let dollarLabel = CGPoint(x: max(dollar.midX, place.origin.x + size * 5.2), y: notes)
        try save(file, format.canvas, ZStack(alignment: .topLeading) {
            look.ground
            Device(capture: capture, place: place, corner: hero.corner, bezel: hero.bezel)
            Monkey(image: monkey, width: monkeyWidth)
                .position(x: format.canvas.width / 2, y: capTop - rise + monkeyWidth * 0.394)
            Keycap(color: look.cap, radius: size * 1.4, line: format.line * 1.5, lip: size * 0.5)
                .frame(width: format.canvas.width - size * 1.6, height: hero.capHeight - size)
                .compositingGroup()
                .shadow(color: .black.opacity(0.28), radius: size * 0.5, y: size * 0.7)
                .overlay {
                    CaptionView(caption: headline, format: format, width: format.canvas.width - size * 3.6, pro: false)
                        .offset(y: -size * 0.21)
                        .foregroundStyle(look.capText)
                }
                .position(x: format.canvas.width / 2, y: capTop + (hero.capHeight - size) / 2)
            Pointer(from: hold, to: CGPoint(x: popup.midX, y: popup.minY - size * 0.05), bend: -size * 0.4, width: format.line)
            Pointer(from: dollarLabel,
                    to: CGPoint(x: dollar.maxX - dollar.width * 0.17, y: dollar.minY - format.line * 0.65),
                    width: format.line)
            Finger(size: held.height * 1.12).position(held.center)
            Callout(text: "Hold M for ?", size: size).position(hold)
            Callout(text: "Hold D for $", size: size).position(dollarLabel)
        })
    }

    func swipe(_ file: String, _ device: String, _ format: Format, _ headline: Caption) throws {
        guard wants(file) else { return }
        let capture = try capture(device, "swipe")
        let size = format.callout
        try save(file, format.canvas, Page(headline: headline, look: .bright, format: format, capture: capture) { place in
            let start = place(capture.touches.first!), end = place(capture.touches.last!)
            let space = place(capture["key.space"])
            let key = place(capture["key.c"])
            let label = CGPoint(x: end.x + size * 3.2, y: place(capture["editor"]).maxY - size)
            Pointer(from: CGPoint(x: label.x - size * 1.4, y: label.y), to: CGPoint(x: end.x + key.height * 0.42, y: end.y - key.height * 0.42),
                    bend: size * 0.4, width: format.line)
            Finger(size: key.height * 1.12).position(end)
            Callout(text: "Lift here for “coffee”", size: size).position(label)
            Pointer(from: CGPoint(x: start.x + size * 1.6, y: space.midY), to: CGPoint(x: start.x, y: key.maxY - key.height * 0.08),
                    bend: -size * 0.3, width: format.line)
            Callout(text: "Start on C", size: size * 0.86).position(x: start.x + size * 3, y: space.midY)
        })
    }

    func autocorrect(_ file: String, _ device: String, _ format: Format, _ headline: Caption) throws {
        guard wants(file) else { return }
        let capture = try capture(device, "autocorrect")
        let size = format.callout
        try save(file, format.canvas, Page(headline: headline, look: .icon, format: format, capture: capture) { place in
            let fix = place(capture["completion.1"])
            let delete = place(capture["key.delete"])
            let space = place(capture.elements["key.space.right"] ?? capture["key.space"])
            let label = CGPoint(x: min(fix.midX, place(capture["editor"]).maxX - size * 7), y: place(capture["editor"]).maxY - size * 1.4)
            Highlight(rect: fix.insetBy(dx: -size * 0.08, dy: size * 0.02), line: format.line * 0.8)
            Pointer(from: CGPoint(x: fix.midX, y: label.y), to: CGPoint(x: fix.midX, y: fix.minY - size * 0.1), width: format.line)
            Callout(text: "Press space and “misatkee”\nbecomes “mistake”", size: size).position(label)
            Pointer(from: CGPoint(x: space.midX, y: space.midY), to: CGPoint(x: delete.midX, y: delete.maxY - delete.height * 0.12),
                    bend: size * 0.5, width: format.line)
            Callout(text: "Delete undoes it", size: size * 0.86).position(space.center)
        })
    }

    func dictation(_ file: String, _ device: String, _ format: Format, _ headline: Caption) throws {
        guard wants(file) else { return }
        let capture = try capture(device, "dictation"), after = try self.capture(device, "dictation.after")
        let size = format.callout
        try save(file, format.canvas, Page(headline: headline, pro: true, look: .night, format: format, capture: capture) { place in
            let said = place(capture["dictation.transcript"]), editor = place(capture["editor"])
            // The message after tapping Insert, cut from the capture of that moment.
            let text = after.content(in: after["editor"].divided(atDistance: after["editor"].width - 270, from: .minXEdge).slice)
            let wide = format.canvas.width > format.canvas.height
            let scale = place.scale * (wide ? 1.7 : 1.12)
            let padding = size * 0.62
            let card = CGSize(width: text.width * scale + padding * 2, height: text.height * scale + padding * 2)
            let shape = RoundedRectangle(cornerRadius: size * 0.6, style: .continuous)
            let middle = CGPoint(x: format.canvas.width / 2, y: wide
                ? (format.capHeight + editor.maxY + size * 1.6) / 2 : editor.maxY - card.height / 2 - size * 0.4)
            let line = max(said.minX + said.width * 0.13, middle.x - card.width / 2 + size * 0.9)
            let box = place(capture["dictation.mode"]).maxY + size * 0.25
            Pointer(from: CGPoint(x: line, y: box), to: CGPoint(x: line, y: middle.y + card.height / 2 + size * 0.1),
                    width: format.line)
            Crop(capture: after, rect: text, scale: scale)
                .padding(padding)
                .background(shape.fill(Color.white))
                .overlay(shape.strokeBorder(Color.ink, lineWidth: format.line))
                .compositingGroup()
                .shadow(color: .black.opacity(0.22), radius: size * 0.4, y: size * 0.3)
                .position(middle)
            Callout(text: "What it types", size: size * 0.86)
                .position(x: middle.x, y: middle.y - card.height / 2 - size * 0.5)
            Callout(text: "What you say", size: size * 0.86).position(x: said.midX, y: said.maxY - size * 0.5)
        })
    }

    /// Real keyboards in different palettes, stacked like cards.
    func themes(_ file: String, _ device: String, _ format: Format, _ headline: Caption, _ themes: [String]) throws {
        guard wants(file) else { return }
        let captures = try themes.map { try capture(device, "theme.\($0)") }
        let size = format.callout
        let look = Look.icon
        let width = format.canvas.width * 0.98
        try save(file, format.canvas, ZStack(alignment: .topLeading) {
            look.ground
            ForEach(Array(captures.enumerated()), id: \.offset) { index, capture in
                let top = capture["completion.1"].minY - capture["key.1"].height * 0.35
                let bottom = capture["key.space"].maxY + capture["key.1"].height * 0.3
                let slice = CGRect(x: 0, y: top, width: capture.size.width, height: bottom - top)
                let scale = width / slice.width
                let height = slice.height * scale
                let first = format.capHeight + size * 1.2
                let last = format.canvas.height - height - size * 0.9
                let y = first + (last - first) * CGFloat(index) / CGFloat(captures.count - 1)
                let shape = RoundedRectangle(cornerRadius: size * 0.9, style: .continuous)
                Crop(capture: capture, rect: slice, scale: scale)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Color.ink, lineWidth: format.line))
                    .shadow(color: .black.opacity(0.35), radius: size * 0.6, y: -size * 0.1)
                    .position(x: format.canvas.width / 2, y: y + height / 2)
            }
            HeadlineCap(text: headline, pro: true, look: look, format: format)
            let front = captures.last!
            let split = front.elements["key.space.right"] != nil
            let space = front["key.space"], scale = width / front.size.width
            // On the space bar, or between its halves on a split keyboard, so it hides no letters.
            Callout(text: "Hundreds more to import", size: size * (split ? 0.86 : 1))
                .position(x: split ? format.canvas.width / 2 : space.midX * scale + format.canvas.width * 0.01,
                          y: format.canvas.height - size * 0.9 - (space.height / 2 + front["key.1"].height * 0.3) * scale)
        })
    }

    func privacy(_ file: String, _ device: String, _ format: Format, _ headline: Caption) throws {
        guard wants(file) else { return }
        let capture = try capture(device, "privacy")
        let size = format.callout
        try save(file, format.canvas, Page(headline: headline, look: .bright, format: format, capture: capture) { place in
            let bar = place(capture["completion.1"]), space = place(capture["key.space"])
            let label = CGPoint(x: min(bar.midX, place(capture["editor"]).maxX - size * 7.6), y: place(capture["editor"]).maxY - size * 1.4)
            Highlight(rect: place(capture["completion.0"].union(capture["completion.2"])).insetBy(dx: -size * 0.1, dy: 0),
                      line: format.line * 0.8)
            Pointer(from: CGPoint(x: bar.midX, y: label.y), to: CGPoint(x: bar.midX, y: bar.minY - size * 0.1), width: format.line,
                    onDark: true)
            Callout(text: "Suggestions, swipes and speech\nrun on this device", size: size * 0.94).position(label)
            // Between the halves of a split keyboard, or on the space bar.
            Callout(text: "No ads or tracking", size: size * 0.86)
                .position(x: capture.elements["key.space.right"] == nil ? space.midX : format.canvas.width / 2, y: space.midY)
        })
    }

    func oneHanded(_ file: String, _ device: String, _ format: Format, _ headline: Caption) throws {
        guard wants(file) else { return }
        let capture = try capture(device, "onehanded")
        let size = format.callout
        try save(file, format.canvas, Page(headline: headline, look: .night, format: format, capture: capture) { place in
            let q = place(capture["key.q"]), bar = place(capture["completion.0"]), p = place(capture["key.p"])
            Drag(from: CGPoint(x: q.minX + size, y: bar.midY - size * 2), to: CGPoint(x: p.maxX - size * 0.6, y: bar.midY - size * 2),
                 width: format.line * 1.8)
            Callout(text: "Swipe the toolbar to dock\nthe keys left or right", size: size)
                .position(x: format.canvas.width / 2, y: place(capture["editor"]).maxY - size * 1.6)
        })
    }

    func clipboard(_ file: String, _ device: String, _ format: Format, _ headline: Caption) throws {
        guard wants(file) else { return }
        let capture = try capture(device, "clipboard")
        let size = format.callout
        try save(file, format.canvas, Page(headline: headline, pro: true, look: .icon, format: format, capture: capture) { place in
            let row = place(capture["clipboard.item.1"])
            let label = CGPoint(x: format.canvas.width / 2, y: place(capture["editor"]).maxY - size)
            Highlight(rect: row.insetBy(dx: size * 0.2, dy: size * 0.02), line: format.line * 0.8)
            Pointer(from: label, to: CGPoint(x: row.midX, y: row.minY), width: format.line, onDark: true)
            Callout(text: "Hold Paste, then tap a clip", size: size).position(label)
        })
    }

    /// The Duo open and closed, side by side at their true relative size.
    func folding(_ file: String, _ format: Format, _ headline: Caption) throws {
        guard wants(file) else { return }
        let open = try capture("duo", "unfolded"), closed = try capture("duo", "folded")
        let size = format.callout
        let look = Look.night
        let scale: CGFloat = 0.605
        let bottom = format.canvas.height - format.bottom
        let gap = size * 1.9
        let total = (open.size.width + closed.size.width) * scale + gap
        let left = (format.canvas.width - total) / 2
        let openPlace = Placement(origin: CGPoint(x: left, y: bottom - open.size.height * scale), scale: scale)
        let closedPlace = Placement(origin: CGPoint(x: left + open.size.width * scale + gap, y: bottom - closed.size.height * scale), scale: scale)
        try save(file, format.canvas, ZStack(alignment: .topLeading) {
            look.ground
            Device(capture: open, place: openPlace, corner: 105, bezel: format.bezel)
            Device(capture: closed, place: closedPlace, corner: 105, bezel: format.bezel)
            HeadlineCap(text: headline, pro: false, look: look, format: format)
            let g = openPlace(open["key.g"]), g2 = openPlace(open["key.g.right"])
            let label = CGPoint(x: (g.midX + g2.midX) / 2, y: g.midY - size * 4.2)
            Pointer(from: label, to: CGPoint(x: g.midX, y: g.midY - g.height * 0.4), bend: size * 0.4, width: format.line)
            Pointer(from: label, to: CGPoint(x: g2.midX, y: g2.midY - g2.height * 0.4), bend: -size * 0.4, width: format.line)
            Callout(text: "G and V on both sides", size: size * 0.8).position(label)
        })
    }

    func renderAll() throws {
        // Back to front.
        let palettes = [
            "light.iterm2-catppuccin-latte", "dark.iterm2-nord", "light.iterm2-iterm2-solarized-light",
            "dark.iterm2-gruvbox-dark", "dark.iterm2-dracula"
        ]
        let price = Caption(title: "6 bananas\nfor $3?", detail: "Type it all without leaving the letters.")
        let coffee = Caption(title: "One coffee.\nOne swipe.", detail: "Slide through the letters. Lift to type.")
        let splitSwipe = Caption(title: coffee.title, detail: "Swipe a whole word across the gap.")
        let typo = Caption(title: "Nice misatkee.", detail: "See the fix before you press Space.")
        let speech = Caption(title: "Friday. Wait.\nThursday.", detail: "Correct yourself out loud as you dictate.")
        let colors = Caption(title: "Ripe for a change?", detail: "Pick separate colors for light and dark.")
        let secret = Caption(title: "We won’t tell\nGrandma.", detail: "What you type stays between you and your app.")
        let reach = Caption(title: "One hand full\nof bananas.", detail: "Bring the keys within reach of one thumb.")
        let clips = Caption(title: "Where are we\nmeeting? Again?", detail: "Save up to 20 clips on your device.")
        let fold = Caption(title: "Big phone.\nSame two thumbs.", detail: "Unfold to split the keys. Fold to bring them back.")

        let phones: [(String, String, Format, CGFloat)] = [
            ("iphone", "iphone_6_9", .phone, 620),
            ("medium", "iphone_6_3", .medium, 566)
        ]
        for (device, suffix, format, monkeyWidth) in phones {
            try symbols("01_\(suffix)", device, format, price, monkeyWidth: monkeyWidth)
            try swipe("02_\(suffix)", device, format, coffee)
            try autocorrect("03_\(suffix)", device, format, typo)
            try dictation("04_\(suffix)", device, format, speech)
            try themes("05_\(suffix)", device, format, colors, palettes)
            try privacy("06_\(suffix)", device, format, secret)
            try oneHanded("07_\(suffix)", device, format, reach)
            try clipboard("08_\(suffix)", device, format, clips)
        }

        let widePalettes = Array(palettes.suffix(4))
        try symbols("01_ipad_13", "ipad", .pad, price, monkeyWidth: 564)
        try swipe("02_ipad_13", "ipad", .pad, splitSwipe)
        try autocorrect("03_ipad_13", "ipad", .pad, typo)
        try dictation("04_ipad_13", "ipad", .pad, speech)
        try themes("05_ipad_13", "ipad", .pad, colors, widePalettes)
        try privacy("06_ipad_13", "ipad", .pad, secret)

        try folding("01_iphone_duo", .duo, fold)
        try symbols("02_iphone_duo", "duo", .duo, price, monkeyWidth: 504)
        try swipe("03_iphone_duo", "duo", .duo, splitSwipe)
        try autocorrect("04_iphone_duo", "duo", .duo, typo)
        try dictation("05_iphone_duo", "duo", .duo, speech)
        try themes("06_iphone_duo", "duo", .duo, colors, widePalettes)
        try privacy("07_iphone_duo", "duo", .duo, secret)
        try clipboard("08_iphone_duo", "duo", .duo, clips)
    }
}

/// Part of a capture, scaled.
struct Crop: View {
    let capture: Capture
    let rect: CGRect
    let scale: CGFloat

    var body: some View {
        Image(nsImage: capture.image).resizable().interpolation(.high)
            .frame(width: capture.size.width * scale, height: capture.size.height * scale)
            .offset(x: -rect.minX * scale, y: -rect.minY * scale)
            .frame(width: rect.width * scale, height: rect.height * scale, alignment: .topLeading)
            .clipped()
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

@main
struct RenderStoreScreenshots {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count >= 4, let monkey = NSImage(contentsOfFile: arguments[3]) else {
            FileHandle.standardError.write(Data("Usage: render-store-screenshots <raw> <output> <monkey.svg> [name filter ...]\n".utf8))
            exit(2)
        }
        do {
            let output = URL(fileURLWithPath: arguments[2])
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try Shots(raw: URL(fileURLWithPath: arguments[1]), output: output, monkey: monkey,
                      filters: Array(arguments.dropFirst(4))).renderAll()
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
    }
}
