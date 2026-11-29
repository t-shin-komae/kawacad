use super::*;

pub(in crate::document) fn is_derived_circle_reference(
    document: &ProjectDocument,
    kind: ConstraintKind,
    index: usize,
    target: &ConstraintTarget,
) -> bool {
    kind == ConstraintKind::PointOnCircle
        && index == 1
        && matches!(target, ConstraintTarget::Entity(id) if document.derived_element(id).is_some())
}

pub(in crate::document) fn point_circle_targets<'a>(
    document: &ProjectDocument,
    targets: &'a [ConstraintTarget],
) -> CommandResult<(&'a ConstraintTarget, Point2, Circle)> {
    let invalid_targets = || CommandError::InvalidValue {
        field: "constraint targets",
        reason: "point-on-circle requires a point and a separate circle or circular offset",
    };
    let [point_target, ConstraintTarget::Entity(circle_id)] = targets else {
        return Err(invalid_targets());
    };
    let point_id = constraint_target_entity_id(point_target);
    let position = point_for_target(&document.entities, point_target)?;
    if point_id == circle_id {
        return Err(invalid_targets());
    }

    if let Some(entity) = document.entity(circle_id) {
        let EntityKind::Circle(circle) = entity.kind else {
            return Err(invalid_targets());
        };
        return Ok((point_target, position, circle));
    }
    let mut source_id = circle_id;
    let mut visited = BTreeSet::new();
    loop {
        let Some(derived) = document.derived_element(source_id) else {
            break;
        };
        let DerivedElementKind::OffsetCurve(offset) = &derived.kind else {
            return Err(invalid_targets());
        };
        let [next_source] = offset.source_entity_ids.as_slice() else {
            return Err(invalid_targets());
        };
        if next_source == point_id || !visited.insert(source_id.as_str()) {
            return Err(invalid_targets());
        }
        source_id = next_source;
    }
    let offset = document
        .derived_element(circle_id)
        .ok_or_else(invalid_targets)?;
    let resolved = document.resolve_derived_element(offset)?;
    let [circle] = resolved.as_slice() else {
        return Err(invalid_targets());
    };
    let EntityKind::Circle(circle) = circle.kind else {
        return Err(invalid_targets());
    };
    Ok((point_target, position, circle))
}

pub(in crate::document) fn apply_circle_constraints(
    document: &ProjectDocument,
    parameters: &[Parameter],
    entities: &mut [Entity],
    constraints: &[Constraint],
) -> CommandResult {
    let mut working = document.clone();
    working.parameters = parameters.to_vec();
    working.entities = entities.to_vec();
    for constraint in constraints
        .iter()
        .filter(|item| item.kind == ConstraintKind::PointOnCircle)
    {
        let (target, point, circle) = point_circle_targets(&working, &constraint.targets)?;
        let x = point.x_mm - circle.center.x_mm;
        let y = point.y_mm - circle.center.y_mm;
        let angle = if x.hypot(y) <= GEOMETRY_EPSILON_MM {
            0.0
        } else {
            y.atan2(x)
        };
        let projected =
            circle_intersection_with_axis_constraint(constraints, target, point, circle)
                .unwrap_or_else(|| {
                    Point2::new(
                        circle.center.x_mm + circle.radius_mm * angle.cos(),
                        circle.center.y_mm + circle.radius_mm * angle.sin(),
                    )
                });
        set_point_for_target(&mut working.entities, target, projected)?;
    }
    entities.clone_from_slice(&working.entities);
    Ok(())
}

// The ordinary solver has already placed the point on the requested axis. Intersect
// with that axis directly, including at tangency where alternating projections converge slowly.
fn circle_intersection_with_axis_constraint(
    constraints: &[Constraint],
    point_target: &ConstraintTarget,
    point: Point2,
    circle: Circle,
) -> Option<Point2> {
    for constraint in constraints {
        let [_, target] = constraint.targets.as_slice() else {
            continue;
        };
        if target != point_target {
            continue;
        }
        let radius = circle.radius_mm;
        match constraint.kind {
            ConstraintKind::Horizontal | ConstraintKind::VerticalDistance => {
                let dy = point.y_mm - circle.center.y_mm;
                if dy.abs() <= radius {
                    let dx = ((radius - dy.abs()) * (radius + dy.abs())).sqrt();
                    return Some(Point2::new(
                        circle.center.x_mm + dx.copysign(point.x_mm - circle.center.x_mm),
                        point.y_mm,
                    ));
                }
            }
            ConstraintKind::Vertical | ConstraintKind::HorizontalDistance => {
                let dx = point.x_mm - circle.center.x_mm;
                if dx.abs() <= radius {
                    let dy = ((radius - dx.abs()) * (radius + dx.abs())).sqrt();
                    return Some(Point2::new(
                        point.x_mm,
                        circle.center.y_mm + dy.copysign(point.y_mm - circle.center.y_mm),
                    ));
                }
            }
            _ => {}
        }
    }
    None
}
