#include "FastParticles.h"

#include <QMetaObject>
#include <QSGGeometry>
#include <QSGGeometryNode>
#include <QSGVertexColorMaterial>
#include <algorithm>
#include <cmath>
#include <cstdint>

namespace {

constexpr float kPi = 3.14159265358979323846f;
constexpr float kTwoPi = 6.28318530717958647692f;
constexpr float kMaxDt = 0.05f;
constexpr float kMinDt = 0.0005f;

struct PremulRGBA {
    unsigned char r;
    unsigned char g;
    unsigned char b;
    unsigned char a;
};

inline PremulRGBA toPremul(const QColor &c, float alphaScale) {
    const float a = std::clamp(static_cast<float>(c.alphaF()) * alphaScale, 0.0f, 1.0f);
    return PremulRGBA{
        static_cast<unsigned char>(std::clamp(static_cast<float>(c.redF()) * a, 0.0f, 1.0f) * 255.0f + 0.5f),
        static_cast<unsigned char>(std::clamp(static_cast<float>(c.greenF()) * a, 0.0f, 1.0f) * 255.0f + 0.5f),
        static_cast<unsigned char>(std::clamp(static_cast<float>(c.blueF()) * a, 0.0f, 1.0f) * 255.0f + 0.5f),
        static_cast<unsigned char>(a * 255.0f + 0.5f),
    };
}

inline QColor mixColor(const QColor &a, const QColor &b, float t) {
    t = std::clamp(t, 0.0f, 1.0f);
    return QColor::fromRgbF(
        a.redF() + (b.redF() - a.redF()) * t,
        a.greenF() + (b.greenF() - a.greenF()) * t,
        a.blueF() + (b.blueF() - a.blueF()) * t,
        a.alphaF() + (b.alphaF() - a.alphaF()) * t);
}

inline void emitRadialPoly(QSGGeometry::ColoredPoint2D *&v,
                           float cx, float cy, float rx, float ry,
                           float rotCos, float rotSin, int sides,
                           const PremulRGBA &centerC, const PremulRGBA &edgeC) {
    const float step = kTwoPi / static_cast<float>(sides);
    float prevLx = rx;
    float prevLy = 0.0f;
    float prevX = cx + prevLx * rotCos - prevLy * rotSin;
    float prevY = cy + prevLx * rotSin + prevLy * rotCos;

    for (int i = 1; i <= sides; ++i) {
        const float ang = static_cast<float>(i) * step;
        const float lx = std::cos(ang) * rx;
        const float ly = std::sin(ang) * ry;
        const float nx = cx + lx * rotCos - ly * rotSin;
        const float ny = cy + lx * rotSin + ly * rotCos;

        v->set(cx, cy, centerC.r, centerC.g, centerC.b, centerC.a); ++v;
        v->set(prevX, prevY, edgeC.r, edgeC.g, edgeC.b, edgeC.a); ++v;
        v->set(nx, ny, edgeC.r, edgeC.g, edgeC.b, edgeC.a); ++v;

        prevX = nx;
        prevY = ny;
    }
}

} // namespace

FastParticles::FastParticles(QQuickItem *parent)
    : QQuickItem(parent) {
    setFlag(ItemHasContents, true);
    m_fpsTimer.setSingleShot(true);
    m_fpsTimer.setTimerType(Qt::PreciseTimer);
    connect(&m_fpsTimer, &QTimer::timeout, this, [this]() {
        if (shouldAnimate())
            update();
    });
}

void FastParticles::scheduleNextFrame() {
    if (!shouldAnimate()) {
        m_fpsTimer.stop();
        return;
    }
    if (m_targetFps <= 0) {
        update();
        return;
    }
    const int intervalMs = std::max(1, static_cast<int>(std::lround(1000.0 / static_cast<double>(m_targetFps))));
    if (!m_fpsTimer.isActive())
        m_fpsTimer.start(intervalMs);
}

FastParticles::Mode FastParticles::parseMode(const QString &m) {
    const QString s = m.trimmed().toLower();
    if (s == QLatin1String("rain"))
        return Mode::Rain;
    if (s == QLatin1String("sakura"))
        return Mode::Sakura;
    if (s == QLatin1String("fireflies"))
        return Mode::Fireflies;
    return Mode::Snow;
}

