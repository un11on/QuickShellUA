#include "FastSparkline.h"

#include <QSGGeometry>
#include <QSGGeometryNode>
#include <QSGVertexColorMaterial>
#include <algorithm>
#include <cmath>
#include <limits>
#include <vector>

namespace {

constexpr float kTwoPi = 6.28318530717958647692f;
constexpr float kPadY = 4.0f;

struct Premul {
    unsigned char r;
    unsigned char g;
    unsigned char b;
    unsigned char a;
};

inline Premul toPremul(const QColor &c, float alphaScale = 1.0f) {
    const float a = std::clamp(static_cast<float>(c.alphaF()) * alphaScale, 0.0f, 1.0f);
    return Premul{
        static_cast<unsigned char>(std::clamp(static_cast<float>(c.redF()) * a, 0.0f, 1.0f) * 255.0f + 0.5f),
        static_cast<unsigned char>(std::clamp(static_cast<float>(c.greenF()) * a, 0.0f, 1.0f) * 255.0f + 0.5f),
        static_cast<unsigned char>(std::clamp(static_cast<float>(c.blueF()) * a, 0.0f, 1.0f) * 255.0f + 0.5f),
        static_cast<unsigned char>(a * 255.0f + 0.5f),
    };
}

struct Pt {
    float x;
    float y;
};

inline float catmull(float p0, float p1, float p2, float p3, float t) {
    const float t2 = t * t;
    const float t3 = t2 * t;
    return 0.5f * ((2.0f * p1)
        + (-p0 + p2) * t
        + (2.0f * p0 - 5.0f * p1 + 4.0f * p2 - p3) * t2
        + (-p0 + 3.0f * p1 - 3.0f * p2 + p3) * t3);
}

inline void pushQuad(std::vector<QSGGeometry::ColoredPoint2D> &out,
                     float x0, float y0, float x1, float y1,
                     float x2, float y2, float x3, float y3,
                     const Premul &c0, const Premul &c1,
                     const Premul &c2, const Premul &c3) {
    QSGGeometry::ColoredPoint2D v0, v1, v2, v3;
    v0.set(x0, y0, c0.r, c0.g, c0.b, c0.a);
    v1.set(x1, y1, c1.r, c1.g, c1.b, c1.a);
    v2.set(x2, y2, c2.r, c2.g, c2.b, c2.a);
    v3.set(x3, y3, c3.r, c3.g, c3.b, c3.a);
    out.push_back(v0); out.push_back(v1); out.push_back(v2);
    out.push_back(v1); out.push_back(v3); out.push_back(v2);
}

inline void pushDisc(std::vector<QSGGeometry::ColoredPoint2D> &out,
                     float cx, float cy, float r, int sides,
                     const Premul &centerC, const Premul &edgeC) {
    const float step = kTwoPi / static_cast<float>(sides);
    float px = cx + r;
    float py = cy;
    for (int i = 1; i <= sides; ++i) {
        const float ang = static_cast<float>(i) * step;
        const float nx = cx + std::cos(ang) * r;
        const float ny = cy + std::sin(ang) * r;
        QSGGeometry::ColoredPoint2D vc, vp, vn;
        vc.set(cx, cy, centerC.r, centerC.g, centerC.b, centerC.a);
        vp.set(px, py, edgeC.r, edgeC.g, edgeC.b, edgeC.a);
        vn.set(nx, ny, edgeC.r, edgeC.g, edgeC.b, edgeC.a);
        out.push_back(vc); out.push_back(vp); out.push_back(vn);
        px = nx; py = ny;
    }
}

} // namespace

FastSparkline::FastSparkline(QQuickItem *parent)
    : QQuickItem(parent) {
    setFlag(ItemHasContents, true);
    setAcceptHoverEvents(true);
}

QVariantList FastSparkline::values() const {
    QVariantList list;
    list.reserve(static_cast<qsizetype>(m_data.size()));
    for (float v : m_data)
        list.append(static_cast<double>(v));
    return list;
}

