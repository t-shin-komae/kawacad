import spec.EditSpecification

/-!
# 派生図形を確定するときの回帰例

#268 の例では、2 mm 左へのオフセットを要求した文書に異なる候補を与える。
候補が有効な線分であることと、要求された派生図形であることを区別する。
-/

namespace KawaCAD.DerivedGeometryRegression
open Constraints EditSpecification

private def base : Segment Int := (⟨0,0⟩, ⟨10,0⟩)
private def shifted (height : Int) : Segment Int := (⟨0,height⟩, ⟨10,height⟩)
private def angles : Angles Int := ⟨fun _ => 0, fun _ => 1, 3⟩
private def definition : Derivation Int := ⟨[.entity "base"], .offset (.parameter "gap") .left []⟩

private def scene (gap height : Int) : Snapshot Int where
  entities := fun id => if id = "base" then some (.line base) else none
  derivedShapes := fun id => if id = "offset" then some [.line (shifted height)] else none
  offsetEdgeIndex := fun _ _ => none
  attachments := []
  parameters := fun id => if id = "gap" then some gap else none
  constraints := fun _ => none
  derivations := fun id => if id = "offset" then some definition else none

private def roots (n : Node) : Prop := n = .parameter "gap"

private theorem offset_affected : affected (scene 1 1) (scene 2 1) roots (.derived "offset") :=
  Or.inr ⟨.parameter "gap", rfl, .direct (Or.inr (Or.inr (Or.inr
    ⟨"offset", definition, rfl, by decide, rfl⟩)))⟩

private theorem valid_candidate :
    derivationResolves angles (scene 2 2) "offset" definition := by
  refine ⟨?_, ⟨2, [.line base], [.line (shifted 2)], rfl, by decide, rfl, by simp, ?_, rfl, ?_⟩⟩
  · intro node member
    simp [definition] at member
    subst node
    simp [nodeExists, scene]
  · intro shape member
    simp at member
    subst shape
    exact (by decide : (⟨0,2⟩ : Point Int) ≠ ⟨10,2⟩)
  · apply (DerivedSpecification.single_left_offset_iff _ _ _ _ _).2
    exact ⟨⟨rfl, rfl, by decide⟩, rfl⟩

theorem correct_offset_can_commit :
    CanCommit angles .parameter roots (scene 1 1) (scene 2 1) (scene 2 2) := by
  constructor
  · intro id shape h
    by_cases eq : id = "base" <;> simp [scene, eq] at h
    subst shape
    exact (by decide : (⟨0,0⟩ : Point Int) ≠ ⟨10,0⟩)
  · intros; rfl
  · intro id target h
    simp [scene] at h
  · intros
    rfl
  · intro id h
    have ne : id ≠ "offset" := fun eq => h (eq ▸ offset_affected)
    simp [scene, ne]
  · rfl
  · simp [scene]
  · simp [scene]
  · simp [scene]
  · simp [scene]
  · simp [scene]
  · simp [scene]
  · intro id item h
    by_cases eq : id = "offset" <;> simp [scene, eq] at h
    subst id
    subst item
    exact valid_candidate
  · intro id h
    by_cases eq : id = "offset" <;> simp [scene, eq] at h ⊢
  · intro id cycle
    have noPath : ∀ start finish, Affects (derivationDependency (scene 2 2)) start finish →
        start = .derived id → False := by
      intro start finish path
      induction path with
      | direct edge =>
        intro eq
        subst start
        obtain ⟨name, item, found, uses, _⟩ := edge
        by_cases eq : name = "offset" <;> simp [scene, eq] at found
        simp [← found, definition] at uses
      | next _ _ ih => exact ih
    exact noPath _ _ cycle rfl
  · intro _ _ _ h
    exact h
  · intro _ _ h
    exact h

private theorem bad_offset_cannot_commit (height : Int)
    (wrong : ¬ DerivedSpecification.lineOffset 2 base (shifted height)) :
    ¬ CanCommit angles .parameter roots (scene 1 1) (scene 2 1) (scene 2 height) := by
  intro accept
  obtain ⟨_, mm, source, shapes, amount, _, output, _, _, input, plausible⟩ :=
    accept.derivationsResolve "offset" definition rfl
  have amount' : (some 2 : Option Int) = some mm := amount
  have input' : (some [.line base] : Option (List (Entity Int))) = some source := input
  have mmEq := Option.some.inj amount'
  have sourceEq := Option.some.inj input'
  subst mm source
  have output' : some [.line (shifted height)] = some shapes := output
  have shapesEq := Option.some.inj output'
  subst shapes
  exact wrong ((DerivedSpecification.single_left_offset_iff _ _ _ _ _).1 plausible)

