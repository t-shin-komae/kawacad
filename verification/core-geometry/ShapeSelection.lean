import Recalculation

namespace KawaCAD.ShapeSelection

open KawaCAD.Recalculation (History commit Failure undo)
open KawaCAD.Constraints

local instance : Std.Irrefl (α := Nat) (· < ·) := ⟨Nat.lt_irrefl⟩
local instance : Std.Asymm (α := Nat) (· < ·) := ⟨fun _ _ h => by omega⟩
local instance : Std.Total (α := Nat) (fun a b => ¬ a < b) := ⟨fun _ _ => by omega⟩
local instance : Trans (fun a b : Nat => ¬ a < b) (fun a b => ¬ a < b)
    (fun a b => ¬ a < b) := ⟨fun _ _ => by omega⟩

/-- The rank is lexicographic. Hard requirements are checked before scoring.
    Availability of stable anchors, movement and equally good branches are
    independent of the method used to produce candidate shapes. -/
structure Preference (Shape : Type) where
  anchorLoss : Shape → Fin 5 → Nat
  movement : Shape → Nat
  stableKey : Shape → List Nat

-- Explicit, fixed, origin/reference, already determined, and previous
-- dimension anchors, highest first. The fixed-width prefix keeps movement
-- and stable keys in the same positions for all candidates.
def Preference.rank (p : Preference Shape) (shape : Shape) : List Nat :=
  (List.finRange 5).map (p.anchorLoss shape) ++ [p.movement shape] ++ p.stableKey shape

structure UpdateProblem (Shape : Type) where
  validInput : Bool
  feasible : Shape → Bool
  preference : Preference Shape

/-- Soft anchor loss and distance only rank candidates that meet all hard
    requirements, including fixed anchors, unchanged unrelated geometry,
    and preserved parameter-dependent derivations. -/
def admissible [Add S] [Sub S] [Mul S] [Neg S] [Div S]
    [OfNat S 0] [OfNat S 2] [OfNat S 360] [NatCast S] [LT S]
    (context : Context S) (rules : List (Constraint S))
    (validGeometry preservedAnchors unchangedOutside preservedDerived : Prop) : Prop :=
  validGeometry ∧ preservedAnchors ∧ unchangedOutside ∧ preservedDerived ∧ allSatisfied context rules

/-- Plug the admissibility predicate into the selection specification. For
    executable examples, use a decidable checker and prove its equivalence. -/
noncomputable def fromPredicate (validInput : Bool) (feasible : Shape → Prop)
    (preference : Preference Shape) : UpdateProblem Shape :=
  ⟨validInput, fun shape => @decide (feasible shape) (Classical.propDecidable _), preference⟩

theorem feasible_iff_proposed_shape_meets_requirements (input : Bool) (ok : Shape → Prop)
    (preference : Preference Shape) (shape : Shape) :
    (fromPredicate input ok preference).feasible shape = true ↔ ok shape :=
  @decide_eq_true_iff (ok shape) (Classical.propDecidable _)

def best (rank : Shape → List Nat) : List Shape → Option Shape
  | [] => none
  | a :: more =>
    match best rank more with
    | none => some a
    | some b => some (if rank a ≤ rank b then a else b)

theorem best_spec (rank : Shape → List Nat) (shapes : List Shape) :
    match best rank shapes with
    | none => shapes = []
    | some shape => shape ∈ shapes ∧ ∀ other ∈ shapes, rank shape ≤ rank other := by
  induction shapes with
  | nil => rfl
  | cons a more ih =>
    unfold best
    cases h : best rank more with
    | none =>
      rw [h] at ih
      subst more
      simp [List.le_refl]
    | some b =>
      rw [h] at ih
      obtain ⟨member, minimal⟩ := ih
      by_cases better : rank a ≤ rank b
      · simp only [better, if_true, List.mem_cons, true_or, true_and]
        intro other present
        rcases present with rfl | tail
        · exact List.le_refl _
        · exact List.le_trans better (minimal _ tail)
      · simp only [better, if_false]
        refine ⟨List.mem_cons_of_mem a member, ?_⟩
        intro other present
        rcases List.mem_cons.mp present with eq | tail
        · rw [eq]
          exact (List.le_total (rank a) (rank b)).resolve_left better
        · exact minimal _ tail

theorem best_none_iff (rank : Shape → List Nat) (shapes : List Shape) :
    best rank shapes = none ↔ shapes = [] := by
  constructor
  · intro h
    have spec := best_spec rank shapes
    simpa [h] using spec
  · rintro rfl
    rfl

