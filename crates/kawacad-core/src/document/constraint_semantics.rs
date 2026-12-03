use super::*;

pub(super) fn is_derived_constraint_target(
    document: &ProjectDocument,
    constraint: &Constraint,
    index: usize,
    target: &ConstraintTarget,
) -> bool {
    is_derived_circle_reference(document, constraint.kind, index, target)
        || (is_offset_line_constraint(constraint)
            && matches!(target, ConstraintTarget::OffsetLine { .. }))
}

pub(in crate::document) fn validate_constraint_semantics(
    document: &ProjectDocument,
    constraint: &Constraint,
) -> CommandResult {
    match constraint.kind {
        ConstraintKind::Horizontal | ConstraintKind::Vertical => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::None,
                "orientation constraint value",
            )?;
            require_one_line_or_two_points(document, constraint)
        }
        ConstraintKind::Fixed => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::None,
                "fixed constraint value",
            )?;
            require_single_point(document, constraint)
        }
        ConstraintKind::SegmentLength => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::Length,
                "segment length value",
            )?;
            require_single_line(document, constraint)
        }
        ConstraintKind::Distance
        | ConstraintKind::HorizontalDistance
        | ConstraintKind::VerticalDistance => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::Length,
                "distance constraint value",
            )?;
            require_two_points(
                document,
                constraint,
                "distance constraints require exactly two point targets",
            )
        }
        ConstraintKind::PointLineDistance => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::Length,
                "point-line distance value",
            )?;
            require_one_point_and_one_line(document, constraint)
        }
        ConstraintKind::LineLineDistance => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::Length,
                "line-line distance value",
            )?;
            require_two_lines(
                document,
                constraint,
                "line-line distance constraints require exactly two line targets",
            )
        }
        ConstraintKind::PointOnLine => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::None,
                "point-on-line constraint value",
            )?;
            if is_offset_line_constraint(constraint) {
                return offset_line_constraint_targets(document, &constraint.targets).map(|_| ());
            }
            require_one_point_and_one_line(document, constraint)
        }
        ConstraintKind::PointOnCircle => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::None,
                "point-on-circle constraint value",
            )?;
            point_circle_targets(document, &constraint.targets).map(|_| ())
        }
        ConstraintKind::Midpoint => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::None,
                "midpoint constraint value",
            )?;
            midpoint_constraint_targets(&document.entities, &constraint.targets).map(|_| ())
        }
        ConstraintKind::Diameter => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::Length,
                "diameter value",
            )?;
            require_single_circle(document, constraint)
        }
        ConstraintKind::Radius => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::Length,
                "radius value",
            )?;
            require_single_radius_target(document, constraint)
        }
        ConstraintKind::EllipseFirstAxis
        | ConstraintKind::EllipseSecondAxis
        | ConstraintKind::EllipseAngle => {
            let value_kind = if constraint.kind == ConstraintKind::EllipseAngle {
                AllowedConstraintValue::Degrees
            } else {
                AllowedConstraintValue::Length
            };
            ensure_value_kind(&constraint.value, value_kind, "ellipse dimension value")?;
            match ellipse_entity(&document.entities, &constraint.targets) {
                Ok(_) => Ok(()),
                Err(_) => invalid_constraint_targets(constraint, 1, &["ellipse"]),
            }
        }
        ConstraintKind::EqualSegmentLength => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::None,
                "equal segment length value",
            )?;
            require_two_lines(
                document,
                constraint,
                "equal segment length constraints require exactly two line targets",
            )
        }
        ConstraintKind::Coincident => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::None,
                "coincident constraint value",
            )?;
            require_two_points(
                document,
                constraint,
                "coincident constraints require exactly two point targets",
            )
        }
        ConstraintKind::Parallel | ConstraintKind::Perpendicular => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::None,
                "line relation constraint value",
            )?;
            require_two_lines(
                document,
                constraint,
                "parallel and perpendicular constraints require exactly two line targets",
            )
        }
        ConstraintKind::SmoothJoin => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::None,
                "smooth join value",
            )?;
            smooth_join_targets(&document.entities, &constraint.targets).map(|_| ())
        }
        ConstraintKind::Tangent => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::None,
                "tangent constraint value",
            )?;
            require_one_line_endpoint_and_one_arc_endpoint(document, constraint)
        }
        ConstraintKind::Angle => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::Degrees,
                "angle constraint value",
            )?;
            require_two_lines_or_one_arc(document, constraint)
        }
        ConstraintKind::RegularPolygon => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::None,
                "regular polygon value",
            )?;
            polygon_sides(&document.entities, constraint)?;
            if !polygon_is_regular(&document.entities, constraint) {
                return Err(CommandError::InvalidValue {
                    field: "regular polygon",
                    reason: "sides must form a closed regular polygon",
                });
            }
            Ok(())
        }
        ConstraintKind::Symmetric => {
            ensure_value_kind(
                &constraint.value,
                AllowedConstraintValue::None,
                "symmetric constraint value",
            )?;
            require_two_points_and_center_line(document, constraint)
        }
    }
}

