#ifndef METER_H
#define METER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Shared with iOS 0.2.0, MeterProtocol. UUIDs are written in canonical order. */
#define METER_SERVICE_UUID "93110001-e159-4609-8c47-441d97e14b31"
#define METER_NOTIFY_UUID  "93110002-e159-4609-8c47-441d97e14b31"
#define METER_WRITE_UUID   "93110003-e159-4609-8c47-441d97e14b31"

enum { METER_VERSION = 1, METER_FRAME_SIZE = 9, METER_CMD_SIZE = 3,
       METER_AUTO = 0xff, METER_UNKNOWN_BATTERY = 0xff, METER_PERIOD_MS = 500 };
enum meter_mode {
    DC_V = 1, AC_V, DC_A, AC_A, RESISTANCE, CONTINUITY, CAPACITANCE,
    DIODE, FREQUENCY, TEMPERATURE
};
enum meter_error {
    METER_OK = 0, METER_BAD_OFFSET = 0x07, METER_BAD_LENGTH = 0x0d,
    METER_BAD_VALUE = 0x13
};

typedef struct {
    uint8_t mode;
    uint8_t range;  /* METER_AUTO or a zero-based manual index */
} meter_setting;

typedef struct {
    meter_setting setting;
    uint32_t tick;
    bool subscribed;
    bool fixed;
} meter_sim;

/* All values on the wire use V, A, ohm, F, Hz or degrees Celsius. */
uint8_t meter_ranges(uint8_t mode);
const char *meter_label(uint8_t mode);
bool meter_pack(meter_setting setting, float value, bool open_circuit,
                uint8_t battery, uint8_t out[METER_FRAME_SIZE]);

/* A simulated device only. Call from a single event loop. No hardware I/O. */
void meter_init(meter_sim *device, bool fixed);
void meter_subscribe(meter_sim *device, bool enabled);
uint8_t meter_write(meter_sim *device, const uint8_t *data, size_t size);
bool meter_next(meter_sim *device, uint8_t out[METER_FRAME_SIZE]);

#endif
