import Foundation

extension CanvasActionHandler {
  var stitchGuideStartPath: StitchGuidePath? {
    switch canvasPresentation.leatherDraft {
    case .guide(let draft) where draft.start == nil:
      return guidePath(id: draft.entityID, additionalIDs: draft.additionalIDs)
    case .pair(let draft):
      guard let seam = draft.seams.last, let path = guidePath(id: seam.entityID),
        !seam.isComplete(on: path)
      else { return nil }
      return path
    default: return nil
    }
  }

  var leatherPatternPreview: LeatherPatternPreview? {
    let tool = canvasPresentation.selectedTool
    guard tool.isLeatherPatternTool else { return nil }
    var preview = LeatherPatternPreview(title: tool.displayName, message: tool.idleMessage)
    switch canvasPresentation.leatherDraft {
    case .guide(let draft):
      guard let path = guidePath(id: draft.entityID, additionalIDs: draft.additionalIDs)
      else { return preview }
      if draft.invalidPathSelection {
        preview.message = AppStrings.tr("leather.path_disconnected")
        return preview
      }
      guard let start = draft.start else {
        preview.message = AppStrings.tr("leather.pick_path_start")
        return preview
      }
      preview.points = [path.point(at: start)]
      if path.requiresDirection, draft.forward == nil {
        preview.message = AppStrings.tr("leather.pick_direction")
        return preview
      }
      if path.closed {
        preview.directionLabels = [AppStrings.tr("leather.reverse_direction")]
      }
      preview.valueLabel = AppStrings.tr("leather.pitch")
      preview.value = draft.pitch
      if let result = guideStitches(draft) {
        preview.points = result.points
        preview.message = AppStrings.tr(
          "leather.guide_result", result.points.count, leatherNumber(result.spacing))
        if path.closed, draft.end == nil {
          preview.message += "\n" + AppStrings.tr("leather.optional_end")
        }
        preview.canCommit = true
      } else {
        preview.message = AppStrings.tr("leather.guide_invalid")
      }
    case .pair(let draft):
      updatePairedStitchPreview(&preview, draft: draft)
    case .compare(let draft):
      let completed = draft.intervals.filter { $0.end != nil }
      for interval in draft.intervals {
        guard let path = guidePath(id: interval.entityID, additionalIDs: interval.additionalIDs),
          let start = path.fraction(near: interval.start)
        else { continue }
        preview.directionLabels.append(
          path.closed && interval.end != nil
            ? AppStrings.tr("leather.reverse_seam", preview.directionLabels.count + 1) : nil)
        preview.points.append(path.point(at: start))
        if let end = interval.end {
          let forward = path.closed ? interval.forward : end >= start
          let span = path.span(from: start, to: end, forward: forward)
          preview.points.append(path.point(at: end))
          preview.paths.append(
            (0...80).map { sample in
              path.point(
                at: path.fraction(from: start, moving: span * Double(sample) / 80, forward: forward)
              )
            })
          preview.points += leatherEntities.compactMap { entity in
            guard interval.pointIDs.contains(entity.id), case .point(let point) = entity.geometry
            else { return nil }
            return point
          }
        }
      }
      if draft.intervals.last?.invalidPathSelection == true {
        preview.message = AppStrings.tr("leather.path_disconnected")
      } else if completed.count == 2,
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
        preview.message = AppStrings.tr("leather.pick_path_end")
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
      preview.offersPairedPlacement = tool == .stitchGuide
    }
    return preview
  }

  func updateLeatherValue(_ value: String) {
    switch canvasPresentation.leatherDraft {
    case .guide(var draft):
      draft.pitch = value
      canvasPresentation.leatherDraft = .guide(draft)
    case .pair(var draft):
      draft.count = value
      canvasPresentation.leatherDraft = .pair(draft)
    case .marks(var draft):
      draft.symbol = value
      canvasPresentation.leatherDraft = .marks(draft)
    default: break
    }
  }

  func reverseLeatherDirection(_ index: Int) {
    switch canvasPresentation.leatherDraft {
    case .guide(var draft):
      draft.forward = !(draft.forward ?? true)
      canvasPresentation.leatherDraft = .guide(draft)
    case .pair(var draft) where draft.seams.indices.contains(index):
      draft.seams[index].reversed.toggle()
      canvasPresentation.leatherDraft = .pair(draft)
    case .compare(var draft) where draft.intervals.indices.contains(index):
      draft.intervals[index].forward.toggle()
      draft.intervals[index].pointIDs.removeAll()
      canvasPresentation.leatherDraft = .compare(draft)
    default: break
    }
  }