bool FastParticles::shouldAnimate() const {
    return m_running && !m_paused && isVisible() && m_count > 0 && width() > 0.5 && height() > 0.5;
}

float FastParticles::nextRand() {
    uint32_t x = m_rngState;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    m_rngState = x;
    return static_cast<float>(x & 0x00FFFFFFu) / static_cast<float>(0x01000000u);
}

void FastParticles::setMode(const QString &mode) {
    if (m_mode == mode)
        return;
    m_mode = mode;
    m_modeEnum = parseMode(mode);
    m_needsRespawn = true;
    emit modeChanged();
    if (m_running && isVisible())
        update();
}

void FastParticles::setCount(int count) {
    const int clamped = std::clamp(count, 0, 600);
    if (m_count == clamped)
        return;
    m_count = clamped;
    emit countChanged();
    if (m_running && isVisible())
        update();
}

void FastParticles::setSpeed(qreal speed) {
    const qreal clamped = std::clamp<qreal>(speed, 0.05, 5.0);
    if (qFuzzyCompare(m_speed, clamped))
        return;
    m_speed = clamped;
    emit speedChanged();
}

void FastParticles::setWind(qreal wind) {
    const qreal clamped = std::clamp<qreal>(wind, -3.0, 3.0);
    if (qFuzzyCompare(m_wind, clamped))
        return;
    m_wind = clamped;
    emit windChanged();
}

void FastParticles::setTurbulence(qreal turbulence) {
    const qreal clamped = std::clamp<qreal>(turbulence, 0.0, 2.0);
    if (qFuzzyCompare(m_turbulence, clamped))
        return;
    m_turbulence = clamped;
    emit turbulenceChanged();
}

void FastParticles::setColor(const QColor &color) {
    if (m_color == color)
        return;
    m_color = color;
    emit colorChanged();
    if (m_running && isVisible())
        update();
}

void FastParticles::setSecondaryColor(const QColor &color) {
    if (m_secondaryColor == color)
        return;
    m_secondaryColor = color;
    emit secondaryColorChanged();
    if (m_running && isVisible())
        update();
}

void FastParticles::setRunning(bool running) {
    if (m_running == running)
        return;
    m_running = running;
    m_timerActive = false;
    if (!m_running)
        m_fpsTimer.stop();
    emit runningChanged();
    // Always schedule one paint node pass: either start animating or clear vertices to 0
    update();
}

void FastParticles::setPaused(bool paused) {
    if (m_paused == paused)
        return;
    m_paused = paused;
    m_timerActive = false;
    if (m_paused)
        m_fpsTimer.stop();
    emit pausedChanged();
    if (m_running && !m_paused && isVisible())
        update();
}

void FastParticles::setTargetFps(int fps) {
    const int clamped = std::clamp(fps, 0, 240);
    if (m_targetFps == clamped)
        return;
    m_targetFps = clamped;
    m_fpsTimer.stop();
    emit targetFpsChanged();
    if (shouldAnimate())
        update();
}

void FastParticles::geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) {
    QQuickItem::geometryChange(newGeometry, oldGeometry);
    if (newGeometry.size() != oldGeometry.size()) {
        if (m_lastW <= 0.5f || m_lastH <= 0.5f)
            m_needsRespawn = true;
        if (shouldAnimate())
            update();
    }
}

void FastParticles::itemChange(ItemChange change, const ItemChangeData &value) {
    QQuickItem::itemChange(change, value);
    if (change == ItemVisibleHasChanged) {
        m_timerActive = false;
        if (!value.boolValue) {
            m_fpsTimer.stop();
        } else if (shouldAnimate()) {
            update();
        }
    }
}

