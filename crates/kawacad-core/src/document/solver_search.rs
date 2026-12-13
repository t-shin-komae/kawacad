use super::*;

pub(super) enum Search {
    Unsupported,
    Unresolved,
    Contradiction,
    ImpossibleSide(String),
    Solved(Vec<Entity>),
}

const BASIC_RULES: &[ConstraintKind] = &[
    ConstraintKind::Fixed,
    ConstraintKind::Coincident,
    ConstraintKind::Distance,
    ConstraintKind::HorizontalDistance,
    ConstraintKind::VerticalDistance,
    ConstraintKind::Horizontal,
    ConstraintKind::Vertical,
    ConstraintKind::PointOnLine,
    ConstraintKind::PointOnCircle,
    ConstraintKind::PointLineDistance,
    ConstraintKind::Midpoint,
    ConstraintKind::SegmentLength,
    ConstraintKind::Parallel,
    ConstraintKind::Perpendicular,
    ConstraintKind::Angle,
    ConstraintKind::Radius,
    ConstraintKind::Diameter,
    ConstraintKind::EllipseFirstAxis,
    ConstraintKind::EllipseSecondAxis,
    ConstraintKind::EllipseAngle,
];

pub(super) fn search(
    document: &ProjectDocument,
    parameters: &[Parameter],
    before: &[Entity],
    constraints: &[Constraint],
    candidate: Option<&[Entity]>,
    side: Option<&shape_selection::SideSelection>,
    expand_search: bool,
) -> Search {
    let driving = side.is_some();
    let mut working = document.clone();
    working.parameters = parameters.to_vec();
    if expand_search {
        working.constraints = constraints.to_vec();
    }
    working.entities = if driving {
        before
    } else {
        candidate.unwrap_or(before)
    }
    .to_vec();
    let dependencies = constraints
        .iter()
        .map(|rule| rule_entity_ids(document, rule, expand_search))
        .collect::<Vec<_>>();
    let mut affected = BTreeSet::new();
    for (rule, ids) in constraints.iter().zip(&dependencies) {
        if !constraint_is_satisfied(&working, rule)
            || fixed_target_moved(rule, before, &working.entities)
        {
            affected.extend(ids.iter().copied());
        }
    }
    working.entities = candidate.unwrap_or(before).to_vec();
    loop {
        let count = affected.len();
        for ids in &dependencies {
            if !affected.is_disjoint(ids) {
                affected.extend(ids.iter().copied());
            }
        }
        if affected.len() == count {
            break;
        }
    }
    let mut rules = constraints
        .iter()
        .zip(&dependencies)
        .filter(|(_, ids)| !affected.is_disjoint(ids))
        .map(|(rule, _)| rule)
        .collect::<Vec<_>>();
    rules.sort_by(|a, b| a.id.cmp(&b.id));
    if rules.is_empty()
        || (!expand_search && rules.iter().any(|rule| !BASIC_RULES.contains(&rule.kind)))
    {
        return Search::Unsupported;
    }

    // Preserve the existing successful projection in independent components.
    for (entity, original) in working.entities.iter_mut().zip(before) {
        if affected.contains(original.id.as_str()) {
            *entity = original.clone();
        }
    }
    let mut targets = Vec::new();
    let mut arcs = Vec::new();
    let mut entities = working
        .entities
        .iter()
        .enumerate()
        .filter(|(_, e)| affected.contains(e.id.as_str()))
        .collect::<Vec<_>>();
    entities.sort_by(|(_, a), (_, b)| a.id.cmp(&b.id));
    for (index, entity) in entities {
        match entity.kind {
            EntityKind::Point(_) => targets.push(ConstraintTarget::Entity(entity.id.clone())),
            EntityKind::LineSegment(_) | EntityKind::CenterLine(_) => {
                targets.push(control(entity, ControlPointKind::Start));
                targets.push(control(entity, ControlPointKind::End));
            }
            EntityKind::Circle(_) => targets.push(control(entity, ControlPointKind::Center)),
            EntityKind::Ellipse(_) if expand_search => {
                targets.push(control(entity, ControlPointKind::Center));
            }
            EntityKind::CubicBezier(_) if expand_search => {
                for point in [
                    ControlPointKind::Start,
                    ControlPointKind::End,
                    ControlPointKind::StartHandle,
                    ControlPointKind::EndHandle,
                ] {
                    targets.push(control(entity, point));
                }
            }
            EntityKind::Arc(_) => {
                targets.push(control(entity, ControlPointKind::Center));
                let sweep_driven = rules.iter().any(|rule| {
                    rule.kind == ConstraintKind::Angle
                        && matches!(rule.targets.as_slice(), [ConstraintTarget::Entity(id)] if id == &entity.id)
                });
                arcs.push((index, sweep_driven));
            }
            _ => return Search::Unsupported,
        }
    }
    let is_fixed = |target: &ConstraintTarget| {
        rules.iter().any(|rule| {
            rule.kind == ConstraintKind::Fixed && rule.targets.as_slice() == [target.clone()]
        })
    };
    targets.retain(|target| !is_fixed(target));
    let fixed_distances = fixed_distances(&rules, &working, is_fixed);
    if has_incompatible_equations(&rules, &working, is_fixed)
        || fixed_distances.iter().enumerate().any(|(index, first)| {
            fixed_distances[..index]
                .iter()
                .any(|second| first.incompatible_with(second))
        })
    {
        return Search::Contradiction;
    }
    // At tangency there is a unique intersection, while the numerical
    // distance residual is flat in the perpendicular direction.
    for (index, first) in fixed_distances.iter().enumerate() {
        for second in &fixed_distances[..index] {
            if let Some(point) = first.tangent_to(second) {
                if targets.contains(first.target)
                    && set_point_for_target(&mut working.entities, first.target, point).is_ok()
                {
                    targets.retain(|target| target != first.target);
                }
            }
        }
    }
    let joints = rules
        .iter()
        .map(|rule| Joints {
            angle: shared_angle_endpoints(before, rule),
            tangent: (rule.kind == ConstraintKind::Tangent)
                .then(|| tangent_targets_from_document(&working, rule).ok())
                .flatten(),
        })
        .collect::<Vec<_>>();
    let uses_offsets = rules.iter().any(|rule| {
        rule.targets.iter().any(|target| {
            document
                .derived_element(constraint_target_entity_id(target))
                .is_some()
        })
    });
    for rule in &rules {
        let drives_shape = matches!(
            rule.kind,
            ConstraintKind::Radius
                | ConstraintKind::Diameter
                | ConstraintKind::EllipseFirstAxis
                | ConstraintKind::EllipseSecondAxis
                | ConstraintKind::EllipseAngle
        ) || (rule.kind == ConstraintKind::Angle && rule.targets.len() == 1);
        if drives_shape
            && apply_constraint_effect_to_entities(parameters, &mut working.entities, rule).is_err()
        {
            return Search::Unsupported;
        }
    }
    let mut start = targets
        .iter()
        .filter_map(|target| point_for_target(&working.entities, target).ok())
        .flat_map(|p| [p.x_mm, p.y_mm])
        .collect::<Vec<_>>();
    let coordinate_count = targets.len() * 2;
    if start.len() != coordinate_count {
        return Search::Unsupported;
    }
    for &(index, sweep_driven) in &arcs {
        if let EntityKind::Arc(arc) = working.entities[index].kind {
            start.push(arc.start_angle_rad);
            if !sweep_driven {
                start.push(arc.sweep_angle_rad);
            }
        }
    }
    if uses_offsets && !expand_search {
        return Search::Unsupported;
    }
    let materialize = |values: &[f64]| -> Option<Vec<Entity>> {
        let mut entities = working.entities.clone();
        for (target, values) in targets.iter().zip(values.chunks_exact(2)) {
            set_point_for_target(&mut entities, target, Point2::new(values[0], values[1])).ok()?;
        }
        let mut angles = values[coordinate_count..].iter().copied();
        for &(index, sweep_driven) in &arcs {
            if let EntityKind::Arc(arc) = &mut entities[index].kind {
                arc.start_angle_rad = angles.next()?;
                if !sweep_driven {
                    arc.sweep_angle_rad = angles.next()?;
                }
                entities[index].validate().ok()?;
            }
        }
        Some(entities)
    };
    let evaluate = |values: &[f64]| -> Option<Vec<f64>> {
        let entities = materialize(values)?;
        let mut errors = Vec::new();
        let derived_document = uses_offsets.then(|| {
            let mut doc = working.clone();
            doc.entities = entities.clone();
            doc
        });
        for (rule, joints) in rules.iter().zip(&joints) {
            residual(
                &entities,
                before,
                parameters,
                derived_document.as_ref(),
                rule,
                joints,
                &mut errors,
            )?;
        }
        Some(errors)
    };
    if evaluate(&start).is_none() {
        return Search::Unsupported;
    }
    let mut best: Option<(bool, f64, Vec<f64>, Vec<Entity>)> = None;
    let mut baseline = document.clone();
    baseline.parameters = parameters.to_vec();
    if let Some(id) = side.and_then(|side| side.impossible_rule(&baseline, constraints)) {
        return Search::ImpossibleSide(id);
    }
    let mut consider = |values: Vec<f64>, entities: Vec<Entity>| {
        let mut proposal = working.clone();
        proposal.entities = entities;
        if !constraints.iter().all(|rule| {
            constraint_is_satisfied(&proposal, rule)
                && !fixed_target_moved(rule, before, &proposal.entities)
        }) {
            return;
        }
        let switched = side.is_some_and(|side| !side.preserves(before, &proposal.entities));
        if switched
            && !side
                .is_some_and(|side| side.proven_change(&baseline, constraints, &proposal.entities))
        {
            return;
        }
        let movement = values
            .iter()
            .zip(&start)
            .map(|(a, b)| (a - b).powi(2))
            .sum::<f64>();
        let score = (movement / 1e-8).round();
        if best
            .as_ref()
            .is_none_or(|(best_switched, best_score, best_values, _)| {
                switched
                    .cmp(best_switched)
                    .then_with(|| score.total_cmp(best_score))
                    .then_with(|| {
                        coordinate_order(coordinate_count, side.is_some(), &values, best_values)
                    })
                    .is_lt()
            })
        {
            best = Some((switched, score, values, proposal.entities.to_vec()));
        }
    };
    if let Some(candidate) = candidate.filter(|_| side.is_some()) {
        let points = targets
            .iter()
            .map(|target| point_for_target(candidate, target))
            .collect::<Result<Vec<_>, _>>();
        if let Ok(points) = points {
            let mut values = points
                .iter()
                .flat_map(|p| [p.x_mm, p.y_mm])
                .collect::<Vec<_>>();
            for &(index, sweep_driven) in &arcs {
                if let EntityKind::Arc(arc) = candidate[index].kind {
                    values.push(arc.start_angle_rad);
                    if !sweep_driven {
                        values.push(arc.sweep_angle_rad);
                    }
                }
            }
            consider(values, candidate.to_vec());
        }
    }
    if let Some(side) = side {
        for (target, point) in side.intersection_seeds(&baseline, constraints) {
            let Some(index) = targets.iter().position(|item| item == target) else {
                continue;
            };
            let mut seed = start.clone();
            seed[2 * index..2 * index + 2].copy_from_slice(&[point.x_mm, point.y_mm]);
            if let Some(entities) = materialize(&seed) {
                consider(seed.clone(), entities);
            }
            let Some(values) = minimize(seed, &evaluate) else {
                continue;
            };
            if let Some(entities) = materialize(&values) {
                consider(values, entities);
            }
        }
    }
    // Perturb positions and arc orientations to escape stationary residuals.
    let perturbations = [
        (0., 0., 0.),
        (0., 1., 0.),
        (0., -1., 0.),
        (1., 0., 0.),
        (-1., 0., 0.),
        (0., 0., 0.5),
        (0., 0., -0.5),
    ];
    for (dx, dy, rotation) in perturbations {
        if rotation != 0. && arcs.is_empty() {
            continue;
        }
        let mut seed = start.clone();
        let (points, angles) = seed.split_at_mut(coordinate_count);
        for point in points.chunks_exact_mut(2) {
            point[0] += dx;
            point[1] += dy;
        }
        let mut angles = angles.iter_mut();
        for &(_, sweep_driven) in &arcs {
            *angles.next().expect("arc start angle") += rotation;
            if !sweep_driven {
                angles.next();
            }
        }
        let Some(values) = minimize(seed, &evaluate) else {
            continue;
        };
        let Some(entities) = materialize(&values) else {
            continue;
        };
        consider(values, entities);
    }
    best.map_or(Search::Unresolved, |(_, _, _, entities)| {
        Search::Solved(entities)
    })
}

