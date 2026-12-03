import AppKit
import KawaCADOutput
import SwiftUI

/// Canvas selection, tool, viewport, and placement actions.
extension CanvasActionHandler {
  func clearSelection(message: String? = nil) {
    dismissPasteOptions()
    canvasPresentation.clearSelection()
    statusMessage = message ?? canvasPresentation.selectedTool.idleMessage
  }

  func selectConstraint(_ constraintID: String?) {
    canvasPresentation.selectConstraint(constraintID)
    if let constraintID,
      let constraint = constraints.first(where: { $0.id == constraintID })
    {
      statusMessage = AppStrings.tr("status.selected_constraint", constraint.kind)
    } else {
      statusMessage = canvasPresentation.selectedTool.idleMessage
    }
    presentCompactInspectorForSelectionIfNeeded(hasSelection: constraintID != nil)
  }

  func hoverConstraint(_ constraintID: String?) {
    canvasPresentation.setHoveredConstraintID(constraintID)
  }

  func cancelCurrentInteraction() {
    let tool = canvasPresentation.selectedTool
    if tool == .pointOnCirclePlacement, !pendingConstraintTargets.isEmpty {
      canvasPresentation.setPendingConstraintTargets([])
      clearPlacementDraft()
      statusMessage = tool.idleMessage
      return
    }
    if tool == .mirrorCopy
      || ((tool == .trimLine || tool == .extendLine) && pendingConstraintTargets.isEmpty)
    {
      activateTool(.select)
      return
    }
    if canvasPresentation.rectangleDimensionEntryDraft != nil {
      cancelRectangleDimensionEntry()
      return
    }
    if documentPresentation.pasteOptions != nil {
      dismissPasteOptions()
      statusMessage = canvasPresentation.selectedTool.idleMessage
      return
    }
    if inspectorPresentation.isSettingPartOrigin {
      inspectorPresentation.setIsSettingPartOrigin(false)
      statusMessage = AppStrings.tr("status.part_origin_setting_cancelled")
      return
    }
    if canvasPresentation.pendingConstraintValueDraft != nil {
      if cancelPendingFilletCollectionStep() {
        return
      }
      cancelPendingConstraintValueEntry()
      return
    }
    if previewEntities != nil || previewCoincidentPointGroups != nil
      || previewCanvasProjection != nil
    {
      cancelMovePreview()
      statusMessage = AppStrings.tr("status.cancelled_drag_preview")
      return
    }
    if canvasPresentation.draftStartPoint != nil || canvasPresentation.draftCurrentPoint != nil
      || canvasPresentation.draftArcStartPoint != nil
    {
      clearPlacementDraft()
      statusMessage = canvasPresentation.selectedTool.idleMessage
      return
    }
    if !canvasPresentation.pendingConstraintTargets.isEmpty {
      if canvasPresentation.selectedTool == .fillet {
        canvasPresentation.removeLastPendingConstraintTarget()
      } else {
        canvasPresentation.setPendingConstraintTargets([])
      }
      statusMessage =
        canvasPresentation.selectedTool.isConstraintTool
          || canvasPresentation.selectedTool.isMeasurementTool
        ? CanvasInteractionFeature.initialConstraintSelectionMessage(
          for: canvasPresentation.selectedTool)
        : canvasPresentation.selectedTool.idleMessage
      return
    }
    if workspaceLayout.overlayInspectorVisible {
      workspaceLayout.setOverlayInspectorVisible(false)
      statusMessage = canvasPresentation.selectedTool.idleMessage
      return
    }
    if selectedEntityID != nil || !selectedEntityIDs.isEmpty {
      clearSelection(message: AppStrings.tr("status.selection_cleared"))
      return
    }
    if selectedConstraintID != nil || selectedMeasurementAnnotationID != nil
      || selectedFreeTextID != nil
    {
      clearSelection(message: AppStrings.tr("status.selection_cleared"))
      return
    }
    if inspectorPresentation.selectedPartID != nil {
      inspectorPresentation.setSelectedPartID(nil)
      statusMessage = AppStrings.tr("status.part_selection_cleared")
    }
  }

