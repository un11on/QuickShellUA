#include "FastQrCode.h"

#include "third_party/qrcodegen.hpp"

#include <QSGGeometry>
#include <QSGGeometryNode>
#include <QSGVertexColorMaterial>
#include <algorithm>
#include <cmath>
#include <exception>

namespace {

struct PremulColor {
    unsigned char r;
    unsigned char g;
    unsigned char b;
    unsigned char a;
};

inline PremulColor toPremul(const QColor &c) {
    const float a = std::clamp(static_cast<float>(c.alphaF()), 0.0f, 1.0f);
    return PremulColor{
        static_cast<unsigned char>(std::clamp(static_cast<float>(c.redF()) * a, 0.0f, 1.0f) * 255.0f + 0.5f),
        static_cast<unsigned char>(std::clamp(static_cast<float>(c.greenF()) * a, 0.0f, 1.0f) * 255.0f + 0.5f),
        static_cast<unsigned char>(std::clamp(static_cast<float>(c.blueF()) * a, 0.0f, 1.0f) * 255.0f + 0.5f),
        static_cast<unsigned char>(a * 255.0f + 0.5f),
    };
}

inline void emitQuad(QSGGeometry::ColoredPoint2D *&v,
                     float x0, float y0, float x1, float y1,
                     const PremulColor &c) {
    v->set(x0, y0, c.r, c.g, c.b, c.a); ++v;
    v->set(x1, y0, c.r, c.g, c.b, c.a); ++v;
    v->set(x0, y1, c.r, c.g, c.b, c.a); ++v;
    v->set(x1, y0, c.r, c.g, c.b, c.a); ++v;
    v->set(x1, y1, c.r, c.g, c.b, c.a); ++v;
    v->set(x0, y1, c.r, c.g, c.b, c.a); ++v;
}

struct Point2f {
    float x;
    float y;
};

// Rounded rectangle as a triangle fan (16 triangles / 48 vertices).
// Corner arcs use 3 segments each, which is smooth at QR module sizes.
inline void emitRoundedRect(QSGGeometry::ColoredPoint2D *&v,
                            float x0, float y0, float x1, float y1,
                            float radius, const PremulColor &c) {
    constexpr int kSegments = 3;
    constexpr int kCornerPts = kSegments + 1;
    constexpr int kRimPts = 4 * kCornerPts;
    constexpr float kPi = 3.14159265358979323846f;

    Point2f rim[kRimPts];
    int n = 0;

    const struct {
        float cx;
        float cy;
        float start;
    } corners[4] = {
        { x1 - radius, y0 + radius, -kPi * 0.5f }, // top-right
        { x1 - radius, y1 - radius, 0.0f },        // bottom-right
        { x0 + radius, y1 - radius, kPi * 0.5f },  // bottom-left
        { x0 + radius, y0 + radius, kPi },         // top-left
    };

    for (int ci = 0; ci < 4; ++ci) {
        for (int s = 0; s < kCornerPts; ++s) {
            const float ang = corners[ci].start
                + (kPi * 0.5f) * static_cast<float>(s) / static_cast<float>(kSegments);
            rim[n++] = Point2f{
                corners[ci].cx + std::cos(ang) * radius,
                corners[ci].cy + std::sin(ang) * radius,
            };
        }
    }

    const float cx = (x0 + x1) * 0.5f;
    const float cy = (y0 + y1) * 0.5f;
    for (int i = 0; i < kRimPts; ++i) {
        const Point2f &a = rim[i];
        const Point2f &b = rim[(i + 1) % kRimPts];
        v->set(cx, cy, c.r, c.g, c.b, c.a); ++v;
        v->set(a.x, a.y, c.r, c.g, c.b, c.a); ++v;
        v->set(b.x, b.y, c.r, c.g, c.b, c.a); ++v;
    }
}

qrcodegen::QrCode::Ecc toEcc(int level) {
    switch (std::clamp(level, 0, 3)) {
        case 0: return qrcodegen::QrCode::Ecc::LOW;
        case 2: return qrcodegen::QrCode::Ecc::QUARTILE;
        case 3: return qrcodegen::QrCode::Ecc::HIGH;
        default: return qrcodegen::QrCode::Ecc::MEDIUM;
    }
}

} // namespace

FastQrCode::FastQrCode(QQuickItem *parent)
    : QQuickItem(parent) {
    setFlag(ItemHasContents, true);
}

void FastQrCode::setValid(bool valid) {
    if (m_valid == valid)
        return;
    m_valid = valid;
    emit validChanged();
}

