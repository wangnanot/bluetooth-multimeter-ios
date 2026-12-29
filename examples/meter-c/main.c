#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif
#include "console.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <time.h>
#endif

void log_frame(const uint8_t b[METER_FRAME_SIZE])
{
    uint32_t bits = 0;
    float value;
    for (unsigned i = 0; i < 4; ++i) bits |= (uint32_t)b[4 + i] << (8 * i);
    memcpy(&value, &bits, sizeof value);
    printf("TX ");
    for (int i = 0; i < METER_FRAME_SIZE; ++i) printf(" %02X", b[i]);
    printf("  | %-5s  %s[%u]  ", meter_label(b[1]), b[3] & 1 ? "AUTO" : "MAN", b[2]);
    if (b[3] & 2) puts("OL");
    else printf("%.7g\n", (double)value);
    fflush(stdout);
}

static bool parse_bytes(const char *s, uint8_t cmd[METER_CMD_SIZE])
{
    for (int i = 0; i < METER_CMD_SIZE; ++i) {
        while (*s == ' ') ++s;
        if (strspn(s, "0123456789ABCDEFabcdef") < 2) return false;
        char byte[3] = {s[0], s[1], 0};
        cmd[i] = (uint8_t)strtoul(byte, NULL, 16);
        s += 2;
    }
    while (*s == ' ') ++s;
    return !*s;
}

static int offline(bool fixed, unsigned count, const char *command)
{
    meter_sim device;
    meter_init(&device, fixed);
    puts("离线模拟  /  Offline (no Bluetooth)");
    if (command) {
        uint8_t cmd[METER_CMD_SIZE];
        if (!parse_bytes(command, cmd)) {
            fputs("请输入 3 个十六进制字节，例如 \"01 03 02\"。\n", stderr);
            return 2;
        }
        printf("RX  %02X %02X %02X\n", cmd[0], cmd[1], cmd[2]);
        uint8_t code = meter_write(&device, cmd, sizeof cmd);
        if (code) {
            fprintf(stderr, "拒绝设置  ATT 0x%02X\n", code);
            return 2;
        }
    }
    meter_subscribe(&device, true);
    for (unsigned i = 0; i < count; ++i) {
        if (i) {
#ifdef _WIN32
            Sleep(METER_PERIOD_MS);
#else
            struct timespec delay = {0, METER_PERIOD_MS * 1000000L};
            while (nanosleep(&delay, &delay) && errno == EINTR) {}
#endif
        }
        uint8_t frame[METER_FRAME_SIZE];
        if (!meter_next(&device, frame)) return 1;
        log_frame(frame);
    }
    return 0;
}

static int help(int code)
{
    puts("MeterSim  |  BLE v1\n"
         "  MeterSim --check                    检查 Windows 蓝牙外设支持\n"
         "  MeterSim --ble [--fixed] [--readonly]  启动 Windows 蓝牙广播\n"
         "  MeterSim --offline [--fixed] [--count 8] [--write \"01 03 02\"]\n"
         "  --fixed     固定读数，保持每秒 2 帧\n"
         "  --readonly  只注册读数通知，不接受设置");
    return code;
}

int main(int argc, char **argv)
{
    enum { NONE, OFFLINE, BLE, CHECK } mode = NONE;
    bool fixed = false, read_only = false, menu = false;
    unsigned count = 8;
    const char *command = NULL;
    bool has_count = false;
#ifdef _WIN32
    SetConsoleOutputCP(CP_UTF8);
    if (argc == 1) {
        menu = true;
        puts("万用表模拟器  /  MeterSim   ·   BLE v1\n"
             "仅模拟读数，请勿用于实际测量。\n\n"
             "  1   连接 iPhone，启动蓝牙广播\n"
             "  2   离线试跑 8 帧\n"
             "  3   检查本机蓝牙外设支持\n"
             "  4   连接 iPhone，固定读数\n"
             "  Q   退出\n");
        printf("输入编号再按 Enter > ");
        fflush(stdout);
        char line[32];
        if (!fgets(line, sizeof line, stdin)) return 0;
        switch (line[0]) {
        case '1': mode = BLE; break;
        case '2': mode = OFFLINE; break;
        case '3': mode = CHECK; break;
        case '4': mode = BLE; fixed = true; break;
        default: return 0;
        }
    }
#endif
    for (int i = 1; i < argc; ++i) {
        const char *arg = argv[i];
        if (!strcmp(arg, "--help") || !strcmp(arg, "-h")) return help(0);
        if (!strcmp(arg, "--fixed")) fixed = true;
        else if (!strcmp(arg, "--readonly")) read_only = true;
        else if (!strcmp(arg, "--ble") && !mode) mode = BLE;
        else if (!strcmp(arg, "--check") && !mode) mode = CHECK;
        else if (!strcmp(arg, "--offline") && !mode) mode = OFFLINE;
        else if (!strcmp(arg, "--write") && !command && i + 1 < argc) command = argv[++i];
        else if (!strcmp(arg, "--count") && !has_count && i + 1 < argc) {
            char *end;
            const char *number = argv[++i];
            if (*number < '0' || *number > '9') return help(2);
            unsigned long n = strtoul(number, &end, 10);
            if (*end || n < 1 || n > 1000000) return help(2);
            has_count = true;
            count = (unsigned)n;
        } else return help(2);
    }
    if (!mode) mode = OFFLINE;
    if ((mode != BLE && read_only) || (mode == CHECK && fixed) ||
        (mode != OFFLINE && (has_count || command))) return help(2);

    int code;
    if (mode == OFFLINE) code = offline(fixed, count, command);
#ifdef _WIN32
    else code = windows_ble(mode == CHECK, fixed, read_only);
#else
    else {
        fputs("蓝牙模式需要 Windows 10/11。可用 --offline 验证报文。\n", stderr);
        return 1;
    }
#endif
    if (menu) {
        puts("\n按 Enter 退出。");
        (void)getchar();
    }
    return code;
}