void FastParticles::spawnParticle(Particle &p, float w, float h, bool randomY) {
    p.depth = 0.30f + 0.70f * nextRand();
    p.phase = nextRand() * kTwoPi;
    p.colorMix = nextRand();
    p.rot = nextRand() * kTwoPi;
    p.tumble = nextRand() * kTwoPi;

    switch (m_modeEnum) {
    case Mode::Snow:
        p.x = nextRand() * w;
        p.y = randomY ? (nextRand() * h) : (-12.0f - nextRand() * 32.0f);
        p.size = 1.6f + p.depth * 3.4f;
        p.phaseSpeed = 0.8f + nextRand() * 1.4f;
        p.rotSpeed = (nextRand() - 0.5f) * 1.2f;
        p.vxBias = (nextRand() - 0.5f) * 18.0f;
        p.vyBias = 28.0f + p.depth * 56.0f;
        break;
    case Mode::Rain:
        p.x = nextRand() * (w + 180.0f) - 90.0f;
        p.y = randomY ? (nextRand() * h) : (-20.0f - nextRand() * 80.0f);
        p.size = 12.0f + p.depth * 18.0f;
        p.phaseSpeed = 1.0f;
        p.rotSpeed = 0.0f;
        p.vxBias = (nextRand() - 0.5f) * 14.0f;
        p.vyBias = 420.0f + p.depth * 420.0f;
        break;
    case Mode::Sakura:
        p.x = nextRand() * w;
        p.y = randomY ? (nextRand() * h) : (-14.0f - nextRand() * 40.0f);
        p.size = 3.5f + p.depth * 4.5f;
        p.phaseSpeed = 1.0f + nextRand() * 1.5f;
        p.rotSpeed = (nextRand() - 0.5f) * 2.4f;
        p.vxBias = (nextRand() - 0.5f) * 22.0f;
        p.vyBias = 26.0f + p.depth * 44.0f;
        break;
    case Mode::Fireflies:
        p.x = nextRand() * w;
        p.y = nextRand() * h;
        p.size = 2.0f + p.depth * 2.6f;
        p.phaseSpeed = 0.6f + nextRand() * 1.4f;
        p.rotSpeed = 0.4f + nextRand() * 0.9f;
        p.vxBias = (nextRand() - 0.5f) * 22.0f;
        p.vyBias = (nextRand() - 0.5f) * 18.0f;
        break;
    }
}

void FastParticles::ensureParticles(float w, float h) {
    const size_t target = static_cast<size_t>(std::max(0, m_count));
    if (m_needsRespawn) {
        m_particles.resize(target);
        for (size_t i = 0; i < target; ++i)
            spawnParticle(m_particles[i], w, h, true);
        m_needsRespawn = false;
        m_lastW = w;
        m_lastH = h;
        return;
    }

    if (m_lastW > 0.5f && m_lastH > 0.5f && (std::fabs(w - m_lastW) > 1.0f || std::fabs(h - m_lastH) > 1.0f)) {
        const float sx = w / m_lastW;
        const float sy = h / m_lastH;
        for (auto &p : m_particles) {
            p.x *= sx;
            p.y *= sy;
        }
        m_lastW = w;
        m_lastH = h;
    }

    if (m_particles.size() != target) {
        const size_t oldSz = m_particles.size();
        m_particles.resize(target);
        for (size_t i = oldSz; i < target; ++i)
            spawnParticle(m_particles[i], w, h, true);
    }
}

