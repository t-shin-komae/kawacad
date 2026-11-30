import ShapeSelection

/-!
# 旧再計算処理の回帰例

固定点の比較基準、対称な拘束の対象順、派生形状への間接依存に関する旧処理の反例を記録する。
具体的な反例を使い、現在の確定条件がこれらの挙動を許容しない理由を示す。
-/

namespace KawaCAD.RecalculationRegression

open Constraints Recalculation ShapeSelection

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
      EditSpecification.keepsRequiredDerivations
        (Edit.kind (.setParameterValue "width" (3 : Int) : Edit Int Unit)) true = false ∧
      EditSpecification.keepsRequiredDerivations
        (Edit.kind (.updateParameter "width" ⟨"width", (3 : Int), ""⟩ : Edit Int Unit)) true = false := by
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

end KawaCAD.RecalculationRegression
