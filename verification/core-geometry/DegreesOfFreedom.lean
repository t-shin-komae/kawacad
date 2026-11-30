import NumericalSolver

namespace KawaCAD.DegreesOfFreedom
open KawaCAD.Constraints (Id OrientationTarget LineTarget)
open KawaCAD.NumericalSolver
open KawaCAD.Recalculation (Status classify aggregate)

def rank (j : Matrix) (columns : Nat) (epsilon : Float) : Nat :=
  (eliminate j columns epsilon).pivots.size

def firstOrderDegrees (columns rank : Nat) : Nat := columns - rank

-- If J is the Jacobian and E retains a figure's coordinates, the
-- dimension of E(ker J) is dim(ker J) - dim(ker J ∩ ker E).
-- The latter is the nullity of J with that figure's columns removed.
def projectedDegrees (figureColumns wholeRank rankWithoutFigure : Nat) : Nat :=
  figureColumns - (wholeRank - rankWithoutFigure)

theorem projected_degree_formula_agrees_with_difference_of_nullities
    (all fixed wholeRank reducedRank : Nat)
    (size : fixed ≤ all) (valid : reducedRank ≤ all - fixed)
    (monotone : reducedRank ≤ wholeRank) (drop : wholeRank ≤ reducedRank + fixed) :
    projectedDegrees fixed wholeRank reducedRank =
      firstOrderDegrees all wholeRank - firstOrderDegrees (all - fixed) reducedRank := by
  unfold projectedDegrees firstOrderDegrees
  omega

def removeColumns (j : Matrix) (start width : Nat) : Matrix :=
  j.map fun row => row.extract 0 start ++ row.extract (start + width)

structure RuleStatus where
  maxResidual : Float
  independentRank : Nat
  status : Status

structure EntityStatus where
  id : Id
  remaining : Nat
  status : Status

structure Evaluation where
  remaining : Nat
  rules : List RuleStatus
  entities : List EntityStatus
  status : Status

def classifyRule (errors : Vec) (lostRank totalRemaining : Nat) (tolerance : Float) :
    RuleStatus :=
  ⟨maxAbs errors, lostRank, classify true (maxAbs errors ≤ tolerance) (lostRank = 0) totalRemaining⟩

def referencedIds : Rule → List Id
  | .horizontal (.line id) | .vertical (.line id) | .segmentLength id _ | .diameter id _
  | .radius id _ | .angle (.arc id) _ => [id]
  | .horizontal (.points a b) | .vertical (.points a b) | .coincident a b
  | .distance a b _ | .horizontalDistance a b _ | .verticalDistance a b _ => [a.owner, b.owner]
  | .parallel a b | .perpendicular a b | .equalSegmentLength a b | .lineLineDistance a b _
  | .angle (.lines a b) _ => [a,b]
  | .tangent a b | .smoothJoin a b => [a.id,b.id]
  | .symmetric a b axis => [a.owner,b.owner,axis]
  | .regularPolygon ids => ids
  | .pointLineDistance p id _ | .pointOnLine p (.entity id) | .pointOnCircle p id
  | .midpoint p id => [p.owner,id]
  | .pointOnLine p (.offsetEdge offset source) => [p.owner,offset,source]
  | .fixed p => [p.owner]

-- The residual block may also involve a source of derived geometry, even
-- if the rule's explicit reference names only the derived element.
def touches (epsilon : Float) (rule : Rule) (rows : Matrix) (slot : Slot) : Bool :=
  (referencedIds rule).contains slot.id ||
    rows.any (fun row =>
      (row.extract slot.start (slot.start + (packEntity slot.template).size)).any
        (fun x => x.abs > epsilon))

-- Rule status uses the rank lost when the whole residual block is removed.
-- Figure degrees measure the projection of the first-order motions onto
-- that figure. This automatically excludes freedom on disconnected figures.
def evaluate (sketch : Sketch) (rules : List Rule) (x : Vec)
    (settings : Settings := {}) : Option Evaluation := do
  if !settings.valid then return ← none
  let blocks ← residualBlocks sketch.context rules x
  let j ← jacobian (fun p => (residualBlocks sketch.context rules p).map flatten)
    settings.differenceStep x
  let fullRank := rank j x.size settings.rankTolerance
  let remaining := firstOrderDegrees x.size fullRank
  let slots := sketch.slots.map fun slot =>
    let width := (packEntity slot.template).size
    let reduced := rank (removeColumns j slot.start width) (x.size - width) settings.rankTolerance
    (slot, projectedDegrees width fullRank reduced)
  let (_, reversed) := (rules.zip blocks).foldl (fun (start, report) (rule, errors) =>
    let stop := start + errors.size
    let without := j.extract 0 start ++ j.extract stop
    let lost := fullRank - rank without x.size settings.rankTolerance
    let related := slots.filter (fun (slot, _) => touches settings.rankTolerance rule (j.extract start stop) slot)
    let reportForRule := classifyRule errors lost (related.map Prod.snd).sum settings.tolerance
    (stop, (related.map (·.1.id), reportForRule) :: report)) (0, [])
  let reports := reversed.reverse
  let ruleStatuses := reports.map Prod.snd
  let entityStatuses := slots.map fun (slot, free) =>
    let related := reports.filterMap (fun (ids, r) => if ids.contains slot.id then some r.status else none)
    let state := classify true (!related.contains .conflicting) (related.contains .overConstrained) free
    { id := slot.id, remaining := free, status := state : EntityStatus }
  let global := classify true (!ruleStatuses.any (fun r => r.status = .conflicting)) false remaining
  return ⟨remaining, ruleStatuses, entityStatuses, aggregate (global :: ruleStatuses.map (·.status))⟩

theorem duplicate_horizontal_rows_do_not_remove_an_extra_degree :
    let sketch := sampleLine 10
    let horizontal : Rule := .horizontal (.line "edge")
    (match evaluate sketch [horizontal, horizontal] sketch.pack with
      | some report => report.remaining == 3 && report.status == .overConstrained &&
          report.rules.all (fun r => r.independentRank == 0)
      | none => false) = true := by native_decide

theorem conflicting_rule_is_classified_before_rank_check :
    ((classifyRule #[10] 0 0 0.000001).status == .conflicting) = true := by native_decide

theorem anchored_line_can_be_fully_constrained_despite_a_free_point :
    let base := sampleLine 10
    let sketch := { base with entities := base.entities ++ [("free", .point ⟨0, 0⟩)] }
    (match evaluate sketch anchoredLineRules sketch.pack with
      | some report =>
          report.remaining == 2 &&
          report.entities.map (·.remaining) == [0, 2] &&
          report.entities.map (·.status) == [.fullyConstrained, .underConstrained] &&
          report.rules.all (fun rule => rule.status == .fullyConstrained)
      | none => false) = true := by native_decide

end KawaCAD.DegreesOfFreedom
