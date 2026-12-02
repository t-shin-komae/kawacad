//! 駆動寸法で維持する位置関係と、別の側しか成立しない場合の判定。

use super::*;

/// プレビューで説明する位置関係の種類。
#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub enum SideChangeKind {
    /// 点が基準線をまたぐ。
    PointLineDistance,
    /// 2点の左右が入れ替わる。
    HorizontalDistance,
    /// 2点の上下が入れ替わる。
    VerticalDistance,
    /// 円の中心が固定した2点を結ぶ直線をまたぐ。
    CircleCenter,
}

/// 利用者に示す変更前と変更後の相対位置。
#[derive(Debug, Clone, PartialEq, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SideChange {
    /// 位置関係の種類。
    pub kind: SideChangeKind,
    /// 対象が丸穴の中心かどうか。
    pub is_round_hole_center: bool,
    /// 変更後の基準線。
    pub reference: LineSegment,
    /// 変更前の基準線。
    pub previous_reference: LineSegment,
    /// 変更前の対象座標。
    pub before: Point2,
    /// 変更後の対象座標。
    pub after: Point2,
}

struct Side {
    kind: SideChangeKind,
    point: ConstraintTarget,
    reference: Reference,
    rule_id: Option<String>,
}

enum Reference {
    Line(ConstraintTarget),
    Axis(ConstraintTarget, bool),
    Chord(ConstraintTarget, ConstraintTarget),
}

impl Side {
    fn geometry(&self, entities: &[Entity]) -> Option<(LineSegment, Point2)> {
        let point = point_for_target(entities, &self.point).ok()?;
        let reference = match &self.reference {
            Reference::Line(line) => line_for_entity_target(entities, line).ok()?,
            Reference::Axis(anchor, horizontal) => {
                let a = point_for_target(entities, anchor).ok()?;
                // The left normals point in the direction of increasing X or Y.
                let b = if *horizontal {
                    Point2::new(a.x_mm, a.y_mm - 1.)
                } else {
                    Point2::new(a.x_mm + 1., a.y_mm)
                };
                LineSegment::new(a, b)
            }
            Reference::Chord(a, b) => LineSegment::new(
                point_for_target(entities, a).ok()?,
                point_for_target(entities, b).ok()?,
            ),
        };
        (reference.length_mm() > GEOMETRY_EPSILON_MM).then_some((reference, point))
    }

    fn change(&self, before: &[Entity], after: &[Entity]) -> Option<SideChange> {
        let (old_reference, old) = self.geometry(before)?;
        let (reference, new) = self.geometry(after)?;
        let old_side = signed_point_line_distance(old, old_reference);
        let new_side = signed_point_line_distance(new, reference);
        (old_side.abs() > GEOMETRY_EPSILON_MM
            && new_side.abs() > GEOMETRY_EPSILON_MM
            && old_side.signum() != new_side.signum())
        .then_some(SideChange {
            kind: self.kind,
            is_round_hole_center: false,
            reference,
            previous_reference: old_reference,
            before: old,
            after: new,
        })
    }

    fn reference_is_fixed(&self, rules: &[Constraint]) -> bool {
        match &self.reference {
            Reference::Axis(anchor, _) => fixed(rules, anchor),
            Reference::Chord(a, b) => fixed(rules, a) && fixed(rules, b),
            Reference::Line(line) => {
                [ControlPointKind::Start, ControlPointKind::End]
                    .iter()
                    .all(|&point| {
                        fixed(
                            rules,
                            &ConstraintTarget::ControlPoint {
                                entity_id: constraint_target_entity_id(line).to_owned(),
                                point,
                            },
                        )
                    })
            }
        }
    }