void FastSparkline::setValues(const QVariantList &values) {
    m_data.clear();
    const qsizetype count = values.size();
    const qsizetype start = (count > m_capacity) ? (count - m_capacity) : 0;
    for (qsizetype i = start; i < count; ++i) {
        bool ok = false;
        double d = values.at(i).toDouble(&ok);
        if (ok && std::isfinite(d))
            m_data.push_back(static_cast<float>(d));
        else
            m_data.push_back(std::numeric_limits<float>::quiet_NaN());
    }
    emit valuesChanged();
    if (m_hovered && m_interactive)
        updateHoverFromX(m_lastMouseX, true);
    update();
}

void FastSparkline::pushValue(qreal v) {
    const float fv = std::isfinite(v) ? static_cast<float>(v) : std::numeric_limits<float>::quiet_NaN();
    m_data.push_back(fv);
    while (static_cast<int>(m_data.size()) > m_capacity)
        m_data.pop_front();
    emit valuesChanged();
    if (m_hovered && m_interactive)
        updateHoverFromX(m_lastMouseX, true);
    update();
}

void FastSparkline::setCapacity(int capacity) {
    const int clamped = std::clamp(capacity, 2, 2000);
    if (m_capacity == clamped)
        return;
    m_capacity = clamped;
    while (static_cast<int>(m_data.size()) > m_capacity)
        m_data.pop_front();
    emit capacityChanged();
    update();
}

void FastSparkline::setMinValue(qreal minVal) {
    if (qFuzzyCompare(m_minValue, minVal))
        return;
    m_minValue = minVal;
    emit minValueChanged();
    update();
}

void FastSparkline::setMaxValue(qreal maxVal) {
    if (qFuzzyCompare(m_maxValue, maxVal))
        return;
    m_maxValue = maxVal;
    emit maxValueChanged();
    update();
}

void FastSparkline::setAutoScale(bool autoScale) {
    if (m_autoScale == autoScale)
        return;
    m_autoScale = autoScale;
    emit autoScaleChanged();
    update();
}

void FastSparkline::setLineColor(const QColor &color) {
    if (m_lineColor == color)
        return;
    m_lineColor = color;
    emit lineColorChanged();
    update();
}

void FastSparkline::setFillTopColor(const QColor &color) {
    if (m_fillTopColor == color)
        return;
    m_fillTopColor = color;
    emit fillTopColorChanged();
    update();
}

void FastSparkline::setFillBottomColor(const QColor &color) {
    if (m_fillBottomColor == color)
        return;
    m_fillBottomColor = color;
    emit fillBottomColorChanged();
    update();
}

void FastSparkline::setLineWidth(qreal w) {
    const qreal clamped = std::clamp<qreal>(w, 0.5, 12.0);
    if (qFuzzyCompare(m_lineWidth, clamped))
        return;
    m_lineWidth = clamped;
    emit lineWidthChanged();
    update();
}

void FastSparkline::setSmooth(bool smooth) {
    if (m_smooth == smooth)
        return;
    m_smooth = smooth;
    emit smoothChanged();
    update();
}

void FastSparkline::setInteractive(bool interactive) {
    if (m_interactive == interactive)
        return;
    m_interactive = interactive;
    setAcceptHoverEvents(interactive);
    if (!interactive && m_hovered) {
        m_hovered = false;
        m_hoverIndex = -1;
        emit hoverChanged();
        update();
    }
    emit interactiveChanged();
}

bool FastSparkline::isGap(float v) const {
    if (!std::isfinite(v))
        return true;
    // Convention in QuickShellUA SystemMonitor: negative values represent missing samples when minValue >= 0
    if (m_minValue >= 0.0 && v < 0.0f)
        return true;
    return false;
}