fn rule_entity_ids<'a>(
    document: &'a ProjectDocument,
    rule: &'a Constraint,
    include_sources: bool,
) -> BTreeSet<&'a str> {
    let targets = rule.targets.iter().map(constraint_target_entity_id);
    if !include_sources {
        return targets.collect();
    }
    let mut pending = targets.collect::<Vec<_>>();
    let mut ids = BTreeSet::new();
    while let Some(id) = pending.pop() {
        if ids.insert(id) {
            if let Some(derived) = document.derived_element(id) {
                pending.extend(derived_element_source_ids(derived).map(String::as_str));
            }
        }
    }
    ids
}

struct Joints {
    angle: Option<[ControlPointKind; 2]>,
    tangent: Option<TangentTargets>,
}

fn coordinate_order(count: usize, driving: bool, a: &[f64], b: &[f64]) -> std::cmp::Ordering {
    let quantize = |x: f64| (x / GEOMETRY_EPSILON_MM).round();
    (0..a.len())
        .map(|index| {
            if driving && index < count {
                // Equal movement prefers the higher Y, then the higher X.
                let index = index ^ 1;
                quantize(b[index]).total_cmp(&quantize(a[index]))
            } else {
                quantize(b[index]).total_cmp(&quantize(a[index]))
            }
        })
        .find(|order| !order.is_eq())
        .unwrap_or(std::cmp::Ordering::Equal)
}

