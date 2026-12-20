#ifndef DISU_PROTO_H
#define DISU_PROTO_H

#include <stdint.h>

#define DISU_MAGIC 0x44495355u
#define DISU_VERSION 1u
#define DISU_HEADER_SIZE 12u
#define DISU_MAX_PAYLOAD 65536u
#define DISU_EXEC_EXT_MAGIC 0x33455458u /* little-endian bytes: XTE3 */

enum disu_msg_type {
    DISU_EXEC_REQ = 0x01,
    DISU_EXEC_ACK = 0x02,
    DISU_STDIN_DATA = 0x03,
    DISU_STDOUT_DATA = 0x04,
    DISU_STDERR_DATA = 0x05,
    DISU_WIN_RESIZE = 0x06,
    DISU_SIGNAL_FWD = 0x07,
    DISU_EXIT_STATUS = 0x08,
    DISU_CTL_REQ = 0x09,
    DISU_CTL_RESP = 0x0a,
    DISU_MODULE_DATA = 0x0b,
    DISU_MODULE_RESP = 0x0c
};

enum disu_exec_flags {
    DISU_EXEC_PTY = 1u << 0,
    DISU_EXEC_LOGIN = 1u << 1,
    DISU_EXEC_PRESERVE_ENV = 1u << 2,
    DISU_EXEC_MOUNT_NS = 1u << 3
};

/* EXEC_REQ payload:
 * u32 flags, u32 target_uid (UINT32_MAX means root),
 * u32 argc, u16 rows, u16 cols, u16 xpixel, u16 ypixel,
 * then argc repetitions of u32 byte_length + UTF-8 argv bytes (no NUL).
 * Optional XTE3 extension (required for -g or -p): u32 magic 0x33455458,
 * u32 target_gid (UINT32_MAX means default UID-matched GID), u32 envc,
 * then envc repetitions of u32 byte_length + UTF-8 NAME=VALUE bytes (no NUL).
 * envc must be zero unless DISU_EXEC_PRESERVE_ENV is set. Broker policy
 * filters the supplied environment; it is never trusted verbatim.
 * EXEC_ACK payload is u32 errno. EXIT_STATUS is u32 exit_code + u32 signal.
 * CTL_REQ/CTL_RESP carry UTF-8 JSON. All integers are little-endian.
 */
static inline uint16_t disu_get_le16(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}
static inline uint32_t disu_get_le32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static inline void disu_put_le16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8);
}
static inline void disu_put_le32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8);
    p[2] = (uint8_t)(v >> 16); p[3] = (uint8_t)(v >> 24);
}
#endif
