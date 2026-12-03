import KawaCADOutput
import SwiftUI

struct MainWindowView: View {
  @EnvironmentObject private var appState: AppCoordinator

  var body: some View {
    ObservedWorkspaceRoot(appState: appState)
  }
}

private struct ObservedWorkspaceRoot: View {
  let appState: AppCoordinator
  @ObservedObject private var cadSession: CadSessionState
  @ObservedObject private var annotationSelection: AnnotationSelectionState
  @ObservedObject private var canvasPresentation: CanvasPresentationState
  @ObservedObject private var documentPresentation: DocumentPresentationState
  @ObservedObject private var errorPresentation: AppErrorPresentationState
  @ObservedObject private var inspectorPresentation: InspectorPresentationState
  @ObservedObject private var outputPresentation: OutputPresentationState
  @ObservedObject private var recoverySnapshot: RecoverySnapshotState
  @ObservedObject private var workspacePreferences: WorkspacePreferencesState
  @ObservedObject private var workspaceLayout: WorkspaceLayoutState
  @ObservedObject private var partLibrary: PartLibraryState

  init(appState: AppCoordinator) {
    self.appState = appState
    cadSession = appState.cadSession
    annotationSelection = appState.annotationSelection
    canvasPresentation = appState.canvasPresentation
    documentPresentation = appState.documentPresentation
    errorPresentation = appState.errorPresentationState
    inspectorPresentation = appState.inspectorPresentation
    outputPresentation = appState.outputPresentation
    recoverySnapshot = appState.recoverySnapshotState
    workspacePreferences = appState.workspacePreferences
    workspaceLayout = appState.workspaceLayout
    partLibrary = appState.partLibraryState
  }

  var body: some View {
    let workspace = WorkspaceViewPropsFactory(
      actions: appState.actions,
      inspectorPresentation: inspectorPresentation,
      canvasPresentation: canvasPresentation
    )
    WorkspaceView(
      state: workspace.workspaceViewState,
      actions: workspace.workspaceViewActions
    )
    .background {
      WindowStateBridge(
        title: appState.actions.document.documentWindowPresentation.title,
        accessibilityLabel: appState.actions.document.documentWindowPresentation.accessibilityLabel,
        representedURL: appState.actions.document.documentWindowPresentation.documentURL,
        isDocumentEdited: appState.actions.document.documentWindowPresentation.isDocumentEdited,
        lifecycleController: appState.documentLifecycleController
      )
    }
  }
}

struct WorkspaceView: View {
  let state: WorkspaceViewState
  let actions: WorkspaceViewActions
  @State private var isPointerInsideCanvas = false

  var body: some View {
    GeometryReader { geometry in
      let policy = WindowLayoutPolicy(
        contentWidth: geometry.size.width,
        inspectorWidth: state.inspectorPanelWidth,
        toolPaletteVisible: state.toolbarState.toolPaletteVisible
      )

      HStack(spacing: 0) {
        if state.toolbarState.toolPaletteVisible {
          ToolPalette(
            state: state.toolPaletteState,
            actions: actions.toolPaletteActions
          )
          .onHover(perform: clearCanvasHoverOutsideCanvas)
          Divider()
        }

        ZStack(alignment: .top) {
          WorkspaceCanvasLayout(
            policy: policy,
            inspectorVisible: policy.mode == .compact
              ? state.overlayInspectorVisible : state.inspectorPanelVisible,
            setInspectorWidth: actions.setInspectorPanelWidth,
            canvasColumn: canvasColumn,
            inspectorPanel: inspectorPanel
          )

          WorkspaceBanners(
            recoveryBanner: state.recoveryBanner,
            errorPresentation: state.errorPresentation,
            onRetryRecovery: actions.retryRecoveryBanner,
            onDismissRecovery: actions.dismissRecoveryBanner,
            onDismissError: actions.dismissPresentedError
          )
          .padding(12)
        }
        .clipped()
      }
      .toolbar {
        CADToolbar(
          state: state.toolbarState, actions: actions.toolbarActions,
          workspaceLayoutMode: policy.mode)
      }
      .onChange(of: policy.mode, initial: true) { _, mode in
        actions.updateWindowLayoutMode(mode)
      }
    }
    .frame(minWidth: WindowLayoutPolicy.minimumWindowWidth, minHeight: 700)
    .alert(item: alertBinding) { alert in
      Alert(
        title: Text(AppStrings.tr("alert.cannot_complete_operation")),
        message: Text(alert.message),
        dismissButton: .default(Text(AppStrings.tr("common.ok")))
      )
    }
    .sheet(
      item: dismissibleBinding(
        state.dimensionSideChange,
        onDismiss: {
          actions.resolveDimensionSideChange(false)
        })
    ) { preview in
      DimensionSideChangeDialog(preview: preview, resolve: actions.resolveDimensionSideChange)
    }
    .sheet(item: outputRequestDraftBinding) { _ in
      OutputDialog(
        state: state.outputRequestSheetState,
        actions: actions.outputRequestSheetActions
      )
    }
    .sheet(item: documentSaveConfirmationBinding) { confirmation in
      DocumentSaveConfirmationDialog(
        confirmation: confirmation,
        actions: actions.documentSaveConfirmationActions
      )
    }
    .sheet(item: recoveryChooserBinding) { chooser in
      RecoveryChooserDialog(
        state: state.recoveryChooserState,
        actions: actions.recoveryChooserActions,
        chooser: chooser
      )
    }
    .modifier(
      LayerDeletionDialog(
        state: state.layerDeletionDialogState,
        actions: actions.layerDeletionDialogActions
      )
    )
  }

