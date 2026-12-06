import Foundation

/// Entity drawing and placement normalization actions.
extension CanvasActionHandler {
  private static let linePointSnapToleranceMM = 2.0
  private static let arcAngleSnapStepRad = Double.pi / 12.0

  func applyEntityCommand(for tool: CanvasTool, start: ModelPoint, end: ModelPoint) {
    guard cadSession.hasDocument else {
      statusMessage = AppStrings.tr("status.document_disconnected")
      return
    }
    guard
      let prepared = commandFactory.makeAddEntityCommand(
        tool: tool,
        start: start,
        end: end,
        layerID: activeDrawingLayerID(for: tool),
        styleID: drawingSharedStyleID(for: tool)
      )
    else {
      return
    }
    executeDocumentCommand(prepared.request)
  }

  func applyArcEntityCommand(
    center: ModelPoint,
    start: ModelPoint,
    end: ModelPoint,
    sweepReferenceRad: Double,
    connections: [(CoreControlPoint, CoreConstraintTarget)]
  ) -> Bool {
    guard cadSession.hasDocument else {
      statusMessage = AppStrings.tr("status.document_disconnected")
      return false
    }
    guard
      let request = commandFactory.makeAddArcEntityCommand(
        center: center,
        start: start,
        end: end,
        sweepReferenceRad: sweepReferenceRad,
        layerID: activeDrawingLayerID(for: .arc),
        styleID: drawingSharedStyleID(for: .arc),
        connections: connections
      )
    else {
      statusMessage = AppStrings.tr("status.arc_requires_distinct_start_and_sweep")
      return false
    }
    let success = executeDocumentCommand(request)
    guard success, let createdEntityID = currentDocumentState?.mutation?.created.entityIDs.last
    else {
      return false
    }
    canvasPresentation.setPrimaryEntityID(createdEntityID)
    canvasPresentation.setEntityIDs([createdEntityID])
    statusMessage = AppStrings.tr("status.arc_added_with_edit_hint")
    return true
  }

  func applyRoundHoleCommand(center: ModelPoint) {
    guard cadSession.hasDocument else {
      statusMessage = AppStrings.tr("status.document_disconnected")
      return
    }
    guard canvasPresentation.activeRoundHoleDiameterMM.isFinite,
      canvasPresentation.activeRoundHoleDiameterMM > 0
    else {
      statusMessage = AppStrings.tr("status.round_hole_diameter_positive")
      return
    }
    guard
      let request = commandFactory.makeAddRoundHoleCommand(
        center: center,
        diameterMM: canvasPresentation.activeRoundHoleDiameterMM,
        kind: canvasPresentation.activeRoundHoleKind,
        layerID: activeDrawingLayerID(for: .roundHole),
        styleID: drawingSharedStyleID(for: .roundHole)
      )
    else {
      statusMessage = AppStrings.tr("status.round_hole_diameter_positive")
      return
    }
    let success = executeDocumentCommand(request)
    guard success, let createdEntityID = currentDocumentState?.mutation?.created.entityIDs.last
    else {
      return
    }
    canvasPresentation.setPrimaryEntityID(createdEntityID)
    canvasPresentation.setEntityIDs([createdEntityID])
  }

  var circlePlacementTarget: CanvasEntity? {
    guard let id = pendingConstraintTargets.first?.entityID else { return nil }
    return entities.first { $0.id == id }
  }

  func addPointOnCircle(toward point: ModelPoint) -> Bool {
    guard let circle = circlePlacementTarget, let position = circle.pointOnCircle(toward: point),
      let prepared = commandFactory.makeAddEntityCommand(
        tool: .point, start: position, end: position, layerID: activeDrawingLayerID(for: .point),
        styleID: drawingSharedStyleID(for: .point))
    else { return false }
    let targets: [[String: Any]] = [
      ["entity": prepared.entityID], ["entity": circle.derivedElementID ?? circle.id],
    ]
    let label = CanvasTool.pointOnCircle.displayName
    let constraint = commandFactory.makeAddConstraintCommand(
      kind: CanvasTool.pointOnCircle.constraintKind, displayName: label, targets: targets)
    guard
      let command = commandFactory.makeCompoundCommand(
        [prepared.request, constraint], successMessage: AppStrings.tr("command.entity_added", label)
      )
    else { return false }
    return executeDocumentCommand(command)
  }

