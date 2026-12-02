import spec.EditContract

/-!
# 複数の成立形状から選ぶ条件

ここでは、入力の妥当性、形状の成立条件、候補間の優先関係だけを定める。
候補の列挙、順位の表現、探索を終えたかどうかの判定方法はモデル側に置く。
-/

namespace KawaCAD.ShapeSelection

open KawaCAD.EditContract (Outcome)

/-- どの形状が許容され、どの候補を優先するかを表す抽象的な編集問題。 -/
structure UpdateProblem (Shape : Type) where
  validInput : Prop
  feasible : Shape → Prop
  atLeastAsPreferred : Shape → Shape → Prop

/-- 受理された形状は成立し、ほかの成立形状より優先される。
    競合は成立形状がない場合に限り、未解決は入力が有効なら探索方法を問わず許される。 -/
def UpdateProblem.satisfies (problem : UpdateProblem Shape) (result : Outcome Shape) : Prop :=
  EditContract.justifies problem.validInput problem.feasible result ∧
    match result with
    | .accepted shape => ∀ other, problem.feasible other →
        problem.atLeastAsPreferred shape other
    | _ => True

theorem accepted_result_is_feasible (problem : UpdateProblem Shape) (shape : Shape)
    (valid : problem.satisfies (.accepted shape)) :
    problem.validInput ∧ problem.feasible shape := by
  exact ⟨valid.1.1, valid.1.2⟩

theorem accepted_result_is_maximal (problem : UpdateProblem Shape) (shape : Shape)
    (valid : problem.satisfies (.accepted shape)) (other : Shape)
    (feasible : problem.feasible other) :
    problem.atLeastAsPreferred shape other :=
  valid.2 other feasible

theorem conflict_has_no_feasible_result (problem : UpdateProblem Shape)
    (valid : problem.satisfies (.conflict : Outcome Shape)) :
    problem.validInput ∧ ¬ ∃ shape, problem.feasible shape :=
  valid.1

end KawaCAD.ShapeSelection
