import spec.DerivedGeometry

/-!
# 編集前後の文書で定義する確定条件

仕様は、図形・拘束・パラメーター・派生要素とその参照から成る文書の状態を比較する。
座標の演算と度単位の三角関数は数学的な解釈として与える。許容誤差や探索の反復回数はここでは使わない。
-/

namespace KawaCAD.EditSpecification
open Constraints

/-- 操作の種類ごとに、既存の派生要素を確定後も要求するかを区別する。 -/
inductive EditKind where
  | parameter | drivingDimension | derived | source | deletion | other
  deriving DecidableEq

/-- 駆動寸法とパラメーターの編集では、既存の派生要素を維持する。 -/
def preserveDerived : EditKind → Bool
  | .parameter | .drivingDimension => true
  | _ => false

inductive Node where
  | parameter (id : Id)
  | constraint (id : Id)
  | entity (id : Id)
  | derived (id : Id)
  | measurement (id : Id)
  | stitchMarker (id : Id)
  deriving DecidableEq

/-- 依存辺に沿った到達関係。辺は値や形状の供給元から、それを使う要素へ向ける。 -/
inductive Affects (edge : Node → Node → Prop) : Node → Node → Prop where
  | direct : edge input output → Affects edge input output
  | next : Affects edge input intermediate → edge intermediate output → Affects edge input output

inductive DerivedKind (S : Type) where
  | offset (distance : Length S) (direction : OffsetDirection) (selectedResolvedIds : List Id)
  | fillet (radius : Length S) (closed : Bool)

def DerivedKind.dimension : DerivedKind S → Length S
  | .offset mm _ _ | .fillet mm _ => mm

/-- 派生要素の参照元、生成方法、寸法。生成された図形は通常図形とは別に扱う。 -/
structure Derivation (S : Type) where
  sources : List Node
  kind : DerivedKind S

/-- 計測表示などの ID と、その図形参照。参照先が同じ別の表示も区別する。 -/
structure Attachment where
  owner : Node
  target : Node

/-- 一つの文書状態にある形状と参照情報。派生図形の区間 ID は、
候補形状と対応する位置に保持し、部分選択の参照を安定して表せる。 -/
structure GeometryState (S : Type) where
  entities : Id → Option (Entity S)
  derivedShapes : Id → Option (List (Entity S))
  offsetEdgeIndex : Id → Id → Option Nat
  attachments : List Attachment
  /-- 解決済み区間の ID を、候補図形と同じ並びで保持する。部分選択から解決する場合に使う。 -/
  derivedPieceIds : Id → Option (List Id) := fun _ => none

/-- 編集前、要求反映後、編集候補を同じ形で比較するための文書状態。 -/
structure Snapshot (S : Type) extends GeometryState S where
  parameters : Id → Option S
  constraints : Id → Option (Constraint S)
  derivations : Id → Option (Derivation S)

def Snapshot.resolveOffsetLine (d : Snapshot S) (offset source : Id) : Option (Segment S) := do
  let definition ← d.derivations offset
  if !definition.sources.contains (.entity source) then none else
    let index ← d.offsetEdgeIndex offset source
    match (← d.derivedShapes offset)[index]? with
    | some (.line segment) | some (.centerLine segment) => some segment
    | _ => none

def Snapshot.resolveOffsetCircle (d : Snapshot S) (id : Id) : Option (Circle S) := do
  let _ ← d.derivations id
  match ← d.derivedShapes id with
  | [.circle circle] => some circle
  | _ => none

def Snapshot.context (angles : Angles S) (d : Snapshot S)
    (fixedBefore : PointTarget → Option (Point S) := fun _ => none) : Context S :=
  ⟨d.entities, d.resolveOffsetLine, d.resolveOffsetCircle, d.parameters, fixedBefore,
    angles.sinDegrees, angles.cosDegrees⟩

def nodeExists (d : Snapshot S) : Node → Prop
  | .entity id => (d.entities id).isSome
  | .derived id => (d.derivations id).isSome
  | .parameter id => (d.parameters id).isSome
  | .constraint id => (d.constraints id).isSome
  | _ => False

private def fromLength : Length S → List Node
  | .fixedMm _ => []
  | .parameter id => [.parameter id]

private def pointNode (target : PointTarget) : Node := .entity target.owner

