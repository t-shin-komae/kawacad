import EditContract

namespace KawaCAD.DrivingEdits
open ShapeSelection

-- Exact cross-section of two circles with fixed centers at opposite points
-- of the horizontal axis. Once the abscissa is fixed by the two equations,
-- the admissible ordinates satisfy y² = rise². Coordinates use one grid.
def problem (previous rise : Int) : UpdateProblem Int :=
  ⟨decide (0 ≤ rise), fun y => decide (y*y = rise*rise), {
    anchorLoss := fun _ _ => 0
    movement := fun y => ((y-previous)*(y-previous)).natAbs
    stableKey := fun y => [if y < 0 then 1 else 0]
  }⟩

def candidates (rise : Int) : List Int := [rise, -rise]

theorem cross_section_has_no_other_solution (rise y : Int) (eq : y*y = rise*rise) :
    y = rise ∨ y = -rise := by
  have factored : (y-rise)*(y+rise) = 0 := by
    rw [Int.sub_mul, Int.mul_add, Int.mul_add, Int.mul_comm rise y]
    omega
  rcases Int.mul_eq_zero.mp factored with same | opposite
  · exact Or.inl (by omega)
  · exact Or.inr (by omega)

theorem cross_section_candidates_are_exhaustive (previous rise : Int) :
    (problem previous rise).covers (candidates rise) := by
  intro y feasible
  have eq : y*y = rise*rise := of_decide_eq_true feasible
  simpa [candidates] using cross_section_has_no_other_solution rise y eq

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
  simp [Preference.rank, problem] at last
  have sameSign : a < 0 ↔ b < 0 := by
    by_cases aNegative : a < 0 <;> by_cases bNegative : b < 0 <;>
      simp_all <;> omega
  rcases cross_section_has_no_other_solution rise a eqA with aEq | aEq <;>
    rcases cross_section_has_no_other_solution rise b eqB with bEq | bEq <;> omega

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
    exact ⟨rfl, cross_section_has_no_other_solution _ _ onAxis⟩
  · rintro ⟨rfl, rfl | rfl⟩ <;> decide

/-- Equal movement from a former tangency selects the nonnegative branch.
    A prior point off the axis stays on the nearer branch. -/
theorem nearest_branch_and_stable_tie :
    decideUpdate (problem 0 3) (candidates 3) true = .accept 3 ∧
    decideUpdate (problem 0 3) (candidates 3).reverse true = .accept 3 ∧
    decideUpdate (problem (-1) 3) (candidates 3) true = .accept (-3) ∧
    decideUpdate (problem 0 0) (candidates 0) true = .accept 0 := by decide

-- A feasible shape rules out conflict even if the search cannot establish
-- which branch would win the ranking.
theorem missing_branch_evidence_is_inconclusive :
    decideUpdate (problem 0 3) [-3] false = .inconclusive ∧
      ¬ EditContract.justifies True (fun y : Int => y*y = 3*3) .conflict :=
  ⟨rfl, EditContract.witness_rules_out_conflict _ _ 3 (by decide)⟩

end KawaCAD.DrivingEdits
