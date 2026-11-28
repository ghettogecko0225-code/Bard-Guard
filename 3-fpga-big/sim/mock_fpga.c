/* LOCAL TEST ONLY -- fake F2 card for exercising bg_tool + run_tests.sh +
 * summarize.py on a machine without an FPGA. Implements the 4 SDK calls
 * bg_tool uses with a tiny register model (counters follow wall time at
 * 250 MHz, sensors return made-up but consistent statistics). */
#include <stdint.h>
#include <string.h>
#include <sys/time.h>
#include "fpga_pci.h"

static uint32_t R[1024];
static int running; static double t_run0, t_frozen;
static double now(void) { struct timeval t; gettimeofday(&t, 0); return t.tv_sec + t.tv_usec / 1e6; }
static int pc4(unsigned g) { int n = 0; for (int i = 0; i < 4; i++) n += (g >> i) & 1; return n; }

int fpga_pci_init(void) { return 0; }
int fpga_pci_attach(int slot_id, int pf_id, int bar_id, uint32_t flags, pci_bar_handle_t *handle) {
    (void)slot_id; (void)pf_id; (void)bar_id; (void)flags; *handle = 1;
    R[0x24/4] = 64; R[0x28/4] = 0x42475244; R[0x2C/4] = 0x00040001; R[0x70/4] = 4;
    R[0x34/4] = 2; R[0x38/4] = 2; R[0x3C/4] = 15; R[0x40/4] = 1; return 0;
}
int fpga_pci_poke(pci_bar_handle_t h, uint64_t a, uint32_t v) {
    (void)h;
    if (a == 0) {
        if (v & 8) { running = 0; t_frozen = 0; t_run0 = 0; R[0] = (v & 6); return 0; }
        if ((v & 1) && !running) { running = 1; t_run0 = now() - t_frozen; }
        if (!(v & 1) && running) { running = 0; t_frozen = now() - t_run0; }
        R[0] = v & 7; return 0;
    }
    if (a < 4096 && a != 0x24 && a != 0x28 && a != 0x2C) R[a/4] = v;
    return 0;
}
int fpga_pci_peek(pci_bar_handle_t h, uint64_t a, uint32_t *v) {
    (void)h;
    double el = running ? now() - t_run0 : t_frozen;
    uint64_t cyc = (uint64_t)(el * 250e6);
    uint64_t div = 1u << (R[0x30/4] & 3);
    uint64_t per = cyc / (256 * div);
    uint64_t on = (uint64_t)R[0x24/4] * pc4(R[0x3C/4] & 15) / 4;
    uint64_t A = per ? (per - 1) * on : 0;
    uint64_t G = (((R[0] >> 1) & 3) == 2 && R[0x34/4]) ? A / 2 : 0;
    uint64_t q;
    switch (a) {
        case 0x08: q = A; *v = (uint32_t)q; return 0;
        case 0x0C: q = A; *v = (uint32_t)(q >> 32); return 0;
        case 0x10: q = A; *v = (uint32_t)q; return 0;
        case 0x14: q = A; *v = (uint32_t)(q >> 32); return 0;
        case 0x18: *v = (uint32_t)G; return 0;
        case 0x1C: *v = (uint32_t)(G >> 32); return 0;
        case 0x20: *v = (uint32_t)per; return 0;
        case 0x60: *v = (uint32_t)cyc; return 0;
        case 0x64: *v = (uint32_t)(cyc >> 32); return 0;
        case 0x04: *v = (R[0] & 1) | ((R[0x44/4] & 1) << 1); return 0;
    }
    if (a >= 0x800) {
        int s = (int)((a - 0x800) / 0x200), w = (int)((a & 0xFF) / 4);
        int crs = (R[0x48/4] >> (4 * s)) & 15;
        uint32_t m = (uint32_t)(380 - crs * 30);          /* reading falls with coarse */
        uint64_t cnt = 1000000;
        switch (w) {
            case 0: *v = m - 3; return 0;
            case 1: *v = m + 3; return 0;
            case 2: *v = (uint32_t)(cnt * m); return 0;
            case 3: *v = (uint32_t)((cnt * m) >> 32); return 0;
            case 4: *v = (uint32_t)cnt; return 0;
            case 6: *v = 5; return 0;
            default: *v = 0; return 0;
        }
    }
    *v = (a < 4096) ? R[a/4] : 0;
    return 0;
}
int fpga_pci_detach(pci_bar_handle_t h) { (void)h; return 0; }