/-- 拘束が参照する図形とパラメーター。円周上拘束は基準が通常円か派生円かを文書から区別する。 -/
def constraintInputs (d : Snapshot S) : Constraint S → List Node
  | .coincident a b | .horizontal (.points a b) | .vertical (.points a b) =>
      [pointNode a, pointNode b]
  | .horizontal (.line id) | .vertical (.line id) => [.entity id]
  | .parallel a b | .perpendicular a b | .equalSegmentLength a b | .angle (.lines a b) _ =>
      [.entity a, .entity b]
  | .tangent a b | .smoothJoin a b => [.entity a.id, .entity b.id]
  | .symmetric a b axis => [pointNode a, pointNode b, .entity axis]
  | .regularPolygon sides => sides.map Node.entity
  | .distance a b mm | .horizontalDistance a b mm | .verticalDistance a b mm =>
      pointNode a :: pointNode b :: fromLength mm
  | .pointLineDistance p line mm => pointNode p :: .entity line :: fromLength mm
  | .lineLineDistance a b mm => .entity a :: .entity b :: fromLength mm
  | .pointOnLine p (.entity id) | .midpoint p id => [pointNode p, .entity id]
  | .pointOnLine p (.offsetEdge offset source) => [pointNode p, .derived offset, .entity source]
  | .pointOnCircle p id => [pointNode p, if (d.entities id).isSome then .entity id else .derived id]
  | .segmentLength id mm | .diameter id mm | .radius id mm => .entity id :: fromLength mm
  | .ellipseAxis id _ mm => .entity id :: fromLength mm
  | .angle (.arc id) _ | .ellipseAngle id _ => [.entity id]
  | .fixed p => [pointNode p]

private def canMove : Node → Prop
  | .entity _ => True
  | _ => False

/-- 影響範囲を求める関係。拘束は参照元の変更を受け取り、通常図形の位置にも影響する。
    この関係の閉路は、派生形状の生成順における循環参照とは別に扱う。 -/
def dependency (d : Snapshot S) (producer consumer : Node) : Prop :=
  (∃ id rule, d.constraints id = some rule ∧ producer ∈ constraintInputs d rule ∧
    consumer = .constraint id) ∨
  (∃ id rule, d.constraints id = some rule ∧ producer = .constraint id ∧
    consumer ∈ constraintInputs d rule ∧ canMove consumer) ∨
  (∃ id item, d.derivations id = some item ∧ producer ∈ item.sources ++ fromLength item.kind.dimension ∧
    consumer = .derived id)

/-- 操作が直接変更する根から、変更前または要求反映後の依存関係をたどって
候補の再評価対象となる要素を定める。 -/
def affected (before requested : Snapshot S) (roots : Node → Prop) (node : Node) : Prop :=
  roots node ∨ ∃ root, roots root ∧
    Affects (fun a b => dependency before a b ∨ dependency requested a b) root node

/-- パラメーターを直接参照する拘束を経由して、拘束対象の通常図形も影響範囲に入る。 -/
theorem parameter_reaches_a_constrained_entity (before requested : Snapshot S) (roots : Node → Prop)
    (parameter ruleId entity : Id) (rule : Constraint S)
    (changed : roots (.parameter parameter)) (existsRule : requested.constraints ruleId = some rule)
    (dimension : .parameter parameter ∈ constraintInputs requested rule)
    (target : .entity entity ∈ constraintInputs requested rule) :
    affected before requested roots (.entity entity) := by
  refine Or.inr ⟨.parameter parameter, changed, .next (intermediate := .constraint ruleId) (.direct ?_) ?_⟩
  · exact Or.inr (Or.inl ⟨ruleId, rule, existsRule, dimension, rfl⟩)
  · exact Or.inr (Or.inr (Or.inl ⟨ruleId, rule, existsRule, rfl, target, trivial⟩))

def geometryValid [OfNat S 0] [LT S] : Entity S → Prop
  | .point _ => True
  | .line (a, b) | .centerLine (a, b) => a ≠ b
  | .circle circle => 0 < circle.radius
  | .arc circle _ sweep => 0 < circle.radius ∧ sweep ≠ 0
  | .bezier a b c d => a ≠ b ∧ c ≠ d
  | .ellipse ellipse => ellipse.Valid

private def sourceShapes (d : Snapshot S) : Node → Option (List (Entity S))
  | .entity id => (d.entities id).map (fun shape => [shape])
  | .derived id => d.derivedShapes id
  | _ => none

/-- 選択された解決済み区間を ID で対応付ける。区間番号から生成順を推測しない。 -/
private def selectedSources (d : Snapshot S) (sources : List Node) (selected : List Id)
    (resolved : List (Entity S)) : Prop :=
  if selected.isEmpty then (sources.mapM (sourceShapes d)).map List.flatten = some resolved
  else
    ∃ base ids shapes, sources = [.derived base] ∧
      d.derivedPieceIds base = some ids ∧ d.derivedShapes base = some shapes ∧
      ids.length = shapes.length ∧ ids.Nodup ∧ selected.Nodup ∧
      selected.mapM (fun key => ((ids.zip shapes).find? (·.1 == key)).map Prod.snd) = some resolved