void FastQrCode::regenerate() {
    m_matrixSize = 0;
    m_modules.clear();

    bool ok = false;
    if (!m_text.isEmpty()) {
        try {
            const QByteArray utf8 = m_text.toUtf8();
            const qrcodegen::QrCode qr = qrcodegen::QrCode::encodeText(
                utf8.constData(), toEcc(m_errorCorrection));
            const int size = qr.getSize();
            if (size > 0) {
                m_matrixSize = size;
                m_modules.resize(static_cast<size_t>(size) * static_cast<size_t>(size));
                for (int y = 0; y < size; ++y) {
                    for (int x = 0; x < size; ++x) {
                        m_modules[static_cast<size_t>(y) * static_cast<size_t>(size)
                                  + static_cast<size_t>(x)] =
                            qr.getModule(x, y) ? 1u : 0u;
                    }
                }
                ok = true;
            }
        } catch (const std::exception &) {
            ok = false;
        }
    }

    setValid(ok);
    update();
}

void FastQrCode::setText(const QString &text) {
    if (m_text == text)
        return;
    m_text = text;
    emit textChanged();
    regenerate();
}

void FastQrCode::setForegroundColor(const QColor &color) {
    if (m_foregroundColor == color)
        return;
    m_foregroundColor = color;
    emit foregroundColorChanged();
    update();
}

void FastQrCode::setBackgroundColor(const QColor &color) {
    if (m_backgroundColor == color)
        return;
    m_backgroundColor = color;
    emit backgroundColorChanged();
    update();
}

void FastQrCode::setModuleRadius(qreal radius) {
    const qreal clamped = std::clamp<qreal>(radius, 0.0, 0.45);
    if (qFuzzyCompare(m_moduleRadius, clamped))
        return;
    m_moduleRadius = clamped;
    emit moduleRadiusChanged();
    update();
}

void FastQrCode::setQuietZone(int quietZone) {
    const int clamped = std::clamp(quietZone, 0, 16);
    if (m_quietZone == clamped)
        return;
    m_quietZone = clamped;
    emit quietZoneChanged();
    update();
}

void FastQrCode::setErrorCorrection(int level) {
    const int clamped = std::clamp(level, 0, 3);
    if (m_errorCorrection == clamped)
        return;
    m_errorCorrection = clamped;
    emit errorCorrectionChanged();
    regenerate();
}

void FastQrCode::geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) {
    QQuickItem::geometryChange(newGeometry, oldGeometry);
    if (newGeometry.size() != oldGeometry.size())
        update();
}

QSGNode *FastQrCode::updatePaintNode(QSGNode *oldNode, UpdatePaintNodeData *) {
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
    if (w <= 0.5f || h <= 0.5f) {
        if (geometry->vertexCount() != 0) {
            geometry->allocate(0);
            node->markDirty(QSGNode::DirtyGeometry);
        }
        return node;
    }

    const PremulColor bg = toPremul(m_backgroundColor);
    const PremulColor fg = toPremul(m_foregroundColor);

    uint32_t darkCount = 0;
    const int matrixSize = m_valid ? m_matrixSize : 0;
    bool rounded = false;
    float cell = 0.0f;
    float originX = 0.0f;
    float originY = 0.0f;

    if (matrixSize > 0) {
        const int total = matrixSize + m_quietZone * 2;
        const float side = std::min(w, h);
        originX = (w - side) * 0.5f;
        originY = (h - side) * 0.5f;
        cell = side / static_cast<float>(total);
        const float radius = static_cast<float>(m_moduleRadius) * cell;
        rounded = radius > 0.05f;
        for (int y = 0; y < matrixSize; ++y) {
            const size_t row = static_cast<size_t>(y) * static_cast<size_t>(matrixSize);
            for (int x = 0; x < matrixSize; ++x)
                darkCount += m_modules[row + static_cast<size_t>(x)] ? 1u : 0u;
        }
    }

    const uint32_t perModuleVerts = rounded ? 48u : 6u;
    const uint32_t vertexCount = 6u + darkCount * perModuleVerts;
    geometry->allocate(static_cast<int>(vertexCount));
    QSGGeometry::ColoredPoint2D *v = geometry->vertexDataAsColoredPoint2D();

    // Full-item background quad (also covers the quiet zone).
    emitQuad(v, 0.0f, 0.0f, w, h, bg);

    if (matrixSize > 0) {
        const float q = static_cast<float>(m_quietZone);
        const float radius = static_cast<float>(m_moduleRadius) * cell;
        for (int y = 0; y < matrixSize; ++y) {
            const size_t row = static_cast<size_t>(y) * static_cast<size_t>(matrixSize);
            for (int x = 0; x < matrixSize; ++x) {
                if (!m_modules[row + static_cast<size_t>(x)])
                    continue;
                const float x0 = originX + (q + static_cast<float>(x)) * cell;
                const float y0 = originY + (q + static_cast<float>(y)) * cell;
                const float x1 = x0 + cell;
                const float y1 = y0 + cell;
                if (rounded)
                    emitRoundedRect(v, x0, y0, x1, y1, radius, fg);
                else
                    emitQuad(v, x0, y0, x1, y1, fg);
            }
        }
    }

    node->markDirty(QSGNode::DirtyGeometry);
    return node;
}
