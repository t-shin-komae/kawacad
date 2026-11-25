import AppKit
import SwiftUI

struct CADCanvas: View {
  let renderInput: LeatherCanvasRenderInput
  let interactionInput: LeatherCanvasInteractionInput
  let actions: LeatherCanvasActionGroups

  @StateObject private var surface: CanvasSurface

  init(
    renderInput: LeatherCanvasRenderInput,
    interactionInput: LeatherCanvasInteractionInput,
    actions: LeatherCanvasActionGroups
  ) {
    self.renderInput = renderInput
    self.interactionInput = interactionInput
    self.actions = actions
    _surface = StateObject(
      wrappedValue: CanvasSurface(
        renderInput: renderInput,
        interactionInput: interactionInput,
        actions: actions
      ))
  }

  var body: some View {
    Canvas {
      [
        revision = surface.revision,
        interaction = surface.view.interactionSnapshot(),
        editingFreeTextID = surface.view.inlineFreeTextEditor.editingID
      ] context, size in
      _ = revision
      let drawing = CanvasDrawing(
        renderInput: renderInput, viewportBounds: CGRect(origin: .zero, size: size),
        interaction: interaction, editingFreeTextID: editingFreeTextID,
        isSettingPartOrigin: interactionInput.isSettingPartOrigin)
      context.withCGContext { graphics in
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: graphics, flipped: true)
        defer { NSGraphicsContext.current = previous }
        // The drafting sheet stays white in both window appearances.
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance { drawing.draw() }
      }
    }
    .overlay {
      if renderInput.viewport.viewMode == .editDisplay,
        renderInput.draft.selectedTool == .select,
        renderInput.document.entities.isEmpty, renderInput.document.freeTexts.isEmpty
      {
        GeometryReader { geometry in
          VStack(spacing: 6) {
            Text(AppStrings.tr("canvas.empty.title")).font(.headline)
            Text(AppStrings.tr("canvas.empty.body")).font(.callout).foregroundStyle(.secondary)
          }
          .environment(\.colorScheme, .light)
          .position(x: geometry.size.width / 2, y: max(44, geometry.size.height * 0.27))
        }
      }
    }
    .allowsHitTesting(false)
    .overlay {
      CanvasPointerSurface(
        view: surface.view,
        renderInput: renderInput,
        interactionInput: interactionInput,
        actions: actions
      )
      .onContinuousHover { phase in
        switch phase {
        case .active(let point):
          let event = NSApp.currentEvent
          surface.view.pointerMoved(
            to: point,
            modifiers: CanvasPlacementModifiers(
              flags: event?.modifierFlags ?? NSEvent.modifierFlags),
            timestamp: event?.type == .mouseMoved ? event?.timestamp : nil
          )
        case .ended:
          surface.view.pointerExited()
        }
      }
    }
    .overlay(alignment: .topLeading) {
      CanvasInlineTextEditor(controller: surface.view.inlineFreeTextEditor)
    }
  }
}

@MainActor
private final class CanvasSurface: ObservableObject {
  let view: LeatherCanvasView
  @Published private(set) var revision = 0
  private var redrawScheduled = false

  init(
    renderInput: LeatherCanvasRenderInput,
    interactionInput: LeatherCanvasInteractionInput,
    actions: LeatherCanvasActionGroups
  ) {
    view = LeatherCanvasView(
      frame: .zero, renderInput: renderInput, interactionInput: interactionInput,
      actionGroups: actions)
    view.onDrawingInvalidated = { [weak self] in self?.scheduleRedraw() }
  }

  private func scheduleRedraw() {
    guard !redrawScheduled else { return }
    redrawScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      redrawScheduled = false
      revision &+= 1
    }
  }

}

private struct CanvasPointerSurface: NSViewRepresentable {
  let view: LeatherCanvasView
  let renderInput: LeatherCanvasRenderInput
  let interactionInput: LeatherCanvasInteractionInput
  let actions: LeatherCanvasActionGroups

  final class Coordinator {
    private var refreshScheduled = false

    @MainActor
    func refreshEditing(in view: LeatherCanvasView) {
      guard !refreshScheduled else { return }
      refreshScheduled = true
      DispatchQueue.main.async { [weak self, weak view] in
        self?.refreshScheduled = false
        view?.reconcileInlineFreeTextEditorState()
        view?.syncInlineFreeTextEditorWithRequest()
      }
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> LeatherCanvasView {
    view
  }

  func updateNSView(_ nsView: LeatherCanvasView, context: Context) {
    nsView.configure(
      renderInput: renderInput, interactionInput: interactionInput, actionGroups: actions)
    context.coordinator.refreshEditing(in: nsView)
    nsView.refreshAccessibilityState()
  }
}
