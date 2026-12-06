import models.NumericalSolver
import models.RecalculationModel

/-!
# オフセットとフィレットの数値モデル

入力図形を連続した経路として扱い、オフセット距離やフィレット半径から候補図形を生成する。
浮動小数点演算を用いる実行例を収録する。曲線の近似や交差判定の対象範囲は、該当する関数のコメントに示す。
-/

namespace KawaCAD.DerivedGeometry
open KawaCAD.Constraints
open KawaCAD.NumericalSolver (XY norm unit radians)
open KawaCAD.EditSpecification (OffsetDirection)

abbrev Line := Segment Float

structure Arc where
  center : XY
  radius : Float
  start : Float
  sweep : Float

structure Cubic where
  start : XY
  firstHandle : XY
  secondHandle : XY
  finish : XY

inductive Piece where
  | line (edge : Line)
  | arc (arc : Arc)
  | circle (circle : Circle Float)
  | bezier (curve : Cubic)

inductive Error where
  | invalidDimension | disconnected | degenerate | collapse | foldback | selfIntersection
  | tolerance | unsupported | noTangent
  deriving DecidableEq, Repr

abbrev GeometryResult := Except Error

def require (error : Error) : Option α → GeometryResult α
  | some item => .ok item
  | none => .error error

def epsilon : Float := 0.000001
def near (a b : XY) : Bool := norm (sub a b) ≤ epsilon

def degrees (rad : Float) : Float := rad * (180 / 3.141592653589793)
def sign (value : Float) : Float := if value < 0 then -1 else 1

def wrap (angle : Float) : Float := angle - 360 * (angle / 360).floor

def angleFrom (center p : XY) : Float :=
  let r := sub p center
  degrees (r.y.atan2 r.x)

def unitAt (angle : Float) : XY := ⟨(radians angle).cos, (radians angle).sin⟩

def Arc.point (arc : Arc) (ratio : Float) : XY :=
  add arc.center (scale arc.radius (unitAt (arc.start + ratio * arc.sweep)))

def Arc.progress (arc : Arc) (pos : XY) : Float :=
  wrap (sign arc.sweep * (angleFrom arc.center pos - arc.start))


def Piece.endpoints : Piece → Option Line
  | .line edge => some edge
  | Piece.arc a => some (Arc.point a 0, Arc.point a 1)
  | .bezier curve => some (curve.start, curve.finish)
  | .circle _ => none

def finitePoint (p : XY) : Bool := p.x.isFinite && p.y.isFinite

def Piece.valid : Piece → Bool
  | .line (p,q) => finitePoint p && finitePoint q && norm (sub p q) > epsilon
  | Piece.arc a => finitePoint a.center && a.radius.isFinite && a.radius > epsilon &&
      a.start.isFinite && a.sweep.isFinite && a.sweep.abs > epsilon && a.sweep.abs < 360
  | Piece.circle c => finitePoint c.center && c.radius.isFinite && c.radius > epsilon
  | .bezier curve => [curve.start, curve.firstHandle, curve.secondHandle, curve.finish].all finitePoint &&
      norm (sub curve.firstHandle curve.start) > epsilon &&
      norm (sub curve.secondHandle curve.finish) > epsilon

def consecutive (items : List α) : List (α × α) := items.zip (items.drop 1)

def cyclic (items : List α) : List (α × α) := items.zip (items.drop 1 ++ items.take 1)

def pathConnected (ends : List Line) (closed : Bool) : Bool :=
  let pairs := if closed then cyclic ends else consecutive ends
  pairs.all (fun (a,b) => near a.2 b.1)

def directionUnit (p : XY) : GeometryResult XY :=
  require .degenerate (unit p)

def offsetLine (edge : Line) (leftDistance : Float) : GeometryResult Line := do
  let tangent ← directionUnit (direction edge)
  let delta := scale leftDistance (normal tangent)
  return (add edge.1 delta, add edge.2 delta)

