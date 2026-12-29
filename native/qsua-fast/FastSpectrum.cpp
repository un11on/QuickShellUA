#include "FastSpectrum.h"

#include <QSGGeometry>
#include <QSGGeometryNode>
#include <QSGVertexColorMaterial>
#include <algorithm>
#include <cmath>
#include <cstdint>

namespace {

constexpr float kEpsilon = 0.002f;
constexpr float kMaxDt = 0.05f;
constexpr float kMinDt = 0.0005f;

struct PremulColor {
    unsigned char r;
    unsigned char g;
    unsigned char b;
    unsigned char a;
};

inline PremulColor toPremul(const QColor &c, float alphaScale = 1.0f) {
    const float a = std::clamp(static_cast<float>(c.alphaF()) * alphaScale, 0.0f, 1.0f);
    const float r = std::clamp(static_cast<float>(c.redF()) * a, 0.0f, 1.0f);
    const float g = std::clamp(static_cast<float>(c.greenF()) * a, 0.0f, 1.0f);
    const float b = std::clamp(static_cast<float>(c.blueF()) * a, 0.0f, 1.0f);
    return PremulColor{
        static_cast<unsigned char>(r * 255.0f + 0.5f),
        static_cast<unsigned char>(g * 255.0f + 0.5f),
        static_cast<unsigned char>(b * 255.0f + 0.5f),
        static_cast<unsigned char>(a * 255.0f + 0.5f),
    };
}

inline QColor lerpColor(const QColor &a, const QColor &b, float t) {
    t = std::clamp(t, 0.0f, 1.0f);
    return QColor::fromRgbF(
        a.redF() + (b.redF() - a.redF()) * t,
        a.greenF() + (b.greenF() - a.greenF()) * t,
        a.blueF() + (b.blueF() - a.blueF()) * t,
        a.alphaF() + (b.alphaF() - a.alphaF()) * t);
}

inline void emitQuad(QSGGeometry::ColoredPoint2D *&v,
                     float x0, float y0, float x1, float y1,
                     const PremulColor &topC, const PremulColor &botC) {
    // Triangle 1: TL -> TR -> BL
    v->set(x0, y0, topC.r, topC.g, topC.b, topC.a); ++v;
    v->set(x1, y0, topC.r, topC.g, topC.b, topC.a); ++v;
    v->set(x0, y1, botC.r, botC.g, botC.b, botC.a); ++v;
    // Triangle 2: TR -> BR -> BL
    v->set(x1, y0, topC.r, topC.g, topC.b, topC.a); ++v;
    v->set(x1, y1, botC.r, botC.g, botC.b, botC.a); ++v;
    v->set(x0, y1, botC.r, botC.g, botC.b, botC.a); ++v;
}

inline void emitTrap(QSGGeometry::ColoredPoint2D *&v,
                     float x0, float yTop0, float yBot0,
                     float x1, float yTop1, float yBot1,
                     const PremulColor &topC0, const PremulColor &topC1,
                     const PremulColor &botC0, const PremulColor &botC1) {
    v->set(x0, yTop0, topC0.r, topC0.g, topC0.b, topC0.a); ++v;
    v->set(x1, yTop1, topC1.r, topC1.g, topC1.b, topC1.a); ++v;
    v->set(x0, yBot0, botC0.r, botC0.g, botC0.b, botC0.a); ++v;

    v->set(x1, yTop1, topC1.r, topC1.g, topC1.b, topC1.a); ++v;
    v->set(x1, yBot1, botC1.r, botC1.g, botC1.b, botC1.a); ++v;
    v->set(x0, yBot0, botC0.r, botC0.g, botC0.b, botC0.a); ++v;
}

inline float catmullRom(float p0, float p1, float p2, float p3, float t) {
    const float t2 = t * t;
    const float t3 = t2 * t;
    const float val = 0.5f * ((2.0f * p1)
        + (-p0 + p2) * t
        + (2.0f * p0 - 5.0f * p1 + 4.0f * p2 - p3) * t2
        + (-p0 + 3.0f * p1 - 3.0f * p2 + p3) * t3);
    return std::clamp(val, 0.0f, 1.0f);
}

} // namespace

FastSpectrum::FastSpectrum(QQuickItem *parent)
    : QQuickItem(parent) {
    setFlag(ItemHasContents, true);
}

