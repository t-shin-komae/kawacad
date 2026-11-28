import KawaCADOutput
import SwiftUI

struct CADToolbar: ToolbarContent {
  let state: CADToolbarState
  let actions: CADToolbarActions
  let workspaceLayoutMode: WindowLayoutMode

  var body: some ToolbarContent {
    ToolbarItem(placement: .navigation) {
      Button(action: actions.toggleToolPalette) {
        Label(toolPaletteTitle, systemImage: "sidebar.left")
          .symbolVariant(state.toolPaletteVisible ? .fill : .none)
      }
      .help(toolPaletteTitle)
      .accessibilityIdentifier(AccessibilityIdentifier.toolbarTools)
    }
    .sharedBackgroundVisibility(.visible)

    ToolbarItem {
      Menu {
        ForEach(state.layers) { layer in
          Button {
            actions.setActiveLayer(layer.id)
          } label: {
            if layer.id == state.activeLayerID {
              Label(layer.name, systemImage: "checkmark")
            } else {
              Text(layer.name)
            }
          }
        }
      } label: {
        HStack(spacing: 8) {
          Text(activeLayerName)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
          Image(systemName: "chevron.up.chevron.down")
            .font(.system(size: 10, weight: .medium))
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(width: 144, height: 36)
        .contentShape(Capsule())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .accessibilityLabel("\(AppStrings.tr("toolbar.drawing_layer")): \(activeLayerName)")
      .accessibilityIdentifier(AccessibilityIdentifier.toolbarDrawingLayer)
    }

    ToolbarSpacer(.fixed)
    ToolbarItem {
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
            .frame(width: 52, alignment: .center)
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
    }

    ToolbarSpacer(.fixed)
    ToolbarItem {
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
      .fixedSize()
    }

    ToolbarSpacer(.fixed)
    ToolbarItemGroup {
      Menu {
        WorkspaceDisplayOptions(
          state: state,
          actions: actions)
      } label: {
        Image(systemName: "slider.horizontal.3")
      }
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
  }

  private var inspectorVisible: Bool {
    workspaceLayoutMode == .compact ? state.overlayInspectorVisible : state.inspectorPanelVisible
  }

  private var toolPaletteTitle: String {
    AppStrings.tr(
      state.toolPaletteVisible ? "toolbar.hide_tool_palette" : "toolbar.show_tool_palette")
  }

  private var activeLayerName: String {
    state.layers.first(where: { $0.id == state.activeLayerID })?.name
      ?? state.layers.first?.name
      ?? AppStrings.tr("toolbar.drawing_layer")
  }
}

struct WorkspaceDisplayOptions: View {
  let state: CADToolbarState
  let actions: CADToolbarActions

  var body: some View {
    Group {
      Toggle(
        AppStrings.tr("toolbar.grid"),
        isOn: Binding(get: { state.gridVisible }, set: actions.setGridVisible))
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
        isOn: Binding(get: { state.a4ReferenceVisible }, set: actions.setA4ReferenceVisible))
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