def offsetRadius (radius delta : Float) : GeometryResult Float :=
  let new := radius + delta
  if !new.isFinite || new ≤ epsilon then .error .collapse else .ok new

def lerp (a b : XY) (t : Float) : XY := add a (scale t (sub b a))

def Cubic.at (c : Cubic) (t : Float) : XY :=
  let a := lerp c.start c.firstHandle t
  let b := lerp c.firstHandle c.secondHandle t
  let d := lerp c.secondHandle c.finish t
  lerp (lerp a b t) (lerp b d t) t

def Cubic.velocity (c : Cubic) (t : Float) : XY :=
  let a := sub c.firstHandle c.start
  let b := sub c.secondHandle c.firstHandle
  let d := sub c.finish c.secondHandle
  scale 3 (lerp (lerp a b t) (lerp b d t) t)

def Cubic.offsetAt (c : Cubic) (distance t : Float) : GeometryResult XY := do
  let tangent ← require .foldback (unit (c.velocity t))
  return add (c.at t) (scale distance (normal tangent))

/-- 区間全体でオフセット曲線と線分補間の距離を抑える。
    元曲線の加速度の上界と速度の下界から、単位法線の二階微分を抑える。 -/
def Cubic.chordErrorBound (c : Cubic) (distance lo hi : Float) : Float :=
  let acceleration := fun a b d => scale 6 (sub (sub d b) (sub b a))
  let first := acceleration c.start c.firstHandle c.secondHandle
  let last := acceleration c.firstHandle c.secondHandle c.finish
  let accel := lerp first last
  let jerk := sub last first
  let startAccel := accel lo
  let endAccel := accel hi
  let maxAccel := max (norm startAccel) (norm endAccel)
  let interval := hi - lo
  let mid := (lo + hi) / 2
  let v0 := c.velocity lo
  let v1 := add v0 (scale (interval / 2) startAccel)
  let v2 := c.velocity hi
  let midSpeed := norm (c.velocity mid)
  let minSpeed := midSpeed - maxAccel * interval / 2
  let minSpeed := match unit (c.velocity mid) with
    | some axis => max minSpeed (min (dot axis v0) (min (dot axis v1) (dot axis v2)))
    | none => minSpeed
  if minSpeed <= epsilon then 1.0 / 0.0 else
    let crossStart := cross v0 startAccel
    let crossEnd := cross v2 endAccel
    let rateStart := cross v0 jerk
    let rateEnd := cross v2 jerk
    let crossControl := crossStart + rateStart * interval / 2
    let crossBound := max crossStart.abs (max crossControl.abs crossEnd.abs)
    let rateBound := max rateStart.abs rateEnd.abs
    let angleRate := crossBound / minSpeed / minSpeed
    let angleAcceleration := rateBound / minSpeed / minSpeed + 2 * angleRate * maxAccel / minSpeed
    let normalAccel := angleAcceleration + angleRate * angleRate
    (maxAccel + distance.abs * normalAccel) * interval * interval / 8

def bezierOffsetInterval (c : Cubic) (distance tolerance : Float) :
    Nat → Nat → Float → Float → XY → XY → GeometryResult (List Line × Nat)
  | fuel, budget, lo, hi, start, finish => do
    if budget == 0 then throw .tolerance
    let mid := (lo + hi) / 2
    let middle ← c.offsetAt distance mid
    let q1 ← c.offsetAt distance ((lo + mid) / 2)
    let q3 ← c.offsetAt distance ((mid + hi) / 2)
    let chord := sub finish start
    let progressing := (consecutive [start, q1, middle, q3, finish]).all
      (fun edge => dot (direction edge) chord > 0)
    let flat := c.chordErrorBound distance lo hi ≤ tolerance
    if progressing && flat then
      if dot chord (sub (c.at hi) (c.at lo)) ≤ 0 then throw .foldback
      return ([(start, finish)], budget - 1)
    else
      match fuel with
      | 0 => throw .tolerance
      | fuel + 1 =>
        let (before, remaining) ← bezierOffsetInterval c distance tolerance fuel budget lo mid start middle
        let (after, remaining) ← bezierOffsetInterval c distance tolerance fuel remaining mid hi middle finish
        return (before ++ after, remaining)

