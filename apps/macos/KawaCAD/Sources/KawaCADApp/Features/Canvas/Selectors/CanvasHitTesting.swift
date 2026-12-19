import CoreGraphics

struct CanvasHitTesting {
  let displayEntities: [CanvasEntity]
  let derivedElements: [ProjectDerivedElement]
  let selectedTool: CanvasTool
  let coordinateSpace: CanvasCoordinateSpace

  func entity(at point: CGPoint) -> CanvasEntity? {
    entity(at: point, preferring: [])
  }

  func entity(at point: CGPoint, preferring preferredEntityIDs: Set<String>) -> CanvasEntity? {
    let hits =
      displayEntities
      .reversed()
      .filter {
        if case .stitchGuide(let holes, _) = $0.geometry {
          return selectedTool == .select
            && holes.contains { hole in
              let center = coordinateSpace.canvasPoint(for: hole)
              return hypot(center.x - point.x, center.y - point.y)
                <= CanvasMetrics.entityLineHitTolerancePx
            }
        }
        let path: CGPath?
        switch $0.geometry {
        case .cubicBezier(let curve):
          path = curve.path(transform: coordinateSpace.canvasPoint(for:))
        case .ellipse(let ellipse):
          path = ellipse.path(transform: coordinateSpace.canvasPoint(for:))
        default: path = nil
        }
        if let path {
          return
            path
            .copy(
              strokingWithWidth: 2 * CanvasMetrics.entityLineHitTolerancePx,
              lineCap: .round, lineJoin: .round, miterLimit: 1
            )
            .contains(point)
        }
        return hitRect(for: $0)
          .insetBy(
            dx: -CanvasMetrics.entityCandidatePaddingPx,
            dy: -CanvasMetrics.entityCandidatePaddingPx
          )
          .contains(point)
      }
    if let guide = hits.first(where: { $0.kind == .stitchGuide }) {
      return guide
    }
    if selectedTool == .select,
      let preferred =
        hits
        .filter({ preferredEntityIDs.contains($0.id) })
        .min(by: { selectionHitRank(for: $0) < selectionHitRank(for: $1) })
    {
      return preferred
    }
    if selectedTool == .select {
      return hits.min { lhs, rhs in
        selectionHitRank(for: lhs) < selectionHitRank(for: rhs)
      }
    }
    return hits.first
  }

  func controlPointTarget(
    at point: CGPoint,
    includeEditHandles: Bool = false
  ) -> CanvasSelectionTarget? {
    let hits = controlPointTargets(at: point, includeEditHandles: includeEditHandles)
    if selectedTool == .select {
      return hits.min { lhs, rhs in
        selectionHitRank(for: lhs) < selectionHitRank(for: rhs)
      }
    }
    return hits.first
  }

  private func controlPointTargets(
    at point: CGPoint,
    includeEditHandles: Bool = false
  ) -> [CanvasSelectionTarget] {
    let usesBasePointsOnly = selectedTool == .pointOnLine || selectedTool == .tangent
    let hits =
      displayEntities
      .reversed()
      .filter { !usesBasePointsOnly || $0.derivedElementID == nil }
      .flatMap { includeEditHandles ? $0.editPointTargets : $0.pointSelectionTargets }
      .filter { includeEditHandles || ($0.target.controlPoint?.isConstraintCompatible ?? true) }
      .filter { !includeEditHandles || $0.target.controlPoint != nil }
      .filter { item in
        let canvasPoint = coordinateSpace.canvasPoint(for: item.point)
        let halfSize = CanvasMetrics.controlPointHitSizePx / 2
        return CGRect(
          x: canvasPoint.x - halfSize, y: canvasPoint.y - halfSize,
          width: CanvasMetrics.controlPointHitSizePx,
          height: CanvasMetrics.controlPointHitSizePx
        )
        .contains(point)
      }
      .map(\.target)
    return hits
  }

