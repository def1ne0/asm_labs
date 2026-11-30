#pragma once

#ifdef __cplusplus
#   include <cstdint>
#   define EXTERN_C_BEGIN extern "C" {
#   define EXTERN_C_END }
#   define NOEXCEPT noexcept
#   define RESTRICT __restrict
#else // ifdef __cplusplus
#   include <stdint.h>
#   define EXTERN_C_BEGIN
#   define EXTERN_C_END
#   define RESTRICT restrict
#   if defined(__GNUC__) || defined(__clang__)
#       define NOEXCEPT __attribute__((nothrow))
#   else // if defined(__GNUC__) || defined(__clang__)
#       define NOEXCEPT
#   endif // if defined(__GNUC__) || defined(__clang__)
#endif // ifdef __cplusplus

#if defined(__GNUC__) || defined(__clang__)
#   define NONNULL(...)   __attribute__((nonnull(__VA_ARGS__)))
#else // if defined(__GNUC__) || defined(__clang__)
#   define NONNULL(...)
#endif // if defined(__GNUC__) || defined(__clang__)

EXTERN_C_BEGIN

/*
 * contracts:
 *  not thread safe
 */
int asm_get_cpu_vendor(char* buf, int size) NOEXCEPT;

int asm_get_cpu_brand(char* buf, int size) NOEXCEPT;

/*
 * contracts:
 *  all pointers are valid
 *  no overlapping
 */
NONNULL(1, 2, 3)
int asm_get_cpu_signature(
    int* RESTRICT family,
    int* RESTRICT model,
    int* RESTRICT stepping
) NOEXCEPT;

/*
 * contracts:
 *  not thread-safe
 *  all pointers are valid
 *  no overlapping
 */
NONNULL(1, 2)
int asm_get_mem_info(int64_t* RESTRICT total_kb, int64_t* RESTRICT avail_kb) NOEXCEPT;

/*
 * contracts:
 *  not thread-safe
 *  all pointers are valid
 *  no overlapping
 */
NONNULL(1, 2, 3)
int asm_get_disk_free(
    const char* RESTRICT path,
    uint64_t* RESTRICT free_bytes,
    uint64_t* RESTRICT total_bytes
) NOEXCEPT;

/*
 * contracts:
 *  not thread-safe
 * info:
 *  first call: 0
 *  0..100%, <0 - err
 */
int asm_get_cpu_load() NOEXCEPT;

/*
 * contracts:
 *  not thread-safe
 *  all pointers are valid
 *  no overlapping
 * ret:
 *  0 - success
 *  -1 - err, args not changed
 */
NONNULL(1, 2)
int asm_get_disk_activity(
    uint64_t* RESTRICT rd_sectors,
    uint64_t* RESTRICT wr_sectors
) NOEXCEPT;

/*
 * contracts:
 *  not thread-safe
 * ret:
 *  < 0 - err
 */
double asm_get_cpu_temp_c() NOEXCEPT;

EXTERN_C_END

