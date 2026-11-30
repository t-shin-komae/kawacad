import Std

/-!
# 編集候補の確定条件

固定位置、影響範囲外の形状、拘束、参照、派生形状を編集前後で比較する。再計算と形状選択がこの条件を共有する。
判定に渡す事実は候補を評価して得る。候補の生成方法や、最優先の候補が見つかったかどうかは別途扱う。
-/

namespace KawaCAD.EditSpecification

/-- 駆動寸法とパラメーターの編集では、既存の派生要素を維持する。
    元図形の直接編集や明示削除では、維持できなくなった派生要素を、依存する参照とともに整理できる。 -/
inductive EditKind where
  | parameter | drivingDimension | source | deletion | other
  deriving DecidableEq

def preserveDerived : EditKind → Bool
  | .parameter | .drivingDimension => true
  | _ => false

def keepsRequiredDerivations (kind : EditKind) (invalidated : Bool) : Bool :=
  !preserveDerived kind || !invalidated

/-- 確定候補について評価した事実。固定位置の比較と参照切れの有無は、編集前の文書を基準に調べる。 -/
structure Effects where
  validGeometry : Bool
  fixedPointsPreserved : Bool
  unrelatedGeometryPreserved : Bool
  constraintsSatisfied : Bool
  newlyBrokenReferences : Bool
  invalidatedDerived : Bool
  deriving DecidableEq

/-- 必須条件をすべて満たす場合に限り候補を確定できる。派生要素を削除できる編集でも、削除による参照切れを残すことはできない。 -/
def canCommit (kind : EditKind) (effects : Effects) : Bool :=
  effects.validGeometry && effects.fixedPointsPreserved && effects.unrelatedGeometryPreserved &&
    effects.constraintsSatisfied && !effects.newlyBrokenReferences &&
    keepsRequiredDerivations kind effects.invalidatedDerived

theorem accepted_candidate_preserves_fixed_points_and_references (kind : EditKind)
    (effects : Effects) (accepted : canCommit kind effects = true) :
    effects.fixedPointsPreserved = true ∧ effects.newlyBrokenReferences = false := by
  simp only [canCommit, Bool.and_eq_true, Bool.not_eq_true'] at accepted
  exact ⟨accepted.1.1.1.1.2, accepted.1.2⟩

theorem required_derivation_invalidation_cannot_commit (kind : EditKind) (effects : Effects)
    (retains : preserveDerived kind = true)
    (invalidated : effects.invalidatedDerived = true) :
    canCommit kind effects = false := by
  simp [canCommit, keepsRequiredDerivations, retains, invalidated]

theorem source_edit_may_remove_a_derivation_after_cleaning_references :
    canCommit .source ⟨true, true, true, true, false, true⟩ = true ∧
    canCommit .source ⟨true, true, true, true, true, true⟩ = false := by decide

end KawaCAD.EditSpecification
