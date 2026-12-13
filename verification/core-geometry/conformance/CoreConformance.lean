import models.LineEdits
import models.DrivingEdits
import models.DerivedGeometry
import spec.GeometryPolicy
import spec.Ellipse
import spec.PatternElements
import Lean

/-!
# Rust Core の観測結果と Lean 仕様の照合

Rust の公開 API を実行して得た観測結果を JSON として読み、操作ごとに期待する性質を検査する。
この照合は観測した入力に対する回帰検証であり、Rust の全入力に対する正しさを証明するものではない。
-/

open Lean
namespace KawaCAD.CoreConformance

open ReferenceEdits (Node Graph linePayload unchangedRoot nestedMarker)

structure ObservedReference where
  id : String
  targets : List String
  kind : String
  deriving FromJson

structure Figure where
  id : String
  layer : Option String
  style : Option String
  kind : String
  points : List (List Float)
  radius : Option Float
  start_degrees : Option Float
  sweep_degrees : Option Float
  ellipse_axes : Option (List Float)
  ellipse_angle_degrees : Option Float
  deriving FromJson

/-- 観測値には候補の形状だけでなく、公開 API のプレビュー、確定、履歴の結果も含める。
    エラーの分類を判定に使い、詳細な文面は失敗時の診断に使う。 -/
structure Observation where
  id : String
  error : Option String
  error_kind : Option String
  preview_agrees : Bool
  state_unchanged : Bool
  history_agrees : Bool
  reloadable : Option Bool
  preflight : Option Bool
  entity_ids_before : List String
  figures : List Figure
  parameter : Option Float
  derived_ids : List String
  remaining_degrees : List Nat
  marker_positions : List (List Float)
  marker_count : Nat
  reference_nodes : List ObservedReference
  dimension_label_offsets : List (List Float)
  deriving FromJson

def Observation.references (o : Observation) : Graph :=
  o.reference_nodes.map fun node => ⟨node.id, node.targets⟩

abbrev Check := String × Bool
abbrev Rules := Observation → List Check

def accepted (o : Observation) : Bool := o.error.isNone

def figure (o : Observation) (id kind : String) : Option Figure :=
  o.figures.find? (fun entry => entry.id == id && entry.kind == kind)

/-- 整数や有理数の仕様と浮動小数点の観測値を比較するための許容差。座標や寸法は mm を用いる。無限大や NaN は一致とみなさない。 -/
def near (value expected : Float) : Bool :=
  value.isFinite && (value - expected).abs ≤ 0.000001

def signedFloat (value : Int) : Float :=
  let magnitude := Float.ofNat value.natAbs
  if value < 0 then -magnitude else magnitude

def atPoint (p : List Float) (x y : Float) : Bool :=
  match p with
  | [a,b] => near a x && near b y
  | _ => false

def pointAt (o : Observation) (id : String) (x y : Float) : Bool :=
  ((figure o id "point").bind (·.points.head?)).any (fun p => atPoint p x y)

def guideAt (o : Observation) (id : String) (x₁ y₁ x₂ y₂ : Float) : Bool :=
  match (figure o id "stitchGuide").map (·.points) with
  | some [first, second] => atPoint first x₁ y₁ && atPoint second x₂ y₂
  | _ => false

def norm (x y : Float) : Float := (x*x + y*y).sqrt

private def xy (values : List Float) : Option (Constraints.Point Float) :=
  match values with
  | [x,y] => if x.isFinite && y.isFinite then some ⟨x,y⟩ else none
  | _ => none

private def observedLine (f : Figure) : Option (Constraints.Segment Float) := do
  let [a,b] := f.points | none
  if f.kind != "line" then none else return (← xy a, ← xy b)

private def resolvedFigures (o : Observation) (id : String) : List Figure :=
  o.figures.filter (fun f => f.id.startsWith (id ++ ":resolved:"))

/-- 単独線分の法線方向、符号付き距離、両端の対応を観測値から比較する。 -/
private def lineOffsetMatches (mm : Float) (o : Observation) : Bool :=
  open Constraints in
  match (figure o "base" "line").bind observedLine,
      (resolvedFigures o "offset").mapM observedLine with
  | some (a,b), some [(u,v)] =>
    let axis := sub b a
    let delta := sub u a
    let length := norm axis.x axis.y
    let last := sub v b
    length > 0 && near (cross axis delta / length) mm &&
      near (dot axis delta / length) 0 && near last.x delta.x && near last.y delta.y
  | _, _ => false

private def arcOffsetMatches (o : Observation) : Bool :=
  match figure o "base" "arc", resolvedFigures o "offset" with
  | some base, [arc] => match base.points, arc.points, base.radius, arc.radius,
      base.start_degrees, arc.start_degrees, base.sweep_degrees, arc.sweep_degrees with
    | [[x,y]], [p], some before, some after, some start, some start', some sweep, some sweep' =>
      arc.kind == "arc" && atPoint p x y && near after (before - 2) &&
        near start' start && near sweep' sweep
    | _, _, _, _, _, _, _, _ => false
  | _, _ => false