FastSpectrum::Mode FastSpectrum::parseMode(const QString &m) {
    const QString lower = m.trimmed().toLower();
    if (lower == QLatin1String("mirror"))
        return Mode::Mirror;
    if (lower == QLatin1String("wave"))
        return Mode::Wave;
    return Mode::Bars;
}

void FastSpectrum::setValues(const QVariantList &values) {
    m_valuesVariant = values;
    const size_t n = static_cast<size_t>(values.size());
    m_targetValues.resize(n);

    bool anyNonZero = false;
    for (size_t i = 0; i < n; ++i) {
        bool ok = false;
        double d = values.at(static_cast<qsizetype>(i)).toDouble(&ok);
        float f = (ok && std::isfinite(d)) ? std::clamp(static_cast<float>(d), 0.0f, 1.0f) : 0.0f;
        m_targetValues[i] = f;
        if (f > kEpsilon)
            anyNonZero = true;
    }

    emit valuesChanged();

    // Strict idle discipline: if already at rest and incoming values are all zero,
    // do not schedule a render frame.
    if (anyNonZero || m_animating) {
        m_animating = true;
        update();
    }
}

void FastSpectrum::setMode(const QString &mode) {
    if (m_mode == mode)
        return;
    m_mode = mode;
    m_modeEnum = parseMode(mode);
    emit modeChanged();
    if (m_animating)
        update();
}

void FastSpectrum::setPrimaryColor(const QColor &color) {
    if (m_primaryColor == color)
        return;
    m_primaryColor = color;
    emit primaryColorChanged();
    if (m_animating)
        update();
}

void FastSpectrum::setSecondaryColor(const QColor &color) {
    if (m_secondaryColor == color)
        return;
    m_secondaryColor = color;
    emit secondaryColorChanged();
    if (m_animating)
        update();
}

void FastSpectrum::setPeakColor(const QColor &color) {
    if (m_peakColor == color)
        return;
    m_peakColor = color;
    emit peakColorChanged();
    if (m_animating)
        update();
}

void FastSpectrum::setBarGap(qreal gap) {
    const qreal clamped = std::max<qreal>(0.0, gap);
    if (qFuzzyCompare(m_barGap, clamped))
        return;
    m_barGap = clamped;
    emit barGapChanged();
    if (m_animating)
        update();
}

void FastSpectrum::setPeakFallSpeed(qreal speed) {
    const qreal clamped = std::clamp<qreal>(speed, 0.05, 10.0);
    if (qFuzzyCompare(m_peakFallSpeed, clamped))
        return;
    m_peakFallSpeed = clamped;
    emit peakFallSpeedChanged();
}

void FastSpectrum::setShowPeaks(bool show) {
    if (m_showPeaks == show)
        return;
    m_showPeaks = show;
    emit showPeaksChanged();
    if (m_animating)
        update();
}

void FastSpectrum::setSmoothness(qreal smoothness) {
    const qreal clamped = std::clamp<qreal>(smoothness, 0.0, 1.0);
    if (qFuzzyCompare(m_smoothness, clamped))
        return;
    m_smoothness = clamped;
    emit smoothnessChanged();
}

void FastSpectrum::geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) {
    QQuickItem::geometryChange(newGeometry, oldGeometry);
    if (m_animating && newGeometry.size() != oldGeometry.size())
        update();
}

