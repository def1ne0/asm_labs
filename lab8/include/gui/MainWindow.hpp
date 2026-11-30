#pragma once

#include <QMainWindow>
#include <QElapsedTimer>
#include <cstdint>

QT_BEGIN_NAMESPACE
namespace Ui { class MainWindow; }
class QTimer;
class QLabel;
QT_END_NAMESPACE

class MainWindow : public QMainWindow {
    Q_OBJECT

public:
    explicit MainWindow(QWidget *parent = nullptr);
    ~MainWindow() override;

private:
    void tick();
    void setupCharts() const;
    void loadStaticInfo() const;
    bool refreshDiskFree() const;
    void applyTempState(double t);
    void updateSpan() const;

    void onIntervalChanged(int ms) const;
    void onWindowChanged(int pts) const;
    void onThresholdChanged(double v);
    void onPauseToggled(bool paused) const;
    void onReset();
    void onSnapshot();

    Ui::MainWindow* ui_;

    QTimer* timer_ = nullptr;
    QElapsedTimer clock_;
    qint64 last_ms_ = 0;
    qint64 last_beep_ms_ = -100000;
    quint64 ticks_ = 0;

    uint64_t prev_rd_ = 0, prev_wr_ = 0;
    bool has_prev_disk_ = false;

    bool sound_ = true;
    double threshold_ = 80.0;

    QLabel* status_time_ = nullptr;
    QLabel* status_ticks_ = nullptr;
};