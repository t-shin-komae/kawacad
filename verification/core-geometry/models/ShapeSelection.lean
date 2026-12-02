import spec.EditContract
import spec.ShapeSelection
import spec.Geometry

/-!
# 有限候補の順位付けと複数解の選択

必須条件を満たす候補をアンカー、移動量、安定キーで比較し、候補の列挙順に左右されない条件を示す。
候補を網羅できた場合の選択と、不完全な探索で得た成立例を区別する。
-/

namespace KawaCAD.ShapeSelection

open KawaCAD.Recalculation (History)
open KawaCAD.EditContract (Outcome applyOutcome)
open KawaCAD.Constraints

local instance : Std.Irrefl (α := Nat) (· < ·) := ⟨Nat.lt_irrefl⟩
local instance : Std.Asymm (α := Nat) (· < ·) := ⟨fun _ _ h => by omega⟩
local instance : Std.Total (α := Nat) (fun a b => ¬ a < b) := ⟨fun _ _ => by omega⟩
local instance : Trans (fun a b : Nat => ¬ a < b) (fun a b => ¬ a < b)
    (fun a b => ¬ a < b) := ⟨fun _ _ => by omega⟩

/-- 候補の順位は辞書式順序で比較し、順位を付ける前に必須条件を確認する。
    アンカーの維持、移動量、同点を決めるキーは、候補を生成した解法と独立に指定できる。 -/
structure FinitePreference (Shape : Type) where
  anchorLoss : Shape → Fin 5 → Nat
  movement : Shape → Nat
  stableKey : Shape → List Nat

-- 優先度は、明示した基準、固定点、原点・参照点、すでに位置が決まった点、変更前の寸法基準の順。
-- アンカーの評価欄を5つに固定することで、移動量と安定キーを全候補で同じ位置に置く。
def FinitePreference.rank (p : FinitePreference Shape) (shape : Shape) : List Nat :=
  (List.finRange 5).map (p.anchorLoss shape) ++ [p.movement shape] ++ p.stableKey shape

structure FiniteProblem (Shape : Type) where
  validInput : Bool
  feasible : Shape → Bool
  preference : FinitePreference Shape

/-- 候補の成立条件を選択モデルに渡す。実行例で計算可能な判定を使う場合は、成立条件との同値性を示す。 -/
noncomputable def fromPredicate (validInput : Bool) (feasible : Shape → Prop)
    (preference : FinitePreference Shape) : FiniteProblem Shape :=
  ⟨validInput, fun shape => @decide (feasible shape) (Classical.propDecidable _), preference⟩

theorem feasible_iff_proposed_shape_meets_requirements (input : Bool) (ok : Shape → Prop)
    (preference : FinitePreference Shape) (shape : Shape) :
    (fromPredicate input ok preference).feasible shape = true ↔ ok shape :=
  @decide_eq_true_iff (ok shape) (Classical.propDecidable _)

/-- 文書編集の候補は、編集前の文書と要求に対して確定可能な状態に限る。優先順位はこの条件を満たした候補に適用する。 -/
noncomputable def forEdit [Add S] [Sub S] [Mul S] [Neg S] [Div S]
    [OfNat S 0] [OfNat S 2] [OfNat S 360] [NatCast S] [LT S] [LE S]
    (validInput : Prop) (angles : EditSpecification.Angles S) (kind : EditSpecification.EditKind)
    (roots : EditSpecification.Node → Prop) (before requested : EditSpecification.Snapshot S)
    (preference : FinitePreference (EditSpecification.Snapshot S)) :
    FiniteProblem (EditSpecification.Snapshot S) :=
  open Classical in
  fromPredicate (decide validInput) (EditSpecification.CanCommit angles kind roots before requested) preference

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

def FiniteProblem.validCandidates (problem : FiniteProblem Shape) (candidates : List Shape) :
    List Shape := candidates.filter problem.feasible

/-- 候補を列挙し切れていない場合でも、成立する解の例を得ることはある。
    ただし、その候補が全体で最優先とは限らず、候補が見つからなかった場合も解の不存在は結論できない。 -/
def decideUpdate (problem : FiniteProblem Shape) (candidates : List Shape) (exhaustive : Bool) :
    Outcome Shape :=
  if !problem.validInput then .invalidInput
  else if !exhaustive then .unresolved
  else match best problem.preference.rank (problem.validCandidates candidates) with
    | none => .conflict
    | some shape => .accepted shape

def FiniteProblem.covers (problem : FiniteProblem Shape) (candidates : List Shape) : Prop :=
  ∀ shape, problem.feasible shape = true → shape ∈ candidates

/-- 解の有無の判定は編集全体の規則に従う。候補を網羅した選択では未解決を許さず、
    受理する形状には全候補の中で最も高い優先順位を要求する。 -/