QSGNode *FastSpectrum::updatePaintNode(QSGNode *oldNode, UpdatePaintNodeData *) {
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
    const size_t n = m_targetValues.size();

    if (w <= 0.5f || h <= 0.5f || n == 0) {
        if (geometry->vertexCount() != 0) {
            geometry->allocate(0);
            node->markDirty(QSGNode::DirtyGeometry);
        }
        m_animating = false;
        m_wasAnimating = false;
        return node;
    }

    if (m_displayValues.size() != n) {
        m_displayValues.resize(n, 0.0f);
        m_peaks.resize(n, 0.0f);
        m_peakVel.resize(n, 0.0f);
    }

    // Compute real dt via QElapsedTimer, clamped to <= 50 ms
    float dt = 1.0f / 60.0f;
    if (!m_wasAnimating || !m_frameTimer.isValid()) {
        m_frameTimer.start();
    } else {
        dt = std::clamp(static_cast<float>(m_frameTimer.restart()) * 0.001f, kMinDt, kMaxDt);
    }

    // Fast attack, smooth spring-like decay + gravitational peak caps
    const float smooth = std::clamp(static_cast<float>(m_smoothness), 0.0f, 1.0f);
    const float attackAlpha = 1.0f - std::exp(-(42.0f - 22.0f * smooth) * dt);
    const float decayAlpha = 1.0f - std::exp(-(18.0f - 11.5f * smooth) * dt);
    const float gravity = static_cast<float>(m_peakFallSpeed) * 2.4f;

    bool anyActive = false;
    for (size_t i = 0; i < n; ++i) {
        const float target = m_targetValues[i];
        float &cur = m_displayValues[i];

        if (target > cur) {
            cur += (target - cur) * attackAlpha;
        } else {
            cur += (target - cur) * decayAlpha;
        }

        if (cur < 0.0015f && target <= kEpsilon)
            cur = 0.0f;

        if (m_showPeaks) {
            if (cur >= m_peaks[i]) {
                m_peaks[i] = cur;
                m_peakVel[i] = 0.0f;
            } else {
                m_peakVel[i] += gravity * dt;
                m_peaks[i] -= m_peakVel[i] * dt;
                if (m_peaks[i] < cur) {
                    m_peaks[i] = cur;
                    m_peakVel[i] = 0.0f;
                }
                if (m_peaks[i] < kEpsilon) {
                    m_peaks[i] = 0.0f;
                    m_peakVel[i] = 0.0f;
                }
            }
        } else {
            m_peaks[i] = 0.0f;
            m_peakVel[i] = 0.0f;
        }

        if (cur > kEpsilon || target > kEpsilon || (m_showPeaks && m_peaks[i] > kEpsilon))
            anyActive = true;
    }

    if (!anyActive) {
        if (geometry->vertexCount() != 0) {
            geometry->allocate(0);
            node->markDirty(QSGNode::DirtyGeometry);
        }
        m_animating = false;
        m_wasAnimating = false;
        return node;
    }

    const PremulColor botPrimary = toPremul(m_primaryColor, 0.96f);
    const PremulColor peakCol = toPremul(m_peakColor, 1.0f);

    if (m_modeEnum == Mode::Bars) {
        const float gap = static_cast<float>(m_barGap);
        const float totalGap = gap * static_cast<float>(n > 1 ? n - 1 : 0);
        const float barW = std::max(1.0f, (w - totalGap) / static_cast<float>(n));
        const float step = (n > 1) ? ((w - barW) / static_cast<float>(n - 1)) : 0.0f;
        const float capH = std::clamp(h * 0.055f, 2.0f, 4.0f);

        int quadCount = 0;
        for (size_t i = 0; i < n; ++i) {
            if (m_displayValues[i] > kEpsilon) ++quadCount;
            if (m_showPeaks && m_peaks[i] > kEpsilon) ++quadCount;
        }

        geometry->allocate(quadCount * 6);
        auto *v = geometry->vertexDataAsColoredPoint2D();

        for (size_t i = 0; i < n; ++i) {
            const float x0 = static_cast<float>(i) * step;
            const float x1 = std::min(w, x0 + barW);
            const float amp = m_displayValues[i];
            if (amp > kEpsilon) {
                const float barH = std::max(1.5f, amp * h);
                const float y0 = h - barH;
                const PremulColor topC = toPremul(lerpColor(m_primaryColor, m_secondaryColor, std::min(1.0f, amp * 1.15f)), 1.0f);
                emitQuad(v, x0, y0, x1, h, topC, botPrimary);
            }
            if (m_showPeaks && m_peaks[i] > kEpsilon) {
                const float py1 = std::max(capH, h - m_peaks[i] * h);
                const float py0 = std::max(0.0f, py1 - capH);
                emitQuad(v, x0, py0, x1, py1, peakCol, peakCol);
            }
        }
    } else if (m_modeEnum == Mode::Mirror) {
        const float gap = static_cast<float>(m_barGap);
        const float totalGap = gap * static_cast<float>(n > 1 ? n - 1 : 0);
        const float barW = std::max(1.0f, (w - totalGap) / static_cast<float>(n));
        const float step = (n > 1) ? ((w - barW) / static_cast<float>(n - 1)) : 0.0f;
        const float cy = h * 0.5f;
        const float capH = std::clamp(h * 0.04f, 1.5f, 3.0f);
        const PremulColor peakSoft = toPremul(m_peakColor, 0.85f);

        int quadCount = 0;
        for (size_t i = 0; i < n; ++i) {
            if (m_displayValues[i] > kEpsilon) quadCount += 2;
            if (m_showPeaks && m_peaks[i] > kEpsilon) quadCount += 2;
        }

        geometry->allocate(quadCount * 6);
        auto *v = geometry->vertexDataAsColoredPoint2D();

        for (size_t i = 0; i < n; ++i) {
            const float x0 = static_cast<float>(i) * step;
            const float x1 = std::min(w, x0 + barW);
            const float amp = m_displayValues[i];
            if (amp > kEpsilon) {
                const float halfH = std::max(1.0f, amp * cy);
                const PremulColor centerC = toPremul(m_primaryColor, 0.98f);
                const PremulColor edgeC = toPremul(lerpColor(m_primaryColor, m_secondaryColor, std::min(1.0f, amp * 1.1f)), 0.25f);
                // Top half (center -> top edge)
                emitQuad(v, x0, cy - halfH, x1, cy, edgeC, centerC);
                // Bottom half (center -> bottom edge)
                emitQuad(v, x0, cy, x1, cy + halfH, centerC, edgeC);
            }
            if (m_showPeaks && m_peaks[i] > kEpsilon) {
                const float halfP = m_peaks[i] * cy;
                const float topY1 = std::max(capH, cy - halfP);
                const float topY0 = std::max(0.0f, topY1 - capH);
                emitQuad(v, x0, topY0, x1, topY1, peakSoft, peakSoft);

                const float botY0 = std::min(h - capH, cy + halfP);
                const float botY1 = std::min(h, botY0 + capH);
                emitQuad(v, x0, botY0, x1, botY1, peakSoft, peakSoft);
            }
        }
    } else {
        // Mode::Wave — smooth Catmull-Rom spline ribbon + vertical gradient fill
        const int subSteps = (n <= 48) ? 4 : 2;
        const int segCount = (n > 1) ? static_cast<int>(n - 1) * subSteps : 1;
        const float ribbonHalf = std::clamp(h * 0.035f, 1.2f, 2.5f);

        auto sampleAt = [&](int idx) -> float {
            const int c = std::clamp(idx, 0, static_cast<int>(n) - 1);
            return m_displayValues[static_cast<size_t>(c)];
        };

        // 2 quads per segment (area fill + crisp top ribbon)
        geometry->allocate(segCount * 12);
        auto *v = geometry->vertexDataAsColoredPoint2D();

        const PremulColor botFade = toPremul(m_primaryColor, 0.04f);

        float prevX = 0.0f;
        float prevAmp = sampleAt(0);
        float prevY = h - prevAmp * (h - ribbonHalf * 2.0f) - ribbonHalf;
        PremulColor prevTopFill = toPremul(lerpColor(m_primaryColor, m_secondaryColor, prevAmp), 0.72f);
        PremulColor prevCrest = toPremul(lerpColor(m_secondaryColor, m_peakColor, prevAmp * 0.65f), 1.0f);

        for (int s = 1; s <= segCount; ++s) {
            const float u = static_cast<float>(s) / static_cast<float>(segCount);
            const float x = u * w;

            float amp = prevAmp;
            if (n > 1) {
                const float pos = u * static_cast<float>(n - 1);
                const int i1 = static_cast<int>(std::floor(pos));
                const float localT = pos - static_cast<float>(i1);
                amp = catmullRom(sampleAt(i1 - 1), sampleAt(i1), sampleAt(i1 + 1), sampleAt(i1 + 2), localT);
            }

            const float y = h - amp * (h - ribbonHalf * 2.0f) - ribbonHalf;
            const PremulColor topFill = toPremul(lerpColor(m_primaryColor, m_secondaryColor, amp), 0.72f);
            const PremulColor crest = toPremul(lerpColor(m_secondaryColor, m_peakColor, amp * 0.65f), 1.0f);

            // Area fill from curve down to bottom
            emitTrap(v, prevX, prevY, h, x, y, h, prevTopFill, topFill, botFade, botFade);
            // Crisp ribbon along curve crest
            emitTrap(v, prevX, std::max(0.0f, prevY - ribbonHalf), std::min(h, prevY + ribbonHalf),
                     x, std::max(0.0f, y - ribbonHalf), std::min(h, y + ribbonHalf),
                     prevCrest, crest, prevCrest, crest);

            prevX = x;
            prevY = y;
            prevAmp = amp;
            prevTopFill = topFill;
            prevCrest = crest;
        }
    }

    node->markDirty(QSGNode::DirtyGeometry);
    m_wasAnimating = true;
    update();
    return node;
}
