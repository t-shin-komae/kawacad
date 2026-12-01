import spec.EditContract

/-!
# 削除・複製・ペーストにおける参照の維持

図形や付随情報を ID と参照先のグラフで表し、削除時の連鎖と選択範囲の依存関係を記述する。
転送では ID の割り当て方を外部から受け取り、元と先の参照関係が保たれることを検証する。
-/

namespace KawaCAD.ReferenceEdits

structure Node where
  id : String
  targets : List String
  deriving DecidableEq, Repr

abbrev Graph := List Node

def ids (graph : Graph) : List String := graph.map (·.id)

/-- ID が重複せず、各参照先が同じグラフに存在することを要求する。参照の種類や形状の妥当性は別途検証する。 -/
def WellFormed (graph : Graph) : Prop :=
  graph.Pairwise (fun a b => a.id ≠ b.id) ∧
    ∀ node ∈ graph, ∀ target ∈ node.targets, target ∈ ids graph

/-- 削除集合は、明示選択された ID と、削除される要素を参照するすべての要素を含む最小の集合とする。
    循環する参照も、削除対象からたどれるものは同じ規則で扱える。 -/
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

/-- 選択範囲には必要な参照先を加え、すべての参照先を含む付随要素も取り込む。
    参照先の一部しか含まない付随要素を取り込むには、明示選択して残りの参照先も含める必要がある。 -/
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

/-- 転送対象の参照先はすべて転送対象内にあることを要求する。
    異なる元 ID に同じ新 ID を割り当てず、新 ID は転送元・転送先の ID とも重複させない。 -/
def canTransfer (destination payload : Graph) (rename : String → String) : Prop :=
  payload ≠ [] ∧ WellFormed payload ∧
    (∀ a ∈ ids payload, ∀ b ∈ ids payload, rename a = rename b → a = b) ∧
    (∀ id ∈ ids payload, rename id ∉ ids destination ∧ rename id ∉ ids payload)

/-- 転送元と転送先の参照が有効で、ID の再割り当てが条件を満たすなら、追加後も参照は有効である。 -/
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
