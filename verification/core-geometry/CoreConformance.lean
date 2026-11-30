import LineEdits
import DrivingEdits
import Lean

open Lean
namespace KawaCAD.CoreConformance

open ReferenceEdits (Node Graph linePayload unchangedRoot copiedId nestedMarker)

deriving instance FromJson for Node

structure Figure where
  id : String
  layer : Option String
  style : Option String
  kind : String
  points : List (List Float)
  radius : Option Float
  sweep_degrees : Option Float
  deriving FromJson

structure Observation where
  id : String
  error : Option String
  preview_agrees : Bool
  state_unchanged : Bool
  history_agrees : Bool
  reloadable : Option Bool
  preflight : Option Bool
  figures : List Figure
  parameter : Option Float
  derived_ids : List String
  remaining_degrees : List Nat
  marker_positions : List (List Float)
  marker_count : Nat
  references : Graph
  deriving FromJson

abbrev Check := String × Bool
abbrev Rules := Observation → List Check

def accepted (o : Observation) : Bool := o.error.isNone

def figure (o : Observation) (id kind : String) : Option Figure :=
  o.figures.find? (fun entry => entry.id == id && entry.kind == kind)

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

def norm (x y : Float) : Float := (x*x + y*y).sqrt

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

def twoCircleSolution (o : Observation) : Bool :=
  let result := do
    let [x,y] ← (← figure o "b" "point").points.head? | none
    let left ← figure o "left" "circle"
    let right ← figure o "right" "circle"
    let [ax,ay] ← left.points.head? | none
    let [bx,by_] ← right.points.head? | none
    let lr ← left.radius
    let rr ← right.radius
    return usesParameter o 5 && near lr 5 && near rr 5 &&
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
  match o.error with
  | none => [("rejection", false)]
  | some error => [("error-code", code.isNone || code == some error)]

def offsetRollback : Rules := fun o =>
  reject none o ++ [
    ("derived-preserved", usesParameter o 5 && o.derived_ids.contains "offset"),
    ("stitch-reference", o.marker_count == 1 && o.marker_positions.length == 1)]

def arcSweepKept (o : Observation) : Bool :=
  ((figure o "arc" "arc").bind (·.sweep_degrees)).any (near · 270)

def arcPlacement : Rules := succeed fun o =>
  o.marker_count == 1 && o.marker_positions.length == 1 &&
  o.marker_positions.any (fun p => atPoint p 10 0)

def graphMatches (actual expected : Graph) : Bool :=
  actual.length == expected.length && expected.all (fun node => actual.contains node)

def transferRules (keepSource : Bool) : Rules := fun o =>
  let destination := unchangedRoot ++ if keepSource then linePayload else []
  let original := !keepSource ||
    ((figure o "entity:edge" "line").any fun f =>
      match f.points with | [a,b] => atPoint a 0 0 && atPoint b 10 0 | _ => false)
  let moved := (figure o (copiedId "entity:edge") "line").any fun f =>
    match f.points with | [a,b] => atPoint a 5 5 && atPoint b 15 5 | _ => false
  succeed (fun _ => original && moved) o ++
    [("remapped-references", graphMatches o.references
      (ReferenceEdits.transfer destination linePayload copiedId))]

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
  | .accept y, some [a,b] => usesParameter o 20 && atPoint a 0 0 && atPoint b 0 (signedFloat y)
  | _, _ => false

def closedSquareFillet (radius : Int) : Rules := fun o =>
  let fits := Geometry.rightAngleSquareFilletFits 10 radius
  let acceptExpected := EditContract.filletCommit true true fits
  let resolved := o.figures.filter (fun f => f.id.startsWith "fillet:resolved:")
  let arcs := resolved.filter (·.kind == "arc")
  let lines := resolved.filter (·.kind == "line")
  let intendedGeometry := arcs.length == 4 && lines.length == 4 &&
    arcs.all (fun f => f.radius.any (near · (signedFloat radius)) &&
      f.sweep_degrees.any (near · 90)) &&
    lines.all (fun f => match f.points with
      | [[ax,ay],[bx,by_]] => near (norm (bx-ax) (by_-ay)) (signedFloat (10-2*radius))
      | _ => false)
  [("preflight", o.preflight == some (EditContract.filletPreflight true true)),
   ("accepts-fitting-radius", accepted o == acceptExpected),
   ("fillet-pieces", if acceptExpected then intendedGeometry else resolved.isEmpty)]

def copyCollision : String :=
  r#"DuplicateId { kind: "entity", id: "entity:copy-test:entity:edge" }"#

