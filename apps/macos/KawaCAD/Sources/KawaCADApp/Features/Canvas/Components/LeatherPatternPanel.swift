import AppKit
import SwiftUI

struct LeatherPatternPanel: View {
  let preview: LeatherPatternPreview
  let actions: LeatherCanvasEditingActions

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(preview.title).font(.headline)
      Text(preview.message).font(.callout)
        .fixedSize(horizontal: false, vertical: true)
      if let label = preview.valueLabel {
        HStack {
          Text(label).font(.callout)
          TextField(
            label, text: Binding(get: { preview.value }, set: actions.updateLeatherValue)
          )
          .labelsHidden()
          .onSubmit { if preview.canCommit { actions.commitLeatherPattern() } }
        }
      }
      if preview.offersPairedPlacement {
        Button(
          AppStrings.tr("leather.match_hole_count"), action: actions.startPairedStitchPlacement)
      }
      ForEach(preview.directionLabels.indices, id: \.self) { index in
        if let label = preview.directionLabels[index] {
          Button(label) { actions.reverseLeatherDirection(index) }
        }
      }
      HStack {
        Button(AppStrings.tr("leather.cancel"), action: actions.cancelInteraction)
          .keyboardShortcut(.cancelAction)
        if preview.valueLabel != nil {
          Button(AppStrings.tr("leather.place"), action: actions.commitLeatherPattern)
            .disabled(!preview.canCommit)
        }
      }
    }
    .padding(12)
    .frame(width: 300, alignment: .leading)
    .background(.regularMaterial, in: .rect(cornerRadius: 8))
  }
}

extension CanvasDrawing {
  func drawLeatherPatternPreview(in pageRect: CGRect) {
    guard let preview = renderInput.draft.leatherPreview else { return }
    let color = CanvasVisualHierarchy.targetHoveredStroke
    color.setStroke()
    for positions in preview.paths {
      guard let start = positions.first else { continue }
      let path = NSBezierPath()
      path.move(to: canvasPoint(for: start, in: pageRect))
      for position in positions.dropFirst() {
        path.line(to: canvasPoint(for: position, in: pageRect))
      }
      path.lineWidth = 3
      path.stroke()
    }
    for label in preview.numberedPoints {
      let point = canvasPoint(for: label.position, in: pageRect)
      ("\(label.number)" as NSString).draw(
        at: CGPoint(x: point.x + 4, y: point.y + 1),
        withAttributes: [
          .foregroundColor: color,
          .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
        ])
    }
    for position in preview.points {
      let point = canvasPoint(for: position, in: pageRect)
      NSBezierPath(ovalIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)).stroke()
      if let symbol = preview.symbol, !symbol.isEmpty {
        (symbol as NSString).draw(
          at: CGPoint(x: point.x + 5, y: point.y),
          withAttributes: [
            .foregroundColor: color, .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
          ])
      }
    }
  }
}
