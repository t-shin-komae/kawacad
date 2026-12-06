import spec.Recalculation

/-!
# 残差に基づく数値求解の参考モデル

拘束ごとの残差を並べ、中心差分のヤコビ行列と減衰付きの更新を使って形状候補を探索する。
成功時には残差の許容範囲を検査する。予算内に収束しないときは、その結果から解の不存在を導かない。
-/

namespace KawaCAD.NumericalSolver
open KawaCAD.Constraints

abbrev Vec := Array Float
abbrev Matrix := Array Vec
abbrev XY := Point Float
abbrev Rule := Constraint Float

def radians (degrees : Float) : Float := degrees * (3.141592653589793 / 180)
def norm (p : XY) : Float := (normSq p).sqrt

def unit (p : XY) : Option XY :=
  let n := norm p
  if n.isFinite && n > 0.000000001 then some (scale (1 / n) p) else none

def xy (p : XY) : Vec := #[p.x, p.y]

def parallelError (first second : XY) : Option Vec := do
  let a ← unit first
  let b ← unit second
  return #[cross a b]

def smoothError (p q u v : XY) : Option Vec := do
  let first ← unit u
  let second ← unit v
  return xy (sub p q) ++ xy (add first second)

def lengthValue (c : Context Float) (value : Length Float) : Option Float := do
  let mm ← value.resolve c.parameter
  if mm.isFinite && mm > 0 then some mm else none

def sharedDirections (a b : Segment Float) : (XY × XY) × (XY × XY) :=
  let choices := [((a.1, a.2), (b.1, b.2)), ((a.1, a.2), (b.2, b.1)),
    ((a.2, a.1), (b.1, b.2)), ((a.2, a.1), (b.2, b.1))]
  choices.foldl (fun best next =>
    if normSq (sub next.1.1 next.2.1) < normSq (sub best.1.1 best.2.1) then next else best)
    ((a.1, a.2), (b.1, b.2))

def polygonErrors (c : Context Float) (ids : List Id) : Option Vec := do
  if !(ids.length == 5 || ids.length == 6 || ids.length == 8) ||
      ids.eraseDups.length != ids.length then none else
    let sides ← ids.mapM fun id => do
      let .line edge ← c.entity id | none
      return edge
    let first ← sides.head?
    let turns := sides.zip (sides.drop 1 ++ sides.take 1)
    let signedArea : Float := (sides.map (fun edge => cross edge.1 edge.2)).foldl (· + ·) 0
    let step := (if signedArea < 0 then -360 else 360) / Float.ofNat ids.length
    let expected := direction first
    let errors := turns.zipIdx |>.map fun ((edge, next), i) =>
      (xy (sub edge.2 next.1) ++
        (if i = 0 then #[] else
          xy (sub (direction edge) (rotate c (Float.ofNat i * step) expected))))
    return errors.foldl (· ++ ·) #[]

/-- 拘束1件分の残差を、mm、正規化した方向成分、ラジアンなどで表す。
    拘束ごとにまとめておくと、拘束状態の評価で1件分の残差を一括して除外できる。 -/
