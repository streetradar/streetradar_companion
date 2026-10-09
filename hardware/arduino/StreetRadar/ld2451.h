#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define LD2451_BAUD_RATE 115200
#define LD2451_MAX_TARGETS 8
#define LD2451_PARSER_CAPACITY 512
#define LD2451_MAX_SNAPSHOTS_PER_PUSH 4

typedef enum {
    LD2451_APPROACHING = 0,
    LD2451_RECEDING = 1,
} ld2451_direction_t;

typedef struct {
    int8_t angle_deg;
    uint8_t distance_m;
    ld2451_direction_t direction;
    uint8_t speed_kmh;
    uint8_t snr;
} ld2451_target_t;

typedef struct {
    bool alarm;
    size_t target_count;
    ld2451_target_t targets[LD2451_MAX_TARGETS];
} ld2451_snapshot_t;

typedef struct {
    uint8_t data[LD2451_PARSER_CAPACITY];
    size_t length;
} ld2451_parser_t;

extern const uint8_t LD2451_CMD_ENABLE_CONFIG[];
extern const size_t LD2451_CMD_ENABLE_CONFIG_LEN;
extern const uint8_t LD2451_CMD_SET_DETECTION[];
extern const size_t LD2451_CMD_SET_DETECTION_LEN;
extern const uint8_t LD2451_CMD_SET_SENSITIVITY[];
extern const size_t LD2451_CMD_SET_SENSITIVITY_LEN;
extern const uint8_t LD2451_CMD_END_CONFIG[];
extern const size_t LD2451_CMD_END_CONFIG_LEN;

void ld2451_parser_init(ld2451_parser_t *parser);

/*
 * Appends bytes and extracts every complete frame. Up to output_capacity
 * snapshots are returned; additional complete frames are consumed so the
 * parser always catches up with the UART stream.
 */
size_t ld2451_parser_push(ld2451_parser_t *parser,
                          const uint8_t *data,
                          size_t data_length,
                          ld2451_snapshot_t *output,
                          size_t output_capacity);

/* Returns the number of bytes written (excluding NUL), or -1 if too small. */
int ld2451_format_json(const ld2451_snapshot_t *snapshot,
                       char *buffer,
                       size_t buffer_length);

const ld2451_target_t *ld2451_nearest_approaching(
    const ld2451_snapshot_t *snapshot);


#ifdef __cplusplus
}
#endif
