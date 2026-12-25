#ifndef KIT4INIT_LIBKSUD_H
#define KIT4INIT_LIBKSUD_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

const char *ksud_a146u_version(void);
const char *ksud_last_error(void);
int ksud_init(void);
int ksud_has_kernelsu(void);
int ksud_load_module_file(const char *ko_path, const char *params);
int ksud_load_module_mem(const uint8_t *buf, size_t len, const char *params);

#ifdef __cplusplus
}
#endif

#endif /* KIT4INIT_LIBKSUD_H */