  private var canvasColumn: some View {
    VStack(spacing: 0) {
      WorkspaceCanvasSurface(
        state: WorkspaceCanvasSurfaceState(
          operationHint: operationHint,
          cursorLocation: state.canvasCursorLocation,
          canvasRenderInput: state.canvasRenderInput,
          canvasInteractionInput: state.canvasInteractionInput,
          rectangleDimensionEntryDraft: state.rectangleDimensionEntryDraft,
          constraintEntryHUDState: state.constraintEntryHUDState,
          pasteOptionsPresentation: state.pasteOptionsPresentation
        ),
        isPointerInsideCanvas: $isPointerInsideCanvas,
        actions: WorkspaceCanvasSurfaceActions(
          canvasActionGroups: actions.canvasActionGroups,
          constraintEntryHUDActions: actions.constraintEntryHUDActions,
          selectPastePlacement: actions.selectPastePlacement,
          dismissPasteOptions: actions.dismissPasteOptions
        )
      )
      .frame(minWidth: 640, minHeight: 480)

      if state.bottomWorkbenchVisible, state.toolbarState.viewMode == .editDisplay {
        BottomWorkbench(state: state.bottomWorkbenchState)
          .onHover(perform: clearCanvasHoverOutsideCanvas)
      }

      CanvasStatusBar(state: state.canvasStatusBarState, actions: actions.canvasStatusBarActions)
        .onHover(perform: clearCanvasHoverOutsideCanvas)
    }
  }

  private var operationHint: String? {
    guard state.toolbarState.viewMode == .editDisplay else { return nil }
    let tool = state.toolPaletteState.selectedTool
    guard tool != .select else { return nil }
    let draft = state.canvasRenderInput.draft
    if tool == .ellipse, draft.draftStartPoint != nil {
      return draft.draftEllipseAxisPoint == nil
        ? AppStrings.tr("tool.ellipse.first_axis") : AppStrings.tr("tool.ellipse.second_axis")
    }
    if tool == .arc, draft.draftArcStartPoint != nil {
      return AppStrings.tr("status.arc_click_end_point")
    }
    if draft.draftStartPoint != nil || draft.draftArcStartPoint != nil {
      return tool.placementContinuationMessage
    }
    if tool.isConstraintTool || tool.isMeasurementTool {
      let count = state.canvasRenderInput.selection.pendingConstraintTargets.count
      guard count > 0 else {
        return CanvasInteractionFeature.initialConstraintSelectionMessage(for: tool)
      }
      return CanvasInteractionFeature.constraintSelectionProgressMessage(
        for: tool, selectedCount: count, requiredCount: tool.requiredTargetCount)
    }
    return tool.idleMessage
  }

  @ViewBuilder
  private func inspectorPanel(width: CGFloat) -> some View {
    if state.toolbarState.viewMode == .outputPreview {
      OutputPreviewSummaryPanel(state: state.outputPreviewPanelState)
        .frame(width: width)
        .background(.regularMaterial)
        .onHover(perform: clearCanvasHoverOutsideCanvas)
    } else {
      VStack(spacing: 0) {
        if state.inspectorPanelModel.inspectorTab == .selection {
          SelectionTools(
            document: state.canvasRenderInput.document,
            selection: state.canvasRenderInput.selection,
            selectedTool: state.toolPaletteState.selectedTool,
            activate: actions.toolPaletteActions.activateTool
          )
        }
        WorkspaceInspector(model: state.inspectorPanelModel, width: width)
      }
      .frame(width: width)
      .canvasPanelGlass(in: .rect(cornerRadius: 12))
      .contentShape(Rectangle())
      .onHover(perform: clearCanvasHoverOutsideCanvas)
    }
  }

  private func clearCanvasHoverOutsideCanvas(_ isHovering: Bool) {
    if isHovering { isPointerInsideCanvas = false }
  }

  private var alertBinding: Binding<UserAlertMessage?> {
    dismissibleBinding(state.alertMessage, onDismiss: actions.dismissAlert)
  }

  private var outputRequestDraftBinding: Binding<OutputRequestDraft?> {
    dismissibleBinding(state.outputRequestDraft, onDismiss: actions.dismissOutputRequest)
  }

  private var documentSaveConfirmationBinding: Binding<DocumentSaveConfirmation?> {
    dismissibleBinding(
      state.documentSaveConfirmation, onDismiss: actions.dismissDocumentSaveConfirmation)
  }

  private var recoveryChooserBinding: Binding<DocumentRecoveryChooserState?> {
    dismissibleBinding(state.recoveryChooser, onDismiss: actions.dismissRecoveryChooser)
  }

  private func dismissibleBinding<Value>(
    _ value: Value?,
    onDismiss: @escaping () -> Void
  ) -> Binding<Value?> {
    Binding(get: { value }, set: { if $0 == nil { onDismiss() } })
  }
}
