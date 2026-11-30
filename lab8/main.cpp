/*

#include <algorithm>
#include <chrono>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <thread>

#include <sysmon/get_cpu_vendor.hpp>
#include <sysmon/get_cpu_brand.hpp>
#include <print>

#include "sysmon/get_cpu_load.hpp"
#include "sysmon/get_cpu_signature.hpp"
#include "sysmon/get_cpu_temp_c.hpp"
#include "sysmon/get_disk_activity.hpp"
#include "sysmon/get_disk_free.hpp"
#include "sysmon/get_mem_info.hpp"

*/

#include <QApplication>

#include "gui/MainWindow.hpp"

namespace {
/*
volatile std::sig_atomic_t g_stop = 0;
void on_sigint(int) { g_stop = 1; }

// ---- UTF-8 символы псевдографики (аналог «графики» int 10h в DOS) ----
const char* kFull  = "\xE2\x96\x88";  // █ заполненный блок
const char* kEmpty = "\xE2\x96\x91";  // ░ пустой блок
// Спарклайн: U+2581..U+2588 (от низкой до высокой «столбика»)
const char* kBlocks[8] = {
    "\xE2\x96\x81", "\xE2\x96\x82", "\xE2\x96\x83", "\xE2\x96\x84",
    "\xE2\x96\x85", "\xE2\x96\x86", "\xE2\x96\x87", "\xE2\x96\x88",
};

constexpr int    kBarWidth  = 28;               // ширина диаграммы, символов
constexpr size_t kHistLen   = 60;               // глубина истории
constexpr double kSectorKib = 512.0 / 1024.0;   // сектор -> КиБ

std::string bar(double pct) {
    if (pct < 0.0) pct = 0.0;
    if (pct > 100.0) pct = 100.0;
    int fill = static_cast<int>(pct / 100.0 * kBarWidth + 0.5);
    std::string s;
    for (int i = 0; i < kBarWidth; ++i) s += (i < fill) ? kFull : kEmpty;
    return s;
}

std::string sparkline(const std::vector<double>& h) {
    std::string s;
    for (double v : h) {
        if (v < 0.0) { s += ' '; continue; }           // нет данных
        int idx = static_cast<int>(v / 100.0 * 7.0 + 0.5);
        idx = std::max(0, std::min(7, idx));
        s += kBlocks[idx];
    }
    return s;
}

std::string fmt_bytes(double b) {
    static const char* u[] = {"B", "KiB", "MiB", "GiB", "TiB"};
    int i = 0;
    while (b >= 1024.0 && i < 4) { b /= 1024.0; ++i; }
    char buf[64];
    if (i == 0) std::snprintf(buf, sizeof buf, "%.0f %s", b, u[i]);
    else        std::snprintf(buf, sizeof buf, "%.1f %s", b, u[i]);
    return buf;
}

std::string fmt_kb(double kb) { return fmt_bytes(kb * 1024.0); }

std::string fmt_temp(double t) {
    if (t < 0.0) return "n/a";
    char buf[32];
    std::snprintf(buf, sizeof buf, "%.1f °C", t);
    return buf;
}

// ---- Снимок состояния системы: всё собрано ассемблерными функциями ----
struct Snapshot {
    std::string vendor, brand;
    int  family = 0, model = 0, stepping = 0;
    std::int64_t memTotalKb = 0, memAvailKb = 0;
    std::uint64_t diskFree = 0, diskTotal = 0;
    int  cpuLoad = -1;                       // %, 0..100
    double diskRdKibps = -1.0, diskWrKibps = -1.0;  // КиБ/с
    double tempC = -1.0;

    double memUsedPct() const {
        if (memTotalKb <= 0 || memAvailKb < 0) return -1.0;
        return 100.0 * (memTotalKb - memAvailKb) / memTotalKb;
    }
    double diskUsedPct() const {
        if (diskTotal <= 0 || diskFree < 0) return -1.0;
        return 100.0 * (diskTotal - diskFree) / diskTotal;
    }
};

// ---- Обёртка: класс C++ поверх функций ассемблера -------------------------
// Каждый poll() — один цикл опроса «датчиков», реализованных в sysmon.asm.
// Здесь же считаются разности (нагрузка CPU вычислена в asm, активность
// диска — здесь по секторам) и ведётся история для спарклайнов.
class SystemMonitor {
public:
    SystemMonitor(std::string diskPath, double tempLimit)
        : diskPath_(std::move(diskPath)), tempLimit_(tempLimit) {}

    void poll() {
        // 1. Тип процессора (CPUID)
        char v[64] = {0}, b[64] = {0};
        asm_get_cpu_vendor(v, sizeof v);
        asm_get_cpu_brand(b, sizeof b);
        snap_.vendor = v;
        snap_.brand  = trim(b);
        asm_get_cpu_signature(&snap_.family, &snap_.model, &snap_.stepping);

        // 2. Оперативная память (/proc/meminfo)
        asm_get_mem_info(&snap_.memTotalKb, &snap_.memAvailKb);

        // 3. Свободное место на диске (statfs)
        asm_get_disk_free(diskPath_.c_str(), &snap_.diskFree, &snap_.diskTotal);

        // 4. Нагрузка CPU (/proc/stat, разности тиков считаются в asm)
        snap_.cpuLoad = asm_get_cpu_load();

        // 5. Дисковая активность (/proc/diskstats): разность секторов/с
        unsigned long rd = 0, wr = 0;
        diskActOk_ = (asm_get_disk_activity(&rd, &wr) == 0);
        if (diskActOk_) {
            auto now = std::chrono::steady_clock::now();
            double dt = std::chrono::duration<double>(now - lastT_).count();
            if (haveDisk_ && dt > 0.0) {
                snap_.diskRdKibps = (rd >= prevRd_) ? (rd - prevRd_) * kSectorKib / dt : 0.0;
                snap_.diskWrKibps = (wr >= prevWr_) ? (wr - prevWr_) * kSectorKib / dt : 0.0;
            } else {
                snap_.diskRdKibps = snap_.diskWrKibps = 0.0;
            }
            prevRd_ = rd; prevWr_ = wr; lastT_ = now; haveDisk_ = true;
        } else {
            snap_.diskRdKibps = snap_.diskWrKibps = -1.0;
        }

        // 6. Температура CPU (/sys/class/thermal|hwmon)
        snap_.tempC = asm_get_cpu_temp_c();

        // 7. История для спарклайнов
        push(cpuHist_,  static_cast<double>(snap_.cpuLoad));
        push(memHist_,  snap_.memUsedPct());
        push(diskHist_, snap_.diskUsedPct());
    }

    const Snapshot& snap() const { return snap_; }
    const std::vector<double>& cpuHist()  const { return cpuHist_; }
    const std::vector<double>& memHist()  const { return memHist_; }
    const std::vector<double>& diskHist() const { return diskHist_; }
    bool diskActAvailable() const { return diskActOk_; }
    double tempLimit() const { return tempLimit_; }

private:
    static void push(std::vector<double>& h, double val) {
        if (h.size() >= kHistLen) h.erase(h.begin());
        h.push_back(val);
    }
    static std::string trim(const char* s) {
        std::string t(s);
        while (!t.empty() && t.back() == ' ') t.pop_back();
        return t;
    }

    std::string diskPath_;
    double tempLimit_;
    Snapshot snap_;
    std::vector<double> cpuHist_, memHist_, diskHist_;
    unsigned long prevRd_ = 0, prevWr_ = 0;
    bool haveDisk_ = false, diskActOk_ = false;
    std::chrono::steady_clock::time_point lastT_{};
};

// ---- Отрисовка кадра (аналог int 10h: консоль + ANSI-коды) -----------------
void print_bar(const char* name, double pct, const std::string& note) {
    if (pct < 0.0) {
        std::printf("%-4s \x1b[90m[данные недоступны]\x1b[0m %s\n", name, note.c_str());
        return;
    }
    const char* color =
        pct >= 85.0 ? "\x1b[1;31m" : (pct >= 60.0 ? "\x1b[33m" : "\x1b[32m");
    std::printf("%-4s %s[%s]\x1b[0m %5.1f%%  \x1b[90m%s\x1b[0m\n",
                name, color, bar(pct).c_str(), pct, note.c_str());
}

void render(const SystemMonitor& m, int intervalMs) {
    const Snapshot& s = m.snap();

    std::printf("\x1b[H");   // курсор в левый верхний угол
    std::printf("\x1b[1mЛР8, вариант 12 — мониторинг системы (asm x86-64 + C++/Linux)\x1b[0m\n");
    std::printf("CPU : %s (%s), family %d / model %d / stepping %d\x1b[K\n",
                s.vendor.c_str(), s.brand.c_str(), s.family, s.model, s.stepping);
    std::printf("\x1b[K\n");

    // Диаграмма загрузки CPU + температура
    std::string cpuNote;
    if (s.tempC < 0.0) cpuNote = "температура: n/a";
    else               cpuNote = "температура: " + fmt_temp(s.tempC);
    print_bar("CPU", static_cast<double>(s.cpuLoad), cpuNote);

    // Диаграмма памяти
    std::string memNote;
    if (s.memTotalKb > 0 && s.memAvailKb >= 0)
        memNote = fmt_kb(s.memTotalKb - s.memAvailKb) + " занято из " + fmt_kb(s.memTotalKb);
    else
        memNote = "/proc/meminfo недоступен";
    print_bar("MEM", s.memUsedPct(), memNote);

    // Диаграмма диска
    std::string diskNote;
    if (s.diskTotal > 0 && s.diskFree >= 0)
        diskNote = fmt_bytes(static_cast<double>(s.diskFree)) + " свободно из " +
                   fmt_bytes(static_cast<double>(s.diskTotal));
    else
        diskNote = "statfs недоступен";
    print_bar("DISK", s.diskUsedPct(), diskNote);

    // Дисковая активность
    if (m.diskActAvailable())
        std::printf("ACT  \x1b[90mrd %8.1f KiB/s   wr %8.1f KiB/s\x1b[0m\x1b[K\n",
                    s.diskRdKibps, s.diskWrKibps);
    else
        std::printf("ACT  \x1b[90m/proc/diskstats недоступен\x1b[0m\x1b[K\n");

    // Спарклайны (история 60 измерений)
    std::printf("hist CPU : %s\x1b[K\n", sparkline(m.cpuHist()).c_str());
    std::printf("hist MEM : %s\x1b[K\n", sparkline(m.memHist()).c_str());
    std::printf("hist DISK: %s\x1b[K\n", sparkline(m.diskHist()).c_str());

    // Предупреждение о температуре
    if (s.tempC >= m.tempLimit())
        std::printf("\x1b[1;31m!!! ПРЕДУПРЕЖДЕНИЕ: температура %.1f °C превышает безопасный "
                    "порог %.0f °C !!!\x1b[0m\x1b[K\n", s.tempC, m.tempLimit());
    else
        std::printf("\x1b[K\n");

    std::printf("\x1b[90mОбновление каждые %d мс; Ctrl+C — выход; данные: sysmon.asm "
                "(syscall, CPUID)\x1b[0m\x1b[J\n", intervalMs);
    std::fflush(stdout);
}

void usage(const char* argv0) {
    std::printf(
        "ЛР8 вариант 12: мониторинг системы (asm x86-64 + C++)\n"
        "Использование: %s [-i мс] [-n кадров] [-d путь] [-t °C]\n"
        "  -i  интервал обновления, мс (по умолчанию 1000)\n"
        "  -n  число обновлений, 0 = бесконечно (по умолчанию 0)\n"
        "  -d  диск для statfs (по умолчанию \"/\")\n"
        "  -t  порог предупреждения по температуре, °C (по умолчанию 75)\n",
        argv0);
}
*/
}  // namespace

