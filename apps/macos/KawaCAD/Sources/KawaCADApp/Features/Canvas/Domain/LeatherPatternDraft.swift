import Foundation

extension CanvasTool {
  var isLeatherPatternTool: Bool {
    self == .stitchGuide || self == .seamCompare || self == .registrationMarks
  }
}

enum LeatherPatternDraft {
  case guide(StitchGuideDraft)
  case compare(SeamComparisonDraft)
  case marks(RegistrationMarksDraft)
}

struct StitchGuideDraft {
  let entityID: String
  var start: Double?
  var end: Double?
  var pitch = "4"
}

struct SeamComparisonDraft {
  var intervals: [SeamInterval] = []
}

struct SeamInterval {
  let entityID: String
  let partID: String
  let start: Double
  var end: Double?
  var pointIDs: Set<String> = []
}

struct RegistrationMarksDraft {
  var positions: [ModelPoint] = []
  var symbol = "A"
}

struct LeatherPatternPreview {
  let title: String
  var message: String
  var valueLabel: String?
  var value = ""
  var canCommit = false
  var points: [ModelPoint] = []
  var paths: [[ModelPoint]] = []
  var symbol: String?
}

enum LeatherCurve {
  case line(ModelPoint, ModelPoint)
  case circular(center: ModelPoint, radius: Double, start: Double, sweep: Double)

  init?(_ geometry: CanvasGeometry) {
    switch geometry {
    case .line(let start, let end, false): self = .line(start, end)
    case .circle(let center, let radius):
      self = .circular(center: center, radius: radius, start: 0, sweep: 2 * .pi)
    case .arc(let center, let radius, let start, let sweep):
      self = .circular(center: center, radius: radius, start: start, sweep: sweep)
    default: return nil
    }
    guard length.isFinite, length > 0 else { return nil }
  }

  var length: Double {
    switch self {
    case .line(let start, let end): return hypot(end.xMM - start.xMM, end.yMM - start.yMM)
    case .circular(_, let radius, _, let sweep): return radius * abs(sweep)
    }
  }

  func point(at fraction: Double) -> ModelPoint {
    switch self {
    case .line(let start, let end):
      return start.translatedBy(
        dxMM: (end.xMM - start.xMM) * fraction, dyMM: (end.yMM - start.yMM) * fraction)
    case .circular(let center, let radius, let start, let sweep):
      let angle = start + sweep * fraction
      return center.translatedBy(dxMM: radius * cos(angle), dyMM: radius * sin(angle))
    }
  }

  func fraction(near point: ModelPoint) -> Double? {
    switch self {
    case .line(let start, let end):
      let dx = (end.xMM - start.xMM) / length
      let dy = (end.yMM - start.yMM) / length
      let along = (point.xMM - start.xMM) * dx + (point.yMM - start.yMM) * dy
      return min(max(along / length, 0), 1)
    case .circular(let center, _, let start, let sweep):
      let dx = point.xMM - center.xMM
      let dy = point.yMM - center.yMM
      guard dx != 0 || dy != 0 else { return nil }
      let turn = 2 * Double.pi
      let angle = (atan2(dy, dx) - start) * (sweep > 0 ? 1 : -1)
      let remainder = angle.truncatingRemainder(dividingBy: turn)
      let progress = remainder < 0 ? remainder + turn : remainder
      if progress <= abs(sweep) { return progress / abs(sweep) }
      return turn - progress <= progress - abs(sweep) ? 0 : 1
    }
  }

  func stitches(from start: Double, to end: Double?, pitch: Double) -> (
    points: [ModelPoint], spacing: Double
  )? {
    guard pitch.isFinite, pitch > 0 else { return nil }
    let maximum = 1000.0
    if let end {
      let steps = abs(end - start) * length / pitch
      let count = floor(steps + 1e-10) + 1
      guard count >= 2, count <= maximum else { return nil }
      let increment = (end > start ? pitch : -pitch) / length
      return ((0..<Int(count)).map { point(at: start + Double($0) * increment) }, pitch)
    }
    let count = max(2, (length / pitch).rounded())
    guard count <= maximum else { return nil }
    return ((0..<Int(count)).map { point(at: start + Double($0) / count) }, length / count)
  }
}
