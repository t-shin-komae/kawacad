import models.NumericalSolver

/-!
# ヤコビ行列による自由度と拘束状態の評価

拘束残差を現在の形状の近傍で線形化し、数値ランクから文書全体と図形ごとの自由度を評価する。
一次近似なので、特異点や離れた解の分岐で、有限の移動が可能かどうかまでは決まらない。
-/

namespace KawaCAD.DegreesOfFreedom
open KawaCAD.Constraints (Id OrientationTarget LineTarget)
open KawaCAD.NumericalSolver
open KawaCAD.Recalculation (Status classify)

def rank (j : Matrix) (columns : Nat) (epsilon : Float) : Nat :=
  (eliminate j columns epsilon).pivots.size

def firstOrderDegrees (columns rank : Nat) : Nat := columns - rank

-- ヤコビ行列を J、図形の座標だけを取り出す写像を E とする。
-- 図形の一次の自由度は dim(E(ker J)) = dim(ker J) - dim(ker J ∩ ker E) で求める。
-- 右辺の第2項は、その図形の座標を固定したときに残る零空間の次元に等しい。
def projectedDegrees (figureColumns wholeRank rankWithoutFigure : Nat) : Nat :=
  figureColumns - (wholeRank - rankWithoutFigure)

def statusSeverity : Status → Nat
  | .unknown => 0
  | .fullyConstrained => 1
  | .underConstrained => 2
  | .overConstrained => 3
  | .conflicting => 4

theorem status_severity_matches_specification (a b : Status) :
    a.atLeastAsSevere b ↔ statusSeverity b ≤ statusSeverity a := by
  cases a <;> cases b <;> simp [Status.atLeastAsSevere, statusSeverity]

def aggregateStatuses : List Status → Status
  | [] => .unknown
  | state :: more =>
      let rest := aggregateStatuses more
      if statusSeverity rest ≤ statusSeverity state then state else rest

theorem aggregateStatuses_is_maximal (states : List Status) :
    match states with
    | [] => aggregateStatuses states = .unknown
    | _ => aggregateStatuses states ∈ states ∧
        ∀ state, state ∈ states → statusSeverity state ≤ statusSeverity (aggregateStatuses states) := by
  induction states with
  | nil => rfl
  | cons head tail ih =>
      cases tail with
      | nil => simp [aggregateStatuses, statusSeverity]
      | cons next more =>
          have tailSpec := ih
          change aggregateStatuses (next :: more) ∈ next :: more ∧
            (∀ state, state ∈ next :: more →
              statusSeverity state ≤ statusSeverity (aggregateStatuses (next :: more))) at tailSpec
          change (if statusSeverity (aggregateStatuses (next :: more)) ≤ statusSeverity head
            then head else aggregateStatuses (next :: more)) ∈ head :: next :: more ∧
            (∀ state, state ∈ head :: next :: more →
              statusSeverity state ≤ statusSeverity
                (if statusSeverity (aggregateStatuses (next :: more)) ≤ statusSeverity head
                  then head else aggregateStatuses (next :: more)))
          by_cases chooseHead : statusSeverity (aggregateStatuses (next :: more)) ≤ statusSeverity head
          · rw [if_pos chooseHead]
            refine ⟨List.mem_cons.mpr (Or.inl rfl), ?_⟩
            intro state member
            rcases List.mem_cons.mp member with same | inTail
            · subst state
              exact Nat.le_refl _
            · exact Nat.le_trans (tailSpec.2 state inTail) chooseHead
          · rw [if_neg chooseHead]
            refine ⟨List.mem_cons_of_mem _ tailSpec.1, ?_⟩
            intro state member
            rcases List.mem_cons.mp member with same | inTail
            · subst state
              exact (Nat.le_total _ _).resolve_right chooseHead
            · exact tailSpec.2 state inTail

theorem aggregateStatuses_satisfies_specification (states : List Status) :
    KawaCAD.Recalculation.aggregateSatisfies states (aggregateStatuses states) := by
  cases states with
  | nil => rfl
  | cons head tail =>
      have maximal := aggregateStatuses_is_maximal (head :: tail)
      change aggregateStatuses (head :: tail) ∈ head :: tail ∧
        (∀ state, state ∈ head :: tail →
          statusSeverity state ≤ statusSeverity (aggregateStatuses (head :: tail))) at maximal
      refine ⟨maximal.1, ?_⟩
      intro state member
      exact (status_severity_matches_specification _ _).2 (maximal.2 state member)