    fn fixed_support(
        &self,
        doc: &ProjectDocument,
        rules: &[Constraint],
    ) -> Option<(LineSegment, f64)> {
        let rule_id = self.rule_id.as_ref()?;
        let rule = rules.iter().find(|rule| &rule.id == rule_id)?;
        let (reference, _) = self.geometry(&doc.entities)?;
        if !self.reference_is_fixed(rules) {
            return None;
        }
        let distance =
            resolve_length_value_mm(&doc.parameters, rule.value.as_ref(), "dimension").ok()?;
        Some((reference, distance))
    }

    fn fixed_distances(&self, doc: &ProjectDocument, rules: &[Constraint]) -> Vec<(Point2, f64)> {
        rules
            .iter()
            .filter(|rule| rule.kind == ConstraintKind::Distance)
            .filter_map(|rule| {
                let [a, b] = rule.targets.as_slice() else {
                    return None;
                };
                let anchor = if a == &self.point {
                    b
                } else if b == &self.point {
                    a
                } else {
                    return None;
                };
                if !fixed(rules, anchor) {
                    return None;
                }
                Some((
                    point_for_target(&doc.entities, anchor).ok()?,
                    resolve_length_value_mm(&doc.parameters, rule.value.as_ref(), "dimension")
                        .ok()?,
                ))
            })
            .collect()
    }

    // The distance from a fixed anchor to the old-side support line
    // is a lower bound on the distance to every point on that side.
    fn excludes_side(
        &self,
        doc: &ProjectDocument,
        rules: &[Constraint],
        reference: LineSegment,
        signed: f64,
    ) -> bool {
        self.fixed_distances(doc, rules)
            .iter()
            .any(|(anchor, radius)| {
                (signed - signed_point_line_distance(*anchor, reference)).abs()
                    > radius + 8. * GEOMETRY_EPSILON_MM
            })
    }

    fn old_side_is_impossible(&self, doc: &ProjectDocument, rules: &[Constraint]) -> bool {
        let Some((reference, distance)) = self.fixed_support(doc, rules) else {
            return false;
        };
        let Ok(point) = point_for_target(&doc.entities, &self.point) else {
            return false;
        };
        let signed = signed_point_line_distance(point, reference).signum() * distance;
        self.excludes_side(doc, rules, reference, signed)
    }
}

fn fixed(rules: &[Constraint], target: &ConstraintTarget) -> bool {
    rules.iter().any(|r| {
        r.kind == ConstraintKind::Fixed && matches!(r.targets.as_slice(), [p] if p == target)
    })
}

pub(super) struct SideSelection {
    sides: Vec<Side>,
}

impl SideSelection {
    pub(super) fn new(doc: &ProjectDocument, rules: &[Constraint]) -> Self {
        let mut sides = Vec::new();
        let mut circle_points = std::collections::BTreeMap::<_, Vec<_>>::new();
        for rule in rules {
            // Adding a constraint does not establish a previous branch.
            if !doc.constraints.iter().any(|old| {
                old.id == rule.id && old.kind == rule.kind && old.targets == rule.targets
            }) {
                continue;
            }
            let [a, b] = rule.targets.as_slice() else {
                continue;
            };
            let (kind, point, reference) = match rule.kind {
                ConstraintKind::PointLineDistance => {
                    let (point, line) = if line_for_entity_target(&doc.entities, b).is_ok() {
                        (a, b)
                    } else {
                        (b, a)
                    };
                    (
                        SideChangeKind::PointLineDistance,
                        point,
                        Reference::Line(line.clone()),
                    )
                }
                ConstraintKind::HorizontalDistance | ConstraintKind::VerticalDistance => {
                    let horizontal = rule.kind == ConstraintKind::HorizontalDistance;
                    let kind = if horizontal {
                        SideChangeKind::HorizontalDistance
                    } else {
                        SideChangeKind::VerticalDistance
                    };
                    (kind, b, Reference::Axis(a.clone(), horizontal))
                }
                ConstraintKind::PointOnCircle
                    if fixed(rules, a) && circle_for_entity_target(&doc.entities, b).is_ok() =>
                {
                    circle_points
                        .entry(constraint_target_entity_id(b))
                        .or_default()
                        .push(a);
                    continue;
                }
                _ => continue,
            };
            sides.push(Side {
                kind,
                point: point.clone(),
                reference,
                rule_id: Some(rule.id.clone()),
            });
        }
        for (circle, points) in &mut circle_points {
            points.sort_by_key(|point| constraint_target_id(point));
            for (index, a) in points.iter().enumerate() {
                for b in &points[index + 1..] {
                    sides.push(Side {
                        kind: SideChangeKind::CircleCenter,
                        point: ConstraintTarget::ControlPoint {
                            entity_id: circle.to_string(),
                            point: ControlPointKind::Center,
                        },
                        reference: Reference::Chord((*a).clone(), (*b).clone()),
                        rule_id: None,
                    });
                }
            }
        }
        Self { sides }
    }