section
variable {S : Type} [Add S] [Sub S] [Mul S] [Neg S] [Div S]
  [OfNat S 0] [OfNat S 2] [OfNat S 360] [NatCast S] [LT S] [LE S]

/-- 派生候補では参照元と寸法が解決され、空でない妥当な形状があり、
    元図形とのオフセットまたはフィレットの幾何条件を満たすことを要求する。 -/
def derivationResolves (angles : Angles S) (d : Snapshot S) (id : Id)
    (item : Derivation S) : Prop :=
    (∀ source ∈ item.sources, nodeExists d source) ∧
    ∃ mm source shapes,
      item.kind.dimension.resolve d.parameters = some mm ∧ 0 < mm ∧
      d.derivedShapes id = some shapes ∧ shapes ≠ [] ∧
      (∀ shape ∈ shapes, geometryValid shape) ∧
      match item.kind with
      | .offset _ side selected => selectedSources d item.sources selected source ∧
          DerivedSpecification.offset angles side mm (2 / ((100 : Nat) : S)) source shapes
      | .fillet _ closed => selectedSources d item.sources [] source ∧
          DerivedSpecification.fillet angles closed mm source shapes

def derivationsResolve (angles : Angles S) (d : Snapshot S) : Prop :=
  ∀ id item, d.derivations id = some item → derivationResolves angles d id item

end

/-- 派生要素の生成順に必要な依存だけを取り出す。拘束による移動の波及とは区別する。 -/
def derivationDependency (d : Snapshot S) (producer consumer : Node) : Prop :=
  ∃ id item, d.derivations id = some item ∧ producer ∈ item.sources ∧
    consumer = .derived id

section
variable {S : Type} [Add S] [Sub S] [Mul S] [Neg S] [Div S]
  [OfNat S 0] [OfNat S 2] [OfNat S 360] [NatCast S] [LT S] [LE S]

/-- 変更前から同じ対象に付いている固定拘束では、変更前の点と候補の点が実際に存在し、座標が一致する。 -/
def fixedPositionsPreserved (angles : Angles S) (before after : Snapshot S) : Prop :=
  ∀ id target, before.constraints id = some (.fixed target) →
    after.constraints id = some (.fixed target) →
    ∃ point, pointAt (before.context angles) target = some point ∧
      pointAt (after.context angles) target = some point

def fixedBaseline (angles : Angles S) (before requested : Snapshot S) (ruleId : Id)
    (target : PointTarget) : Option (Point S) :=
  match before.constraints ruleId with
  | some (.fixed oldTarget) =>
    if oldTarget = target then pointAt (before.context angles) target
    else pointAt (requested.context angles) target
  | _ => pointAt (requested.context angles) target

/-- 編集候補を確定できるための事後条件。`requested` は要求反映後の求解前状態、
    `roots` は操作が直接変更した対象を表す。候補の作り方に依存せず、
    編集前・要求・候補の三状態から確定可否を判定する。 -/