theorem wrong_distance_cannot_commit :
    ¬ CanCommit angles .parameter roots (scene 1 1) (scene 2 1) (scene 2 99) :=
  bad_offset_cannot_commit 99 fun h => (by decide : ¬ (9801 : Int) = 4) h.1.2.1

theorem wrong_side_cannot_commit :
    ¬ CanCommit angles .parameter roots (scene 1 1) (scene 2 1) (scene 2 (-2)) :=
  bad_offset_cannot_commit (-2) fun h => (by decide : ¬ 0 < (-40 : Int)) h.1.2.2

open DerivedSpecification (Span)
private def rationalAngles : Angles Rat := ⟨fun _ => 0, fun _ => 1, 3⟩
private def half : Rat := 1 / 2

private def nonuniformBezier : Span Rat := .bezier ⟨0,0⟩ ⟨1,0⟩ ⟨2,0⟩ ⟨10,0⟩

theorem nonuniform_straight_bezier_has_an_exact_offset :
    DerivedSpecification.curveOffset rationalAngles nonuniformBezier 2 (2/100) 0
      [.line (⟨0,2⟩, ⟨10,2⟩)] := by
  let along : Rat → Rat := fun t => (3*t + 7*t*t*t) / 10
  refine .span (v := 1) along (by decide) (by decide) (by native_decide) (by native_decide) ?_ ?_ .done
  · intro t w t0 tw _
    have wt : 0 ≤ w - t := by grind
    have w0 : 0 ≤ w := by grind
    have tt := Rat.mul_nonneg t0 t0
    have wt' := Rat.mul_nonneg w0 t0
    have ww := Rat.mul_nonneg w0 w0
    have sum : 0 ≤ 3 + 7*(w*w + w*t + t*t) := by grind
    have product := Rat.mul_nonneg wt sum
    dsimp [along]
    grind
  · intro t zero _
    have square := Rat.mul_nonneg zero zero
    have tangent : nonuniformBezier.tangent rationalAngles (0 + t * (1 - 0)) =
        ⟨1 + 7*t*t, 0⟩ := by
      simp only [nonuniformBezier, Span.tangent, DerivedSpecification.lerp, add, scale, sub, Point.mk.injEq]
      grind
    have position : nonuniformBezier.at rationalAngles (0 + t * (1 - 0)) =
        ⟨3*t + 7*t*t*t, 0⟩ := by
      simp only [nonuniformBezier, Span.at, DerivedSpecification.lerp, add, scale, sub, Point.mk.injEq]
      grind
    dsimp only
    rw [tangent, position]
    refine ⟨?_, ⟨⟨0,2⟩, ?_, ?_⟩⟩
    · simp only [direction, sub, dot]
      grind
    · change (1 + 7*t*t) * 0 + 0 * 2 = 0 ∧
        (0 : Rat)*0 + 2*2 = 2*2 ∧ 0 < ((1 + 7*t*t)*2 - 0*0)*2
      grind
    · simp only [DerivedSpecification.lerp, along, add, scale, sub, normSq, dot]
      grind

theorem reversed_bezier_offset_does_not_follow_the_source :
    ¬ DerivedSpecification.curveOffset rationalAngles nonuniformBezier 2 (2/100) 0
      [.line (⟨10,2⟩, ⟨0,2⟩)] := by
  intro fit
  cases fit with
  | span _ _ _ _ _ _ matched _ =>
    have aligned := (matched 0 (by decide) (by decide)).1
    simp only [Rat.zero_mul, Rat.add_zero] at aligned
    exact (by native_decide : ¬ 0 < dot (nonuniformBezier.tangent rationalAngles 0)
      (direction (⟨10,2⟩, ⟨0,2⟩))) aligned

private def crossingA : Span Rat := .line (⟨0,0⟩, ⟨4,4⟩)
private def crossingB : Span Rat := .line (⟨0,4⟩, ⟨4,0⟩)
private def bow : List (Span Rat) :=
  [crossingA, .line (⟨4,4⟩, ⟨0,4⟩), crossingB, .line (⟨4,0⟩, ⟨0,0⟩)]

/-- 端点をつないでも、離れた経路位置で中点が一致する輪郭は単純ではない。 -/
theorem crossing_contour_is_not_simple : ¬ DerivedSpecification.simple rationalAngles true bow := by
  intro h
  have crossing : crossingA.at rationalAngles half = crossingB.at rationalAngles half :=
    by native_decide
  have repeated := h (crossingA, 0) (by simp [bow, List.zipIdx_cons])
    (crossingB, 2) (by simp [bow, List.zipIdx_cons]) half half
    (by native_decide) (by native_decide) (by native_decide) (by native_decide) crossing
  exact (by native_decide : ¬ ((0 : Rat) + half = (2 : Rat) + half ∨
    (true = true ∧ (((0 : Rat) + half = 0 ∧ (2 : Rat) + half = (4 : Rat)) ∨
      ((2 : Rat) + half = 0 ∧ (0 : Rat) + half = (4 : Rat)))))) repeated