theorem projected_degree_formula_agrees_with_difference_of_nullities
    (all fixed wholeRank reducedRank : Nat)
    (size : fixed ≤ all) (valid : reducedRank ≤ all - fixed)
    (monotone : reducedRank ≤ wholeRank) (drop : wholeRank ≤ reducedRank + fixed) :
    projectedDegrees fixed wholeRank reducedRank =
      firstOrderDegrees all wholeRank - firstOrderDegrees (all - fixed) reducedRank := by
  unfold projectedDegrees firstOrderDegrees
  omega

def removeColumns (j : Matrix) (start width : Nat) : Matrix :=
  j.map fun row => row.extract 0 start ++ row.extract (start + width)

structure RuleStatus where
  maxResidual : Float
  independentRank : Nat
  status : Status

structure EntityStatus where
  id : Id
  remaining : Nat
  status : Status

structure Evaluation where
  remaining : Nat
  rules : List RuleStatus
  entities : List EntityStatus
  status : Status

def classifyRule (errors : Vec) (lostRank totalRemaining : Nat) (tolerance : Float) :
    RuleStatus :=
  ⟨maxAbs errors, lostRank, classify true (maxAbs errors ≤ tolerance) (lostRank = 0) totalRemaining⟩

def referencedIds : Rule → List Id
  | .horizontal (.line id) | .vertical (.line id) | .segmentLength id _ | .diameter id _
  | .radius id _ | .angle (.arc id) _ | .ellipseAxis id _ _ | .ellipseAngle id _ => [id]
  | .horizontal (.points a b) | .vertical (.points a b) | .coincident a b
  | .distance a b _ | .horizontalDistance a b _ | .verticalDistance a b _ => [a.owner, b.owner]
  | .parallel a b | .perpendicular a b | .equalSegmentLength a b | .lineLineDistance a b _
  | .angle (.lines a b) _ => [a,b]
  | .tangent a b | .smoothJoin a b => [a.id,b.id]
  | .symmetric a b axis => [a.owner,b.owner,axis]
  | .regularPolygon ids => ids
  | .pointLineDistance p id _ | .pointOnLine p (.entity id) | .pointOnCircle p id
  | .midpoint p id => [p.owner,id]
  | .pointOnLine p (.offsetEdge offset source) => [p.owner,offset,source]
  | .fixed p => [p.owner]

-- 拘束が派生要素だけを直接参照していても、その残差は元図形の座標に依存することがある。
-- 成分の判定には、明示された参照先に加えて派生元も含める。
def touches (epsilon : Float) (rule : Rule) (rows : Matrix) (slot : Slot) : Bool :=
  (referencedIds rule).contains slot.id ||
    rows.any (fun row =>
      (row.extract slot.start (slot.start + (packEntity slot.template).size)).any
        (fun x => x.abs > epsilon))

-- 拘束ごとの状態は、その拘束の残差をまとめて取り除いたときのランク差で評価する。
-- 図形ごとの自由度は一次の変位を対象図形の座標に射影して数えるので、無関係な図形の自由度を含まない。
def evaluate (sketch : Sketch) (rules : List Rule) (x : Vec)
    (settings : Settings := {}) : Option Evaluation := do
  if !settings.valid then return ← none
  let blocks ← residualBlocks sketch.context rules x
  let j ← jacobian (fun p => (residualBlocks sketch.context rules p).map flatten)
    settings.differenceStep x
  let fullRank := rank j x.size settings.rankTolerance
  let remaining := firstOrderDegrees x.size fullRank
  let slots := sketch.slots.map fun slot =>
    let width := (packEntity slot.template).size
    let reduced := rank (removeColumns j slot.start width) (x.size - width) settings.rankTolerance
    (slot, projectedDegrees width fullRank reduced)
  let (_, reversed) := (rules.zip blocks).foldl (fun (start, report) (rule, errors) =>
    let stop := start + errors.size
    let without := j.extract 0 start ++ j.extract stop
    let lost := fullRank - rank without x.size settings.rankTolerance
    let related := slots.filter (fun (slot, _) => touches settings.rankTolerance rule (j.extract start stop) slot)
    let reportForRule := classifyRule errors lost (related.map Prod.snd).sum settings.tolerance
    (stop, (related.map (·.1.id), reportForRule) :: report)) (0, [])
  let reports := reversed.reverse
  let ruleStatuses := reports.map Prod.snd
  let entityStatuses := slots.map fun (slot, free) =>
    let related := reports.filterMap (fun (ids, r) => if ids.contains slot.id then some r.status else none)
    let state := classify true (!related.contains .conflicting) (related.contains .overConstrained) free
    { id := slot.id, remaining := free, status := state : EntityStatus }
  let global := classify true (!ruleStatuses.any (fun r => r.status = .conflicting)) false remaining
  return ⟨remaining, ruleStatuses, entityStatuses,
    aggregateStatuses (global :: ruleStatuses.map (·.status))⟩