/-- A monotone straight curve has constant direction, including near short handles. -/
def Cubic.forwardStraight (c : Cubic) : Bool :=
  let axis := sub c.finish c.start
  let first := sub c.firstHandle c.start
  let middle := sub c.secondHandle c.firstHandle
  let last := sub c.finish c.secondHandle
  let a := dot axis first
  let b := dot axis middle
  let d := dot axis last
  [first, middle, last].all (fun v => cross axis v == 0) &&
    a > 0 && d > 0 && b > -(a.sqrt * d.sqrt)

def shiftedPiece (source : Piece) (leftDistance : Float) : GeometryResult (List Piece) := do
  match source with
  | .line line => return [.line (← offsetLine line leftDistance)]
  | .arc arc =>
    let radius ← offsetRadius arc.radius (-sign arc.sweep * leftDistance)
    return [.arc { arc with radius }]
  | .bezier curve =>
    let start ← curve.offsetAt leftDistance 0
    let finish ← curve.offsetAt leftDistance 1
    if curve.forwardStraight then return [.line (start, finish)]
    let (edges, _) ← bezierOffsetInterval curve leftDistance 0.02 28 32768 0 1 start finish
    return edges.map Piece.line
  | .circle _ => throw .unsupported

-- 平行判定のしきい値は方向ベクトルのなす角の正弦に適用する。
-- 同じ角度であれば、入力辺の長さだけが変わっても判定は変わらない。
def lineIntersection (a b : Line) : GeometryResult XY := do
  let u ← directionUnit (direction a)
  let v ← directionUnit (direction b)
  let d := cross u v
  if d.abs ≤ 0.000000001 then throw .degenerate
  return add a.1 (scale (cross (sub b.1 a.1) v / d) u)

def connector (vertex start finish : XY) : GeometryResult Piece := do
  let r := norm (sub start vertex)
  if r ≤ epsilon || (r - norm (sub finish vertex)).abs > epsilon then throw .disconnected
  let a := angleFrom vertex start
  let sweep := wrap (angleFrom vertex finish - a + 180) - 180
  if sweep.abs ≤ epsilon then throw .degenerate
  return .arc ⟨vertex, r, a, sweep⟩

structure OffsetGroup where
  source : Line
  pieces : List Piece

def Arc.containsInterior (arc : Arc) (pos : XY) : Bool :=
  let t := arc.progress pos
  t > epsilon && t < arc.sweep.abs - epsilon

/-- 直線と円の交点のうち、線分と円弧の両方の内点を線分の始点側から並べる。 -/
def lineArcIntersections (line : Line) (arc : Arc) : List XY :=
  match unit (direction line) with
  | none => []
  | some u =>
    let delta := sub arc.center line.1
    let along := dot delta u
    let height := cross u delta
    let disc := arc.radius * arc.radius - height * height
    if disc ≤ 0 then [] else
      [along - disc.sqrt, along + disc.sqrt].filterMap fun t =>
        let p := add line.1 (scale t u)
        if t > epsilon && t < norm (direction line) - epsilon && arc.containsInterior p
        then some p else none

def groupJoint (closed : Bool) (a b : OffsetGroup) : GeometryResult (XY × Option Piece) := do
  let last ← require .degenerate a.pieces.getLast?
  let first ← require .degenerate b.pieces.head?
  let (_, p) ← require .degenerate last.endpoints
  let (q, _) ← require .degenerate first.endpoints
  if near p q then return (p, none)
  match last, first with
  | .line u, .line v =>
    if closed then return (← lineIntersection u v, none)
    else return (p, some (← connector a.source.2 p q))
  | .line line, .arc arc =>
    if closed then
      if let some joint := (lineArcIntersections line arc).getLast? then
        return (joint, none)
    return (p, some (← connector a.source.2 p q))
  | .arc arc, .line line =>
    if closed then
      if let some joint := (lineArcIntersections line arc).head? then
        return (joint, none)
    return (p, some (← connector a.source.2 p q))
  | _, _ => return (p, some (← connector a.source.2 p q))

