use super::*;

impl ProjectDocument {
    /// 描画レイヤーを追加する。
    pub(crate) fn add_layer(&mut self, layer: Layer) -> CommandResult {
        validate_layer(&layer)?;
        ensure_unique_id(
            self.layers.iter().map(|existing| existing.id.as_str()),
            "layer",
            &layer.id,
        )?;
        ensure_unique_layer_name(self.layers.iter(), &layer.name, None)?;
        self.layers.push(layer);
        Ok(())
    }

    /// レイヤー名を更新する。
    pub(crate) fn rename_layer(&mut self, layer_id: &str, name: &str) -> CommandResult {
        let trimmed = name.trim();
        if trimmed.is_empty() {
            return Err(CommandError::InvalidValue {
                field: "layer name",
                reason: "must not be empty",
            });
        }
        ensure_unique_layer_name(self.layers.iter(), trimmed, Some(layer_id))?;
        let layer = self
            .layers
            .iter_mut()
            .find(|layer| layer.id == layer_id)
            .ok_or_else(|| CommandError::missing("layer", layer_id))?;
        layer.name = trimmed.to_owned();
        Ok(())
    }

    /// レイヤーを削除し、参照中のエンティティを残りのレイヤーへ付け替える。
    pub(crate) fn delete_layer(&mut self, layer_id: &str) -> CommandResult {
        let index = self
            .layers
            .iter()
            .position(|layer| layer.id == layer_id)
            .ok_or_else(|| CommandError::missing("layer", layer_id))?;
        if self.layers.len() <= 1 {
            return Err(CommandError::InvalidValue {
                field: "layer",
                reason: "must keep at least one layer",
            });
        }
        let fallback_layer_id = self
            .layers
            .iter()
            .find(|layer| layer.id != layer_id)
            .map(|layer| layer.id.clone())
            .ok_or(CommandError::InvalidValue {
                field: "layer",
                reason: "must keep at least one layer",
            })?;

        self.layers.remove(index);
        for entity in &mut self.entities {
            if entity.layer_id.as_deref() == Some(layer_id) {
                entity.layer_id = Some(fallback_layer_id.clone());
            }
        }
        for derived_element in &mut self.derived_elements {
            if derived_element.layer_id.as_deref() == Some(layer_id) {
                derived_element.layer_id = Some(fallback_layer_id.clone());
            }
        }
        Ok(())
    }

    /// レイヤーの表示状態を更新する。
    pub(crate) fn set_layer_visibility(&mut self, layer_id: &str, visible: bool) -> CommandResult {
        let layer = self
            .layers
            .iter_mut()
            .find(|layer| layer.id == layer_id)
            .ok_or_else(|| CommandError::missing("layer", layer_id))?;
        layer.visible = visible;
        Ok(())
    }

    /// レイヤーの印刷対象状態を更新する。
    pub(crate) fn set_layer_printable(&mut self, layer_id: &str, printable: bool) -> CommandResult {
        let layer = self
            .layers
            .iter_mut()
            .find(|layer| layer.id == layer_id)
            .ok_or_else(|| CommandError::missing("layer", layer_id))?;
        if printable && layer.kind == LayerKind::Construction {
            return Err(CommandError::InvalidValue {
                field: "layer printable",
                reason: "construction layers must stay non-printable",
            });
        }
        layer.printable = printable;
        Ok(())
    }

    /// レイヤーの線スタイルを更新する。
    pub(crate) fn set_layer_style(&mut self, layer_id: &str, style: LayerStyle) -> CommandResult {
        validate_layer_style(&style)?;
        let layer = self
            .layers
            .iter_mut()
            .find(|layer| layer.id == layer_id)
            .ok_or_else(|| CommandError::missing("layer", layer_id))?;
        layer.style = style;
        Ok(())
    }

    /// 共有スタイルを追加する。
    pub(crate) fn add_shared_style(&mut self, style: SharedStyle) -> CommandResult {
        validate_shared_style(&style)?;
        ensure_unique_id(
            self.shared_styles
                .iter()
                .map(|existing| existing.id.as_str()),
            "shared style",
            &style.id,
        )?;
        self.shared_styles.push(style);
        Ok(())
    }

    /// 既存共有スタイルを置き換える。
    pub(crate) fn update_shared_style(&mut self, style: SharedStyle) -> CommandResult {
        validate_shared_style(&style)?;
        let existing = self
            .shared_styles
            .iter_mut()
            .find(|existing| existing.id == style.id)
            .ok_or_else(|| CommandError::missing("shared style", style.id.clone()))?;
        *existing = style;
        Ok(())
    }

    /// 共有スタイルを削除し、参照中の図形はスタイル未設定へ戻す。
    pub(crate) fn delete_shared_style(&mut self, style_id: &str) -> CommandResult {
        delete_by_id(&mut self.shared_styles, "shared style", style_id, |style| {
            &style.id
        })?;
        for entity in &mut self.entities {
            if entity.style_id.as_deref() == Some(style_id) {
                entity.style_id = None;
            }
        }
        for derived_element in &mut self.derived_elements {
            if derived_element.style_id.as_deref() == Some(style_id) {
                derived_element.style_id = None;
            }
        }
        Ok(())
    }

    /// エンティティへ共有スタイルを適用または解除する。
    pub(crate) fn set_entity_shared_style(
        &mut self,
        entity_id: &str,
        style_id: Option<&str>,
    ) -> CommandResult {
        if let Some(style_id) = style_id {
            self.ensure_shared_style_exists("entity", style_id)?;
        }
        let entity = self
            .entities
            .iter_mut()
            .find(|entity| entity.id == entity_id)
            .ok_or_else(|| CommandError::missing("entity", entity_id))?;
        entity.style_id = style_id.map(str::to_owned);
        Ok(())
    }

    pub(crate) fn set_entity_layer(
        &mut self,
        entity_id: &str,
        layer_id: Option<&str>,
    ) -> CommandResult {
        if let Some(layer_id) = layer_id {
            self.ensure_layer_exists("entity", layer_id)?;
        }
        let entity = self
            .entities
            .iter_mut()
            .find(|entity| entity.id == entity_id)
            .ok_or_else(|| CommandError::missing("entity", entity_id))?;
        entity.layer_id = layer_id.map(str::to_owned);
        Ok(())
    }
}

fn ensure_unique_layer_name<'a>(
    mut layers: impl Iterator<Item = &'a Layer>,
    candidate: &str,
    excluded_id: Option<&str>,
) -> CommandResult {
    if layers.any(|layer| {
        Some(layer.id.as_str()) != excluded_id && layer.name.trim() == candidate.trim()
    }) {
        return Err(CommandError::InvalidValue {
            field: "layer name",
            reason: "must be unique",
        });
    }
    Ok(())
}