void FastSparkline::computeRange(float &lo, float &hi) const {
    lo = static_cast<float>(m_minValue);
    hi = static_cast<float>(m_maxValue);
    if (m_autoScale) {
        float minV = std::numeric_limits<float>::infinity();
        float maxV = -std::numeric_limits<float>::infinity();
        for (float v : m_data) {
            if (isGap(v)) continue;
            if (v < minV) minV = v;
            if (v > maxV) maxV = v;
        }
        if (std::isfinite(maxV)) {
            lo = (m_minValue >= 0.0) ? 0.0f : minV;
            hi = std::max(static_cast<float>(m_maxValue), maxV * 1.12f);
        }
    }
    if (!(hi > lo))
        hi = lo + 1.0f;
}

void FastSparkline::updateHoverFromX(qreal mouseX, bool inside) {
    const float w = static_cast<float>(width());
    const float h = static_cast<float>(height());
    const size_t n = m_data.size();

    if (!inside || !m_interactive || n == 0 || w <= 2.0f || h <= 2.0f) {
        if (m_hovered || m_hoverIndex != -1) {
            m_hovered = false;
            m_hoverIndex = -1;
            emit hoverChanged();
            update();
        }
        return;
    }

    m_lastMouseX = mouseX;
    const float clampedX = std::clamp(static_cast<float>(mouseX), 0.0f, w);
    int idx = (n > 1) ? static_cast<int>(std::round((clampedX / w) * static_cast<float>(n - 1))) : 0;
    idx = std::clamp(idx, 0, static_cast<int>(n) - 1);

    // If hovered sample is a gap, search nearest valid neighbor
    if (isGap(m_data[static_cast<size_t>(idx)])) {
        int found = -1;
        for (int delta = 1; delta < static_cast<int>(n); ++delta) {
            if (idx - delta >= 0 && !isGap(m_data[static_cast<size_t>(idx - delta)])) { found = idx - delta; break; }
            if (idx + delta < static_cast<int>(n) && !isGap(m_data[static_cast<size_t>(idx + delta)])) { found = idx + delta; break; }
        }
        idx = found;
    }

    if (idx < 0) {
        if (m_hovered || m_hoverIndex != -1) {
            m_hovered = false;
            m_hoverIndex = -1;
            emit hoverChanged();
            update();
        }
        return;
    }

    float lo = 0.0f, hi = 1.0f;
    computeRange(lo, hi);
    const float drawH = std::max(1.0f, h - kPadY * 2.0f);
    const float val = m_data[static_cast<size_t>(idx)];
    const float frac = std::clamp((val - lo) / (hi - lo), 0.0f, 1.0f);
    const float px = (n > 1) ? (static_cast<float>(idx) / static_cast<float>(n - 1)) * w : (w * 0.5f);
    const float py = kPadY + drawH * (1.0f - frac);

    const bool changed = !m_hovered
        || m_hoverIndex != idx
        || !qFuzzyCompare(m_hoverValue, static_cast<qreal>(val))
        || !qFuzzyCompare(m_hoverX, static_cast<qreal>(px))
        || !qFuzzyCompare(m_hoverY, static_cast<qreal>(py));

    m_hovered = true;
    m_hoverIndex = idx;
    m_hoverValue = static_cast<qreal>(val);
    m_hoverX = static_cast<qreal>(px);
    m_hoverY = static_cast<qreal>(py);

    if (changed) {
        emit hoverChanged();
        update();
    }
}

void FastSparkline::hoverEnterEvent(QHoverEvent *event) {
    updateHoverFromX(event->position().x(), true);
}

void FastSparkline::hoverMoveEvent(QHoverEvent *event) {
    updateHoverFromX(event->position().x(), true);
}

void FastSparkline::hoverLeaveEvent(QHoverEvent *) {
    updateHoverFromX(-1.0, false);
}

void FastSparkline::geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) {
    QQuickItem::geometryChange(newGeometry, oldGeometry);
    if (newGeometry.size() != oldGeometry.size()) {
        if (m_hovered)
            updateHoverFromX(m_lastMouseX, true);
        update();
    }
}