int main(int argc, char* argv[]) {
    QApplication app{argc, argv};
    MainWindow mw;
    mw.show();
    QApplication::exec();
    /*
    int intervalMs = 1000;
    long frames = 0;
    std::string diskPath = "/";
    double tempLimit = 75.0;

    for (int i = 1; i < argc; ++i) {
        if (!std::strcmp(argv[i], "-i") && i + 1 < argc)      intervalMs = std::atoi(argv[++i]);
        else if (!std::strcmp(argv[i], "-n") && i + 1 < argc) frames = std::atol(argv[++i]);
        else if (!std::strcmp(argv[i], "-d") && i + 1 < argc) diskPath = argv[++i];
        else if (!std::strcmp(argv[i], "-t") && i + 1 < argc) tempLimit = std::atof(argv[++i]);
        else { usage(argv[0]); return 0; }
    }
    if (intervalMs < 100) intervalMs = 100;

    std::signal(SIGINT, on_sigint);

    // Шаг 1 — «ассемблерная часть»: отчёт печатает сам ассемблер,
    // каждый вывод — прямой write(1, ...) через syscall (аналог int 21h/09h).
    std::fflush(stdout);
    std::printf("Шаг 1. Отчёт, напечатанный ассемблерным кодом (asm_sysinfo_report):\n\n");
    std::fflush(stdout);
    asm_sysinfo_report(diskPath.c_str());

    // Шаг 2 — C++-интерфейс, регулярно опрашивающий функции ассемблера.
    std::printf("\nШаг 2. Живой интерфейс на C++ (данные из функций sysmon.asm):\n\n");
    std::fflush(stdout);
    std::this_thread::sleep_for(std::chrono::milliseconds(1200));

    SystemMonitor mon(diskPath, tempLimit);
    long done = 0;
    bool first = true;
    while (!g_stop) {
        mon.poll();
        if (first) { std::printf("\x1b[2J"); first = false; }  // очистка экрана
        render(mon, intervalMs);
        ++done;
        if (frames > 0 && done >= frames) break;
        std::this_thread::sleep_for(std::chrono::milliseconds(intervalMs));
    }
    if (g_stop) std::printf("\n(остановлено пользователем, кадр #%ld)\n", done);
    return 0;
    */

    /*
    std::println("{}", sysmon::get_cpu_vendor().view());
    std::println("{}", sysmon::get_cpu_brand().view());
    auto [_, f, m, s] = sysmon::get_cpu_signature();
    std::println("{}; {}; {}", f, m, s);

    if (auto r_info = sysmon::get_mem_info(); r_info.has_value()) {
        auto [total, avail] = *r_info;
        std::println("{}; {}", total, avail);
    }

    if (auto r_dinfo = sysmon::get_disk_free("."); r_dinfo.has_value()) {
        auto [free, total] = *r_dinfo;
        std::println("{}; {}", free, total);
    }

    if (auto r_load = sysmon::get_cpu_load(); r_load.has_value()) {
        std::println("{}", *r_load);
    }

    if (auto r_info = sysmon::get_disk_activity(); r_info.has_value()) {
        auto [rd, wr] = *r_info;
        std::println("{}; {}", f, s);
    }

    std::println("{}", sysmon::get_cpu_temp_c());
    */
}