theorem best_independent_of_enumeration (rank : Shape → List Nat) {first second : List Shape}
    (sameCandidates : first.Perm second)
    (uniqueKey : ∀ a b, a ∈ first → b ∈ first → rank a = rank b → a = b) :
    best rank first = best rank second := by
  have spec1 := best_spec rank first
  have spec2 := best_spec rank second
  cases a : best rank first with
  | none =>
    have empty := (best_none_iff rank first).mp a
    subst first
    have empty2 : second = [] := sameCandidates.nil_eq.symm
    simp [empty2, best]
  | some x =>
    simp only [a] at spec1
    cases b : best rank second with
    | none =>
      have empty := (best_none_iff rank second).mp b
      subst second
      have present := sameCandidates.mem_iff.mp spec1.1
      simp at present
    | some y =>
      simp only [b] at spec2
      have x2 := sameCandidates.mem_iff.mp spec1.1
      have y1 := sameCandidates.mem_iff.mpr spec2.1
      exact congrArg some (uniqueKey x y spec1.1 y1
        (Std.Antisymm.antisymm _ _ (spec1.2 _ y1) (spec2.2 _ x2)))

inductive Decision (Shape : Type) where
  | accept (shape : Shape)
  | invalidInput
  | noSolution
  | inconclusive
  deriving DecidableEq, Repr

def UpdateProblem.validCandidates (problem : UpdateProblem Shape) (candidates : List Shape) :
    List Shape := candidates.filter problem.feasible

/-- An incomplete search can provide feasible witnesses. It cannot justify
    a globally preferred branch or a declaration that no solution exists. -/
def decideUpdate (problem : UpdateProblem Shape) (candidates : List Shape) (exhaustive : Bool) :
    Decision Shape :=
  if !problem.validInput then .invalidInput
  else if !exhaustive then .inconclusive
  else match best problem.preference.rank (problem.validCandidates candidates) with
    | none => .noSolution
    | some shape => .accept shape

def UpdateProblem.covers (problem : UpdateProblem Shape) (candidates : List Shape) : Prop :=
  ∀ shape, problem.feasible shape = true → shape ∈ candidates

def UpdateProblem.obeys (problem : UpdateProblem Shape) : Decision Shape → Prop
  | .invalidInput => problem.validInput = false
  | .noSolution => problem.validInput = true ∧ ∀ shape, problem.feasible shape = false
  | .inconclusive => False
  | .accept shape => problem.validInput = true ∧ problem.feasible shape = true ∧
      ∀ other, problem.feasible other = true → problem.preference.rank shape ≤ problem.preference.rank other

theorem exhaustive_decision_obeys_specification (problem : UpdateProblem Shape)
    (candidates : List Shape) (complete : problem.covers candidates) :
    problem.obeys (decideUpdate problem candidates true) := by
  cases valid : problem.validInput with
  | false => simp [decideUpdate, UpdateProblem.obeys, valid]
  | true =>
    simp only [decideUpdate, valid, Bool.not_true, Bool.false_eq_true, if_false]
    have bestResult := best_spec problem.preference.rank (problem.validCandidates candidates)
    split
    · rename_i selected
      rw [selected] at bestResult
      refine ⟨valid, ?_⟩
      intro shape
      cases feasible : problem.feasible shape
      · rfl
      · have existsInFilter : shape ∈ problem.validCandidates candidates :=
          List.mem_filter.mpr ⟨complete shape feasible, feasible⟩
        rw [bestResult] at existsInFilter
        simp at existsInFilter
    · rename_i shape selected
      rw [selected] at bestResult
      refine ⟨valid, (List.mem_filter.mp bestResult.1).2, ?_⟩
      intro other feasible
      exact bestResult.2 other (List.mem_filter.mpr ⟨complete other feasible, feasible⟩)

theorem no_solution_iff_no_feasible_geometry (problem : UpdateProblem Shape) (candidates : List Shape)
    (valid : problem.validInput = true) (complete : problem.covers candidates) :
    decideUpdate problem candidates true = .noSolution ↔ ∀ shape, problem.feasible shape = false := by
  constructor
  · intro rejected
    have correct := exhaustive_decision_obeys_specification problem candidates complete
    rw [rejected] at correct
    exact correct.2
  · intro noneFeasible
    have empty : problem.validCandidates candidates = [] :=
      List.filter_eq_nil_iff.mpr (fun _ _ => by simp [noneFeasible])
    simp [decideUpdate, valid, empty, best]

