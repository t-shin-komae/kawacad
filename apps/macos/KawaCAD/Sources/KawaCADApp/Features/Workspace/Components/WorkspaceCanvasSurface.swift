import SwiftUI

struct WorkspaceCanvasSurface: View {
  let state: WorkspaceCanvasSurfaceState
  let actions: WorkspaceCanvasSurfaceActions
  @State private var isPointerInsideCanvas = false

  var body: some View {
    ZStack(alignment: .topLeading) {
      CADCanvas(
        renderInput: state.canvasRenderInput,
        interactionInput: state.canvasInteractionInput,
        actions: actions.canvasActionGroups
      )
      .onHover { isPointerInsideCanvas = $0 }

      if isPointerInsideCanvas,
        let hint = state.operationHint, let cursor = state.cursorLocation,
        state.constraintEntryHUDState.draft == nil, !hint.isEmpty
      {
        GeometryReader { geometry in
          Text(hint)
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: .rect(cornerRadius: 6))
            .overlay {
              RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary)
            }
            .frame(
              width: 236, alignment: cursor.x > geometry.size.width - 260 ? .trailing : .leading
            )
            .position(
              x: cursor.x > geometry.size.width - 260 ? max(118, cursor.x - 134) : cursor.x + 134,
              y: cursor.y > geometry.size.height - 65 ? cursor.y - 32 : cursor.y + 28
            )
        }
        .allowsHitTesting(false)
      }

      ValueEntryDialogPresenter(
        state: state.constraintEntryHUDState,
        actions: actions.constraintEntryHUDActions
      )

      if let pasteOptionsPresentation = state.pasteOptionsPresentation {
        PasteOptionsOverlay(
          presentation: pasteOptionsPresentation,
          selectMode: actions.selectPastePlacement,
          dismiss: actions.dismissPasteOptions
        )
      }
    }
  }
}
