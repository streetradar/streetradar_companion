#include <assert.h>
#include <stdio.h>
#include <string.h>

#include "ld2451.h"

static const uint8_t EXAMPLE_FRAME[] = {
    0xF4, 0xF3, 0xF2, 0xF1, 0x11, 0x00, 0x03, 0x01,
    0x8A, 0x28, 0x00, 0x3C, 0x15,
    0x8A, 0x1E, 0x01, 0x3C, 0x0F,
    0x76, 0x5F, 0x00, 0x3C, 0x0F,
    0xF8, 0xF7, 0xF6, 0xF5,
};

static void test_example_frame(void)
{
    ld2451_parser_t parser;
    ld2451_parser_init(&parser);
    ld2451_snapshot_t snapshots[4];
    size_t count = ld2451_parser_push(&parser, EXAMPLE_FRAME,
                                      sizeof(EXAMPLE_FRAME), snapshots, 4);
    assert(count == 1);
    assert(snapshots[0].alarm);
    assert(snapshots[0].target_count == 3);
    assert(snapshots[0].targets[0].angle_deg == 10);
    assert(snapshots[0].targets[0].distance_m == 40);
    assert(snapshots[0].targets[0].direction == LD2451_APPROACHING);
    assert(snapshots[0].targets[0].speed_kmh == 60);
    assert(snapshots[0].targets[0].snr == 21);
    assert(snapshots[0].targets[1].direction == LD2451_RECEDING);
    assert(snapshots[0].targets[2].angle_deg == -10);
    assert(snapshots[0].targets[2].distance_m == 95);

    const ld2451_target_t *nearest =
        ld2451_nearest_approaching(&snapshots[0]);
    assert(nearest == &snapshots[0].targets[0]);
}

static void test_fragmented_and_noisy_stream(void)
{
    ld2451_parser_t parser;
    ld2451_parser_init(&parser);
    ld2451_snapshot_t snapshot;
    const uint8_t noise[] = {0x12, 0x34, 0xF4, 0xF3};
    assert(ld2451_parser_push(&parser, noise, sizeof(noise),
                              &snapshot, 1) == 0);
    assert(ld2451_parser_push(&parser, EXAMPLE_FRAME,
                              2, &snapshot, 1) == 0);
    assert(ld2451_parser_push(&parser, EXAMPLE_FRAME + 2,
                              sizeof(EXAMPLE_FRAME) - 2,
                              &snapshot, 1) == 1);
    assert(snapshot.target_count == 3);
}

static void test_empty_frame(void)
{
    const uint8_t frame[] = {
        0xF4, 0xF3, 0xF2, 0xF1, 0x02, 0x00, 0x00, 0x00,
        0xF8, 0xF7, 0xF6, 0xF5,
    };
    ld2451_parser_t parser;
    ld2451_parser_init(&parser);
    ld2451_snapshot_t snapshot;
    assert(ld2451_parser_push(&parser, frame, sizeof(frame),
                              &snapshot, 1) == 1);
    assert(!snapshot.alarm);
    assert(snapshot.target_count == 0);
}

static void test_bad_frame_resynchronizes(void)
{
    uint8_t stream[sizeof(EXAMPLE_FRAME) * 2];
    memcpy(stream, EXAMPLE_FRAME, sizeof(EXAMPLE_FRAME));
    stream[sizeof(EXAMPLE_FRAME) - 1] = 0;
    memcpy(stream + sizeof(EXAMPLE_FRAME), EXAMPLE_FRAME,
           sizeof(EXAMPLE_FRAME));

    ld2451_parser_t parser;
    ld2451_parser_init(&parser);
    ld2451_snapshot_t snapshot;
    assert(ld2451_parser_push(&parser, stream, sizeof(stream),
                              &snapshot, 1) == 1);
    assert(snapshot.target_count == 3);
}

static void test_json(void)
{
    ld2451_snapshot_t snapshot = {
        .alarm = true,
        .target_count = 1,
        .targets = {{
            .angle_deg = 10,
            .distance_m = 40,
            .direction = LD2451_APPROACHING,
            .speed_kmh = 60,
            .snr = 21,
        }},
    };
    char json[256];
    int length = ld2451_format_json(&snapshot, json, sizeof(json));
    const char *expected =
        "{\"t\":\"v\",\"alarm\":1,\"n\":1,\"tg\":[{\"a\":10,\"d\":40,"
        "\"dir\":0,\"v\":60,\"snr\":21}]}";
    assert(length == (int)strlen(expected));
    assert(strcmp(json, expected) == 0);

    char too_small[16];
    assert(ld2451_format_json(&snapshot, too_small, sizeof(too_small)) == -1);

    snapshot.target_count = LD2451_MAX_TARGETS;
    for (size_t i = 0; i < snapshot.target_count; ++i) {
        snapshot.targets[i] = (ld2451_target_t){
            .angle_deg = -128,
            .distance_m = 255,
            .direction = LD2451_RECEDING,
            .speed_kmh = 255,
            .snr = 255,
        };
    }
    assert(ld2451_format_json(&snapshot, json, sizeof(json)) == -1);
    /* Arduino's 512-byte value holds all eight worst-case targets. */
    char full_json[512];
    length = ld2451_format_json(&snapshot, full_json, sizeof(full_json));
    assert(length > 0 && length <= 512 - 3);
    assert(strstr(full_json, "\"n\":8") != NULL);
    assert(full_json[length - 2] == ']' && full_json[length - 1] == '}');
}

static void test_commands(void)
{
    const uint8_t expected_enable[] = {
        0xFD, 0xFC, 0xFB, 0xFA, 0x04, 0x00, 0xFF, 0x00, 0x01, 0x00,
        0x04, 0x03, 0x02, 0x01,
    };
    assert(LD2451_CMD_ENABLE_CONFIG_LEN == sizeof(expected_enable));
    assert(memcmp(LD2451_CMD_ENABLE_CONFIG, expected_enable,
                  sizeof(expected_enable)) == 0);
    assert(LD2451_CMD_SET_DETECTION[8] == 100);
    assert(LD2451_CMD_SET_DETECTION[9] == 2);
    assert(LD2451_CMD_SET_DETECTION[10] == 5);
    assert(LD2451_CMD_SET_DETECTION[11] == 2);
}

int main(void)
{
    test_example_frame();
    test_fragmented_and_noisy_stream();
    test_empty_frame();
    test_bad_frame_resynchronizes();
    test_json();
    test_commands();
    puts("LD2451 protocol tests passed");
    return 0;
}
