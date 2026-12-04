use kawacad_core::constraints::{ConstraintStatus, ConstraintValue};
use kawacad_core::document::ProjectDocument;
use kawacad_core::print::PrintSettings;
use kawacad_core::snapshot::{CanvasViewMode, DrawingSnapshot};
use std::collections::BTreeMap;
use std::hash::{DefaultHasher, Hash, Hasher};

#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
enum CoreConstraintStatus {
    Unknown,
    UnderConstrained,
    FullyConstrained,
    OverConstrained,
    Conflicting,
}

#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct CoreDocumentState {
    snapshot: CoreDocumentSnapshotSummary,
    history: CoreHistoryState,
    persistence: CorePersistenceState,
    settings: PrintSettings,
    #[serde(skip_serializing_if = "Option::is_none")]
    mutation: Option<CoreMutationResult>,
    layers: Vec<kawacad_core::layers::Layer>,
    shared_styles: Vec<kawacad_core::shared_styles::SharedStyle>,
    parameters: Vec<CoreParameterUsage>,
    parts: Vec<kawacad_core::parts::Part>,
    entities: Vec<CoreDrawingEntity>,
    canvas_projection: kawacad_core::snapshot::CanvasProjection,
    derived_elements: Vec<kawacad_core::derived::DerivedElement>,
    free_texts: Vec<kawacad_core::free_text::FreeText>,
    round_holes: Vec<kawacad_core::round_holes::RoundHole>,
    stitch_start_points: Vec<kawacad_core::stitch_start_points::StitchStartPoint>,
    measurement_annotations: Vec<kawacad_core::measurement::MeasurementAnnotation>,
    measurement_evaluations: Vec<kawacad_core::measurement::MeasurementEvaluation>,
    dimension_constraint_annotations: Vec<kawacad_core::measurement::DimensionConstraintAnnotation>,
    warnings: Vec<kawacad_core::document::DocumentWarning>,
    entity_constraint_statuses: Vec<CoreEntityConstraintStatus>,
    coincident_point_groups: Vec<CoreCoincidentPointGroup>,
    constraints: Vec<kawacad_core::constraints::Constraint>,
}

#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct CorePersistenceState {
    is_dirty: bool,
    revision: String,
}

#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct CoreDrawingEntity {
    #[serde(flatten)]
    entity: kawacad_core::geometry::Entity,
    #[serde(flatten)]
    metadata: kawacad_core::snapshot::DrawingEntityMetadata,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct CoreMutationResult {
    created: CoreMutationIds,
    updated: CoreMutationIds,
    deleted: CoreMutationIds,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct CoreMutationIds {
    layer_ids: Vec<String>,
    shared_style_ids: Vec<String>,
    parameter_ids: Vec<String>,
    part_ids: Vec<String>,
    entity_ids: Vec<String>,
    derived_element_ids: Vec<String>,
    free_text_ids: Vec<String>,
    round_hole_ids: Vec<String>,
    stitch_start_point_ids: Vec<String>,
    constraint_ids: Vec<String>,
    measurement_annotation_ids: Vec<String>,
    dimension_constraint_annotation_ids: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct CoreHistoryState {
    can_undo: bool,
    can_redo: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct CoreEntityConstraintStatus {
    entity_id: String,
    status: CoreConstraintStatus,
    remaining_dof: usize,
}

#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct CoreCoincidentPointGroup {
    id: String,
    representative: kawacad_core::geometry::Point2,
    targets: Vec<kawacad_core::constraints::ConstraintTarget>,
}

#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct CoreDocumentSnapshotSummary {
    statistics: CoreDocumentStatistics,
    edit_display_summary: CoreConstraintSummary,
    output_preview_summary: CoreConstraintSummary,
}

#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct CoreDocumentStatistics {
    layer_count: usize,
    shared_style_count: usize,
    parameter_count: usize,
    part_count: usize,
    entity_count: usize,
    derived_element_count: usize,
    constraint_count: usize,
}

#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct CoreConstraintSummary {
    visible_entity_count: usize,
    constraint_count: usize,
    constraint_status: CoreConstraintStatus,
}