structure Scenario where
  id : String
  rules : Rules

def scenarios : List Scenario :=
  [⟨"support-distance", succeed supportSolution⟩,
   ⟨"support-distance-reordered", succeed supportSolution⟩,
   ⟨"fixed-circle", succeed fixedCircleSolution⟩,
   ⟨"fixed-circle-reversed", succeed fixedCircleSolution⟩,
   ⟨"two-circles", succeed twoCircleSolution⟩,
   ⟨"two-distances", succeed fun o =>
      usesParameter o 3 && pointAt o "a" 0 0 && pointAt o "b" 0 3 && pointAt o "c" 0 8⟩,
   ⟨"impossible-distances", reject (some "Conflicting")⟩,
   ⟨"fixed-end-direct", succeed fun o => usesParameter o 10 && fixedEndSolution o⟩,
   ⟨"fixed-end-parameter", succeed fun o => usesParameter o 20 && fixedEndSolution o⟩,
   ⟨"fixed-end-update", succeed fun o => usesParameter o 20 && fixedEndSolution o⟩,
   ⟨"fixed-end-delete", succeed fun o => o.parameter.isNone && fixedEndSolution o⟩,
   ⟨"lost-offset-set", offsetRollback⟩,
   ⟨"lost-offset-update", offsetRollback⟩,
   ⟨"coincident-cycle", succeed fun o =>
      o.remaining_degrees == List.replicate 4 (EditContract.logicalPointDegrees false)⟩,
   ⟨"collapsed-offset", reject⟩,
   ⟨"inverted-offset-update", reject⟩,
   ⟨"small-miter", succeed (miteredSquare 0.0001 0.0004)⟩,
   ⟨"scaled-miter", succeed (miteredSquare 0.001 0.004)⟩,
   ⟨"concave-fillet", fun o =>
      reject none o ++ [("preflight", o.preflight == some (EditContract.filletPreflight true false))]⟩,
   ⟨"fillet-fits", closedSquareFillet 1⟩,
   ⟨"fillet-overlapping-trims", closedSquareFillet 5⟩,
   ⟨"distinct-sweeps", fun o =>
      reject (some "Conflicting") o ++ [("stored-sweep", arcSweepKept o)]⟩,
   ⟨"duplicate-sweep", fun o =>
      reject (some "Duplicate") o ++ [("stored-sweep", arcSweepKept o)]⟩,
   ⟨"stitch-within-range", arcPlacement⟩,
   ⟨"stitch-nearest-end", arcPlacement⟩,
   ⟨"stitch-outside-range", fun o => reject none o ++ [("no-marker", o.marker_count == 0)]⟩,
   ⟨"duplicate-references", transferRules true⟩,
   ⟨"duplicate-atomic", fun o => reject (some copyCollision) o ++
      [("no-partial-copy", graphMatches o.references (unchangedRoot ++ linePayload))]⟩,
   ⟨"paste-references", transferRules false⟩,
   ⟨"paste-id-collision", reject (some copyCollision)⟩,
   ⟨"delete-references", succeed fun o => graphMatches o.references unchangedRoot⟩,
   ⟨"delete-nested-references", fun o =>
      succeed (fun o => graphMatches (o.references.filter (·.id != nestedMarker.id)) unchangedRoot) o ++
      [("marker-removed", !o.references.any (·.id == nestedMarker.id))]⟩,
   ⟨"trim-references", succeed (proposedLineMatches .trim 6)⟩,
   ⟨"extend-references", succeed (proposedLineMatches .extend 15)⟩,
   ⟨"trim-length-conflict", fun o =>
      [("candidate-rejected-at-preview-gate", !accepted o || !proposedLineMatches .trim 6 o)]⟩,
   ⟨"vertical-positive-branch", succeed (drivenVerticalMatches 10)⟩,
   ⟨"vertical-negative-branch", succeed (drivenVerticalMatches (-10))⟩]

structure Known where
  scenario : String
  check : String
  issue : Nat
  deriving BEq

