import spec.Recalculation

/-!
# 解の証拠と編集結果の関係

成立候補、不存在の証明、探索が不完全な場合を区別し、それぞれが正当化する編集結果を定める。
形状選択などの操作で得た結果を、プレビューと履歴の確定で同じように扱う。
-/

namespace KawaCAD.EditContract
open KawaCAD.Recalculation (History commit undo redo)

inductive Outcome (D : Type) where
  | accepted (next : D)
  | invalidInput
  | conflict
  | unresolved
  deriving DecidableEq, Repr

/-- 成立した候補にだけ変換を適用する。拒否理由と未解決の区別は文書へ変換するときも維持する。 -/
def Outcome.map (f : D → E) : Outcome D → Outcome E
  | .accepted next => .accepted (f next)
  | .invalidInput => .invalidInput
  | .conflict => .conflict
  | .unresolved => .unresolved

/-- 競合と判定するには、許容される形状が存在しないことを示す必要がある。
    候補を見つけられず、不存在の根拠も得られなかった場合は未解決として扱う。 -/
def justifies (validInput : Prop) (admissible : D → Prop) : Outcome D → Prop
  | .accepted candidate => validInput ∧ admissible candidate
  | .invalidInput => ¬ validInput
  | .conflict => validInput ∧ ¬ ∃ candidate, admissible candidate
  | .unresolved => validInput

theorem witness_rules_out_conflict (valid : Prop) (admitted : D → Prop)
    (candidate : D) (satisfies : admitted candidate) :
    ¬ justifies valid admitted .conflict := fun proof => proof.2 ⟨candidate, satisfies⟩

/-- 解の発見と不存在の判定には、検証できる根拠を要求する。探索の継続やねらいどおりの解の選択が必要な場合は、不完全として扱える。 -/
inductive SearchEvidence (admitted : D → Prop) where
  | witness (candidate : D) (satisfies : admitted candidate)
  | impossible (certificate : ¬ ∃ candidate, admitted candidate)
  | incomplete

def classifyEdit (validInput : Bool) {admitted : D → Prop}
    (evidence : SearchEvidence admitted) : Outcome D :=
  if !validInput then .invalidInput else
    match evidence with
    | .witness candidate _ => .accepted candidate
    | .impossible _ => .conflict
    | .incomplete => .unresolved

theorem evidence_bearing_classification_is_sound {admitted : D → Prop} (input : Bool)
    (evidence : SearchEvidence admitted) :
    justifies (input = true) admitted (classifyEdit input evidence) := by
  cases input <;> cases evidence <;> simp [classifyEdit, justifies, *]

theorem incomplete_search_does_not_report_conflict (admitted : D → Prop) :
    classifyEdit true (SearchEvidence.incomplete (admitted := admitted)) =
      Outcome.unresolved := rfl

/-- プレビューと確定は同じ判定から候補を得る。Undo 履歴に候補を反映するのは確定時だけとする。 -/
def preview (outcome : Outcome D) : Option D :=
  match outcome with | .accepted next => some next | _ => none

/-- 成功時だけ候補を履歴に積む。拒否や未解決では、現在の文書に加えて Undo と Redo の両方を維持する。 -/
def applyOutcome (outcome : Outcome D) (before : History D) : History D :=
  match preview outcome with
  | some next => commit (.ok next : Except Unit D) before
  | none => before

theorem preview_and_commit_share_the_candidate (outcome : Outcome D) (before : History D)
    (candidate : D) (proposed : preview outcome = some candidate) :
    (applyOutcome outcome before).current = candidate := by
  simp [applyOutcome, proposed, commit]

theorem no_preview_candidate_preserves_full_history (outcome : Outcome D) (before : History D)
    (rejected : preview outcome = none) : applyOutcome outcome before = before := by
  simp [applyOutcome, rejected]

theorem one_committed_edit_round_trips_through_undo_redo (candidate : D) (before : History D) :
    (undo (applyOutcome (.accepted candidate) before)).bind redo =
      some (applyOutcome (.accepted candidate) before) := rfl

end KawaCAD.EditContract
