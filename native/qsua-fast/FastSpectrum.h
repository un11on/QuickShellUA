#pragma once

#include <QColor>
#include <QElapsedTimer>
#include <QQuickItem>
#include <QString>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>
#include <vector>

class FastSpectrum : public QQuickItem {
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QVariantList values READ values WRITE setValues NOTIFY valuesChanged)
    Q_PROPERTY(QString mode READ mode WRITE setMode NOTIFY modeChanged)
    Q_PROPERTY(QColor primaryColor READ primaryColor WRITE setPrimaryColor NOTIFY primaryColorChanged)
    Q_PROPERTY(QColor secondaryColor READ secondaryColor WRITE setSecondaryColor NOTIFY secondaryColorChanged)
    Q_PROPERTY(QColor peakColor READ peakColor WRITE setPeakColor NOTIFY peakColorChanged)
    Q_PROPERTY(qreal barGap READ barGap WRITE setBarGap NOTIFY barGapChanged)
    Q_PROPERTY(qreal peakFallSpeed READ peakFallSpeed WRITE setPeakFallSpeed NOTIFY peakFallSpeedChanged)
    Q_PROPERTY(bool showPeaks READ showPeaks WRITE setShowPeaks NOTIFY showPeaksChanged)
    Q_PROPERTY(qreal smoothness READ smoothness WRITE setSmoothness NOTIFY smoothnessChanged)

public:
    explicit FastSpectrum(QQuickItem *parent = nullptr);
    ~FastSpectrum() override = default;

    QVariantList values() const { return m_valuesVariant; }
    void setValues(const QVariantList &values);

    QString mode() const { return m_mode; }
    void setMode(const QString &mode);

    QColor primaryColor() const { return m_primaryColor; }
    void setPrimaryColor(const QColor &color);

    QColor secondaryColor() const { return m_secondaryColor; }
    void setSecondaryColor(const QColor &color);

    QColor peakColor() const { return m_peakColor; }
    void setPeakColor(const QColor &color);

    qreal barGap() const { return m_barGap; }
    void setBarGap(qreal gap);

    qreal peakFallSpeed() const { return m_peakFallSpeed; }
    void setPeakFallSpeed(qreal speed);

    bool showPeaks() const { return m_showPeaks; }
    void setShowPeaks(bool show);

    qreal smoothness() const { return m_smoothness; }
    void setSmoothness(qreal smoothness);

signals:
    void valuesChanged();
    void modeChanged();
    void primaryColorChanged();
    void secondaryColorChanged();
    void peakColorChanged();
    void barGapChanged();
    void peakFallSpeedChanged();
    void showPeaksChanged();
    void smoothnessChanged();

protected:
    QSGNode *updatePaintNode(QSGNode *oldNode, UpdatePaintNodeData *data) override;
    void geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) override;

private:
    enum class Mode {
        Bars,
        Mirror,
        Wave
    };

    static Mode parseMode(const QString &m);

    QVariantList m_valuesVariant;
    std::vector<float> m_targetValues;
    std::vector<float> m_displayValues;
    std::vector<float> m_peaks;
    std::vector<float> m_peakVel;

    QString m_mode = QStringLiteral("bars");
    Mode m_modeEnum = Mode::Bars;

    QColor m_primaryColor = QColor(QStringLiteral("#89b4fa"));
    QColor m_secondaryColor = QColor(QStringLiteral("#cba6f7"));
    QColor m_peakColor = QColor(QStringLiteral("#f5e0dc"));

    qreal m_barGap = 2.0;
    qreal m_peakFallSpeed = 1.2;
    bool m_showPeaks = true;
    qreal m_smoothness = 0.65;

    QElapsedTimer m_frameTimer;
    bool m_animating = false;
    bool m_wasAnimating = false;
};