theorem disconnected_edges_are_rejected :
    ¬ DerivedSpecification.connected rationalAngles false
      [.line (⟨0,0⟩, ⟨4,0⟩), .line (⟨5,0⟩, ⟨5,4⟩)] := by
  intro h
  let a : Span Rat := .line (⟨0,0⟩, ⟨4,0⟩)
  let b : Span Rat := .line (⟨5,0⟩, ⟨5,4⟩)
  have endpoints := h.2 (a,b) (by change (a,b) ∈ [(a,b)]; simp)
  exact (by native_decide : a.at rationalAngles (1 : Rat) ≠ b.at rationalAngles 0) endpoints

theorem crossing_contour_cannot_be_an_inward_offset (source : List (Span Rat)) :
    ¬ DerivedSpecification.offsetPath rationalAngles .inward 1 (2 / 100) source bow :=
  fun accepted => crossing_contour_is_not_simple
    (DerivedSpecification.inward_offset_result_is_simple _ _ _ _ _ accepted)

private def quarterAngles : Angles Rat :=
  ⟨fun angle => if angle = -90 then -1 else 0, fun angle => if angle = 0 then 1 else 0, 3⟩

/-- 直角の前後を 1 mm ずつ切り詰め、半径 1 mm の円弧で接線接続する。 -/
theorem right_angle_fillet_satisfies_geometry :
    DerivedSpecification.fillet quarterAngles false 1
      [.line (⟨0,0⟩, ⟨10,0⟩), .line (⟨10,0⟩, ⟨10,10⟩)]
      [.line (⟨0,0⟩, ⟨9,0⟩), .arc ⟨⟨9,1⟩,1⟩ (-90) 90, .line (⟨10,1⟩, ⟨10,10⟩)] := by
  let a : Span Rat := .line (⟨0,0⟩, ⟨10,0⟩)
  let b : Span Rat := .line (⟨10,0⟩, ⟨10,10⟩)
  let p : Span Rat := .line (⟨0,0⟩, ⟨9,0⟩)
  let q : Span Rat := .line (⟨10,1⟩, ⟨10,10⟩)
  let c : Circle Rat := ⟨⟨9,1⟩,1⟩
  let round : Span Rat := .arc c (-90) 90
  let entry : DerivedSpecification.Section Rat := ⟨a, [p], [round]⟩
  let exit : DerivedSpecification.Section Rat := ⟨b, [q], []⟩
  refine ⟨[a,b], [p,round,q], [a,b], rfl, rfl, ?_, ?_, by simp, ?_⟩
  · refine ⟨[a,b], List.Perm.refl _, ?_, rfl, fun _ => rfl⟩
    intro pair member
    change pair ∈ [(a,a),(b,b)] at member
    simp only [List.mem_cons, List.not_mem_nil, or_false] at member
    rcases member with rfl | rfl <;> exact Or.inl rfl
  · refine Or.inl ⟨?_, by decide⟩
    intro piece member
    simp only [List.mem_cons, List.not_mem_nil, or_false] at member
    rcases member with rfl | rfl <;> trivial
  · refine ⟨⟨by simp, ?_⟩, ⟨by simp, ?_⟩, by simp,
      [entry,exit], rfl, rfl, ?_, ?_, ?_⟩
    · intro pair member
      change pair ∈ [(a,b)] at member
      simp only [List.mem_singleton] at member
      subst pair
      native_decide
    · intro pair member
      change pair ∈ [(p,round),(round,q)] at member
      simp only [List.mem_cons, List.not_mem_nil, or_false] at member
      rcases member with rfl | rfl <;> native_decide
    · intro item member
      change item ∈ [(entry,0),(exit,1)] at member
      simp only [List.mem_cons, List.not_mem_nil, or_false] at member
      rcases member with rfl | rfl
      · exact ⟨0, 9/10, p, by native_decide, by native_decide, by native_decide,
          rfl, by native_decide, rfl, congrArg Span.line (by native_decide)⟩
      · exact ⟨1/10, 1, q, by native_decide, by native_decide, by native_decide,
          by native_decide, rfl, rfl, congrArg Span.line (by native_decide)⟩
    · intro pair member
      change pair ∈ [(entry,exit)] at member
      simp only [List.mem_singleton] at member
      subst pair
      exact ⟨p, q, c, -90, 90, rfl, rfl, rfl, rfl,
        by native_decide, by native_decide, ⟨by native_decide, by native_decide⟩,
        ⟨by native_decide, by native_decide⟩⟩
    · intro _ last h
      have eq : exit = last := Option.some.inj h
      subst last
      rfl

end KawaCAD.DerivedGeometryRegression
