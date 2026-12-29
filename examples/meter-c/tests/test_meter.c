#include "../meter.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static float value(const uint8_t *frame)
{
    uint32_t bits = 0;
    for (unsigned i = 0; i < 4; ++i) bits |= (uint32_t)frame[4 + i] << (8 * i);
    float v;
    memcpy(&v, &bits, sizeof v);
    return v;
}

int main(void)
{
    static const uint8_t counts[] = {0, 5, 5, 4, 4, 6, 1, 6, 1, 5, 1};
    static const uint8_t indices[] = {0, 2, 1, 2, 1, 1, 0, 3, 0, 1, 0};
    static const uint8_t first[] = {1, 1, 2, 1, 0, 0, 0x48, 0x41, 86};
    static const uint8_t open[] = {1, 6, 0, 3, 0, 0, 0, 0, 0xff};
    static const uint8_t negative[] = {1, 1, 2, 1, 0, 0, 0x48, 0xc1, 0};
    uint8_t f[METER_FRAME_SIZE], cmd[] = {1, DC_V, METER_AUTO};
    meter_sim d;
    meter_init(&d, false);
    assert(!meter_next(&d, f));
    meter_subscribe(&d, true);
    for (unsigned i = 0; i < 4; ++i) {
        assert(meter_next(&d, f) && !memcmp(f, first, sizeof f));
    }
    assert(meter_next(&d, f) && value(f) > 12.5f);
    meter_subscribe(&d, false);
    assert(!meter_next(&d, f));
    meter_subscribe(&d, true);
    assert(meter_next(&d, f) && !memcmp(f, first, sizeof f));

    meter_setting s = {DC_V, METER_AUTO};
    assert(meter_pack(s, -12.5f, false, 0, f) && !memcmp(f, negative, sizeof f));
    assert(meter_pack(s, 2, false, 100, f) && f[2] == 1 && f[3] == 1);
    assert(meter_pack(s, -601, false, 100, f) && f[2] == 4 && f[3] == 3 && !value(f));
    assert(!meter_pack(s, 0, false, 101, f));
    assert(!meter_pack(s, NAN, false, 100, f));
    assert(!meter_pack(s, INFINITY, false, 100, f));
    assert(!meter_pack(s, 0, false, 100, NULL));
    s.mode = CONTINUITY;
    assert(meter_pack(s, 0, true, 255, f) && !memcmp(f, open, sizeof f));
    s.range = 1;
    assert(!meter_pack(s, 0, false, 50, f));

    assert(meter_write(&d, NULL, 3) == METER_BAD_LENGTH);
    assert(meter_write(&d, cmd, 2) == METER_BAD_LENGTH);
    assert(meter_write(&d, cmd, 4) == METER_BAD_LENGTH);
    cmd[0] = 2;
    assert(meter_write(&d, cmd, 3) == METER_BAD_VALUE);
    cmd[0] = 1;
    unsigned valid = 0;
    for (unsigned mode = 0; mode < 256; ++mode) {
        unsigned count = mode < sizeof counts ? counts[mode] : 0;
        assert(meter_ranges((uint8_t)mode) == count);
        for (unsigned index = 0; index < 256; ++index) {
            cmd[1] = (uint8_t)mode;
            cmd[2] = (uint8_t)index;
            meter_sim old = d;
            uint8_t code = meter_write(&d, cmd, sizeof cmd);
            if (!count || (index >= count && index != METER_AUTO)) {
                assert(code == METER_BAD_VALUE);
                assert(old.setting.mode == d.setting.mode && old.setting.range == d.setting.range);
                assert(old.tick == d.tick && old.subscribed == d.subscribed);
                continue;
            }
            ++valid;
            assert(code == METER_OK && meter_next(&d, f));
            assert(f[0] == 1 && f[1] == mode && f[2] < count && f[8] == 86);
            if (index == METER_AUTO) assert(f[2] == indices[mode] && f[3] == 1);
            else assert(f[2] == index && f[3] == (index < indices[mode] ? 2 : 0));
            assert(isfinite(value(f)) && (!(f[3] & 2) || !value(f)));
        }
    }
    assert(valid == 48);
    cmd[1] = CONTINUITY;
    cmd[2] = METER_AUTO;
    assert(!meter_write(&d, cmd, 3));
    for (unsigned i = 0; i < 48; ++i) {
        assert(meter_next(&d, f));
        unsigned t = i % 24;
        if (t < 16) assert(value(f) == (t < 8 ? 12 : 47) && f[3] == 1);
        else assert(f[3] == 3 && !value(f));
    }
    meter_init(&d, true);
    meter_subscribe(&d, true);
    for (int i = 0; i < 1000; ++i) assert(meter_next(&d, f) && !memcmp(f, first, sizeof f));
    puts("PASS  BLE v1 vectors, subscriptions, OL, 65536 mode/range pairs (48 valid), fixed data");
    return 0;
}
