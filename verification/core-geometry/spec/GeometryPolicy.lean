import spec.EditContract
import spec.Geometry

/-!
# 幾何編集で維持する性質の証明

固定点を比較する時点、一致拘束の閉路、固定距離が外接する場合の解、円弧の最近端点を検証する。
編集全体の確定条件は EditSpecification.lean に定義する。
-/

namespace KawaCAD.GeometryPolicy

/-- 固定位置の比較基準は編集前の状態にある。
    候補自身の座標を基準にすれば固定と判定できる場合でも、元の固定位置が動いた候補は受理できない。 -/
theorem a_moved_anchor_cannot_be_accepted {before after : Geometry.Point}
    (moved : before ≠ after) (valid : Prop) :
    ¬ EditContract.justifies valid (fun p => p = before) (.accepted after) :=
  fun accepted => moved accepted.2.symm

/-- 同じ論理点を表す一致拘束では、既存の等式から導ける等式を追加しても解の集合は変わらない。 -/
theorem redundant_coincidence_preserves_solutions {a b c : Geometry.Point} :
    (a = b ∧ b = c ∧ a = c) ↔ (a = b ∧ b = c) :=
  ⟨fun h => ⟨h.1, h.2.1⟩, fun h => ⟨h.1, h.2, h.1.trans h.2⟩⟩

/-- 平面上の一致点群は、固定点がなければ一つの論理点として縦横に動ける。 -/
def logicalPointDegrees (fixed : Bool) : Nat := if fixed then 0 else 2

-- 座標に共通の倍率を掛けることで、任意の有理座標を整数で表せる。
-- 外接する2円の式を引き算すると、交点の縦座標が一意に定まる。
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

/-- 半径方向の射影が有限の円弧から外れた場合は、両端点までの距離の二乗を比べる。
    同じ距離なら始点を選ぶ。 -/
def nearestEndpoint (startDistanceSquared endDistanceSquared : Int) : Bool :=
  decide (endDistanceSquared < startDistanceSquared)

theorem endpoint_choice_is_nearest (start finish : Int) :
    (if nearestEndpoint start finish then finish else start) ≤ start ∧
      (if nearestEndpoint start finish then finish else start) ≤ finish := by
  by_cases h : finish < start <;> simp [nearestEndpoint, h] <;> omega

theorem endpoint_tie_keeps_start (distance : Int) :
    nearestEndpoint distance distance = false := by simp [nearestEndpoint]

end KawaCAD.GeometryPolicy