/-- 水平ベジェの各近似辺が、元の進行順を保ってオフセット区間全体を覆う。 -/
private def straightBezierOffsetMatches (endX : Float) (o : Observation) : Bool :=
  match (figure o "base" "bezier").map (·.points), (resolvedFigures o "offset").mapM observedLine with
  | some [[sx, sy], [ax, ay], [bx, by_], [ex, ey]], some (first :: rest) =>
    let edges := first :: rest
    near sx 0 && near ex endX && sx < ax && ax < bx && bx < ex &&
      near sy 0 && near ay sy && near by_ sy && near ey sy &&
      near first.1.x sx && (edges.getLast?).any (fun last => near last.2.x ex) &&
      edges.all (fun (a,b) => near a.y (sy + 2) && near b.y (sy + 2) && a.x < b.x) &&
      (edges.zip rest).all (fun (a,b) => near a.2.x b.1.x)
  | _, _ => false

private def curvedBezierOffsetMatches (curve : DerivedGeometry.Cubic) (distance : Float)
    (o : Observation) : Bool :=
  open Constraints in
  match (resolvedFigures o "offset").mapM observedLine with
  | some edges =>
    let regular := (List.range 129).map (fun n => Float.ofNat n / 128)
    let nearStart := (List.range 28).map (fun n => 1 / Float.ofNat (2^n))
    (regular ++ nearStart).all fun t =>
      match curve.offsetAt distance t with
      | .error _ => false
      | .ok point => edges.any fun (a,b) =>
        let axis := sub b a
        let denominator := dot axis axis
        let t := max 0 (min 1 (dot (sub point a) axis / denominator))
        let delta := sub point (add a (scale t axis))
        denominator > 0 && norm delta.x delta.y ≤ 0.020001
  | none => false

private def lineAt (o : Observation) (id : String) (ax ay bx by_ : Float) : Bool :=
  match (figure o id "line").map (·.points) with
  | some [a,b] => atPoint a ax ay && atPoint b bx by_
  | _ => false

private def resizedEqualRectangles (o : Observation) : Bool :=
  lineAt o "a" (-2) 0 248 0 && lineAt o "b" 248 0 248 94 &&
  lineAt o "c" 248 94 (-2) 94 && lineAt o "d" (-2) 94 (-2) 0 &&
  lineAt o "e" (-2) 110 248 110 && lineAt o "f" 248 110 248 140 &&
  lineAt o "g" 248 140 (-2) 140 && lineAt o "h" (-2) 140 (-2) 110

private def resizedBezierJoint (o : Observation) (smooth : Bool) : Bool :=
  lineAt o "line" 0 0 8 0 &&
    match (figure o "curve" "bezier").map (·.points) with
    | some [start, [hx, hy], _, _] =>
      atPoint start 8 0 && (!smooth || (hx > 8 && near hy 0))
    | _ => false

private def resizedHexagon (o : Observation) : Bool :=
  (do
    let sides ← ["a", "b", "c", "d", "e", "f"].mapM fun id =>
      (figure o id "line").bind observedLine
    let (first, _) ← sides.head?
    let sin := (3 : Float).sqrt / 2
    return near first.x 8 && (sides.zip (sides.drop 1 ++ sides.take 1)).all
      fun ((a, b), (c, d)) =>
        let dx := b.x - a.x
        let dy := b.y - a.y
        near b.x c.x && near b.y c.y &&
        near (dx / 2 - dy * sin) (d.x - c.x) &&
        near (dx * sin + dy / 2) (d.y - c.y)).getD false

private def joinFrame (f : Figure) (finish : Bool) :
    Option (Constraints.Point Float × Constraints.Point Float) :=
  open Constraints in do
  if let some (a,b) := observedLine f then
    return (if finish then b else a, sub b a)
  if f.kind != "arc" then none else
    let [p] := f.points | none
    let center ← xy p
    let radius ← f.radius
    let start ← f.start_degrees
    let sweep ← f.sweep_degrees
    let radial := DerivedGeometry.unitAt (if finish then start + sweep else start)
    return (add center (scale radius radial), scale (if sweep < 0 then -1 else 1) (normal radial))

private def tangentJoinMatches (a b : Figure) : Bool :=
  open Constraints in
  match joinFrame a true, joinFrame b false with
  | some (p,u), some (q,v) =>
    near p.x q.x && near p.y q.y && dot u v > 0 &&
      near (cross u v / (norm u.x u.y * norm v.x v.y)) 0
  | _, _ => false

private def cutFromSource (o : Observation) (f : Figure) : Bool :=
  open Constraints in
  match observedLine f with
  | none => false
  | some (p,q) =>
    o.figures.any fun base =>
      base.id.startsWith "edge-" && match observedLine base with
      | none => false
      | some (a,b) =>
        let d := sub b a
        let u := sub p a
        let v := sub q a
        let len := norm d.x d.y
        len > 0 && near (cross d u / len) 0 && near (cross d v / len) 0 &&
          0 < dot d u && dot d u < dot d v && dot d v < normSq d

def usesParameter (o : Observation) (mm : Float) : Bool := o.parameter.any (near · mm)

