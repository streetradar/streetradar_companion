#include "ld2451.h"

#include <stdarg.h>
#include <stdio.h>
#include <string.h>

static const uint8_t DATA_HEADER[4] = {0xF4, 0xF3, 0xF2, 0xF1};
static const uint8_t DATA_TRAILER[4] = {0xF8, 0xF7, 0xF6, 0xF5};

const uint8_t LD2451_CMD_ENABLE_CONFIG[] = {
    0xFD, 0xFC, 0xFB, 0xFA, 0x04, 0x00, 0xFF, 0x00, 0x01, 0x00,
    0x04, 0x03, 0x02, 0x01,
};
const size_t LD2451_CMD_ENABLE_CONFIG_LEN = sizeof(LD2451_CMD_ENABLE_CONFIG);

/* 100 m, both directions, 5 km/h minimum, 2 s no-target delay. */
const uint8_t LD2451_CMD_SET_DETECTION[] = {
    0xFD, 0xFC, 0xFB, 0xFA, 0x06, 0x00, 0x02, 0x00, 100, 2, 5, 2,
    0x04, 0x03, 0x02, 0x01,
};
const size_t LD2451_CMD_SET_DETECTION_LEN = sizeof(LD2451_CMD_SET_DETECTION);

/* Trigger on one detection, SNR threshold 4. */
const uint8_t LD2451_CMD_SET_SENSITIVITY[] = {
    0xFD, 0xFC, 0xFB, 0xFA, 0x06, 0x00, 0x03, 0x00, 1, 4, 0, 0,
    0x04, 0x03, 0x02, 0x01,
};
const size_t LD2451_CMD_SET_SENSITIVITY_LEN = sizeof(LD2451_CMD_SET_SENSITIVITY);

const uint8_t LD2451_CMD_END_CONFIG[] = {
    0xFD, 0xFC, 0xFB, 0xFA, 0x02, 0x00, 0xFE, 0x00,
    0x04, 0x03, 0x02, 0x01,
};
const size_t LD2451_CMD_END_CONFIG_LEN = sizeof(LD2451_CMD_END_CONFIG);

void ld2451_parser_init(ld2451_parser_t *parser)
{
    parser->length = 0;
}

static void discard_prefix(ld2451_parser_t *parser, size_t count)
{
    if (count >= parser->length) {
        parser->length = 0;
        return;
    }
    memmove(parser->data, parser->data + count, parser->length - count);
    parser->length -= count;
}

static bool parse_payload(const uint8_t *payload,
                          size_t payload_length,
                          ld2451_snapshot_t *snapshot)
{
    memset(snapshot, 0, sizeof(*snapshot));
    if (payload_length == 0) {
        return true;
    }
    if (payload_length == 2 && payload[0] == 0 && payload[1] == 0) {
        return true;
    }
    if (payload_length < 2) {
        return false;
    }

    snapshot->alarm = payload[1] == 0x01;
    size_t reported_count = payload[0];
    size_t offset = 2;
    for (size_t i = 0; i < reported_count && i < LD2451_MAX_TARGETS; ++i) {
        if (offset + 5 > payload_length) {
            break;
        }
        ld2451_target_t *target = &snapshot->targets[snapshot->target_count++];
        target->angle_deg = (int8_t)((int16_t)payload[offset] - 0x80);
        target->distance_m = payload[offset + 1];
        target->direction = payload[offset + 2] == 0
                                ? LD2451_APPROACHING
                                : LD2451_RECEDING;
        target->speed_kmh = payload[offset + 3];
        target->snr = payload[offset + 4];
        offset += 5;
    }
    return true;
}

