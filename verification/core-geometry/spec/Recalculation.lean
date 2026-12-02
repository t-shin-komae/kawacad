import spec.Constraints
import spec.EditSpecification

/-!
# 依存関係、再計算、編集履歴

依存関係の追跡、派生要素の解決、編集候補の準備と検証、Undo・Redo を扱う。
候補の探索方法は外部から受け取り、確定時には EditSpecification.lean の条件で編集前後を比較する。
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

def initialDegrees : Entity S → Nat
  | .point _ => 2
  | .line _ | .centerLine _ => 4
  | .circle _ => 3
  | .arc .. => 5
  | .bezier .. => 8

def arcEndpoint (entities : Id → Option (Entity S)) : PointTarget → Bool
  | .control id (.endpoint _) =>
      match entities id with
      | some (.arc ..) => true
      | _ => false
  | _ => false

-- 参照解決済みで成立している拘束に、種別ごとの自由度の減少量を割り当てる。
-- 単純に合計すると一致拘束の閉路を重複計上する例は FurtherFindings.lean で扱う。
-- ヤコビ行列のランクに基づく一次の自由度は DegreesOfFreedom.lean で扱う。
def reduction (entities : Id → Option (Entity S)) : Constraint S → Nat
  | .fixed t => if arcEndpoint entities t then 1 else 2
  | .coincident a b => if arcEndpoint entities a || arcEndpoint entities b then 1 else 2
  | .symmetric .. | .midpoint .. => 2
  | .smoothJoin .. => 3
  | .regularPolygon sides => 4 * (sides.length - 1)
  | .horizontal .. | .vertical .. | .parallel .. | .perpendicular .. | .tangent ..
  | .distance .. | .horizontalDistance .. | .verticalDistance .. | .pointLineDistance ..
  | .lineLineDistance .. | .pointOnLine .. | .pointOnCircle .. | .segmentLength ..
  | .angle .. | .diameter .. | .radius .. | .equalSegmentLength .. => 1

def remainingDegrees (entities : Id → Option (Entity S)) (component : List (Entity S))
    (satisfied : List (Constraint S)) : Nat :=
  (component.map initialDegrees).sum - (satisfied.map (reduction entities)).sum

theorem component_remaining_degrees_are_bounded (entities : Id → Option (Entity S))
    (component : List (Entity S)) (rules : List (Constraint S)) :
    remainingDegrees entities component rules ≤ (component.map initialDegrees).sum := by
  exact Nat.sub_le _ _

theorem fixed_horizontal_dimensioned_line_has_no_remaining_degrees :
    let line : Entity Int := .line (⟨0, 0⟩, ⟨10, 0⟩)
    let entities := fun (_ : Id) => some line
    remainingDegrees entities [line] [
      .fixed (.control "line" (.endpoint .start)),
      .horizontal (.line "line"),
      .segmentLength "line" (.fixedMm 10)] = 0 := by
  decide

structure Derived (S : Type) where
  id : Id
  sources : List Id
  kind : DerivedKind S

def Derived.dimension (item : Derived S) : Length S := item.kind.dimension

def Derived.freeze (id : Id) (replacement : S) (item : Derived S) : Derived S :=
  { item with kind :=
    match item.kind with
    | .offset distance direction ids => .offset (distance.freeze id replacement) direction ids
    | .fillet radius closed => .fillet (radius.freeze id replacement) closed }

theorem freeze_preserves_derived_dimension (parameters : Id → Option S) (id : Id)
    (current : S) (found : parameters id = some current) (item : Derived S) :
    ((item.freeze id current).dimension).resolve (withoutParameter parameters id) =
      item.dimension.resolve parameters := by
  cases item with
  | mk itemId sources kind =>
    cases kind <;>
      simp [Derived.freeze, Derived.dimension, DerivedKind.dimension,
        freeze_preserves_resolved_length parameters id current found]

def Derived.references (item : Derived S) (id : Id) : Bool :=
  match item.dimension with
  | .parameter key => key == id
  | .fixedMm _ => false

inductive Failure where
  | invalidInput | missingReference | cycle | geometry | invalidCandidate | conflict | didNotConverge
  deriving DecidableEq, Repr

-- 元要素は通常図形の場合と別の派生要素の場合がある。
-- 個々のオフセットやフィレットの形状と寸法は、外部から与えた形状生成関数で検証する。
def resolveDerived [LT S] [OfNat S 0] [DecidableRel (fun a b : S => a < b)]
    (base : Id → Option G) (findDerived : Id → Option (Derived S))
    (parameters : Id → Option S)
    (generate : Derived S → S → List (List G) → Except Failure (List G)) :
    Nat → List Id → Id → Except Failure (List G)
  | 0, _, _ => .error .didNotConverge
  | fuel + 1, active, id => do
      if active.contains id then throw .cycle
      if let some entity := base id then return [entity]
      let some item := findDerived id | throw .missingReference
      let some mm := item.dimension.resolve parameters | throw .missingReference
      if ¬ 0 < mm then throw .invalidInput
      let sources ← item.sources.mapM (resolveDerived base findDerived parameters generate fuel (id :: active))
      generate item mm sources

