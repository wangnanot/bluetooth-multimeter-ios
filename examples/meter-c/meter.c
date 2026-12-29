#include "meter.h"

#include <float.h>
#include <math.h>
#include <string.h>

_Static_assert(sizeof(float) == sizeof(uint32_t) && FLT_RADIX == 2 &&
               FLT_MANT_DIG == 24 && FLT_MAX_EXP == 128,
               "BLE v1 requires IEEE 754 binary32 float");

typedef struct {
    const char *label;
    float base, amplitude;
    float limits[6];  /* wire units, trailing zeros unused */
} profile;

static const profile modes[] = {
    {0},
    {"DC V",  12.5f, 0.060f, {0.2f, 2, 20, 200, 600}},
    {"AC V",   1.0f, 0.020f, {0.2f, 2, 20, 200, 600}},
    {"DC A",  0.15f, 0.006f, {0.002f, 0.02f, 0.2f, 10}},
    {"AC A",  0.01f, 0.001f, {0.002f, 0.02f, 0.2f, 10}},
    {"R ohm", 1000,  3.0f,   {200, 2000, 20000, 200000, 2e6f, 20e6f}},
    {"CONT",  12,    0,      {200}},
    {"C F",   1e-5f, 2e-7f,  {2e-8f, 2e-7f, 2e-6f, 2e-5f, 2e-4f, 2e-3f}},
    {"DIO V", 0.65f, 0.005f, {2}},
    {"Hz",    1000,  2.0f,   {200, 2000, 20000, 200000, 2e6f}},
    {"deg C", 25.5f, 0.5f,   {1000}}
};

static const profile *lookup(uint8_t mode)
{
    return (mode >= DC_V && mode <= TEMPERATURE) ? &modes[mode] : NULL;
}

uint8_t meter_ranges(uint8_t mode)
{
    const profile *p = lookup(mode);
    uint8_t n = 0;
    if (p) while (n < 6 && p->limits[n] > 0) ++n;
    return n;
}

const char *meter_label(uint8_t mode)
{
    const profile *p = lookup(mode);
    return p ? p->label : "invalid";
}

static bool valid(meter_setting s)
{
    uint8_t count = meter_ranges(s.mode);
    return count != 0 && (s.range == METER_AUTO || s.range < count);
}

bool meter_pack(meter_setting s, float value, bool open_circuit,
                uint8_t battery, uint8_t out[METER_FRAME_SIZE])
{
    if (!out || !valid(s) || (battery > 100 && battery != METER_UNKNOWN_BATTERY))
        return false;
    if (!open_circuit && !isfinite(value)) return false;

    const profile *p = lookup(s.mode);
    bool automatic = s.range == METER_AUTO;
    uint8_t index = s.range;
    if (automatic) {
        uint8_t count = meter_ranges(s.mode);
        index = 0;
        /* 0xff is only for requests. Even OL must carry an actual index. */
        while (!open_circuit && index + 1 < count && fabsf(value) > p->limits[index])
            ++index;
    }
    bool ol = open_circuit || fabsf(value) > p->limits[index];
    if (ol) value = 0.0f;

    /* Do not cast an unaligned buffer to float* or transmit a padded struct. */
    uint32_t bits;
    memcpy(&bits, &value, sizeof bits);
    out[0] = METER_VERSION;
    out[1] = s.mode;
    out[2] = index;
    out[3] = (uint8_t)((automatic ? 1 : 0) | (ol ? 2 : 0));
    for (unsigned k = 0; k < 4; ++k) out[4 + k] = (uint8_t)(bits >> (8 * k));
    out[8] = battery;
    return true;
}

void meter_init(meter_sim *d, bool fixed)
{
    d->setting.mode = DC_V;
    d->setting.range = METER_AUTO;
    d->tick = 0;
    d->subscribed = false;
    d->fixed = fixed;
}

void meter_subscribe(meter_sim *d, bool enabled)
{
    if (enabled && !d->subscribed) d->tick = 0;
    d->subscribed = enabled;
}

uint8_t meter_write(meter_sim *d, const uint8_t *data, size_t size)
{
    if (!data || size != METER_CMD_SIZE) return METER_BAD_LENGTH;
    meter_setting target = {data[1], data[2]};
    if (data[0] != METER_VERSION || !valid(target)) return METER_BAD_VALUE;
    /* Simulation only. Never drive a relay or input selector from this example. */
    d->setting = target;
    d->tick = 0;
    return METER_OK;
}

bool meter_next(meter_sim *d, uint8_t out[METER_FRAME_SIZE])
{
    if (!d->subscribed || !valid(d->setting)) return false;
    const profile *p = lookup(d->setting.mode);
    float value = p->base;
    bool open = false;
    if (!d->fixed && d->setting.mode == CONTINUITY) {
        /* 4 s at 12 ohm, 4 s at 47 ohm, then 4 s open. */
        unsigned phase = d->tick % 24;
        if (phase >= 8) value = 47.0f;
        open = phase >= 16;
    } else if (!d->fixed && d->tick >= 4) {
        /* First four frames stable, then a repeatable 20-second triangle. */
        int i = (int)((d->tick - 3) % 40);
        int level = i <= 10 ? i : (i <= 30 ? 20 - i : i - 40);
        value += p->amplitude * (float)level / 10.0f;
    }
    if (!meter_pack(d->setting, value, open, 86, out)) return false;
    ++d->tick;
    return true;
}
