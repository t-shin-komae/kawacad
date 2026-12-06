import Foundation

extension CanvasActionHandler {
  var stitchGuideStartPath: StitchGuidePath? {
    guard case .guide(let draft) = canvasPresentation.leatherDraft, draft.start == nil else {
      return nil
    }
    return guidePath(id: draft.entityID)
  }

  var leatherPatternPreview: LeatherPatternPreview? {
    let tool = canvasPresentation.selectedTool
    guard tool.isLeatherPatternTool else { return nil }
    var preview = LeatherPatternPreview(title: tool.displayName, message: tool.idleMessage)
    switch canvasPresentation.leatherDraft {
    case .guide(let draft):
      guard let path = guidePath(id: draft.entityID) else { return preview }
      guard let start = draft.start else {
        preview.message = AppStrings.tr("leather.pick_start")
        return preview
      }
      preview.points = [path.point(at: start)]
      if path.requiresDirection, draft.forward == nil {
        preview.message = AppStrings.tr("leather.pick_direction")
        return preview
      }
      preview.valueLabel = AppStrings.tr("leather.pitch")
      preview.value = draft.pitch
      if let result = guideStitches(draft) {
        preview.points = result.points
        preview.message = AppStrings.tr(
          "leather.guide_result", result.points.count, leatherNumber(result.spacing))
        preview.canCommit = true
      } else {
        preview.message = AppStrings.tr("leather.guide_invalid")
      }
    case .compare(let draft):
      let completed = draft.intervals.filter { $0.end != nil }
      for interval in draft.intervals {
        guard let curve = leatherCurve(id: interval.entityID) else { continue }
        preview.points.append(curve.point(at: interval.start))
        if let end = interval.end {
          preview.points.append(curve.point(at: end))
          preview.paths.append(
            (0...40).map { sample in
              curve.point(at: interval.start + (end - interval.start) * Double(sample) / 40)
            })
          preview.points += leatherEntities.compactMap { entity in
            guard interval.pointIDs.contains(entity.id), case .point(let point) = entity.geometry
            else { return nil }
            return point
          }
        }
      }
      if completed.count == 2,
        let first = seamLength(completed[0]), let second = seamLength(completed[1])
      {
        let values = [first, second]
        let lines = completed.enumerated().map { index, interval in
          let name = parts.first { $0.id == interval.partID }?.name ?? interval.partID
          let count = interval.pointIDs.count
          let length = leatherNumber(values[index])
          return count > 0
            ? AppStrings.tr("leather.seam_length_with_points", name, length, count)
            : AppStrings.tr("leather.seam_length", name, length)
        }
        var result =
          lines + [AppStrings.tr("leather.seam_difference", leatherNumber(abs(first - second)))]
        if completed.allSatisfy({ !$0.pointIDs.isEmpty }) {
          result.append(
            AppStrings.tr(
              "leather.point_difference",
              abs(completed[0].pointIDs.count - completed[1].pointIDs.count)))
        }
        preview.message = (result + [AppStrings.tr("leather.pick_points")]).joined(separator: "\n")
      } else if completed.count < draft.intervals.count {
        preview.message = AppStrings.tr("leather.pick_end")
      } else {
        preview.message = AppStrings.tr("leather.pick_second_line")
      }
    case .marks(let draft):
      preview.points = draft.positions
      preview.symbol = draft.symbol
      if draft.positions.count == 2 {
        preview.message = AppStrings.tr("leather.confirm_marks")
        preview.valueLabel = AppStrings.tr("leather.symbol")
        preview.value = draft.symbol
        preview.canCommit = !draft.symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      } else {
        preview.message = AppStrings.tr("leather.pick_second_mark")
      }
    case nil:
      break
    }
    return preview
  }

  func updateLeatherValue(_ value: String) {
    switch canvasPresentation.leatherDraft {
    case .guide(var draft):
      draft.pitch = value
      canvasPresentation.leatherDraft = .guide(draft)
    case .marks(var draft):
      draft.symbol = value
      canvasPresentation.leatherDraft = .marks(draft)
    default: break
    }
  }