def trimGroup (group : OffsetGroup) (before after : Option (XY × Option Piece)) :
    GeometryResult (List Piece) := do
  let pieces := group.pieces.toArray
  let adjusted ← pieces.toList.zipIdx.mapM fun (piece, i) =>
    let atStart := if i = 0 then before.bind (fun (p, conn) => if conn.isNone then some p else none) else none
    let atEnd := if i + 1 = pieces.size then after.bind (fun (p, conn) => if conn.isNone then some p else none) else none
    match piece with
    | .line (a,b) => do
      let p := atStart.getD a
      let q := atEnd.getD b
      let u ← directionUnit (sub b a)
      if dot u (sub q p) ≤ epsilon then throw .collapse
      return Piece.line (p,q)
    | .arc arc => do
      let lo := ((atStart.filter arc.containsInterior).map arc.progress).getD 0
      let hi := ((atEnd.filter arc.containsInterior).map arc.progress).getD arc.sweep.abs
      if hi - lo ≤ epsilon then throw .collapse
      return .arc { arc with start := arc.start + sign arc.sweep * lo, sweep := sign arc.sweep * (hi - lo) }
    | _ => pure piece
  return adjusted ++ (after.bind Prod.snd).toList

def properLineCrossing (a b : Line) : Bool :=
  let u := direction a
  let v := direction b
  let sideA := cross u (sub b.1 a.1)
  let sideB := cross u (sub b.2 a.1)
  let sideC := cross v (sub a.1 b.1)
  let sideD := cross v (sub a.2 b.1)
  sideA * sideB < 0 && sideC * sideD < 0

def lineArcCrossing (line : Line) (arc : Arc) : Bool :=
  !(lineArcIntersections line arc).isEmpty

def arcCrossing (a b : Arc) : Bool :=
  let delta := sub b.center a.center
  let d := norm delta
  if d ≤ epsilon then false else
    let u := scale (1 / d) delta
    let along := (a.radius*a.radius - b.radius*b.radius + d*d) / (2*d)
    let disc := a.radius*a.radius - along*along
    disc > 0 && ([-1, 1] : List Float).any fun side =>
      let pos := add (add a.center (scale along u)) (scale (side * disc.sqrt) (normal u))
      a.containsInterior pos && b.containsInterior pos

def piecesCross (a b : Piece) : Bool :=
  match a, b with
  | .line u, .line v => properLineCrossing u v
  | .line line, .arc arc | .arc arc, .line line => lineArcCrossing line arc
  | .arc a, .arc b => arcCrossing a b
  | _, _ => false

def hasCrossing (pieces : List Piece) : Bool :=
  pieces.zipIdx.any (fun (piece, i) => (pieces.drop (i+1)).any (piecesCross piece))

-- 閉じた経路の内側を符号付き面積から求める。
-- 曲線の端点を直線で結んで近似すると面積が変わるため、各区間で位置と速度の外積を積分する。
def signedAreaTwice : Piece → Float
  | .line (a,b) => cross a b
  | .arc a => cross a.center (sub (a.point 1) (a.point 0)) + a.radius*a.radius*radians a.sweep
  | .bezier c =>
    -- 3次ベジェ曲線の多項式係数を使い、位置 B と導関数 B′ の外積を積分する。
    let a := c.start
    let b := scale 3 (sub c.firstHandle a)
    let d := scale 3 (add (sub c.secondHandle (scale 2 c.firstHandle)) a)
    let e := sub (add c.finish (scale 3 c.firstHandle)) (add a (scale 3 c.secondHandle))
    cross a (sub c.finish a) + cross b d / 3 + cross b e / 2 + cross d e / 5
  | .circle c => 2 * 3.141592653589793 * c.radius*c.radius

