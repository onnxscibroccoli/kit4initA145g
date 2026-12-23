#ifndef KIT4INIT_LIBKSUD_H
#define KIT4INIT_LIBKSUD_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Return static version string for this libksud.so build.
 */
const char *ksud_a146u_version(void);

/**
 * Initialize Android logging and probe whether KernelSU is already active.
 * Returns:
 *   0  -> KernelSU already loaded and responding
 *   1  -> KernelSU not yet loaded (ready for ksud_load_module_*)
 */
int ksud_init(void);

/**
 * Probe active KernelSU driver (v2 reboot/ioctl + legacy prctl).
 * Returns 1 if active, 0 if not loaded.
 */
int ksud_has_kernelsu(void);

/**
 * Read a kernelsu.ko file, resolve all SHN_UNDEF symbols against /proc/kallsyms
 * (in-process, no execve()), and call init_module(2).
 *
 * @param ko_path  Null-terminated path to kernelsu.ko
 * @param params   Null-terminated module parameters (may be NULL or "" or "allow_shell=1")
 * @return 0 on success, negative errno/error code on failure.
 */
int ksud_load_module_file(const char *ko_path, const char *params);

/**
 * Same as ksud_load_module_file(), but loads directly from a caller-owned buffer.
 */
int ksud_load_module_mem(const uint8_t *buf, size_t len, const char *params);

#ifdef __cplusplus
}
#endif

#endif /* KIT4INIT_LIBKSUD_H */
