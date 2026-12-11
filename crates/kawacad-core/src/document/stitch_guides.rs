use std::collections::{BTreeMap, BTreeSet};

use super::command_applier::point_on_stitch_target;
use super::semantic_operations::project_to_entity;
use super::*;

#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct StitchGuideAnchor {
    pub(super) target_id: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    resolved_index: Option<usize>,
    position_ratio: f64,
}

impl StitchGuideAnchor {
    fn piece<'a>(&self, targets: &'a BTreeMap<String, Vec<Entity>>) -> Option<&'a Entity> {
        targets
            .get(&self.target_id)?
            .get(self.resolved_index.unwrap_or(0))
    }

    fn position(&self, piece: &Entity) -> Option<Point2> {
        if !(0.0..=1.0).contains(&self.position_ratio) {
            return None;
        }
        point_on_stitch_target(piece, self.position_ratio).ok()
    }
}

impl ProjectDocument {
    pub(super) fn stitch_guide_target_pieces(&self, id: &str) -> Option<Vec<Entity>> {
        if let Some(entity) = self.entity(id) {
            return matches!(
                entity.kind,
                EntityKind::LineSegment(_) | EntityKind::Arc(_) | EntityKind::Circle(_)
            )
            .then(|| vec![entity.clone()]);
        }
        let derived = self.derived_element(id)?;
        if !matches!(derived.kind, DerivedElementKind::OffsetCurve(_)) {
            return None;
        }
        self.resolve_derived_element(derived).ok()
    }

    pub(super) fn anchor_stitch_guide(
        &self,
        position: Point2,
        targets: &[(String, Vec<Entity>)],
    ) -> Option<StitchGuideAnchor> {
        let (id, index, position_ratio, _) = targets
            .iter()
            .flat_map(|(id, pieces)| {
                pieces.iter().enumerate().filter_map(move |(index, piece)| {
                    let (ratio, distance) = project_to_entity(position, piece)?;
                    (distance <= GEOMETRY_EPSILON_MM).then_some((id, index, ratio, distance))
                })
            })
            .min_by(|left, right| left.3.total_cmp(&right.3))?;
        Some(StitchGuideAnchor {
            target_id: id.clone(),
            resolved_index: self.entity(id).is_none().then_some(index),
            position_ratio,
        })
    }

    fn guide_targets(&self, ids: &BTreeSet<String>) -> BTreeMap<String, Vec<Entity>> {
        ids.iter()
            .filter_map(|id| Some((id.clone(), self.stitch_guide_target_pieces(id)?)))
            .collect()
    }

    fn guide_target_ids(&self) -> BTreeSet<String> {
        self.stitch_guide_anchors
            .values()
            .map(|anchor| anchor.target_id.clone())
            .collect()
    }

    pub(super) fn validate_stitch_guide_anchors(&self) -> Result<(), DocumentValidationError> {
        let targets = self.guide_targets(&self.guide_target_ids());
        for (id, anchor) in &self.stitch_guide_anchors {
            let valid = self.entity(id).is_some_and(|entity| {
                let EntityKind::Point(point) = entity.kind else {
                    return false;
                };
                anchor
                    .piece(&targets)
                    .and_then(|piece| anchor.position(piece))
                    .is_some_and(|expected| points_approximately_equal(point, expected))
            });
            if !valid {
                return Err(DocumentValidationError::InvalidValue {
                    field: "stitch guide anchor",
                    reason: "must reference a point on an existing stitch line",
                });
            }
        }
        Ok(())
    }

    pub(super) fn update_stitch_guide_positions(&mut self, previous: &Self) {
        if self.stitch_guide_anchors.is_empty() {
            return;
        }
        let ids = self.guide_target_ids();
        let targets = self.guide_targets(&ids);
        let old_targets = previous.guide_targets(&ids);
        let constrained = self
            .constraints
            .iter()
            .flat_map(|rule| rule.targets.iter().map(constraint_target_entity_id))
            .map(str::to_owned)
            .collect::<BTreeSet<_>>();
        let mut preserved = BTreeMap::new();
        let mut positions = BTreeMap::new();
        let mut source_matches = BTreeMap::new();

        for (id, anchor) in &self.stitch_guide_anchors {
            let Some(EntityKind::Point(point)) = self.entity(id).map(|entity| &entity.kind) else {
                continue;
            };
            let Some(piece) = anchor.piece(&targets) else {
                continue;
            };
            if constrained.contains(id) {
                continue;
            }
            if previous.stitch_guide_anchors.get(id) == Some(anchor) {
                let Some(old_piece) = anchor.piece(&old_targets) else {
                    continue;
                };
                if old_piece.kind != piece.kind
                    || (anchor.resolved_index.is_some()
                        && self.derived_elements != previous.derived_elements)
                {
                    let same_source = source_matches
                        .entry((&anchor.target_id, anchor.resolved_index))
                        .or_insert_with(|| {
                            old_piece.id == piece.id
                                && std::mem::discriminant(&old_piece.kind)
                                    == std::mem::discriminant(&piece.kind)
                                && (anchor.resolved_index.is_none()
                                    || matches!(
                                        (
                                            previous.offset_piece_origin(&anchor.target_id, &old_piece.id),
                                            self.offset_piece_origin(&anchor.target_id, &piece.id),
                                        ),
                                        (Ok(old), Ok(new)) if old == new
                                    ))
                        });
                    if !*same_source {
                        continue;
                    }
                }
                // Moving a guide point independently turns it into an ordinary point.
                if old_piece.kind == piece.kind
                    && previous
                        .entity(id)
                        .is_some_and(|entity| entity.kind != EntityKind::Point(*point))
                {
                    continue;
                }
            }
            if let Some(expected) = anchor.position(piece) {
                if !points_approximately_equal(*point, expected) {
                    positions.insert(id.clone(), expected);
                }
                preserved.insert(id.clone(), anchor.clone());
            }
        }
        for entity in &mut self.entities {
            if let Some(position) = positions.get(&entity.id) {
                entity.kind = EntityKind::Point(*position);
            }
        }
        self.stitch_guide_anchors = preserved;
    }
}
