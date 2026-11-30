import Constraints

namespace KawaCAD.Recalculation
open KawaCAD.Constraints

/-- The directed dependency is from the value producer to its consumer. -/
inductive Node where
  | parameter (id : Id)
  | constraint (id : Id)
  | entity (id : Id)
  | derived (id : Id)
  | measurement (id : Id)
  | stitchMarker (id : Id)
  deriving DecidableEq

inductive Affects (edge : Node → Node → Prop) : Node → Node → Prop where
  | direct : edge input output → Affects edge input output
  | next : Affects edge input intermediate → edge intermediate output → Affects edge input output

theorem topological_order_prevents_dependency_cycle {edge : Node → Node → Prop}
    (rank : Node → Nat) (ordered : ∀ a b, edge a b → rank a < rank b)
    {a b : Node} (path : Affects edge a b) : rank a < rank b := by
  induction path with
  | direct h => exact ordered _ _ h
  | next _ h earlier => exact Nat.lt_trans earlier (ordered _ _ h)

-- Offset-based point constraints add the edge derived → entity to the
-- ordinary source edges. Such a constraint may only add an acyclic edge.
def noOffsetFeedback (edge : Node → Node → Prop) (pointOwner offset : Id) : Prop :=
  ¬ Affects edge (.entity pointOwner) (.derived offset)

theorem feeding_a_point_back_into_its_own_offset_creates_cycle (edge : Node → Node → Prop)
    (pointOwner offset : Id)
    (source : Affects edge (.entity pointOwner) (.derived offset))
    (follows : edge (.derived offset) (.entity pointOwner)) :
    Affects edge (.entity pointOwner) (.entity pointOwner) :=
  .next source follows

/-- Equivalence closure of direct coincidence edges between point targets. -/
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

-- Component counting weights from constraint_status.rs, for already
-- resolved, satisfied rules. This is a display heuristic, not Jacobian rank.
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

inductive OffsetDirection where
  | left | right | inward | outward
  deriving DecidableEq

inductive DerivedKind (S : Type) where
  | offset (distance : Length S) (direction : OffsetDirection) (selectedResolvedIds : List Id)
  | fillet (radius : Length S) (closed : Bool)

structure Derived (S : Type) where
  id : Id
  sources : List Id
  kind : DerivedKind S

def Derived.dimension (item : Derived S) : Length S :=
  match item.kind with
  | .offset distance _ _ => distance
  | .fillet radius _ => radius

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
      simp [Derived.freeze, Derived.dimension,
        freeze_preserves_resolved_length parameters id current found]

def Derived.references (item : Derived S) (id : Id) : Bool :=
  match item.dimension with
  | .parameter key => key == id
  | .fixedMm _ => false

inductive Failure where
  | invalidInput | missingReference | cycle | geometry | conflict | didNotConverge
  deriving DecidableEq, Repr

-- A source can be an ordinary entity or a nested derived element. The
-- geometry callback checks the specific offset/fillet shape and dimensions.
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

structure SolverPasses (G : Type) where
  ordinary : G → Except Failure G
  pairedAxisDistances : G → Except Failure G
  tangent : G → Except Failure G
  preserveCoincidentLineShapes : G → Except Failure G
  rectangularChains : G → Except Failure G
  midpoint : G → Except Failure G
  polygon : G → G → Except Failure G
  offsetLines : G → Except Failure G
  circles : G → Except Failure G
  propagateCoincidence : G → G → Except Failure G
  earlyNonCoincidentConflict : G → Bool
  equivalent : G → G → Bool

def SolverPasses.step (passes : SolverPasses G) (previous : G) : Except Failure G := do
  let g ← passes.ordinary previous
  let g ← passes.pairedAxisDistances g
  let g ← passes.tangent g
  let g ← passes.preserveCoincidentLineShapes g
  let g ← passes.rectangularChains g
  let g ← passes.midpoint g
  let g ← passes.polygon previous g
  let g ← passes.offsetLines g
  passes.circles g

-- Unchanged optional passes are supplied as identities. A returned
-- candidate still needs a final check; an early conflict is not a solution.
def iterateSolver (passes : SolverPasses G) : Nat → G → Except Failure G
  | 0, _ => .error .didNotConverge
  | fuel + 1, before => do
      let g ← passes.step before
      if passes.earlyNonCoincidentConflict g then return g
      let propagated ← passes.propagateCoincidence before g
      if passes.equivalent before propagated then return propagated
      iterateSolver passes fuel propagated

theorem exhausted_solver_rejects (passes : SolverPasses G) (input : G) :
    iterateSolver passes 0 input = .error .didNotConverge := rfl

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

-- Derived formulas failing after a parameter edit must leave the old state
-- intact. Ordinary geometry edits can discard unresolvable derived elements.
def Edit.isParameterUpdate : Edit S G → Bool
  | .updateParameter .. | .setParameterValue .. | .deleteParameter .. => true
  | _ => false

def coreChecksDerivedBeforePruning (edit : Edit S G) (derived : List (Derived S)) : Bool :=
  match edit with
  | .updateParameter .. | .deleteParameter .. => true
  | .setParameterValue id _ => derived.any (·.references id)
  | _ => false