  func applyStitchStartPointCommand(at point: ModelPoint) {
    guard cadSession.hasDocument else {
      statusMessage = AppStrings.tr("status.document_disconnected")
      return
    }
    let id = "stitch-start:\(commandFactory.uuidProvider())"
    if executeDocumentCommand(
      commandFactory.makePlaceStitchStartPointCommand(id: id, position: point))
    {
      canvasPresentation.setStitchStartPointID(
        currentDocumentState?.mutation?.created.stitchStartPointIDs.last)
      canvasPresentation.setPrimaryEntityID(nil)
      canvasPresentation.setEntityIDs([])
      canvasPresentation.setConstraintID(nil)
      canvasPresentation.setMeasurementAnnotationID(nil)
      canvasPresentation.setFreeTextID(nil)
    }
  }

  @discardableResult
  func applyLineEntityCommand(
    start: ModelPoint,
    end: ModelPoint,
    startTarget: CanvasSelectionTarget?,
    endTarget: CanvasSelectionTarget?,
    orientation: LinePlacementOrientation?
  ) -> Bool {
    guard cadSession.hasDocument else {
      statusMessage = AppStrings.tr("status.document_disconnected")
      return false
    }
    let preparedLine = commandFactory.makeCreateLineGestureCommand(
      start: start,
      end: end,
      layerID: activeDrawingLayerID(for: .line),
      styleID: drawingSharedStyleID(for: .line),
      startTarget: startTarget?.constraintJSON,
      endTarget: endTarget?.constraintJSON,
      axis: orientation?.constraintKind
    )
    return executeDocumentCommand(preparedLine.request)
  }

  @discardableResult
  func applyRectangleEntityCommand(
    start: ModelPoint, end: ModelPoint, suppressesSnap: Bool
  ) -> Bool {
    guard cadSession.hasDocument else {
      statusMessage = AppStrings.tr("status.document_disconnected")
      return false
    }
    let corners = [
      start,
      ModelPoint(xMM: end.xMM, yMM: start.yMM),
      end,
      ModelPoint(xMM: start.xMM, yMM: end.yMM),
    ]
    let layerID = activeDrawingLayerID(for: .rectangle)
    let styleID = drawingSharedStyleID(for: .rectangle)
    let firstExternalTarget = suppressesSnap ? nil : linePointTarget(at: start)?.constraintJSON
    let oppositeExternalTarget = suppressesSnap ? nil : linePointTarget(at: end)?.constraintJSON
    var requests: [DocumentCommandRequest] = []
    var ids: [String] = []
    for index in corners.indices {
      let startTarget: [String: Any]? =
        index == 0
        ? firstExternalTarget
        : [
          "controlPoint": ["entity_id": ids[index - 1], "point": "end"]
        ]
      let endTarget: [String: Any]? =
        index == 1
        ? oppositeExternalTarget
        : index == 3 ? ["controlPoint": ["entity_id": ids[0], "point": "start"]] : nil
      let prepared = commandFactory.makeCreateLineGestureCommand(
        start: corners[index], end: corners[(index + 1) % 4],
        layerID: layerID, styleID: styleID,
        startTarget: startTarget, endTarget: endTarget,
        axis: index.isMultiple(of: 2) ? "horizontal" : "vertical"
      )
      requests.append(prepared.request)
      ids.append(prepared.entityID)
    }
    guard
      let compound = commandFactory.makeCompoundCommand(
        requests,
        successMessage: AppStrings.tr("command.entity_added", CanvasTool.rectangle.displayName)
      )
    else { return false }
    return executeDocumentCommand(compound)
  }

  @discardableResult
  func applyRegularPolygonEntityCommand(center: ModelPoint, vertex: ModelPoint, tool: CanvasTool)
    -> Bool
  {
    guard let count = tool.regularPolygonSideCount else { return false }
    let vertices = CanvasInteractionFeature.regularPolygonVertices(
      center: center, firstVertex: vertex, count: count)
    let sides = vertices.indices.map { index in
      commandFactory.makeCreateLineGestureCommand(
        start: vertices[index], end: vertices[(index + 1) % count],
        layerID: activeDrawingLayerID(for: tool), styleID: drawingSharedStyleID(for: tool),
        startTarget: nil, endTarget: nil, axis: nil)
    }
    let regularity = commandFactory.makeAddConstraintCommand(
      kind: "regularPolygon", displayName: AppStrings.tr("tool.regular_polygon"),
      targets: sides.map { CoreConstraintTarget.entity($0.entityID).jsonObject })
    guard
      let compound = commandFactory.makeCompoundCommand(
        sides.map(\.request) + [regularity],
        successMessage: AppStrings.tr("command.entity_added", tool.displayName))
    else { return false }
    return executeDocumentCommand(compound)
  }