fn has_incompatible_equations(
    rules: &[&Constraint],
    document: &ProjectDocument,
    is_fixed: impl Fn(&ConstraintTarget) -> bool,
) -> bool {
    let length = |rule: &Constraint| {
        resolve_length_value_mm(
            &document.parameters,
            rule.value.as_ref(),
            "constraint value",
        )
        .ok()
    };
    let radius = |rule: &Constraint| match rule.kind {
        ConstraintKind::Radius => length(rule),
        ConstraintKind::Diameter => length(rule).map(|mm| mm / 2.0),
        _ => None,
    };
    let incompatible = |a: f64, b: f64| (a - b).abs() > 2.0 * GEOMETRY_EPSILON_MM;
    for (i, rule) in rules.iter().enumerate() {
        if let [ConstraintTarget::Entity(id)] = rule.targets.as_slice() {
            if let Some(entity) = document.entity(id) {
                if let EntityKind::LineSegment(line) | EntityKind::CenterLine(line) = entity.kind {
                    let start = control(entity, ControlPointKind::Start);
                    let end = control(entity, ControlPointKind::End);
                    if rule.kind == ConstraintKind::SegmentLength
                        && is_fixed(&start)
                        && is_fixed(&end)
                        && length(rule).is_some_and(|value| incompatible(line.length_mm(), value))
                    {
                        return true;
                    }
                    if matches!(
                        rule.kind,
                        ConstraintKind::Horizontal | ConstraintKind::Vertical
                    ) && rules[..i].iter().any(|other| {
                        matches!(
                            other.kind,
                            ConstraintKind::Horizontal | ConstraintKind::Vertical
                        ) && rule.kind != other.kind
                            && rule.targets == other.targets
                    }) {
                        return true;
                    }
                }
            }
        }
        for other in &rules[..i] {
            if incompatible_line_relations(rule, other) {
                return true;
            }
            if rule.targets == other.targets {
                if rule.kind == ConstraintKind::Angle
                    && other.kind == ConstraintKind::Angle
                    && angle_radians(rule)
                        .zip(angle_radians(other))
                        .is_some_and(|(a, b)| {
                            if rule.targets.len() == 1 {
                                incompatible(a, b)
                            } else {
                                incompatible(normalize_angle(a - b), 0.0)
                            }
                        })
                {
                    return true;
                }
                if radius(rule)
                    .zip(radius(other))
                    .is_some_and(|(a, b)| incompatible(a, b))
                {
                    return true;
                }
                if rule.kind == other.kind
                    && length(rule)
                        .zip(length(other))
                        .is_some_and(|(a, b)| incompatible(a, b))
                {
                    return true;
                }
            }
        }
    }
    false
}