  private func cancelPendingFilletCollectionStep() -> Bool {
    guard let draft = canvasPresentation.pendingConstraintValueDraft,
      draft.kind == "fillet",
      draft.filletUpdateDerivedElementID == nil
    else {
      return false
    }
    var sourceEntityIDs = draft.filletSourceEntityIDs
    guard sourceEntityIDs.count > 1 else {
      canvasPresentation.setPendingConstraintValueDraft(nil)
      canvasPresentation.setEntityIDs([])
      canvasPresentation.setPrimaryEntityID(nil)
      statusMessage = canvasPresentation.selectedTool.idleMessage
      return true
    }
    sourceEntityIDs.removeLast()
    beginFilletValueEntry(
      sourceEntityIDs: sourceEntityIDs,
      initialValueText: draft.valueText,
      lastAddedSourceID: sourceEntityIDs.last
    )
    canvasPresentation.setEntityIDs(Set(sourceEntityIDs))
    canvasPresentation.setPrimaryEntityID(sourceEntityIDs.first)
    return true
  }

  func clearPlacementDraft() {
    canvasPresentation.clearPlacementDraft()
  }

  func setViewMode(_ newMode: CanvasViewMode) {
    guard canvasPresentation.viewMode != newMode else {
      return
    }
    clearTransientCanvasStateForViewModeSwitch()
    outputPresentation.setPreviewBuildResult(nil)
    canvasPresentation.setViewMode(newMode)
    canvasPresentation.setSelectedTool(.select)
    statusMessage = ""
    reloadFromDocument()
  }

  private func clearTransientCanvasStateForViewModeSwitch() {
    canvasPresentation.setPrimaryEntityID(nil)
    canvasPresentation.setEntityIDs([])
    canvasPresentation.setConstraintID(nil)
    canvasPresentation.setMeasurementAnnotationID(nil)
    canvasPresentation.setHoveredConstraintID(nil)
    canvasPresentation.setPendingConstraintTargets([])
    canvasPresentation.setPendingConstraintValueDraft(nil)
    cadSession.clearCanvasPreview()
    clearPlacementDraft()
  }

  func zoomIn() {
    setCanvasZoomScale(
      canvasPresentation.zoomScale * 1.25, message: AppStrings.tr("status.zoomed_in"))
  }

  func zoomOut() {
    setCanvasZoomScale(
      canvasPresentation.zoomScale / 1.25, message: AppStrings.tr("status.zoomed_out"))
  }

  func zoomToFit() {
    guard let windowBounds = NSApp.keyWindow?.contentView?.bounds, !windowBounds.isEmpty else {
      canvasPresentation.setViewport(zoomScale: 1, panOffset: .zero)
      statusMessage = AppStrings.tr("status.zoom_reset")
      return
    }
    let fitArea = CGSize(width: windowBounds.width * 0.62, height: windowBounds.height * 0.72)
    let modelBounds =
      canvasPresentation.viewMode == .outputPreview
      ? outputPreviewFitBounds : drawingFitBounds
    let widthMM = max(modelBounds.width, 1)
    let heightMM = max(modelBounds.height, 1)
    let pointsPerMM = CanvasCoordinateSpace.displayPointsPerMillimeter
    let scale =
      min(
        fitArea.width / (widthMM * pointsPerMM),
        fitArea.height / (heightMM * pointsPerMM)
      ) * 0.9
    let zoom = min(max(Double(scale), CanvasMetrics.zoomMinimum), CanvasMetrics.zoomMaximum)
    let center = CGPoint(x: modelBounds.midX, y: modelBounds.midY)
    let zoomFactor = CGFloat(zoom)
    let pan = CGSize(
      width: -center.x * pointsPerMM * zoomFactor,
      height: center.y * pointsPerMM * zoomFactor
    )
    canvasPresentation.setViewport(zoomScale: zoom, panOffset: pan)
    statusMessage = AppStrings.tr(
      "status.zoom_with_percent", AppStrings.tr("toolbar.zoom_to_fit"), Int((zoom * 100).rounded()))
  }

