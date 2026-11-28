import AppKit

enum DimensionToolIcon: String, CaseIterable {
  case distance, segmentLength, radius, diameter

  private static let images: [Self: NSImage] = {
    // The distributed app stages SwiftPM bundles beside its executable.
    let packagedBundle = Bundle.main.executableURL?.deletingLastPathComponent()
      .appendingPathComponent("KawaCAD_KawaCADApp.bundle")
    let bundle = packagedBundle.flatMap(Bundle.init(url:)) ?? .module
    return Dictionary(
      uniqueKeysWithValues: allCases.compactMap { icon in
        guard let url = bundle.url(forResource: "dimension-\(icon.rawValue)", withExtension: "svg"),
          let image = NSImage(contentsOf: url)
        else { return nil }
        return (icon, image)
      })
  }()

  /// Both the palette and the canvas supply a flipped drawing context.
  func draw(in context: CGContext, rect: CGRect, color: CGColor) {
    guard let image = Self.images[self] else { return }
    context.saveGState()
    defer { context.restoreGState() }
    context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    image.draw(
      in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    NSGraphicsContext.restoreGraphicsState()
    context.setBlendMode(.sourceIn)
    context.setFillColor(color)
    context.fill(rect)
    context.endTransparencyLayer()
  }
}