def residual (c : Context Float) : Rule → Option Vec
  | .coincident a b => do return xy (sub (← pointAt c a) (← pointAt c b))
  | .horizontal target => do
      let (p,q) ← orientationAt c target
      return #[q.y - p.y]
  | .vertical target => do
      let (p,q) ← orientationAt c target
      return #[q.x - p.x]
  | .parallel a b => do parallelError (direction (← lineAt c a)) (direction (← lineAt c b))
  | .perpendicular a b => do
      let u ← unit (direction (← lineAt c a))
      let v ← unit (direction (← lineAt c b))
      return #[dot u v]
  | .tangent a b => do
      let (lineKind, p, u) ← endpointAt c a
      let (arcKind, q, v) ← endpointAt c b
      if lineKind = .line ∧ arcKind = .arc then smoothError p q u v else none
  | .smoothJoin a b => do
      let (_, p, u) ← endpointAt c a
      let (kind, q, v) ← endpointAt c b
      if a.id ≠ b.id ∧ kind = .bezier then smoothError p q u v else none
  | .symmetric a b axis => do
      let p ← pointAt c a
      let q ← pointAt c b
      let line ← lineAt c axis
      let u ← unit (direction line)
      let midpoint := scale 0.5 (add p q)
      return #[cross u (sub midpoint line.1), dot u (sub q p)]
  | .regularPolygon sides => polygonErrors c sides
  | .distance a b value => do
      return #[norm (sub (← pointAt c a) (← pointAt c b)) - (← lengthValue c value)]
  | .horizontalDistance a b value => do
      return #[((← pointAt c a).x - (← pointAt c b).x).abs - (← lengthValue c value)]
  | .verticalDistance a b value => do
      return #[((← pointAt c a).y - (← pointAt c b).y).abs - (← lengthValue c value)]
  | .pointLineDistance p line value => do
      let edge ← lineAt c line
      let u ← unit (direction edge)
      return #[(cross u (sub (← pointAt c p) edge.1)).abs - (← lengthValue c value)]
  | .lineLineDistance a b value => do
      let l ← lineAt c a
      let r ← lineAt c b
      let u ← unit (direction l)
      let v ← unit (direction r)
      return #[cross u v, (cross u (sub r.1 l.1)).abs - (← lengthValue c value)]
  | .pointOnLine p line => do
      let edge ← supportedLine c line
      let u ← unit (direction edge)
      return #[cross u (sub (← pointAt c p) edge.1)]
  | .midpoint p id => do
      let .line (a,b) ← c.entity id | none
      if p.owner = id then none else
        return xy (sub (← pointAt c p) (scale 0.5 (add a b)))
  | .pointOnCircle p id => do
      let circle ← circleAt c id <|> c.offsetCircle id
      return #[norm (sub (← pointAt c p) circle.center) - circle.radius]
  | .segmentLength line value => do
      return #[norm (direction (← lineAt c line)) - (← lengthValue c value)]
  | .angle (.lines a b) degrees => do
      let ((p, pFar), (q, qFar)) := sharedDirections (← lineAt c a) (← lineAt c b)
      let u ← unit (sub pFar p)
      let v ← unit (sub qFar q)
      return xy (sub p q) ++ xy (sub (rotate c degrees u) v)
  | .angle (.arc id) degrees => do
      let .arc _ _ sweep ← c.entity id | none
      return #[radians (sweep - degrees)]
  | .fixed p => do return xy (sub (← pointAt c p) (← c.fixedBefore p))
  | .diameter id value => do
      return #[2 * (← circleAt c id).radius - (← lengthValue c value)]
  | .radius id value => do return #[(← radiusAt c id) - (← lengthValue c value)]
  | .ellipseAxis id axis value => do
      return #[(← ellipseAt c id).length axis - (← lengthValue c value)]
  | .ellipseAngle id degrees => do
      let ellipse ← ellipseAt c id
      return #[(radians (ellipse.angleDegrees - degrees)).sin]
  | .equalSegmentLength a b => do
      return #[norm (direction (← lineAt c a)) - norm (direction (← lineAt c b))]

def residualBlocks (context : Vec → Option (Context Float)) (rules : List Rule)
    (x : Vec) : Option (List Vec) := do
  let c ← context x
  let blocks ← rules.mapM (residual c)
  if blocks.all (·.all Float.isFinite) then some blocks else none

def flatten (blocks : List Vec) : Vec := blocks.foldl (· ++ ·) #[]

