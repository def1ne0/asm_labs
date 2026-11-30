cmake_minimum_required(VERSION 4.3)
project(lab8 LANGUAGES CXX ASM_NASM)

set(CMAKE_CXX_STANDARD 26)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(CMAKE_ASM_NASM_OBJECT_FORMAT elf64)
set(CMAKE_ASM_NASM_FLAGS "${CMAKE_ASM_NASM_FLAGS} -g -F dwarf")

set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)
set(CMAKE_AUTOUIC ON)

find_package(Qt6 COMPONENTS
        Core
        Gui
        Widgets
        Charts
        REQUIRED
)

add_library(sysmon_asm OBJECT src/asm/sysmon.asm)

add_executable(${PROJECT_NAME}
        main.cpp
        $<TARGET_OBJECTS:sysmon_asm>
)

target_sources(${PROJECT_NAME} PRIVATE
        include/gui/MainWindow.cpp
        include/gui/mainwindow.ui
        include/gui/live_chart/LiveChart.cpp
)

target_include_directories(${PROJECT_NAME} PRIVATE include)

target_compile_options(${PROJECT_NAME} PRIVATE
        $<$<COMPILE_LANGUAGE:CXX>:-O0 -Wall -Wextra -Wpedantic -fsanitize=address,leak,undefined>
)

target_link_options(${PROJECT_NAME} PRIVATE
        $<$<COMPILE_LANGUAGE:CXX>:-O0 -Wall -Wextra -Wpedantic -fsanitize=address,leak,undefined>
)

target_link_libraries(${PROJECT_NAME} PUBLIC
        Qt6::Core
        Qt6::Gui
        Qt6::Widgets
        Qt6::Charts
)