    pub(super) fn impossible_rule(
        &self,
        doc: &ProjectDocument,
        rules: &[Constraint],
    ) -> Option<String> {
        self.sides.iter().find_map(|side| {
            let (reference, mm) = side.fixed_support(doc, rules)?;
            if side.excludes_side(doc, rules, reference, mm)
                && side.excludes_side(doc, rules, reference, -mm)
            {
                return side.rule_id.clone();
            }
            None
        })
    }

    pub(super) fn intersection_seeds(
        &self,
        doc: &ProjectDocument,
        rules: &[Constraint],
    ) -> Vec<(&ConstraintTarget, Point2)> {
        let mut seeds = Vec::new();
        for side in &self.sides {
            let Some((reference, mm)) = side.fixed_support(doc, rules) else {
                continue;
            };
            let axis = direction(reference);
            for (anchor, radius) in side.fixed_distances(doc, rules) {
                let clearance = signed_point_line_distance(anchor, reference);
                for signed in [mm, -mm] {
                    let gap = signed - clearance;
                    if gap.abs() > radius {
                        continue;
                    }
                    let along = ((radius - gap.abs()) * (radius + gap.abs())).sqrt();
                    for distance in [along, -along] {
                        seeds.push((
                            &side.point,
                            Point2::new(
                                anchor.x_mm - gap * axis.y_mm + distance * axis.x_mm,
                                anchor.y_mm + gap * axis.x_mm + distance * axis.y_mm,
                            ),
                        ));
                    }
                }
            }
        }
        seeds
    }

    pub(super) fn changes(&self, before: &ProjectDocument, after: &[Entity]) -> Vec<SideChange> {
        self.sides
            .iter()
            .filter_map(|side| {
                let mut change = side.change(&before.entities, after)?;
                if let ConstraintTarget::ControlPoint {
                    entity_id,
                    point: ControlPointKind::Center,
                } = &side.point
                {
                    change.is_round_hole_center = before
                        .round_holes()
                        .iter()
                        .any(|hole| &hole.entity_id == entity_id);
                }
                Some(change)
            })
            .collect()
    }

    pub(super) fn preserves(&self, before: &[Entity], after: &[Entity]) -> bool {
        !self
            .sides
            .iter()
            .any(|side| side.change(before, after).is_some())
    }

    pub(super) fn proven_change(
        &self,
        doc: &ProjectDocument,
        rules: &[Constraint],
        entities: &[Entity],
    ) -> bool {
        self.sides.iter().any(|side| {
            side.change(&doc.entities, entities).is_some()
                && side.old_side_is_impossible(doc, rules)
        })
    }
}

pub(super) fn driving_edit(command: &DocumentCommand) -> bool {
    match command {
        DocumentCommand::SetConstraintValue { .. }
        | DocumentCommand::SetConstraintParameter { .. }
        | DocumentCommand::SetParameterValue { .. }
        | DocumentCommand::UpdateParameter(_)
        | DocumentCommand::DeleteParameter { .. } => true,
        DocumentCommand::UpdateConstraint(rule) => rule.value.is_some(),
        DocumentCommand::Compound(commands) => commands.iter().any(driving_edit),
        _ => false,
    }
}
