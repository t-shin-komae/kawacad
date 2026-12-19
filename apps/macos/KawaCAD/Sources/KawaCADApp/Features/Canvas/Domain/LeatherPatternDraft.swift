import Foundation

extension CanvasTool {
  var isLeatherPatternTool: Bool {
    self == .stitchGuide || self == .seamCompare || self == .registrationMarks
  }
}

enum LeatherPatternDraft {
  case guide(StitchGuideDraft)
  case pair(PairedStitchDraft)
  case compare(SeamComparisonDraft)
  case marks(RegistrationMarksDraft)
}

struct StitchGuideDraft {
  let entityID: String
  var additionalIDs: [String] = []
  var invalidPathSelection = false
  var start: Double?
  var end: Double?
  var forward: Bool?
  var pitch = "4"
}

struct PairedStitchDraft {
  var seams: [PairedStitchSeam] = []
  var count = "30"
}

struct PairedStitchSeam {
  let entityID: String
  let partID: String
  var start: Double?
  var end: Double?
  var reversed = false

  func isComplete(on path: StitchGuidePath) -> Bool {
    start != nil && (path.closed || end != nil)
  }
}

struct SeamComparisonDraft {
  var intervals: [SeamInterval] = []
}

enum SeamPointID: Hashable {
  case point(String)
  case guideHole(String, Int)
}

struct SeamInterval {
  let entityID: String
  let partID: String
  let start: ModelPoint
  var additionalIDs: [String] = []
  var invalidPathSelection = false
  var forward = true
  var end: Double?
  var pointIDs: Set<SeamPointID> = []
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
  var offersPairedPlacement = false
  var numberedPoints: [(position: ModelPoint, number: Int)] = []
  var directionLabels: [String?] = []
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

  init?(stitchTarget entity: CanvasEntity) {
    if entity.derivedElementID != nil, case .line(let start, let end, true) = entity.geometry {
      self.init(.line(start: start, end: end, centerLine: false))
    } else {
      self.init(entity.geometry)
    }
  }

  var reversed: Self {
    switch self {
    case .line(let start, let end): return .line(end, start)
    case .circular(let center, let radius, let start, let sweep):
      return .circular(center: center, radius: radius, start: start + sweep, sweep: -sweep)
    }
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

}