/// 拘束の値やパラメータ参照によらず、同じ量または幾何関係を指定しているか。
pub(in crate::document) fn constraints_are_duplicates(
    document: &ProjectDocument,
    existing: &Constraint,
    candidate: &Constraint,
) -> bool {
    match (existing.kind, candidate.kind) {
        (ConstraintKind::SegmentLength, ConstraintKind::Distance) => {
            distance_targets_segment_endpoints(&existing.targets, &candidate.targets)
        }
        (ConstraintKind::Distance, ConstraintKind::SegmentLength) => {
            distance_targets_segment_endpoints(&candidate.targets, &existing.targets)
        }
        (ConstraintKind::Radius, ConstraintKind::Diameter)
        | (ConstraintKind::Diameter, ConstraintKind::Radius) => {
            existing.targets == candidate.targets
        }
        (first, second) => {
            first == second && constraint_targets_are_equivalent(document, existing, candidate)
        }
    }
}

fn distance_targets_segment_endpoints(
    segment: &[ConstraintTarget],
    points: &[ConstraintTarget],
) -> bool {
    let [ConstraintTarget::Entity(line)] = segment else {
        return false;
    };
    let [ConstraintTarget::ControlPoint {
        entity_id: first,
        point: first_kind,
    }, ConstraintTarget::ControlPoint {
        entity_id: second,
        point: second_kind,
    }] = points
    else {
        return false;
    };
    first == line
        && second == line
        && matches!(
            (first_kind, second_kind),
            (ControlPointKind::Start, ControlPointKind::End)
                | (ControlPointKind::End, ControlPointKind::Start)
        )
}

fn constraint_targets_are_equivalent(
    document: &ProjectDocument,
    first: &Constraint,
    second: &Constraint,
) -> bool {
    match first.kind {
        ConstraintKind::Fixed
        | ConstraintKind::RegularPolygon
        | ConstraintKind::PointOnCircle
        | ConstraintKind::SegmentLength
        | ConstraintKind::Diameter
        | ConstraintKind::Radius
        | ConstraintKind::EllipseFirstAxis
        | ConstraintKind::EllipseSecondAxis
        | ConstraintKind::EllipseAngle => first.targets == second.targets,
        ConstraintKind::Coincident
        | ConstraintKind::SmoothJoin
        | ConstraintKind::Distance
        | ConstraintKind::HorizontalDistance
        | ConstraintKind::VerticalDistance
        | ConstraintKind::Parallel
        | ConstraintKind::Perpendicular
        | ConstraintKind::LineLineDistance
        | ConstraintKind::EqualSegmentLength
        | ConstraintKind::Midpoint => unordered_pair_targets_match(&first.targets, &second.targets),
        ConstraintKind::Horizontal | ConstraintKind::Vertical => {
            match (first.targets.as_slice(), second.targets.as_slice()) {
                ([first_target], [second_target]) => first_target == second_target,
                ([_, _], [_, _]) => unordered_pair_targets_match(&first.targets, &second.targets),
                _ => false,
            }
        }
        ConstraintKind::PointLineDistance => {
            point_line_targets_match(document, &first.targets, &second.targets)
        }
        ConstraintKind::PointOnLine => {
            if is_offset_line_constraint(first) || is_offset_line_constraint(second) {
                return unordered_pair_targets_match(&first.targets, &second.targets);
            }
            point_line_targets_match(document, &first.targets, &second.targets)
        }
        ConstraintKind::Tangent => tangent_targets_match(document, &first.targets, &second.targets),
        ConstraintKind::Angle => angle_targets_match(document, &first.targets, &second.targets),
        ConstraintKind::Symmetric => symmetric_targets_match(&first.targets, &second.targets),
    }
}

