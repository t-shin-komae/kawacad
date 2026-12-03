use super::*;

pub(super) fn ellipse_entity<'a>(
    entities: &'a [Entity],
    targets: &[ConstraintTarget],
) -> Result<&'a Entity, CommandError> {
    if let [ConstraintTarget::Entity(id)] = targets {
        if let Some(entity) = find_entity(entities, id) {
            if matches!(entity.kind, EntityKind::Ellipse(_)) {
                return Ok(entity);
            }
        }
    }
    Err(CommandError::InvalidValue {
        field: "constraint targets",
        reason: "requires exactly one ellipse",
    })
}

pub(super) fn ellipse_dimension(
    entities: &[Entity],
    kind: ConstraintKind,
    targets: &[ConstraintTarget],
) -> Result<ConstraintValue, CommandError> {
    let EntityKind::Ellipse(ellipse) = ellipse_entity(entities, targets)?.kind else {
        unreachable!()
    };
    Ok(match kind {
        ConstraintKind::EllipseFirstAxis => ConstraintValue::FixedMm(2.0 * ellipse.first_radius_mm),
        ConstraintKind::EllipseSecondAxis => {
            ConstraintValue::FixedMm(2.0 * ellipse.second_radius_mm)
        }
        ConstraintKind::EllipseAngle => ConstraintValue::FixedDegrees(
            ellipse
                .angle_rad
                .rem_euclid(std::f64::consts::PI)
                .to_degrees(),
        ),
        _ => unreachable!(),
    })
}

pub(super) fn apply_ellipse_dimension(
    parameters: &[Parameter],
    entities: &mut [Entity],
    constraint: &Constraint,
) -> CommandResult {
    let index = entities.iter()
        .position(|entity| matches!(constraint.targets.as_slice(), [ConstraintTarget::Entity(id)] if *id == entity.id))
        .ok_or(CommandError::InvalidValue { field: "constraint targets", reason: "requires exactly one ellipse" })?;
    let EntityKind::Ellipse(ref mut ellipse) = entities[index].kind else {
        return Err(CommandError::InvalidValue {
            field: "constraint targets",
            reason: "requires exactly one ellipse",
        });
    };
    match constraint.kind {
        ConstraintKind::EllipseFirstAxis | ConstraintKind::EllipseSecondAxis => {
            let radius = resolve_length_value_mm(
                parameters,
                constraint.value.as_ref(),
                "ellipse axis value",
            )? / 2.0;
            if constraint.kind == ConstraintKind::EllipseFirstAxis {
                ellipse.first_radius_mm = radius;
            } else {
                ellipse.second_radius_mm = radius;
            }
        }
        ConstraintKind::EllipseAngle => {
            ellipse.angle_rad =
                resolve_degrees_value(constraint.value.as_ref(), "ellipse angle value")?
                    .rem_euclid(180.0)
                    .to_radians();
        }
        _ => unreachable!(),
    }
    entities[index]
        .validate()
        .map_err(CommandError::InvalidEntity)
}

pub(super) fn ellipse_dimension_is_satisfied(
    document: &ProjectDocument,
    constraint: &Constraint,
) -> bool {
    match ellipse_dimension(&document.entities, constraint.kind, &constraint.targets) {
        Ok(ConstraintValue::FixedMm(actual)) => resolve_length_value_mm(
            &document.parameters,
            constraint.value.as_ref(),
            "ellipse axis value",
        )
        .is_ok_and(|expected| approx_eq(actual, expected)),
        Ok(ConstraintValue::FixedDegrees(actual)) => {
            resolve_degrees_value(constraint.value.as_ref(), "ellipse angle value").is_ok_and(
                |expected| {
                    let difference = (actual - expected.rem_euclid(180.0)).rem_euclid(180.0);
                    approx_eq(difference.min(180.0 - difference), 0.0)
                },
            )
        }
        _ => false,
    }
}