structure CanCommit (angles : Angles S) (kind : EditKind) (roots : Node → Prop)
    (before requested after : Snapshot S) : Prop where
  /-- 候補に含まれる各通常図形が許容される形状である。 -/
  validShapes : ∀ id shape, after.entities id = some shape → geometryValid shape
  /-- 通常図形の追加・削除は要求の反映時に行い、求解ではその ID の集合を保つ。 -/
  entityIds : ∀ id, (after.entities id).isSome = (requested.entities id).isSome
  /-- 編集前からある固定拘束の点を候補でも同じ位置に保つ。 -/
  fixedPositions : fixedPositionsPreserved angles before after
  /-- 影響範囲外の通常図形の値を変更しない。 -/
  unaffected : ∀ id, ¬ affected before requested roots (.entity id) →
    after.entities id = before.entities id
  /-- 影響範囲外の派生定義と生成形状を変更しない。 -/
  unaffectedDerivations : ∀ id, ¬ affected before requested roots (.derived id) →
    after.derivations id = before.derivations id ∧ after.derivedShapes id = before.derivedShapes id
  /-- パラメーター値は要求反映後の値を維持する。 -/
  dimensions : after.parameters = requested.parameters
  /-- 要求に含まれる拘束を残す。ただし削除された参照を持つ拘束は、派生維持を求めない編集では除ける。 -/
  rulesPreserved : ∀ id rule, requested.constraints id = some rule →
    (preserveDerived kind = true ∨ ∀ input ∈ constraintInputs requested rule, nodeExists after input) →
    after.constraints id = some rule
  /-- 要求になかった拘束を候補へ追加しない。 -/
  noNewRules : ∀ id rule, after.constraints id = some rule → requested.constraints id = some rule
  /-- 候補に残る拘束はすべて候補図形上で成立する。 -/
  satisfies : ∀ id rule, after.constraints id = some rule →
    holds (after.context angles (fixedBaseline angles before requested id)) rule
  /-- 添付情報の参照先が候補状態に存在する。 -/
  references : ∀ attachment ∈ after.attachments, nodeExists after attachment.target
  /-- 要求にあった添付情報は、その参照先が残る限り候補にも残す。 -/
  preservesAttachments : ∀ attachment ∈ requested.attachments, nodeExists after attachment.target →
    attachment ∈ after.attachments
  /-- 要求になかった添付情報を候補へ追加しない。 -/
  noNewAttachments : ∀ attachment ∈ after.attachments, attachment ∈ requested.attachments
  /-- すべての派生定義が参照・寸法・幾何条件を満たす。 -/
  derivationsResolve : derivationsResolve angles after
  /-- 派生形状には対応する派生定義がある。 -/
  derivedShapeOwnership : ∀ id, (after.derivedShapes id).isSome → (after.derivations id).isSome
  /-- 派生要素どうしの参照が循環しない。 -/
  noDerivedCycles : ∀ id, ¬ Affects (derivationDependency after) (.derived id) (.derived id)
  /-- 編集種別が維持を要求する派生定義を候補にも残す。 -/
  keepsDerivations : ∀ id item,
    (preserveDerived kind = true ∨ (kind = .derived ∧ roots (.derived id))) →
    requested.derivations id = some item → after.derivations id = some item
  /-- 要求になかった派生定義を候補へ追加しない。 -/
  noNewDerivations : ∀ id item, after.derivations id = some item →
    requested.derivations id = some item

theorem changed_entity_membership_rejects (angles : Angles S) (kind : EditKind)
    (roots : Node → Prop) (before requested after : Snapshot S) (id : Id)
    (changed : (after.entities id).isSome ≠ (requested.entities id).isSome) :
    ¬ CanCommit angles kind roots before requested after :=
  fun accepted => changed (accepted.entityIds id)

theorem moved_fixed_point_rejects (angles : Angles S) (kind : EditKind) (roots : Node → Prop)
    (before requested after : Snapshot S) (id : Id) (target : PointTarget)
    (oldRule : before.constraints id = some (.fixed target))
    (newRule : after.constraints id = some (.fixed target))
    (moved : pointAt (before.context angles) target ≠ pointAt (after.context angles) target) :
    ¬ CanCommit angles kind roots before requested after := by
  intro accepted
  obtain ⟨_, oldPosition, newPosition⟩ := accepted.fixedPositions id target oldRule newRule
  exact moved (oldPosition.trans newPosition.symm)

theorem driving_edit_cannot_lose_a_derivation (angles : Angles S) (kind : EditKind)
    (roots : Node → Prop) (before requested after : Snapshot S) (id : Id) (item : Derivation S)
    (driven : preserveDerived kind = true) (existing : requested.derivations id = some item)
    (missing : after.derivations id = none) : ¬ CanCommit angles kind roots before requested after := by
  intro accepted
  have retained := accepted.keepsDerivations id item (Or.inl driven) existing
  rw [missing] at retained
  contradiction

/-- 直接作成・更新した派生要素が候補から消えたときは、編集を成功として確定できない。 -/
theorem derived_edit_cannot_drop_its_result (angles : Angles S)
    (roots : Node → Prop) (before requested after : Snapshot S) (id : Id) (item : Derivation S)
    (root : roots (.derived id)) (existing : requested.derivations id = some item)
    (missing : after.derivations id = none) :
    ¬ CanCommit angles .derived roots before requested after := by
  intro accepted
  have retained := accepted.keepsDerivations id item (Or.inr ⟨rfl, root⟩) existing
  rw [missing] at retained
  contradiction

theorem dangling_attachment_rejects (angles : Angles S) (kind : EditKind) (roots : Node → Prop)
    (before requested after : Snapshot S) (attachment : Attachment)
    (stillPresent : attachment ∈ after.attachments) (dangling : ¬ nodeExists after attachment.target) :
    ¬ CanCommit angles kind roots before requested after :=
  fun accepted => dangling (accepted.references attachment stillPresent)

end
end KawaCAD.EditSpecification