fn unordered_pair_targets_match(first: &[ConstraintTarget], second: &[ConstraintTarget]) -> bool {
    first.len() == 2
        && second.len() == 2
        && ((first[0] == second[0] && first[1] == second[1])
            || (first[0] == second[1] && first[1] == second[0]))
}

fn point_line_targets_match(
    document: &ProjectDocument,
    first: &[ConstraintTarget],
    second: &[ConstraintTarget],
) -> bool {
    normalized_point_line_targets(document, first)
        .zip(normalized_point_line_targets(document, second))
        .map(|(lhs, rhs)| lhs == rhs)
        .unwrap_or(false)
}

fn normalized_point_line_targets(
    document: &ProjectDocument,
    targets: &[ConstraintTarget],
) -> Option<(ConstraintTarget, ConstraintTarget)> {
    let [first, second] = targets else {
        return None;
    };
    if point_for_target(&document.entities, first).is_ok()
        && line_for_entity_target(&document.entities, second).is_ok()
    {
        return Some((first.clone(), second.clone()));
    }
    if point_for_target(&document.entities, second).is_ok()
        && line_for_entity_target(&document.entities, first).is_ok()
    {
        return Some((second.clone(), first.clone()));
    }
    None
}

fn angle_targets_match(
    document: &ProjectDocument,
    first: &[ConstraintTarget],
    second: &[ConstraintTarget],
) -> bool {
    match (first, second) {
        ([first_target], [second_target]) => {
            arc_for_entity_target(&document.entities, first_target).is_ok()
                && arc_for_entity_target(&document.entities, second_target).is_ok()
                && first_target == second_target
        }
        ([_, _], [_, _]) => unordered_pair_targets_match(first, second),
        _ => false,
    }
}

fn tangent_targets_match(
    document: &ProjectDocument,
    first: &[ConstraintTarget],
    second: &[ConstraintTarget],
) -> bool {
    let first_constraint = Constraint {
        id: "constraint:tangent:first".to_owned(),
        kind: ConstraintKind::Tangent,
        targets: first.to_vec(),
        value: None,
        status: ConstraintStatus::Unknown,
    };
    let second_constraint = Constraint {
        id: "constraint:tangent:second".to_owned(),
        kind: ConstraintKind::Tangent,
        targets: second.to_vec(),
        value: None,
        status: ConstraintStatus::Unknown,
    };
    tangent_targets_from_document(document, &first_constraint)
        .ok()
        .zip(tangent_targets_from_document(document, &second_constraint).ok())
        .map(|(lhs, rhs)| lhs.line_target == rhs.line_target && lhs.arc_target == rhs.arc_target)
        .unwrap_or(false)
}

fn symmetric_targets_match(first: &[ConstraintTarget], second: &[ConstraintTarget]) -> bool {
    match (first, second) {
        ([first_a, first_b, first_axis], [second_a, second_b, second_axis]) => {
            first_axis == second_axis
                && ((first_a == second_a && first_b == second_b)
                    || (first_a == second_b && first_b == second_a))
        }
        _ => false,
    }
}