  func placeEllipsePoint(_ point: ModelPoint) {
    guard let center = canvasPresentation.draftStartPoint else {
      canvasPresentation.setDraftStartPoint(point)
      canvasPresentation.setDraftCurrentPoint(point)
      statusMessage = AppStrings.tr("tool.ellipse.first_axis")
      return
    }
    guard let first = canvasPresentation.draftEllipseAxisPoint else {
      guard CanvasInteractionFeature.distance(center, point) > 0.000001 else {
        statusMessage = AppStrings.tr("status.ellipse_requires_axes")
        return
      }
      canvasPresentation.draftEllipseAxisPoint = point
      canvasPresentation.setDraftCurrentPoint(point)
      statusMessage = AppStrings.tr("tool.ellipse.second_axis")
      return
    }
    guard let ellipse = CanvasEllipse(center: center, first: first, second: point) else {
      statusMessage = AppStrings.tr("status.ellipse_requires_axes")
      return
    }
    let entity = CanvasEntity(
      id: "entity:ellipse-\(commandFactory.uuidProvider())", label: CanvasTool.ellipse.displayName,
      kind: .ellipse, layerID: activeDrawingLayerID(for: .ellipse),
      styleID: drawingSharedStyleID(for: .ellipse), geometry: .ellipse(ellipse))
    if let request = commandFactory.makeAddEntityCommand(
      entity, successMessage: AppStrings.tr("command.entity_added", entity.label)),
      executeDocumentCommand(request)
    {
      clearPlacementDraft()
    }
  }

  func placeBezierPoint(_ point: ModelPoint) {
    let points = canvasPresentation.draftBezierPoints
    if points.isEmpty {
      canvasPresentation.setDraftStartPoint(point)
      canvasPresentation.setDraftCurrentPoint(point)
      canvasPresentation.appendDraftBezierPoint(point)
      statusMessage = AppStrings.tr("tool.bezier.first_handle")
      return
    }
    if (points.count == 1 && CanvasInteractionFeature.distance(points[0], point) <= 0.0001)
      || (points.count == 3 && CanvasInteractionFeature.distance(points[2], point) <= 0.0001)
    {
      statusMessage = AppStrings.tr("status.bezier_handle_requires_distance")
      return
    }
    if points.count < 3 {
      canvasPresentation.appendDraftBezierPoint(point)
      statusMessage =
        points.count == 1
        ? AppStrings.tr("tool.bezier.end") : AppStrings.tr("tool.bezier.end_handle")
      return
    }

    let curve = CanvasBezier(
      start: points[0], startHandle: points[1], endHandle: point, end: points[2])
    let entity = CanvasEntity(
      id: "entity:bezier-\(commandFactory.uuidProvider())",
      label: CanvasTool.bezier.displayName, kind: .cubicBezier,
      layerID: activeDrawingLayerID(for: .bezier), styleID: drawingSharedStyleID(for: .bezier),
      geometry: .cubicBezier(curve))
    if let request = commandFactory.makeAddEntityCommand(
      entity, successMessage: AppStrings.tr("command.entity_added", entity.label)),
      executeDocumentCommand(request)
    {
      clearPlacementDraft()
    }
  }

  func drawingPlacementPoint(
    _ point: ModelPoint,
    modifiers: CanvasPlacementModifiers = CanvasPlacementModifiers()
  ) -> ModelPoint {
    CanvasInteractionFeature.drawingPlacementPoint(
      point,
      modifiers: modifiers,
      pointSnapEnabled: workspacePreferences.pointSnapEnabled,
      gridSnapEnabled: workspacePreferences.gridSnapEnabled,
      entities: entities,
      linePointSnapToleranceMM: Self.linePointSnapToleranceMM,
      gridSpacingMM: workspacePreferences.gridSpacingMM
    )
  }

  func linePlacementStartPoint(
    _ point: ModelPoint,
    modifiers: CanvasPlacementModifiers = CanvasPlacementModifiers()
  ) -> ModelPoint {
    drawingPlacementPoint(point, modifiers: modifiers)
  }

  func arcPlacementStartPoint(
    center: ModelPoint,
    to point: ModelPoint,
    modifiers: CanvasPlacementModifiers = CanvasPlacementModifiers()
  ) -> ModelPoint? {
    let candidate =
      arcEndpointTarget(modifiers) == nil
      ? drawingPlacementPoint(point, modifiers: modifiers) : point
    return CanvasInteractionFeature.distance(center, candidate) > 0.0001 ? candidate : nil
  }