def supportSolution (o : Observation) : Bool :=
  let result := do
    let [x,y] ← (← figure o "b" "point").points.head? | none
    let [[ax,ay],[bx,by_]] := (← figure o "edge" "line").points | none
    let length := norm (bx-ax) (by_-ay)
    if length ≤ 0.000001 then none else
      some (pointAt o "a" 0 0 && usesParameter o 15 && near (norm x y) 15 &&
        near (((bx-ax)*(y-ay) - (by_-ay)*(x-ax)) / length) 0)
  result.getD false

def fixedCircleSolution (o : Observation) : Bool :=
  let result := do
    let [x,y] ← (← figure o "b" "point").points.head? | none
    let circle ← figure o "circle" "circle"
    let [cx,cy] ← circle.points.head? | none
    let radius ← circle.radius
    return pointAt o "a" (-5) 0 && usesParameter o 20 && near (norm (x+5) y) 20 &&
      near (norm (-5-cx) (-cy)) radius
  result.getD false

/-- 両円の半径と点の円周への所属を照合する。中心に固定拘束がある例では中心の座標も確認する。交点の正負は限定しない。 -/
def twoCircleSolution (fixedCenters : Bool) (o : Observation) : Bool :=
  let result := do
    let [x,y] ← (← figure o "b" "point").points.head? | none
    let left ← figure o "left" "circle"
    let right ← figure o "right" "circle"
    let [ax,ay] ← left.points.head? | none
    let [bx,by_] ← right.points.head? | none
    let lr ← left.radius
    let rr ← right.radius
    let anchors := !fixedCenters || (near ax (-4) && near ay 0 && near bx 4 && near by_ 0)
    return usesParameter o 5 && anchors && near lr 5 && near rr 5 &&
      near (norm (x-ax) (y-ay)) lr && near (norm (x-bx) (y-by_)) rr
  result.getD false

def fixedEndSolution (o : Observation) : Bool :=
  match (figure o "edge" "line").map (·.points) with
  | some [[x,y], endpoint] => atPoint endpoint 10 0 && near (norm (x-10) y) 20
  | _ => false

def miteredSquare (lo hi : Float) (o : Observation) : Bool :=
  let corners := [(lo,lo), (hi,lo), (hi,hi), (lo,hi)]
  let expected := corners.zip (corners.drop 1 ++ corners.take 1)
  let edges := o.figures.filter (fun f => f.id.startsWith "offset:resolved:")
  edges.length == 4 && edges.all (fun f => f.kind == "line") &&
    expected.all fun ((ax,ay),(bx,by_)) =>
      edges.any fun edge => match edge.points with
        | [a,b] => atPoint a ax ay && atPoint b bx by_
        | _ => false

def succeed (geom : Observation → Bool) : Rules := fun o =>
  if accepted o then [("geometry", geom o)] else [("acceptance", false)]

def reject (code : Option String := none) : Rules := fun o =>
  match o.error_kind with
  | none => [("rejection", false)]
  | some error => [("error-code", code.isNone || code == some error)]

def offsetRollback : Rules := fun o =>
  reject none o ++ [
    ("derived-preserved", usesParameter o 5 && o.derived_ids.contains "offset"),
    ("stitch-reference", o.marker_count == 1 && o.marker_positions.length == 1)]

def arcSweepKept (o : Observation) : Bool :=
  ((figure o "arc" "arc").bind (·.sweep_degrees)).any (near · 270)

def arcPlacement (x y : Float) : Rules := succeed fun o =>
  o.marker_count == 1 && o.marker_positions.length == 1 &&
  o.marker_positions.any (fun p => atPoint p x y)

def coincidenceDegrees (fixed : Bool) : Rules := succeed fun o =>
  o.remaining_degrees == List.replicate 4 (GeometryPolicy.logicalPointDegrees fixed)

def graphMatches (actual expected : Graph) : Bool :=
  actual.length == expected.length && expected.all (fun node => actual.contains node)

/-- 図形の種別と観測した新 ID から対応表を作り、転送後の参照グラフを予測する。Rust が生成する ID の文字列形式は判定に使わない。 -/
def transferRules (keepSource : Bool) : Rules := fun o =>
  let destination := unchangedRoot ++ if keepSource then linePayload else []
  let original := !keepSource ||
    ((figure o "entity:edge" "line").any fun f =>
      match f.points with | [a,b] => atPoint a 0 0 && atPoint b 10 0 | _ => false)
  let originalIds := ReferenceEdits.ids (unchangedRoot ++ linePayload)
  let copied := o.reference_nodes.filter (fun node => !originalIds.contains node.id)
  let byKind := fun kind => (copied.filter (·.kind == kind)).map (·.id)
  match byKind "entity", byKind "offset", byKind "constraint", byKind "measurement" with
  | [edge], [offset], [rule], [measurement] =>
    let moved := (figure o edge "line").any fun f =>
      match f.points with | [a,b] => atPoint a 5 5 && atPoint b 15 5 | _ => false
    let rename := fun id =>
      if id == "entity:edge" then edge else if id == "derived:offset" then offset
      else if id == "constraint:edge" then rule else measurement
    succeed (fun _ => original && moved) o ++
      [("remapped-references", (ReferenceEdits.ids o.references).eraseDups.length == o.references.length &&
        graphMatches o.references (ReferenceEdits.transfer destination linePayload rename))]
  | _, _, _, _ => [("remapped-references", false)]

