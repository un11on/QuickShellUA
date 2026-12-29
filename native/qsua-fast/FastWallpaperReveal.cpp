#include "FastWallpaperReveal.h"

#include <QSGClipNode>
#include <QSGGeometry>
#include <QSGGeometryNode>
#include <QSGNode>
#include <QSGSimpleTextureNode>
#include <QSGTexture>
#include <QSGTextureProvider>
#include <QSGVertexColorMaterial>
#include <algorithm>
#include <cmath>

namespace {

constexpr int kCircleSegments = 96;
constexpr float kPi = 3.14159265358979323846f;
constexpr float kTwoPi = 6.28318530717958647692f;

struct PremulCol {
    unsigned char r;
    unsigned char g;
    unsigned char b;
    unsigned char a;
};

inline PremulCol toPremul(const QColor &c, float alphaScale) {
    const float a = std::clamp(static_cast<float>(c.alphaF()) * alphaScale, 0.0f, 1.0f);
    return PremulCol{
        static_cast<unsigned char>(std::clamp(static_cast<float>(c.redF()) * a, 0.0f, 1.0f) * 255.0f + 0.5f),
        static_cast<unsigned char>(std::clamp(static_cast<float>(c.greenF()) * a, 0.0f, 1.0f) * 255.0f + 0.5f),
        static_cast<unsigned char>(std::clamp(static_cast<float>(c.blueF()) * a, 0.0f, 1.0f) * 255.0f + 0.5f),
        static_cast<unsigned char>(a * 255.0f + 0.5f),
    };
}

struct RevealRootNode : public QSGNode {
    QSGClipNode *clipNode = nullptr;
    QSGSimpleTextureNode *texNode = nullptr;
    QSGGeometryNode *ringNode = nullptr;
};

// Compute target & source rects matching QQuickImage::FillMode
// Stretch=0, PreserveAspectFit=1, PreserveAspectCrop=2, Pad=6
void computeFillRects(float itemW, float itemH, const QSize &texSz, int fillMode,
                      QRectF &outRect, QRectF &outSourceRect) {
    const float tw = std::max(1.0f, static_cast<float>(texSz.width()));
    const float th = std::max(1.0f, static_cast<float>(texSz.height()));

    if (fillMode == 0) {
        // Stretch
        outRect = QRectF(0.0, 0.0, itemW, itemH);
        outSourceRect = QRectF(0.0, 0.0, tw, th);
        return;
    }

    if (fillMode == 1) {
        // PreserveAspectFit
        const float scale = std::min(itemW / tw, itemH / th);
        const float rw = tw * scale;
        const float rh = th * scale;
        outRect = QRectF((itemW - rw) * 0.5, (itemH - rh) * 0.5, rw, rh);
        outSourceRect = QRectF(0.0, 0.0, tw, th);
        return;
    }

    if (fillMode == 6) {
        // Pad (center 1:1)
        const float rw = std::min(itemW, tw);
        const float rh = std::min(itemH, th);
        outRect = QRectF((itemW - rw) * 0.5, (itemH - rh) * 0.5, rw, rh);
        outSourceRect = QRectF((tw - rw) * 0.5, (th - rh) * 0.5, rw, rh);
        return;
    }

    // Default: PreserveAspectCrop (2)
    const float itemAspect = itemW / std::max(1.0f, itemH);
    const float texAspect = tw / th;
    outRect = QRectF(0.0, 0.0, itemW, itemH);
    if (texAspect > itemAspect) {
        const float cropW = th * itemAspect;
        outSourceRect = QRectF((tw - cropW) * 0.5, 0.0, cropW, th);
    } else {
        const float cropH = tw / std::max(0.0001f, itemAspect);
        outSourceRect = QRectF(0.0, (th - cropH) * 0.5, tw, cropH);
    }
}

inline void emitRingStrip(QSGGeometry::ColoredPoint2D *&v,
                          float rIn, float rOut, float cx, float cy,
                          const PremulCol &cIn, const PremulCol &cOut) {
    const float step = kTwoPi / static_cast<float>(kCircleSegments);
    float prevCos = 1.0f;
    float prevSin = 0.0f;
    for (int i = 1; i <= kCircleSegments; ++i) {
        const float ang = static_cast<float>(i) * step;
        const float cs = std::cos(ang);
        const float sn = std::sin(ang);

        const float ax = cx + prevCos * rIn,  ay = cy + prevSin * rIn;
        const float bx = cx + prevCos * rOut, by = cy + prevSin * rOut;
        const float cxp = cx + cs * rIn,      cyp = cy + sn * rIn;
        const float dxp = cx + cs * rOut,     dyp = cy + sn * rOut;

        v->set(ax, ay, cIn.r, cIn.g, cIn.b, cIn.a); ++v;
        v->set(bx, by, cOut.r, cOut.g, cOut.b, cOut.a); ++v;
        v->set(cxp, cyp, cIn.r, cIn.g, cIn.b, cIn.a); ++v;

        v->set(bx, by, cOut.r, cOut.g, cOut.b, cOut.a); ++v;
        v->set(dxp, dyp, cOut.r, cOut.g, cOut.b, cOut.a); ++v;
        v->set(cxp, cyp, cIn.r, cIn.g, cIn.b, cIn.a); ++v;

        prevCos = cs;
        prevSin = sn;
    }
}

inline void emitBandQuad(QSGGeometry::ColoredPoint2D *&v,
                         float x0, float y0, float x1, float y1,
                         float nx, float ny, float d0, float d1,
                         const PremulCol &c0, const PremulCol &c1) {
    const float ax = x0 + nx * d0, ay = y0 + ny * d0;
    const float bx = x1 + nx * d0, by = y1 + ny * d0;
    const float cx = x0 + nx * d1, cy = y0 + ny * d1;
    const float dx = x1 + nx * d1, dy = y1 + ny * d1;

    v->set(ax, ay, c0.r, c0.g, c0.b, c0.a); ++v;
    v->set(bx, by, c0.r, c0.g, c0.b, c0.a); ++v;
    v->set(cx, cy, c1.r, c1.g, c1.b, c1.a); ++v;

    v->set(bx, by, c0.r, c0.g, c0.b, c0.a); ++v;
    v->set(dx, dy, c1.r, c1.g, c1.b, c1.a); ++v;
    v->set(cx, cy, c1.r, c1.g, c1.b, c1.a); ++v;
}

} // namespace

