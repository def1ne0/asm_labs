#include "LiveChart.hpp"

#include <QPainter>
#include <QPaintEvent>
#include <algorithm>
#include <cmath>
#include <limits>

namespace {

constexpr QColor kGrid(60, 56, 54);
constexpr QColor kGridSoft(60, 56, 54, 140);
constexpr QColor kLabel(146, 131, 116);
constexpr QColor kAlarm(251, 73, 52);

double niceCeil(double v) {
    if (!(v > 0.0)) return 1.0;
    const double e = std::pow(10.0, std::floor(std::log10(v)));
    const double m = v / e;
    const double nm = m <= 1 ? 1 : m <= 2 ? 2 : m <= 2.5 ? 2.5 : m <= 5 ? 5 : 10;
    return nm * e;
}

QString fmt(double v, double hi) {
    const int dec = hi >= 50 ? 0 : hi >= 5 ? 1 : 2;
    return QString::number(v, 'f', dec);
}

} // namespace

LiveChart::LiveChart(QWidget *parent) : QWidget(parent) {
    setMinimumSize(120, 90);
}

void LiveChart::addSeries(const QString& name, const QColor& color) {
    series_.append({.name = name, .color = color, .data = {}});
    update();
}

void LiveChart::setFixedRange(double lo, double hi) {
    fixed_ = true; lo_ = lo; hi_ = hi; update();
}

void LiveChart::setAutoRange(double floorLo, double floorHi) {
    fixed_ = false; floor_lo_ = floorLo; floor_hi_ = floorHi; update();
}

void LiveChart::setThreshold(double v)      { threshold_ = v; update(); }
void LiveChart::setSmoothing(bool on)       { smooth_ = on; update(); }
void LiveChart::setTimeSpan(double seconds) { span_sec_ = seconds; update(); }
void LiveChart::setUnit(const QString& u)   { unit_ = u; update(); }

void LiveChart::setCapacity(int points) {
    capacity_ = std::clamp(points, 2, 4096);
    for (Series &s : series_)
        while (s.data.size() > capacity_) s.data.removeFirst();
    update();
}

void LiveChart::push(double v0, double v1) {
    if (series_.isEmpty()) return;
    auto append = [&](Series &s, double v) {
        s.data.append(v);
        while (s.data.size() > capacity_) s.data.removeFirst();
    };
    append(series_[0], v0);
    if (series_.size() > 1) append(series_[1], v1);
    update();
}

void LiveChart::clearData() {
    for (Series &s : series_) s.data.clear();
    update();
}

double LiveChart::lastValue(int series) const {
    if (series < 0 || series >= series_.size() || series_[series].data.isEmpty())
        return std::numeric_limits<double>::quiet_NaN();
    return series_[series].data.last();
}

QVector<double> LiveChart::smoothed(const QVector<double> &d) {
    const int n = static_cast<int>(d.size());
    if (n < 3) return d;
    QVector<double> out(n);
    out[0] = d[0]; out[n - 1] = d[n - 1];
    for (int i = 1; i < n - 1; ++i)
        out[i] = (d[i - 1] + d[i] + d[i + 1]) / 3.0;
    return out;
}

