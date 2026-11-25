import KawaCADOutput
import SwiftUI

enum CADToolbarDensity: Equatable {
  case expanded
  case condensed
}

struct CADToolbar: View {
  let state: CADToolbarState
  let actions: CADToolbarActions
  let workspaceLayoutMode: WindowLayoutMode
  let density: CADToolbarDensity

  var body: some View {
    HStack(spacing: 12) {
      Button {
        actions.toggleToolPalette()
      } label: {
        Image(systemName: "sidebar.left")
      }
      .help(toolPaletteTitle)
      .accessibilityLabel(toolPaletteTitle)
      .accessibilityIdentifier(AccessibilityIdentifier.toolbarTools)

      if density == .expanded {
        Picker(
          AppStrings.tr("toolbar.drawing_layer"),
          selection: Binding(get: { state.activeLayerID }, set: actions.setActiveLayer)
        ) {
          ForEach(state.layers) { layer in
            Text(layer.name).tag(layer.id)
          }
        }
        .labelsHidden()
        .accessibilityLabel(AppStrings.tr("toolbar.drawing_layer"))
        .accessibilityIdentifier(AccessibilityIdentifier.toolbarDrawingLayer)
        .frame(width: 168)
      }

      Spacer(minLength: 0)

      ControlGroup {
        Button(action: actions.zoomOut) {
          Image(systemName: "minus")
        }
        .help(AppStrings.tr("toolbar.zoom_out"))
        .accessibilityLabel(AppStrings.tr("toolbar.zoom_out"))
        .accessibilityIdentifier(AccessibilityIdentifier.toolbarZoomOut)

        Button(action: actions.zoomToFit) {
          Text("\(Int((state.zoomScale * 100).rounded()))%")
            .monospacedDigit()
        }
        .help(AppStrings.tr("toolbar.zoom_to_fit"))
        .accessibilityLabel(AppStrings.tr("toolbar.zoom_to_fit"))
        .accessibilityIdentifier(AccessibilityIdentifier.toolbarZoomToFit)

        Button(action: actions.zoomIn) {
          Image(systemName: "plus")
        }
        .help(AppStrings.tr("toolbar.zoom_in"))
        .accessibilityLabel(AppStrings.tr("toolbar.zoom_in"))
        .accessibilityIdentifier(AccessibilityIdentifier.toolbarZoomIn)
      }

      Picker(
        AppStrings.tr("toolbar.view_mode"),
        selection: Binding(get: { state.viewMode }, set: actions.setViewMode)
      ) {
        ForEach(CanvasViewMode.allCases) { mode in
          Text(mode.displayName).tag(mode)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .accessibilityLabel(AppStrings.tr("toolbar.view_mode"))
      .accessibilityIdentifier(AccessibilityIdentifier.toolbarViewMode)
      .frame(width: 236)

      Menu {
        if density == .condensed {
          Picker(
            AppStrings.tr("toolbar.drawing_layer"),
            selection: Binding(get: { state.activeLayerID }, set: actions.setActiveLayer)
          ) {
            ForEach(state.layers) { layer in
              Text(layer.name).tag(layer.id)
            }
          }
          Divider()
        }
        WorkspaceDisplayOptions(state: state, actions: actions)
      } label: {
        Image(systemName: "slider.horizontal.3")
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .help(AppStrings.tr("toolbar.more_actions"))
      .accessibilityLabel(AppStrings.tr("toolbar.more_actions"))
      .accessibilityIdentifier(AccessibilityIdentifier.toolbarOverflow)

      Button {
        actions.toggleInspector()
      } label: {
        Image(systemName: "sidebar.right")
          .symbolVariant(inspectorVisible ? .fill : .none)
      }
      .help(AppStrings.tr("menu.inspector"))
      .accessibilityLabel(AppStrings.tr("menu.inspector"))
      .accessibilityIdentifier(AccessibilityIdentifier.toolbarInspector)
    }
    .controlSize(.large)
    .padding(.horizontal, 12)
    .frame(height: 48)
    .background(.bar)
  }

  private var inspectorVisible: Bool {
    workspaceLayoutMode == .compact ? state.overlayInspectorVisible : state.inspectorPanelVisible
  }

  private var toolPaletteTitle: String {
    AppStrings.tr(
      state.toolPaletteVisible ? "toolbar.hide_tool_palette" : "toolbar.show_tool_palette")
  }

}

struct WorkspaceDisplayOptions: View {
  let state: CADToolbarState
  let actions: CADToolbarActions

  var body: some View {
    Group {
      Toggle(
        AppStrings.tr("toolbar.grid"),
        isOn: Binding(
          get: { state.gridVisible }, set: actions.setGridVisible))
      Picker(
        AppStrings.tr("toolbar.grid_spacing"),
        selection: Binding(
          get: { state.gridSpacingMM }, set: actions.setGridSpacingMM)
      ) {
        ForEach(WorkspacePreferencesAdapter.gridSpacingOptionsMM, id: \.self) { spacing in
          Text(String(format: "%g mm", spacing)).tag(spacing)
        }
      }
      Toggle(
        AppStrings.tr("toolbar.a4"),
        isOn: Binding(
          get: { state.a4ReferenceVisible }, set: actions.setA4ReferenceVisible))
      Toggle(
        AppStrings.tr("toolbar.a4_landscape"),
        isOn: Binding(
          get: { state.a4ReferenceOrientation == .landscape },
          set: { actions.setA4ReferenceOrientation($0 ? .landscape : .portrait) }))
      Divider()
      Toggle(
        AppStrings.tr("toolbar.grid_snap"),
        isOn: Binding(
          get: { state.gridSnapEnabled }, set: actions.setGridSnapEnabled))
      Toggle(
        AppStrings.tr("toolbar.point_snap"),
        isOn: Binding(
          get: { state.pointSnapEnabled }, set: actions.setPointSnapEnabled))
    }
  }
}