#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct CoreParameterUsage {
    id: String,
    name: String,
    value_mm: f64,
    unit: kawacad_core::parameters::ParameterUnit,
    memo: String,
    usage_count: usize,
    used_constraint_ids: Vec<String>,
    unused: bool,
}

pub(super) fn document_state_json_with_context(
    document: &ProjectDocument,
    view_mode: CanvasViewMode,
    is_dirty: bool,
    mutation: Option<CoreMutationResult>,
) -> String {
    serde_json::to_string(&document_state_with_context(
        document, view_mode, is_dirty, mutation,
    ))
    .expect("document state should serialize")
}

fn document_state_with_context(
    document: &ProjectDocument,
    view_mode: CanvasViewMode,
    is_dirty: bool,
    mutation: Option<CoreMutationResult>,
) -> CoreDocumentState {
    let edit_display_snapshot = document.drawing_snapshot(CanvasViewMode::EditDisplay);
    let output_preview_snapshot = document.drawing_snapshot(CanvasViewMode::OutputPreview);
    let constraint_count = user_constraint_count(document);
    let edit_display_summary = summarize_snapshot(&edit_display_snapshot, constraint_count);
    let output_preview_summary = summarize_snapshot(&output_preview_snapshot, constraint_count);
    let visible_snapshot = match view_mode {
        CanvasViewMode::EditDisplay => edit_display_snapshot,
        CanvasViewMode::OutputPreview => output_preview_snapshot,
    };
    let drawing_metadata = document
        .drawing_entity_metadata(view_mode)
        .into_iter()
        .map(|item| (item.entity_id.clone(), item))
        .collect::<BTreeMap<_, _>>();
    CoreDocumentState {
        snapshot: CoreDocumentSnapshotSummary {
            statistics: CoreDocumentStatistics {
                layer_count: document.layers().len(),
                shared_style_count: document.shared_styles().len(),
                parameter_count: document.parameters().len(),
                part_count: document.parts().len(),
                entity_count: document.entities().len(),
                derived_element_count: document.derived_elements().len(),
                constraint_count,
            },
            edit_display_summary,
            output_preview_summary,
        },
        history: CoreHistoryState {
            can_undo: document.can_undo(),
            can_redo: document.can_redo(),
        },
        persistence: CorePersistenceState {
            is_dirty,
            revision: persistence_revision(document),
        },
        settings: document.settings().clone(),
        mutation,
        layers: document.layers().to_vec(),
        shared_styles: document.shared_styles().to_vec(),
        parameters: parameters_with_usage(document),
        parts: document.parts().to_vec(),
        entities: visible_snapshot
            .entities
            .into_iter()
            .map(|entity| CoreDrawingEntity {
                metadata: drawing_metadata
                    .get(&entity.id)
                    .cloned()
                    .unwrap_or_else(|| kawacad_core::snapshot::DrawingEntityMetadata {
                        entity_id: entity.id.clone(),
                        ..Default::default()
                    }),
                entity,
            })
            .collect(),
        canvas_projection: document.canvas_projection(view_mode),
        derived_elements: document.derived_elements().to_vec(),
        free_texts: document.free_texts().to_vec(),
        round_holes: document.round_holes().to_vec(),
        stitch_start_points: document.stitch_start_points().to_vec(),
        measurement_annotations: document.measurement_annotations().to_vec(),
        measurement_evaluations: document.measurement_evaluations(),
        dimension_constraint_annotations: document.dimension_constraint_annotations().to_vec(),
        warnings: document.document_warnings().to_vec(),
        entity_constraint_statuses: document
            .entity_constraint_statuses()
            .into_iter()
            .map(|status| CoreEntityConstraintStatus {
                entity_id: status.entity_id,
                status: CoreConstraintStatus::from(status.status),
                remaining_dof: status.remaining_dof,
            })
            .collect(),
        coincident_point_groups: document
            .coincident_point_groups()
            .into_iter()
            .map(|group| CoreCoincidentPointGroup {
                id: group.id,
                representative: group.representative,
                targets: group.targets,
            })
            .collect(),
        constraints: document
            .constraints()
            .iter()
            .filter(|constraint| !is_implicit_constraint_id(&constraint.id))
            .cloned()
            .collect(),
    }
}

