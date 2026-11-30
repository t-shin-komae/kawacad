import EditContract

namespace KawaCAD.ReferenceEdits

structure Node where
  id : String
  targets : List String
  deriving DecidableEq, Repr

abbrev Graph := List Node

def ids (graph : Graph) : List String := graph.map (·.id)

def WellFormed (graph : Graph) : Prop :=
  graph.Pairwise (fun a b => a.id ≠ b.id) ∧
    ∀ node ∈ graph, ∀ target ∈ node.targets, target ∈ ids graph

/-- The deletion set is the least set containing the selected IDs and every
    node that depends on a deleted node. Cycles need no special policy. -/
inductive Removed (graph : Graph) (roots : List String) : String → Prop
  | selected {id} : id ∈ roots → Removed graph roots id
  | dependent {node target} : node ∈ graph → target ∈ node.targets →
      Removed graph roots target → Removed graph roots node.id

noncomputable def delete (graph : Graph) (roots : List String) : Graph :=
  open Classical in graph.filter fun node => decide (¬ Removed graph roots node.id)

theorem survives_iff (graph : Graph) (roots : List String) (node : Node) :
    node ∈ delete graph roots ↔ node ∈ graph ∧ ¬ Removed graph roots node.id := by
  classical
  simp [delete]

theorem deletion_preserves_references {graph : Graph} (roots : List String)
    (valid : WellFormed graph) : WellFormed (delete graph roots) := by
  refine ⟨valid.1.filter _, ?_⟩
  intro node present target references
  obtain ⟨original, kept⟩ := (survives_iff graph roots node).mp present
  obtain ⟨source, inGraph, targetId⟩ := List.mem_map.mp (valid.2 node original target references)
  refine List.mem_map.mpr ⟨source, (survives_iff graph roots source).mpr ⟨inGraph, ?_⟩, targetId⟩
  intro removed
  exact kept (.dependent original references (targetId ▸ removed))

/-- A selection grows toward required sources and toward dependents whose
    sources have all been included. A partially covered dependent is copied
    only if explicitly selected, in which case its required sources follow. -/
inductive Selected (graph : Graph) (roots : List String) : String → Prop
  | root {id} : id ∈ roots → Selected graph roots id
  | required {node target} : node ∈ graph → target ∈ node.targets →
      Selected graph roots node.id → Selected graph roots target
  | attached {node} : node ∈ graph → node.targets ≠ [] →
      (∀ target ∈ node.targets, Selected graph roots target) → Selected graph roots node.id

noncomputable def selectionPayload (graph : Graph) (roots : List String) : Graph :=
  open Classical in graph.filter fun node => decide (Selected graph roots node.id)

theorem selection_payload_has_internal_references {graph : Graph} (roots : List String)
    (valid : WellFormed graph) : WellFormed (selectionPayload graph roots) := by
  classical
  refine ⟨valid.1.filter _, ?_⟩
  intro node present target references
  have member : node ∈ graph ∧ Selected graph roots node.id := by
    simpa [selectionPayload] using present
  obtain ⟨source, inGraph, targetId⟩ := List.mem_map.mp (valid.2 node member.1 target references)
  refine List.mem_map.mpr ⟨source, ?_, targetId⟩
  have sourceSelected : Selected graph roots source.id :=
    targetId ▸ Selected.required member.1 references member.2
  simp [selectionPayload, inGraph, sourceSelected]

def Node.remap (rename : String → String) (node : Node) : Node :=
  ⟨rename node.id, node.targets.map rename⟩

def transfer (destination payload : Graph) (rename : String → String) : Graph :=
  destination ++ payload.map (Node.remap rename)

/-- Selection closure produces a payload with internal references. The
    correspondence of old and new IDs is injective on the payload IDs. -/
def canTransfer (destination payload : Graph) (rename : String → String) : Prop :=
  payload ≠ [] ∧ WellFormed payload ∧
    (∀ a ∈ ids payload, ∀ b ∈ ids payload, rename a = rename b → a = b) ∧
    (∀ id ∈ ids payload, rename id ∉ ids destination ∧ rename id ∉ ids payload)