def segmentMatches (o : Observation) (segment : LineEdits.Segment) (denominator : Int) : Bool :=
  let atScaled (actual : List Float) (expected : Geometry.Point) :=
    let d := signedFloat denominator
    atPoint actual (signedFloat expected.x / d) (signedFloat expected.y / d)
  (figure o segment.id "line").any fun found =>
    found.layer == segment.layer && found.style == segment.style &&
      match found.points with
      | [a,b] => atScaled a segment.edge.1 && atScaled b segment.edge.2
      | _ => false

def proposedLineMatches (tool : LineEdits.Tool) (x : Int) (o : Observation) : Bool :=
  let target := LineEdits.target
  let boundary := LineEdits.boundaryAt x
  (LineEdits.propose tool target boundary ⟨10,0⟩ 1).any fun proposal =>
    segmentMatches o { target with edge := proposal.scaledEdge } proposal.denominator &&
      segmentMatches o boundary 1 &&
      graphMatches o.references (unchangedRoot ++ linePayload ++ [⟨boundary.id, []⟩]) &&
      ((figure o "derived:offset:resolved:0" "line").any fun f =>
        match f.points with | [a,b] => atPoint a 0 2 && atPoint b (signedFloat x) 2 | _ => false)

def drivenVerticalMatches (previous : Int) (o : Observation) : Bool :=
  match ShapeSelection.decideUpdate (DrivingEdits.problem previous 20) (DrivingEdits.candidates 20) true,
        (figure o "edge" "line").map (·.points) with
  | .accepted y, some [a,b] => usesParameter o 20 && atPoint a 0 0 && atPoint b 0 (signedFloat y)
  | _, _ => false

def closedSquareFillet (radius : Int) : Rules := fun o =>
  let fits := Geometry.rightAngleSquareFilletFits 10 radius
  let acceptExpected := Geometry.filletCommit true true fits
  let resolved := resolvedFigures o "fillet"
  let arcs := resolved.filter (·.kind == "arc")
  let lines := resolved.filter (·.kind == "line")
  let intendedGeometry := arcs.length == 4 && lines.length == 4 &&
    arcs.all (fun f => f.radius.any (near · (signedFloat radius)) &&
      f.sweep_degrees.any (near · 90)) &&
    lines.all (fun f => match f.points with
      | [[ax,ay],[bx,by_]] => near (norm (bx-ax) (by_-ay)) (signedFloat (10-2*radius))
      | _ => false) &&
    lines.all (cutFromSource o) &&
    (resolved.zip (resolved.drop 1 ++ resolved.take 1)).all (fun (a,b) => tangentJoinMatches a b)
  [("preflight", o.preflight == some (Geometry.filletPreflight true true)),
   ("accepts-fitting-radius", accepted o == acceptExpected),
   ("fillet-pieces", if acceptExpected then intendedGeometry else resolved.isEmpty)]

/-- 円の多角形近似で見落とされる穴の縁でも、実際の円との距離で合印を判定する。
    入力の整数座標は nm 単位。100 mm の丸穴と 0.001 mm の境界許容差を使う。 -/
private def registrationRules (anchor : Geometry.Point) : Rules := fun o =>
  if PatternElements.outsideCircularHole ⟨0, 0⟩ anchor 100000000 1000 then
    let owns (part text : String) := o.reference_nodes.any fun node =>
      node.id == part && node.kind == "part" && node.targets.contains text
    succeed (fun _ => owns "part:cutout" "mark:cutout" && owns "part:other" "mark:other") o
  else
    reject none o ++ [("no-partial-marks", !o.reference_nodes.any (·.kind == "freeText"))]

structure Scenario where
  id : String
  rules : Rules

/-- 固定した2点を保ち、更新後の円周が両方を通る。対称な中心候補は上側を選ぶ。 -/
def movableCircleSolution (o : Observation) : Bool :=
  usesParameter o 13 && pointAt o "left" 0 0 && pointAt o "right" 10 0 &&
  match figure o "circle" "circle" with
  | some c => match c.points with
    | [[x,y]] => c.radius.any (near · 13) && near y 12 && near (norm x y) 13 && near (norm (x-10) y) 13
    | _ => false
  | none => false

/-- 点と支持線の関係を更新後の座標から確認する。 -/
def pointWithSupportSolution (midpoint : Bool) (o : Observation) : Bool :=
  usesParameter o 20 && pointAt o "origin" 0 0 &&
  match (figure o "p" "point").map (·.points), (figure o "edge" "line").map (·.points) with
  | some [[x,y]], some [[ax,ay],[bx,by_]] =>
    near (norm x y) 20 &&
    if midpoint then near x ((ax+bx)/2) && near y ((ay+by_)/2)
    else near ((ax*by_ - ay*bx).abs / norm (bx-ax) (by_-ay)) 10
  | _, _ => false

def anchoredArcSolution (sweep : Option Float) (fixedCenter : Bool) (o : Observation) : Bool :=
  let values : Float × Float × Float × Float := match sweep with
    | some angle => (0,5,5,angle)
    | none => (5,0,10,90)
  let (x,y,radius,angle) := values
  o.marker_count == 1 && o.marker_positions.any (fun p => atPoint p x y) &&
    (figure o "arc" "arc").any (fun arc =>
      arc.radius.any (near · radius) && arc.sweep_degrees.any (near · angle) &&
      (!fixedCenter || arc.points.any (fun p => atPoint p 0 0)))

