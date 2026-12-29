#pragma once

#include <QColor>
#include <QHoverEvent>
#include <QQuickItem>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>
#include <deque>

class FastSparkline : public QQuickItem {
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QVariantList values READ values WRITE setValues NOTIFY valuesChanged)
    Q_PROPERTY(int capacity READ capacity WRITE setCapacity NOTIFY capacityChanged)
    Q_PROPERTY(qreal minValue READ minValue WRITE setMinValue NOTIFY minValueChanged)
    Q_PROPERTY(qreal maxValue READ maxValue WRITE setMaxValue NOTIFY maxValueChanged)
    Q_PROPERTY(bool autoScale READ autoScale WRITE setAutoScale NOTIFY autoScaleChanged)
    Q_PROPERTY(QColor lineColor READ lineColor WRITE setLineColor NOTIFY lineColorChanged)
    Q_PROPERTY(QColor fillTopColor READ fillTopColor WRITE setFillTopColor NOTIFY fillTopColorChanged)
    Q_PROPERTY(QColor fillBottomColor READ fillBottomColor WRITE setFillBottomColor NOTIFY fillBottomColorChanged)
    Q_PROPERTY(qreal lineWidth READ lineWidth WRITE setLineWidth NOTIFY lineWidthChanged)
    Q_PROPERTY(bool smooth READ smooth WRITE setSmooth NOTIFY smoothChanged)
    Q_PROPERTY(bool interactive READ interactive WRITE setInteractive NOTIFY interactiveChanged)

    Q_PROPERTY(bool hovered READ hovered NOTIFY hoverChanged)
    Q_PROPERTY(int hoverIndex READ hoverIndex NOTIFY hoverChanged)
    Q_PROPERTY(qreal hoverValue READ hoverValue NOTIFY hoverChanged)
    Q_PROPERTY(qreal hoverX READ hoverX NOTIFY hoverChanged)
    Q_PROPERTY(qreal hoverY READ hoverY NOTIFY hoverChanged)

public:
    explicit FastSparkline(QQuickItem *parent = nullptr);
    ~FastSparkline() override = default;

    QVariantList values() const;
    void setValues(const QVariantList &values);

    int capacity() const { return m_capacity; }
    void setCapacity(int capacity);

    qreal minValue() const { return m_minValue; }
    void setMinValue(qreal minVal);

    qreal maxValue() const { return m_maxValue; }
    void setMaxValue(qreal maxVal);

    bool autoScale() const { return m_autoScale; }
    void setAutoScale(bool autoScale);

    QColor lineColor() const { return m_lineColor; }
    void setLineColor(const QColor &color);

    QColor fillTopColor() const { return m_fillTopColor; }
    void setFillTopColor(const QColor &color);

    QColor fillBottomColor() const { return m_fillBottomColor; }
    void setFillBottomColor(const QColor &color);

    qreal lineWidth() const { return m_lineWidth; }
    void setLineWidth(qreal w);

    bool smooth() const { return m_smooth; }
    void setSmooth(bool smooth);

    bool interactive() const { return m_interactive; }
    void setInteractive(bool interactive);

    bool hovered() const { return m_hovered; }
    int hoverIndex() const { return m_hoverIndex; }
    qreal hoverValue() const { return m_hoverValue; }
    qreal hoverX() const { return m_hoverX; }
    qreal hoverY() const { return m_hoverY; }

    Q_INVOKABLE void pushValue(qreal v);

signals:
    void valuesChanged();
    void capacityChanged();
    void minValueChanged();
    void maxValueChanged();
    void autoScaleChanged();
    void lineColorChanged();
    void fillTopColorChanged();
    void fillBottomColorChanged();
    void lineWidthChanged();
    void smoothChanged();
    void interactiveChanged();
    void hoverChanged();

protected:
    QSGNode *updatePaintNode(QSGNode *oldNode, UpdatePaintNodeData *data) override;
    void geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) override;
    void hoverEnterEvent(QHoverEvent *event) override;
    void hoverMoveEvent(QHoverEvent *event) override;
    void hoverLeaveEvent(QHoverEvent *event) override;

private:
    void computeRange(float &lo, float &hi) const;
    bool isGap(float v) const;
    void updateHoverFromX(qreal mouseX, bool inside);

    std::deque<float> m_data;
    int m_capacity = 60;
    qreal m_minValue = 0.0;
    qreal m_maxValue = 100.0;
    bool m_autoScale = true;

    QColor m_lineColor = QColor(QStringLiteral("#89b4fa"));
    QColor m_fillTopColor = QColor(137, 180, 250, 82);
    QColor m_fillBottomColor = QColor(137, 180, 250, 5);
    qreal m_lineWidth = 2.0;
    bool m_smooth = true;
    bool m_interactive = true;

    bool m_hovered = false;
    qreal m_lastMouseX = -1.0;
    int m_hoverIndex = -1;
    qreal m_hoverValue = 0.0;
    qreal m_hoverX = 0.0;
    qreal m_hoverY = 0.0;
};