/-- 元の経路から距離を取って各区間を生成し、隣り合う区間の端を接続する。
    閉じた経路では、退化や進行方向の反転など、閉じたオフセットとして成立しない候補を除外する。 -/
def offsetPath (sources : List Piece) (side : OffsetDirection) (distance : Float)
    (closed : Bool) : GeometryResult (List Piece) := do
  if !distance.isFinite || distance ≤ epsilon then throw .invalidDimension
  if sources.isEmpty || !sources.all Piece.valid then throw .degenerate
  match sources with
  | [.circle circle] =>
    let radius ← offsetRadius circle.radius (if side = .inward then -distance else distance)
    return [.circle { circle with radius }]
  | [.arc arc] =>
    if side = .inward || side = .outward then
      let radius ← offsetRadius arc.radius (if side = .inward then -distance else distance)
      return [.arc { arc with radius }]
    else pure ()
  | _ => pure ()
  let ends ← sources.mapM (fun source => require .unsupported source.endpoints)
  if !pathConnected ends closed then throw .disconnected
  let area := (sources.map signedAreaTwice).foldl (· + ·) 0
  let leftDistance := match side with
    | .left => distance
    | .right => -distance
    | .inward => sign area * distance
    | .outward => -sign area * distance
  let groups ← (sources.zip ends).mapM fun (piece, source) => do
    return { source, pieces := ← shiftedPiece piece leftDistance : OffsetGroup }
  let pairs := if closed then cyclic groups else consecutive groups
  let joints ← pairs.mapM (fun (a,b) => groupJoint closed a b)
  let after := if closed then joints.map some else joints.map some ++ [none]
  let before := (if closed then joints.getLast? else none) :: after
  let output ← (groups.zip (before.zip after)).mapM fun (group, (p,q)) => trimGroup group p q
  let pieces := output.flatten
  if hasCrossing pieces then throw .selfIntersection
  return pieces

structure LineCorner where
  entry : XY
  exit : XY
  fillet : Arc

def directedArc (center : XY) (radius : Float) (entry exit tangent : XY) : Arc :=
  let angle := angleFrom center entry
  let endAngle := angleFrom center exit
  let ccw := dot (normal (sub entry center)) tangent > 0
  let sweep := if ccw then wrap (endAngle - angle) else -(wrap (angle - endAngle))
  ⟨center, radius, angle, sweep⟩

def lineCorner (radius : Float) (entry exit : Line) : GeometryResult LineCorner := do
  if !near entry.2 exit.1 then throw .disconnected
  let incoming ← directionUnit (direction entry)
  let outgoing ← directionUnit (direction exit)
  let turn := cross incoming outgoing
  if turn.abs ≤ epsilon then throw .degenerate
  let cosine := dot incoming outgoing
  -- 半角公式 tan(turn/2) = sin(turn)/(1 + cos(turn)) を使う。
  let trim := radius * turn.abs / (1 + cosine)
  if !trim.isFinite || trim ≤ epsilon || trim >= norm (direction entry) ||
    trim >= norm (direction exit) then throw .collapse
  let p := sub entry.2 (scale trim incoming)
  let q := add exit.1 (scale trim outgoing)
  let center := add p (scale (sign turn * radius) (normal incoming))
  return ⟨p, q, directedArc center radius p q incoming⟩

def closedConvex (edges : List Line) : Bool :=
  let area := (edges.map (fun edge => cross edge.1 edge.2)).foldl (· + ·) 0
  area.abs > 0 && (cyclic edges).all (fun (a,b) => sign area * cross (direction a) (direction b) > 0)

/-- 線分が共有する角ごとに接点を求め、残る線分と円弧を構成する。
    同じ辺の両端を処理する場合は、両端のトリムを適用しても辺が残ることを確認する。 -/
