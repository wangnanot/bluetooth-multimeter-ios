#ifndef METER_CONSOLE_H
#define METER_CONSOLE_H

#include "meter.h"

void log_frame(const uint8_t frame[METER_FRAME_SIZE]);
#ifdef _WIN32
int windows_ble(bool check_only, bool fixed, bool read_only);
#endif
#endif