fn incompatible_line_relations(first: &Constraint, second: &Constraint) -> bool {
    use ConstraintKind::{Angle, Parallel, Perpendicular};

    let same_pair = match (first.targets.as_slice(), second.targets.as_slice()) {
        ([a, b], [c, d]) => (a == c && b == d) || (a == d && b == c),
        _ => false,
    };
    if !same_pair {
        return false;
    }
    let (angle, relation) = match (first.kind, second.kind) {
        (Parallel, Perpendicular) | (Perpendicular, Parallel) => return true,
        (Angle, Parallel | Perpendicular) => (first, second.kind),
        (Parallel | Perpendicular, Angle) => (second, first.kind),
        _ => return false,
    };
    let Some(angle) = angle_radians(angle) else {
        return false;
    };
    let (sin, cos) = angle.sin_cos();
    let residual = if relation == Parallel { sin } else { cos };
    residual.abs() > 2.0 * GEOMETRY_EPSILON_MM
}

fn angle_radians(rule: &Constraint) -> Option<f64> {
    resolve_degrees_value(rule.value.as_ref(), "angle constraint value")
        .ok()
        .map(f64::to_radians)
}

fn control(entity: &Entity, point: ControlPointKind) -> ConstraintTarget {
    ConstraintTarget::ControlPoint {
        entity_id: entity.id.clone(),
        point,
    }
}