def filletLines (edges : List Line) (radius : Float) (closed : Bool) : GeometryResult (List Piece) := do
  if edges.length < (if closed then 3 else 2) then throw .unsupported
  if !pathConnected edges closed then throw .disconnected
  if closed && (!closedConvex edges || hasCrossing (edges.map Piece.line)) then throw .unsupported
  let pairs := if closed then cyclic edges else consecutive edges
  let corners ← pairs.mapM fun (entry, exit) => lineCorner radius entry exit
  let after := if closed then corners.map some else corners.map some ++ [none]
  let before := (if closed then corners.getLast? else none) :: after
  let parts ← (edges.zip (before.zip after)).mapM fun ((a,b),(previous,next)) => do
    let p := (previous.map (·.exit)).getD a
    let q := (next.map (·.entry)).getD b
    let u ← directionUnit (sub b a)
    if dot u (sub q p) ≤ epsilon then throw .collapse
    return Piece.line (p,q) :: (next.map (fun corner => Piece.arc corner.fillet)).toList
  let result := parts.flatten
  if hasCrossing result then throw .selfIntersection
  return result

def Arc.inwardFromStart (arc : Arc) (pos : XY) : XY :=
  scale (sign arc.sweep) (normal (sub pos arc.center))

def Arc.reversed (arc : Arc) : Arc :=
  { arc with start := arc.start + arc.sweep, sweep := -arc.sweep }

def Piece.reversed : Piece → Piece
  | .line (a,b) => .line (b,a)
  | .arc a => .arc a.reversed
  | .circle c => .circle c
  | .bezier c => .bezier ⟨c.finish, c.secondHandle, c.firstHandle, c.start⟩

structure Tangency where
  linePoint : XY
  arcPoint : XY
  arcProgress : Float
  fillet : Arc

def lineArcCandidates (line : Line) (arc : Arc) (radius : Float) :
    GeometryResult (List Tangency) := do
  let incoming ← directionUnit (direction line)
  let n := normal incoming
  let length := norm (direction line)
  let candidates := ([-1, 1] : List Float).flatMap fun side =>
    let support := add line.1 (scale (side * radius) n)
    let offset := sub arc.center support
    let base := dot offset incoming
    ([-1, 1] : List Float).flatMap fun arcSide =>
      let distance := arc.radius + arcSide * radius
      let height := dot offset n
      let discriminant := distance*distance - height*height
      if distance ≤ epsilon || discriminant < 0 then [] else
        ([-1, 1] : List Float).filterMap fun branch => do
          let t := base + branch * discriminant.sqrt
          let center := add support (scale t incoming)
          let radial ← unit (sub center arc.center)
          let linePoint := add line.1 (scale t incoming)
          let arcPoint := add arc.center (scale arc.radius radial)
          let progress := arc.progress arcPoint
          let fillet := directedArc center radius linePoint arcPoint incoming
          let exitTangent := fillet.inwardFromStart arcPoint
          if t > epsilon && t < length - epsilon &&
            progress > epsilon && progress < arc.sweep.abs - epsilon &&
            (norm (sub arcPoint center) - radius).abs ≤ epsilon &&
            dot exitTangent (arc.inwardFromStart arcPoint) > 0 &&
            fillet.sweep.abs > epsilon && fillet.sweep.abs < 180 then
            some ⟨linePoint, arcPoint, progress, fillet⟩
          else none
  return candidates

def filletLineArc (line : Line) (arc : Arc) (radius : Float) : GeometryResult (List Piece) := do
  if !near line.2 (arc.point 0) then throw .disconnected
  let candidates ← lineArcCandidates line arc radius
  let first ← require .noTangent candidates.head?
  let score := fun (c : Tangency) => norm (sub line.2 c.linePoint) + arc.radius * radians c.arcProgress
  let chosen := candidates.foldl (fun prev next => if score next < score prev then next else prev) first
  let trimmed := { arc with
    start := angleFrom arc.center chosen.arcPoint
    sweep := arc.sweep - sign arc.sweep * chosen.arcProgress }
  return [.line (line.1, chosen.linePoint), .arc chosen.fillet, .arc trimmed]