void LiveChart::paintEvent(QPaintEvent* /* event */) {
    QPainter p(this);
    p.setRenderHint(QPainter::Antialiasing, true);
    QFont f(QStringLiteral("JetBrains Mono"));
    f.setPixelSize(10);
    f.setStyleHint(QFont::Monospace);
    p.setFont(f);

    const QRectF r = rect();
    const QRectF plot(r.left() + 46, r.top() + 8, r.width() - 58, r.height() - 30);
    if (plot.width() < 40 || plot.height() < 30) return;

    double lo = lo_, hi = hi_;
    if (!fixed_) {
        lo = floor_lo_; hi = floor_hi_;
        for (const Series &s : series_)
            for (double v : s.data)
                if (std::isfinite(v)) hi = std::max(hi, v * 1.12);
        if (threshold_ > 0) hi = std::max(hi, threshold_ * 1.08);
        hi = niceCeil(hi);
    }
    if (hi <= lo) hi = lo + 1.0;
    const auto yOf = [&](double v) {
        return plot.bottom() - (v - lo) / (hi - lo) * plot.height();
    };

    p.setPen(Qt::NoPen);
    p.setBrush(QColor(0, 0, 0, 42));
    p.drawRoundedRect(plot, 8, 8);

    for (int i = 0; i <= 4; ++i) {
        const double v = lo + (hi - lo) * i / 4.0;
        const double y = yOf(v);
        p.setPen(QPen(i == 0 ? kGrid : kGridSoft, 1));
        p.drawLine(QPointF(plot.left(), y), QPointF(plot.right(), y));
        p.setPen(kLabel);
        p.drawText(QRectF(0, y - 8, 40, 16), Qt::AlignRight | Qt::AlignVCenter, fmt(v, hi));
    }

    if (threshold_ > lo && threshold_ < hi) {
        const double ty = yOf(threshold_);
        p.setPen(Qt::NoPen);
        p.setBrush(QColor(251, 73, 52, 18));
        p.drawRect(QRectF(plot.left(), plot.top(), plot.width(), ty - plot.top()));
        QPen dash(kAlarm, 1);
        dash.setStyle(Qt::DashLine);
        p.setPen(dash);
        p.drawLine(QPointF(plot.left(), ty), QPointF(plot.right(), ty));
    }

    bool any = false;
    for (const Series &s : series_) if (!s.data.isEmpty()) { any = true; break; }

    if (!any) {
        p.setPen(kLabel);
        p.drawText(plot, Qt::AlignCenter, QStringLiteral("ожидание данных…"));
    } else {
        p.setClipRect(plot);

        const double step = plot.width() / static_cast<double>(std::max(1, capacity_ - 1));
        for (const auto& s : series_) {
            const QVector<double> d = smooth_ ? smoothed(s.data) : s.data;
            const int n = static_cast<int>(d.size());
            if (n < 1) continue;

            QPolygonF pts;
            pts.reserve(n);
            for (int i = 0; i < n; ++i)
                pts << QPointF(plot.right() - (n - 1 - i) * step,
                               yOf(std::clamp(d[i], lo, hi)));

            const QColor c = s.color;
            if (n >= 2) {
                QPolygonF area = pts;
                area << QPointF(pts.last().x(), plot.bottom())
                     << QPointF(pts.first().x(), plot.bottom());
                QLinearGradient g(0, plot.top(), 0, plot.bottom());
                g.setColorAt(0, QColor(c.red(), c.green(), c.blue(), 80));
                g.setColorAt(1, QColor(c.red(), c.green(), c.blue(), 0));
                p.setPen(Qt::NoPen);
                p.setBrush(g);
                p.drawPolygon(area);
                p.setBrush(Qt::NoBrush);
                p.setPen(QPen(QColor(c.red(), c.green(), c.blue(), 70), 5)); // glow
                p.drawPolyline(pts);
                p.setPen(QPen(c, 2));
                p.drawPolyline(pts);
            }
            const QPointF last = pts.last();
            p.setPen(Qt::NoPen);
            p.setBrush(QColor(c.red(), c.green(), c.blue(), 60));
            p.drawEllipse(last, 7, 7);
            p.setBrush(c);
            p.drawEllipse(last, 3, 3);
        }
        p.setClipping(false);

        if (series_.size() > 1) {
            double x = plot.left() + 8;
            const double y = plot.top() + 10;
            for (const Series &s : series_) {
                p.setPen(Qt::NoPen);
                p.setBrush(s.color);
                p.drawRoundedRect(QRectF(x, y - 4, 8, 8), 2, 2);
                p.setPen(kLabel);
                p.drawText(QRectF(x + 12, y - 8, 70, 16),
                           Qt::AlignLeft | Qt::AlignVCenter, s.name);
                x += 90;
            }
        }
    }

    p.setPen(kLabel);
    if (!unit_.isEmpty())
        p.drawText(QRectF(plot.right() - 60, plot.top() + 2, 56, 14),
                   Qt::AlignRight | Qt::AlignVCenter, unit_);
    p.drawText(QRectF(plot.left(), plot.bottom() + 4, plot.width() / 2, 16),
               Qt::AlignLeft | Qt::AlignVCenter,
               QStringLiteral("-%1 с").arg(span_sec_, 0, 'f', 0));
    p.drawText(QRectF(plot.left() + plot.width() / 2, plot.bottom() + 4, plot.width() / 2, 16),
               Qt::AlignRight | Qt::AlignVCenter, QStringLiteral("сейчас"));
}