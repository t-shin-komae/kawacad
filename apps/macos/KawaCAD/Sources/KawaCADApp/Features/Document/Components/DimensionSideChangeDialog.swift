import SwiftUI

struct DimensionSideChangePreview: Decodable, Identifiable {
  struct Reference: Decodable {
    let start: ModelPoint
    let end: ModelPoint
  }

  struct Change: Decodable {
    let kind: String
    let isRoundHoleCenter: Bool
    let reference: Reference
    let previousReference: Reference
    let before: ModelPoint
    let after: ModelPoint

    var message: String {
      switch kind {
      case "pointLineDistance":
        AppStrings.tr(
          isRoundHoleCenter
            ? "dimension_side_change.hole" : "dimension_side_change.point_line")
      case "horizontalDistance": AppStrings.tr("dimension_side_change.horizontal")
      case "verticalDistance": AppStrings.tr("dimension_side_change.vertical")
      case "circleCenter": AppStrings.tr("dimension_side_change.circle")
      default: AppStrings.tr("dimension_side_change.generic")
      }
    }
  }

  let token: String
  let changes: [Change]
  var id: String { token }

  static func decode(_ error: CoreFailure) -> Self? {
    guard error.code == "dimensionSideChangeRequiresConfirmation",
      let details = error.details,
      let data = try? JSONEncoder().encode(details),
      let preview = try? JSONDecoder().decode(Self.self, from: data),
      !preview.changes.isEmpty
    else { return nil }
    return preview
  }
}

struct DimensionSideChangeDialog: View {
  let preview: DimensionSideChangePreview
  let resolve: (Bool) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(AppStrings.tr("dimension_side_change.title")).font(.headline)
      if preview.changes.count == 1, let change = preview.changes.first {
        Text(change.message).fontWeight(.medium)
      }
      Text(
        AppStrings.tr(
          preview.changes.count == 1 && preview.changes.first?.isRoundHoleCenter == true
            ? "dimension_side_change.hole_message" : "dimension_side_change.message")
      )
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)

      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(Array(preview.changes.enumerated()), id: \.offset) { _, change in
            if preview.changes.count > 1 {
              Text(change.message).fontWeight(.medium)
            }
            HStack(spacing: 12) {
              panel(
                AppStrings.tr("dimension_side_change.before"),
                change.previousReference, change.before, change: change)
              panel(
                AppStrings.tr("dimension_side_change.after"),
                change.reference, change.after, change: change)
            }
          }
        }
      }
      .frame(height: min(CGFloat(preview.changes.count) * 164, 380))

      HStack {
        Spacer()
        Button(AppStrings.tr("common.cancel"), role: .cancel) { resolve(false) }
          .keyboardShortcut(.cancelAction)
        Button(AppStrings.tr("dimension_side_change.accept")) { resolve(true) }
          .keyboardShortcut(.defaultAction)
      }
    }
    .padding(24)
    .frame(width: 520)
    .fixedSize(horizontal: false, vertical: true)
  }

  private func panel(
    _ title: String, _ reference: DimensionSideChangePreview.Reference, _ position: ModelPoint,
    change: DimensionSideChangePreview.Change
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.caption).foregroundStyle(.secondary)
      Canvas { context, size in
        let points = [
          change.previousReference.start, change.previousReference.end,
          change.reference.start, change.reference.end, change.before, change.after,
        ]
        let minX = points.map(\.xMM).min() ?? 0
        let maxX = points.map(\.xMM).max() ?? 1
        let minY = points.map(\.yMM).min() ?? 0
        let maxY = points.map(\.yMM).max() ?? 1
        let scale = min(
          (size.width - 28) / max(maxX - minX, 1), (size.height - 28) / max(maxY - minY, 1))
        func screen(_ p: ModelPoint) -> CGPoint {
          CGPoint(
            x: size.width / 2 + (p.xMM - (minX + maxX) / 2) * scale,
            y: size.height / 2 - (p.yMM - (minY + maxY) / 2) * scale)
        }
        let a = screen(reference.start)
        let b = screen(reference.end)
        let length = hypot(b.x - a.x, b.y - a.y)
        if length > 0 {
          let reach = max(size.width, size.height) / length
          var axis = Path()
          axis.move(to: CGPoint(x: a.x - (b.x - a.x) * reach, y: a.y - (b.y - a.y) * reach))
          axis.addLine(to: CGPoint(x: b.x + (b.x - a.x) * reach, y: b.y + (b.y - a.y) * reach))
          context.stroke(
            axis, with: .color(.secondary), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
          context.stroke(
            Path { path in
              path.move(to: a)
              path.addLine(to: b)
            },
            with: .color(.primary), lineWidth: 1.5)
        }
        let p = screen(position)
        context.fill(
          Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)),
          with: .color(.accentColor))
      }
      .frame(height: 116)
      .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
      .accessibilityHidden(true)
    }
  }
}
