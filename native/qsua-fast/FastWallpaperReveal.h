#pragma once

#include <QColor>
#include <QPointer>
#include <QQuickItem>
#include <QString>
#include <QtQml/qqmlregistration.h>

class FastWallpaperReveal : public QQuickItem {
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(qreal progress READ progress WRITE setProgress NOTIFY progressChanged)
    Q_PROPERTY(qreal originX READ originX WRITE setOriginX NOTIFY originXChanged)
    Q_PROPERTY(qreal originY READ originY WRITE setOriginY NOTIFY originYChanged)
    Q_PROPERTY(QString mode READ mode WRITE setMode NOTIFY modeChanged)
    Q_PROPERTY(QColor ringColor READ ringColor WRITE setRingColor NOTIFY ringColorChanged)
    Q_PROPERTY(qreal ringWidth READ ringWidth WRITE setRingWidth NOTIFY ringWidthChanged)
    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)
    // Optional texture provider item (e.g., incoming QQuickImage) & Image.fillMode enum int
    Q_PROPERTY(QQuickItem *sourceItem READ sourceItem WRITE setSourceItem NOTIFY sourceItemChanged)
    Q_PROPERTY(int fillMode READ fillMode WRITE setFillMode NOTIFY fillModeChanged)

public:
    explicit FastWallpaperReveal(QQuickItem *parent = nullptr);
    ~FastWallpaperReveal() override = default;

    qreal progress() const { return m_progress; }
    void setProgress(qreal progress);

    qreal originX() const { return m_originX; }
    void setOriginX(qreal x);

    qreal originY() const { return m_originY; }
    void setOriginY(qreal y);

    QString mode() const { return m_mode; }
    void setMode(const QString &mode);

    QColor ringColor() const { return m_ringColor; }
    void setRingColor(const QColor &color);

    qreal ringWidth() const { return m_ringWidth; }
    void setRingWidth(qreal w);

    bool active() const { return m_active; }
    void setActive(bool active);

    QQuickItem *sourceItem() const { return m_sourceItem.data(); }
    void setSourceItem(QQuickItem *item);

    int fillMode() const { return m_fillMode; }
    void setFillMode(int fillMode);

signals:
    void progressChanged();
    void originXChanged();
    void originYChanged();
    void modeChanged();
    void ringColorChanged();
    void ringWidthChanged();
    void activeChanged();
    void sourceItemChanged();
    void fillModeChanged();

protected:
    QSGNode *updatePaintNode(QSGNode *oldNode, UpdatePaintNodeData *data) override;
    void geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) override;

private:
    enum class Mode {
        Circle,
        Wipe
    };

    static Mode parseMode(const QString &m);

    qreal m_progress = 1.0;
    qreal m_originX = 0.5;
    qreal m_originY = 0.5;
    QString m_mode = QStringLiteral("circle");
    Mode m_modeEnum = Mode::Circle;
    QColor m_ringColor = QColor(QStringLiteral("#89b4fa"));
    qreal m_ringWidth = 3.0;
    bool m_active = false;
    QPointer<QQuickItem> m_sourceItem;
    int m_fillMode = 2; // Image.PreserveAspectCrop
};
