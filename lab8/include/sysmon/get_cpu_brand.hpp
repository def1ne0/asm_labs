#pragma once

#include <asm_bindings/sysmon.h> // asm_get_cpu_brand

#include "fixed_string.hpp"

namespace sysmon {
inline fixed_string<48> get_cpu_brand() noexcept {
    fixed_string<48> res;
    const auto len = asm_get_cpu_brand(res.data(), 48);
    res.len_ = (len > 0) ? static_cast<std::size_t>(len) : 0;
    return res;
}

} // namespace sysmon963363336