theorem recursive_resolution_rejects_active_id
    (base : Id → Option G) (derived : Id → Option (Derived Int))
    (parameters : Id → Option Int)
    (generate : Derived Int → Int → List (List G) → Except Failure (List G))
    (fuel : Nat) (active : List Id) (id : Id) (cycle : id ∈ active) :
    resolveDerived base derived parameters generate (fuel + 1) active id = .error .cycle := by
  simp [resolveDerived, cycle] <;> rfl

theorem paired_axis_distance_cannot_exceed_total (axis other total : Nat)
    (components : axis * axis + other * other = total * total) : axis ≤ total := by
  by_cases h : axis ≤ total
  · exact h
  have beyond : total < axis := by omega
  have lt := Nat.mul_lt_mul_of_pos_right beyond (by omega : 0 < axis)
  have le := Nat.mul_le_mul_left total (Nat.le_of_lt beyond)
  omega

inductive Status where
  | unknown | underConstrained | fullyConstrained | overConstrained | conflicting
  deriving DecidableEq, Repr

def classify (evaluated satisfied redundant : Bool) (remaining : Nat) : Status :=
  if !evaluated then .unknown
  else if !satisfied then .conflicting
  else if redundant then .overConstrained
  else if remaining = 0 then .fullyConstrained
  else .underConstrained

def Status.priority : Status → Nat
  | .unknown => 0
  | .fullyConstrained => 1
  | .underConstrained => 2
  | .overConstrained => 3
  | .conflicting => 4

def aggregate : List Status → Status
  | [] => .unknown
  | status :: more =>
      let rest := aggregate more
      if rest.priority ≤ status.priority then status else rest

theorem conflict_takes_priority_over_redundancy (remaining : Nat) :
    classify true false true remaining = .conflicting := rfl

theorem aggregate_preserves_conflict (states : List Status) (member : .conflicting ∈ states) :
    aggregate states = .conflicting := by
  induction states with
  | nil => simp at member
  | cons status tail ih =>
    rcases List.mem_cons.mp member with same | occurs
    · subst status
      cases h : aggregate tail <;> simp [aggregate, h, Status.priority]
    · rw [aggregate, ih occurs]
      cases status <;> simp [Status.priority]

abbrev Table (α : Type) := Id → Option α

def write (table : Table α) (id : Id) (value : Option α) : Table α :=
  fun key => if key = id then value else table key

structure Parameter (S : Type) where
  name : String
  valueMm : S
  memo : String

def parameterValues (parameters : Table (Parameter S)) : Table S :=
  fun id => (parameters id).map (·.valueMm)

structure Document (S G : Type) where
  parameters : Table (Parameter S)
  constraints : Table (Constraint S)
  derived : List (Derived S)
  geometry : G
  statuses : Table Status
  removedWarnings : List Id

inductive Edit (S G : Type) where
  | addParameter (id : Id) (parameter : Parameter S)
  | updateParameter (id : Id) (parameter : Parameter S)
  | setParameterValue (id : Id) (value : S)
  | deleteParameter (id : Id) (replacement : S)
  | addConstraint (id : Id) (constraint : Constraint S)
  | updateConstraint (id : Id) (constraint : Constraint S)
  | setConstraintValue (id : Id) (value : NewValue S)
  | deleteConstraint (id : Id)
  | editGeometry (geometry : G)
  | editDerived (derived : List (Derived S))

def uniqueName (parameters : Table (Parameter S)) (id : Id) (name : String) : Prop :=
  ∀ key parameter, key ≠ id → parameters key = some parameter →
    parameter.name.trim ≠ name.trim

