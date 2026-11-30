import ReferenceEdits

namespace KawaCAD.LineEdits
open Geometry
open ReferenceEdits (Graph)

inductive Tool where
  | trim | extend

structure Segment where
  id : String
  layer : Option String
  style : Option String
  edge : Edge
  deriving DecidableEq

-- Both endpoints share a denominator, so the intersection need not be on
-- the input grid. The retained endpoint is scaled by that same denominator.
structure Candidate where
  denominator : Int
  replacesStart : Bool
  scaledEdge : Edge
  deriving DecidableEq

def longEnough (minimum : Int) (edge : Edge) : Bool :=
  let vector := direction edge
  decide (minimum * minimum < dot vector vector)

def propose (tool : Tool) (target boundary : Segment) (click : Point)
    (minimumLength : Nat) : Option Candidate := do
  let hit := intersectionParameters target.edge boundary.edge
  let orientation : Int := if hit.denominator < 0 then -1 else 1
  let d := orientation * hit.denominator
  let t := orientation * hit.firstNumerator
  let u := orientation * hit.secondNumerator
  if target.id == boundary.id || !longEnough minimumLength target.edge ||
      !longEnough minimumLength boundary.edge || !(decide (withinSegment u d)) then none else
    let vector := direction target.edge
    let lengthSq := dot vector vector
    let clickProjection := dot (click.sub target.edge.1) vector
    let start ← match tool with
      | .trim =>
        if 0 < t ∧ t < d ∧ clickProjection * d ≠ t * lengthSq then
          some (decide (clickProjection * d < t * lengthSq))
        else none
      | .extend =>
        if 2 * clickProjection < lengthSq then
          if t < 0 then some true else none
        else if d < t then some false else none
    let intersection := (target.edge.1.scale d).add (vector.scale t)
    let edited := if start then (intersection, target.edge.2.scale d)
      else (target.edge.1.scale d, intersection)
    if longEnough ((minimumLength : Int) * d) edited then
      some ⟨d, start, edited⟩
    else none

/-- The resolved edit must keep the target identity and attributes, the
    boundary, and every existing reference, and satisfy the constraints. -/
def CanCommit (target boundary : Segment) (proposal : Candidate)
    (actualScaled : Segment) (actualBoundary : Segment) (before after : Graph)
    (constraintsSatisfied : Prop) : Prop :=
  actualScaled = { target with edge := proposal.scaledEdge } ∧
    actualBoundary = boundary ∧ after = before ∧ constraintsSatisfied

theorem commit_keeps_identity_attributes_and_references {target boundary actual actualBoundary : Segment}
    {proposal : Candidate} {before after : Graph} {satisfied : Prop}
    (ok : CanCommit target boundary proposal actual actualBoundary before after satisfied) :
    actual.id = target.id ∧ actual.layer = target.layer ∧ actual.style = target.style ∧
      actualBoundary = boundary ∧ after = before := by
  rw [ok.1]
  exact ⟨rfl, rfl, rfl, ok.2.1, ok.2.2.1⟩

def target : Segment :=
  ⟨"entity:edge", some "layer:cut-line", some "style:outer-cut-line", (⟨0,0⟩, ⟨10,0⟩)⟩

def boundaryAt (x : Int) : Segment :=
  ⟨"entity:boundary", none, none, (⟨x,-5⟩, ⟨x,5⟩)⟩

theorem trim_keeps_the_end_opposite_the_click :
    propose .trim target (boundaryAt 6) ⟨10,0⟩ 1 =
      some ⟨100, false, (⟨0,0⟩, ⟨600,0⟩)⟩ := by decide

theorem extension_uses_the_clicked_endpoint :
    propose .extend target (boundaryAt 15) ⟨10,0⟩ 1 =
      some ⟨100, false, (⟨0,0⟩, ⟨1500,0⟩)⟩ ∧
    propose .extend target (boundaryAt 15) ⟨0,0⟩ 1 = none := by decide

theorem trim_rejects_outside_parallel_or_too_short :
    propose .trim target { boundaryAt 6 with edge := (⟨6,1⟩, ⟨6,5⟩) } ⟨10,0⟩ 1 = none ∧
    propose .trim target { boundaryAt 6 with edge := (⟨0,0⟩, ⟨5,0⟩) } ⟨10,0⟩ 1 = none ∧
    propose .trim target (boundaryAt 1) ⟨10,0⟩ 1 = none := by decide

def hasLength (desired : Int) (proposal : Candidate) : Prop :=
  let scaledLength := desired * proposal.denominator
  let vector := direction proposal.scaledEdge
  dot vector vector = scaledLength * scaledLength

theorem trim_candidate_cannot_also_keep_length_ten :
    ∀ proposal, propose .trim target (boundaryAt 6) ⟨10,0⟩ 1 = some proposal →
      ¬ hasLength 10 proposal := by
  intro proposal computed
  have expected := Option.some.inj (trim_keeps_the_end_opposite_the_click.symm.trans computed)
  subst proposal
  unfold hasLength
  decide

end KawaCAD.LineEdits
