//! レザークラフト用の縫い始め点メタデータ。

/// 縫い始め点 ID。
pub type StitchStartPointId = String;

/// 線分上の距離を測る端点。
#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum StitchLineEndpoint {
    /// 線分の始点。
    Start,
    /// 線分の終点。
    End,
}

/// 線分の端点からの固定距離。
#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StitchEndpointDistance {
    /// 距離の基準端。
    pub endpoint: StitchLineEndpoint,
    /// 基準端から線分上で測る距離（mm）。
    pub distance_mm: f64,
}

/// 縫い線上の縫い始め位置。
#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StitchStartPoint {
    /// 縫い始め点 ID。
    pub id: StitchStartPointId,
    /// 対象の通常図形 ID または派生要素 ID。
    pub target_id: String,
    /// 派生要素が複数の解決済み図形を持つ場合の対象 index。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub resolved_index: Option<usize>,
    /// 対象線分または円弧上の位置。0.0 が開始側、1.0 が終了側。
    pub position_ratio: f64,
    /// 指定されていれば位置比率に優先する。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub endpoint_distance: Option<StitchEndpointDistance>,
}

impl StitchStartPoint {
    /// 縫い始め点を作成する。
    pub fn new(
        id: impl Into<StitchStartPointId>,
        target_id: impl Into<String>,
        resolved_index: Option<usize>,
        position_ratio: f64,
    ) -> Self {
        Self {
            id: id.into(),
            target_id: target_id.into(),
            resolved_index,
            position_ratio,
            endpoint_distance: None,
        }
    }
}