def fixedLineRelation (vertical : Bool) (o : Observation) : Bool :=
  usesParameter o 20 &&
  match (figure o "edge" "line").map (·.points), (figure o "reference" "line").map (·.points) with
  | some [start, finish], some [a,b] =>
    atPoint start (-10) 0 && atPoint finish 10 0 &&
    atPoint a 10 0 && (if vertical then atPoint b 10 10 else atPoint b 20 0)
  | _, _ => false

/-- 半径変更後も両端の座標を維持する。弦の両側に中心を置けるため、中心の符号は指定しない。 -/
def twoFixedArcEndsSolution (o : Observation) : Bool :=
  usesParameter o 13 && o.marker_count == 2 &&
    o.marker_positions.any (fun p => atPoint p 5 0) &&
    o.marker_positions.any (fun p => atPoint p (-5) 0) &&
    (figure o "arc" "arc").any (fun arc => arc.radius.any (near · 13) &&
      arc.points.any (fun p => atPoint p 0 12 || atPoint p 0 (-12)))

private def ellipseMatches (firstAxis secondAxis angle : Float) (parameter : Option Float)
    (o : Observation) : Bool := Id.run do
  let some ellipse := figure o "ellipse" "ellipse" | return false
  let some [first, second] := ellipse.ellipse_axes | return false
  let angleMatches := fun d =>
    near ((NumericalSolver.radians (d - angle)).sin / NumericalSolver.radians 1) 0
  let parameterMatches := match parameter with
    | some mm => usesParameter o mm
    | none => o.parameter.isNone
  return near first firstAxis && near second secondAxis &&
    ellipse.points.any (fun p => atPoint p 10 20) && ellipse.ellipse_angle_degrees.any angleMatches &&
    parameterMatches && o.remaining_degrees == [0] && o.reloadable == some true &&
    ["fixed-center", "first-axis", "second-axis", "angle"].all (fun id =>
      o.reference_nodes.any (fun node =>
        node.id == id && node.kind == "constraint" && node.targets == ["ellipse"]))