def filletPath (sources : List Piece) (radius : Float) (closed : Bool) :
    GeometryResult (List Piece) := do
  if !radius.isFinite || radius ≤ epsilon then throw .invalidDimension
  if !sources.all Piece.valid then throw .degenerate
  match sources with
  | [.line line, .arc arc] =>
    if closed then throw .unsupported else filletLineArc line arc radius
  | [.arc arc, .line (a,b)] =>
    if closed then throw .unsupported else
      return (← filletLineArc (b,a) arc.reversed radius).reverse.map Piece.reversed
  | _ =>
    let edges ← sources.mapM fun piece => match piece with
      | .line edge => .ok edge
      | _ => .error .unsupported
    filletLines edges radius closed

open KawaCAD.Recalculation (Derived Failure resolveDerived)

def selectPieces (sources : List Id) (groups : List (List Piece))
    (selected : List Id) : Except Failure (List Piece) := do
  if selected.isEmpty then return groups.flatten
  let ([source], [pieces]) := (sources, groups) | throw .invalidInput
  selected.mapM fun id => do
    let some (piece, _) := pieces.zipIdx.find? (fun (_, index) =>
      id = s!"{source}:resolved:{index}") | throw .missingReference
    return piece

def generate (item : Derived Float) (mm : Float) (groups : List (List Piece)) :
    Except Failure (List Piece) := do
  let result ← match item.kind with
    | .offset _ side selected => do
      let pieces ← selectPieces item.sources groups selected
      let closed := match pieces.head?.bind Piece.endpoints, pieces.getLast?.bind Piece.endpoints with
        | some first, some last => near first.1 last.2
        | _, _ => false
      pure (offsetPath pieces side mm closed)
    | .fillet _ closed => pure (filletPath groups.flatten mm closed)
  result.mapError (fun _ => .geometry)

def resolve (base : Id → Option Piece) (items : List (Derived Float))
    (parameters : Id → Option Float) (id : Id) : Except Failure (List Piece) :=
  resolveDerived base (fun key => items.find? (fun item => item.id = key))
    parameters generate (items.length + 1) [] id

def square (size : Float) : List Piece :=
  (cyclic ([⟨0,0⟩, ⟨size,0⟩, ⟨size,size⟩, ⟨0,size⟩] : List XY)).map Piece.line

def lineCount (pieces : List Piece) : Nat :=
  (pieces.filter fun piece => match piece with | .line _ => true | _ => false).length

theorem inward_offset_rejects_collapsed_and_inverted_square :
    ((match offsetPath (square 10) .inward 5 true with
      | .error .collapse => true | _ => false) &&
     (match offsetPath (square 10) .inward 6 true with
      | .error .collapse => true | _ => false)) = true := by native_decide

theorem small_square_keeps_four_mitered_edges :
    (match offsetPath (square 0.0005) .inward 0.0001 true with
      | .ok pieces => pieces.length == 4 && lineCount pieces == 4
      | _ => false) = true := by native_decide

theorem two_fillet_trims_must_fit_on_each_edge :
    (match filletPath (square 3) 2 true with
      | .error .collapse => true | _ => false) = true := by native_decide

theorem right_angle_fillet_creates_a_tangent_arc :
    (match filletPath [.line (⟨0,0⟩, ⟨10,0⟩), .line (⟨10,0⟩, ⟨10,10⟩)] 2 false with
      | .ok [.line a, .arc arc, .line b] =>
        near a.2 ⟨8,0⟩ && near b.1 ⟨10,2⟩ && near a.2 (arc.point 0) && near b.1 (arc.point 1) &&
        (arc.sweep - 90).abs < epsilon
      | _ => false) = true := by native_decide

theorem mixed_line_arc_offset_preserves_tangent_connection :
    let source := [.line (⟨0,0⟩, ⟨10,0⟩), .arc ⟨⟨10,5⟩, 5, -90, 90⟩]
    (match offsetPath source .left 1 false with
      | .ok [.line edge, .arc arc] =>
        near edge.2 (arc.point 0) && (arc.radius - 4).abs < epsilon
      | _ => false) = true := by native_decide

