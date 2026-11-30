#pragma once

#include <asm_bindings/sysmon.h> // asm_get_cpu_vendor

#include "fixed_string.hpp"

namespace sysmon {

inline fixed_string<12> get_cpu_vendor() noexcept {
    fixed_string<12> res;
    const auto len = asm_get_cpu_vendor(res.data(), 12);
    res.len_ = len > 0 ? static_cast<std::size_t>(len) : 0;
    return res;
}

} // namespace sysmon