  func placeLeatherPatternPoint(_ point: ModelPoint, tolerance: Double, extendsPath: Bool) {
    switch canvasPresentation.selectedTool {
    case .stitchGuide:
      if case .pair(let draft) = canvasPresentation.leatherDraft {
        placePairedStitchPoint(point, tolerance: tolerance, draft: draft)
      } else {
        placeStitchGuide(point, tolerance: tolerance, extendsPath: extendsPath)
      }
    case .seamCompare: placeSeamComparison(point, tolerance: tolerance, extendsPath: extendsPath)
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
      guard let result = guideStitches(draft),
        let entity = entities.first(where: { $0.id == draft.entityID })
      else { return }
      request = commandFactory.makeStitchGuidesCommand(
        [(entity.derivedElementID ?? entity.id, result.points)],
        layerID: activeDrawingLayerID(for: .point), styleID: drawingSharedStyleID(for: .point))
    case .pair(let draft):
      guard let results = pairedStitchResults(draft) else { return }
      request = commandFactory.makeStitchGuidesCommand(
        results.map { ($0.targetID, $0.points) }, layerID: activeDrawingLayerID(for: .point),
        styleID: drawingSharedStyleID(for: .point))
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

  private func placeStitchGuide(_ point: ModelPoint, tolerance: Double, extendsPath: Bool) {
    if case .guide(var draft) = canvasPresentation.leatherDraft {
      if draft.start == nil, extendsPath {
        extendPath(
          id: draft.entityID, additionalIDs: &draft.additionalIDs,
          invalid: &draft.invalidPathSelection, at: point, tolerance: tolerance)
      } else {
        guard !draft.invalidPathSelection,
          let path = guidePath(id: draft.entityID, additionalIDs: draft.additionalIDs),
          let fraction = path.fraction(near: point),
          CanvasInteractionFeature.distance(path.point(at: fraction), point) <= tolerance
        else { return }
        if let start = draft.start {
          guard abs(fraction - start) > 1e-9 else { return }
          if !path.closed { draft.forward = fraction > start }
          draft.end = fraction
        } else {
          draft.start = fraction
        }
      }
      canvasPresentation.leatherDraft = .guide(draft)
      return
    }
    if let hit = nearestLeatherCurve(
      in: seamCandidates, to: point, tolerance: tolerance,
      curve: guideCurve), guidePath(id: hit.entity.id) != nil
    {
      canvasPresentation.leatherDraft = .guide(StitchGuideDraft(entityID: hit.entity.id))
    }
  }

  private var seamCandidates: [CanvasEntity] {
    leatherEntities.filter { entity in
      if let id = entity.derivedElementID {
        return derivedElements.first { $0.id == id }?.kind == .offsetCurve
      }
      return LeatherCurve(entity.geometry) != nil
    }
  }

  private func extendPath(
    id: String, additionalIDs: inout [String], invalid: inout Bool,
    at point: ModelPoint, tolerance: Double
  ) {
    guard let first = leatherEntities.first(where: { $0.id == id }),
      first.derivedElementID == nil,
      let hit = nearestLeatherCurve(
        in: seamCandidates.filter { $0.derivedElementID == nil },
        to: point, tolerance: tolerance)
    else { return }
    var proposed = additionalIDs
    if hit.entity.id == id {
      invalid = false
      return
    } else if let index = proposed.firstIndex(of: hit.entity.id) {
      proposed.remove(at: index)
    } else {
      proposed.append(hit.entity.id)
    }
    invalid =
      leatherPart(containing: first)?.id != leatherPart(containing: hit.entity)?.id
      || guidePath(id: id, additionalIDs: proposed) == nil
    if !invalid { additionalIDs = proposed }
  }

  private func guideCurve(_ entity: CanvasEntity) -> LeatherCurve? {
    if entity.derivedElementID != nil, case .line(let start, let end, true) = entity.geometry {
      return LeatherCurve(.line(start: start, end: end, centerLine: false))
    }
    return LeatherCurve(entity.geometry)
  }

  func guidePath(id: String, additionalIDs: [String] = []) -> StitchGuidePath? {
    let visible = leatherEntities
    guard let entity = visible.first(where: { $0.id == id }) else { return nil }
    guard let derivedID = entity.derivedElementID else {
      let selected = [id] + additionalIDs
      let curves = selected.compactMap { id in visible.first { $0.id == id }.flatMap(guideCurve) }
      guard selected.count == curves.count else { return nil }
      return StitchGuidePath.connected(curves)
    }
    let resolved = visible.filter { $0.derivedElementID == derivedID }
      .sorted { ($0.derivedResolvedIndex ?? -1) < ($1.derivedResolvedIndex ?? -1) }
    guard resolved.count == entities.lazy.filter({ $0.derivedElementID == derivedID }).count
    else { return nil }
    let curves = resolved.compactMap(guideCurve)
    guard curves.count == resolved.count else { return nil }
    return StitchGuidePath(curves)
  }

  private func placeSeamComparison(_ point: ModelPoint, tolerance: Double, extendsPath: Bool) {
    var draft = SeamComparisonDraft()
    if case .compare(let existing) = canvasPresentation.leatherDraft { draft = existing }
    if let last = draft.intervals.indices.last, draft.intervals[last].end == nil {
      var interval = draft.intervals[last]
      if extendsPath {
        extendPath(
          id: interval.entityID, additionalIDs: &interval.additionalIDs,
          invalid: &interval.invalidPathSelection, at: point, tolerance: tolerance)
      } else {
        guard !interval.invalidPathSelection,
          let path = guidePath(
            id: interval.entityID,
            additionalIDs: interval.additionalIDs), let start = path.fraction(near: interval.start),
          let end = path.fraction(near: point), abs(end - start) * path.length > 1e-6,
          CanvasInteractionFeature.distance(path.point(at: end), point) <= tolerance
        else { return }
        interval.end = end
      }
      draft.intervals[last] = interval
    } else if draft.intervals.count == 2 {
      guard let hit = nearestSeamPoint(to: point, tolerance: tolerance, intervals: draft.intervals)
      else { return }
      if draft.intervals[hit.interval].pointIDs.remove(hit.id) == nil {
        draft.intervals[hit.interval].pointIDs.insert(hit.id)
      }
    } else {
      let candidates = seamCandidates.filter { entity in
        guard let owner = leatherPart(containing: entity) else { return false }
        return owner.id != draft.intervals.first?.partID
      }
      guard
        let hit = nearestLeatherCurve(
          in: candidates, to: point, tolerance: tolerance, curve: guideCurve),
        let part = leatherPart(containing: hit.entity), let curve = guideCurve(hit.entity),
        guidePath(id: hit.entity.id) != nil
      else { return }
      draft.intervals.append(
        SeamInterval(entityID: hit.entity.id, partID: part.id, start: curve.point(at: hit.fraction))
      )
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
      guard let end = interval.end,
        let path = guidePath(id: interval.entityID, additionalIDs: interval.additionalIDs),
        let start = path.fraction(near: interval.start)
      else { continue }
      let forward = path.closed ? interval.forward : end >= start
      let span = path.span(from: start, to: end, forward: forward)
      for entity in points {
        guard case .point(let point) = entity.geometry, let fraction = path.fraction(near: point),
          leatherPart(containing: entity).map({ $0.id == interval.partID }) != false
        else { continue }
        let offset = CanvasInteractionFeature.distance(path.point(at: fraction), point)
        let toClick = CanvasInteractionFeature.distance(click, point)
        let along = path.span(from: start, to: fraction, forward: forward)
        guard toClick <= distance, offset <= 1e-6, along <= span + 1e-9,
          path.closed || (fraction >= min(start, end) - 1e-9 && fraction <= max(start, end) + 1e-9)
        else { continue }
        nearest = (entity.id, index)
        distance = toClick
      }
    }
    return nearest
  }

  private func guideStitches(_ draft: StitchGuideDraft) -> (points: [ModelPoint], spacing: Double)?
  {
    guard let start = draft.start, !draft.invalidPathSelection,
      let path = guidePath(id: draft.entityID, additionalIDs: draft.additionalIDs),
      let pitch = Double(draft.pitch.trimmingCharacters(in: .whitespacesAndNewlines))
    else { return nil }
    guard !path.requiresDirection || draft.forward != nil else { return nil }
    return path.stitches(from: start, to: draft.end, forward: draft.forward ?? true, pitch: pitch)
  }

  private func seamLength(_ interval: SeamInterval) -> Double? {
    guard let end = interval.end,
      let path = guidePath(id: interval.entityID, additionalIDs: interval.additionalIDs),
      let start = path.fraction(near: interval.start)
    else { return nil }
    return path.span(from: start, to: end, forward: interval.forward) * path.length
  }

  private func leatherNumber(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...3)))
  }
}