theorem duplicate_horizontal_rows_do_not_remove_an_extra_degree :
    let sketch := sampleLine 10
    let horizontal : Rule := .horizontal (.line "edge")
    (match evaluate sketch [horizontal, horizontal] sketch.pack with
      | some report => report.remaining == 3 && report.status == .overConstrained &&
          report.rules.all (fun r => r.independentRank == 0)
      | none => false) = true := by native_decide

theorem conflicting_rule_is_classified_before_rank_check :
    ((classifyRule #[10] 0 0 0.000001).status == .conflicting) = true := by native_decide

theorem anchored_line_can_be_fully_constrained_despite_a_free_point :
    let base := sampleLine 10
    let sketch := { base with entities := base.entities ++ [("free", .point ⟨0, 0⟩)] }
    (match evaluate sketch anchoredLineRules sketch.pack with
      | some report =>
          report.remaining == 2 &&
          report.entities.map (·.remaining) == [0, 2] &&
          report.entities.map (·.status) == [.fullyConstrained, .underConstrained] &&
          report.rules.all (fun rule => rule.status == .fullyConstrained)
      | none => false) = true := by native_decide

end KawaCAD.DegreesOfFreedom

namespace KawaCAD.DegreesOfFreedom
open KawaCAD.Constraints

/-! ## 単純な拘束数え上げの旧モデル

これは現在の仕様や現行評価式ではなく、拘束ごとの固定減少量を足す旧方式を再現する。
独立性や拘束間の従属を表さないため、数値ランクを使う`evaluate`とは区別する。
-/

def naiveInitialDegrees : Entity S → Nat
  | .point _ => 2
  | .line _ | .centerLine _ => 4
  | .circle _ => 3
  | .arc .. | .ellipse _ => 5
  | .bezier .. => 8

def naiveArcEndpoint (entities : Id → Option (Entity S)) : PointTarget → Bool
  | .control id (.endpoint _) =>
      match entities id with
      | some (.arc ..) => true
      | _ => false
  | _ => false

def naiveReduction (entities : Id → Option (Entity S)) : Constraint S → Nat
  | .fixed target => if naiveArcEndpoint entities target then 1 else 2
  | .coincident a b =>
      if naiveArcEndpoint entities a || naiveArcEndpoint entities b then 1 else 2
  | .symmetric .. | .midpoint .. => 2
  | .smoothJoin .. => 3
  | .regularPolygon sides => 4 * (sides.length - 1)
  | .horizontal .. | .vertical .. | .parallel .. | .perpendicular .. | .tangent ..
  | .distance .. | .horizontalDistance .. | .verticalDistance .. | .pointLineDistance ..
  | .lineLineDistance .. | .pointOnLine .. | .pointOnCircle .. | .segmentLength ..
  | .angle .. | .diameter .. | .radius .. | .ellipseAxis .. | .ellipseAngle ..
  | .equalSegmentLength .. => 1

def naiveRemainingDegrees (entities : Id → Option (Entity S)) (component : List (Entity S))
    (satisfied : List (Constraint S)) : Nat :=
  (component.map naiveInitialDegrees).sum - (satisfied.map (naiveReduction entities)).sum

theorem naive_count_is_bounded_by_initial_count (entities : Id → Option (Entity S))
    (component : List (Entity S)) (rules : List (Constraint S)) :
    naiveRemainingDegrees entities component rules ≤ (component.map naiveInitialDegrees).sum := by
  exact Nat.sub_le _ _

theorem naive_count_saturates_on_anchored_dimensioned_line :
    let line : Entity Int := .line (⟨0, 0⟩, ⟨10, 0⟩)
    let entities := fun (_ : Id) => some line
    naiveRemainingDegrees entities [line] [
      .fixed (.control "line" (.endpoint .start)),
      .horizontal (.line "line"),
      .segmentLength "line" (.fixedMm 10)] = 0 := by
  decide

end KawaCAD.DegreesOfFreedom