-- Full validation supplies target and duplicate checks, fixed-anchor checks
-- against the previous geometry, lock checks, and resolved-reference checks.
-- The geometry and status kernels are interchangeable with a Rust trace or
-- a mathematical implementation; the transaction order is defined here.
structure Recalculator (S G : Type) where
  validateEdit : Document S G → Document S G → Edit S G → Except Failure Unit
  solve : Document S G → Except Failure G
  check : Document S G → Document S G → Except Failure Unit
  unresolvable : Document S G → List Id
  finalize : Document S G → Document S G → Except Failure (Document S G)
  statuses : Document S G → Table Status

inductive Policy where
  | specification
  | currentCore
  deriving DecidableEq

def mustKeepDerived (policy : Policy) (edit : Edit S G) (items : List (Derived S)) : Bool :=
  match policy with
  | .specification => edit.isParameterUpdate
  | .currentCore => coreChecksDerivedBeforePruning edit items

-- Current parameter changes compare fixed anchors after replacing the geometry.
def fixedCheckReference (policy : Policy) (isParameterUpdate : Bool)
    (before solved : G) : G :=
  if policy = .currentCore && isParameterUpdate then solved else before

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

def recalculatePrepared (engine : Recalculator S G) (policy : Policy) (edit : Edit S G)
    (old candidate : Document S G) : Except Failure (Document S G) := do
  engine.validateEdit old candidate edit
  let solved ← engine.solve candidate
  let solved := { candidate with geometry := solved, removedWarnings := [] }
  engine.check (fixedCheckReference policy edit.isParameterUpdate old solved) solved
  let failed := engine.unresolvable solved
  if mustKeepDerived policy edit solved.derived && !failed.isEmpty then throw .geometry
  let pruned := pruneDerived solved failed
  let checked ← engine.finalize old pruned
  return { checked with statuses := engine.statuses checked }

noncomputable def recalculate [LE S] [OfNat S 0]
    (engine : Recalculator S G) (policy : Policy) (edit : Edit S G) (old : Document S G) :
    Except Failure (Document S G) := do
  let candidate ← prepare edit old
  recalculatePrepared engine policy edit old candidate

theorem specification_rejects_an_unresolvable_derivation_after_parameter_update
    (engine : Recalculator S G) (edit : Edit S G) (old candidate : Document S G)
    (solved : G)
    (isUpdate : edit.isParameterUpdate = true)
    (valid : engine.validateEdit old candidate edit = .ok ())
    (solution : engine.solve candidate = .ok solved)
    (checked : engine.check old { candidate with geometry := solved, removedWarnings := [] } = .ok ())
    (invalid : (engine.unresolvable { candidate with geometry := solved, removedWarnings := [] }).isEmpty = false) :
    recalculatePrepared engine .specification edit old candidate = .error .geometry := by
  simp [recalculatePrepared, fixedCheckReference, mustKeepDerived, valid, solution, checked, isUpdate, invalid,
    Bind.bind, Except.bind]

/-- Observations are read from the accepted candidate's current geometry.
    Measurement labels and stitch ratios are inputs to the projection. -/
structure Projections (G Value Position : Type) where
  measurement : G → Id → Option Value
  stitchPosition : G → Id → Option Position

def projectObservations (project : Projections G Value Position) (d : Document S G) :
    Table Value × Table Position :=
  (project.measurement d.geometry, project.stitchPosition d.geometry)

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

private def fixedEndpointExample (baseline : Int) : Context Int where
  entity id := if id = "line" then some (.line (⟨0, 0⟩, ⟨20, 0⟩)) else none
  offsetLine := fun _ _ => none
  offsetCircle := fun _ => none
  parameter := fun _ => none
  fixedBefore target :=
    if target = .control "line" (.endpoint .finish) then some ⟨baseline, 0⟩ else none
  -- Fixed-point satisfaction does not evaluate arc coordinates.
  sinDegrees := fun _ => 0
  cosDegrees := fun _ => 1

theorem fixed_endpoint_counterexample_uses_constraint_satisfaction :
    let target := PointTarget.control "line" (.endpoint .finish)
    ¬ holds (fixedEndpointExample (fixedCheckReference .specification true 10 20)) (.fixed target) ∧
      holds (fixedEndpointExample (fixedCheckReference .currentCore true 10 20)) (.fixed target) := by
  simp [fixedEndpointExample, fixedCheckReference, holds, has, pointAt, End.select]

def fixedRadiusFillet : Derived Int :=
  ⟨"fillet", ["bottom", "right", "top", "left"], .fillet (.fixedMm 2) true⟩

theorem indirect_fillet_invalidation_has_different_parameter_routes :
    (3 : Int) ≤ 2 * 2 ∧
    mustKeepDerived .specification (.setParameterValue "width" (3 : Int) : Edit Int Unit)
      [fixedRadiusFillet] = true ∧
    mustKeepDerived .currentCore (.setParameterValue "width" (3 : Int) : Edit Int Unit)
      [fixedRadiusFillet] = false ∧
    mustKeepDerived .currentCore (.updateParameter "width" ⟨"width", (3 : Int), ""⟩ : Edit Int Unit)
      [fixedRadiusFillet] = true := by
  decide

end KawaCAD.Recalculation
