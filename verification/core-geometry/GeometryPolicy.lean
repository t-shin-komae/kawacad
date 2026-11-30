import DrivingEdits
import ReferenceEdits

namespace KawaCAD.GeometryPolicy

/-- An edit either retains every existing derivation or explicitly takes
    responsibility for deleting its dependent closure. -/
inductive DerivedPolicy where
  | retain | cascade

def policy (kind : EditContract.EditKind) : DerivedPolicy :=
  if EditContract.preserveDerived kind then .retain else .cascade

def mayCommit (kind : EditContract.EditKind) (keepsDerived hasDangling : Bool) : Bool :=
  !hasDangling && (match policy kind with | .retain => keepsDerived | .cascade => true)

theorem no_edit_may_commit_with_dangling_references (kind : EditContract.EditKind) (kept : Bool) :
    mayCommit kind kept true = false := rfl

theorem driving_edits_keep_every_derivation (kept : Bool) :
    mayCommit .parameter kept false = kept ∧ mayCommit .drivingDimension kept false = kept :=
  ⟨rfl, rfl⟩

/-- Fixed references belong to the pre-edit state. A candidate must be
    admissible there, even if it would be fixed relative to its own state. -/
theorem a_moved_anchor_cannot_be_accepted {before after : Geometry.Point}
    (moved : before ≠ after) (valid : Prop) :
    ¬ EditContract.justifies valid (fun p => p = before) (.accepted after) :=
  fun accepted => moved accepted.2.symm

/-- Repeated equalities inside a logical point add no independent equation. -/
theorem redundant_coincidence_preserves_solutions {a b c : Geometry.Point} :
    (a = b ∧ b = c ∧ a = c) ↔ (a = b ∧ b = c) :=
  ⟨fun h => ⟨h.1, h.2.1⟩, fun h => ⟨h.1, h.2, h.1.trans h.2⟩⟩

-- Uniformly scaled coordinates include every rational point. At external
-- tangency, subtracting the two circle equations gives the unique ordinate.
theorem fixed_distance_tangency_is_unique (x y scale : Int) (positive : 0 < scale)
    (first : x*x + y*y = (3*scale)*(3*scale))
    (second : x*x + (y-8*scale)*(y-8*scale) = (5*scale)*(5*scale)) :
    x = 0 ∧ y = 3*scale := by
  have difference : scale * (y - 3*scale) = 0 := by
    simp only [Int.sub_mul, Int.mul_sub, Int.mul_assoc, Int.mul_left_comm,
      Int.mul_comm] at first second ⊢
    simp only [← Int.mul_assoc] at first second ⊢
    omega
  have ordinate : y = 3*scale := by
    rcases Int.mul_eq_zero.mp difference with zero | same <;> omega
  rw [ordinate] at first
  have square : x*x = 0 := by omega
  exact ⟨(Int.mul_eq_zero.mp square).elim id id, ordinate⟩

/-- When the radial projection lies outside a finite circular arc, compare
    both endpoints. Distance is squared and ties stay at the start. -/
def nearestEndpoint (startDistanceSquared endDistanceSquared : Int) : Bool :=
  decide (endDistanceSquared < startDistanceSquared)

theorem endpoint_choice_is_nearest (start finish : Int) :
    (if nearestEndpoint start finish then finish else start) ≤ start ∧
      (if nearestEndpoint start finish then finish else start) ≤ finish := by
  by_cases h : finish < start <;> simp [nearestEndpoint, h] <;> omega

theorem endpoint_tie_keeps_start (distance : Int) :
    nearestEndpoint distance distance = false := by simp [nearestEndpoint]

end KawaCAD.GeometryPolicy