/-- 変数を一つずつ正負に微小変更し、中心差分で残差の偏微分を近似する。摂動後の図形で残差を計算できなければ、この計算は失敗する。 -/
def jacobian (f : Vec → Option Vec) (step : Float) (x : Vec) : Option Matrix := do
  let baseline ← f x
  let mut rows := Array.replicate baseline.size (Array.replicate x.size 0)
  for j in [:x.size] do
    let h := step * max 1 x[j]!.abs
    let plus ← f (x.set! j (x[j]! + h))
    let minus ← f (x.set! j (x[j]! - h))
    if plus.size != baseline.size || minus.size != baseline.size then return ← none
    for i in [:baseline.size] do
      rows := rows.modify i fun row => row.set! j ((plus[i]! - minus[i]!) / (2 * h))
  if rows.all (·.all Float.isFinite) then some rows else none

structure Echelon where
  rows : Matrix
  pivots : Array Nat
  deriving Inhabited

-- 部分ピボット選択付きのガウス・ジョルダン消去法。
-- 右辺を表す追加列は行基本変形に含めるが、ピボット列は変数に対応する先頭の columns 列に限る。
def eliminate (input : Matrix) (columns : Nat) (epsilon : Float) : Echelon := Id.run do
  let mut rows := input
  let mut pivots := #[]
  for col in [:columns] do
    let top := pivots.size
    if top < rows.size then
      let mut best := top
      for i in [top:rows.size] do
        if rows[best]![col]!.abs < rows[i]![col]!.abs then best := i
      if rows[best]![col]!.abs > epsilon then
        rows := rows.swapIfInBounds top best
        let pivot := rows[top]!
        let normalized := pivot.map (· / pivot[col]!)
        rows := rows.set! top normalized
        for i in [:rows.size] do
          if i != top then
            let original := rows[i]!
            rows := rows.set! i (original.mapIdx fun j value => value - original[col]! * normalized[j]!)
        pivots := pivots.push col
  return ⟨rows, pivots⟩

def l2Sq (xs : Vec) : Float := xs.foldl (fun total x => total + x*x) 0
def maxAbs (xs : Vec) : Float := xs.foldl (fun best x => max best x.abs) 0

def dampedStep (j : Matrix) (r : Vec) (n : Nat) (damping : Float) : Option Vec := do
  let columnDot := fun a b => j.foldl (fun total row => total + row[a]! * row[b]!) (0 : Float)
  let augmented := (Array.range n).map fun a =>
    let row := (Array.range n).map fun b => columnDot a b + (if a = b then damping else 0)
    let rhs := (Array.range r.size).foldl (fun total i => total - j[i]![a]! * r[i]!) 0
    row.push rhs
  let reduced := eliminate augmented n 0.000000000000001
  if reduced.pivots.size = n then some (reduced.rows.map (·[n]!)) else none

structure Settings where
  tolerance : Float := 0.000001
  differenceStep : Float := 0.00001
  rankTolerance : Float := 0.0000001
  maxIterations : Nat := 80

def Settings.valid (s : Settings) : Bool :=
  [s.tolerance, s.differenceStep, s.rankTolerance].all (fun n => n.isFinite && n > 0)

inductive Result where
  | solved (coordinates : Vec) (maxResidual : Float)
  | invalid
  | didNotConverge (coordinates : Vec) (maxResidual : Float)

/-- 残差の許容差を満たす候補を成功として返す。残差を改善できないときは減衰を強めて再試行し、
    許容差を満たす前に反復回数を使い切った場合は未収束を返す。 -/
def search (f : Vec → Option Vec) (settings : Settings) :
    Nat → Float → Vec → Result
  | fuel, damping, x =>
    match f x with
    | none => .invalid
    | some errors =>
      if maxAbs errors ≤ settings.tolerance then .solved x (maxAbs errors)
      else match fuel with
      | 0 => .didNotConverge x (maxAbs errors)
      | remaining + 1 =>
        match (jacobian f settings.differenceStep x).bind
          (fun j => dampedStep j errors x.size damping) with
        | none => search f settings remaining (10 * damping) x
        | some delta =>
          let candidate := x.mapIdx (fun i value => value + delta[i]!)
          match f candidate with
          | some better =>
            if l2Sq better < l2Sq errors then
              search f settings remaining (max 0.00000000001 (damping / 3)) candidate
            else search f settings remaining (10 * damping) x
          | none => search f settings remaining (10 * damping) x