FastWallpaperReveal::FastWallpaperReveal(QQuickItem *parent)
    : QQuickItem(parent) {
    setFlag(ItemHasContents, true);
}

FastWallpaperReveal::Mode FastWallpaperReveal::parseMode(const QString &m) {
    if (m.trimmed().compare(QLatin1String("wipe"), Qt::CaseInsensitive) == 0)
        return Mode::Wipe;
    return Mode::Circle;
}

void FastWallpaperReveal::setProgress(qreal progress) {
    const qreal clamped = std::clamp<qreal>(progress, 0.0, 1.0);
    if (qFuzzyCompare(m_progress, clamped))
        return;
    m_progress = clamped;
    emit progressChanged();
    if (m_active)
        update();
}

void FastWallpaperReveal::setOriginX(qreal x) {
    const qreal clamped = std::clamp<qreal>(x, 0.0, 1.0);
    if (qFuzzyCompare(m_originX, clamped))
        return;
    m_originX = clamped;
    emit originXChanged();
    if (m_active)
        update();
}

void FastWallpaperReveal::setOriginY(qreal y) {
    const qreal clamped = std::clamp<qreal>(y, 0.0, 1.0);
    if (qFuzzyCompare(m_originY, clamped))
        return;
    m_originY = clamped;
    emit originYChanged();
    if (m_active)
        update();
}

void FastWallpaperReveal::setMode(const QString &mode) {
    if (m_mode == mode)
        return;
    m_mode = mode;
    m_modeEnum = parseMode(mode);
    emit modeChanged();
    if (m_active)
        update();
}

void FastWallpaperReveal::setRingColor(const QColor &color) {
    if (m_ringColor == color)
        return;
    m_ringColor = color;
    emit ringColorChanged();
    if (m_active)
        update();
}

void FastWallpaperReveal::setRingWidth(qreal w) {
    const qreal clamped = std::clamp<qreal>(w, 0.0, 32.0);
    if (qFuzzyCompare(m_ringWidth, clamped))
        return;
    m_ringWidth = clamped;
    emit ringWidthChanged();
    if (m_active)
        update();
}

void FastWallpaperReveal::setActive(bool active) {
    if (m_active == active)
        return;
    m_active = active;
    emit activeChanged();
    // Always trigger one pass: either activate reveal or tear down clip/ring immediately
    update();
}