fn fixed_target_moved(rule: &Constraint, before: &[Entity], after: &[Entity]) -> bool {
    rule.kind == ConstraintKind::Fixed
        && rule.targets.first().is_some_and(|target| {
            point_for_target(before, target)
                .ok()
                .zip(point_for_target(after, target).ok())
                .is_some_and(|(before, after)| !points_close(before, after))
        })
}

struct FixedDistance<'a> {
    target: &'a ConstraintTarget,
    anchor: Point2,
    length: f64,
}

impl FixedDistance<'_> {
    fn incompatible_with(&self, other: &Self) -> bool {
        let separation = distance_between(self.anchor, other.anchor);
        let tolerance = 2.0 * GEOMETRY_EPSILON_MM;
        self.target == other.target
            && (separation > self.length + other.length + tolerance
                || separation + tolerance < (self.length - other.length).abs())
    }

    fn tangent_to(&self, other: &Self) -> Option<Point2> {
        let separation = distance_between(self.anchor, other.anchor);
        if self.target != other.target || separation <= GEOMETRY_EPSILON_MM {
            return None;
        }
        let roundoff = 8.0 * f64::EPSILON * (separation + self.length + other.length);
        if (separation - (self.length + other.length)).abs() > roundoff
            && (separation - (self.length - other.length).abs()).abs() > roundoff
        {
            return None;
        }
        let direction = normalized_direction(self.anchor, other.anchor);
        let along = if other.length > self.length && separation < other.length {
            -self.length
        } else {
            self.length
        };
        Some(Point2::new(
            self.anchor.x_mm + along * direction.x_mm,
            self.anchor.y_mm + along * direction.y_mm,
        ))
    }
}

fn fixed_distances<'a>(
    rules: &[&'a Constraint],
    document: &ProjectDocument,
    is_fixed: impl Fn(&ConstraintTarget) -> bool,
) -> Vec<FixedDistance<'a>> {
    rules
        .iter()
        .filter_map(|rule| {
            if rule.kind != ConstraintKind::Distance {
                return None;
            }
            let [a, b] = rule.targets.as_slice() else {
                return None;
            };
            let (anchor, target) = if is_fixed(a) {
                (a, b)
            } else if is_fixed(b) {
                (b, a)
            } else {
                return None;
            };
            let anchor = point_for_target(&document.entities, anchor).ok()?;
            let length =
                resolve_length_value_mm(&document.parameters, rule.value.as_ref(), "distance")
                    .ok()?;
            Some(FixedDistance {
                target,
                anchor,
                length,
            })
        })
        .collect()
}