fn require_one_line_endpoint_and_one_arc_endpoint(
    document: &ProjectDocument,
    constraint: &Constraint,
) -> CommandResult {
    match tangent_targets_from_document(document, constraint) {
        Ok(_) => Ok(()),
        Err(_) => invalid_constraint_targets_with_reason(
            constraint,
            2,
            &["lineEndpoint", "arcEndpoint"],
            "tangent constraints require connected line and arc endpoints",
        ),
    }
}

fn require_two_lines_or_one_arc(
    document: &ProjectDocument,
    constraint: &Constraint,
) -> CommandResult {
    if shared_endpoint_angle_lines_from_constraint(document, constraint).is_ok() {
        return Ok(());
    }
    if arc_from_single_target(document, constraint).is_some() {
        return Ok(());
    }
    invalid_constraint_targets(constraint, 2, &["line", "arc"])
}

fn require_one_line_or_two_points(
    document: &ProjectDocument,
    constraint: &Constraint,
) -> CommandResult {
    match constraint.targets.as_slice() {
        [target] if is_line_target(document, target) => Ok(()),
        [first, second]
            if is_point_target(document, first)? && is_point_target(document, second)? =>
        {
            Ok(())
        }
        _ if constraint.targets.len() == 1 => invalid_constraint_targets_with_code(
            constraint,
            ConstraintCommandErrorCode::InvalidTarget,
            2,
            &["line", "point"],
        ),
        _ => invalid_constraint_targets(constraint, 2, &["line", "point"]),
    }
}

fn require_one_point_and_one_line(
    document: &ProjectDocument,
    constraint: &Constraint,
) -> CommandResult {
    match constraint.targets.as_slice() {
        [first, second]
            if is_point_target(document, first)? && is_line_target(document, second) =>
        {
            Ok(())
        }
        [first, second]
            if is_line_target(document, first) && is_point_target(document, second)? =>
        {
            Ok(())
        }
        _ => invalid_constraint_targets(constraint, 2, &["point", "line"]),
    }
}

fn require_single_point(document: &ProjectDocument, constraint: &Constraint) -> CommandResult {
    match constraint.targets.as_slice() {
        [target] if is_point_target(document, target)? => Ok(()),
        _ => invalid_constraint_targets(constraint, 1, &["point"]),
    }
}

fn require_two_points(
    document: &ProjectDocument,
    constraint: &Constraint,
    reason: &'static str,
) -> CommandResult {
    match constraint.targets.as_slice() {
        [first, second]
            if is_point_target(document, first)? && is_point_target(document, second)? =>
        {
            Ok(())
        }
        _ => invalid_constraint_targets_with_reason(constraint, 2, &["point"], reason),
    }
}

fn require_single_line(document: &ProjectDocument, constraint: &Constraint) -> CommandResult {
    match constraint.targets.as_slice() {
        [target] if is_line_target(document, target) => Ok(()),
        _ => invalid_constraint_targets(constraint, 1, &["line"]),
    }
}

fn require_two_lines(
    document: &ProjectDocument,
    constraint: &Constraint,
    reason: &'static str,
) -> CommandResult {
    match constraint.targets.as_slice() {
        [first, second] if is_line_target(document, first) && is_line_target(document, second) => {
            Ok(())
        }
        _ => invalid_constraint_targets_with_reason(constraint, 2, &["line"], reason),
    }
}

fn require_single_circle(document: &ProjectDocument, constraint: &Constraint) -> CommandResult {
    match constraint.targets.as_slice() {
        [target] if is_circle_target(document, target) => Ok(()),
        _ => invalid_constraint_targets(constraint, 1, &["circle"]),
    }
}

fn require_single_radius_target(
    document: &ProjectDocument,
    constraint: &Constraint,
) -> CommandResult {
    match constraint.targets.as_slice() {
        [target] if is_radius_target(document, target) => Ok(()),
        _ => invalid_constraint_targets(constraint, 1, &["arc", "circle"]),
    }
}