static bool extract_one(ld2451_parser_t *parser,
                        ld2451_snapshot_t *snapshot,
                        bool *need_more)
{
    *need_more = false;
    size_t start = SIZE_MAX;
    if (parser->length >= sizeof(DATA_HEADER)) {
        for (size_t i = 0; i + sizeof(DATA_HEADER) <= parser->length; ++i) {
            if (memcmp(parser->data + i, DATA_HEADER, sizeof(DATA_HEADER)) == 0) {
                start = i;
                break;
            }
        }
    }

    if (start == SIZE_MAX) {
        size_t keep = parser->length < 3 ? parser->length : 3;
        discard_prefix(parser, parser->length - keep);
        *need_more = true;
        return false;
    }
    discard_prefix(parser, start);

    if (parser->length < 10) {
        *need_more = true;
        return false;
    }

    size_t payload_length = (size_t)parser->data[4] |
                            ((size_t)parser->data[5] << 8);
    size_t frame_length = 4 + 2 + payload_length + 4;
    if (frame_length > LD2451_PARSER_CAPACITY) {
        discard_prefix(parser, 1);
        return false;
    }
    if (parser->length < frame_length) {
        *need_more = true;
        return false;
    }
    if (memcmp(parser->data + frame_length - 4,
               DATA_TRAILER,
               sizeof(DATA_TRAILER)) != 0) {
        discard_prefix(parser, 1);
        return false;
    }

    bool valid = parse_payload(parser->data + 6, payload_length, snapshot);
    discard_prefix(parser, frame_length);
    return valid;
}

size_t ld2451_parser_push(ld2451_parser_t *parser,
                          const uint8_t *data,
                          size_t data_length,
                          ld2451_snapshot_t *output,
                          size_t output_capacity)
{
    for (size_t i = 0; i < data_length; ++i) {
        if (parser->length == LD2451_PARSER_CAPACITY) {
            discard_prefix(parser, 1);
        }
        parser->data[parser->length++] = data[i];
    }

    size_t produced = 0;
    while (true) {
        ld2451_snapshot_t snapshot;
        bool need_more = false;
        bool valid = extract_one(parser, &snapshot, &need_more);
        if (valid && produced < output_capacity) {
            output[produced++] = snapshot;
        }
        if (need_more) {
            break;
        }
    }
    return produced;
}

static bool append_json(char *buffer,
                        size_t buffer_length,
                        size_t *used,
                        const char *format,
                        ...)
{
    if (*used >= buffer_length) {
        return false;
    }
    va_list arguments;
    va_start(arguments, format);
    int written = vsnprintf(buffer + *used, buffer_length - *used,
                            format, arguments);
    va_end(arguments);
    if (written < 0 || (size_t)written >= buffer_length - *used) {
        return false;
    }
    *used += (size_t)written;
    return true;
}

int ld2451_format_json(const ld2451_snapshot_t *snapshot,
                       char *buffer,
                       size_t buffer_length)
{
    size_t used = 0;
    if (!append_json(buffer, buffer_length, &used,
                     "{\"t\":\"v\",\"alarm\":%d,\"n\":%d,\"tg\":[",
                     snapshot->alarm ? 1 : 0,
                     (int)snapshot->target_count)) {
        return -1;
    }

    for (size_t i = 0; i < snapshot->target_count; ++i) {
        const ld2451_target_t *target = &snapshot->targets[i];
        if (i > 0 && !append_json(buffer, buffer_length, &used,
                                  ",")) {
            return -1;
        }
        if (!append_json(buffer, buffer_length, &used,
                         "{\"a\":%d,\"d\":%d,\"dir\":%d,\"v\":%d,\"snr\":%d}",
                         target->angle_deg, target->distance_m,
                         target->direction, target->speed_kmh, target->snr)) {
            return -1;
        }
    }
    if (!append_json(buffer, buffer_length, &used,
                     "]}")) {
        return -1;
    }
    return (int)used;
}

const ld2451_target_t *ld2451_nearest_approaching(
    const ld2451_snapshot_t *snapshot)
{
    const ld2451_target_t *nearest = NULL;
    for (size_t i = 0; i < snapshot->target_count; ++i) {
        const ld2451_target_t *target = &snapshot->targets[i];
        if (target->direction == LD2451_APPROACHING &&
            (nearest == NULL || target->distance_m < nearest->distance_m)) {
            nearest = target;
        }
    }
    return nearest;
}