-- The current Rust mismatches are allowed individually in the default run.
-- A fixed mismatch disappears automatically. A different failure stays red.
def known : List Known :=
  [⟨"support-distance", "acceptance", 248⟩,
   ⟨"support-distance-reordered", "acceptance", 248⟩,
   ⟨"fixed-circle-reversed", "acceptance", 248⟩,
   ⟨"two-circles", "acceptance", 248⟩,
   ⟨"two-distances", "acceptance", 248⟩,
   ⟨"fixed-end-direct", "acceptance", 248⟩,
   ⟨"fixed-end-parameter", "geometry", 249⟩,
   ⟨"fixed-end-update", "geometry", 249⟩,
   ⟨"fixed-end-delete", "geometry", 249⟩,
   ⟨"lost-offset-set", "rejection", 250⟩,
   ⟨"lost-offset-set", "derived-preserved", 250⟩,
   ⟨"lost-offset-set", "stitch-reference", 250⟩,
   ⟨"lost-offset-set", "reloadable", 250⟩,
   ⟨"lost-offset-set", "history", 250⟩,
   ⟨"delete-nested-references", "marker-removed", 258⟩,
   ⟨"delete-nested-references", "history", 258⟩,
   ⟨"coincident-cycle", "geometry", 251⟩,
   ⟨"collapsed-offset", "rejection", 252⟩,
   ⟨"inverted-offset-update", "rejection", 252⟩,
   ⟨"small-miter", "geometry", 252⟩,
   ⟨"distinct-sweeps", "error-code", 253⟩,
   ⟨"concave-fillet", "preflight", 254⟩,
   ⟨"stitch-within-range", "acceptance", 255⟩,
   ⟨"stitch-nearest-end", "geometry", 255⟩]

def knownOutcome (entry : Known) : String :=
  if entry.issue == 248 then "Conflicting"
  else if entry.issue == 253 then "Duplicate"
  else if entry.issue == 254 then
    r#"InvalidValue { field: "fillet source", reason: "closed fillet contours must be convex" }"#
  else if entry.issue == 255 && entry.check == "acceptance" then
    r#"InvalidValue { field: "stitch start point placement", reason: "no stitch line is close enough" }"#
  else "accepted"

def matchingKnownGap (scenario check outcome : String) : Option Known :=
  known.find? fun entry =>
    entry.scenario == scenario && entry.check == check && knownOutcome entry == outcome

theorem different_errors_are_not_hidden_by_a_known_gap :
    (matchingKnownGap "support-distance" "acceptance" "Duplicate").isNone = true := by decide

theorem a_new_check_cannot_inherit_an_existing_exception :
    (matchingKnownGap "support-distance" "rollback" "Conflicting").isNone = true := by decide

def checks (scenario : Scenario) (o : Observation) : List Check :=
  [("preview", o.preview_agrees), ("history", o.history_agrees),
   ("rollback", accepted o || o.state_unchanged),
   ("unrelated-geometry", pointAt o "unrelated-probe" 99 (-99))] ++
    (o.reloadable.map (fun ok => ("reloadable", ok))).toList ++ scenario.rules o

def getObservations (file : String) : IO (List Observation) := do
  let content ← IO.FS.readFile file
  match (Json.parse content).bind fromJson? with
  | .ok observations => pure observations
  | .error message => throw (IO.userError s!"Invalid Core observations: {message}")

def run (observations : List Observation) (strict : Bool) : IO UInt32 := do
  let identifiers := observations.map (·.id)
  let expected := scenarios.map (·.id)
  if identifiers.eraseDups.length != identifiers.length ||
      !(expected.all identifiers.contains && identifiers.all expected.contains) then
    IO.eprintln s!"Scenario IDs do not match. Expected {expected}; received {identifiers}."
    return 1
  let mut failures := 0
  let mut knownCount := 0
  for scenario in scenarios do
    let some o := observations.find? (fun candidate => candidate.id == scenario.id) | return 1
    for (check, passed) in checks scenario o do
      if !passed then
        match matchingKnownGap scenario.id check (o.error.getD "accepted") with
        | some entry =>
          knownCount := knownCount + 1
          if strict then failures := failures + 1
          IO.println s!"known #{entry.issue}: {scenario.id}/{check} (Core: {o.error.getD "accepted"})"
        | none =>
          failures := failures + 1
          IO.eprintln s!"unexpected: {scenario.id}/{check} (Core: {o.error.getD "accepted"})"
  IO.println s!"{scenarios.length} Rust scenarios; {knownCount} known mismatches; {failures} failing checks"
  return if failures = 0 then 0 else 1

end KawaCAD.CoreConformance

def main (args : List String) : IO UInt32 := do
  match args with
  | [file] => KawaCAD.CoreConformance.run (← KawaCAD.CoreConformance.getObservations file) false
  | [file, "strict"] => KawaCAD.CoreConformance.run (← KawaCAD.CoreConformance.getObservations file) true
  | _ =>
    IO.eprintln "usage: lean --run CoreConformance.lean observations.json [strict]"
    return 2