theorem update_independent_of_candidate_order (problem : UpdateProblem Shape)
    {first second : List Shape} (permutation : first.Perm second) (exhaustive : Bool)
    (uniqueKey : ∀ a b, problem.feasible a = true → problem.feasible b = true →
      problem.preference.rank a = problem.preference.rank b → a = b) :
    decideUpdate problem first exhaustive = decideUpdate problem second exhaustive := by
  have filtered := permutation.filter problem.feasible
  have same := best_independent_of_enumeration problem.preference.rank filtered
    (fun a b p q equal => uniqueKey a b (List.mem_filter.mp p).2 (List.mem_filter.mp q).2 equal)
  simp [decideUpdate, UpdateProblem.validCandidates, same]

theorem same_requirements_and_ranking_give_same_decision (a b : UpdateProblem Shape)
    (sameInput : a.validInput = b.validInput)
    (sameSolutions : a.feasible = b.feasible)
    (sameRank : a.preference.rank = b.preference.rank)
    (candidates : List Shape) (exhaustive : Bool) :
    decideUpdate a candidates exhaustive = decideUpdate b candidates exhaustive := by
  simp [decideUpdate, UpdateProblem.validCandidates, sameInput, sameSolutions, sameRank]

theorem higher_priority_anchor_beats_smaller_motion :
    let problem : UpdateProblem Bool := {
      validInput := true
      feasible := fun _ => true
      preference := {
        anchorLoss := fun preserve tier => if preserve then (if tier.val = 1 then 1 else 0)
          else (if tier.val = 0 then 1 else 0)
        movement := fun preserve => if preserve then 100 else 1
        stableKey := fun _ => [] } }
    decideUpdate problem [false,true] true = .accept true := by decide

def commitUpdate (decision : Decision Shape) (build : Shape → Document) (previous : History Document) :
    History Document :=
  match decision with
  | .accept shape => commit (.ok (build shape)) previous
  | .invalidInput => commit (.error .invalidInput) previous
  | .noSolution => commit (.error .conflict) previous
  | .inconclusive => previous

theorem no_solution_preserves_document_and_history (build : Shape → Document)
    (previous : History Document) :
    commitUpdate .noSolution build previous = previous := rfl

theorem accepted_update_commits_selected_geometry_once (shape : Shape) (build : Shape → Document)
    (previous : History Document) :
    undo (commitUpdate (.accept shape) build previous) =
      some ⟨previous.current, previous.undo, [build shape]⟩ := rfl

-- Exact examples in mm. The common horizontal coordinate is omitted
-- from a circle slice only after the height is fixed by another rule.
private def sq (n : Int) : Int := n * n

private theorem square_nonnegative (n : Int) : 0 ≤ sq n := by
  unfold sq
  by_cases sign : 0 ≤ n
  · exact Int.mul_nonneg sign sign
  · exact Int.mul_nonneg_of_nonpos_of_nonpos (by omega) (by omega)

private theorem square_eq_branches (x reach : Int) (equal : sq x = sq reach) :
    x = reach ∨ x = -reach := by
  have product : (x - reach) * (x + reach) = 0 := by
    rw [Int.mul_add, Int.sub_mul, Int.sub_mul, Int.mul_comm reach x]
    unfold sq at equal
    omega
  rcases Int.mul_eq_zero.mp product with positive | negative
  · left; omega
  · right; omega

private def signThenMagnitude (x : Int) : List Nat :=
  [if x < 0 then 1 else 0, x.natAbs]

structure PointPair where
  anchorX : Int
  otherX : Int
  deriving DecidableEq, Repr

def pairProblem (before : PointPair) (newDistance : Int) (fixBoth : Bool) : UpdateProblem PointPair where
  validInput := 0 < newDistance
  feasible shape := shape.anchorX == before.anchorX &&
    (!fixBoth || shape.otherX == before.otherX) &&
    sq (shape.otherX - shape.anchorX) == sq newDistance
  preference := {
    anchorLoss := fun _ _ => 0
    movement := fun next => (sq (next.anchorX - before.anchorX) + sq (next.otherX - before.otherX)).natAbs
    stableKey := fun next => signThenMagnitude next.anchorX ++ signThenMagnitude next.otherX }

def pairBranches (before : PointPair) (newDistance : Int) : List PointPair :=
  [⟨before.anchorX, before.anchorX + newDistance⟩, ⟨before.anchorX, before.anchorX - newDistance⟩]

theorem pair_branches_are_exhaustive (before : PointPair) (distance : Int) (fixBoth : Bool) :
    (pairProblem before distance fixBoth).covers (pairBranches before distance) := by
  intro shape feasible
  have checks : shape.anchorX = before.anchorX ∧
      sq (shape.otherX - shape.anchorX) = sq distance := by
    simp only [pairProblem, Bool.and_eq_true, beq_iff_eq] at feasible
    exact ⟨feasible.1.1, feasible.2⟩
  rcases square_eq_branches _ _ checks.2 with right | left
  · apply List.mem_cons.mpr
    left
    cases shape
    simp_all <;> omega
  · apply List.mem_cons_of_mem
    apply List.mem_singleton.mpr
    cases shape
    simp_all <;> omega