/-- 編集要求を候補文書へ反映する。パラメーターを削除するときは参照を指定の固定値へ置き換える。この段階では求解や履歴への反映を行わない。 -/
noncomputable def prepare [LE S] [OfNat S 0] (edit : Edit S G)
    (d : Document S G) : Except Failure (Document S G) := by
  classical
  exact
    match edit with
    | .addParameter id param | .updateParameter id param => do
        let expectedExisting := match edit with | .updateParameter .. => true | _ => false
        if (d.parameters id).isSome != expectedExisting then throw .invalidInput
        if id.trim.isEmpty ∨ param.name.trim.isEmpty ∨
          ¬ (0 ≤ param.valueMm ∧ uniqueName d.parameters id param.name) then
          throw .invalidInput
        return { d with parameters := write d.parameters id (some param) }
    | .setParameterValue id mm => do
        let some p := d.parameters id | throw .missingReference
        if ¬ 0 ≤ mm then throw .invalidInput
        return { d with parameters := write d.parameters id (some { p with valueMm := mm }) }
    | .deleteParameter id mm => do
        let some _ := d.parameters id | throw .missingReference
        if ¬ 0 ≤ mm then throw .invalidInput
        return { d with
          parameters := write d.parameters id none
          constraints := fun key => (d.constraints key).map (·.mapLength (Length.freeze id mm))
          derived := d.derived.map (Derived.freeze id mm) }
    | .addConstraint id rule | .updateConstraint id rule => do
        let expectedExisting := match edit with | .updateConstraint .. => true | _ => false
        if id.trim.isEmpty || (d.constraints id).isSome != expectedExisting then
          throw .invalidInput
        return { d with constraints := write d.constraints id (some rule) }
    | .setConstraintValue id value => do
        let some existing := d.constraints id | throw .missingReference
        let some changed := existing.withValue value | throw .invalidInput
        return { d with constraints := write d.constraints id (some changed) }
    | .deleteConstraint id => do
        let some _ := d.constraints id | throw .missingReference
        return { d with constraints := write d.constraints id none }
    | .editGeometry geometry => return { d with geometry }
    | .editDerived derived => return { d with derived }

def Edit.kind : Edit S G → EditSpecification.EditKind
  | .updateParameter .. | .setParameterValue .. | .deleteParameter .. => .parameter
  | .setConstraintValue .. => .drivingDimension
  | .updateConstraint _ rule =>
    match rule with
    | .distance .. | .horizontalDistance .. | .verticalDistance ..
    | .pointLineDistance .. | .lineLineDistance .. | .segmentLength ..
    | .angle .. | .diameter .. | .radius .. => .drivingDimension
    | _ => .other
  | .editDerived .. => .derived
  | .editGeometry .. => .source
  | .deleteConstraint .. => .deletion
  | _ => .other

/-- 探索側は候補の図形を返す。文書の比較に使う図形と参照を取り出す写像を渡す。 -/
structure Recalculator (S G : Type) where
  angles : Angles S
  geometryView : G → GeometryState S
  validateEdit : Document S G → Document S G → Edit S G → Except Failure Unit
  solve : Document S G → Except Failure G
  finalize : Document S G → Document S G → Except Failure (Document S G)
  statuses : Document S G → Table Status

def Document.snapshot (d : Document S G) (view : G → GeometryState S) : Snapshot S where
  toGeometryState := view d.geometry
  parameters := parameterValues d.parameters
  constraints := d.constraints
  derivations := fun id => (d.derived.find? (·.id == id)).map fun item =>
    ⟨item.sources.map (fun source =>
      if (view d.geometry).entities source |>.isSome then .entity source else .derived source),
      item.kind⟩

/-- 操作が直接変更した対象。拘束で結ばれた図形への波及は確定条件の依存関係で求める。 -/
def Edit.roots (edit : Edit S G) (before requested : Snapshot S) : Node → Prop :=
  match edit with
  | .addParameter id _ | .updateParameter id _ | .setParameterValue id _ | .deleteParameter id _ =>
      (· = .parameter id)
  | .addConstraint id _ | .updateConstraint id _ | .setConstraintValue id _ | .deleteConstraint id =>
      (· = .constraint id)
  | .editGeometry _ => fun node => match node with
      | .entity id => before.entities id ≠ requested.entities id
      | _ => False
  | .editDerived _ => fun node => match node with
      | .derived id => before.derivations id ≠ requested.derivations id
      | _ => False

def losesResolvedReference (removed : List Id) : Constraint S → Bool
  | .pointOnLine _ (.offsetEdge offset _) => removed.contains offset
  | .pointOnCircle _ circle => removed.contains circle
  | _ => false

def pruneDerived (d : Document S G) (removed : List Id) : Document S G :=
  { d with
    derived := d.derived.filter (fun item => !removed.contains item.id)
    constraints := fun key => (d.constraints key).filter (fun rule => !losesResolvedReference removed rule)
    removedWarnings := removed }

theorem pruning_offset_removes_constraints_that_reference_it (d : Document S G)
    (removed : List Id) (offset source ruleId : Id) (p : PointTarget)
    (removedOffset : offset ∈ removed)
    (reference : d.constraints ruleId = some (.pointOnLine p (.offsetEdge offset source))) :
    (pruneDerived d removed).constraints ruleId = none := by
  simp [pruneDerived, reference, losesResolvedReference, removedOffset]

section
variable {S G : Type} [Add S] [Sub S] [Mul S] [Neg S] [Div S]
  [OfNat S 0] [OfNat S 2] [OfNat S 360] [NatCast S] [LT S] [LE S]

