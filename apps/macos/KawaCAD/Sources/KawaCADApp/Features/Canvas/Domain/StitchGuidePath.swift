import Foundation

struct StitchGuidePath {
  private let curves: [LeatherCurve]
  private let segmentEnds: [Double]
  let length: Double
  let closed: Bool

  var isSingleLine: Bool {
    guard curves.count == 1, case .line = curves[0] else { return false }
    return true
  }

  var requiresDirection: Bool { !closed }

  init?(_ curves: [LeatherCurve]) {
    guard let first = curves.first, let last = curves.last else { return nil }

    func connects(_ before: LeatherCurve, _ after: LeatherCurve) -> Bool {
      CanvasInteractionFeature.distance(before.point(at: 1), after.point(at: 0)) <= 0.001
    }

    guard zip(curves, curves.dropFirst()).allSatisfy({ connects($0.0, $0.1) })
    else { return nil }

    var distance = 0.0
    let ends = curves.map { curve in
      distance += curve.length
      return distance
    }
    guard distance.isFinite, distance > 0 else { return nil }

    self.curves = curves
    segmentEnds = ends
    length = distance
    if curves.count == 1, case .circular(_, _, _, let sweep) = first,
      abs(sweep) == 2 * Double.pi
    {
      closed = true
    } else {
      closed = curves.count > 1 && connects(last, first)
    }
  }

  /// Orders a selection of curves with unambiguous endpoint connections.
  static func connected(_ curves: [LeatherCurve]) -> Self? {
    guard let order = connectedOrder(curves) else { return nil }
    return Self(order.map { $0.reversed ? curves[$0.index].reversed : curves[$0.index] })
  }

  static func connectedOrder(_ curves: [LeatherCurve]) -> [(index: Int, reversed: Bool)]? {
    guard curves.count > 1 else { return curves.indices.map { ($0, false) } }
    func touches(_ point: ModelPoint, _ candidate: ModelPoint) -> Bool {
      CanvasInteractionFeature.distance(point, candidate) <= 0.001
    }
    let endpoints = curves.flatMap { [$0.point(at: 0), $0.point(at: 1)] }
    guard
      (0..<curves.count).allSatisfy({
        !touches(endpoints[2 * $0], endpoints[2 * $0 + 1])
      })
    else { return nil }
    let neighbors = endpoints.map { point in
      endpoints.indices.filter { touches(point, endpoints[$0]) }
    }
    guard neighbors.allSatisfy({ $0.count <= 2 }) else { return nil }
    var endpoint = neighbors.firstIndex { $0.count == 1 } ?? 0
    var visited = Set<Int>()
    var ordered: [(index: Int, reversed: Bool)] = []
    while visited.insert(endpoint / 2).inserted {
      ordered.append((endpoint / 2, !endpoint.isMultiple(of: 2)))
      let other = endpoint ^ 1
      guard let next = neighbors[other].first(where: { $0 != other }) else { break }
      endpoint = next
    }
    guard ordered.count == curves.count else { return nil }
    return ordered
  }

  func fraction(onSegment index: Int, at ratio: Double) -> Double? {
    guard curves.indices.contains(index), (0...1).contains(ratio) else { return nil }
    let start = index == 0 ? 0 : segmentEnds[index - 1]
    let position = (start + ratio * curves[index].length) / length
    return closed && position == 1 ? 0 : position
  }

  private func span(from start: Double, to end: Double, forward: Bool) -> Double {
    let distance = (end - start) * (forward ? 1 : -1)
    if closed { return distance < 0 ? 1 + distance : distance }
    return abs(distance)
  }

  private func fraction(from start: Double, moving distance: Double, forward: Bool) -> Double {
    let position = start + (forward ? distance : -distance)
    return closed ? position - floor(position) : position
  }

  func fraction(near point: ModelPoint) -> Double? {
    var closestDistance = Double.infinity
    var closestFraction: Double?
    for (index, curve) in curves.enumerated() {
      guard let fraction = curve.fraction(near: point) else { continue }
      let distance = CanvasInteractionFeature.distance(curve.point(at: fraction), point)
      if distance < closestDistance {
        closestDistance = distance
        let start = index == 0 ? 0 : segmentEnds[index - 1]
        closestFraction = (start + fraction * curve.length) / length
      }
    }
    return closestFraction
  }