def FiniteProblem.specification (problem : FiniteProblem Shape) : UpdateProblem Shape :=
  ⟨problem.validInput = true, (fun shape => problem.feasible shape = true),
    fun chosen other => problem.preference.rank chosen ≤ problem.preference.rank other⟩

def FiniteProblem.obeys (problem : FiniteProblem Shape) (result : Outcome Shape) : Prop :=
  problem.specification.satisfies result

theorem exhaustive_decision_obeys_specification (problem : FiniteProblem Shape)
    (candidates : List Shape) (complete : problem.covers candidates) :
    problem.obeys (decideUpdate problem candidates true) := by
  cases valid : problem.validInput with
  | false => simp [decideUpdate, FiniteProblem.obeys, FiniteProblem.specification,
      UpdateProblem.satisfies, EditContract.justifies, valid]
  | true =>
    simp only [decideUpdate, valid, Bool.not_true, Bool.false_eq_true, if_false]
    have bestResult := best_spec problem.preference.rank (problem.validCandidates candidates)
    split
    · rename_i selected
      rw [selected] at bestResult
      refine ⟨⟨valid, ?_⟩, trivial⟩
      rintro ⟨shape, feasible⟩
      have existsInFilter : shape ∈ problem.validCandidates candidates :=
        List.mem_filter.mpr ⟨complete shape feasible, feasible⟩
      rw [bestResult] at existsInFilter
      simp at existsInFilter
    · rename_i shape selected
      rw [selected] at bestResult
      refine ⟨⟨valid, (List.mem_filter.mp bestResult.1).2⟩, ?_⟩
      intro other feasible
      exact bestResult.2 other (List.mem_filter.mpr ⟨complete other feasible, feasible⟩)

theorem no_solution_iff_no_feasible_geometry (problem : FiniteProblem Shape) (candidates : List Shape)
    (valid : problem.validInput = true) (complete : problem.covers candidates) :
    decideUpdate problem candidates true = .conflict ↔ ∀ shape, problem.feasible shape = false := by
  constructor
  · intro rejected
    have correct := exhaustive_decision_obeys_specification problem candidates complete
    rw [rejected] at correct
    intro shape
    cases feasible : problem.feasible shape
    · rfl
    · exact False.elim (correct.1.2 ⟨shape, feasible⟩)
  · intro noneFeasible
    have empty : problem.validCandidates candidates = [] :=
      List.filter_eq_nil_iff.mpr (fun _ _ => by simp [noneFeasible])
    simp [decideUpdate, valid, empty, best]

theorem update_independent_of_candidate_order (problem : FiniteProblem Shape)
    {first second : List Shape} (permutation : first.Perm second) (exhaustive : Bool)
    (uniqueKey : ∀ a b, problem.feasible a = true → problem.feasible b = true →
      problem.preference.rank a = problem.preference.rank b → a = b) :
    decideUpdate problem first exhaustive = decideUpdate problem second exhaustive := by
  have filtered := permutation.filter problem.feasible
  have same := best_independent_of_enumeration problem.preference.rank filtered
    (fun a b p q equal => uniqueKey a b (List.mem_filter.mp p).2 (List.mem_filter.mp q).2 equal)
  simp [decideUpdate, FiniteProblem.validCandidates, same]

theorem same_requirements_and_ranking_give_same_decision (a b : FiniteProblem Shape)
    (sameInput : a.validInput = b.validInput)
    (sameSolutions : a.feasible = b.feasible)
    (sameRank : a.preference.rank = b.preference.rank)
    (candidates : List Shape) (exhaustive : Bool) :
    decideUpdate a candidates exhaustive = decideUpdate b candidates exhaustive := by
  simp [decideUpdate, FiniteProblem.validCandidates, sameInput, sameSolutions, sameRank]

theorem higher_priority_anchor_beats_smaller_motion :
    let problem : FiniteProblem Bool := {
      validInput := true
      feasible := fun _ => true
      preference := {
        anchorLoss := fun preserve tier => if preserve then (if tier.val = 1 then 1 else 0)
          else (if tier.val = 0 then 1 else 0)
        movement := fun preserve => if preserve then 100 else 1
        stableKey := fun _ => [] } }
    decideUpdate problem [false,true] true = .accepted true := by decide

-- 単位を mm とする厳密な計算例。円を水平線で切る例では、別の拘束で縦座標が決まってから、候補を横座標だけで表す。
private def sq (n : Int) : Int := n * n

private def signThenMagnitude (x : Int) : List Nat :=
  [if x < 0 then 1 else 0, x.natAbs]

structure PointPair where
  anchorX : Int
  otherX : Int
  deriving DecidableEq, Repr

def pairProblem (before : PointPair) (newDistance : Int) (fixBoth : Bool) : FiniteProblem PointPair where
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
  rcases Geometry.equal_squares_give_two_branches _ _ checks.2 with right | left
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
      .accepted ⟨0,20⟩ := by decide