  private var drawingFitBounds: CGRect {
    let visibleEntities = entities.filter { entity in
      guard let layerID = entity.layerID,
        let layer = layers.first(where: { $0.id == layerID })
      else { return true }
      return layer.visible
    }
    let geometryPoints = visibleEntities.flatMap { entity -> [ModelPoint] in
      switch entity.geometry {
      case .point(let point): return [point]
      case .line(let start, let end, _): return [start, end]
      case .circle(let center, let radius), .arc(let center, let radius, _, _):
        return [
          ModelPoint(xMM: center.xMM - radius, yMM: center.yMM - radius),
          ModelPoint(xMM: center.xMM + radius, yMM: center.yMM + radius),
        ]
      case .ellipse(let ellipse):
        let bounds = ellipse.bounds
        return [
          ModelPoint(xMM: bounds.minX, yMM: bounds.minY),
          ModelPoint(xMM: bounds.maxX, yMM: bounds.maxY),
        ]
      case .cubicBezier(let curve): return curve.sampledPoints()
      case .unsupported: return []
      }
    }
    let textBounds = freeTexts.flatMap { text -> [ModelPoint] in
      let estimatedWidth = Double(max(text.content.count, 1)) * text.fontSizeMM * 0.6
      return [
        text.positionMM,
        ModelPoint(
          xMM: text.positionMM.xMM + estimatedWidth,
          yMM: text.positionMM.yMM + text.fontSizeMM
        ),
      ]
    }
    let points = geometryPoints + textBounds
    guard let minX = points.map(\.xMM).min(), let maxX = points.map(\.xMM).max(),
      let minY = points.map(\.yMM).min(), let maxY = points.map(\.yMM).max()
    else { return CGRect(x: -105, y: -148.5, width: 210, height: 297) }
    let inset = 10.0
    return CGRect(
      x: CGFloat(minX - inset), y: CGFloat(minY - inset),
      width: CGFloat(max(maxX - minX + inset * 2, 20)),
      height: CGFloat(max(maxY - minY + inset * 2, 20)))
  }

  private var outputPreviewFitBounds: CGRect {
    guard let pages = outputPresentation.previewBuildResult?.outputDocumentModel.pages,
      !pages.isEmpty
    else { return drawingFitBounds }
    return CanvasLayout.outputPreviewModelBounds(pages) ?? drawingFitBounds
  }

  private func setCanvasZoomScale(_ scale: Double, message: String) {
    canvasPresentation.setViewport(
      zoomScale: min(max(scale, CanvasMetrics.zoomMinimum), CanvasMetrics.zoomMaximum),
      panOffset: canvasPresentation.panOffset)
    statusMessage = AppStrings.tr(
      "status.zoom_with_percent", message, Int((canvasPresentation.zoomScale * 100).rounded()))
  }

  func panCanvas(by delta: CGSize) {
    guard delta != .zero else {
      return
    }
    canvasPresentation.setViewport(
      zoomScale: canvasPresentation.zoomScale,
      panOffset: CGSize(
        width: canvasPresentation.panOffset.width + delta.width,
        height: canvasPresentation.panOffset.height + delta.height
      ))
  }

  func setCanvasViewport(scale: Double, panOffset: CGSize, message: String) {
    canvasPresentation.setViewport(
      zoomScale: min(max(scale, CanvasMetrics.zoomMinimum), CanvasMetrics.zoomMaximum),
      panOffset: canvasPresentation.panOffset)
    canvasPresentation.setViewport(zoomScale: canvasPresentation.zoomScale, panOffset: panOffset)
    statusMessage = AppStrings.tr(
      "status.zoom_with_percent", message, Int((canvasPresentation.zoomScale * 100).rounded()))
  }

  func setPointSnapEnabled(_ enabled: Bool) {
    workspacePreferences.setPointSnapEnabled(enabled)
    statusMessage = AppStrings.tr(
      "status.point_snap_enabled",
      enabled ? AppStrings.tr("status.enabled") : AppStrings.tr("status.disabled"))
  }

  var inspectorSelectionTools: Set<CanvasTool> {
    guard canvasPresentation.selectedTool == .select else { return [] }
    let selection = selectedEntities
    guard !selection.isEmpty else { return [] }
    return Set(
      CanvasTool.allCases.filter { inspectorSelectionTargets(for: $0, selection: selection) != nil }
    )
  }

  func applyInspectorSelectionTool(_ tool: CanvasTool) {
    guard canvasPresentation.selectedTool == .select,
      let targets = inspectorSelectionTargets(for: tool, selection: selectedEntities)
    else { return }

    if tool == .fillet {
      activateTool(tool)
    } else if prepareToolActivation(tool) {
      for target in targets {
        handleConstraintTargetSelection(target)
      }
    }
  }

