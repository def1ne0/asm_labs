#include <QApplication>
#include <QStyleFactory>

#include "include/gui/MainWindow.hpp"

int main(int argc, char* argv[]) {
    QApplication app{argc, argv};
    MainWindow mw;
    mw.show();
    QApplication::exec();
}