extension CanvasActionHandler {
  func startPairedStitchPlacement() {
    guard canvasPresentation.selectedTool == .stitchGuide else { return }
    canvasPresentation.leatherDraft = .pair(PairedStitchDraft())
  }

  private func placePairedStitchPoint(
    _ point: ModelPoint, tolerance: Double, draft: PairedStitchDraft
  ) {
    var draft = draft
    if let index = draft.seams.indices.last,
      let path = guidePath(id: draft.seams[index].entityID),
      !draft.seams[index].isComplete(on: path)
    {
      guard let fraction = path.fraction(near: point),
        CanvasInteractionFeature.distance(path.point(at: fraction), point) <= tolerance
      else { return }
      if let start = draft.seams[index].start {
        guard abs(fraction - start) * path.length > 1e-6 else { return }
        draft.seams[index].end = fraction
      } else {
        draft.seams[index].start = fraction
      }
    } else {
      guard draft.seams.count < 2 else { return }
      let candidates = seamCandidates.filter { entity in
        guard let part = leatherPart(containing: entity), part.id != draft.seams.first?.partID,
          let path = guidePath(id: entity.id)
        else { return false }
        return path.isSingleLine || (draft.seams.isEmpty && path.closed)
      }
      guard
        let hit = nearestLeatherCurve(
          in: candidates, to: point, tolerance: tolerance,
          curve: guideCurve), let part = leatherPart(containing: hit.entity)
      else { return }
      draft.seams.append(PairedStitchSeam(entityID: hit.entity.id, partID: part.id))
    }
    canvasPresentation.leatherDraft = .pair(draft)
  }