fn summarize_snapshot(
    snapshot: &DrawingSnapshot,
    constraint_count: usize,
) -> CoreConstraintSummary {
    CoreConstraintSummary {
        visible_entity_count: snapshot.entities.len(),
        constraint_count,
        constraint_status: CoreConstraintStatus::from(snapshot.constraint_status),
    }
}

fn persistence_revision(document: &ProjectDocument) -> String {
    let bytes = serde_json::to_vec(document).expect("project document should serialize");
    let mut hasher = DefaultHasher::new();
    bytes.hash(&mut hasher);
    format!("{:016x}", hasher.finish())
}

pub(super) fn mutation_between(
    before: &ProjectDocument,
    after: &ProjectDocument,
) -> CoreMutationResult {
    let (created_layers, updated_layers, deleted_layers) =
        collection_diff(before.layers(), after.layers(), |item| item.id.as_str());
    let (created_styles, updated_styles, deleted_styles) =
        collection_diff(before.shared_styles(), after.shared_styles(), |item| {
            item.id.as_str()
        });
    let (created_parameters, updated_parameters, deleted_parameters) =
        collection_diff(before.parameters(), after.parameters(), |item| {
            item.id.as_str()
        });
    let (created_parts, updated_parts, deleted_parts) =
        collection_diff(before.parts(), after.parts(), |item| item.id.as_str());
    let (created_entities, updated_entities, deleted_entities) =
        collection_diff(before.entities(), after.entities(), |item| item.id.as_str());
    let (created_derived, updated_derived, deleted_derived) = collection_diff(
        before.derived_elements(),
        after.derived_elements(),
        |item| item.id.as_str(),
    );
    let (created_texts, updated_texts, deleted_texts) =
        collection_diff(before.free_texts(), after.free_texts(), |item| {
            item.id.as_str()
        });
    let (created_holes, updated_holes, deleted_holes) =
        collection_diff(before.round_holes(), after.round_holes(), |item| {
            item.id.as_str()
        });
    let (created_stitches, updated_stitches, deleted_stitches) = collection_diff(
        before.stitch_start_points(),
        after.stitch_start_points(),
        |item| item.id.as_str(),
    );
    let (mut created_constraints, mut updated_constraints, mut deleted_constraints) =
        collection_diff(before.constraints(), after.constraints(), |item| {
            item.id.as_str()
        });
    for ids in [
        &mut created_constraints,
        &mut updated_constraints,
        &mut deleted_constraints,
    ] {
        ids.retain(|id| !is_implicit_constraint_id(id));
    }
    let (created_measurements, updated_measurements, deleted_measurements) = collection_diff(
        before.measurement_annotations(),
        after.measurement_annotations(),
        |item| item.id.as_str(),
    );
    let (created_dimensions, updated_dimensions, deleted_dimensions) = collection_diff(
        before.dimension_constraint_annotations(),
        after.dimension_constraint_annotations(),
        |item| item.constraint_id.as_str(),
    );

    CoreMutationResult {
        created: CoreMutationIds {
            layer_ids: created_layers,
            shared_style_ids: created_styles,
            parameter_ids: created_parameters,
            part_ids: created_parts,
            entity_ids: created_entities,
            derived_element_ids: created_derived,
            free_text_ids: created_texts,
            round_hole_ids: created_holes,
            stitch_start_point_ids: created_stitches,
            constraint_ids: created_constraints,
            measurement_annotation_ids: created_measurements,
            dimension_constraint_annotation_ids: created_dimensions,
        },
        updated: CoreMutationIds {
            layer_ids: updated_layers,
            shared_style_ids: updated_styles,
            parameter_ids: updated_parameters,
            part_ids: updated_parts,
            entity_ids: updated_entities,
            derived_element_ids: updated_derived,
            free_text_ids: updated_texts,
            round_hole_ids: updated_holes,
            stitch_start_point_ids: updated_stitches,
            constraint_ids: updated_constraints,
            measurement_annotation_ids: updated_measurements,
            dimension_constraint_annotation_ids: updated_dimensions,
        },
        deleted: CoreMutationIds {
            layer_ids: deleted_layers,
            shared_style_ids: deleted_styles,
            parameter_ids: deleted_parameters,
            part_ids: deleted_parts,
            entity_ids: deleted_entities,
            derived_element_ids: deleted_derived,
            free_text_ids: deleted_texts,
            round_hole_ids: deleted_holes,
            stitch_start_point_ids: deleted_stitches,
            constraint_ids: deleted_constraints,
            measurement_annotation_ids: deleted_measurements,
            dimension_constraint_annotation_ids: deleted_dimensions,
        },
    }
}