-- Rust の再現例では B は縦横に動ける。
-- この水平側の候補は、横軸上だけで比較した場合に限らず、整数格子上の全候補で移動量が最小となる。
theorem distance_update_horizontal_branch_is_nearest_in_plane (x y : Int)
    (distance : sq x + sq y = 400) :
    100 ≤ sq (x - 10) + sq y := by
  have rightBound : x ≤ 20 := by
    by_cases bound : x ≤ 20
    · exact bound
    · have product : 0 < (x - 20) * (x + 20) :=
        Int.mul_pos (by omega) (by omega)
      rw [Int.mul_add, Int.sub_mul, Int.sub_mul, Int.mul_comm 20 x] at product
      have ySquare := Geometry.square_nonnegative y
      unfold sq at distance
      omega
  unfold sq at distance ⊢
  rw [Int.mul_sub, Int.sub_mul, Int.sub_mul, Int.mul_comm 10 x]
  omega

theorem distance_update_with_both_points_fixed_has_no_solution :
    decideUpdate (pairProblem ⟨0,10⟩ 20 true) (pairBranches ⟨0,10⟩ 20) true =
      .conflict := by decide

def circleSlice (oldX height radius : Int) : FiniteProblem Int where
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
  rcases Geometry.equal_squares_give_two_branches _ _ sameSquare with rfl | rfl <;> simp

theorem circle_slice_is_empty_when_height_is_beyond_radius (oldX height radius : Int)
    (beyond : sq radius < sq height) :
    (circleSlice oldX height radius).covers [] := by
  intro shape feasible
  simp only [circleSlice, beq_iff_eq] at feasible
  have nonnegative : 0 ≤ sq shape := Geometry.square_nonnegative shape
  omega

theorem circle_tie_uses_stable_side_after_candidate_reordering :
    decideUpdate (circleSlice 0 4 5) [3,-3] true = .accepted 3 ∧
      decideUpdate (circleSlice 0 4 5) [-3,3] true = .accepted 3 := by decide

theorem circle_keeps_nearer_branch_before_stable_tie_break :
    decideUpdate (circleSlice (-3) 4 5) [3,-3] true = .accepted (-3) := by decide

theorem circle_slice_going_outside_rejects_and_keeps_old_state :
    let previous : History (Int × Int) := ⟨(4,0), [(3,0)], [(5,3)]⟩
    applyOutcome ((decideUpdate (circleSlice 0 4 3) [] true).map (fun x => (3,x))) previous =
      previous := by
  have complete := circle_slice_is_empty_when_height_is_beyond_radius 0 4 3 (by decide)
  have rejected : decideUpdate (circleSlice 0 4 3) [] true = .conflict := by
    exact (no_solution_iff_no_feasible_geometry _ _ (by decide) complete).mpr (by
      intro x
      cases h : (circleSlice 0 4 3).feasible x
      · rfl
      · have absent : x ∈ ([] : List Int) := complete x h
        simp at absent)
  rw [rejected]
  rfl

theorem empty_numerical_search_cannot_report_conflict_when_shape_exists :
    decideUpdate (circleSlice 0 4 5) [] false = .unresolved ∧
      (circleSlice 0 4 5).feasible 3 = true := by decide

/-! ## 駆動寸法の候補と利用者の承認 -/

/-- 元の側が決まっているときは反対側への切り替えを区別する。
    接する位置では解が合流し、変更前が接点なら両側を選べる。 -/
def preservesSide (before candidate : Int) : Bool :=
  before = 0 || (0 < before && 0 ≤ candidate) || (before < 0 && candidate ≤ 0)

/-- 基準線の端点順を両方の状態で逆にしても、維持と反転の区別は変わらない。 -/
theorem reversing_both_reference_directions (before candidate : Int) :
    preservesSide (-before) (-candidate) = preservesSide before candidate := by
  by_cases zero : before = 0
  · simp [preservesSide, zero]
  · by_cases positive : 0 < before
    · have negated : -before < 0 := by omega
      have notNegative : ¬ before < 0 := by omega
      have notPositive : ¬ 0 < -before := by omega
      have notZero : -before ≠ 0 := by omega
      have comparison : -candidate ≤ 0 ↔ 0 ≤ candidate := by omega
      simp [preservesSide, zero, positive, negated, notNegative, notPositive, notZero, comparison]
    · have negative : before < 0 := by omega
      have negated : 0 < -before := by omega
      have notNegative : ¬ -before < 0 := by omega
      have notZero : -before ≠ 0 := by omega
      have comparison : 0 ≤ -candidate ↔ candidate ≤ 0 := by omega
      simp [preservesSide, zero, positive, negative, negated, notNegative, notZero, comparison]