  private func inspectorSelectionTargets(
    for tool: CanvasTool, selection: [CanvasEntity]
  ) -> [CanvasSelectionTarget]? {
    let targets = selection.map(\.entitySelectionTarget)
    switch tool {
    case .horizontal, .vertical:
      guard targets.count == 1, targets[0].isLineTarget else { return nil }
    case .fixed, .offset, .measureSegmentLength, .measureRadius, .measureDiameter,
      .measureArcSweepAngle:
      guard targets.count == 1 else { return nil }
    case _ where tool.isDimensionTool && tool.requiredTargetCount == 1:
      guard targets.count == 1 else { return nil }
    case .parallel, .perpendicular, .equalLength, .concentric, .lineLineDistance, .measureAngle:
      guard targets.count == 2 else { return nil }
    case .fillet:
      guard targets.count >= 2,
        targets.allSatisfy(ConstraintTargetPreflight.supportsFilletTarget)
      else { return nil }
      return targets
    default:
      return nil
    }

    if tool.isMeasurementTool {
      let normalized = zip(targets, selection).map { target, entity in
        ConstraintTargetPreflight.measurementSelection(
          target: target, entity: entity, entities: entities)
      }
      guard Set(normalized.map { $0.target.entityID }).count == targets.count,
        normalized.allSatisfy({
          $0.entity.derivedElementID == nil
            && tool.acceptsSelectionTarget($0.target, entity: $0.entity, pendingTargetCount: 0)
        })
      else { return nil }
    } else {
      let selectedDerivedElement = WorkspaceViewStateFactory.selectedDerivedElement(
        selectedEntities: selection, derivedElements: derivedElements)
      guard
        zip(targets, selection).allSatisfy({ target, entity in
          ConstraintTargetPreflight.acceptsTarget(
            target, tool: tool, entity: entity, pendingTargetCount: 0,
            selectedDerivedElement: selectedDerivedElement)
        })
      else { return nil }
    }
    return targets
  }

  func activateTool(_ tool: CanvasTool) {
    let preselectedEntityIDs = selectedEntityIDs
    guard prepareToolActivation(tool) else { return }

    if tool == .fillet, preselectedEntityIDs.count >= 2 {
      beginFilletValueEntry(sourceEntityIDs: filletSourceEntityIDs(from: preselectedEntityIDs))
      if let draft = canvasPresentation.pendingConstraintValueDraft,
        draft.kind == "fillet"
      {
        canvasPresentation.setEntityIDs(Set(draft.filletSourceEntityIDs))
        canvasPresentation.setPrimaryEntityID(draft.filletSourceEntityIDs.first)
      }
    }
    if tool.isDimensionTool, tool.requiredTargetCount == 1, preselectedEntityIDs.count == 1,
      let entityID = preselectedEntityIDs.first,
      let entity = entities.first(where: { $0.id == entityID })
    {
      let selectedDerivedElement = WorkspaceViewStateFactory.selectedDerivedElement(
        selectedEntities: [entity], derivedElements: derivedElements)
      if ConstraintTargetPreflight.acceptsTarget(
        entity.entitySelectionTarget,
        tool: tool,
        entity: entity,
        pendingTargetCount: 0,
        selectedDerivedElement: selectedDerivedElement
      ) {
        handleConstraintTargetSelection(entity.entitySelectionTarget)
      }
    }
  }

  private func prepareToolActivation(_ tool: CanvasTool) -> Bool {
    dismissPasteOptions()
    if canvasPresentation.viewMode == .outputPreview {
      setViewMode(.editDisplay)
    }
    guard tool != canvasPresentation.selectedTool else {
      return false
    }
    if tool == .mirrorCopy,
      selectedEntities.isEmpty || !selectedEntities.allSatisfy(\.supportsMirrorCopy)
    {
      statusMessage = AppStrings.tr("status.mirror_copy_select_sources")
      return false
    }
    clearPlacementDraft()
    canvasPresentation.setPendingConstraintTargets([])
    canvasPresentation.setPendingConstraintValueDraft(nil)

    if tool.isConstraintTool || tool.isMeasurementTool {
      workspaceLayout.setOverlayInspectorVisible(false)
    }
    canvasPresentation.setSelectedTool(tool)
    canvasPresentation.setConstraintID(nil)
    canvasPresentation.setMeasurementAnnotationID(nil)
    canvasPresentation.setHoveredConstraintID(nil)
    canvasPresentation.setFreeTextInlineEditRequestID(nil)
    statusMessage = tool.idleMessage
    return true
  }

  func selectEntity(_ entityID: String?) {
    dismissPasteOptions()
    if canvasPresentation.selectedTool.isConstraintTool
      || canvasPresentation.selectedTool.isMeasurementTool
    {
      let target = entities.first(where: { $0.id == entityID })?.entitySelectionTarget
      handleConstraintTargetSelection(target)
      return
    }

    guard let entityID else {
      clearSelection()
      return
    }
    canvasPresentation.selectEntity(entityID)
    if let selectedEntity {
      statusMessage = selectedEntityStatusMessage(for: selectedEntity)
    } else {
      statusMessage = canvasPresentation.selectedTool.idleMessage
    }
    presentCompactInspectorForSelectionIfNeeded(hasSelection: selectedEntityID != nil)
  }