QSGNode *FastParticles::updatePaintNode(QSGNode *oldNode, UpdatePaintNodeData *) {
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

    // Strict idle discipline: clear vertices when stopped/hidden, freeze on pause, 0 update() calls.
    if (!m_running || !isVisible() || m_count <= 0 || w <= 0.5f || h <= 0.5f) {
        if (geometry->vertexCount() != 0) {
            geometry->allocate(0);
            node->markDirty(QSGNode::DirtyGeometry);
        }
        m_timerActive = false;
        return node;
    }

    if (m_paused) {
        m_timerActive = false;
        return node;
    }

    ensureParticles(w, h);

    float dt = 1.0f / 60.0f;
    if (!m_timerActive || !m_frameTimer.isValid()) {
        m_frameTimer.start();
        m_timerActive = true;
    } else {
        dt = std::clamp(static_cast<float>(m_frameTimer.restart()) * 0.001f, kMinDt, kMaxDt);
    }

    m_elapsed += dt;
    const float spd = static_cast<float>(m_speed);
    const float windPx = static_cast<float>(m_wind) * 90.0f;
    const float turb = static_cast<float>(m_turbulence);
    const size_t n = m_particles.size();

    if (m_modeEnum == Mode::Snow) {
        // 6-sided soft crystal (6 triangles = 18 vertices per flake)
        geometry->allocate(static_cast<int>(n) * 18);
        auto *v = geometry->vertexDataAsColoredPoint2D();

        for (size_t i = 0; i < n; ++i) {
            Particle &p = m_particles[i];
            p.phase += p.phaseSpeed * dt;
            p.rot += p.rotSpeed * dt;

            const float sway = std::sin(p.phase + m_elapsed * 0.4f) * (24.0f * turb * p.depth);
            const float vx = (windPx * (0.45f + 0.55f * p.depth) + sway + p.vxBias) * spd;
            const float vy = p.vyBias * spd;

            p.x += vx * dt;
            p.y += vy * dt;

            if (p.y > h + 16.0f) {
                spawnParticle(p, w, h, false);
            } else if (p.x < -16.0f) {
                p.x += w + 32.0f;
            } else if (p.x > w + 16.0f) {
                p.x -= w + 32.0f;
            }

            const QColor baseC = mixColor(m_color, m_secondaryColor, p.colorMix * 0.45f);
            const float alpha = 0.25f + 0.65f * p.depth;
            const PremulRGBA centerC = toPremul(baseC, alpha);
            const PremulRGBA edgeC = toPremul(baseC, alpha * 0.14f);
            const float r = p.size;
            emitRadialPoly(v, p.x, p.y, r, r, std::cos(p.rot), std::sin(p.rot), 6, centerC, edgeC);
        }
    } else if (m_modeEnum == Mode::Rain) {
        // Thin slanted raindrop streaks aligned with velocity (2 triangles = 6 vertices per drop)
        geometry->allocate(static_cast<int>(n) * 6);
        auto *v = geometry->vertexDataAsColoredPoint2D();

        for (size_t i = 0; i < n; ++i) {
            Particle &p = m_particles[i];
            const float vx = (windPx * 1.45f + p.vxBias) * spd;
            const float vy = p.vyBias * spd;

            p.x += vx * dt;
            p.y += vy * dt;

            if (p.y > h + 40.0f) {
                spawnParticle(p, w, h, false);
            } else if (p.x < -60.0f) {
                p.x += w + 120.0f;
            } else if (p.x > w + 60.0f) {
                p.x -= w + 120.0f;
            }

            const float vlen = std::max(1.0f, std::hypot(vx, vy));
            const float dx = vx / vlen;
            const float dy = vy / vlen;
            const float nx = -dy;
            const float ny = dx;

            const float len = p.size * (0.75f + 0.35f * spd);
            const float halfW = 0.55f + 0.45f * p.depth;

            const float hx = p.x;
            const float hy = p.y;
            const float tx = p.x - dx * len;
            const float ty = p.y - dy * len;

            const QColor baseC = mixColor(m_color, m_secondaryColor, p.colorMix * 0.5f);
            const float alpha = 0.16f + 0.42f * p.depth;
            const PremulRGBA headC = toPremul(baseC, alpha);
            const PremulRGBA tailC = toPremul(baseC, 0.02f);

            const float hLx = hx + nx * halfW, hLy = hy + ny * halfW;
            const float hRx = hx - nx * halfW, hRy = hy - ny * halfW;
            const float tLx = tx + nx * (halfW * 0.35f), tLy = ty + ny * (halfW * 0.35f);
            const float tRx = tx - nx * (halfW * 0.35f), tRy = ty - ny * (halfW * 0.35f);

            v->set(hLx, hLy, headC.r, headC.g, headC.b, headC.a); ++v;
            v->set(hRx, hRy, headC.r, headC.g, headC.b, headC.a); ++v;
            v->set(tLx, tLy, tailC.r, tailC.g, tailC.b, tailC.a); ++v;

            v->set(hRx, hRy, headC.r, headC.g, headC.b, headC.a); ++v;
            v->set(tRx, tRy, tailC.r, tailC.g, tailC.b, tailC.a); ++v;
            v->set(tLx, tLy, tailC.r, tailC.g, tailC.b, tailC.a); ++v;
        }
    } else if (m_modeEnum == Mode::Sakura) {
        // Rotating elongated petals with simulated 3D tumble (4 triangles = 12 vertices per petal)
        geometry->allocate(static_cast<int>(n) * 12);
        auto *v = geometry->vertexDataAsColoredPoint2D();

        for (size_t i = 0; i < n; ++i) {
            Particle &p = m_particles[i];
            p.phase += p.phaseSpeed * dt;
            p.rot += p.rotSpeed * dt;
            p.tumble += (1.2f + p.depth * 1.4f) * dt;

            const float drift = std::sin(p.phase) * (36.0f * turb * p.depth);
            const float vx = (windPx * (0.65f + 0.5f * p.depth) + drift + p.vxBias) * spd;
            const float vy = (p.vyBias + std::cos(p.phase * 1.3f) * 10.0f * turb) * spd;

            p.x += vx * dt;
            p.y += vy * dt;

            if (p.y > h + 20.0f) {
                spawnParticle(p, w, h, false);
            } else if (p.x < -20.0f) {
                p.x += w + 40.0f;
            } else if (p.x > w + 20.0f) {
                p.x -= w + 40.0f;
            }

            const float rx = p.size * 1.35f;
            const float ry = p.size * (0.28f + 0.42f * std::fabs(std::cos(p.tumble)));
            const QColor baseC = mixColor(m_color, m_secondaryColor, p.colorMix);
            const float alpha = 0.35f + 0.58f * p.depth;
            const PremulRGBA centerC = toPremul(baseC, alpha);
            const PremulRGBA edgeC = toPremul(baseC, alpha * 0.55f);

            emitRadialPoly(v, p.x, p.y, rx, ry, std::cos(p.rot), std::sin(p.rot), 4, centerC, edgeC);
        }
    } else {
        // Mode::Fireflies — wandering glowing orbs: outer 8-gon halo (24 verts) + inner 6-gon core (18 verts) = 42 verts
        geometry->allocate(static_cast<int>(n) * 42);
        auto *v = geometry->vertexDataAsColoredPoint2D();

        for (size_t i = 0; i < n; ++i) {
            Particle &p = m_particles[i];
            p.phase += p.phaseSpeed * dt;
            p.rot += p.rotSpeed * dt;

            const float wanderX = std::sin(p.rot + p.phase * 0.5f) * (28.0f * (0.5f + turb));
            const float wanderY = std::cos(p.rot * 0.85f + p.phase * 0.4f) * (22.0f * (0.5f + turb));
            p.x += (p.vxBias + wanderX + windPx * 0.15f) * spd * dt;
            p.y += (p.vyBias + wanderY) * spd * dt;

            if (p.x < -24.0f) p.x += w + 48.0f;
            else if (p.x > w + 24.0f) p.x -= w + 48.0f;
            if (p.y < -24.0f) p.y += h + 48.0f;
            else if (p.y > h + 24.0f) p.y -= h + 48.0f;

            const float s = std::sin(p.phase);
            const float pulse = 0.12f + 0.88f * (s * s);
            const QColor baseC = mixColor(m_color, m_secondaryColor, p.colorMix);

            const float haloR = p.size * (3.2f + 1.4f * pulse);
            const float coreR = p.size * (0.75f + 0.35f * pulse);

            const PremulRGBA haloCenter = toPremul(baseC, 0.36f * pulse * p.depth);
            const PremulRGBA haloEdge = toPremul(baseC, 0.0f);
            emitRadialPoly(v, p.x, p.y, haloR, haloR, 1.0f, 0.0f, 8, haloCenter, haloEdge);

            const PremulRGBA coreCenter = toPremul(QColor(255, 255, 240), 0.95f * pulse);
            const PremulRGBA coreEdge = toPremul(baseC, 0.45f * pulse);
            emitRadialPoly(v, p.x, p.y, coreR, coreR, 1.0f, 0.0f, 6, coreCenter, coreEdge);
        }
    }

    node->markDirty(QSGNode::DirtyGeometry);
    if (m_targetFps <= 0) {
        update();
    } else {
        QMetaObject::invokeMethod(this, &FastParticles::scheduleNextFrame, Qt::QueuedConnection);
    }
    return node;
}
