//! KawaCAD のドキュメントモデルで使う幾何プリミティブと検証。

mod bezier;
pub use bezier::CubicBezier;

/// 幾何エンティティの安定 ID。
pub type EntityId = String;
/// 描画レイヤーの安定 ID。
pub type LayerId = String;
/// 共有スタイルの安定 ID。
pub type SharedStyleId = String;

/// 既定の幾何許容誤差。単位はミリメートル。
pub const GEOMETRY_EPSILON_MM: f64 = 1e-6;

/// 安定 ID、任意のレイヤー、型付きペイロードを持つドキュメントエンティティ。
#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Entity {
    /// エンティティの安定 ID。
    pub id: EntityId,
    /// このエンティティを所有するレイヤーの任意 ID。
    pub layer_id: Option<LayerId>,
    /// このエンティティが参照する共有スタイルの任意 ID。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub style_id: Option<SharedStyleId>,
    /// 幾何ペイロード。
    pub kind: EntityKind,
}

impl Entity {
    /// レイヤー未割り当てのエンティティを作成する。
    pub fn new(id: impl Into<EntityId>, kind: EntityKind) -> Self {
        Self {
            id: id.into(),
            layer_id: None,
            style_id: None,
            kind,
        }
    }

    /// このエンティティをレイヤーに割り当てる。
    pub fn on_layer(mut self, layer_id: impl Into<LayerId>) -> Self {
        self.layer_id = Some(layer_id.into());
        self
    }

    /// このエンティティに共有スタイルを割り当てる。
    pub fn with_style(mut self, style_id: impl Into<SharedStyleId>) -> Self {
        self.style_id = Some(style_id.into());
        self
    }

    /// エンティティ ID と型付きペイロードを検証する。
    pub fn validate(&self) -> Result<(), GeometryValidationError> {
        if self.id.trim().is_empty() {
            return Err(GeometryValidationError::EmptyEntityId);
        }

        self.kind.validate()
    }
}

/// 現行ドキュメントで対応する幾何ペイロード。
#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum EntityKind {
    /// 単独の点。
    Point(Point2),
    /// 穴位置をまとめて保持する菱目打ちガイド。
    StitchGuide(Vec<StitchGuideHole>),
    /// 2点間の直線分。
    LineSegment(LineSegment),
    /// 中心と半径で表す円。
    Circle(Circle),
    /// 中心、半径、開始角、掃引角で表す円弧。
    Arc(Arc),
    /// 互いに直交する2軸を持つ閉じた楕円。
    Ellipse(Ellipse),
    /// 3次ベジェ曲線。
    CubicBezier(CubicBezier),
    /// 対称拘束に使う補助中心線。
    CenterLine(LineSegment),
}

impl EntityKind {
    /// このペイロードの寸法と数値を検証する。
    pub fn validate(&self) -> Result<(), GeometryValidationError> {
        match self {
            Self::Point(point) => validate_point(*point),
            Self::StitchGuide(holes) => {
                if !(2..=1000).contains(&holes.len()) {
                    return Err(GeometryValidationError::InvalidStitchGuideCount);
                }
                holes
                    .iter()
                    .try_for_each(|hole| validate_point(hole.position))
            }
            Self::LineSegment(line) | Self::CenterLine(line) => {
                validate_point(line.start)?;
                validate_point(line.end)?;
                if line.length_mm() <= GEOMETRY_EPSILON_MM {
                    return Err(GeometryValidationError::DegenerateLineSegment);
                }
                Ok(())
            }
            Self::Circle(circle) => {
                validate_point(circle.center)?;
                validate_positive_length(circle.radius_mm, "circle radius")
            }
            Self::Ellipse(ellipse) => {
                validate_point(ellipse.center)?;
                validate_positive_length(ellipse.first_radius_mm, "ellipse first radius")?;
                validate_positive_length(ellipse.second_radius_mm, "ellipse second radius")?;
                validate_finite(2.0 * ellipse.first_radius_mm, "ellipse first axis length")?;
                validate_finite(2.0 * ellipse.second_radius_mm, "ellipse second axis length")?;
                validate_finite(ellipse.angle_rad, "ellipse axis angle")
            }
            Self::CubicBezier(curve) => curve.validate(),
            Self::Arc(arc) => {
                validate_point(arc.center)?;
                validate_positive_length(arc.radius_mm, "arc radius")?;
                validate_finite(arc.start_angle_rad, "arc start angle")?;
                validate_finite(arc.sweep_angle_rad, "arc sweep angle")?;
                if arc.sweep_angle_rad.abs() <= f64::EPSILON {
                    return Err(GeometryValidationError::DegenerateArc);
                }
                Ok(())
            }
        }
    }
}

/// 菱目打ちガイド内の穴位置。
#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StitchGuideHole {
    /// 最後に解決された座標。
    pub position: Point2,
    /// 縫い区間上の参照。縫い線から離れた穴にはない。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub anchor: Option<StitchGuideAnchor>,
}

