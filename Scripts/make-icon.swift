// Run with DesktudioLogo.swift as in build-app.sh.
func draw(_ px: Int, style: DesktudioLogo.Style) -> Data {
    guard let png = DesktudioLogo.bitmap(pixels: px, style: style)?.representation(using: .png, properties: [:]) else {
        fputs("error: failed to render \(px)x\(px) icon\n", stderr)
        exit(1)
    }
    return png
}

guard CommandLine.arguments.count > 1 else {
    fputs("Usage: cat DesktudioLogo.swift make-icon.swift | swift - <AppIcon.icon|AppIcon.iconset> [--dark]\n", stderr)
    exit(1)
}
let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
// Xcode compiles this layered icon for Finder, the Dock and system icon styles.
if out.hasSuffix(".icon") {
    let icon = URL(fileURLWithPath: out)
    let assets = icon.appendingPathComponent("Assets")
    try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
    try draw(1024, style: .mask).write(to: assets.appendingPathComponent("Sun.png"))

    func solid(_ color: NSColor) -> String {
        "srgb:\(color.redComponent),\(color.greenComponent),\(color.blueComponent),1"
    }
    let olive = solid(DesktudioLogo.olive)
    let citron = solid(DesktudioLogo.citron)
    let recipe = """
    {
      "fill-specializations": [
        {"value": {"solid": "\(citron)"}},
        {"appearance": "dark", "value": {"solid": "\(olive)"}}
      ],
      "groups": [{
        "layers": [{
          "name": "Sun", "image-name": "Sun.png", "glass": false,
          "fill-specializations": [
            {"value": {"solid": "\(olive)"}},
            {"appearance": "dark", "value": {"solid": "\(citron)"}}
          ]
        }],
        "shadow": {"kind": "neutral", "opacity": 0},
        "specular": false,
        "translucency": {"enabled": false, "value": 0.5}
      }],
      "supported-platforms": {"squares": ["macOS"]}
    }
    """
    try Data(recipe.utf8).write(to: icon.appendingPathComponent("icon.json"))
    exit(0)
}

let style: DesktudioLogo.Style = CommandLine.arguments.contains("--dark") ? .dark : .light
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try draw(px, style: style).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
