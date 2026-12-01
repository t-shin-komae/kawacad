import spec.Geometry
import models.ReferenceEdits

/-!
# 線分のトリムと延長

対象の支持直線と有限の境界線分から交点候補を求め、クリックに対応する端点を編集する。
候補生成と確定を分けることで、交点が有効でも既存拘束や参照のために確定できない場合を表せる。
-/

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

-- 両端の座標を共通分母で表すため、交点が入力格子上にある必要はない。
-- 移動しない端点にも同じ分母を掛け、候補全体を整数式で比較する。
structure Candidate where
  denominator : Int
  replacesStart : Bool
  scaledEdge : Edge
  deriving DecidableEq

def longEnough (minimum : Int) (edge : Edge) : Bool :=
  let vector := direction edge
  decide (minimum * minimum < dot vector vector)

/-- トリムでは対象線分の内部で交差することを要求し、指定位置の反対側の端点を維持する。
    延長では指定した端点の外側に交点が必要になる。どちらも境界線分上の交点と、編集後に残る長さを検査する。 -/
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

/-- 確定する候補は、対象の ID・レイヤー・線スタイル、境界線分、既存参照を維持し、拘束を満たす必要がある。 -/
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