fn residual(
    entities: &[Entity],
    before: &[Entity],
    parameters: &[Parameter],
    derived_document: Option<&ProjectDocument>,
    rule: &Constraint,
    joints: &Joints,
    errors: &mut Vec<f64>,
) -> Option<()> {
    let point = |target| point_for_target(entities, target).ok();
    let line = |target| line_for_entity_target(entities, target).ok();
    let desired =
        || resolve_length_value_mm(parameters, rule.value.as_ref(), "constraint value").ok();
    let value = match (rule.kind, rule.targets.as_slice()) {
        (ConstraintKind::Fixed, [target]) => {
            if matches!(
                target,
                ConstraintTarget::ControlPoint {
                    point: ControlPointKind::Start | ControlPointKind::End,
                    ..
                }
            ) && entities.iter().any(|entity| {
                entity.id == constraint_target_entity_id(target)
                    && matches!(entity.kind, EntityKind::Arc(_))
            }) {
                let anchor = point_for_target(before, target).ok()?;
                let current = point(target)?;
                errors.extend([current.x_mm - anchor.x_mm, current.y_mm - anchor.y_mm]);
            }
            return Some(());
        }
        (
            ConstraintKind::Angle
            | ConstraintKind::Radius
            | ConstraintKind::Diameter
            | ConstraintKind::EllipseFirstAxis
            | ConstraintKind::EllipseSecondAxis
            | ConstraintKind::EllipseAngle,
            [_],
        ) => return Some(()),
        (ConstraintKind::Coincident, [a, b]) => {
            let (a, b) = (point(a)?, point(b)?);
            errors.extend([b.x_mm - a.x_mm, b.y_mm - a.y_mm]);
            return Some(());
        }
        (ConstraintKind::Distance, [a, b]) => distance_between(point(a)?, point(b)?) - desired()?,
        (ConstraintKind::HorizontalDistance, [a, b]) => {
            (point(a)?.x_mm - point(b)?.x_mm).abs() - desired()?
        }
        (ConstraintKind::VerticalDistance, [a, b]) => {
            (point(a)?.y_mm - point(b)?.y_mm).abs() - desired()?
        }
        (ConstraintKind::SegmentLength, [target]) => line(target)?.length_mm() - desired()?,
        (ConstraintKind::Horizontal | ConstraintKind::Vertical, targets) => {
            let (a, b) = match targets {
                [target] => {
                    let edge = line(target)?;
                    (edge.start, edge.end)
                }
                [a, b] => (point(a)?, point(b)?),
                _ => return None,
            };
            if rule.kind == ConstraintKind::Horizontal {
                a.y_mm - b.y_mm
            } else {
                a.x_mm - b.x_mm
            }
        }
        (ConstraintKind::PointOnLine, _) if is_offset_line_constraint(rule) => {
            let (_, point, line) =
                offset_line_constraint_targets(derived_document?, &rule.targets).ok()?;
            signed_point_line_distance(point, line)
        }
        (ConstraintKind::PointOnLine | ConstraintKind::PointLineDistance, [a, b]) => {
            let (point, line) = point(a).zip(line(b)).or_else(|| point(b).zip(line(a)))?;
            if rule.kind == ConstraintKind::PointOnLine {
                signed_point_line_distance(point, line)
            } else {
                point_line_distance(point, line) - desired()?
            }
        }
        (ConstraintKind::Midpoint, [_, _]) => {
            let (_, point, midpoint) = midpoint_constraint_targets(entities, &rule.targets).ok()?;
            errors.extend([point.x_mm - midpoint.x_mm, point.y_mm - midpoint.y_mm]);
            return Some(());
        }
        (ConstraintKind::Parallel | ConstraintKind::Perpendicular, [a, b]) => {
            let (a, b) = (direction(line(a)?), direction(line(b)?));
            if rule.kind == ConstraintKind::Parallel {
                cross_product(a, b)
            } else {
                dot_product(a, b)
            }
        }
        (ConstraintKind::Angle, [a, b]) => {
            let [first, second] = joints.angle?;
            let oriented = |line: LineSegment, endpoint| {
                if endpoint == ControlPointKind::Start {
                    (line.start, direction(line))
                } else {
                    (line.end, normalized_direction(line.end, line.start))
                }
            };
            let (anchor_a, direction_a) = oriented(line(a)?, first);
            let (anchor_b, direction_b) = oriented(line(b)?, second);
            errors.extend([anchor_a.x_mm - anchor_b.x_mm, anchor_a.y_mm - anchor_b.y_mm]);
            normalize_angle(signed_angle(direction_a, direction_b) - angle_radians(rule)?)
        }
        (ConstraintKind::PointOnCircle, [a, b]) => {
            let (point, circle) = if let Some(document) = derived_document {
                let (_, point, circle) = point_circle_targets(document, &rule.targets).ok()?;
                (point, circle)
            } else {
                (point(a)?, circle_for_entity_target(entities, b).ok()?)
            };
            distance_between(circle.center, point) - circle.radius_mm
        }
        (ConstraintKind::EqualSegmentLength, [a, b]) => line(a)?.length_mm() - line(b)?.length_mm(),
        (ConstraintKind::LineLineDistance, [a, b]) => {
            let (a, b) = (line(a)?, line(b)?);
            errors.push(cross_product(direction(a), direction(b)));
            point_line_distance(b.start, a) - desired()?
        }
        (ConstraintKind::Symmetric, [a, b, axis]) => {
            let a = mirror_point_across_line(point(a)?, line(axis)?);
            let b = point(b)?;
            errors.extend([a.x_mm - b.x_mm, a.y_mm - b.y_mm]);
            return Some(());
        }
        (ConstraintKind::Tangent, [_, _]) => {
            let tangent = joints.tangent.as_ref()?;
            let connection = point(&tangent.line_target)?;
            let arc_endpoint = point(&tangent.arc_target)?;
            let line = match find_entity(
                entities,
                constraint_target_entity_id(&tangent.line_target),
            )?
            .kind
            {
                EntityKind::LineSegment(line) | EntityKind::CenterLine(line) => line,
                _ => return None,
            };
            let opposite = match &tangent.line_target {
                ConstraintTarget::ControlPoint {
                    point: ControlPointKind::Start,
                    ..
                } => line.end,
                _ => line.start,
            };
            let entity = find_entity(entities, constraint_target_entity_id(&tangent.arc_target))?;
            let EntityKind::Arc(arc) = entity.kind else {
                return None;
            };
            let expected = tangent_line_continuation_direction(
                normalized_direction(opposite, connection),
                tangent.arc_endpoint,
            )?;
            let actual = tangent_arc_direction(arc, tangent.arc_endpoint)?;
            errors.extend([
                connection.x_mm - arc_endpoint.x_mm,
                connection.y_mm - arc_endpoint.y_mm,
                expected.x_mm - actual.x_mm,
                expected.y_mm - actual.y_mm,
            ]);
            return Some(());
        }
        (ConstraintKind::SmoothJoin, [_, _]) => {
            let join = smooth_join_targets(entities, &rule.targets).ok()?;
            errors.extend([
                join.position.x_mm - join.follower_position.x_mm,
                join.position.y_mm - join.follower_position.y_mm,
                join.direction.x_mm + join.follower_direction.x_mm,
                join.direction.y_mm + join.follower_direction.y_mm,
            ]);
            return Some(());
        }
        (ConstraintKind::RegularPolygon, _) => {
            let original = polygon_sides(before, rule).ok()?;
            let sides = polygon_sides(entities, rule).ok()?;
            let clockwise = cross_product(direction(original[0]), direction(original[1])) < 0.0;
            let (sin, cos) = (if clockwise { -1.0 } else { 1.0 } * std::f64::consts::TAU
                / sides.len() as f64)
                .sin_cos();
            for (a, b) in sides.iter().zip(sides.iter().cycle().skip(1)) {
                let dx = a.end.x_mm - a.start.x_mm;
                let dy = a.end.y_mm - a.start.y_mm;
                errors.extend([
                    a.end.x_mm - b.start.x_mm,
                    a.end.y_mm - b.start.y_mm,
                    dx * cos - dy * sin - (b.end.x_mm - b.start.x_mm),
                    dx * sin + dy * cos - (b.end.y_mm - b.start.y_mm),
                ]);
            }
            return Some(());
        }
        _ => return None,
    };
    errors.push(value);
    Some(())
}

