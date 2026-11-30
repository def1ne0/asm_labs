#include "MainWindow.hpp"
#include "ui_mainwindow.h"
#include "live_chart/LiveChart.hpp"

#include <QApplication>
#include <QFileDialog>
#include <QLabel>
#include <QLineEdit>
#include <QSaveFile>
#include <QStyle>
#include <QTextStream>
#include <QTime>
#include <QTimer>

#include <algorithm>
#include <cmath>
#include <string>

#include "sysmon.hpp"

namespace {

constexpr double kGiB = 1024.0 * 1024.0 * 1024.0;

void repolish(QWidget* w) {
    w->style()->unpolish(w);
    w->style()->polish(w);
    w->update();
}

} // namespace

MainWindow::MainWindow(QWidget* parent)
        : QMainWindow(parent), ui_(new Ui::MainWindow) {
    ui_->setupUi(this);

    timer_ = new QTimer(this);
    connect(timer_, &QTimer::timeout, this, &MainWindow::tick);

    ui_->statusbar->addWidget(new QLabel(
        QStringLiteral("источник: sysmon.asm · CPUID + open/read/statfs"), this));
    status_ticks_ = new QLabel(QStringLiteral("тик: 0"), this);
    status_time_ = new QLabel(QStringLiteral("обновлено: —"), this);
    ui_->statusbar->addPermanentWidget(status_ticks_);
    ui_->statusbar->addPermanentWidget(status_time_);

    setupCharts();
    loadStaticInfo();

    ui_->diskPathCombo->clear();
    ui_->diskPathCombo->addItem(QStringLiteral("/"));
    const QString home = QDir::homePath();
    if (home != QLatin1String("/")) ui_->diskPathCombo->addItem(home);
    ui_->diskPathCombo->addItem(QStringLiteral("/home"));
    ui_->diskPathCombo->setCurrentText(QStringLiteral("/"));

    connect(ui_->intervalSlider, &QSlider::valueChanged, this, &MainWindow::onIntervalChanged);
    connect(ui_->windowSpin, &QSpinBox::valueChanged, this, &MainWindow::onWindowChanged);
    connect(ui_->thresholdSpin, &QDoubleSpinBox::valueChanged, this, &MainWindow::onThresholdChanged);
    connect(ui_->pauseButton, &QPushButton::toggled, this, &MainWindow::onPauseToggled);
    connect(ui_->resetButton, &QPushButton::clicked, this, &MainWindow::onReset);
    connect(ui_->snapshotButton, &QPushButton::clicked, this, &MainWindow::onSnapshot);
    connect(ui_->smoothCheck, &QCheckBox::toggled, this, [this](bool on) {
        for (LiveChart* c : {ui_->cpuChart, ui_->memChart, ui_->diskChart, ui_->tempChart})
            c->setSmoothing(on);
    });
    connect(ui_->soundCheck, &QCheckBox::toggled, this, [this](bool on) { sound_ = on; });
    connect(ui_->diskPathCombo, &QComboBox::textActivated, this,
            [this](const QString&) { auto _ = refreshDiskFree(); });
    if (auto* le = ui_->diskPathCombo->lineEdit())
        connect(le, &QLineEdit::returnPressed, this, [this] { auto _ = refreshDiskFree(); });

    sound_ = ui_->soundCheck->isChecked();
    threshold_ = ui_->thresholdSpin->value();
    onWindowChanged(ui_->windowSpin->value());
    onIntervalChanged(ui_->intervalSlider->value());
    onThresholdChanged(threshold_);

    auto _ = sysmon::get_cpu_load();
    if (const auto act = sysmon::get_disk_activity()) {
        prev_rd_ = act->rd_sectors;
        prev_wr_ = act->wr_sectors;
        has_prev_disk_ = true;
    }

    clock_.start();
    last_ms_ = clock_.elapsed();
    auto _ = refreshDiskFree();
    timer_->start();
}

MainWindow::~MainWindow() {
    delete ui_;
}