def scenarios : List Scenario :=
  [⟨"zero-add", reject (some "invalidValue")⟩,
   ⟨"zero-bind", reject (some "invalidValue")⟩,
   ⟨"zero-update", reject (some "invalidValue")⟩,
   ⟨"zero-set-parameter", reject (some "invalidValue")⟩,
   ⟨"zero-update-parameter", reject (some "invalidValue")⟩,
   ⟨"zero-delete-parameter", reject (some "invalidValue")⟩,
   ⟨"zero-convert", reject (some "invalidValue")⟩,
   ⟨"support-distance", succeed supportSolution⟩,
   ⟨"support-distance-reordered", succeed supportSolution⟩,
   ⟨"fixed-circle", succeed fixedCircleSolution⟩,
   ⟨"fixed-circle-reversed", succeed fixedCircleSolution⟩,
   ⟨"two-circles", succeed (twoCircleSolution false)⟩,
   ⟨"two-fixed-circles", succeed (twoCircleSolution true)⟩,
   ⟨"two-distances", succeed fun o =>
      usesParameter o 3 && pointAt o "a" 0 0 && pointAt o "b" 0 3 && pointAt o "c" 0 8⟩,
   ⟨"impossible-distances", reject (some "conflict")⟩,
   ⟨"unproven-side-change", reject (some "unresolved")⟩,
   ⟨"fixed-end-direct", succeed fun o => usesParameter o 10 && fixedEndSolution o⟩,
   ⟨"fixed-end-parameter", succeed fun o => usesParameter o 20 && fixedEndSolution o⟩,
   ⟨"fixed-end-update", succeed fun o => usesParameter o 20 && fixedEndSolution o⟩,
   ⟨"fixed-end-delete", succeed fun o => o.parameter.isNone && fixedEndSolution o⟩,
   ⟨"lost-offset-set", offsetRollback⟩,
   ⟨"lost-offset-update", offsetRollback⟩,
   ⟨"source-invalidates-offset", succeed fun o =>
      o.derived_ids.isEmpty && o.marker_count == 0 && o.reloadable == some true &&
        ((figure o "base" "circle").bind (·.radius)).any (near · 2)⟩,
   ⟨"coincident-chain", coincidenceDegrees false⟩,
   ⟨"coincident-cycle", coincidenceDegrees false⟩,
   ⟨"coincident-fixed-cycle", coincidenceDegrees true⟩,
   ⟨"collapsed-offset", reject⟩,
   ⟨"inverted-offset-update", reject⟩,
   ⟨"small-miter", succeed (miteredSquare 0.0001 0.0004)⟩,
   ⟨"scaled-miter", succeed (miteredSquare 0.001 0.004)⟩,
   ⟨"line-offset-left", succeed (lineOffsetMatches 2)⟩,
   ⟨"line-offset-right", succeed (lineOffsetMatches (-2))⟩,
   ⟨"arc-offset-inward", succeed arcOffsetMatches⟩,
   ⟨"bezier-offset-left", succeed (straightBezierOffsetMatches 6)⟩,
   ⟨"bezier-offset-short-handle", succeed (straightBezierOffsetMatches 20)⟩,
   ⟨"bezier-offset-nonuniform", succeed (straightBezierOffsetMatches 10)⟩,
   ⟨"concave-fillet", fun o =>
      reject none o ++ [("preflight", o.preflight == some (Geometry.filletPreflight
        (Geometry.closedFilletConnectedPath Geometry.concaveContour)
        (Geometry.closedFilletConvexityGate Geometry.concaveContour)))]⟩,
   ⟨"fillet-fits", closedSquareFillet 1⟩,
   ⟨"fillet-overlapping-trims", closedSquareFillet 5⟩,
   ⟨"distinct-sweeps", fun o =>
      reject (some "duplicateConstraint") o ++ [("stored-sweep", arcSweepKept o)]⟩,
   ⟨"duplicate-sweep", fun o =>
      reject (some "duplicateConstraint") o ++ [("stored-sweep", arcSweepKept o)]⟩,
   ⟨"stitch-distance-resize",
      arcPlacement (signedFloat (PatternElements.fixedStitchPosition 20 (-10) false 2)) 0⟩,
   ⟨"stitch-distance-too-short", fun o => reject none o ++
      [("cannot-fit", !PatternElements.fixedStitchFits 20 19 2),
       ("marker-preserved", o.marker_positions.any (fun p =>
          atPoint p (signedFloat (PatternElements.fixedStitchPosition 20 0 false 2)) 0))]⟩,
   ⟨"stitch-within-range", arcPlacement 10 0⟩,
   ⟨"stitch-nearest-end", arcPlacement 10 0⟩,
   ⟨"stitch-outside-range", fun o => reject none o ++ [("no-marker", o.marker_count == 0)]⟩,
   ⟨"stitch-positive-finish", arcPlacement 0 10⟩,
   ⟨"stitch-negative-start", arcPlacement 10 0⟩,
   ⟨"stitch-negative-finish", arcPlacement 0 (-10)⟩,
   ⟨"duplicate-references", transferRules true⟩,
   ⟨"duplicate-atomic", fun o => reject (some "duplicateId") o ++
      [("no-partial-copy", graphMatches o.references (unchangedRoot ++ linePayload))]⟩,
   ⟨"paste-references", transferRules false⟩,
   ⟨"paste-id-collision", reject (some "duplicateId")⟩,
   ⟨"delete-references", succeed fun o => graphMatches o.references unchangedRoot⟩,
   ⟨"delete-nested-references", fun o =>
      succeed (fun o => graphMatches (o.references.filter (·.id != nestedMarker.id)) unchangedRoot) o ++
      [("marker-removed", !o.references.any (·.id == nestedMarker.id))]⟩,
   ⟨"trim-references", succeed (proposedLineMatches .trim 6)⟩,
   ⟨"extend-references", succeed (proposedLineMatches .extend 15)⟩,
   ⟨"trim-length-conflict", fun o =>
      if !accepted o then reject none o else
        let target := LineEdits.target
        let keepLength := { target with edge := (⟨-4,0⟩, ⟨6,0⟩) }
        [("original-length-kept", segmentMatches o keepLength 1),
         ("candidate-rejected-at-preview-gate", !proposedLineMatches .trim 6 o)]⟩,
   ⟨"vertical-positive-branch", succeed (drivenVerticalMatches 10)⟩,
   ⟨"vertical-negative-branch", succeed (drivenVerticalMatches (-10))⟩,
   ⟨"fixed-end-parallel", succeed (fixedLineRelation false)⟩,
   ⟨"fixed-end-perpendicular", succeed (fixedLineRelation true)⟩,
   ⟨"fixed-end-line-angle", succeed (fixedLineRelation false)⟩,
   ⟨"point-line-distance-forward", succeed (pointWithSupportSolution false)⟩,
   ⟨"point-line-distance-reversed", succeed (pointWithSupportSolution false)⟩,
   ⟨"midpoint-forward", succeed (pointWithSupportSolution true)⟩,
   ⟨"midpoint-reversed", succeed (pointWithSupportSolution true)⟩,
   ⟨"fixed-arc-end-sweep", succeed (anchoredArcSolution (some 180) false)⟩,
   ⟨"fixed-arc-center-and-end-sweep", succeed (anchoredArcSolution (some 270) true)⟩,
   ⟨"fixed-arc-start-radius", succeed (anchoredArcSolution none false)⟩,
   ⟨"movable-circle-center", succeed movableCircleSolution⟩,
   ⟨"radius-with-two-fixed-arc-ends", succeed twoFixedArcEndsSolution⟩,
   ⟨"fixed-horizontal-distance-cycle", succeed (fun o => o.remaining_degrees == [1,1,1])⟩,
   ⟨"fixed-vertical-distance-cycle", succeed (fun o => o.remaining_degrees == [1,1,1])⟩,
   ⟨"inset-crosses-line-and-arc", reject⟩,
   ⟨"inset-crosses-two-arcs", reject⟩,
   ⟨"offset-join-marker-cannot-switch-to-arc", fun o => reject none o ++
      [("same-stitch-position", o.marker_count == 1 &&
        o.marker_positions.any (fun p => atPoint p (5 + (0.5 : Float).sqrt) (-(0.5 : Float).sqrt)))]⟩,
   ⟨"touching-mixed-offset", fun o => reject none o ++
      [("contact", o.error.any (·.contains "closed offset intersects itself"))]⟩,
   ⟨"clipboard-namespace-prefix", succeed (fun o =>
      pointAt o "entity:copy-test:selected" 8 7 && (figure o "entity:copy-test:unselected" "point").isNone)⟩,
   ⟨"curved-bezier-offset-error",
      succeed (curvedBezierOffsetMatches ⟨⟨0,0⟩, ⟨2,1⟩, ⟨19,18⟩, ⟨20,-5⟩⟩ 0.3)⟩,
   ⟨"curved-bezier-offset-short-handle",
      succeed (curvedBezierOffsetMatches ⟨⟨0,0⟩, ⟨0.001,0⟩, ⟨10,1⟩, ⟨20,2⟩⟩ (-1))⟩,
   ⟨"curved-bezier-offset-foldback", fun o => reject none o ++
      [("foldback", o.error.any (·.contains "the Bézier offset folds back"))]⟩,
   ⟨"dimension-equal-rectangles", succeed resizedEqualRectangles⟩,
   ⟨"parameter-equal-rectangles", succeed (fun o => usesParameter o 250 && resizedEqualRectangles o)⟩,
   ⟨"dimension-symmetry", succeed (fun o =>
      pointAt o "origin" 0 0 && pointAt o "a" (-8) 0 && pointAt o "b" 8 0 &&
      lineAt o "axis" 0 (-10) 0 10)⟩,
   ⟨"dimension-line-distance", succeed (fun o => lineAt o "a" 0 (-3) 12 (-3) && lineAt o "b" 0 5 12 5)⟩,
   ⟨"dimension-tangent", succeed (fun o => lineAt o "line" (-10) 0 0 0 &&
      (figure o "arc" "arc").any (fun arc => arc.points.any (fun p => atPoint p 0 8) &&
        arc.radius.any (near · 8) && arc.start_degrees.any (near · (-90))))⟩,
   ⟨"dimension-bezier-tangent", succeed (fun o => resizedBezierJoint o true)⟩,
   ⟨"dimension-bezier-coincidence", succeed (fun o => resizedBezierJoint o false)⟩,
   ⟨"dimension-ellipse-center", succeed (fun o =>
      pointAt o "origin" 0 0 && pointAt o "peer" 8 0 &&
      (figure o "ellipse" "ellipse").any (fun f => f.points.any (fun p => atPoint p 8 0)))⟩,
   ⟨"dimension-regular-polygon", succeed (fun o => pointAt o "origin" 0 0 && resizedHexagon o)⟩,
   ⟨"dimension-straight-offset", succeed (fun o =>
      pointAt o "origin" 0 0 && pointAt o "follower" 5 8 && lineAt o "source" 0 6 12 6 &&
      lineAt o "offset:resolved:0" 0 8 12 8)⟩,
   ⟨"dimension-circular-offset", succeed (fun o =>
      pointAt o "origin" 0 0 && pointAt o "follower" 8 0 &&
      (figure o "offset:resolved:0" "circle").any (fun f =>
        f.points.any (fun p => atPoint p 4 0) && f.radius.any (near · 4)))⟩,
   ⟨"equal-length-cycle", succeed (fun o => o.remaining_degrees == [10,10,10])⟩,
   ⟨"symmetric-fixed-second", succeed (fun o =>
      pointAt o "free" 5 3 && pointAt o "fixed" (-5) 3 && lineAt o "axis" 0 (-10) 0 10)⟩,
   ⟨"line-distance-fixed-second", succeed (fun o =>
      lineAt o "free" 0 (-5) 10 (-5) && lineAt o "fixed" 0 10 10 10)⟩,
   ⟨"tangent-to-fixed-arc", succeed (fun o =>
      lineAt o "line" 5 (-5) 5 0 && (figure o "arc" "arc").any (fun arc =>
        arc.points.any (fun point => atPoint point 0 0) && arc.radius.any (near · 5) &&
        arc.start_degrees.any (near · 0) && arc.sweep_degrees.any (near · 90)))⟩,
   ⟨"horizontal-distance-cycles", succeed (fun o => o.remaining_degrees == List.replicate 5 6)⟩,
   ⟨"vertical-distance-cycles", succeed (fun o => o.remaining_degrees == List.replicate 5 6)⟩,
   ⟨"self-crossing-offset", reject⟩,
   ⟨"self-crossing-offset-update", reject⟩,
   ⟨"straight-fillet", fun o => reject none o ++ [("preflight", o.preflight == some false)]⟩,
   ⟨"fillet-missing-marker-target", fun o => reject none o ++
      [("marker-preserved", o.marker_count == 1 && o.marker_positions.length == 1)]⟩,
   ⟨"deleted-dimension-annotation", succeed (fun o => o.dimension_label_offsets.isEmpty)⟩,
   ⟨"reused-dimension-id", succeed (fun o => o.dimension_label_offsets == [[0,0]])⟩,
   ⟨"ellipse-second-axis-order", succeed (ellipseMatches 60 70 30 (some 70))⟩,
   ⟨"ellipse-first-axis-order", succeed (ellipseMatches 20 30 30 (some 20))⟩,
   ⟨"ellipse-angle-period", succeed (ellipseMatches 60 30 45 none)⟩,
   ⟨"ellipse-axis-parameter-delete", succeed (ellipseMatches 60 30 30 none)⟩,
   ⟨"stitch-guide-translation", succeed (fun o =>
      let x := fun index => signedFloat (PatternElements.guideCoordinateNumerator 5 15 index 10) / 10
      guideAt o "guide-a" (x 2) 3 (x 6) 3)⟩,
   ⟨"stitch-guide-ownership", succeed (fun o =>
      let owner := fun id => (o.reference_nodes.find? fun node =>
        node.kind == "part" && node.targets.contains id).map (·.id)
      owner "seam" == some "piece" &&
        PatternElements.guideOwnersMatch (owner "seam") [owner "guide-a"] &&
        guideAt o "guide-a" 0 0 4 0)⟩,
   ⟨"registration-inside-circular-hole", registrationRules ⟨99830000, 4900000⟩⟩,
   ⟨"registration-near-circular-boundary", registrationRules ⟨100000500, 0⟩⟩,
   ⟨"registration-outside-circular-hole", registrationRules ⟨99884000, 4900000⟩⟩,
   ⟨"duplicate-constraint-update", reject (some "duplicateConstraint")⟩,
   ⟨"duplicate-segment-dimension", reject (some "duplicateConstraint")⟩,
   ⟨"duplicate-segment-dimension-from-measurement", fun o =>
      reject (some "duplicateConstraint") o ++
      [("measurement-kept", o.reference_nodes.any (fun node =>
        node.id == "readout" && node.kind == "measurement"))]⟩]

