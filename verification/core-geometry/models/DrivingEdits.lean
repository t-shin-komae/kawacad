import models.ShapeSelection

/-!
# 固定中心を持つ2円の駆動編集

円周条件を満たす候補を整数座標上で列挙し、以前の位置からの移動量と安定キーで分岐を選ぶ。
非負側を優先するキーはこの例で指定したもので、一般の編集に対して上側を要求する規則ではない。
-/

namespace KawaCAD.DrivingEdits
open ShapeSelection

-- 水平軸上の左右対称な位置に中心を固定した2円の断面を考える。
-- 2つの円周条件から横座標を消去すると、同じ整数格子上の縦座標は y² = rise² を満たす。
def problem (previous rise : Int) : FiniteProblem Int :=
  ⟨decide (0 ≤ rise), fun y => decide (y*y = rise*rise), {
    anchorLoss := fun _ _ => 0
    movement := fun y => ((y-previous)*(y-previous)).natAbs
    stableKey := fun y => [if y < 0 then 1 else 0]
  }⟩

def candidates (rise : Int) : List Int := [rise, -rise]

theorem cross_section_candidates_are_exhaustive (previous rise : Int) :
    (problem previous rise).covers (candidates rise) := by
  intro y feasible
  have eq : y*y = rise*rise := of_decide_eq_true feasible
  simpa [candidates] using Geometry.equal_squares_give_two_branches y rise eq

theorem cross_section_selection_matches_spec (previous rise : Int) :
    (problem previous rise).obeys (decideUpdate (problem previous rise) (candidates rise) true) :=
  exhaustive_decision_obeys_specification _ _ (cross_section_candidates_are_exhaustive previous rise)

theorem cross_section_selection_is_independent_of_candidate_order (previous rise : Int)
    {first second : List Int} (same : first.Perm second) :
    decideUpdate (problem previous rise) first true =
      decideUpdate (problem previous rise) second true := by
  apply update_independent_of_candidate_order _ same
  intro a b aOk bOk equal
  have eqA : a*a = rise*rise := of_decide_eq_true aOk
  have eqB : b*b = rise*rise := of_decide_eq_true bOk
  have last := congrArg List.getLast? equal
  simp [FinitePreference.rank, problem] at last
  have sameSign : a < 0 ↔ b < 0 := by
    by_cases aNegative : a < 0 <;> by_cases bNegative : b < 0 <;>
      simp_all <;> omega
  rcases Geometry.equal_squares_give_two_branches a rise eqA with aEq | aEq <;>
    rcases Geometry.equal_squares_give_two_branches b rise eqB with bEq | bEq <;> omega

theorem circles_at_fixed_centers_have_exactly_two_branches (x y : Int) :
    ((x+4)*(x+4) + y*y = 25 ∧ (x-4)*(x-4) + y*y = 25) ↔
      x = 0 ∧ (y = 3 ∨ y = -3) := by
  constructor
  · rintro ⟨left, right⟩
    have axis : x = 0 := by
      simp only [Int.add_mul, Int.sub_mul, Int.mul_add, Int.mul_sub] at left right
      omega
    subst x
    have onAxis : y*y = (3 : Int)*3 := by omega
    exact ⟨rfl, Geometry.equal_squares_give_two_branches _ _ onAxis⟩
  · rintro ⟨rfl, rfl | rfl⟩ <;> decide

/-- この例では、接点から等距離の2候補には非負側を選ぶ安定キーを与える。
    変更前の点が軸から外れていれば、移動量が小さい側を選ぶ。 -/
theorem nearest_branch_and_stable_tie :
    decideUpdate (problem 0 3) (candidates 3) true = .accepted 3 ∧
    decideUpdate (problem 0 3) (candidates 3).reverse true = .accepted 3 ∧
    decideUpdate (problem (-1) 3) (candidates 3) true = .accepted (-3) ∧
    decideUpdate (problem 0 0) (candidates 0) true = .accepted 0 := by decide

-- 優先順位が最も高い候補を見つけたか分からなくても、許容される形状が1つあれば競合とは判定できない。
theorem missing_branch_evidence_is_inconclusive :
    decideUpdate (problem 0 3) [-3] false = .unresolved ∧
      ¬ EditContract.justifies True (fun y : Int => y*y = 3*3) .conflict :=
  ⟨rfl, EditContract.witness_rules_out_conflict _ _ 3 (by decide)⟩

/-- 固定点の間隔は 8 mm。2 mm と 5 mm の円に共通点はない。 -/
theorem impossible_distances_have_no_candidate (x y : Rat) :
    ¬ (x*x + y*y = 4 ∧ x*x + (y-8)*(y-8) = 25) := by
  rintro ⟨first, second⟩
  have yEq : y = 43/16 := by grind
  have square := Rat.mul_nonneg (a := x) (b := x)
  have nonnegative : 0 ≤ x*x := by
    by_cases sign : 0 ≤ x
    · exact square sign sign
    · have nonpos : 0 ≤ -x := by grind
      have product := Rat.mul_nonneg nonpos nonpos
      grind
  have tooFar : (4 : Rat) < y*y := by rw [yEq]; native_decide
  grind

/-- 固定された直線 x = 0 と点 (-2, 0) から指定距離を保つ反対側の候補。 -/
theorem unproven_side_change_has_an_opposite_candidate :
    let candidate : Geometry.Point := ⟨-5, 0⟩
    candidate.x < 0 ∧ candidate.x * candidate.x = 5*5 ∧
      Geometry.squaredDistance candidate ⟨-2,0⟩ = 3*3 := by decide

end KawaCAD.DrivingEdits