  func lineTarget(at point: CGPoint) -> CanvasSelectionTarget? {
    let tolerance = CanvasMetrics.entityLineHitTolerancePx
    let candidates = displayEntities.reversed().filter { entity in
      guard selectedTool == .pointOnLine, let id = entity.derivedElementID else { return true }
      return entity.sourceEntityID != nil
        && derivedElements.contains { $0.id == id && $0.kind == .offsetCurve }
    }
    let hits =
      candidates
      .flatMap(\.lineSelectionTargets)
      .filter { item in
        let start = coordinateSpace.canvasPoint(for: item.start)
        let end = coordinateSpace.canvasPoint(for: item.end)
        return Self.distanceFromCanvasPoint(point, toSegmentStart: start, end: end) <= tolerance
      }
    if selectedTool == .pointOnLine {
      let ranked = hits.map { item in
        let start = coordinateSpace.canvasPoint(for: item.start)
        let end = coordinateSpace.canvasPoint(for: item.end)
        return (item.target, Self.distanceFromCanvasPoint(point, toSegmentStart: start, end: end))
      }.sorted { $0.1 < $1.1 }
      guard let (closest, distance) = ranked.first else { return nil }
      if displayEntities.first(where: { $0.id == closest.entityID })?.derivedElementID != nil,
        ranked.dropFirst().contains(where: { $0.1 - distance <= 1 })
      {
        return nil
      }
      return closest
    }
    if selectedTool.prefersBaseLineTarget {
      return hits.min { lhs, rhs in
        selectionHitRank(for: lhs.target) < selectionHitRank(for: rhs.target)
      }?.target
    }
    return hits.first?.target
  }

  func preferredConstraintTarget(
    at point: CGPoint,
    pendingTargets: [CanvasSelectionTarget] = []
  ) -> CanvasSelectionTarget? {
    let spec = selectedTool.targetSelectionSpec
    let candidateLineTarget =
      spec.usesLineCandidate
      ? targetWithClickPoint(lineTarget(at: point), canvasPoint: point)
      : nil
    let pointTargets =
      spec.usesPointCandidate
      ? controlPointTargets(at: point)
      : []
    let candidatePointTarget = targetWithClickPoint(
      preferredPointTarget(for: selectedTool, from: pointTargets, pendingTargets: pendingTargets),
      canvasPoint: point
    )
    let entityTarget =
      spec.usesEntityCandidate
      ? targetWithClickPoint(entity(at: point)?.entitySelectionTarget, canvasPoint: point)
      : nil

    if selectedTool == .offset,
      let entityTarget,
      isFilletResolvedTarget(entityTarget)
    {
      return entityTarget
    }

    return CanvasSelectionPriority.preferredConstraintTarget(
      for: selectedTool,
      lineTarget: candidateLineTarget,
      pointTarget: candidatePointTarget,
      entityTarget: entityTarget,
      pendingTargets: pendingTargets
    )
  }

  private func preferredPointTarget(
    for tool: CanvasTool,
    from targets: [CanvasSelectionTarget],
    pendingTargets: [CanvasSelectionTarget]
  ) -> CanvasSelectionTarget? {
    guard let pendingTarget = pendingTargets.first else {
      return targets.first
    }
    if tool == .tangent {
      return targets.first(where: { candidate in
        tangentEndpointKindsCanPair(pendingTarget, candidate)
      }) ?? targets.first(where: { $0.wireTarget != pendingTarget.wireTarget }) ?? targets.first
    }
    return targets.first(where: { $0.wireTarget != pendingTarget.wireTarget }) ?? targets.first
  }

  private func tangentEndpointKindsCanPair(
    _ first: CanvasSelectionTarget,
    _ second: CanvasSelectionTarget
  ) -> Bool {
    guard first.entityID != second.entityID else {
      return false
    }
    func isBezierEndpoint(_ target: CanvasSelectionTarget) -> Bool {
      target.entityKind == .cubicBezier
        && (target.controlPoint == .start || target.controlPoint == .end)
    }
    if isBezierEndpoint(first) {
      return isBezierEndpoint(second) || second.isLineEndpointTarget || second.isArcEndpointTarget
    }
    if isBezierEndpoint(second) {
      return first.isLineEndpointTarget || first.isArcEndpointTarget
    }
    return (first.isLineEndpointTarget && second.isArcEndpointTarget)
      || (first.isArcEndpointTarget && second.isLineEndpointTarget)
  }