  func placeLeatherPatternPoint(_ point: ModelPoint, tolerance: Double) {
    switch canvasPresentation.selectedTool {
    case .stitchGuide: placeStitchGuide(point, tolerance: tolerance)
    case .seamCompare: placeSeamComparison(point, tolerance: tolerance)
    case .registrationMarks:
      var draft = RegistrationMarksDraft()
      if case .marks(let existing) = canvasPresentation.leatherDraft { draft = existing }
      guard draft.positions.count < 2 else { return }
      draft.positions.append(point)
      canvasPresentation.leatherDraft = .marks(draft)
    default: break
    }
    if canvasPresentation.leatherDraft != nil { statusMessage = "" }
  }

  func commitLeatherPattern() {
    guard leatherPatternPreview?.canCommit == true else { return }
    let request: DocumentCommandRequest?
    switch canvasPresentation.leatherDraft {
    case .guide(let draft):
      guard let result = guideStitches(draft) else { return }
      let layer = activeDrawingLayerID(for: .point)
      let style = drawingSharedStyleID(for: .point)
      let commands = result.points.compactMap { point in
        commandFactory.makeAddEntityCommand(
          tool: .point, start: point, end: point, layerID: layer, styleID: style)?.request
      }
      guard commands.count == result.points.count else { return }
      request = commandFactory.makeCompoundCommand(
        commands, successMessage: AppStrings.tr("leather.guide_added", commands.count))
    case .marks(let draft):
      let symbol = draft.symbol.trimmingCharacters(in: .whitespacesAndNewlines)
      let texts = draft.positions.map { position in
        ProjectFreeText(
          id: "free-text:\(commandFactory.uuidProvider())", content: symbol,
          positionMM: position, fontSizeMM: 3)
      }
      request = commandFactory.makeRegistrationMarksCommand(texts)
    default: return
    }
    if let request, executeDocumentCommand(request) {
      clearPlacementDraft()
    }
  }

  private func placeStitchGuide(_ point: ModelPoint, tolerance: Double) {
    if case .guide(var draft) = canvasPresentation.leatherDraft {
      guard let path = guidePath(id: draft.entityID), let fraction = path.fraction(near: point)
      else { return }
      if let start = draft.start {
        guard path.requiresDirection, draft.forward == nil, abs(fraction - start) > 1e-9
        else { return }
        draft.forward = fraction > start
      } else {
        guard CanvasInteractionFeature.distance(path.point(at: fraction), point) <= tolerance
        else { return }
        draft.start = fraction
      }
      canvasPresentation.leatherDraft = .guide(draft)
      return
    }
    let candidates = leatherEntities.filter { entity in
      if let id = entity.derivedElementID {
        return derivedElements.first { $0.id == id }?.kind == .offsetCurve
      }
      switch entity.geometry {
      case .line(_, _, false), .circle: return true
      default: return false
      }
    }
    if let hit = nearestLeatherCurve(
      in: candidates, to: point, tolerance: tolerance, curve: guideCurve),
      guidePath(id: hit.entity.id) != nil
    {
      canvasPresentation.leatherDraft = .guide(StitchGuideDraft(entityID: hit.entity.id))
    }
  }

  private func guideCurve(_ entity: CanvasEntity) -> LeatherCurve? {
    if entity.derivedElementID != nil, case .line(let start, let end, true) = entity.geometry {
      return LeatherCurve(.line(start: start, end: end, centerLine: false))
    }
    return LeatherCurve(entity.geometry)
  }

  private func guidePath(id: String) -> StitchGuidePath? {
    let visible = leatherEntities
    guard let entity = visible.first(where: { $0.id == id }) else { return nil }
    guard let derivedID = entity.derivedElementID else {
      return guideCurve(entity).flatMap { StitchGuidePath([$0]) }
    }
    let resolved = visible.filter { $0.derivedElementID == derivedID }
      .sorted { ($0.derivedResolvedIndex ?? -1) < ($1.derivedResolvedIndex ?? -1) }
    guard resolved.count == entities.lazy.filter({ $0.derivedElementID == derivedID }).count
    else { return nil }
    let curves = resolved.compactMap(guideCurve)
    guard curves.count == resolved.count else { return nil }
    return StitchGuidePath(curves)
  }

