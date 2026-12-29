#pragma once

#include <QColor>
#include <QQuickItem>
#include <QString>
#include <QtQml/qqmlregistration.h>
#include <cstdint>
#include <vector>

// Native QR Code renderer for QsuaFast.
// Generates the QR matrix with the embedded MIT Nayuki generator
// (third_party/qrcodegen) and renders background + all dark modules as a single
// QSGGeometryNode (one draw call, QSGVertexColorMaterial, no timers).
class FastQrCode : public QQuickItem {
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QString text READ text WRITE setText NOTIFY textChanged)
    Q_PROPERTY(QColor foregroundColor READ foregroundColor WRITE setForegroundColor NOTIFY foregroundColorChanged)
    Q_PROPERTY(QColor backgroundColor READ backgroundColor WRITE setBackgroundColor NOTIFY backgroundColorChanged)
    Q_PROPERTY(qreal moduleRadius READ moduleRadius WRITE setModuleRadius NOTIFY moduleRadiusChanged)
    Q_PROPERTY(int quietZone READ quietZone WRITE setQuietZone NOTIFY quietZoneChanged)
    // 0 = L, 1 = M, 2 = Q, 3 = H
    Q_PROPERTY(int errorCorrection READ errorCorrection WRITE setErrorCorrection NOTIFY errorCorrectionChanged)
    Q_PROPERTY(bool valid READ valid NOTIFY validChanged)

public:
    explicit FastQrCode(QQuickItem *parent = nullptr);
    ~FastQrCode() override = default;

    QString text() const { return m_text; }
    void setText(const QString &text);

    QColor foregroundColor() const { return m_foregroundColor; }
    void setForegroundColor(const QColor &color);

    QColor backgroundColor() const { return m_backgroundColor; }
    void setBackgroundColor(const QColor &color);

    qreal moduleRadius() const { return m_moduleRadius; }
    void setModuleRadius(qreal radius);

    int quietZone() const { return m_quietZone; }
    void setQuietZone(int quietZone);

    int errorCorrection() const { return m_errorCorrection; }
    void setErrorCorrection(int level);

    bool valid() const { return m_valid; }

signals:
    void textChanged();
    void foregroundColorChanged();
    void backgroundColorChanged();
    void moduleRadiusChanged();
    void quietZoneChanged();
    void errorCorrectionChanged();
    void validChanged();

protected:
    QSGNode *updatePaintNode(QSGNode *oldNode, UpdatePaintNodeData *data) override;
    void geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) override;

private:
    void regenerate();
    void setValid(bool valid);

    QString m_text;
    QColor m_foregroundColor = QColor(QStringLiteral("#000000"));
    QColor m_backgroundColor = QColor(QStringLiteral("#ffffff"));
    qreal m_moduleRadius = 0.18;
    int m_quietZone = 2;
    int m_errorCorrection = 1; // M

    bool m_valid = false;
    int m_matrixSize = 0;
    std::vector<std::uint8_t> m_modules; // row-major, 1 = dark
};