/-- 複製とペーストの新 ID は転送後の参照グラフで照合する。 -/
private def entityIdsMatch (scenario : Scenario) (o : Observation) : Bool :=
  let before := o.entity_ids_before
  let after := (o.reference_nodes.filter (·.kind == "entity")).map (·.id)
  let sameIds := fun expected => after.length == expected.length && expected.all after.contains
  if !accepted o then sameIds before else
    match scenario.id with
    | "stitch-guide-ownership" => sameIds ("guide-a" :: before)
    | "duplicate-references" | "paste-references" => true
    | "delete-references" | "delete-nested-references" => sameIds (before.filter (· != "entity:edge"))
    | "clipboard-namespace-prefix" => sameIds ("entity:copy-test:selected" :: before)
    | "deleted-dimension-annotation" => sameIds (before.filter (· != "old"))
    | "reused-dimension-id" => sameIds ("new" :: before.filter (· != "old"))
    | _ => sameIds before

/-- 操作別の判定に、プレビューと確定の一致、失敗時の状態維持、履歴の往復などの共通検査を加える。 -/
def checks (scenario : Scenario) (o : Observation) : List Check :=
  [("preview", o.preview_agrees), ("history", o.history_agrees),
   ("rollback", accepted o || o.state_unchanged),
   ("entity-ids", entityIdsMatch scenario o),
   ("unrelated-geometry", pointAt o "unrelated-probe" 99 (-99))] ++
    (o.reloadable.map (fun ok => ("reloadable", ok))).toList ++ scenario.rules o