theorem transfer_preserves_references {destination payload : Graph} {rename : String → String}
    (valid : WellFormed destination) (ready : canTransfer destination payload rename) :
    WellFormed (transfer destination payload rename) := by
  obtain ⟨_, sourceValid, injective, fresh⟩ := ready
  constructor
  · apply List.pairwise_append.mpr
    refine ⟨valid.1, List.pairwise_map.mpr ?_, ?_⟩
    · apply sourceValid.1.imp_of_mem
      intro a b aIn bIn distinct equal
      exact distinct (injective a.id (List.mem_map_of_mem aIn) b.id (List.mem_map_of_mem bIn) equal)
    · intro a aIn b bIn equal
      obtain ⟨source, inPayload, rfl⟩ := List.mem_map.mp bIn
      exact (fresh source.id (List.mem_map_of_mem inPayload)).1
        (List.mem_map.mpr ⟨a, aIn, equal⟩)
  · intro node present target references
    simp only [transfer, List.mem_append] at present
    simp only [ids, transfer, List.map_append, List.mem_append]
    rcases present with original | copied
    · exact Or.inl (valid.2 node original target references)
    · obtain ⟨source, inPayload, rfl⟩ := List.mem_map.mp copied
      obtain ⟨oldTarget, referenced, rfl⟩ := List.mem_map.mp references
      obtain ⟨targetNode, inPayload', targetId⟩ :=
        List.mem_map.mp (sourceValid.2 source inPayload oldTarget referenced)
      exact Or.inr (List.mem_map.mpr
        ⟨targetNode.remap rename, List.mem_map_of_mem inPayload', congrArg rename targetId⟩)

theorem transfer_remaps_every_target {destination payload : Graph} {rename : String → String}
    {node : Node} (present : node ∈ payload) :
    ⟨rename node.id, node.targets.map rename⟩ ∈ transfer destination payload rename :=
  List.mem_append_right _ (List.mem_map_of_mem present)

theorem transfer_preserves_original_nodes {destination payload : Graph} {rename : String → String}
    {node : Node} (present : node ∈ destination) :
    node ∈ transfer destination payload rename :=
  List.mem_append_left _ present

theorem remapped_reference_does_not_point_to_original {destination payload : Graph}
    {rename : String → String} (ready : canTransfer destination payload rename)
    {node : Node} (present : node ∈ payload) {target : String} (referenced : target ∈ node.targets) :
    rename target ∉ ids payload :=
  (ready.2.2.2 target (ready.2.1.2 node present target referenced)).2

noncomputable def transferOutcome (destination payload : Graph) (rename : String → String) :
    EditContract.Outcome Graph :=
  open Classical in
  if canTransfer destination payload rename then .accepted (transfer destination payload rename)
  else .invalidInput

theorem invalid_transfer_is_atomic (payload : Graph) (rename : String → String)
    (before : Recalculation.History Graph) (invalid : ¬ canTransfer before.current payload rename) :
    EditContract.applyOutcome (transferOutcome before.current payload rename) before = before := by
  simp [transferOutcome, invalid, EditContract.applyOutcome, EditContract.preview]

def linePayload : Graph :=
  [⟨"entity:edge", []⟩, ⟨"derived:offset", ["entity:edge"]⟩,
   ⟨"constraint:edge", ["entity:edge"]⟩, ⟨"measurement:edge", ["entity:edge"]⟩]

def unchangedRoot : Graph := [⟨"unrelated-probe", []⟩]

def copiedId (id : String) : String :=
  (id.splitOn ":").headD "" ++ ":copy-test:" ++ id

def nestedMarker : Node := ⟨"marker", ["derived:nested"]⟩

def nestedOffset : Node := ⟨"derived:nested", ["derived:offset"]⟩

theorem nested_marker_is_removed_with_its_indirect_source :
    Removed (linePayload ++ [nestedOffset, nestedMarker]) ["entity:edge"] nestedMarker.id := by
  apply Removed.dependent (node := nestedMarker) (target := "derived:nested") (by decide) (by decide)
  apply Removed.dependent (node := nestedOffset) (target := "derived:offset") (by decide) (by decide)
  apply Removed.dependent (node := ⟨"derived:offset", ["entity:edge"]⟩)
    (target := "entity:edge") (by decide) (by decide)
  exact .selected (by decide)

end KawaCAD.ReferenceEdits