theorem successful_search_checks_residual_bound (f : Vec → Option Vec) (settings : Settings)
    (fuel : Nat) (damping : Float) (start coordinates : Vec) (reported : Float)
    (success : search f settings fuel damping start = .solved coordinates reported) :
    ∃ errors, f coordinates = some errors ∧ reported = maxAbs errors ∧
      maxAbs errors ≤ settings.tolerance := by
  induction fuel generalizing damping start with
  | zero =>
    rw [search.eq_1] at success
    dsimp only at success
    split at success
    · contradiction
    · rename_i errors found
      split at success
      · rename_i within
        cases success
        exact ⟨errors, found, rfl, within⟩
      · contradiction
  | succ fuel ih =>
    rw [search.eq_1] at success
    dsimp only at success
    split at success
    · contradiction
    · rename_i errors found
      split at success
      · rename_i within
        cases success
        exact ⟨errors, found, rfl, within⟩
      · split at success
        · exact ih _ _ success
        · split at success
          · split at success <;> exact ih _ _ success
          · exact ih _ _ success

def solve (context : Vec → Option (Context Float)) (rules : List Rule) (x : Vec)
    (settings : Settings := {}) : Result :=
  if !settings.valid then .invalid else
    search (fun positions => (residualBlocks context rules positions).map flatten)
      settings settings.maxIterations 0.001 x

def succeeded (result : Result) : Bool :=
  match result with | .solved .. => true | _ => false

-- 初期図形の種類と順序から、変数ベクトルの成分配置を決める。
-- 求解時には位置、寸法、円弧や楕円の角度を独立に変更できる。
def packEntity : Entity Float → Vec
  | .point p => xy p
  | .line (p,q) | .centerLine (p,q) => xy p ++ xy q
  | .circle c => xy c.center ++ #[c.radius]
  | .arc c start sweep => xy c.center ++ #[c.radius, start, sweep]
  | .bezier a b c d => xy a ++ xy b ++ xy c ++ xy d
  | .ellipse e => xy e.center ++ #[e.firstAxis, e.secondAxis, e.angleDegrees]

def pointIn (x : Vec) (i : Nat) : XY := ⟨x[i]!, x[i+1]!⟩

def unpackEntity (x : Vec) (i : Nat) : Entity Float → Entity Float
  | .point _ => .point (pointIn x i)
  | .line _ => .line (pointIn x i, pointIn x (i+2))
  | .centerLine _ => .centerLine (pointIn x i, pointIn x (i+2))
  | .circle _ => .circle ⟨pointIn x i, x[i+2]!⟩
  | .arc .. => .arc ⟨pointIn x i, x[i+2]!⟩ x[i+3]! x[i+4]!
  | .bezier .. => .bezier (pointIn x i) (pointIn x (i+2)) (pointIn x (i+4)) (pointIn x (i+6))
  | .ellipse _ => .ellipse ⟨pointIn x i, x[i+2]!, x[i+3]!, x[i+4]!⟩

def validEntity : Entity Float → Bool
  | .point _ => true
  | .line edge | .centerLine edge => norm (direction edge) > 0.000000001
  | .circle c => c.radius > 0.000000001
  | .arc c _ sweep => c.radius > 0.000000001 && sweep.abs > 0.000000001
  | .bezier a b c d => norm (sub a b) > 0.000000001 && norm (sub c d) > 0.000000001
  | .ellipse e => e.firstAxis > 0.000000001 && e.secondAxis > 0.000000001

structure Slot where
  id : Id
  template : Entity Float
  start : Nat