void MainWindow::setupCharts() const {
    ui_->cpuChart->addSeries(QStringLiteral("load"), QColor(0xb8, 0xbb, 0x26));
    ui_->cpuChart->setFixedRange(0, 100);
    ui_->cpuChart->setUnit(QStringLiteral("%"));

    ui_->memChart->addSeries(QStringLiteral("used"), QColor(0x83, 0xa5, 0x98));
    ui_->memChart->setFixedRange(0, 100);
    ui_->memChart->setUnit(QStringLiteral("%"));

    ui_->diskChart->addSeries(QStringLiteral("чтение"), QColor(0xfa, 0xbd, 0x2f));
    ui_->diskChart->addSeries(QStringLiteral("запись"), QColor(0xd3, 0x86, 0x9b));
    ui_->diskChart->setAutoRange(0, 64);
    ui_->diskChart->setUnit(QStringLiteral("KiB/s"));

    ui_->tempChart->addSeries(QStringLiteral("t"), QColor(0xfe, 0x80, 0x19));
    ui_->tempChart->setAutoRange(0, threshold_ + 15);
    ui_->tempChart->setThreshold(threshold_);
    ui_->tempChart->setUnit(QStringLiteral("°C"));
}

void MainWindow::loadStaticInfo() const {
    const auto vendor = sysmon::get_cpu_vendor();
    const auto brand = sysmon::get_cpu_brand();
    const auto sig = sysmon::get_cpu_signature();

    ui_->cpuBrand->setText(QString::fromLatin1(brand.c_str()));
    ui_->cpuMeta->setText(QStringLiteral("%1 · family %2 / model %3 / stepping %4 · raw 0x%5")
        .arg(QString::fromLatin1(vendor.c_str()))
        .arg(sig.family)
        .arg(sig.model)
        .arg(sig.stepping)
        .arg(sig.raw, 8, 16, QChar('0')));
}

bool MainWindow::refreshDiskFree() const {
    const auto path = ui_->diskPathCombo->currentText().toStdString();
    const auto info = sysmon::get_disk_free(path);
    if (!info || info->total_bytes == 0) {
        ui_->diskValue->setText(QStringLiteral("n/a"));
        ui_->diskDetail->setText(QStringLiteral("statfs: ошибка пути"));
        ui_->diskBar->setValue(0);
        return false;
    }

    const int used = static_cast<int>(
        100.0 *
        static_cast<double>(info->total_bytes - info->free_bytes) /
        static_cast<double>(info->total_bytes)
    );
    ui_->diskValue->setText(QStringLiteral("%1 ГиБ").arg(static_cast<double>(info->free_bytes) / kGiB, 0, 'f', 1));
    ui_->diskDetail->setText(QStringLiteral("свободно из %1 ГиБ · занято %2%")
        .arg(static_cast<double>(info->total_bytes) / kGiB, 0, 'f', 1)
        .arg(used));
    ui_->diskBar->setValue(used);
    return true;
}

void MainWindow::applyTempState(double t) {
    const auto set = [&](const char* state) {
        ui_->tempCard->setProperty("state", state);
        ui_->tempValue->setProperty("state", state);
        ui_->tempState->setProperty("state", state);
        repolish(ui_->tempCard);
        repolish(ui_->tempValue);
        repolish(ui_->tempState);
    };

    if (!std::isfinite(t) || t < 0) {
        ui_->tempValue->setText(QStringLiteral("n/a"));
        ui_->tempState->setText(QStringLiteral("ДАТЧИК НЕ НАЙДЕН"));
        ui_->tempChartValue->setText(QStringLiteral("—"));
        set("na");
        return;
    }

    ui_->tempValue->setText(QStringLiteral("%1 °C").arg(t, 0, 'f', 1));
    ui_->tempChartValue->setText(QStringLiteral("%1 °C").arg(t, 0, 'f', 1));

    if (t >= threshold_) {
        ui_->tempState->setText(QStringLiteral("КРИТИЧНО"));
        set("crit");
        const auto now = clock_.elapsed();
        if (sound_ && now - last_beep_ms_ > 5000) {
            last_beep_ms_ = now;
            QApplication::beep();
            ui_->statusbar->showMessage(
                QStringLiteral("⚠ температура %1 °C выше порога %2 °C")
                    .arg(t, 0, 'f', 1)
                    .arg(threshold_, 0, 'f', 0), 3000);
        }
    } else if (t >= threshold_ - 10) {
        ui_->tempState->setText(QStringLiteral("ВНИМАНИЕ"));
        set("warn");
    } else {
        ui_->tempState->setText(QStringLiteral("НОРМА"));
        set("ok");
    }
}