  private func placeSeamComparison(_ point: ModelPoint, tolerance: Double) {
    var draft = SeamComparisonDraft()
    if case .compare(let existing) = canvasPresentation.leatherDraft { draft = existing }
    if let last = draft.intervals.indices.last, draft.intervals[last].end == nil {
      let interval = draft.intervals[last]
      guard let curve = leatherCurve(id: interval.entityID),
        let end = curve.fraction(near: point), abs(end - interval.start) * curve.length > 1e-6,
        CanvasInteractionFeature.distance(curve.point(at: end), point) <= tolerance
      else { return }
      draft.intervals[last].end = end
    } else if draft.intervals.count == 2 {
      guard let hit = nearestSeamPoint(to: point, tolerance: tolerance, intervals: draft.intervals)
      else { return }
      if draft.intervals[hit.interval].pointIDs.remove(hit.id) == nil {
        draft.intervals[hit.interval].pointIDs.insert(hit.id)
      }
    } else {
      let candidates = leatherEntities.filter { entity in
        guard let owner = leatherPart(containing: entity), owner.id != draft.intervals.first?.partID
        else { return false }
        if let id = entity.derivedElementID,
          derivedElements.first(where: { $0.id == id })?.kind != .offsetCurve
        {
          return false
        }
        switch entity.geometry {
        case .line(_, _, false), .arc: return true
        default: return false
        }
      }
      guard let hit = nearestLeatherCurve(in: candidates, to: point, tolerance: tolerance),
        let part = leatherPart(containing: hit.entity)
      else { return }
      draft.intervals.append(
        SeamInterval(entityID: hit.entity.id, partID: part.id, start: hit.fraction))
    }
    canvasPresentation.leatherDraft = .compare(draft)
  }

  private var leatherEntities: [CanvasEntity] {
    entities.filter { entity in
      !entity.isSuppressedByFillet
        && layers.first(where: { $0.id == entity.layerID })?.visible != false
        && leatherPart(containing: entity)?.visible != false
    }
  }

  private func leatherPart(containing entity: CanvasEntity) -> ProjectPart? {
    parts.first { part in
      part.entityIDs.contains(entity.id)
        || entity.derivedElementID.map(part.derivedElementIDs.contains) == true
    }
  }

  private func leatherCurve(id: String) -> LeatherCurve? {
    leatherEntities.first { $0.id == id }.flatMap { LeatherCurve($0.geometry) }
  }

  private func nearestLeatherCurve(
    in candidates: [CanvasEntity], to point: ModelPoint, tolerance: Double,
    curve: (CanvasEntity) -> LeatherCurve? = { LeatherCurve($0.geometry) }
  ) -> (entity: CanvasEntity, fraction: Double)? {
    var nearest: (CanvasEntity, Double)?
    var distance = tolerance
    for entity in candidates.reversed() {
      guard let curve = curve(entity), let fraction = curve.fraction(near: point)
      else { continue }
      let candidate = CanvasInteractionFeature.distance(curve.point(at: fraction), point)
      if candidate <= distance {
        nearest = (entity, fraction)
        distance = candidate
      }
    }
    return nearest
  }

  private func nearestSeamPoint(
    to click: ModelPoint, tolerance: Double, intervals: [SeamInterval]
  ) -> (id: String, interval: Int)? {
    let points = leatherEntities
    var nearest: (String, Int)?
    var distance = tolerance
    for (index, interval) in intervals.enumerated() {
      guard let end = interval.end, let curve = leatherCurve(id: interval.entityID) else {
        continue
      }
      for entity in points {
        guard case .point(let point) = entity.geometry, let fraction = curve.fraction(near: point)
        else { continue }
        let offset = CanvasInteractionFeature.distance(curve.point(at: fraction), point)
        let toClick = CanvasInteractionFeature.distance(click, point)
        guard toClick <= distance, offset <= 1e-6,
          fraction >= min(interval.start, end) - 1e-9,
          fraction <= max(interval.start, end) + 1e-9
        else { continue }
        nearest = (entity.id, index)
        distance = toClick
      }
    }
    return nearest
  }

  private func guideStitches(_ draft: StitchGuideDraft) -> (points: [ModelPoint], spacing: Double)?
  {
    guard let start = draft.start, let path = guidePath(id: draft.entityID),
      let pitch = Double(draft.pitch.trimmingCharacters(in: .whitespacesAndNewlines))
    else { return nil }
    guard !path.requiresDirection || draft.forward != nil else { return nil }
    return path.stitches(from: start, forward: draft.forward ?? true, pitch: pitch)
  }

  private func seamLength(_ interval: SeamInterval) -> Double? {
    guard let end = interval.end, let curve = leatherCurve(id: interval.entityID) else {
      return nil
    }
    return abs(end - interval.start) * curve.length
  }

  private func leatherNumber(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...3)))
  }
}