structure Sketch where
  entities : List (Id × Entity Float)
  parameters : Id → Option Float
  fixedAnchors : PointTarget → Option XY
  offsetLine : (Id → Option (Entity Float)) → Id → Id → Option (Segment Float) := fun _ _ _ => none
  offsetCircle : (Id → Option (Entity Float)) → Id → Option (Circle Float) := fun _ _ => none

def Sketch.pack (sketch : Sketch) : Vec :=
  flatten (sketch.entities.map (fun (_, e) => packEntity e))

def Sketch.slots (sketch : Sketch) : List Slot :=
  let (_, filled) := sketch.entities.foldl
    (fun (start, slots) (id, entity) =>
      (start + (packEntity entity).size, ⟨id, entity, start⟩ :: slots))
    (0, [])
  filled.reverse

def Sketch.context (sketch : Sketch) (x : Vec) : Option (Context Float) := do
  let ids := sketch.entities.map Prod.fst
  if ids.eraseDups.length != ids.length || x.size != sketch.pack.size || !x.all Float.isFinite then none else
    let values := sketch.slots.map fun slot => (slot.id, unpackEntity x slot.start slot.template)
    if !values.all (fun (_, entity) => validEntity entity) then none else
      let lookup := fun id => (values.find? (fun pair => pair.1 = id)).map Prod.snd
      return {
        entity := lookup
        offsetLine := sketch.offsetLine lookup
        offsetCircle := sketch.offsetCircle lookup
        parameter := sketch.parameters
        fixedBefore := sketch.fixedAnchors
        sinDegrees := fun a => (radians a).sin
        cosDegrees := fun a => (radians a).cos }

def Sketch.solve (sketch : Sketch) (rules : List Rule) (settings : Settings := {}) : Result :=
  KawaCAD.NumericalSolver.solve sketch.context rules sketch.pack settings

def sampleLine (length : Float) : Sketch where
  entities := [("edge", .line (⟨0, 0⟩, ⟨10, 0⟩))]
  parameters := fun id => if id = "length" then some length else none
  fixedAnchors := fun target =>
    if target = .control "edge" (.endpoint .finish) then some ⟨10, 0⟩ else none

def anchoredLineRules : List Rule :=
  [.fixed (.control "edge" (.endpoint .finish)), .horizontal (.line "edge"),
    .segmentLength "edge" (.parameter "length")]

theorem ellipse_axis_parameter_can_cross_the_other_axis :
    let center := PointTarget.control "ellipse" .center
    let sketch : Sketch := {
      entities := [("ellipse", .ellipse ⟨⟨10,20⟩, 60, 30, 30⟩)]
      parameters := fun id => if id = "p" then some 70 else none
      fixedAnchors := fun target => if target = center then some ⟨10,20⟩ else none }
    (match sketch.solve [.fixed center, .ellipseAxis "ellipse" .first (.fixedMm 60),
      .ellipseAxis "ellipse" .second (.parameter "p"), .ellipseAngle "ellipse" 210] with
    | .solved coords _ =>
        (coords[0]! - 10).abs < 0.00001 && (coords[1]! - 20).abs < 0.00001 &&
        (coords[2]! - 60).abs < 0.00001 && (coords[3]! - 70).abs < 0.00001 &&
        (coords[4]! - 30).abs < 0.00001
    | _ => false) = true := by native_decide

theorem resizing_line_can_keep_fixed_end :
    (match (sampleLine 20).solve anchoredLineRules with
      | .solved p residual => (p[0]! + 10).abs < 0.00001 &&
                              (p[2]! - 10).abs < 0.00001 && residual < 0.000001
      | _ => false) = true := by native_decide

theorem incompatible_fixed_positions_cannot_meet_residual_tolerance :
    (match search (fun x => some #[x[0]!, x[0]! - 10]) { maxIterations := 12 } 12 0.001 #[0] with
      | .didNotConverge .. => true
      | _ => false) = true := by native_decide

end KawaCAD.NumericalSolver