  private struct PairedGuideResult {
    let targetID: String
    let points: [ModelPoint]
    let spacing: Double
  }

  private func pairedStitchResults(_ draft: PairedStitchDraft) -> [PairedGuideResult]? {
    guard draft.seams.count == 2, let count = Int(draft.count.trimmingCharacters(in: .whitespaces)),
      let first = draft.seams.first, let firstPath = guidePath(id: first.entityID)
    else { return nil }
    let results = draft.seams.compactMap { seam -> PairedGuideResult? in
      guard let start = seam.start, let path = guidePath(id: seam.entityID),
        let result = path.matchedStitches(
          from: start, to: seam.end, reversed: seam.reversed, count: count,
          halfPitch: firstPath.closed),
        let entity = entities.first(where: { $0.id == seam.entityID })
      else { return nil }
      return PairedGuideResult(
        targetID: entity.derivedElementID ?? entity.id, points: result.points,
        spacing: result.spacing)
    }
    return results.count == 2 ? results : nil
  }

  private func updatePairedStitchPreview(
    _ preview: inout LeatherPatternPreview, draft: PairedStitchDraft
  ) {
    if let seam = draft.seams.last, let path = guidePath(id: seam.entityID),
      !seam.isComplete(on: path)
    {
      preview.message = AppStrings.tr(
        path.closed
          ? "leather.pick_join_reference"
          : seam.start == nil ? "leather.pick_start" : "leather.pick_end")
    } else if draft.seams.count < 2 {
      preview.message = AppStrings.tr(
        draft.seams.isEmpty
          ? "leather.pick_pair_first"
          : "leather.pick_pair_second")
    } else {
      preview.valueLabel = AppStrings.tr("leather.hole_count")
      preview.value = draft.count
      guard let results = pairedStitchResults(draft) else {
        preview.message = AppStrings.tr("leather.hole_count_invalid")
        return
      }
      preview.canCommit = true
      preview.message = zip(draft.seams, results).map { seam, result in
        let name = parts.first { $0.id == seam.partID }?.name ?? seam.partID
        return AppStrings.tr("leather.pair_pitch", name, leatherNumber(result.spacing))
      }.joined(separator: "\n")
      preview.directionLabels = [1, 2].map { AppStrings.tr("leather.reverse_seam", $0) }
      for result in results {
        preview.points += result.points
        let step = max(1, (result.points.count + 9) / 10)
        preview.numberedPoints += result.points.enumerated().compactMap { offset, point in
          let number = offset + 1
          guard number == 1 || number == result.points.count || number.isMultiple(of: step)
          else { return nil }
          return (point, number)
        }
      }
      return
    }
    for seam in draft.seams {
      guard let start = seam.start, let path = guidePath(id: seam.entityID) else { continue }
      preview.points.append(path.point(at: start))
      if let end = seam.end { preview.points.append(path.point(at: end)) }
    }
  }
}
