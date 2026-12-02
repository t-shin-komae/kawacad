import spec.GeometryPolicy
import models.DegreesOfFreedom

/-!
# 派生参照と一致拘束の回帰例

円形オフセットの無効化で縫い始め点の参照が残る例と、一致拘束を辺ごとに数えると自由度を過小評価する例を扱う。
ここで比較するのは旧処理で起きた問題と、それを判定できる幾何条件である。
-/

namespace KawaCAD.FurtherFindings
open KawaCAD.Constraints
open KawaCAD.GeometryPolicy (logicalPointDegrees)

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

/-- 閉路上の各点へ同じ変位を加えると、どの一致拘束も成立したままになる。固定点のない論理点には縦横の移動が残る。 -/
theorem coincident_cycle_can_translate_in_both_coordinates (x y : Int) :
    allSatisfied (cycleContext x y) cycleRules := by
  simp [allSatisfied, cycleRules, cycleContext, holds, has, pointAt]

theorem summing_cycle_reductions_counts_the_same_freedom_twice :
    KawaCAD.DegreesOfFreedom.naiveRemainingDegrees (cycleContext 0 0).entity
      (List.replicate 4 (.point ⟨0,0⟩ : Entity Int)) cycleRules = 0 := by
  decide

theorem closed_coincidence_chain_retains_two_translation_degrees (x y : Int) :
    logicalPointDegrees false = 2 ∧
      allSatisfied (cycleContext x y) cycleRules :=
  ⟨rfl, coincident_cycle_can_translate_in_both_coordinates x y⟩

end KawaCAD.FurtherFindings