fn collection_diff<T, F>(
    before: &[T],
    after: &[T],
    id: F,
) -> (Vec<String>, Vec<String>, Vec<String>)
where
    T: PartialEq,
    F: Fn(&T) -> &str,
{
    let before_by_id = before
        .iter()
        .map(|item| (id(item), item))
        .collect::<BTreeMap<_, _>>();
    let after_by_id = after
        .iter()
        .map(|item| (id(item), item))
        .collect::<BTreeMap<_, _>>();
    let created = after_by_id
        .keys()
        .filter(|item_id| !before_by_id.contains_key(*item_id))
        .map(|item_id| (*item_id).to_owned())
        .collect();
    let updated = after_by_id
        .iter()
        .filter(|(item_id, item)| {
            before_by_id
                .get(*item_id)
                .is_some_and(|previous| *previous != **item)
        })
        .map(|(item_id, _)| (*item_id).to_owned())
        .collect();
    let deleted = before_by_id
        .keys()
        .filter(|item_id| !after_by_id.contains_key(*item_id))
        .map(|item_id| (*item_id).to_owned())
        .collect();
    (created, updated, deleted)
}

fn is_implicit_constraint_id(id: &str) -> bool {
    id.starts_with("constraint:implicit:")
}

fn user_constraint_count(document: &ProjectDocument) -> usize {
    document
        .constraints()
        .iter()
        .filter(|constraint| !is_implicit_constraint_id(&constraint.id))
        .count()
}

fn parameters_with_usage(document: &ProjectDocument) -> Vec<CoreParameterUsage> {
    document
        .parameters()
        .iter()
        .map(|parameter| {
            let used_constraint_ids: Vec<String> = document
                .constraints()
                .iter()
                .filter(|constraint| {
                    !is_implicit_constraint_id(&constraint.id)
                        && matches!(
                            constraint.value,
                            Some(ConstraintValue::Parameter(ref parameter_id))
                                if parameter_id == &parameter.id
                        )
                })
                .map(|constraint| constraint.id.clone())
                .collect();
            let used_derived_element_ids: Vec<String> = document
                .derived_elements()
                .iter()
                .filter(|derived_element| match &derived_element.kind {
                    kawacad_core::derived::DerivedElementKind::OffsetCurve(offset_curve) => {
                        matches!(
                            offset_curve.distance,
                            ConstraintValue::Parameter(ref parameter_id) if parameter_id == &parameter.id
                        )
                    }
                    kawacad_core::derived::DerivedElementKind::Fillet(fillet) => {
                        matches!(
                            fillet.radius,
                            ConstraintValue::Parameter(ref parameter_id) if parameter_id == &parameter.id
                        )
                    }
                })
                .map(|derived_element| derived_element.id.clone())
                .collect();
            let unused = used_constraint_ids.is_empty() && used_derived_element_ids.is_empty();
            CoreParameterUsage {
                id: parameter.id.clone(),
                name: parameter.name.clone(),
                value_mm: parameter.value_mm,
                unit: parameter.unit,
                memo: parameter.memo.clone(),
                usage_count: used_constraint_ids.len() + used_derived_element_ids.len(),
                used_constraint_ids: used_constraint_ids
                    .into_iter()
                    .chain(used_derived_element_ids)
                    .collect(),
                unused,
            }
        })
        .collect()
}

impl From<ConstraintStatus> for CoreConstraintStatus {
    fn from(value: ConstraintStatus) -> Self {
        match value {
            ConstraintStatus::Unknown => Self::Unknown,
            ConstraintStatus::UnderConstrained => Self::UnderConstrained,
            ConstraintStatus::FullyConstrained => Self::FullyConstrained,
            ConstraintStatus::OverConstrained => Self::OverConstrained,
            ConstraintStatus::Conflicting => Self::Conflicting,
        }
    }
}