/-- 各状態の基準線に対する外積の符号で側を測る。 -/
def sideOfReference (a b point : Geometry.Point) : Int :=
  Geometry.cross ⟨b.x - a.x, b.y - a.y⟩ ⟨point.x - a.x, point.y - a.y⟩

theorem a_stationary_point_uses_the_moving_reference :
    preservesSide (sideOfReference ⟨1,-5⟩ ⟨1,5⟩ ⟨0,0⟩)
      (sideOfReference ⟨5,-5⟩ ⟨5,5⟩ ⟨0,0⟩) = true ∧
    preservesSide (sideOfReference ⟨1,-5⟩ ⟨1,5⟩ ⟨0,0⟩)
      (sideOfReference ⟨-5,-5⟩ ⟨-5,5⟩ ⟨0,0⟩) = false := by decide

inductive DimensionDecision (Shape : Type) where
  | accepted (shape : Shape)
  | needsApproval (shape : Shape)
  | invalidInput
  | conflict
  | unresolved
  deriving DecidableEq

/-- 探索を終えただけでは不存在の根拠にならない。通常候補または全解の不存在を
    報告する場合は、それぞれについて証明を要求する。 -/
inductive DimensionEvidence (problem : FiniteProblem Shape) (preserves : Shape → Bool) where
  | incomplete
  | noPreserving (proof : ∀ shape, problem.feasible shape = true → preserves shape = false)
  | impossible (proof : ∀ shape, problem.feasible shape = false)

def decideDimension (problem : FiniteProblem Shape) (preserves : Shape → Bool)
    (candidates : List Shape) (evidence : DimensionEvidence problem preserves) : DimensionDecision Shape :=
  if !problem.validInput then .invalidInput else
  let feasible := problem.validCandidates candidates
  match best problem.preference.rank (feasible.filter preserves) with
  | some shape => .accepted shape
  | none =>
    match evidence with
    | .incomplete => .unresolved
    | .impossible _ => .conflict
    | .noPreserving _ =>
      match best problem.preference.rank feasible with
      | some shape => .needsApproval shape
      | none => .unresolved

theorem incomplete_evidence_cannot_confirm_a_flip (problem : FiniteProblem Shape)
    (preserves : Shape → Bool) (candidates : List Shape) (shape : Shape) :
    decideDimension problem preserves candidates .incomplete ≠ .needsApproval shape := by
  cases input : problem.validInput
  · simp [decideDimension, input]
  · cases chosen : best problem.preference.rank ((problem.validCandidates candidates).filter preserves)
    <;> simp [decideDimension, input, chosen]

/-- 承認時は表示した候補を使う。拒否またはキャンセルは両方の履歴を維持する。 -/
def finishDimension (result : DimensionDecision Shape) (confirmed : Bool) (previous : History Shape) :
    History Shape :=
  match result with
  | .accepted shape => EditContract.applyOutcome (.accepted shape) previous
  | .needsApproval shape =>
    if confirmed then EditContract.applyOutcome (.accepted shape) previous else previous
  | _ => previous

theorem cancel_side_change_preserves_history (candidate : Shape) (previous : History Shape) :
    finishDimension (.needsApproval candidate) false previous = previous := rfl

private def signedChoice (before : Int) : FiniteProblem Int :=
  { circleSlice before 5 13 with
    feasible := fun x => x == 12 || x == -12 }

theorem partial_search_accepts_on_the_current_side :
    decideDimension (signedChoice 1) (preservesSide 1) [12] .incomplete = .accepted 12 := by decide

theorem opposite_candidate_without_a_proof_is_unresolved :
    decideDimension (signedChoice 1) (preservesSide 1) [-12] .incomplete = .unresolved := by decide

theorem symmetric_tie_uses_same_side_for_both_enumerations :
    decideDimension (signedChoice 0) (preservesSide 0) [-12, 12] .incomplete = .accepted 12 ∧
    decideDimension (signedChoice 0) (preservesSide 0) [12, -12] .incomplete = .accepted 12 := by decide

private def forcedOpposite : FiniteProblem Int :=
  { signedChoice 1 with feasible := fun x => x == -5 }

private theorem forced_opposite_has_no_same_side (x : Int)
    (valid : forcedOpposite.feasible x = true) : preservesSide 1 x = false := by
  simp [forcedOpposite] at valid
  subst x
  decide

theorem proved_side_change_requires_approval :
    decideDimension forcedOpposite (preservesSide 1) [-5]
      (.noPreserving forced_opposite_has_no_same_side) = .needsApproval (-5) := by decide

theorem proof_of_no_solution_reports_conflict :
    let problem : FiniteProblem Int := { signedChoice 1 with feasible := fun _ => false }
    decideDimension problem (preservesSide 1) [] (.impossible (fun _ => rfl)) = .conflict :=
  by decide

end KawaCAD.ShapeSelection
