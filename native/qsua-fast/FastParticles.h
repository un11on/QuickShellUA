#pragma once

#include <QColor>
#include <QElapsedTimer>
#include <QQuickItem>
#include <QString>
#include <QTimer>
#include <QtQml/qqmlregistration.h>
#include <vector>

class FastParticles : public QQuickItem {
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QString mode READ mode WRITE setMode NOTIFY modeChanged)
    Q_PROPERTY(int count READ count WRITE setCount NOTIFY countChanged)
    Q_PROPERTY(qreal speed READ speed WRITE setSpeed NOTIFY speedChanged)
    Q_PROPERTY(qreal wind READ wind WRITE setWind NOTIFY windChanged)
    Q_PROPERTY(qreal turbulence READ turbulence WRITE setTurbulence NOTIFY turbulenceChanged)
    Q_PROPERTY(QColor color READ color WRITE setColor NOTIFY colorChanged)
    Q_PROPERTY(QColor secondaryColor READ secondaryColor WRITE setSecondaryColor NOTIFY secondaryColorChanged)
    Q_PROPERTY(bool particlesEnabled READ particlesEnabled WRITE setParticlesEnabled NOTIFY particlesEnabledChanged)
    Q_PROPERTY(bool bokehEnabled READ bokehEnabled WRITE setBokehEnabled NOTIFY bokehEnabledChanged)
    Q_PROPERTY(qreal bokehIntensity READ bokehIntensity WRITE setBokehIntensity NOTIFY bokehIntensityChanged)
    Q_PROPERTY(QColor bokehColor READ bokehColor WRITE setBokehColor NOTIFY bokehColorChanged)
    Q_PROPERTY(QColor bokehSecondaryColor READ bokehSecondaryColor WRITE setBokehSecondaryColor NOTIFY bokehSecondaryColorChanged)
    Q_PROPERTY(bool running READ running WRITE setRunning NOTIFY runningChanged)
    Q_PROPERTY(bool paused READ paused WRITE setPaused NOTIFY pausedChanged)
    Q_PROPERTY(int targetFps READ targetFps WRITE setTargetFps NOTIFY targetFpsChanged)

public:
    explicit FastParticles(QQuickItem *parent = nullptr);
    ~FastParticles() override = default;

    QString mode() const { return m_mode; }
    void setMode(const QString &mode);

    int count() const { return m_count; }
    void setCount(int count);

    qreal speed() const { return m_speed; }
    void setSpeed(qreal speed);

    qreal wind() const { return m_wind; }
    void setWind(qreal wind);

    qreal turbulence() const { return m_turbulence; }
    void setTurbulence(qreal turbulence);

    QColor color() const { return m_color; }
    void setColor(const QColor &color);

    QColor secondaryColor() const { return m_secondaryColor; }
    void setSecondaryColor(const QColor &color);

    bool particlesEnabled() const { return m_particlesEnabled; }
    void setParticlesEnabled(bool enabled);

    bool bokehEnabled() const { return m_bokehEnabled; }
    void setBokehEnabled(bool enabled);

    qreal bokehIntensity() const { return m_bokehIntensity; }
    void setBokehIntensity(qreal intensity);

    QColor bokehColor() const { return m_bokehColor; }
    void setBokehColor(const QColor &color);

    QColor bokehSecondaryColor() const { return m_bokehSecondaryColor; }
    void setBokehSecondaryColor(const QColor &color);

    bool running() const { return m_running; }
    void setRunning(bool running);

    bool paused() const { return m_paused; }
    void setPaused(bool paused);

    int targetFps() const { return m_targetFps; }
    void setTargetFps(int fps);

signals:
    void modeChanged();
    void countChanged();
    void speedChanged();
    void windChanged();
    void turbulenceChanged();
    void colorChanged();
    void secondaryColorChanged();
    void particlesEnabledChanged();
    void bokehEnabledChanged();
    void bokehIntensityChanged();
    void bokehColorChanged();
    void bokehSecondaryColorChanged();
    void runningChanged();
    void pausedChanged();
    void targetFpsChanged();

private slots:
    void scheduleNextFrame();

protected:
    QSGNode *updatePaintNode(QSGNode *oldNode, UpdatePaintNodeData *data) override;
    void geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) override;
    void itemChange(ItemChange change, const ItemChangeData &value) override;

private:
    enum class Mode {
        Snow,
        Rain,
        Sakura,
        Fireflies
    };

    struct Particle {
        float x = 0.0f;
        float y = 0.0f;
        float depth = 0.5f;   // 0.3..1.0 parallax layer
        float size = 3.0f;
        float phase = 0.0f;
        float phaseSpeed = 1.0f;
        float rot = 0.0f;
        float rotSpeed = 0.0f;
        float tumble = 0.0f;
        float colorMix = 0.0f;
        float vxBias = 0.0f;
        float vyBias = 0.0f;
    };

    struct BokehOrb {
        float x = 0.0f;
        float y = 0.0f;
        float radius = 48.0f;
        float phase = 0.0f;
        float phaseSpeed = 0.25f;
        float vx = 0.0f;
        float vy = 0.0f;
        float alphaBase = 0.07f;
        float colorMix = 0.0f;
    };

    struct FrostSparkle {
        float x = 0.0f;
        float y = 0.0f;
        float size = 1.6f;
        float phase = 0.0f;
        float phaseSpeed = 0.8f;
        float colorMix = 0.0f;
    };

    static Mode parseMode(const QString &m);
    bool shouldAnimate() const;
    void ensureParticles(float w, float h);
    void ensureBokeh(float w, float h);
    void spawnParticle(Particle &p, float w, float h, bool randomY);
    float nextRand();

    QString m_mode = QStringLiteral("snow");
    Mode m_modeEnum = Mode::Snow;
    int m_count = 120;
    qreal m_speed = 1.0;
    qreal m_wind = 0.25;
    qreal m_turbulence = 0.4;
    QColor m_color = QColor(QStringLiteral("#eef7ff"));
    QColor m_secondaryColor = QColor(QStringLiteral("#b4d8ff"));
    bool m_particlesEnabled = true;
    bool m_bokehEnabled = false;
    qreal m_bokehIntensity = 0.70;
    QColor m_bokehColor = QColor(QStringLiteral("#cde8ff"));
    QColor m_bokehSecondaryColor = QColor(QStringLiteral("#9ec5ff"));
    bool m_running = true;
    bool m_paused = false;
    int m_targetFps = 0; // 0 = native vsync, >0 = capped FPS (e.g. 60)

    std::vector<Particle> m_particles;
    std::vector<BokehOrb> m_bokehOrbs;
    std::vector<FrostSparkle> m_sparkles;
    uint32_t m_rngState = 0xA341316Cu;
    float m_lastW = 0.0f;
    float m_lastH = 0.0f;
    float m_bokehW = 0.0f;
    float m_bokehH = 0.0f;
    bool m_needsRespawn = true;
    bool m_bokehNeedsRespawn = true;

    QTimer m_fpsTimer;
    QElapsedTimer m_frameTimer;
    bool m_timerActive = false;
    float m_elapsed = 0.0f;
};
