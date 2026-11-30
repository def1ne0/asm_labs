#pragma once

#include <asm_bindings/sysmon.h> // asm_get_cpu_signature

namespace sysmon {

struct cpu_signature {
    std::uint32_t raw;
    int family;
    int model;
    int stepping;
};

inline cpu_signature get_cpu_signature() noexcept {
    int family, model, stepping;
    const auto raw = static_cast<std::uint32_t>(
        asm_get_cpu_signature(&family, &model, &stepping)
    );
    return {
        .raw = raw,
        .family = family,
        .model = model,
        .stepping = stepping
    };
}

} // namespace sysmon