void MainWindow::tick() {
    const qint64 now = clock_.elapsed();
    const double dt = std::max(0.05, static_cast<double>(now - last_ms_) / 1000.0);
    last_ms_ = now;
    ++ticks_;
    bool ok = true;

    if (const auto load = sysmon::get_cpu_load()) {
        ui_->cpuLoadValue->setText(QStringLiteral("%1 %").arg(*load));
        ui_->cpuChartValue->setText(QStringLiteral("%1 %").arg(*load));
        ui_->cpuChart->push(*load);
    } else {
        ok = false;
    }

    if (const auto mem = sysmon::get_mem_info(); mem && mem->total_kb > 0) {
        const double used = 100.0 *
            static_cast<double>(mem->total_kb - mem->avail_kb) / static_cast<double>(mem->total_kb);
        ui_->memValue->setText(QStringLiteral("%1 %").arg(used, 0, 'f', 0));
        ui_->memDetail->setText(QStringLiteral("%1 / %2 ГиБ использовано")
            .arg(static_cast<double>(mem->total_kb - mem->avail_kb) / 1048576.0, 0, 'f', 1)
            .arg(static_cast<double>(mem->total_kb) / 1048576.0, 0, 'f', 1));
        ui_->memAvail->setText(QStringLiteral("доступно: %1 ГиБ")
            .arg(static_cast<double>(mem->avail_kb) / 1048576.0, 0, 'f', 1));
        ui_->memBar->setValue(static_cast<int>(used));
        ui_->memChartValue->setText(QStringLiteral("%1 %").arg(used, 0, 'f', 0));
        ui_->memChart->push(used);
    } else {
        ok = false;
    }

    ok = refreshDiskFree() && ok;

    if (const auto act = sysmon::get_disk_activity()) {
        if (has_prev_disk_ && act->rd_sectors >= prev_rd_ && act->wr_sectors >= prev_wr_) {
            const double r = static_cast<double>(act->rd_sectors - prev_rd_) * 512.0 / 1024.0 / dt;
            const double w = static_cast<double>(act->wr_sectors - prev_wr_) * 512.0 / 1024.0 / dt;
            ui_->diskChart->push(r, w);
            ui_->diskChartValue->setText(QStringLiteral("R %1 · W %2")
                .arg(r, 0, 'f', 1)
                .arg(w, 0, 'f', 1));
        }
        prev_rd_ = act->rd_sectors;
        prev_wr_ = act->wr_sectors;
        has_prev_disk_ = true;
    } else {
        ok = false;
    }

    const double t = sysmon::get_cpu_temp_c();
    applyTempState(t);
    if (std::isfinite(t) && t >= 0) ui_->tempChart->push(t);

    ui_->liveBadge->setProperty("mode", ok ? "live" : "error");
    ui_->liveBadge->setText(ok ? QStringLiteral("● LIVE") : QStringLiteral("● ОШИБКА"));
    repolish(ui_->liveBadge);
    status_time_->setText(QStringLiteral("обновлено: %1")
        .arg(QTime::currentTime().toString(QStringLiteral("HH:mm:ss"))));
    status_ticks_->setText(QStringLiteral("тик: %1").arg(ticks_));
}

