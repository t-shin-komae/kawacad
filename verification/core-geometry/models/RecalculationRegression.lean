import models.ShapeSelection
import models.RecalculationModel

/-!
# 旧再計算処理の回帰例

固定点の比較基準、対称な拘束の対象順、派生形状への間接依存に関する旧処理の反例を記録する。
具体的な反例を使い、現在の確定条件がこれらの挙動を許容しない理由を示す。
-/

namespace KawaCAD.RecalculationRegression

open Constraints Recalculation ShapeSelection
open EditSpecification (Node Snapshot Angles CanCommit)

private def fixedEndpointExample (baseline : Int) : Context Int where
  entity id := if id = "line" then some (.line (⟨0, 0⟩, ⟨20, 0⟩)) else none
  offsetLine := fun _ _ => none
  offsetCircle := fun _ => none
  parameter := fun _ => none
  fixedBefore target :=
    if target = .control "line" (.endpoint .finish) then some ⟨baseline, 0⟩ else none
  -- 固定点の成立判定では円弧座標を参照しないため、この例の三角関数には定数を与える。
  sinDegrees := fun _ => 0
  cosDegrees := fun _ => 1

-- #249 の修正前は候補の終点を固定点の比較基準にしたため、終点の移動を検出できなかった。
theorem fixed_endpoint_regression :
    let target := PointTarget.control "line" (.endpoint .finish)
    ¬ holds (fixedEndpointExample 10) (.fixed target) ∧
      holds (fixedEndpointExample 20) (.fixed target) := by
  simp [fixedEndpointExample, holds, has, pointAt, End.select]

private def fixedRadiusFillet : Derived Int :=
  ⟨"fillet", ["bottom", "right", "top", "left"], .fillet (.fixedMm 2) true⟩

-- #250 の修正前は派生要素がパラメーターを直接参照するかだけを調べたため、元図形を介した無効化を見落とす場合があった。
theorem indirect_fillet_regression :
    (3 : Int) ≤ 2 * 2 ∧ fixedRadiusFillet.references "width" = false ∧
      EditSpecification.preserveDerived
        (Edit.kind (.setParameterValue "width" (3 : Int) : Edit Int Unit)) = true ∧
      EditSpecification.preserveDerived
        (Edit.kind (.updateParameter "width" ⟨"width", (3 : Int), ""⟩ : Edit Int Unit)) = true := by
  decide

theorem direct_and_indirect_driving_edits_keep_the_same_derivations :
    let value : Length Int := .fixedMm 3
    let edits : List (Edit Int Unit) :=
      [.setParameterValue "width" 3,
       .updateParameter "width" ⟨"width", 3, ""⟩,
       .deleteParameter "width" 3,
       .setConstraintValue "width" (.length value),
       .updateConstraint "width" (.segmentLength "bottom" value)]
    edits.all (fun edit => EditSpecification.preserveDerived edit.kind) = true := by
  decide

-- A=(0,0)、B=(10,0) の入力で、距離拘束が対象順に依存していた処理を再現する。
-- この処理では第1対象の座標を維持する。
private def coreDistanceShape (reversed : Bool) : PointPair :=
  if reversed then ⟨-10,10⟩ else ⟨0,20⟩

theorem reversing_symmetric_distance_can_move_the_fixed_point_in_the_core_pass :
    (pairProblem ⟨0,10⟩ 20 false).feasible (coreDistanceShape false) = true ∧
      (pairProblem ⟨0,10⟩ 20 false).feasible (coreDistanceShape true) = false := by decide

private def noAngles : Angles Int := ⟨fun _ => 0, fun _ => 1, 3⟩

private def anchoredLine (finish : Int) : Snapshot Int where
  entities id := if id = "line" then some (.line (⟨0,0⟩, ⟨finish,0⟩)) else none
  derivedShapes := fun _ => none
  offsetEdgeIndex := fun _ _ => none
  attachments := []
  parameters := fun _ => none
  constraints id := if id = "anchor" then some (.fixed (.control "line" (.endpoint .finish))) else none
  derivations := fun _ => none

private def horizontalLine (finish : Int) : Snapshot Int :=
  { anchoredLine finish with
    constraints id := if id = "horizontal" then some (.horizontal (.line "line")) else none }

theorem solving_a_source_edit_cannot_add_or_drop_normal_entities :
    let before := horizontalLine 10
    let requested := horizontalLine 20
    let roots := fun node => node = Node.entity "line"
    let missing := { requested with entities := fun _ => none, constraints := fun _ => none }
    let added := { requested with
      entities := fun id => if id = "extra" then some (.point ⟨0,0⟩) else requested.entities id }
    ¬ CanCommit noAngles .source roots before requested missing ∧
      ¬ CanCommit noAngles .source roots before requested added := by
  dsimp only
  constructor
  · exact EditSpecification.changed_entity_membership_rejects _ _ _ _ _ _ "line" (by decide)
  · exact EditSpecification.changed_entity_membership_rejects _ _ _ _ _ _ "extra" (by decide)

/-- 同じ文書は確定条件を満たす。直後の反例と同じ固定拘束を使い、条件が充足できることも確認する。 -/
theorem valid_fixed_snapshot_is_admissible :
    let d := anchoredLine 10
    CanCommit noAngles .other (fun _ => False) d d d := by
  dsimp only
  refine ⟨?_, fun _ => rfl, ?_, ?_, ?_, rfl, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro id shape present
    by_cases h : id = "line" <;> simp [anchoredLine, h] at present
    subst shape
    change (⟨0,0⟩ : Point Int) ≠ ⟨10,0⟩
    decide
  · intro id target old _
    by_cases h : id = "anchor" <;> simp [anchoredLine, h] at old
    subst target
    exact ⟨⟨10,0⟩, rfl, rfl⟩
  · intros; rfl
  · intros; exact ⟨rfl, rfl⟩
  · intro _ _ present _
    exact present
  · intro _ _ present
    exact present
  · intro id rule present
    by_cases h : id = "anchor" <;> simp [anchoredLine, h] at present
    subst rule
    simp [EditSpecification.fixedBaseline, anchoredLine, h, Snapshot.context, holds, has, pointAt,
      End.select]
  · simp [anchoredLine]
  · simp [anchoredLine]
  · simp [anchoredLine]
  · simp [EditSpecification.derivationsResolve, anchoredLine]
  · simp [anchoredLine]
  · intro id cycle
    have empty : ∀ a b, ¬ EditSpecification.derivationDependency (anchoredLine 10) a b := by
      simp [EditSpecification.derivationDependency, anchoredLine]
    have noPath : ∀ a b, ¬ EditSpecification.Affects
        (EditSpecification.derivationDependency (anchoredLine 10)) a b := by
      intro a b path
      cases path with
      | direct step => exact empty _ _ step
      | next _ step => exact empty _ _ step
    exact noPath _ _ cycle
  · simp [anchoredLine]
  · simp [anchoredLine]

/-- 候補の座標だけを動かすと、編集前からある固定拘束によって拒否される。 -/
theorem changed_anchor_is_rejected_from_the_document_states :
    ¬ CanCommit noAngles .drivingDimension (fun n => n = .constraint "anchor")
      (anchoredLine 10) (anchoredLine 10) (anchoredLine 20) := by
  apply EditSpecification.moved_fixed_point_rejects
    noAngles .drivingDimension _ _ _ _ "anchor" (.control "line" (.endpoint .finish))
  · rfl
  · rfl
  · decide

end KawaCAD.RecalculationRegression
