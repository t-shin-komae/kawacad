import SwiftUI

struct WorkspaceCanvasLayout<CanvasColumn: View, InspectorPanel: View>: View {
  let policy: WindowLayoutPolicy
  let inspectorVisible: Bool
  let setInspectorWidth: (CGFloat) -> Void
  let canvasColumn: CanvasColumn
  let inspectorPanel: (CGFloat) -> InspectorPanel

  @State private var widthAtResizeStart: CGFloat?

  var body: some View {
    HStack(spacing: 0) {
      canvasColumn
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) {
          if policy.mode == .compact && inspectorVisible {
            inspectorPanel(policy.inspectorWidth)
              .shadow(color: .black.opacity(0.15), radius: 8, x: -2)
          }
        }

      if policy.mode == .wide && inspectorVisible {
        PanelResizeHandle(alignment: .leading) { translation in
          let start = widthAtResizeStart ?? policy.inspectorWidth
          widthAtResizeStart = start
          setInspectorWidth(clamp(start - translation.width))
        } onEnded: { _ in
          widthAtResizeStart = nil
        } onKeyboardAdjust: { delta in
          setInspectorWidth(clamp(policy.inspectorWidth + delta))
        }

        inspectorPanel(policy.inspectorWidth)
      }
    }
  }

  private func clamp(_ width: CGFloat) -> CGFloat {
    let range = WindowLayoutPolicy.inspectorDockWidthRange
    return min(max(width, range.lowerBound), range.upperBound)
  }
}