  func toggleEntitySelection(_ entityID: String?) {
    dismissPasteOptions()
    guard let entityID else {
      selectEntity(nil)
      return
    }
    canvasPresentation.toggleEntitySelection(entityID)
    if selectedEntityIDs.isEmpty {
      statusMessage = canvasPresentation.selectedTool.idleMessage
    } else if selectedEntityIDs.count == 1, let selectedEntity {
      statusMessage = selectedEntityStatusMessage(for: selectedEntity)
    } else {
      statusMessage = AppStrings.tr("status.multiple_entities_selected", selectedEntityIDs.count)
    }
    presentCompactInspectorForSelectionIfNeeded(hasSelection: !selectedEntityIDs.isEmpty)
  }

  func selectEntities(_ entityIDs: Set<String>, extendingSelection: Bool = false) {
    dismissPasteOptions()
    canvasPresentation.selectEntities(
      entityIDs,
      validEntityIDs: Set(entities.map(\.id)),
      extendingSelection: extendingSelection
    )

    if selectedEntityIDs.isEmpty {
      statusMessage = canvasPresentation.selectedTool.idleMessage
    } else if selectedEntityIDs.count == 1, let selectedEntity {
      statusMessage = selectedEntityStatusMessage(for: selectedEntity)
    } else {
      statusMessage = AppStrings.tr("status.multiple_entities_selected", selectedEntityIDs.count)
    }
    presentCompactInspectorForSelectionIfNeeded(hasSelection: !selectedEntityIDs.isEmpty)
  }

  private func selectedEntityStatusMessage(for entity: CanvasEntity) -> String {
    if selectedRoundHole != nil {
      return AppStrings.tr("status_item.round_hole_selected")
    }
    return AppStrings.tr("status.selected_entity", entity.label)
  }

  func selectFreeText(_ freeTextID: String?) {
    canvasPresentation.selectFreeText(freeTextID)
    if let freeTextID,
      let freeText = freeTexts.first(where: { $0.id == freeTextID })
    {
      statusMessage = freeText.content
    } else {
      statusMessage = canvasPresentation.selectedTool.idleMessage
    }
    presentCompactInspectorForSelectionIfNeeded(hasSelection: freeTextID != nil)
  }

  func selectAllEntities() {
    selectEntities(Set(entities.map(\.id)))
  }

  func selectTarget(_ target: CanvasSelectionTarget?) {
    if canvasPresentation.selectedTool == .pointOnCirclePlacement {
      guard let target, CanvasTargetKind.circle.matches(target),
        let circle = entities.first(where: { $0.id == target.entityID }),
        case .circle(let center, _) = circle.geometry
      else { return }
      canvasPresentation.setPendingConstraintTargets([circle.entitySelectionTarget])
      canvasPresentation.setDraftStartPoint(center)
      canvasPresentation.setDraftCurrentPoint(
        target.point.flatMap { circle.pointOnCircle(toward: $0) })
      statusMessage = AppStrings.tr("status.point_on_circle_select_position")
      return
    }
    if canvasPresentation.selectedTool == .mirrorCopy {
      applyMirrorCopy(using: target)
      return
    }
    if canvasPresentation.selectedTool == .trimLine
      || canvasPresentation.selectedTool == .extendLine
    {
      applyLineEdit(using: target, extending: canvasPresentation.selectedTool == .extendLine)
      return
    }
    if canvasPresentation.selectedTool.isConstraintTool
      || canvasPresentation.selectedTool.isMeasurementTool
    {
      handleConstraintTargetSelection(target)
      return
    }
    selectEntity(target?.entityID)
  }

