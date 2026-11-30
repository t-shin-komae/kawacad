use super::*;

pub(super) enum Search {
    Unsupported,
    Unresolved,
    Contradiction,
    Solved(Vec<Entity>),
}

const SUPPORTED: &[ConstraintKind] = &[
    ConstraintKind::Fixed,
    ConstraintKind::Coincident,
    ConstraintKind::Distance,
    ConstraintKind::HorizontalDistance,
    ConstraintKind::VerticalDistance,
    ConstraintKind::Horizontal,
    ConstraintKind::Vertical,
    ConstraintKind::PointOnLine,
    ConstraintKind::PointOnCircle,
    ConstraintKind::SegmentLength,
    ConstraintKind::Radius,
    ConstraintKind::Diameter,
];

pub(super) fn search(
    document: &ProjectDocument,
    parameters: &[Parameter],
    before: &[Entity],
    constraints: &[Constraint],
    candidate: Option<&[Entity]>,
) -> Search {
    let mut working = document.clone();
    working.parameters = parameters.to_vec();
    working.entities = candidate.unwrap_or(before).to_vec();
    let mut affected = BTreeSet::new();
    for rule in constraints {
        if !constraint_is_satisfied(&working, rule)
            || fixed_target_moved(rule, before, &working.entities)
        {
            affected.extend(rule.targets.iter().map(constraint_target_entity_id));
        }
    }
    loop {
        let count = affected.len();
        for rule in constraints {
            if rule
                .targets
                .iter()
                .any(|t| affected.contains(constraint_target_entity_id(t)))
            {
                affected.extend(rule.targets.iter().map(constraint_target_entity_id));
            }
        }
        if affected.len() == count {
            break;
        }
    }
    let mut rules = constraints
        .iter()
        .filter(|rule| {
            rule.targets
                .iter()
                .any(|t| affected.contains(constraint_target_entity_id(t)))
        })
        .collect::<Vec<_>>();
    rules.sort_by(|a, b| a.id.cmp(&b.id));
    if rules.is_empty() || rules.iter().any(|rule| !SUPPORTED.contains(&rule.kind)) {
        return Search::Unsupported;
    }

    // Preserve the existing successful projection in independent components.
    for (entity, original) in working.entities.iter_mut().zip(before) {
        if affected.contains(original.id.as_str()) {
            *entity = original.clone();
        }
    }
    let mut targets = Vec::new();
    let mut entities = working
        .entities
        .iter()
        .filter(|e| affected.contains(e.id.as_str()))
        .collect::<Vec<_>>();
    entities.sort_by(|a, b| a.id.cmp(&b.id));
    for entity in entities {
        match entity.kind {
            EntityKind::Point(_) => targets.push(ConstraintTarget::Entity(entity.id.clone())),
            EntityKind::LineSegment(_) | EntityKind::CenterLine(_) => {
                targets.push(control(entity, ControlPointKind::Start));
                targets.push(control(entity, ControlPointKind::End));
            }
            EntityKind::Circle(_) => {
                let center = control(entity, ControlPointKind::Center);
                if rules.iter().any(|rule| rule.targets.contains(&center)) {
                    targets.push(center);
                }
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
    for rule in &rules {
        if matches!(rule.kind, ConstraintKind::Radius | ConstraintKind::Diameter)
            && apply_constraint_effect_to_entities(parameters, &mut working.entities, rule).is_err()
        {
            return Search::Unsupported;
        }
    }
    let start = targets
        .iter()
        .filter_map(|target| point_for_target(&working.entities, target).ok())
        .flat_map(|p| [p.x_mm, p.y_mm])
        .collect::<Vec<_>>();
    if start.len() != targets.len() * 2 {
        return Search::Unsupported;
    }
    let materialize = |values: &[f64]| -> Option<Vec<Entity>> {
        let mut entities = working.entities.clone();
        for (target, values) in targets.iter().zip(values.chunks_exact(2)) {
            set_point_for_target(&mut entities, target, Point2::new(values[0], values[1])).ok()?;
        }
        Some(entities)
    };
    let evaluate = |values: &[f64]| -> Option<Vec<f64>> {
        let entities = materialize(values)?;
        let mut errors = Vec::new();
        for rule in &rules {
            residual(&entities, parameters, rule, &mut errors)?;
        }
        Some(errors)
    };
    if evaluate(&start).is_none() {
        return Search::Unsupported;
    }
    let mut best: Option<(f64, Vec<f64>, Vec<Entity>)> = None;
    // Axis perturbations give a finite deterministic search even at a
    // tangency, where the derivative in the separating direction is zero.
    let seeds = [
        (None, 0.),
        (Some(1), 1.),
        (Some(1), -1.),
        (Some(0), 1.),
        (Some(0), -1.),
    ];
    for (axis, delta) in seeds {
        let mut seed = start.clone();
        if let Some(axis) = axis {
            for coordinate in seed.iter_mut().skip(axis).step_by(2) {
                *coordinate += delta;
            }
        }
        let Some(values) = minimize(seed, &evaluate) else {
            continue;
        };
        let Some(entities) = materialize(&values) else {
            continue;
        };
        let mut proposal = working.clone();
        proposal.entities = entities;
        if !constraints
            .iter()
            .all(|rule| constraint_is_satisfied(&proposal, rule))
        {
            continue;
        }
        let movement = values
            .iter()
            .zip(&start)
            .map(|(a, b)| (a - b).powi(2))
            .sum::<f64>();
        // Quantize the score before comparing ties to keep candidate ordering
        // transitive. Variables already follow sorted entity IDs.
        let score = (movement / 1e-8).round();
        if best.as_ref().is_none_or(|(best_score, best_values, _)| {
            score
                .total_cmp(best_score)
                .then_with(|| {
                    best_values
                        .iter()
                        .zip(&values)
                        .map(|(a, b)| {
                            (a / GEOMETRY_EPSILON_MM)
                                .round()
                                .total_cmp(&(b / GEOMETRY_EPSILON_MM).round())
                        })
                        .find(|ordering| !ordering.is_eq())
                        .unwrap_or(std::cmp::Ordering::Equal)
                })
                .is_lt()
        }) {
            best = Some((score, values, proposal.entities.to_vec()));
        }
    }
    best.map_or(Search::Unresolved, |(_, _, entities)| {
        Search::Solved(entities)
    })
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
            if rule.targets == other.targets {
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
    parameters: &[Parameter],
    rule: &Constraint,
    errors: &mut Vec<f64>,
) -> Option<()> {
    let point = |target| point_for_target(entities, target).ok();
    let line = |target| line_for_entity_target(entities, target).ok();
    let desired =
        || resolve_length_value_mm(parameters, rule.value.as_ref(), "constraint value").ok();
    let value = match (rule.kind, rule.targets.as_slice()) {
        (ConstraintKind::Fixed | ConstraintKind::Radius | ConstraintKind::Diameter, [_]) => {
            return Some(())
        }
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
        (ConstraintKind::PointOnLine, [a, b]) => {
            let (point, line) = point(a).zip(line(b)).or_else(|| point(b).zip(line(a)))?;
            let relative = Point2::new(point.x_mm - line.start.x_mm, point.y_mm - line.start.y_mm);
            cross_product(direction(line), relative)
        }
        (ConstraintKind::PointOnCircle, [a, b]) => {
            let circle = circle_for_entity_target(entities, b).ok()?;
            distance_between(circle.center, point(a)?) - circle.radius_mm
        }
        _ => return None,
    };
    errors.push(value);
    Some(())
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
