import Recalculation

namespace KawaCAD.FurtherFindings
open KawaCAD.Constraints
open KawaCAD.Recalculation (remainingDegrees)

def liveStitchTargets (live : List Id) (targets : List Id) : Prop :=
  ∀ target ∈ targets, target ∈ live

def removeStitchTargets (live targets : List Id) : List Id :=
  targets.filter live.contains

theorem pruning_stitch_targets_keeps_all_remaining_references_live (live targets : List Id) :
    liveStitchTargets live (removeStitchTargets live targets) := by
  intro target member
  simpa using (List.mem_filter.mp member).2

theorem inward_offset_pruned_after_radius_edit_leaves_stale_stitch_target :
    (0 : Int) < 5 - 3 ∧ (2 : Int) - 3 ≤ 0 ∧
    liveStitchTargets ["base", "offset"] ["offset"] ∧
    ¬ liveStitchTargets ["base"] ["offset"] := by
  simp [liveStitchTargets]

def cycleRules : List (Constraint Int) :=
  [.coincident (.entity "a") (.entity "b"), .coincident (.entity "b") (.entity "c"),
    .coincident (.entity "c") (.entity "d"), .coincident (.entity "d") (.entity "a")]

def cycleContext (x y : Int) : Context Int where
  entity := fun id => if ["a", "b", "c", "d"].contains id then some (.point ⟨x,y⟩) else none
  offsetLine := fun _ _ => none
  offsetCircle := fun _ => none
  parameter := fun _ => none
  fixedBefore := fun _ => none
  sinDegrees := fun _ => 0
  cosDegrees := fun _ => 1

theorem coincident_cycle_can_translate_in_both_coordinates (x y : Int) :
    allSatisfied (cycleContext x y) cycleRules := by
  simp [allSatisfied, cycleRules, cycleContext, holds, has, pointAt]

theorem summing_cycle_reductions_counts_the_same_freedom_twice :
    remainingDegrees (cycleContext 0 0).entity
      (List.replicate 4 (.point ⟨0,0⟩ : Entity Int)) cycleRules = 0 := by
  decide

end KawaCAD.FurtherFindings