  private func applyLineEdit(using target: CanvasSelectionTarget?, extending: Bool) {
    guard let target, CanvasTargetKind.line.matches(target),
      let line = entities.first(where: { $0.id == target.entityID && $0.derivedElementID == nil })
    else { return }
    guard let boundaryID = pendingConstraintTargets.first?.entityID,
      let boundary = entities.first(where: { $0.id == boundaryID })
    else {
      canvasPresentation.setPendingConstraintTargets([line.entitySelectionTarget])
      statusMessage = AppStrings.tr(
        extending ? "status.extend_line_select_end" : "status.trim_line_select_side")
      return
    }
    guard let click = target.point,
      let edited = line.editedLine(to: boundary, at: click, extending: extending),
      let request = commandFactory.makeUpdateEntityCommand(edited)
    else {
      statusMessage = AppStrings.tr("status.line_edit_no_intersection")
      return
    }

    let derivedIDs = Set(derivedElements.map(\.id))
    let result = cadSession.previewCommand(request.payload, viewMode: canvasPresentation.viewMode)
    cadSession.clearCanvasPreview()
    switch result {
    case .failure(let error):
      statusMessage = error.localizedDescription
      return
    case .success(let state):
      guard derivedIDs == Set(state.derivedElements.map(\.id)),
        state.entities.first(where: { $0.id == line.id })?.geometry == edited.geometry,
        state.entities.first(where: { $0.id == boundary.id })?.geometry == boundary.geometry
      else {
        statusMessage = AppStrings.tr("status.line_edit_conflict")
        return
      }
    }
    guard executeDocumentCommand(request) else { return }
    canvasPresentation.setPendingConstraintTargets([])
    statusMessage = AppStrings.tr("command.line_edit")
  }

  private func applyMirrorCopy(using target: CanvasSelectionTarget?) {
    guard let target,
      let axis = entities.first(where: { $0.id == target.entityID }),
      !selectedEntities.isEmpty
    else { return }
    let originals = selectedEntities
    let copies = originals.compactMap { entity in
      entity.mirroredCopy(across: axis, id: "entity:\(UUID().uuidString)")
    }
    guard copies.count == originals.count else { return }
    let message = AppStrings.tr("command.mirror_copy")
    let commands = copies.compactMap {
      commandFactory.makeAddEntityCommand($0, successMessage: message)
    }
    guard commands.count == copies.count,
      let request = commandFactory.makeCompoundCommand(commands, successMessage: message),
      executeDocumentCommand(request)
    else { return }
    activateTool(.select)
    canvasPresentation.setEntityIDs(Set(copies.map(\.id)))
    canvasPresentation.setPrimaryEntityID(copies.first?.id)
    statusMessage = message
  }

  func selectStitchStartPoint(_ stitchStartPointID: String?) {
    canvasPresentation.selectStitchStartPoint(stitchStartPointID)
    statusMessage =
      stitchStartPointID == nil
      ? canvasPresentation.selectedTool.idleMessage
      : AppStrings.tr("status.selected_stitch_start_point")
    presentCompactInspectorForSelectionIfNeeded(hasSelection: stitchStartPointID != nil)
  }