  func isValidConstraintTarget(
    _ target: CanvasSelectionTarget,
    pendingTargetCount: Int
  ) -> Bool {
    guard let entity = displayEntities.first(where: { $0.id == target.entityID }) else {
      return false
    }
    return selectedTool.acceptsSelectionTarget(
      target, entity: entity, pendingTargetCount: pendingTargetCount)
  }

  func hitRect(for entity: CanvasEntity) -> CGRect {
    switch entity.geometry {
    case .point(let point):
      let canvasPoint = coordinateSpace.canvasPoint(for: point)
      return CGRect(x: canvasPoint.x - 6, y: canvasPoint.y - 6, width: 12, height: 12)

    case .line(let start, let end, _):
      let startPoint = coordinateSpace.canvasPoint(for: start)
      let endPoint = coordinateSpace.canvasPoint(for: end)
      return CGRect(
        x: min(startPoint.x, endPoint.x),
        y: min(startPoint.y, endPoint.y),
        width: abs(endPoint.x - startPoint.x),
        height: abs(endPoint.y - startPoint.y)
      )

    case .circle(let center, let radiusMM), .arc(let center, let radiusMM, _, _):
      return rect(forCircleAt: center, radiusMM: radiusMM)

    case .ellipse(let ellipse):
      return ellipse.path(transform: coordinateSpace.canvasPoint(for:)).boundingBoxOfPath
    case .cubicBezier(let curve):
      return curve.path(transform: coordinateSpace.canvasPoint(for:)).boundingBoxOfPath
    case .stitchGuide, .unsupported:
      return .zero
    }
  }

  func isFilletResolvedEntity(_ entity: CanvasEntity) -> Bool {
    guard let derivedElementID = entity.derivedElementID else {
      return false
    }
    return derivedElements.contains { $0.id == derivedElementID && $0.kind == .fillet }
  }

  private func targetWithClickPoint(
    _ target: CanvasSelectionTarget?,
    canvasPoint: CGPoint
  ) -> CanvasSelectionTarget? {
    guard let target else {
      return nil
    }
    if target.isPointTarget {
      return target
    }
    return CanvasSelectionTarget(
      entityID: target.entityID,
      entityLabel: target.entityLabel,
      entityKind: target.entityKind,
      controlPoint: target.controlPoint,
      point: coordinateSpace.modelPoint(for: canvasPoint)
    )
  }

  private func selectionHitRank(for target: CanvasSelectionTarget) -> Int {
    guard let entity = displayEntities.first(where: { $0.id == target.entityID }) else {
      return 1
    }
    return selectionHitRank(for: entity)
  }

  private func selectionHitRank(for entity: CanvasEntity) -> Int {
    entity.derivedElementID == nil ? 0 : 1
  }

  private func isFilletResolvedTarget(_ target: CanvasSelectionTarget) -> Bool {
    guard let entity = displayEntities.first(where: { $0.id == target.entityID }) else {
      return false
    }
    return isFilletResolvedEntity(entity)
  }

  private func rect(forCircleAt center: ModelPoint, radiusMM: Double) -> CGRect {
    let centerPoint = coordinateSpace.canvasPoint(for: center)
    let radius = radiusMM * coordinateSpace.scale
    return CGRect(
      x: centerPoint.x - radius,
      y: centerPoint.y - radius,
      width: radius * 2,
      height: radius * 2
    )
  }

  static func distanceFromCanvasPoint(
    _ point: CGPoint,
    toSegmentStart start: CGPoint,
    end: CGPoint
  ) -> CGFloat {
    let dx = end.x - start.x
    let dy = end.y - start.y
    let lengthSquared = dx * dx + dy * dy
    guard lengthSquared > 0 else {
      return hypot(point.x - start.x, point.y - start.y)
    }
    let t = max(0, min(1, ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared))
    let projection = CGPoint(x: start.x + t * dx, y: start.y + t * dy)
    return hypot(point.x - projection.x, point.y - projection.y)
  }
}

extension CanvasTool {
  fileprivate var prefersBaseLineTarget: Bool {
    targetSelectionSpec.selectionPriority == .lineFirst
      || targetSelectionSpec.selectionPriority == .lineThenPoint
  }
}