void FastWallpaperReveal::setSourceItem(QQuickItem *item) {
    if (m_sourceItem.data() == item)
        return;
    m_sourceItem = item;
    emit sourceItemChanged();
    if (m_active)
        update();
}

void FastWallpaperReveal::setFillMode(int fillMode) {
    if (m_fillMode == fillMode)
        return;
    m_fillMode = fillMode;
    emit fillModeChanged();
    if (m_active)
        update();
}

void FastWallpaperReveal::geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) {
    QQuickItem::geometryChange(newGeometry, oldGeometry);
    if (m_active && newGeometry.size() != oldGeometry.size())
        update();
}

QSGNode *FastWallpaperReveal::updatePaintNode(QSGNode *oldNode, UpdatePaintNodeData *) {
    auto *root = static_cast<RevealRootNode *>(oldNode);

    const float w = static_cast<float>(width());
    const float h = static_cast<float>(height());
    const float prog = std::clamp(static_cast<float>(m_progress), 0.0f, 1.0f);

    // Strict idle discipline: when inactive or completed, tear down clip & ring and do 0 work.
    if (!m_active || prog <= 0.0001f || prog >= 0.9999f || w <= 0.5f || h <= 0.5f) {
        if (root) {
            delete root;
        }
        return nullptr;
    }

    // Resolve QSGTexture from explicit sourceItem (or first texture-provider child)
    QQuickItem *src = m_sourceItem.data();
    if (!src) {
        for (QQuickItem *child : childItems()) {
            if (child && child->isTextureProvider()) {
                src = child;
                break;
            }
        }
    }

    QSGTexture *tex = nullptr;
    if (src && src->isTextureProvider()) {
        if (QSGTextureProvider *tp = src->textureProvider())
            tex = tp->texture();
    }

    if (!root) {
        root = new RevealRootNode();

        root->clipNode = new QSGClipNode();
        auto *clipGeom = new QSGGeometry(QSGGeometry::defaultAttributes_Point2D(), 0);
        clipGeom->setDrawingMode(QSGGeometry::DrawTriangles);
        root->clipNode->setGeometry(clipGeom);
        root->clipNode->setFlag(QSGNode::OwnsGeometry);
        root->clipNode->setIsRectangular(false);
        root->appendChildNode(root->clipNode);

        root->ringNode = new QSGGeometryNode();
        auto *ringGeom = new QSGGeometry(QSGGeometry::defaultAttributes_ColoredPoint2D(), 0);
        ringGeom->setDrawingMode(QSGGeometry::DrawTriangles);
        root->ringNode->setGeometry(ringGeom);
        root->ringNode->setFlag(QSGNode::OwnsGeometry);
        auto *mat = new QSGVertexColorMaterial();
        mat->setFlag(QSGMaterial::Blending, true);
        root->ringNode->setMaterial(mat);
        root->ringNode->setFlag(QSGNode::OwnsMaterial);
        root->appendChildNode(root->ringNode);
    }

    // Update texture child inside QSGClipNode
    if (tex) {
        if (!root->texNode) {
            root->texNode = new QSGSimpleTextureNode();
            root->texNode->setOwnsTexture(false);
            root->texNode->setFiltering(QSGTexture::Linear);
            root->clipNode->appendChildNode(root->texNode);
        }
        root->texNode->setTexture(tex);
        QRectF dstRect, srcRect;
        computeFillRects(w, h, tex->textureSize(), m_fillMode, dstRect, srcRect);
        root->texNode->setRect(dstRect);
        root->texNode->setSourceRect(srcRect);
    } else if (root->texNode) {
        root->clipNode->removeChildNode(root->texNode);
        delete root->texNode;
        root->texNode = nullptr;
    }

    auto *clipGeom = root->clipNode->geometry();
    auto *ringGeom = root->ringNode->geometry();

    const float fade = std::sin(prog * kPi) * (1.0f - prog * 0.25f);
    const float rw = static_cast<float>(m_ringWidth);

    if (m_modeEnum == Mode::Circle) {
        const float cx = static_cast<float>(m_originX) * w;
        const float cy = static_cast<float>(m_originY) * h;

        const float d0 = std::hypot(cx, cy);
        const float d1 = std::hypot(w - cx, cy);
        const float d2 = std::hypot(cx, h - cy);
        const float d3 = std::hypot(w - cx, h - cy);
        const float maxR = std::max(std::max(d0, d1), std::max(d2, d3)) + 2.0f;
        const float r = prog * maxR;

        // 96-segment circle clip polygon (96 triangles = 288 vertices)
        clipGeom->allocate(kCircleSegments * 3);
        auto *cv = clipGeom->vertexDataAsPoint2D();
        const float step = kTwoPi / static_cast<float>(kCircleSegments);
        float px = cx + r;
        float py = cy;
        for (int i = 1; i <= kCircleSegments; ++i) {
            const float ang = static_cast<float>(i) * step;
            const float nx = cx + std::cos(ang) * r;
            const float ny = cy + std::sin(ang) * r;
            cv->set(cx, cy); ++cv;
            cv->set(px, py); ++cv;
            cv->set(nx, ny); ++cv;
            px = nx;
            py = ny;
        }
        root->clipNode->markDirty(QSGNode::DirtyGeometry);

        // Glowing wave-front ring (inner soft halo + crisp core + outer soft halo = 3 strips)
        if (rw > 0.1f && fade > 0.01f && r > 1.0f) {
            ringGeom->allocate(kCircleSegments * 6 * 3);
            auto *rv = ringGeom->vertexDataAsColoredPoint2D();

            const float halfCore = rw * 0.5f;
            const float haloW = rw * 2.4f;
            const PremulCol zeroC = toPremul(m_ringColor, 0.0f);
            const PremulCol coreC = toPremul(m_ringColor, 0.88f * fade);

            emitRingStrip(rv, std::max(0.0f, r - halfCore - haloW), std::max(0.0f, r - halfCore), cx, cy, zeroC, coreC);
            emitRingStrip(rv, std::max(0.0f, r - halfCore), r + halfCore, cx, cy, coreC, coreC);
            emitRingStrip(rv, r + halfCore, r + halfCore + haloW, cx, cy, coreC, zeroC);
        } else {
            ringGeom->allocate(0);
        }
        root->ringNode->markDirty(QSGNode::DirtyGeometry);
    } else {
        // Mode::Wipe — diagonal sweep across screen (~22 deg tilt)
        const float dirX = 0.92718f;  // cos(22 deg)
        const float dirY = 0.37461f;  // sin(22 deg)
        const float tanX = -dirY;
        const float tanY = dirX;

        const float maxProj = dirX * w + dirY * h;
        const float span = std::hypot(w, h) + 64.0f;
        const float frontDist = prog * maxProj;

        // Point on the advancing front line
        const float fx = dirX * frontDist;
        const float fy = dirY * frontDist;
        // Far behind point covering the entire revealed half-plane
        const float bx = fx - dirX * (span * 2.0f);
        const float by = fy - dirY * (span * 2.0f);

        const float f0x = fx - tanX * span, f0y = fy - tanY * span;
        const float f1x = fx + tanX * span, f1y = fy + tanY * span;
        const float b0x = bx - tanX * span, b0y = by - tanY * span;
        const float b1x = bx + tanX * span, b1y = by + tanY * span;

        clipGeom->allocate(6);
        auto *cv = clipGeom->vertexDataAsPoint2D();
        cv->set(b0x, b0y); ++cv;
        cv->set(f0x, f0y); ++cv;
        cv->set(b1x, b1y); ++cv;
        cv->set(f0x, f0y); ++cv;
        cv->set(f1x, f1y); ++cv;
        cv->set(b1x, b1y); ++cv;
        root->clipNode->markDirty(QSGNode::DirtyGeometry);

        if (rw > 0.1f && fade > 0.01f) {
            ringGeom->allocate(18);
            auto *rv = ringGeom->vertexDataAsColoredPoint2D();
            const float halfCore = rw * 0.5f;
            const float haloW = rw * 2.6f;
            const PremulCol zeroC = toPremul(m_ringColor, 0.0f);
            const PremulCol coreC = toPremul(m_ringColor, 0.85f * fade);

            emitBandQuad(rv, f0x, f0y, f1x, f1y, dirX, dirY, -halfCore - haloW, -halfCore, zeroC, coreC);
            emitBandQuad(rv, f0x, f0y, f1x, f1y, dirX, dirY, -halfCore, halfCore, coreC, coreC);
            emitBandQuad(rv, f0x, f0y, f1x, f1y, dirX, dirY, halfCore, halfCore + haloW, coreC, zeroC);
        } else {
            ringGeom->allocate(0);
        }
        root->ringNode->markDirty(QSGNode::DirtyGeometry);
    }

    return root;
}