QSGNode *FastSparkline::updatePaintNode(QSGNode *oldNode, UpdatePaintNodeData *) {
    auto *node = static_cast<QSGGeometryNode *>(oldNode);
    QSGGeometry *geometry = nullptr;

    if (!node) {
        node = new QSGGeometryNode();
        geometry = new QSGGeometry(QSGGeometry::defaultAttributes_ColoredPoint2D(), 0);
        geometry->setDrawingMode(QSGGeometry::DrawTriangles);
        node->setGeometry(geometry);
        node->setFlag(QSGNode::OwnsGeometry);

        auto *material = new QSGVertexColorMaterial();
        material->setFlag(QSGMaterial::Blending, true);
        node->setMaterial(material);
        node->setFlag(QSGNode::OwnsMaterial);
    } else {
        geometry = node->geometry();
    }

    const float w = static_cast<float>(width());
    const float h = static_cast<float>(height());
    const size_t n = m_data.size();

    if (w <= 4.0f || h <= 4.0f || n == 0) {
        if (geometry->vertexCount() != 0) {
            geometry->allocate(0);
            node->markDirty(QSGNode::DirtyGeometry);
        }
        return node;
    }

    float lo = 0.0f, hi = 1.0f;
    computeRange(lo, hi);

    const float drawH = std::max(1.0f, h - kPadY * 2.0f);
    const float stepX = (n > 1) ? (w / static_cast<float>(n - 1)) : 0.0f;

    std::vector<QSGGeometry::ColoredPoint2D> verts;
    verts.reserve(n * 36 + 128);

    // 1. Subtle horizontal guide lines (2 guides at 1/3 and 2/3)
    const Premul guideC = toPremul(QColor(255, 255, 255), 0.06f);
    for (int g = 1; g <= 2; ++g) {
        const float gy = kPadY + drawH * (static_cast<float>(g) / 3.0f);
        pushQuad(verts, 0.0f, gy - 0.5f, w, gy - 0.5f, 0.0f, gy + 0.5f, w, gy + 0.5f,
                 guideC, guideC, guideC, guideC);
    }

    const Premul topFill = toPremul(m_fillTopColor);
    const Premul botFill = toPremul(m_fillBottomColor);
    const Premul strokeC = toPremul(m_lineColor);
    const float halfLW = static_cast<float>(m_lineWidth) * 0.5f;

    // 2. Build contiguous non-gap segments, apply Catmull-Rom smoothing, emit fill + normal-extruded stroke
    std::vector<Pt> rawSeg;
    rawSeg.reserve(n);
    std::vector<Pt> curve;
    curve.reserve(n * 5);

    auto flushSegment = [&]() {
        if (rawSeg.empty())
            return;
        if (rawSeg.size() == 1) {
            pushDisc(verts, rawSeg[0].x, rawSeg[0].y, std::max(2.0f, halfLW * 1.4f), 10, strokeC, strokeC);
            rawSeg.clear();
            return;
        }

        curve.clear();
        const int subSteps = (m_smooth && rawSeg.size() >= 3) ? 5 : 1;
        const int m = static_cast<int>(rawSeg.size());
        auto ptAt = [&](int idx) -> const Pt & {
            return rawSeg[static_cast<size_t>(std::clamp(idx, 0, m - 1))];
        };

        for (int i = 0; i < m - 1; ++i) {
            const Pt &p0 = ptAt(i - 1);
            const Pt &p1 = ptAt(i);
            const Pt &p2 = ptAt(i + 1);
            const Pt &p3 = ptAt(i + 2);
            if (i == 0)
                curve.push_back(p1);
            for (int s = 1; s <= subSteps; ++s) {
                const float t = static_cast<float>(s) / static_cast<float>(subSteps);
                const float x = p1.x + (p2.x - p1.x) * t;
                const float y = (subSteps > 1)
                    ? std::clamp(catmull(p0.y, p1.y, p2.y, p3.y, t), kPadY, h - kPadY)
                    : (p1.y + (p2.y - p1.y) * t);
                curve.push_back(Pt{x, y});
            }
        }

        // Fill area under curve
        for (size_t i = 0; i + 1 < curve.size(); ++i) {
            const Pt &a = curve[i];
            const Pt &b = curve[i + 1];
            pushQuad(verts, a.x, a.y, b.x, b.y, a.x, h, b.x, h,
                     topFill, topFill, botFill, botFill);
        }

        // Thick anti-gap polyline using averaged perpendicular vertex normals
        const size_t cn = curve.size();
        std::vector<Pt> normals(cn, Pt{0.0f, -1.0f});
        for (size_t i = 0; i < cn; ++i) {
            float dx = 0.0f, dy = 0.0f;
            if (i == 0) {
                dx = curve[1].x - curve[0].x;
                dy = curve[1].y - curve[0].y;
            } else if (i + 1 == cn) {
                dx = curve[cn - 1].x - curve[cn - 2].x;
                dy = curve[cn - 1].y - curve[cn - 2].y;
            } else {
                dx = curve[i + 1].x - curve[i - 1].x;
                dy = curve[i + 1].y - curve[i - 1].y;
            }
            const float len = std::max(0.001f, std::hypot(dx, dy));
            normals[i] = Pt{-dy / len, dx / len};
        }

        for (size_t i = 0; i + 1 < cn; ++i) {
            const Pt &a = curve[i];
            const Pt &b = curve[i + 1];
            const Pt &na = normals[i];
            const Pt &nb = normals[i + 1];
            pushQuad(verts,
                     a.x + na.x * halfLW, a.y + na.y * halfLW,
                     b.x + nb.x * halfLW, b.y + nb.y * halfLW,
                     a.x - na.x * halfLW, a.y - na.y * halfLW,
                     b.x - nb.x * halfLW, b.y - nb.y * halfLW,
                     strokeC, strokeC, strokeC, strokeC);
        }

        rawSeg.clear();
    };

    int lastValid = -1;
    Pt lastPt{0.0f, 0.0f};
    for (size_t i = 0; i < n; ++i) {
        const float v = m_data[i];
        if (isGap(v)) {
            flushSegment();
            continue;
        }
        const float frac = std::clamp((v - lo) / (hi - lo), 0.0f, 1.0f);
        const float px = (n > 1) ? static_cast<float>(i) * stepX : (w * 0.5f);
        const float py = kPadY + drawH * (1.0f - frac);
        rawSeg.push_back(Pt{px, py});
        lastValid = static_cast<int>(i);
        lastPt = Pt{px, py};
    }
    flushSegment();

    // 3. Hover vertical guide + glowing dot, or last-sample dot
    if (m_hovered && m_hoverIndex >= 0 && m_hoverIndex < static_cast<int>(n)) {
        const float hx = static_cast<float>(m_hoverX);
        const float hy = static_cast<float>(m_hoverY);
        const Premul vGuide = toPremul(m_lineColor, 0.42f);
        pushQuad(verts, hx - 0.6f, kPadY, hx + 0.6f, kPadY, hx - 0.6f, h, hx + 0.6f, h,
                 vGuide, vGuide, vGuide, vGuide);
        const Premul haloC = toPremul(m_lineColor, 0.35f);
        const Premul haloE = toPremul(m_lineColor, 0.0f);
        pushDisc(verts, hx, hy, std::max(6.0f, halfLW * 5.0f), 12, haloC, haloE);
        pushDisc(verts, hx, hy, std::max(3.0f, halfLW * 2.1f), 12, strokeC, strokeC);
        const Premul innerDot = toPremul(QColor(255, 255, 255), 0.95f);
        pushDisc(verts, hx, hy, std::max(1.4f, halfLW * 0.95f), 10, innerDot, innerDot);
    } else if (lastValid >= 0) {
        pushDisc(verts, lastPt.x, lastPt.y, std::max(2.4f, halfLW * 1.6f), 10, strokeC, strokeC);
    }

    geometry->allocate(static_cast<int>(verts.size()));
    if (!verts.empty())
        std::copy(verts.begin(), verts.end(), geometry->vertexDataAsColoredPoint2D());
    node->markDirty(QSGNode::DirtyGeometry);
    // Strict idle discipline: never call update() here.
    return node;
}
