use super::*;

impl ProjectDocument {
    /// 名前付きパラメータを追加する。
    pub(crate) fn add_parameter(&mut self, parameter: Parameter) -> CommandResult {
        validate_parameter(&parameter)?;
        ensure_unique_id(
            self.parameters.iter().map(|existing| existing.id.as_str()),
            "parameter",
            &parameter.id,
        )?;
        ensure_unique_parameter_name(self.parameters.iter(), &parameter.name, None)?;

        self.parameters.push(parameter);
        Ok(())
    }

    /// 既存パラメータを検証済みの新しい内容で置き換える。
    pub(crate) fn update_parameter(&mut self, parameter: Parameter) -> CommandResult {
        validate_parameter(&parameter)?;
        ensure_unique_parameter_name(self.parameters.iter(), &parameter.name, Some(&parameter.id))?;
        let parameter_id = parameter.id.clone();
        self.validate_parameter_dimension_value(&parameter_id, parameter.value_mm)?;
        let existing = self
            .parameters
            .iter_mut()
            .find(|existing| existing.id == parameter_id)
            .ok_or_else(|| CommandError::missing("parameter", parameter.id.clone()))?;
        *existing = parameter;
        self.resolve_parameter_edit()
    }

    /// パラメータを削除し、すべての参照を固定値へ変換する。
    pub(crate) fn delete_parameter(
        &mut self,
        parameter_id: &str,
        replacement_value_mm: f64,
    ) -> CommandResult {
        validate_non_negative_finite("replacement value", replacement_value_mm)?;
        self.validate_parameter_dimension_value(parameter_id, replacement_value_mm)?;
        delete_by_id(
            &mut self.parameters,
            "parameter",
            parameter_id,
            |parameter| &parameter.id,
        )?;

        for constraint in &mut self.constraints {
            if matches!(
                constraint.value,
                Some(ConstraintValue::Parameter(ref id)) if id == parameter_id
            ) {
                constraint.value = Some(ConstraintValue::FixedMm(replacement_value_mm));
            }
        }
        for derived_element in &mut self.derived_elements {
            match &mut derived_element.kind {
                DerivedElementKind::OffsetCurve(offset_curve) => {
                    if matches!(
                        offset_curve.distance,
                        ConstraintValue::Parameter(ref id) if id == parameter_id
                    ) {
                        offset_curve.distance = ConstraintValue::FixedMm(replacement_value_mm);
                    }
                }
                DerivedElementKind::Fillet(fillet) => {
                    if matches!(
                        fillet.radius,
                        ConstraintValue::Parameter(ref id) if id == parameter_id
                    ) {
                        fillet.radius = ConstraintValue::FixedMm(replacement_value_mm);
                    }
                }
            }
        }

        self.resolve_parameter_edit()
    }

    /// 既存パラメータの値をミリメートル単位で更新する。
    pub(crate) fn set_parameter_value(
        &mut self,
        parameter_id: &str,
        value_mm: f64,
    ) -> CommandResult {
        validate_non_negative_finite("parameter value", value_mm)?;
        self.validate_parameter_dimension_value(parameter_id, value_mm)?;
        let parameter = self
            .parameters
            .iter_mut()
            .find(|parameter| parameter.id == parameter_id)
            .ok_or_else(|| CommandError::missing("parameter", parameter_id))?;

        parameter.value_mm = value_mm;
        self.resolve_parameter_edit()
    }

    fn validate_parameter_dimension_value(
        &self,
        parameter_id: &str,
        value_mm: f64,
    ) -> CommandResult {
        let refers_to_parameter = |value: &ConstraintValue| matches!(value, ConstraintValue::Parameter(id) if id == parameter_id);
        let used_as_dimension = self
            .constraints
            .iter()
            .any(|rule| rule.value.as_ref().is_some_and(refers_to_parameter))
            || self
                .derived_elements
                .iter()
                .any(|element| match &element.kind {
                    DerivedElementKind::OffsetCurve(offset) => {
                        refers_to_parameter(&offset.distance)
                    }
                    DerivedElementKind::Fillet(fillet) => refers_to_parameter(&fillet.radius),
                });
        if used_as_dimension {
            validate_positive_dimension("dimension value", value_mm)?;
        }
        Ok(())
    }

    fn resolve_parameter_edit(&mut self) -> CommandResult {
        // 編集候補にだけ適用されるため、失敗時は呼び出し元が候補を破棄する。
        let entities =
            ConstraintSolver::solve_driving_dimension(self, &self.parameters, &self.constraints)?;
        self.ensure_constraints_not_conflicting(entities.clone(), self.constraints.clone())?;
        self.entities = entities;
        self.ensure_derived_elements_resolve()
    }
}

fn ensure_unique_parameter_name<'a>(
    mut parameters: impl Iterator<Item = &'a Parameter>,
    candidate: &str,
    excluded_id: Option<&str>,
) -> CommandResult {
    if parameters.any(|parameter| {
        Some(parameter.id.as_str()) != excluded_id && parameter.name.trim() == candidate.trim()
    }) {
        return Err(CommandError::InvalidValue {
            field: "parameter name",
            reason: "must be unique",
        });
    }
    Ok(())
}
