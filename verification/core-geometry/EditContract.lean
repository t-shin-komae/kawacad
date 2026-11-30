import ShapeSelection
import FeasibleUpdates
import FurtherFindings
import Geometry

namespace KawaCAD.EditContract
open KawaCAD.Recalculation (History commit undo redo)

/-- Invalidation caused by a parameter edit is atomic. Source edits and
    explicit deletion can remove invalidated derived elements, together with
    their dependent references. -/
inductive EditKind where
  | parameter | drivingDimension | source | deletion
  deriving DecidableEq

def preserveDerived : EditKind → Bool
  | .parameter | .drivingDimension => true
  | _ => false

structure Effects where
  fixedPointsPreserved : Bool
  unrelatedGeometryPreserved : Bool
  constraintsSatisfied : Bool
  newlyBrokenReferences : Bool
  invalidatedDerived : Bool
  deriving DecidableEq

def canCommit (kind : EditKind) (effects : Effects) : Bool :=
  effects.fixedPointsPreserved && effects.unrelatedGeometryPreserved &&
    effects.constraintsSatisfied && !effects.newlyBrokenReferences &&
    (!preserveDerived kind || !effects.invalidatedDerived)

theorem accepted_candidate_preserves_fixed_points_and_references (kind : EditKind)
    (effects : Effects) (accepted : canCommit kind effects = true) :
    effects.fixedPointsPreserved = true ∧ effects.newlyBrokenReferences = false := by
  simp only [canCommit, Bool.and_eq_true, Bool.not_eq_true'] at accepted
  exact ⟨accepted.1.1.1.1, accepted.1.2⟩

theorem parameter_invalidation_cannot_commit (effects : Effects)
    (invalidated : effects.invalidatedDerived = true) :
    canCommit .parameter effects = false := by
  simp [canCommit, preserveDerived, invalidated]

theorem source_edit_may_remove_a_derivation_after_cleaning_references :
    canCommit .source ⟨true, true, true, false, true⟩ = true ∧
    canCommit .source ⟨true, true, true, true, true⟩ = false := by decide

-- All paths that change an existing parameter value have the same
-- derived-element policy once request-specific input validation succeeds.
inductive ParameterRoute where
  | setValue | updateRecord | deleteWithReplacement

def ParameterRoute.kind (_ : ParameterRoute) : EditKind := .parameter

theorem parameter_routes_use_the_same_candidate_gate (a b : ParameterRoute) (effects : Effects) :
    canCommit a.kind effects = canCommit b.kind effects := rfl

inductive Outcome (D : Type) where
  | accepted (next : D)
  | invalidInput
  | conflict
  | unresolved

/-- A conflict requires absence of an admissible solution. Search failure
    without that evidence stays unresolved. -/
def justifies (validInput : Prop) (admissible : D → Prop) : Outcome D → Prop
  | .accepted candidate => validInput ∧ admissible candidate
  | .invalidInput => ¬ validInput
  | .conflict => validInput ∧ ¬ ∃ candidate, admissible candidate
  | .unresolved => validInput

theorem witness_rules_out_conflict (valid : Prop) (admitted : D → Prop)
    (candidate : D) (satisfies : admitted candidate) :
    ¬ justifies valid admitted .conflict := fun proof => proof.2 ⟨candidate, satisfies⟩

inductive SearchEvidence (admitted : D → Prop) where
  | witness (candidate : D) (satisfies : admitted candidate)
  | impossible (certificate : ¬ ∃ candidate, admitted candidate)
  | incomplete

def classifyEdit (validInput : Bool) {admitted : D → Prop}
    (evidence : SearchEvidence admitted) : Outcome D :=
  if !validInput then .invalidInput else
    match evidence with
    | .witness candidate _ => .accepted candidate
    | .impossible _ => .conflict
    | .incomplete => .unresolved

theorem evidence_bearing_classification_is_sound {admitted : D → Prop} (input : Bool)
    (evidence : SearchEvidence admitted) :
    justifies (input = true) admitted (classifyEdit input evidence) := by
  cases input <;> cases evidence <;> simp [classifyEdit, justifies, *]

theorem incomplete_search_does_not_report_conflict (admitted : D → Prop) :
    classifyEdit true (SearchEvidence.incomplete (admitted := admitted)) =
      Outcome.unresolved := rfl

theorem driving_distance_witness_justifies_acceptance :
    let admitted := fun x : Int =>
      Constraints.allSatisfied (FeasibleUpdates.supportContext 15 x 0) FeasibleUpdates.distanceWithSupport
    classifyEdit true (SearchEvidence.witness (admitted := admitted) 9
      (FeasibleUpdates.point_on_line_change_has_solutions_with_free_segment_translation 0)) =
        Outcome.accepted 9 := rfl

/-- Preview and commit consume the same decision. Only commit writes history. -/
def preview (outcome : Outcome D) : Option D :=
  match outcome with | .accepted next => some next | _ => none

def applyOutcome (outcome : Outcome D) (before : History D) : History D :=
  match preview outcome with
  | some next => commit (.ok next) before
  | none => before

theorem preview_and_commit_share_the_candidate (outcome : Outcome D) (before : History D)
    (candidate : D) (proposed : preview outcome = some candidate) :
    (applyOutcome outcome before).current = candidate := by
  simp [applyOutcome, proposed, commit]

theorem no_preview_candidate_preserves_full_history (outcome : Outcome D) (before : History D)
    (rejected : preview outcome = none) : applyOutcome outcome before = before := by
  simp [applyOutcome, rejected]

theorem one_committed_edit_round_trips_through_undo_redo (candidate : D) (before : History D) :
    (undo (applyOutcome (.accepted candidate) before)).bind redo =
      some (applyOutcome (.accepted candidate) before) := rfl

/-- Proposed closed straight-edge fillet scope. Preflight and commit use
    the same topology gate; the requested radius is validated at commit. -/
def filletPreflight (simpleClosed strictlyConvex : Bool) : Bool :=
  simpleClosed && strictlyConvex

def filletCommit (simpleClosed strictlyConvex radiusFits : Bool) : Bool :=
  filletPreflight simpleClosed strictlyConvex && radiusFits

theorem commit_requires_the_same_source_eligibility (simple convex fits : Bool)
    (ok : filletCommit simple convex fits = true) : filletPreflight simple convex = true := by
  simp only [filletCommit, Bool.and_eq_true] at ok
  exact ok.1

-- Arc sweeps compare as amounts of travel. Normalized endpoint direction
-- is a different observable.
def sweepDuplicate (left right : Int) : Bool := left == right

theorem equal_endpoint_directions_can_represent_conflicting_sweeps :
    Geometry.normalizeAngle 270 = Geometry.normalizeAngle (-90) ∧
      sweepDuplicate 270 (-90) = false ∧ ¬ (∃ sweep : Int, sweep = 270 ∧ sweep = -90) := by
  refine ⟨by decide, by decide, ?_⟩
  rintro ⟨_, rfl, right⟩
  contradiction

def logicalPointDegrees (fixed : Bool) : Nat := if fixed then 0 else 2

theorem closed_coincidence_chain_retains_two_translation_degrees (x y : Int) :
    logicalPointDegrees false = 2 ∧
      Constraints.allSatisfied (FurtherFindings.cycleContext x y) FurtherFindings.cycleRules :=
  ⟨rfl, FurtherFindings.coincident_cycle_can_translate_in_both_coordinates x y⟩

private theorem square_nonnegative (n : Int) : 0 ≤ n*n := by
  by_cases h : 0 ≤ n
  · exact Int.mul_nonneg h h
  · exact Int.mul_nonneg_of_nonpos_of_nonpos (by omega) (by omega)

private theorem component_le_radius (x y radius : Int) (positive : 0 ≤ radius)
    (distance : x*x + y*y = radius*radius) : y ≤ radius := by
  by_cases h : y ≤ radius
  · exact h
  · have product : 0 < (y-radius)*(y+radius) := Int.mul_pos (by omega) (by omega)
    rw [Int.mul_add, Int.sub_mul, Int.sub_mul, Int.mul_comm radius y] at product
    have nonnegative := square_nonnegative x
    omega

-- Clear denominators. This proof covers every rational point, independently
-- of the chosen coordinate grid and of the numerical search algorithm.
theorem impossible_distance_pair_at_any_rational_scale (x y denominator : Int)
    (positive : 0 < denominator)
    (first : x*x + y*y = (2*denominator)*(2*denominator))
    (second : x*x + (y-8*denominator)*(y-8*denominator) =
      (5*denominator)*(5*denominator)) : False := by
  have upper := component_le_radius x y (2*denominator) (by omega) first
  have flipped : x*x + (8*denominator-y)*(8*denominator-y) =
      (5*denominator)*(5*denominator) := by
    have neg : 8*denominator-y = -(y-8*denominator) := by omega
    rw [neg, Int.neg_mul, Int.mul_neg, Int.neg_neg]
    exact second
  have lower := component_le_radius x (8*denominator-y) (5*denominator) (by omega) flipped
  omega

end KawaCAD.EditContract