theorem stationary_bezier_is_rejected_during_offset :
    let curve : Cubic := ⟨⟨0,0⟩, ⟨2,0⟩, ⟨0,0⟩, ⟨2,0⟩⟩
    (match offsetPath [.bezier curve] .left 1 false with
      | .error .foldback => true | _ => false) = true := by native_decide

theorem line_arc_fillet_trims_both_and_keeps_a_smooth_join :
    let source := [.line (⟨0,0⟩, ⟨10,0⟩), .arc ⟨⟨20,0⟩, 10, 180, -90⟩]
    (match filletPath source 2 false with
      | .ok [.line line, .arc fillet, .arc trimmed] =>
        near line.2 (fillet.point 0) &&
        near (fillet.point 1) (trimmed.point 0) &&
        (fillet.radius - 2).abs < epsilon &&
        trimmed.sweep < 0 && trimmed.sweep.abs < 90
      | _ => false) = true := by native_decide

theorem mixed_crossing_detects_intersections_away_from_joints :
    lineArcCrossing (⟨-3,1⟩, ⟨3,1⟩) ⟨⟨0,0⟩, 2, 0, 180⟩ = true := by native_decide

theorem radius_parameter_is_used_through_a_nested_offset :
    let base := fun (id : Id) =>
      if id = "line" then some (.line (⟨0,0⟩, ⟨10,0⟩)) else
      if id = "arc" then some (.arc ⟨⟨20,0⟩, 10, 180, -90⟩) else none
    let items : List (Derived Float) :=
      [⟨"join", ["line","arc"], .fillet (.parameter "radius") false⟩,
       ⟨"offset", ["join"], .offset (.fixedMm 0.5) .left []⟩]
    (match resolve base items (fun key => if key = "radius" then some 2 else none) "offset" with
      | .ok [.line _, .arc fillet, .arc _] => (fillet.radius - 1.5).abs < epsilon
      | _ => false) = true := by native_decide

/-- 凹部が反対側の辺に届くと、各辺の向きが保たれても閉輪郭は自己交差する。 -/
theorem notched_inset_rejects_crossing :
    let outline : List (Point Float) := [⟨0,0⟩, ⟨10,0⟩, ⟨10,10⟩, ⟨6,10⟩,
      ⟨6,2⟩, ⟨4,2⟩, ⟨4,10⟩, ⟨0,10⟩]
    let path := (outline.zip (outline.drop 1 ++ outline.take 1)).map Piece.line
    (offsetPath path .inward 0.5 true).isOk = true ∧
      (offsetPath path .inward 1.1 true).isOk = false := by native_decide

/-- 同じ支持直線上の2辺にはフィレットを作る角がない。 -/
theorem collinear_path_has_no_fillet_corner :
    (filletLines [(⟨0,0⟩,⟨10,0⟩), (⟨10,0⟩,⟨20,0⟩)] 1 false).isOk = false := by
  native_decide

/-- 半円と直径の内側オフセットは、二つの支持図形を交点まで切り詰めると閉じる。 -/
theorem inset_semicircle_meets_inset_diameter :
    (match offsetPath [.line (⟨-5,0⟩, ⟨5,0⟩), .arc ⟨⟨0,0⟩, 5, 0, 180⟩] .inward 1 true with
    | .ok [.line (a,b), .arc arc] => arc.radius == 4 &&
        near a ⟨-(15 : Float).sqrt, 1⟩ && near b ⟨(15 : Float).sqrt, 1⟩ &&
        near b (arc.point 0) && near a (arc.point 1)
    | _ => false) = true := by native_decide

/-- 離れた区間の交差は、端点同士が接続されていても閉じたオフセットを無効にする。 -/
theorem inset_can_cross_between_nonadjacent_arcs :
    arcCrossing ⟨⟨8,10⟩, 4.3, -18, -144⟩ ⟨⟨16,10⟩, 4.3, -18, -144⟩ = true := by
  native_decide

end KawaCAD.DerivedGeometry