def getObservations (file : String) : IO (List Observation) := do
  let content ← IO.FS.readFile file
  match (Json.parse content).bind fromJson? with
  | .ok observations => pure observations
  | .error message => throw (IO.userError s!"Invalid Core observations: {message}")

/-- 実行前にシナリオ ID の欠落・重複・余分な入力を検出する。個々の判定に失敗した場合は、シナリオと検査項目を出力する。 -/
def run (observations : List Observation) : IO UInt32 := do
  let identifiers := observations.map (·.id)
  let expected := scenarios.map (·.id)
  if identifiers.eraseDups.length != identifiers.length ||
      !(expected.all identifiers.contains && identifiers.all expected.contains) then
    IO.eprintln s!"Scenario IDs do not match. Expected {expected}; received {identifiers}."
    return 1
  let mut failures := 0
  for scenario in scenarios do
    let some o := observations.find? (fun candidate => candidate.id == scenario.id) | return 1
    for (check, passed) in checks scenario o do
      if !passed then
        failures := failures + 1
        IO.eprintln s!"{scenario.id}/{check} (Core: {o.error.getD "accepted"})"
  IO.println s!"{scenarios.length} Rust scenarios; {failures} failing checks"
  return if failures = 0 then 0 else 1

end KawaCAD.CoreConformance

def main (args : List String) : IO UInt32 := do
  match args with
  | [file] => KawaCAD.CoreConformance.run (← KawaCAD.CoreConformance.getObservations file)
  | [file, "strict"] => KawaCAD.CoreConformance.run (← KawaCAD.CoreConformance.getObservations file)
  | _ =>
    IO.eprintln "usage: lean --run CoreConformance.lean observations.json [strict]"
    return 2