fn shared_angle_endpoints(entities: &[Entity], rule: &Constraint) -> Option<[ControlPointKind; 2]> {
    if rule.kind != ConstraintKind::Angle || rule.targets.len() != 2 {
        return None;
    }
    // Bind the joint before iterating so perturbations can temporarily separate its endpoints.
    let shared = shared_endpoint_angle_lines_from_targets(entities, &rule.targets).ok()?;
    let first = line_for_entity_target(entities, &rule.targets[0]).ok()?;
    let first_endpoint = if first.start == shared.shared_point {
        ControlPointKind::Start
    } else {
        ControlPointKind::End
    };
    Some([first_endpoint, shared.second_shared_endpoint])
}

fn minimize(mut x: Vec<f64>, evaluate: &impl Fn(&[f64]) -> Option<Vec<f64>>) -> Option<Vec<f64>> {
    let energy = |errors: &[f64]| errors.iter().map(|error| error * error).sum::<f64>();
    let mut errors = evaluate(&x)?;
    for _ in 0..80 {
        if errors.iter().all(|e| e.abs() < GEOMETRY_EPSILON_MM * 0.01) {
            return Some(x);
        }
        let mut columns = Vec::new();
        for index in 0..x.len() {
            let mut perturbed = x.clone();
            let h = 1e-5;
            perturbed[index] += h;
            let plus = evaluate(&perturbed)?;
            perturbed[index] -= 2.0 * h;
            let minus = evaluate(&perturbed)?;
            columns.push(
                plus.iter()
                    .zip(minus)
                    .map(|(p, m)| (p - m) / (2.0 * h))
                    .collect::<Vec<_>>(),
            );
        }
        // Use the constraint-space normal equation to avoid a square system
        // in the number of independent coordinates of an underconstrained sketch.
        let mut matrix = vec![vec![0.; errors.len() + 1]; errors.len()];
        for (i, row) in matrix.iter_mut().enumerate() {
            for (j, value) in row.iter_mut().take(errors.len()).enumerate() {
                *value = columns.iter().map(|c| c[i] * c[j]).sum();
            }
            row[i] += 1e-6;
            row[errors.len()] = -errors[i];
        }
        let dual = eliminate(matrix)?;
        let step = columns
            .iter()
            .map(|c| c.iter().zip(&dual).map(|(a, b)| a * b).sum::<f64>())
            .collect::<Vec<_>>();
        let mut improved = false;
        for damping in [1., 0.5, 0.25, 0.125, 0.0625, 0.03125] {
            let trial = x
                .iter()
                .zip(&step)
                .map(|(value, delta)| value + damping * delta)
                .collect::<Vec<_>>();
            if let Some(next) = evaluate(&trial) {
                if energy(&next) < energy(&errors) {
                    x = trial;
                    errors = next;
                    improved = true;
                    break;
                }
            }
        }
        if !improved {
            break;
        }
    }
    errors
        .iter()
        .all(|e| e.abs() <= GEOMETRY_EPSILON_MM)
        .then_some(x)
}

fn eliminate(mut matrix: Vec<Vec<f64>>) -> Option<Vec<f64>> {
    let n = matrix.len();
    for i in 0..n {
        let pivot = (i..n).max_by(|&a, &b| matrix[a][i].abs().total_cmp(&matrix[b][i].abs()))?;
        matrix.swap(i, pivot);
        let divisor = matrix[i][i];
        if !divisor.is_finite() || divisor.abs() <= f64::EPSILON {
            return None;
        }
        for value in &mut matrix[i][i..] {
            *value /= divisor;
        }
        let normalized = matrix[i].clone();
        for (j, row) in matrix.iter_mut().enumerate() {
            if i != j {
                let factor = row[i];
                for (value, pivot_value) in row[i..].iter_mut().zip(&normalized[i..]) {
                    *value -= factor * pivot_value;
                }
            }
        }
    }
    Some(matrix.iter().map(|row| row[n]).collect())
}