  func arcEndpointTarget(_ modifiers: CanvasPlacementModifiers) -> CanvasSelectionTarget? {
    guard let target = modifiers.pointSnapTarget, target.isPointTarget,
      entities.contains(where: { $0.id == target.entityID && $0.derivedElementID == nil })
    else { return nil }
    switch target.controlPoint {
    case nil, .start, .end, .arcStart, .arcEnd: return target
    default: return nil
    }
  }

  func connectedArcPlacement(
    center: ModelPoint, start: ModelPoint, to point: ModelPoint,
    endTarget: CanvasSelectionTarget?, modifiers: CanvasPlacementModifiers
  ) -> ConnectedArcPlacement? {
    let startAttached = canvasPresentation.draftArcStartTarget != nil
    var adjustedCenter = center
    var adjustedStart = start
    if endTarget != nil {
      let endRadius = CanvasInteractionFeature.distance(center, point)
      guard CanvasInteractionFeature.distance(start, point) > 0.0001 else { return nil }
      if startAttached {
        if canvasPresentation.draftArcCenterPinned {
          guard abs(endRadius - CanvasInteractionFeature.distance(center, start)) <= 1e-7
          else { return nil }
        } else {
          let dx = point.xMM - start.xMM
          let dy = point.yMM - start.yMM
          let midX = start.xMM + dx / 2
          let midY = start.yMM + dy / 2
          let projection =
            ((center.xMM - midX) * dx + (center.yMM - midY) * dy) / (dx * dx + dy * dy)
          adjustedCenter = center.translatedBy(dxMM: -projection * dx, dyMM: -projection * dy)
        }
      } else {
        let startRadius = CanvasInteractionFeature.distance(center, start)
        guard endRadius > 0.0001, startRadius > 0.0001 else { return nil }
        let scale = endRadius / startRadius
        adjustedStart = center.translatedBy(
          dxMM: (start.xMM - center.xMM) * scale, dyMM: (start.yMM - center.yMM) * scale)
      }
    }
    let candidate = endTarget == nil ? drawingPlacementPoint(point, modifiers: modifiers) : point
    guard
      let end = CanvasInteractionFeature.arcPlacementEndPoint(
        center: adjustedCenter, start: adjustedStart, candidate: candidate,
        previousSweepAngleRad: canvasPresentation.draftArcSweepAngleRad,
        forceAxis: endTarget == nil && modifiers.forceAxis,
        angleSnapStepRad: Self.arcAngleSnapStepRad)
    else { return nil }
    return ConnectedArcPlacement(
      center: adjustedCenter, start: adjustedStart, end: end,
      connections: [startAttached ? adjustedStart : nil, endTarget != nil ? end.point : nil]
        .compactMap { $0 })
  }

  func arcPlacementFailure(endTarget: CanvasSelectionTarget?) -> String {
    if endTarget != nil, canvasPresentation.draftArcCenterPinned,
      canvasPresentation.draftArcStartTarget != nil
    {
      return AppStrings.tr("status.arc_end_off_pinned_circle")
    }
    return AppStrings.tr("status.arc_end_must_differ_angle")
  }

  func linePlacementEndPoint(
    from start: ModelPoint,
    to point: ModelPoint,
    modifiers: CanvasPlacementModifiers
  ) -> LinePlacementEnd {
    CanvasInteractionFeature.linePlacementEndPoint(
      from: start,
      to: point,
      modifiers: modifiers,
      pointSnapEnabled: workspacePreferences.pointSnapEnabled,
      gridSnapEnabled: workspacePreferences.gridSnapEnabled,
      entities: entities,
      linePointSnapToleranceMM: Self.linePointSnapToleranceMM,
      gridSpacingMM: workspacePreferences.gridSpacingMM
    )
  }

  func linePointTarget(at point: ModelPoint) -> CanvasSelectionTarget? {
    CanvasInteractionFeature.nearestLinePointTarget(
      entities: entities,
      near: point,
      toleranceMM: 0.001
    )?.target
  }

  func activeDrawingLayerID(for tool: CanvasTool) -> String {
    CanvasInteractionFeature.activeDrawingLayerID(
      for: tool,
      activeLayerID: canvasPresentation.activeLayerID,
      layers: layers
    )
  }

  func drawingSharedStyleID(for tool: CanvasTool) -> String? {
    CanvasInteractionFeature.drawingSharedStyleID(
      for: tool,
      activePatternDrawingStyleID: activePatternDrawingStyleID
    )
  }
}

struct ConnectedArcPlacement {
  let center: ModelPoint
  let start: ModelPoint
  let end: ArcPlacementResult
  let connections: [ModelPoint]
}