theorem distance_update_selects_nearest_shape_with_the_fixed_anchor :
    decideUpdate (pairProblem ⟨0,10⟩ 20 false) (pairBranches ⟨0,10⟩ 20) true =
      .accept ⟨0,20⟩ := by decide

-- In the Rust fixture B is free in both coordinates. The chosen
-- horizontal branch is optimal even among all integer-grid placements.
theorem distance_update_horizontal_branch_is_nearest_in_plane (x y : Int)
    (distance : sq x + sq y = 400) :
    100 ≤ sq (x - 10) + sq y := by
  have rightBound : x ≤ 20 := by
    by_cases bound : x ≤ 20
    · exact bound
    · have product : 0 < (x - 20) * (x + 20) :=
        Int.mul_pos (by omega) (by omega)
      rw [Int.mul_add, Int.sub_mul, Int.sub_mul, Int.mul_comm 20 x] at product
      have ySquare := square_nonnegative y
      unfold sq at distance ySquare
      omega
  unfold sq at distance ⊢
  rw [Int.mul_sub, Int.sub_mul, Int.sub_mul, Int.mul_comm 10 x]
  omega

theorem distance_update_with_both_points_fixed_has_no_solution :
    decideUpdate (pairProblem ⟨0,10⟩ 20 true) (pairBranches ⟨0,10⟩ 20) true =
      .noSolution := by decide

-- This is the current distance pass for the specific input A=(0,0),
-- B=(10,0). The first target is the point being kept in the pass.
def coreDistanceShape (reversed : Bool) : PointPair :=
  if reversed then ⟨-10,10⟩ else ⟨0,20⟩

theorem reversing_symmetric_distance_can_move_the_fixed_point_in_the_core_pass :
    (pairProblem ⟨0,10⟩ 20 false).feasible (coreDistanceShape false) = true ∧
      (pairProblem ⟨0,10⟩ 20 false).feasible (coreDistanceShape true) = false := by decide

def circleSlice (oldX height radius : Int) : UpdateProblem Int where
  validInput := 0 < radius
  feasible x := sq x + sq height == sq radius
  preference := {
    anchorLoss := fun _ _ => 0
    movement := fun x => (sq (x - oldX)).natAbs
    stableKey := signThenMagnitude }

theorem circle_slice_branches_are_exhaustive (oldX height radius reach : Int)
    (squares : sq reach + sq height = sq radius) :
    (circleSlice oldX height radius).covers [reach, -reach] := by
  intro shape feasible
  simp only [circleSlice, beq_iff_eq] at feasible
  have sameSquare : sq shape = sq reach := by omega
  rcases square_eq_branches _ _ sameSquare with rfl | rfl <;> simp

theorem circle_slice_is_empty_when_height_is_beyond_radius (oldX height radius : Int)
    (beyond : sq radius < sq height) :
    (circleSlice oldX height radius).covers [] := by
  intro shape feasible
  simp only [circleSlice, beq_iff_eq] at feasible
  have nonnegative := square_nonnegative shape
  omega

theorem circle_tie_uses_stable_side_after_candidate_reordering :
    decideUpdate (circleSlice 0 4 5) [3,-3] true = .accept 3 ∧
      decideUpdate (circleSlice 0 4 5) [-3,3] true = .accept 3 := by decide

theorem circle_keeps_nearer_branch_before_stable_tie_break :
    decideUpdate (circleSlice (-3) 4 5) [3,-3] true = .accept (-3) := by decide

theorem circle_slice_going_outside_rejects_and_keeps_old_state :
    let previous : History (Int × Int) := ⟨(4,0), [(3,0)], [(5,3)]⟩
    commitUpdate (decideUpdate (circleSlice 0 4 3) [] true) (fun x => (3,x)) previous =
      previous := by
  have complete := circle_slice_is_empty_when_height_is_beyond_radius 0 4 3 (by decide)
  have rejected : decideUpdate (circleSlice 0 4 3) [] true = .noSolution := by
    exact (no_solution_iff_no_feasible_geometry _ _ (by decide) complete).mpr (by
      intro x
      cases h : (circleSlice 0 4 3).feasible x
      · rfl
      · have absent : x ∈ ([] : List Int) := complete x h
        simp at absent)
  rw [rejected]
  rfl

theorem empty_numerical_search_cannot_report_conflict_when_shape_exists :
    decideUpdate (circleSlice 0 4 5) [] false = .inconclusive ∧
      (circleSlice 0 4 5).feasible 3 = true := by decide

end KawaCAD.ShapeSelection
