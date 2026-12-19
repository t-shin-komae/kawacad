import Foundation

struct StitchGuideSpacing {
  enum Measure {
    case alongSeam, shorterSeam, straight
  }

  let minimumMM: Double
  let maximumMM: Double
  let measure: Measure

  init?(_ guide: CanvasEntity, in entities: [CanvasEntity]) {
    guard case .stitchGuide(let holes, let targetIDs) = guide.geometry, holes.count >= 2 else {
      return nil
    }
    let path = Self.path(targetIDs: targetIDs, in: entities)
    let positions = path.map { path in
      holes.compactMap { path.fraction(near: $0, within: 1e-6) }
    }
    let distances: [Double]
    if let path, let positions, positions.count == holes.count, targetIDs.count == holes.count {
      distances = path.distancesBetweenSuccessivePositions(positions)
      measure = path.closed && holes.count == 2 ? .shorterSeam : .alongSeam
    } else {
      distances = zip(holes, holes.dropFirst()).map { CanvasInteractionFeature.distance($0, $1) }
      measure = .straight
    }
    guard let minimum = distances.min(), let maximum = distances.max() else { return nil }
    minimumMM = minimum
    maximumMM = maximum
  }

  private static func path(targetIDs: [String?], in entities: [CanvasEntity]) -> StitchGuidePath? {
    guard !targetIDs.contains(nil) else { return nil }
    let ids = Set(targetIDs.compactMap { $0 })
    if ids.count == 1, let id = ids.first {
      let resolved = entities.filter { $0.derivedElementID == id }
        .sorted { ($0.derivedResolvedIndex ?? -1) < ($1.derivedResolvedIndex ?? -1) }
      if !resolved.isEmpty {
        let curves = resolved.compactMap(LeatherCurve.init(stitchTarget:))
        guard curves.count == resolved.count else { return nil }
        return StitchGuidePath(curves)
      }
    }
    let curves = entities.filter { ids.contains($0.id) }.compactMap(
      LeatherCurve.init(stitchTarget:))
    guard curves.count == ids.count else { return nil }
    return StitchGuidePath.connected(curves)
  }

  var label: String {
    switch measure {
    case .alongSeam: return AppStrings.tr("leather.guide_spacing")
    case .shorterSeam: return AppStrings.tr("leather.guide_spacing_shorter")
    case .straight: return AppStrings.tr("leather.guide_spacing_straight")
    }
  }

  var formatted: String {
    let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2))
    let minimum = minimumMM.formatted(format)
    let maximum = maximumMM.formatted(format)
    if minimum == maximum {
      return AppStrings.tr("leather.guide_spacing_mm", minimum)
    }
    return AppStrings.tr("leather.guide_spacing_range_mm", minimum, maximum)
  }
}
