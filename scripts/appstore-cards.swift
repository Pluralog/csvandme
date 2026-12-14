// App Store screenshot cards: a window screenshot under a headline on the brand color,
// rendered at 2880×1800 (the largest Mac size App Store Connect accepts).
//
//   swift scripts/appstore-cards.swift docs/appstore/cards-en.json <screenshot dir> <output dir>
//
// The JSON lists the cards: [{"shot": "1-large.png", "title": "…", "subtitle": "…"}, …];
// output files are named after the shots. A subtitle too long for one line breaks after “ — ”,
// so every subtitle needs a dash where a break reads well. Colors: ruby #CB2C30 (CSVandMe), see CLAUDE.md.
import AppKit

struct Card: Decodable { let shot: String; let title: String; let subtitle: String }

let args = CommandLine.arguments
guard args.count == 4 else {
    FileHandle.standardError.write("usage: appstore-cards.swift cards.json shots-dir out-dir\n".data(using: .utf8)!)
    exit(1)
}
let cards = try JSONDecoder().decode([Card].self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
let shots = URL(fileURLWithPath: args[2]), out = URL(fileURLWithPath: args[3])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

let W = 2880.0, H = 1800.0
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func centered(_ text: String, font: NSFont, color: NSColor, top: CGFloat, width: CGFloat) -> CGFloat {
    let para = NSMutableParagraphStyle()
    para.alignment = .center
    para.lineBreakMode = .byWordWrapping
    let s = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: para])
    let r = s.boundingRect(with: NSSize(width: width, height: 1000), options: [.usesLineFragmentOrigin])
    s.draw(with: NSRect(x: (W - width) / 2, y: H - top - ceil(r.height), width: width, height: ceil(r.height)),
           options: [.usesLineFragmentOrigin])
    return top + ceil(r.height)
}

for card in cards {
    guard let shot = NSImage(contentsOf: shots.appendingPathComponent(card.shot)),
          let shotRep = shot.representations.first else {
        print("skip \(card.shot): not found"); continue
    }
    // opaque RGB context: App Store Connect rejects screenshots with an alpha channel
    let ctx = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

    // background: ruby, slightly darker towards the bottom
    NSGradient(starting: rgb(0xD5383C), ending: rgb(0x9E1F24))!
        .draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)

    var y = 118.0
    y = centered(card.title, font: .systemFont(ofSize: 124, weight: .bold), color: .white, top: y, width: 2500)
    // A subtitle that needs two lines breaks after its dash (user rule, every language) instead of
    // wherever the words run out.
    let subFont = NSFont.systemFont(ofSize: 56, weight: .regular)
    var subtitle = card.subtitle
    if NSAttributedString(string: subtitle, attributes: [.font: subFont]).size().width > 2300,
       let dash = subtitle.range(of: " — ") {
        subtitle.replaceSubrange(dash, with: " —\n")
    }
    y = centered(subtitle, font: subFont, color: rgb(0xFFFFFF, 0.86), top: y + 28, width: 2300)

    // screenshot: fixed width, runs off the bottom edge
    let px = NSSize(width: shotRep.pixelsWide, height: shotRep.pixelsHigh)
    let sw = 2440.0, sh = sw * px.height / px.width
    let top = max(y + 90, 470)
    let frame = NSRect(x: (W - sw) / 2, y: H - top - sh, width: sw, height: sh)
    let path = NSBezierPath(roundedRect: frame, xRadius: 30, yRadius: 30)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = rgb(0x000000, 0.45)
    shadow.shadowBlurRadius = 70
    shadow.shadowOffset = NSSize(width: 0, height: -24)
    shadow.set()
    NSColor.white.setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    shot.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    rgb(0x000000, 0.18).setStroke()
    path.lineWidth = 2
    path.stroke()

    NSGraphicsContext.restoreGraphicsState()
    let file = out.appendingPathComponent(card.shot)
    let dest = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
    print("→ \(file.path)")
}