  func fraction(near point: ModelPoint, within tolerance: Double) -> Double? {
    guard let fraction = fraction(near: point),
      CanvasInteractionFeature.distance(self.point(at: fraction), point) <= tolerance
    else { return nil }
    return fraction
  }

  func interval(from start: Double, to end: Double, forward: Bool) -> Interval {
    Interval(path: self, start: start, end: end, forward: closed ? forward : end >= start)
  }

  struct Interval {
    fileprivate let path: StitchGuidePath
    fileprivate let start: Double
    fileprivate let end: Double
    fileprivate let forward: Bool

    private var span: Double { path.span(from: start, to: end, forward: forward) }

    var length: Double { span * path.length }
    var endPoint: ModelPoint { path.point(at: end) }

    func points(sampleCount: Int) -> [ModelPoint] {
      let span = self.span
      return (0...sampleCount).map { sample in
        path.point(
          at: path.fraction(
            from: start, moving: span * Double(sample) / Double(sampleCount), forward: forward))
      }
    }

    func contains(_ point: ModelPoint) -> Bool {
      guard let fraction = path.fraction(near: point, within: 1e-6) else { return false }
      let along = path.span(from: start, to: fraction, forward: forward)
      return along <= span + 1e-9
        && (path.closed
          || (fraction >= min(start, end) - 1e-9 && fraction <= max(start, end) + 1e-9))
    }
  }

  func point(at fraction: Double) -> ModelPoint {
    let distance = min(max(fraction, 0), 1) * length
    let index = segmentEnds.firstIndex(where: { $0 >= distance }) ?? (curves.count - 1)
    let start = index == 0 ? 0 : segmentEnds[index - 1]
    return curves[index].point(at: (distance - start) / curves[index].length)
  }

  func distancesBetweenSuccessivePositions(_ positions: [Double]) -> [Double] {
    let pairs = Array(zip(positions, positions.dropFirst()))
    guard closed else { return pairs.map { abs($1 - $0) * length } }
    let forward = pairs.map { span(from: $0, to: $1, forward: true) * length }
    let backward = pairs.map { span(from: $0, to: $1, forward: false) * length }
    return forward.reduce(0, +) <= backward.reduce(0, +) ? forward : backward
  }

  func matchedStitches(
    from start: Double, to finish: Double?, reversed: Bool, count: Int, halfPitch: Bool
  ) -> (points: [ModelPoint], spacing: Double)? {
    guard (2...1000).contains(count) else { return nil }
    let origin: Double
    let span: Double
    let forward: Bool
    if closed {
      guard halfPitch else { return nil }
      origin = start
      span = 1
      forward = !reversed
    } else {
      guard let finish, abs(finish - start) * length > 1e-6 else { return nil }
      origin = reversed ? finish : start
      span = abs(finish - start)
      forward = reversed ? start > finish : finish > start
    }
    let spacing = span * length / Double(halfPitch ? count : count - 1)
    let points = (0..<count).map { index in
      let offset = (Double(index) + (halfPitch ? 0.5 : 0)) * spacing / length
      return point(at: fraction(from: origin, moving: offset, forward: forward))
    }
    return (points, spacing)
  }

  func stitches(from start: Double, to end: Double? = nil, forward: Bool, pitch: Double) -> (
    points: [ModelPoint], spacing: Double
  )? {
    guard pitch.isFinite, pitch > 0 else { return nil }

    let spacing: Double
    let count: Double
    if closed, end == nil {
      count = max(2, (length / pitch).rounded())
      spacing = length / count
    } else {
      let available =
        (end.map { span(from: start, to: $0, forward: forward) }
          ?? (forward ? 1 - start : start)) * length
      count = floor(available / pitch + 1e-10) + 1
      spacing = pitch
    }
    guard count >= 2, count <= 1000 else { return nil }

    let points = (0..<Int(count)).map { index in
      point(at: fraction(from: start, moving: Double(index) * spacing / length, forward: forward))
    }
    return (points, spacing)
  }
}
