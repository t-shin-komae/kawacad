import spec.Constraints
import spec.EditSpecification

/-!
# 依存関係、拘束状態、編集履歴

依存関係の性質、拘束状態の意味、Undo・Redo の観測可能な振る舞いを記述する。
個別コマンドの適用順、探索上限、参照解決の手順は`models/`に置く。
-/

namespace KawaCAD.Recalculation
open KawaCAD.Constraints

open KawaCAD.EditSpecification (Node Affects Snapshot GeometryState Angles CanCommit DerivedKind)

theorem topological_order_prevents_dependency_cycle {edge : Node → Node → Prop}
    (rank : Node → Nat) (ordered : ∀ a b, edge a b → rank a < rank b)
    {a b : Node} (path : Affects edge a b) : rank a < rank b := by
  induction path with
  | direct h => exact ordered _ _ h
  | next _ h earlier => exact Nat.lt_trans earlier (ordered _ _ h)

-- 派生オフセットを参照する点の拘束は、派生要素から図形への依存を加える。
-- 元図形から派生要素への依存と合わせて閉路になるなら、この拘束は追加できない。
def noOffsetFeedback (edge : Node → Node → Prop) (pointOwner offset : Id) : Prop :=
  ¬ Affects edge (.entity pointOwner) (.derived offset)

theorem feeding_a_point_back_into_its_own_offset_creates_cycle (edge : Node → Node → Prop)
    (pointOwner offset : Id)
    (source : Affects edge (.entity pointOwner) (.derived offset))
    (follows : edge (.derived offset) (.entity pointOwner)) :
    Affects edge (.entity pointOwner) (.entity pointOwner) :=
  .next source follows

/-- 点対象どうしの直接の一致関係について、反射・対称・推移で閉じた同値関係を表す。 -/
/-! 一致拘束で結ばれた点の同値閉包。推移的につながる対象は、
鎖の長さや辺の向きにかかわらず同じ位置を表す。 -/
inductive Coincident : (PointTarget → PointTarget → Prop) → PointTarget → PointTarget → Prop where
  | edge : links a b → Coincident links a b
  | refl : Coincident links a a
  | symm : Coincident links a b → Coincident links b a
  | trans : Coincident links a b → Coincident links b c → Coincident links a c

theorem coincident_group_has_one_position {links : PointTarget → PointTarget → Prop}
    (position : PointTarget → G) (direct : ∀ a b, links a b → position a = position b)
    {a b : PointTarget} (connected : Coincident links a b) : position a = position b := by
  induction connected with
  | edge link => exact direct _ _ link
  | refl => rfl
  | symm _ equal => exact equal.symm
  | trans _ _ first second => exact first.trans second

theorem distinct_anchors_in_one_coincident_group_conflict {links : PointTarget → PointTarget → Prop}
    (position : PointTarget → G) (direct : ∀ a b, links a b → position a = position b)
    {a b : PointTarget} (connected : Coincident links a b)
    (expectedA expectedB : G) (distinct : expectedA ≠ expectedB) :
    ¬ (position a = expectedA ∧ position b = expectedB) := by
  rintro ⟨aFixed, bFixed⟩
  exact distinct (aFixed.symm.trans ((coincident_group_has_one_position position direct connected).trans bFixed))

theorem paired_axis_distance_cannot_exceed_total (axis other total : Nat)
    (components : axis * axis + other * other = total * total) : axis ≤ total := by
  by_cases h : axis ≤ total
  · exact h
  have beyond : total < axis := by omega
  have lt := Nat.mul_lt_mul_of_pos_right beyond (by omega : 0 < axis)
  have le := Nat.mul_le_mul_left total (Nat.le_of_lt beyond)
  omega

/-! 拘束状態の観測カテゴリ。未評価、残自由度、冗長、矛盾を区別する。 -/
inductive Status where
  | unknown | underConstrained | fullyConstrained | overConstrained | conflicting
  deriving DecidableEq, Repr

def classify (evaluated satisfied redundant : Bool) (remaining : Nat) : Status :=
  if !evaluated then .unknown
  else if !satisfied then .conflicting
  else if redundant then .overConstrained
  else if remaining = 0 then .fullyConstrained
  else .underConstrained

def Status.atLeastAsSevere : Status → Status → Prop
  | .unknown, .unknown => True
  | .fullyConstrained, .unknown | .fullyConstrained, .fullyConstrained => True
  | .underConstrained, .unknown | .underConstrained, .fullyConstrained
  | .underConstrained, .underConstrained => True
  | .overConstrained, .unknown | .overConstrained, .fullyConstrained
  | .overConstrained, .underConstrained | .overConstrained, .overConstrained => True
  | .conflicting, _ => True
  | _, _ => False

/-- 状態の集約結果は入力に含まれ、ほかの状態より重要度が低くならない。 -/
/-! 集約状態は入力のいずれかであり、入力中の各状態以上の重要度を持つ。
空の入力だけは未評価とする。 -/
def aggregateSatisfies (states : List Status) (result : Status) : Prop :=
  match states with
  | [] => result = .unknown
  | _ => result ∈ states ∧ ∀ status, status ∈ states → result.atLeastAsSevere status

theorem conflict_takes_priority_over_redundancy (remaining : Nat) :
    classify true false true remaining = .conflicting := rfl

theorem aggregate_spec_with_conflict_is_conflicting (states : List Status) (result : Status)
    (satisfies : aggregateSatisfies states result)
    (hasConflict : .conflicting ∈ states) : result = .conflicting := by
  cases states with
  | nil => simp at hasConflict
  | cons head tail =>
      have severity := satisfies.2 .conflicting hasConflict
      cases result <;> simp [Status.atLeastAsSevere] at severity ⊢

/-- 現在の文書と Undo・Redo の両方の履歴を保持する。新しい確定操作だけが現在の文書を Undo 履歴へ移し、Redo 履歴を空にする。 -/
structure History (D : Type) where
  current : D
  undo : List D := []
  redo : List D := []

def commit {Error : Type} (candidate : Except Error D) (old : History D) : History D :=
  match candidate with
  | .error _ => old
  | .ok next => ⟨next, old.current :: old.undo, []⟩

def undo (state : History D) : Option (History D) :=
  match state.undo with
  | [] => none
  | old :: remaining => some ⟨old, remaining, state.current :: state.redo⟩

def redo (state : History D) : Option (History D) :=
  match state.redo with
  | [] => none
  | next :: remaining => some ⟨next, state.current :: state.undo, remaining⟩

theorem rejected_command_preserves_document_and_both_stacks {Error : Type}
    (old : History D) (error : Error) :
    commit (.error error) old = old := rfl

theorem successful_command_is_one_undo_step (old : History D) (next : D) :
    undo (commit (.ok next : Except Unit D) old) = some ⟨old.current, old.undo, [next]⟩ := rfl

theorem redo_after_undo_restores_the_committed_state (old : History D) (next : D) :
    (undo (commit (.ok next : Except Unit D) old)).bind redo =
      some (commit (.ok next : Except Unit D) old) := rfl

end KawaCAD.Recalculation