fn require_two_points_and_center_line(
    document: &ProjectDocument,
    constraint: &Constraint,
) -> CommandResult {
    match constraint.targets.as_slice() {
        [first, second, axis]
            if is_point_target(document, first)?
                && is_point_target(document, second)?
                && is_symmetry_axis_target(document, axis) =>
        {
            Ok(())
        }
        _ => invalid_constraint_targets(constraint, 3, &["point", "line", "centerLine"]),
    }
}

fn invalid_constraint_targets(
    constraint: &Constraint,
    required_target_count: usize,
    expected_target_kinds: &[&'static str],
) -> CommandResult {
    invalid_constraint_targets_with_reason(
        constraint,
        required_target_count,
        expected_target_kinds,
        "invalid constraint targets",
    )
}

fn invalid_constraint_targets_with_code(
    constraint: &Constraint,
    code: ConstraintCommandErrorCode,
    required_target_count: usize,
    expected_target_kinds: &[&'static str],
) -> CommandResult {
    Err(CommandError::Constraint(Box::new(ConstraintCommandError {
        code,
        constraint_kind: constraint.kind,
        constraint_id: constraint.id.clone(),
        target_ids: constraint
            .targets
            .iter()
            .map(constraint_target_id)
            .collect(),
        actual_target_count: Some(constraint.targets.len()),
        required_target_count: Some(required_target_count),
        expected_target_kinds: expected_target_kinds.to_vec(),
        invalid_target_ids: constraint
            .targets
            .iter()
            .map(constraint_target_id)
            .collect(),
        existing_constraint_id: None,
        conflicting_constraint_ids: Vec::new(),
    })))
}

fn invalid_constraint_targets_with_reason(
    constraint: &Constraint,
    required_target_count: usize,
    expected_target_kinds: &[&'static str],
    _reason: &'static str,
) -> CommandResult {
    let actual_target_count = constraint.targets.len();
    let code = if actual_target_count < required_target_count {
        ConstraintCommandErrorCode::InsufficientTargets
    } else {
        ConstraintCommandErrorCode::InvalidTarget
    };
    invalid_constraint_targets_with_code(
        constraint,
        code,
        required_target_count,
        expected_target_kinds,
    )
}

fn is_point_target(
    document: &ProjectDocument,
    target: &ConstraintTarget,
) -> Result<bool, CommandError> {
    let Some(entity) = document.entity(constraint_target_entity_id(target)) else {
        return Ok(false);
    };
    Ok(matches_point_target(entity, target))
}

fn is_line_target(document: &ProjectDocument, target: &ConstraintTarget) -> bool {
    let Some(entity) = document.entity(constraint_target_entity_id(target)) else {
        return false;
    };
    matches_line_target(entity, target)
}

fn is_circle_target(document: &ProjectDocument, target: &ConstraintTarget) -> bool {
    let Some(entity) = document.entity(constraint_target_entity_id(target)) else {
        return false;
    };
    matches!(target, ConstraintTarget::Entity(_)) && matches!(entity.kind, EntityKind::Circle(_))
}

fn is_radius_target(document: &ProjectDocument, target: &ConstraintTarget) -> bool {
    let Some(entity) = document.entity(constraint_target_entity_id(target)) else {
        return false;
    };
    matches!(target, ConstraintTarget::Entity(_))
        && matches!(entity.kind, EntityKind::Circle(_) | EntityKind::Arc(_))
}

fn is_symmetry_axis_target(document: &ProjectDocument, target: &ConstraintTarget) -> bool {
    let Some(entity) = document.entity(constraint_target_entity_id(target)) else {
        return false;
    };
    matches!(target, ConstraintTarget::Entity(_))
        && matches!(
            entity.kind,
            EntityKind::LineSegment(_) | EntityKind::CenterLine(_)
        )
}
