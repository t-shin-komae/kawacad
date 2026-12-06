use super::*;
use crate::parameters::ParameterId;

impl ProjectDocument {
    /// 対象とパラメータ参照を確認した上で拘束を追加する。
    pub(crate) fn add_constraint(&mut self, constraint: Constraint) -> CommandResult {
        ensure_non_empty_id("constraint", &constraint.id)?;
        ensure_unique_id(
            self.constraints.iter().map(|existing| existing.id.as_str()),
            "constraint",
            &constraint.id,
        )?;
        self.validate_constraint_edit(&constraint)?;
        self.ensure_no_duplicate_constraint(&constraint)?;

        let (accepted_constraint, updated_entities) =
            self.solve_constraint_edit(constraint, self.constraints.len())?;

        let constraint_id = accepted_constraint.id.clone();
        let creates_dimension_annotation = matches!(
            accepted_constraint.kind,
            ConstraintKind::Distance
                | ConstraintKind::HorizontalDistance
                | ConstraintKind::VerticalDistance
                | ConstraintKind::PointLineDistance
                | ConstraintKind::LineLineDistance
                | ConstraintKind::SegmentLength
                | ConstraintKind::Angle
                | ConstraintKind::Diameter
                | ConstraintKind::Radius
                | ConstraintKind::EllipseFirstAxis
                | ConstraintKind::EllipseSecondAxis
                | ConstraintKind::EllipseAngle
        );

        self.entities = updated_entities;
        self.view_annotations
            .dimension_constraint_annotations
            .retain(|annotation| annotation.constraint_id != constraint_id);
        self.constraints.push(accepted_constraint);
        if creates_dimension_annotation {
            self.view_annotations.dimension_constraint_annotations.push(
                DimensionConstraintAnnotation {
                    constraint_id,
                    label_offset_mm: Point2::new(0.0, 0.0),
                    overall_offset_mm: Point2::new(0.0, 0.0),
                    visible: true,
                },
            );
        }
        Ok(())
    }

    fn ensure_no_duplicate_constraint(&self, candidate: &Constraint) -> CommandResult {
        if let Some(existing) = self.constraints.iter().find(|existing| {
            existing.id != candidate.id && constraints_are_duplicates(self, existing, candidate)
        }) {
            return Err(CommandError::Constraint(Box::new(ConstraintCommandError {
                code: ConstraintCommandErrorCode::Duplicate,
                constraint_kind: candidate.kind,
                constraint_id: candidate.id.clone(),
                target_ids: candidate.targets.iter().map(constraint_target_id).collect(),
                actual_target_count: Some(candidate.targets.len()),
                required_target_count: None,
                expected_target_kinds: Vec::new(),
                invalid_target_ids: Vec::new(),
                existing_constraint_id: Some(existing.id.clone()),
                conflicting_constraint_ids: Vec::new(),
            })));
        }
        Ok(())
    }

    /// 既存拘束を検証済みの新しい内容で置き換える。
    pub(crate) fn update_constraint(&mut self, constraint: Constraint) -> CommandResult {
        ensure_non_empty_id("constraint", &constraint.id)?;
        self.validate_constraint_edit(&constraint)?;

        let index = self
            .constraints
            .iter()
            .position(|existing| existing.id == constraint.id)
            .ok_or_else(|| CommandError::missing("constraint", constraint.id.clone()))?;

        self.ensure_no_duplicate_constraint(&constraint)?;
        let (accepted_constraint, updated_entities) =
            self.solve_constraint_edit(constraint, index)?;

        self.entities = updated_entities;
        self.constraints[index] = accepted_constraint;
        if self.constraints[index].value.is_some() {
            self.ensure_derived_elements_resolve()?;
        }
        Ok(())
    }

    fn validate_constraint_edit(&self, constraint: &Constraint) -> CommandResult {
        for (index, target) in constraint.targets.iter().enumerate() {
            if !is_derived_constraint_target(self, constraint, index, target) {
                self.ensure_entity_exists("constraint", constraint_target_entity_id(target))?;
            }
        }

        if let Some(ConstraintValue::Parameter(parameter_id)) = &constraint.value {
            self.ensure_parameter_exists("constraint", parameter_id)?;
        }

        validate_constraint_semantics(self, constraint)?;
        if matches!(
            constraint.value,
            Some(ConstraintValue::FixedMm(_) | ConstraintValue::Parameter(_))
        ) {
            let mm = resolve_length_value_mm(
                &self.parameters,
                constraint.value.as_ref(),
                "dimension value",
            )?;
            validate_positive_dimension("dimension value", mm)?;
        }
        Ok(())
    }

    fn solve_constraint_edit(
        &self,
        mut constraint: Constraint,
        index: usize,
    ) -> CommandResult<(Constraint, Vec<Entity>)> {
        let mut constraints = self.constraints.clone();
        let drives_existing_dimension = if let Some(previous) = constraints.get_mut(index) {
            let drives = previous.value.is_some() && constraint.value.is_some();
            *previous = constraint.clone();
            drives
        } else {
            constraints.push(constraint.clone());
            false
        };

        let solve_from_current = |constraints: &[Constraint]| {
            ConstraintSolver::solve_constraints_from_entities(
                self,
                &self.parameters,
                &self.entities,
                constraints,
            )
        };
        let entities = if drives_existing_dimension {
            ConstraintSolver::solve_driving_dimension(self, &self.parameters, &constraints)?
        } else {
            solve_from_current(&constraints)?
        };

        match self.ensure_constraints_not_conflicting(entities.clone(), constraints.clone()) {
            Ok(()) => Ok((constraint, entities)),
            Err(_) if constraint.kind == ConstraintKind::Coincident => {
                // 一致拘束は対象順を反転し、移動する側を入れ替えて再試行する。
                constraint.targets.reverse();
                constraints[index] = constraint.clone();
                let entities = solve_from_current(&constraints)?;
                self.ensure_constraints_not_conflicting(entities.clone(), constraints)?;
                Ok((constraint, entities))
            }
            Err(error) => Err(error),
        }
    }

    /// 拘束の対象や種別を保持したまま固定値だけを変更する。
    pub(crate) fn set_constraint_value(
        &mut self,
        constraint_id: &str,
        value: ConstraintValue,
    ) -> CommandResult {
        let mut constraint = self
            .constraints
            .iter()
            .find(|constraint| constraint.id == constraint_id)
            .cloned()
            .ok_or_else(|| CommandError::missing("constraint", constraint_id))?;
        constraint.value = Some(value);
        self.update_constraint(constraint)
    }

    /// 拘束の対象や種別を保持したままパラメータ参照へ切り替える。
    pub(crate) fn set_constraint_parameter(
        &mut self,
        constraint_id: &str,
        parameter_id: ParameterId,
    ) -> CommandResult {
        self.set_constraint_value(constraint_id, ConstraintValue::Parameter(parameter_id))
    }

    pub(crate) fn delete_constraint(&mut self, constraint_id: &str) -> CommandResult {
        delete_by_id(
            &mut self.constraints,
            "constraint",
            constraint_id,
            |constraint| &constraint.id,
        )?;
        self.view_annotations
            .dimension_constraint_annotations
            .retain(|annotation| annotation.constraint_id != constraint_id);
        Ok(())
    }
}
