#ifndef DISU_PROTO_H
#define DISU_PROTO_H

#include <stdint.h>

#define DISU_MAGIC 0x44495355u
#define DISU_VERSION 1u
#define DISU_HEADER_SIZE 12u
#define DISU_MAX_PAYLOAD 65536u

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
    DISU_CTL_RESP = 0x0a
};

/* Wire header is explicitly encoded little-endian; do not cast untrusted
 * socket bytes to this structure (alignment/host-endian are not guaranteed). */
struct disu_frame_header {
    uint32_t magic;
    uint16_t version;
    uint16_t msg_type;
    uint32_t payload_len;
};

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