/// 縫い区間上の穴位置を特定する参照。
#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StitchGuideAnchor {
    /// 元の縫い線またはオフセットの ID。
    pub target_id: String,
    /// オフセットの解決区間。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub resolved_index: Option<usize>,
    /// 区間上の位置比率。
    pub position_ratio: f64,
}

/// 2次元モデル空間の点。単位はミリメートル。
#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Point2 {
    /// X 座標。単位はミリメートル。
    pub x_mm: f64,
    /// Y 座標。単位はミリメートル。
    pub y_mm: f64,
}

impl Point2 {
    /// ミリメートル座標から点を作成する。
    pub const fn new(x_mm: f64, y_mm: f64) -> Self {
        Self { x_mm, y_mm }
    }
}

/// モデル空間の2点を結ぶ直線分。
#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LineSegment {
    /// 線分の始点。
    pub start: Point2,
    /// 線分の終点。
    pub end: Point2,
}

impl LineSegment {
    /// 始点と終点から線分を作成する。
    pub fn new(start: Point2, end: Point2) -> Self {
        Self { start, end }
    }

    /// ユークリッド距離による線分長をミリメートルで返す。
    pub fn length_mm(&self) -> f64 {
        let dx = self.end.x_mm - self.start.x_mm;
        let dy = self.end.y_mm - self.start.y_mm;
        dx.hypot(dy)
    }
}

/// モデル空間上の円。
#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Circle {
    /// モデル座標における円の中心。
    pub center: Point2,
    /// 円の半径。単位はミリメートル。
    pub radius_mm: f64,
}

/// 軸の順序を保持する楕円。角度は第1軸の向き。
#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Ellipse {
    /// 楕円の中心。
    pub center: Point2,
    /// 第1半軸の長さ。単位はミリメートル。
    pub first_radius_mm: f64,
    /// 第2半軸の長さ。単位はミリメートル。
    pub second_radius_mm: f64,
    /// 第1軸の向き。単位はラジアン。
    pub angle_rad: f64,
}

impl Ellipse {
    /// 第1軸の正方向を始点とする媒介変数上の点。
    pub fn point(self, phase_rad: f64) -> Point2 {
        let (sin_phase, cos_phase) = phase_rad.sin_cos();
        let (sin_angle, cos_angle) = self.angle_rad.sin_cos();
        let u = self.first_radius_mm * cos_phase;
        let v = self.second_radius_mm * sin_phase;
        Point2::new(
            self.center.x_mm + u * cos_angle - v * sin_angle,
            self.center.y_mm + u * sin_angle + v * cos_angle,
        )
    }

    /// 作図座標上の外接矩形の半幅と半高さ。
    pub fn half_extents(self) -> Point2 {
        let (sin, cos) = self.angle_rad.sin_cos();
        Point2::new(
            (self.first_radius_mm * cos).hypot(self.second_radius_mm * sin),
            (self.first_radius_mm * sin).hypot(self.second_radius_mm * cos),
        )
    }
}

/// モデル空間上の円弧。
#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Arc {
    /// モデル座標における円弧の中心。
    pub center: Point2,
    /// 円弧の半径。単位はミリメートル。
    pub radius_mm: f64,
    /// 開始角。単位はラジアン。
    pub start_angle_rad: f64,
    /// 掃引角。単位はラジアン。
    pub sweep_angle_rad: f64,
}

/// 幾何レベルの検証エラー。
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum GeometryValidationError {
    /// エンティティ ID が空。
    EmptyEntityId,
    /// 数値フィールドが NaN または無限大。
    NonFiniteValue(&'static str),
    /// 長さ系フィールドがゼロまたは負数。
    NonPositiveLength(&'static str),
    /// 線分がモデル許容誤差より短い。
    DegenerateLineSegment,
    /// 円弧の掃引角が実質的にゼロ。
    DegenerateArc,
    /// ガイド内の穴数が許容範囲を外れている。
    InvalidStitchGuideCount,
    /// 端点の接線ハンドルがゼロ長。
    DegenerateBezier,
}

fn validate_point(point: Point2) -> Result<(), GeometryValidationError> {
    validate_finite(point.x_mm, "point x")?;
    validate_finite(point.y_mm, "point y")
}

fn validate_positive_length(
    value: f64,
    field: &'static str,
) -> Result<(), GeometryValidationError> {
    validate_finite(value, field)?;
    if value <= GEOMETRY_EPSILON_MM {
        return Err(GeometryValidationError::NonPositiveLength(field));
    }
    Ok(())
}

fn validate_finite(value: f64, field: &'static str) -> Result<(), GeometryValidationError> {
    if value.is_finite() {
        Ok(())
    } else {
        Err(GeometryValidationError::NonFiniteValue(field))
    }
}
