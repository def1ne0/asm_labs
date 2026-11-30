#pragma once

#include <QWidget>
#include <QVector>
#include <QColor>
#include <QString>

class LiveChart : public QWidget {
public:
    explicit LiveChart(QWidget *parent = nullptr);

    void addSeries(const QString& name, const QColor& color);
    void setFixedRange(double lo, double hi);
    void setAutoRange(double floorLo = 0.0, double floorHi = 1.0);
    void setThreshold(double v);
    void setCapacity(int points);
    void setSmoothing(bool on);
    void setTimeSpan(double seconds);
    void setUnit(const QString& unit);
    void push(double v0, double v1 = 0.0);
    void clearData();
    double lastValue(int series = 0) const;

protected:
    void paintEvent(QPaintEvent* /* event */) override;

private:
    struct Series {
        QString name;
        QColor color;
        QVector<double> data;
    };

    static QVector<double> smoothed(const QVector<double>& d);

    QVector<Series> series_;
    int    capacity_ = 120;
    bool   fixed_ = false, smooth_ = true;
    double lo_ = 0, hi_ = 100;
    double floor_lo_ = 0, floor_hi_ = 1;
    double threshold_ = -1;
    double span_sec_ = 60;
    QString unit_;
};