void MainWindow::updateSpan() const {
    const double s = ui_->intervalSlider->value() * ui_->windowSpin->value() / 1000.0;
    for (LiveChart* c : {ui_->cpuChart, ui_->memChart, ui_->diskChart, ui_->tempChart})
        c->setTimeSpan(s);
}

void MainWindow::onIntervalChanged(int ms) const {
    timer_->setInterval(ms);
    ui_->intervalValue->setText(QStringLiteral("%1 мс").arg(ms));
    updateSpan();
}

void MainWindow::onWindowChanged(int pts) const {
    for (LiveChart* c : {ui_->cpuChart, ui_->memChart, ui_->diskChart, ui_->tempChart})
        c->setCapacity(pts);
    updateSpan();
}

void MainWindow::onThresholdChanged(double v) {
    threshold_ = v;
    ui_->tempChart->setThreshold(v);
    ui_->tempChart->setAutoRange(0, v + 15);
    ui_->tempThresholdNote->setText(QStringLiteral("порог тревоги: %1 °C").arg(v, 0, 'f', 0));
}

void MainWindow::onPauseToggled(bool paused) const {
    if (paused) {
        timer_->stop();
        ui_->pauseButton->setText(QStringLiteral("Продолжить"));
        ui_->liveBadge->setProperty("mode", "pause");
        ui_->liveBadge->setText(QStringLiteral("● ПАУЗА"));
    } else {
        timer_->start();
        ui_->pauseButton->setText(QStringLiteral("Пауза"));
        ui_->liveBadge->setProperty("mode", "live");
        ui_->liveBadge->setText(QStringLiteral("● LIVE"));
    }
    repolish(ui_->liveBadge);
}

void MainWindow::onReset() {
    for (auto* c : {ui_->cpuChart, ui_->memChart, ui_->diskChart, ui_->tempChart})
        c->clearData();
    (void)sysmon::get_cpu_load();
    if (const auto act = sysmon::get_disk_activity()) {
        prev_rd_ = act->rd_sectors;
        prev_wr_ = act->wr_sectors;
        has_prev_disk_ = true;
    }
    last_ms_ = clock_.elapsed();
    ui_->statusbar->showMessage(QStringLiteral("графики сброшены, база перечитана"), 2000);
}

void MainWindow::onSnapshot() {
    const QString fn = QFileDialog::getSaveFileName(this,
        QStringLiteral("Сохранить снимок"), QStringLiteral("sysmon_snapshot.txt"),
        QStringLiteral("Текст (*.txt)"));
    if (fn.isEmpty()) return;

    QSaveFile f(fn);
    if (!f.open(QIODevice::WriteOnly | QIODevice::Text)) {
        ui_->statusbar->showMessage(QStringLiteral("не удалось открыть файл: %1").arg(fn), 4000);
        return;
    }

    QTextStream ts(&f);
    ts << "SYSMON snapshot " << QDateTime::currentDateTime().toString(Qt::ISODate) << "\n\n"
       << "CPU: " << ui_->cpuBrand->text() << "\n" << ui_->cpuMeta->text() << "\n"
       << "CPU load: " << ui_->cpuLoadValue->text() << "\n"
       << "MEM: " << ui_->memValue->text() << " | " << ui_->memDetail->text()
       << " | " << ui_->memAvail->text() << "\n"
       << "DISK [" << ui_->diskPathCombo->currentText() << "]: " << ui_->diskValue->text()
       << " | " << ui_->diskDetail->text() << "\n"
       << "DISK IO: " << ui_->diskChartValue->text() << " KiB/s\n"
       << "TEMP: " << ui_->tempValue->text() << " (" << ui_->tempState->text() << ")\n";

    if (!f.commit()) {
        ui_->statusbar->showMessage(QStringLiteral("ошибка записи снимка"), 4000);
        return;
    }
    ui_->statusbar->showMessage(QStringLiteral("снимок сохранён: %1").arg(fn), 4000);
}