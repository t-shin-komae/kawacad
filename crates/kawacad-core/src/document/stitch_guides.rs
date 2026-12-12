use std::collections::{BTreeMap, BTreeSet};

use super::command_applier::point_on_stitch_target;
use super::semantic_operations::project_to_entity;
use super::*;

use crate::geometry::{StitchGuideAnchor, StitchGuideHole};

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

    pub(super) fn guide_holes(&self) -> impl Iterator<Item = (&str, &[StitchGuideHole])> {
        self.entities
            .iter()
            .filter_map(|entity| match &entity.kind {
                EntityKind::StitchGuide(holes) => Some((entity.id.as_str(), holes.as_slice())),
                _ => None,
            })
    }

    fn guide_target_ids(&self) -> BTreeSet<String> {
        self.stitch_guide_anchors
            .values()
            .chain(
                self.guide_holes()
                    .flat_map(|(_, holes)| holes.iter().filter_map(|hole| hole.anchor.as_ref())),
            )
            .map(|anchor| anchor.target_id.clone())
            .collect()
    }

    pub(super) fn validate_stitch_guide_anchors(&self) -> Result<(), DocumentValidationError> {
        let targets = self.guide_targets(&self.guide_target_ids());
        let on_seam = |point, anchor: &StitchGuideAnchor| {
            anchor
                .piece(&targets)
                .and_then(|piece| anchor.position(piece))
                .is_some_and(|expected| points_approximately_equal(point, expected))
        };
        let valid_old_points = self.stitch_guide_anchors.iter().all(|(id, anchor)| {
            matches!(self.entity(id).map(|entity| &entity.kind),
                Some(EntityKind::Point(point)) if on_seam(*point, anchor))
        });
        let valid_guides = self.guide_holes().all(|(_, holes)| {
            holes.iter().all(|hole| {
                hole.anchor
                    .as_ref()
                    .is_none_or(|anchor| on_seam(hole.position, anchor))
            })
        });
        if !valid_old_points || !valid_guides {
            return Err(DocumentValidationError::InvalidValue {
                field: "stitch guide anchor",
                reason: "must reference a point on an existing stitch line",
            });
        }
        Ok(())
    }

    fn remap_offset_guide_pieces(
        &self,
        previous: &Self,
        target: &str,
        old_pieces: &[Entity],
        pieces: &[Entity],
    ) -> CommandResult<Vec<Option<usize>>> {
        let old_origins = previous.offset_piece_origins(target)?;
        let origins = self.offset_piece_origins(target)?;
        let index_by_origin = pieces
            .iter()
            .enumerate()
            .filter_map(|(index, piece)| origins.get(&piece.id).map(|origin| (origin, index)))
            .collect::<BTreeMap<_, _>>();
        Ok(old_pieces
            .iter()
            .map(|piece| {
                old_origins
                    .get(&piece.id)
                    .and_then(|origin| index_by_origin.get(origin).copied())
            })
            .collect())
    }

    pub(super) fn update_stitch_guide_positions(&mut self, previous: &Self) {
        let ids = self.guide_target_ids();
        if ids.is_empty() {
            return;
        }
        let targets = self.guide_targets(&ids);
        let old_targets = previous.guide_targets(&ids);
        let constrained = self
            .constraints
            .iter()
            .flat_map(|rule| rule.targets.iter().map(constraint_target_entity_id))
            .map(str::to_owned)
            .collect::<BTreeSet<_>>();
        let derived_changed = self.derived_elements != previous.derived_elements;
        let remapped = targets
            .iter()
            .filter_map(|(id, pieces)| {
                let old_pieces = old_targets.get(id)?;
                (self.derived_element(id).is_some() && (derived_changed || pieces != old_pieces))
                    .then(|| {
                        (
                            id,
                            self.remap_offset_guide_pieces(previous, id, old_pieces, pieces)
                                .unwrap_or_default(),
                        )
                    })
            })
            .collect::<BTreeMap<_, _>>();
        let update = |point: Point2, anchor: &StitchGuideAnchor, old_position: Option<Point2>| {
            let mut updated = anchor.clone();
            if let (Some(_), Some(old_index), Some(indices)) = (
                old_position,
                anchor.resolved_index,
                remapped.get(&anchor.target_id),
            ) {
                updated.resolved_index = Some(indices.get(old_index).copied().flatten()?);
            }
            let piece = updated.piece(&targets)?;
            let expected = updated.position(piece)?;
            if let Some(old_position) = old_position {
                let old_piece = anchor.piece(&old_targets)?;
                if std::mem::discriminant(&old_piece.kind) != std::mem::discriminant(&piece.kind)
                    || (old_piece.kind == piece.kind && old_position != point)
                {
                    return None;
                }
            }
            let position = if points_approximately_equal(point, expected) {
                point
            } else {
                expected
            };
            Some((position, updated))
        };

        let mut point_updates = BTreeMap::new();
        let mut preserved = BTreeMap::new();
        for (id, anchor) in &self.stitch_guide_anchors {
            let Some(EntityKind::Point(point)) = self.entity(id).map(|entity| &entity.kind) else {
                continue;
            };
            if constrained.contains(id) {
                continue;
            }
            let old = if previous.stitch_guide_anchors.get(id) == Some(anchor) {
                match previous.entity(id).map(|entity| &entity.kind) {
                    Some(EntityKind::Point(position)) => Some(*position),
                    _ => None,
                }
            } else {
                None
            };
            if let Some((position, updated)) = update(*point, anchor, old) {
                point_updates.insert(id.clone(), position);
                preserved.insert(id.clone(), updated);
            }
        }

        let mut guide_updates = BTreeMap::new();
        for (id, holes) in self.guide_holes() {
            let old_holes = match previous.entity(id).map(|entity| &entity.kind) {
                Some(EntityKind::StitchGuide(holes)) => holes.as_slice(),
                _ => &[],
            };
            let mut updated = holes.to_vec();
            for (index, hole) in updated.iter_mut().enumerate() {
                let Some(anchor) = &hole.anchor else { continue };
                let old_position = old_holes
                    .get(index)
                    .filter(|old| old.anchor == hole.anchor)
                    .map(|old| old.position);
                if let Some((position, updated)) = update(hole.position, anchor, old_position) {
                    hole.position = position;
                    hole.anchor = Some(updated);
                } else {
                    hole.anchor = None;
                }
            }
            if updated != holes {
                guide_updates.insert(id.to_owned(), updated);
            }
        }
        self.stitch_guide_anchors = preserved;
        for entity in &mut self.entities {
            if let Some(position) = point_updates.get(&entity.id) {
                entity.kind = EntityKind::Point(*position);
            }
            if let Some(holes) = guide_updates.remove(&entity.id) {
                entity.kind = EntityKind::StitchGuide(holes);
            }
        }
    }
}