  func handleCanvasPlacement(
    _ point: ModelPoint, modifiers: CanvasPlacementModifiers = CanvasPlacementModifiers()
  ) {
    switch canvasPresentation.selectedTool {
    case .select:
      return

    case .point:
      applyEntityCommand(for: canvasPresentation.selectedTool, start: point, end: point)

    case .freeText:
      addFreeText(at: point)

    case .roundHole:
      applyRoundHoleCommand(center: point)

    case .pointOnCirclePlacement:
      if addPointOnCircle(toward: point) {
        canvasPresentation.setPendingConstraintTargets([])
        clearPlacementDraft()
      }

    case .stitchStartPoint:
      applyStitchStartPointCommand(at: point)

    case .arc:
      guard let center = canvasPresentation.draftStartPoint else {
        canvasPresentation.setDraftStartPoint(point)
        canvasPresentation.setDraftCurrentPoint(point)
        canvasPresentation.setDraftArcStartPoint(nil)
        canvasPresentation.setDraftArcSweepAngle(nil)
        statusMessage = CanvasTool.arc.placementContinuationMessage
        return
      }

      guard let startPoint = canvasPresentation.draftArcStartPoint else {
        guard
          let startPoint = arcPlacementStartPoint(center: center, to: point, modifiers: modifiers)
        else {
          statusMessage = AppStrings.tr("status.arc_start_must_differ_from_center")
          return
        }
        canvasPresentation.setDraftArcStartPoint(startPoint)
        canvasPresentation.setDraftCurrentPoint(startPoint)
        canvasPresentation.setDraftArcSweepAngle(nil)
        statusMessage = AppStrings.tr("status.arc_click_end_point")
        return
      }

      guard
        let placement = arcPlacementEndPoint(
          center: center,
          start: startPoint,
          to: point,
          previousSweepAngleRad: canvasPresentation.draftArcSweepAngleRad,
          modifiers: modifiers
        )
      else {
        statusMessage = AppStrings.tr("status.arc_end_must_differ_angle")
        return
      }
      clearPlacementDraft()
      applyArcEntityCommand(
        center: center,
        start: startPoint,
        end: placement.point,
        sweepReferenceRad: placement.sweepAngleRad
      )

    case .regularPentagon, .regularHexagon, .regularOctagon:
      let vertex = drawingPlacementPoint(point, modifiers: modifiers)
      guard let center = canvasPresentation.draftStartPoint else {
        canvasPresentation.setDraftStartPoint(vertex)
        canvasPresentation.setDraftCurrentPoint(vertex)
        statusMessage = canvasPresentation.selectedTool.placementContinuationMessage
        return
      }
      guard CanvasInteractionFeature.distance(center, vertex) > 0.0001 else {
        statusMessage = AppStrings.tr("status.regular_polygon_requires_radius")
        return
      }
      if applyRegularPolygonEntityCommand(
        center: center, vertex: vertex, tool: canvasPresentation.selectedTool)
      {
        clearPlacementDraft()
      }

    case .ellipse:
      placeEllipsePoint(drawingPlacementPoint(point, modifiers: modifiers))

    case .bezier:
      placeBezierPoint(drawingPlacementPoint(point, modifiers: modifiers))

    case .line, .rectangle, .circle, .centerLine, .horizontalCenterLine, .verticalCenterLine:
      guard let start = canvasPresentation.draftStartPoint else {
        let placementPoint =
          canvasPresentation.selectedTool == .line || canvasPresentation.selectedTool == .rectangle
          ? linePlacementStartPoint(point, modifiers: modifiers) : point
        canvasPresentation.setDraftStartPoint(placementPoint)
        if canvasPresentation.selectedTool == .line {
          canvasPresentation.setLineChainOrigin(placementPoint)
        }
        canvasPresentation.setDraftCurrentPoint(placementPoint)
        statusMessage = canvasPresentation.selectedTool.placementContinuationMessage
        return
      }

      if canvasPresentation.selectedTool == .rectangle {
        let end = drawingPlacementPoint(point, modifiers: modifiers)
        guard abs(start.xMM - end.xMM) > 0.0001,
          abs(start.yMM - end.yMM) > 0.0001
        else {
          statusMessage = AppStrings.tr("status.rectangle_requires_area")
          return
        }
        if applyRectangleEntityCommand(
          start: start, end: end, suppressesSnap: modifiers.suppressesSnap
        ) {
          clearPlacementDraft()
        }
      } else if canvasPresentation.selectedTool == .line {
        let assisted = linePlacementEndPoint(from: start, to: point, modifiers: modifiers)
        let success = applyLineEntityCommand(
          start: start,
          end: assisted.point,
          startTarget: linePointTarget(at: start),
          endTarget: assisted.target,
          orientation: assisted.orientation
        )
        guard success else { return }
        if let origin = canvasPresentation.lineChainOrigin,
          CanvasInteractionFeature.distance(origin, assisted.point) < 0.0001
        {
          clearPlacementDraft()
        } else {
          canvasPresentation.appendLineChainPoint(assisted.point)
          canvasPresentation.setDraftStartPoint(assisted.point)
          canvasPresentation.setDraftCurrentPoint(assisted.point)
          statusMessage = CanvasTool.line.placementContinuationMessage
        }
      } else {
        clearPlacementDraft()
        applyEntityCommand(for: canvasPresentation.selectedTool, start: start, end: point)
      }

    case .pointOnCircle, .mirrorCopy, .trimLine, .extendLine, .offset, .fillet, .coincident,
      .concentric,
      .horizontal, .vertical, .parallel,
      .perpendicular, .tangent,
      .equalLength, .angle, .symmetric,
      .pointOnLine, .midpoint, .distance, .horizontalDistance, .verticalDistance, .lineLineDistance,
      .segmentLength, .diameter, .radius, .ellipseFirstAxis, .ellipseSecondAxis, .ellipseAngle,
      .fixed,
      .measureDistance, .measureSegmentLength, .measureAngle, .measureRadius, .measureDiameter,
      .measureArcSweepAngle:
      return
    }
  }

  func beginRectangleDimensionEntry() {
    guard canvasPresentation.selectedTool == .rectangle,
      let start = canvasPresentation.draftStartPoint
    else { return }
    let current = canvasPresentation.draftCurrentPoint ?? start
    canvasPresentation.setRectangleDimensionEntryDraft(
      RectangleDimensionEntryDraft(
        widthText: CommonFieldParsers.displayString(
          for: abs(current.xMM - start.xMM), maximumFractionDigits: 2),
        heightText: CommonFieldParsers.displayString(
          for: abs(current.yMM - start.yMM), maximumFractionDigits: 2),
        horizontalDirection: current.xMM < start.xMM ? -1 : 1,
        verticalDirection: current.yMM < start.yMM ? -1 : 1,
        anchorCanvasPoint: canvasPresentation.cursorCanvasPoint
      ))
  }

