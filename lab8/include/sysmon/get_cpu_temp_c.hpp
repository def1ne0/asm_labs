#pragma once
#include <optional>

#include "asm_bindings/sysmon.h"

namespace sysmon {

/*
 * ret;
 *  < 0 - err
 */
inline double get_cpu_temp_c() noexcept {
    return asm_get_cpu_temp_c();
}

} // namespace sysmon