private noncomputable def unresolvable (angles : Angles S) (d : Document S G)
    (view : G → GeometryState S) : List Id :=
  open Classical in Id.run do
    let snapshot := d.snapshot view
    let invalid := d.derived.filterMap fun item =>
      if ∃ definition, snapshot.derivations item.id = some definition ∧
          EditSpecification.derivationResolves angles snapshot item.id definition then none
      else some item.id
    -- 無効になった派生要素を参照する派生要素も、依存辺をたどって整理対象に含める。
    return d.derived.filterMap fun item =>
      if item.id ∈ invalid ∨ ∃ id ∈ invalid,
          Affects (EditSpecification.derivationDependency snapshot) (.derived id) (.derived item.id)
      then some item.id else none

/-- 操作を検証し、求解と後処理を行う。最後に編集前後の状態が確定条件を満たすかを調べる。 -/
noncomputable def recalculatePrepared (engine : Recalculator S G) (edit : Edit S G)
    (old requested : Document S G) : Except Failure (Document S G) :=
  open Classical in do
    engine.validateEdit old requested edit
    let geometry ← engine.solve requested
    let solved := { requested with geometry, removedWarnings := [] }
    let failed := unresolvable engine.angles solved engine.geometryView
    if EditSpecification.preserveDerived edit.kind && !failed.isEmpty then throw .geometry
    let checked ← engine.finalize old (pruneDerived solved failed)
    let before := old.snapshot engine.geometryView
    let input := requested.snapshot engine.geometryView
    if ¬ CanCommit engine.angles edit.kind (edit.roots before input) before input
        (checked.snapshot engine.geometryView) then throw .invalidCandidate
    return { checked with statuses := engine.statuses checked }

noncomputable def recalculate (engine : Recalculator S G) (edit : Edit S G)
    (old : Document S G) : Except Failure (Document S G) := do
  let candidate ← prepare edit old
  recalculatePrepared engine edit old candidate

theorem recalculated_state_satisfies_edit_specification
    (engine : Recalculator S G) (edit : Edit S G) (old requested next : Document S G)
    (success : recalculatePrepared engine edit old requested = .ok next) :
    let before := old.snapshot engine.geometryView
    let input := requested.snapshot engine.geometryView
    CanCommit engine.angles edit.kind (edit.roots before input) before input
      (next.snapshot engine.geometryView) := by
  classical
  unfold recalculatePrepared at success
  cases valid : engine.validateEdit old requested edit with
  | error error => simp [valid, Bind.bind, Except.bind] at success
  | ok _ =>
    cases solution : engine.solve requested with
    | error error => simp [valid, solution, Bind.bind, Except.bind] at success
    | ok geometry =>
      simp only [valid, solution, Bind.bind, Except.bind] at success
      split at success
      · simp [throw, MonadExceptOf.throw] at success
      · cases finalization : engine.finalize old (pruneDerived
          { requested with geometry, removedWarnings := [] }
          (unresolvable engine.angles { requested with geometry, removedWarnings := [] }
            engine.geometryView)) with
        | error error => simp [finalization, Except.bind, Pure.pure, Except.pure] at success
        | ok checked =>
          simp only [finalization, Except.bind, Pure.pure, Except.pure] at success
          split at success
          · simp [throw, MonadExceptOf.throw] at success
          · rename_i admissible
            cases success
            exact Classical.not_not.mp admissible

end

/-- 計測値と縫い始め点の位置は、確定候補の形状から読み取る。
    計測ラベルの参照と縫い始め点の位置比率は射影の入力として渡す。 -/
structure Projections (G Value Position : Type) where
  measurement : G → Id → Option Value
  stitchPosition : G → Id → Option Position

def projectObservations (project : Projections G Value Position) (d : Document S G) :
    Table Value × Table Position :=
  (project.measurement d.geometry, project.stitchPosition d.geometry)

/-- 現在の文書と Undo・Redo の両方の履歴を保持する。新しい確定操作だけが現在の文書を Undo 履歴へ移し、Redo 履歴を空にする。 -/
structure History (D : Type) where
  current : D
  undo : List D := []
  redo : List D := []

def commit (candidate : Except Failure D) (old : History D) : History D :=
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

theorem rejected_command_preserves_document_and_both_stacks (old : History D) (error : Failure) :
    commit (.error error) old = old := rfl

theorem successful_command_is_one_undo_step (old : History D) (next : D) :
    undo (commit (.ok next) old) = some ⟨old.current, old.undo, [next]⟩ := rfl

theorem redo_after_undo_restores_the_committed_state (old : History D) (next : D) :
    (undo (commit (.ok next) old)).bind redo = some (commit (.ok next) old) := rfl

end KawaCAD.Recalculation