  func updateRectangleWidth(_ text: String) {
    canvasPresentation.updateRectangleDimensionEntryDraft(widthText: text)
  }

  func updateRectangleHeight(_ text: String) {
    canvasPresentation.updateRectangleDimensionEntryDraft(heightText: text)
  }

  @discardableResult
  func commitRectangleDimensionEntry() -> Bool {
    guard let draft = canvasPresentation.rectangleDimensionEntryDraft,
      let start = canvasPresentation.draftStartPoint
    else { return false }
    guard case .success(let width) = CommonFieldParsers.decimalValue(draft.widthText),
      case .success(let height) = CommonFieldParsers.decimalValue(draft.heightText),
      width.isFinite, height.isFinite, width > 0, height > 0
    else {
      canvasPresentation.updateRectangleDimensionEntryDraft(
        error: AppStrings.tr("status.rectangle_requires_area"))
      return false
    }
    let end = ModelPoint(
      xMM: start.xMM + width * draft.horizontalDirection,
      yMM: start.yMM + height * draft.verticalDirection)
    guard applyRectangleEntityCommand(start: start, end: end, suppressesSnap: false) else {
      canvasPresentation.updateRectangleDimensionEntryDraft(
        error: AppStrings.tr("field.error.invalid_value"))
      return false
    }
    clearPlacementDraft()
    return true
  }

  func cancelRectangleDimensionEntry() {
    guard canvasPresentation.rectangleDimensionEntryDraft != nil else { return }
    canvasPresentation.setRectangleDimensionEntryDraft(nil)
    statusMessage = CanvasTool.rectangle.placementContinuationMessage
  }

  func handleCanvasHover(
    _ point: ModelPoint, modifiers: CanvasPlacementModifiers = CanvasPlacementModifiers()
  ) {
    guard let start = canvasPresentation.draftStartPoint else {
      return
    }
    if canvasPresentation.selectedTool == .pointOnCirclePlacement {
      canvasPresentation.setDraftCurrentPoint(circlePlacementTarget?.pointOnCircle(toward: point))
    } else if canvasPresentation.selectedTool == .line {
      canvasPresentation.setDraftCurrentPoint(
        linePlacementEndPoint(from: start, to: point, modifiers: modifiers).point)
    } else if canvasPresentation.selectedTool == .rectangle
      || canvasPresentation.selectedTool.regularPolygonSideCount != nil
      || canvasPresentation.selectedTool == .bezier || canvasPresentation.selectedTool == .ellipse
    {
      canvasPresentation.setDraftCurrentPoint(drawingPlacementPoint(point, modifiers: modifiers))
    } else if canvasPresentation.selectedTool == .arc {
      if let arcStartPoint = canvasPresentation.draftArcStartPoint {
        let placement = arcPlacementEndPoint(
          center: start,
          start: arcStartPoint,
          to: point,
          previousSweepAngleRad: canvasPresentation.draftArcSweepAngleRad,
          modifiers: modifiers
        )
        canvasPresentation.setDraftCurrentPoint(placement?.point)
        if let placement {
          canvasPresentation.setDraftArcSweepAngle(placement.sweepAngleRad)
        }
      } else {
        canvasPresentation.setDraftCurrentPoint(
          arcPlacementStartPoint(center: start, to: point, modifiers: modifiers))
        canvasPresentation.setDraftArcSweepAngle(nil)
      }
    } else {
      canvasPresentation.setDraftCurrentPoint(point)
    }
  }

  func handleCanvasCursor(_ point: ModelPoint?, canvasPoint: CGPoint?) {
    canvasPresentation.setCursor(
      modelPoint: point, canvasPoint: canvasPresentation.cursorCanvasPoint)
    canvasPresentation.setCursor(
      modelPoint: canvasPresentation.cursorModelPoint, canvasPoint: canvasPoint)
  }

  private func presentCompactInspectorForSelectionIfNeeded(hasSelection: Bool) {
    guard hasSelection,
      workspaceLayout.windowLayoutMode == .compact,
      workspacePreferences.inspectorPanelVisible
    else {
      return
    }
    workspaceLayout.setOverlayInspectorVisible(true)
  }
}
