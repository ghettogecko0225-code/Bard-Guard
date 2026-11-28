// ============================================================================
// Bard Guard -- F2 runtime test.
// Hive Pulse Interactive, Step 3 FPGA design, 2026-11-20.
//
// Runs the Bard Guard core on the loaded AFI through the SDK's
// fpga_pci_peek/poke API (AppPF BAR0, the OCL AXI-Lite registers -- see
// bard_guard_regs.v for the map). For each of the three modes it resets
// the counters, runs for a fixed wall time, stops, and reads the 64-bit
// edge + guard-correction counters and the period count back.
//
// Usage: test_bard_guard [slot=0] [seconds-per-mode=10] [out.json]
// Exits 0 on success (all three modes ran and the ID register matched).
// The driver script (run_build_f2.sh) compiles this against the SDK
// headers/libs on the F2 build machine.
// ============================================================================
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <unistd.h>
#include <string.h>
#include "fpga_pci.h"
#include "fpga_mgmt.h"

#define REG_CONTROL  0x00
#define REG_STATUS   0x04
#define REG_A_LO     0x08
#define REG_A_HI     0x0C
#define REG_B_LO     0x10
#define REG_B_HI     0x14
#define REG_G_LO     0x18
#define REG_G_HI     0x1C
#define REG_PERIODS  0x20
#define REG_NBOXES   0x24
#define REG_ID       0x28

static const char *mode_name(int m) {
    switch (m) {
        case 0: return "baseline";
        case 1: return "checkerboard";
        case 2: return "guard";
        default: return "unknown";
    }
}

static uint64_t read64(pci_bar_handle_t h, uint32_t lo_addr) {
    uint32_t lo = 0, hi = 0;
    if (fpga_pci_peek(h, lo_addr, &lo)) { fprintf(stderr, "peek lo 0x%x failed\n", lo_addr); exit(1); }
    if (fpga_pci_peek(h, lo_addr + 4, &hi)) { fprintf(stderr, "peek hi 0x%x failed\n", lo_addr + 4); exit(1); }
    return ((uint64_t)hi << 32) | lo;
}

int main(int argc, char **argv) {
    int slot = (argc > 1) ? atoi(argv[1]) : 0;
    int secs = (argc > 2) ? atoi(argv[2]) : 10;
    const char *outpath = (argc > 3) ? argv[3] : "bard_guard_f2_results.json";
    pci_bar_handle_t h;
    uint32_t v;
    FILE *out;

    if (fpga_pci_init()) { fprintf(stderr, "fpga_pci_init failed\n"); return 1; }
    if (fpga_pci_attach(slot, 0 /* AppPF */, 0 /* BAR0 */, 0, &h)) {
        fprintf(stderr, "fpga_pci_attach slot %d failed\n", slot);
        return 1;
    }

    if (fpga_pci_peek(h, REG_ID, &v)) { fprintf(stderr, "peek ID failed\n"); return 1; }
    printf("ID register: 0x%08x (expect 0x42475244 \"BGRD\")\n", v);
    if (v != 0x42475244) { fprintf(stderr, "ID MISMATCH -- wrong AFI loaded?\n"); return 1; }
    if (fpga_pci_peek(h, REG_NBOXES, &v)) { fprintf(stderr, "peek NBOXES failed\n"); return 1; }
    printf("NBOXES: %u\n", v);

    out = fopen(outpath, "w");
    if (!out) { perror("fopen out"); return 1; }
    fprintf(out, "{\n  \"slot\": %d,\n  \"seconds_per_mode\": %d,\n  \"nboxes\": %u,\n  \"modes\": [\n", slot, secs, v);

    for (int m = 0; m < 3; m++) {
        uint64_t a, b, g;
        uint32_t periods;
        /* soft reset (bit 3), then run in this mode */
        if (fpga_pci_poke(h, REG_CONTROL, 0x08)) { fprintf(stderr, "poke reset failed\n"); return 1; }
        usleep(100000);
        if (fpga_pci_poke(h, REG_CONTROL, (uint32_t)((m << 1) | 1))) { fprintf(stderr, "poke run failed\n"); return 1; }
        printf("mode %d (%s): running %d s ...\n", m, mode_name(m), secs);
        fflush(stdout);
        sleep((unsigned)secs);
        if (fpga_pci_poke(h, REG_CONTROL, (uint32_t)(m << 1))) { fprintf(stderr, "poke stop failed\n"); return 1; }
        a = read64(h, REG_A_LO);
        b = read64(h, REG_B_LO);
        g = read64(h, REG_G_LO);
        if (fpga_pci_peek(h, REG_PERIODS, &periods)) { fprintf(stderr, "peek periods failed\n"); return 1; }
        printf("mode %d (%s): a_edges=%llu b_edges=%llu guard_corr=%llu periods=%u\n",
               m, mode_name(m),
               (unsigned long long)a, (unsigned long long)b,
               (unsigned long long)g, periods);
        fprintf(out, "    {\"mode\": %d, \"name\": \"%s\", \"a_edges\": %llu, \"b_edges\": %llu, \"guard_corrections\": %llu, \"periods\": %u}%s\n",
                m, mode_name(m),
                (unsigned long long)a, (unsigned long long)b,
                (unsigned long long)g, periods, (m < 2) ? "," : "");
    }
    fprintf(out, "  ]\n}\n");
    fclose(out);
    printf("results written to %s\n", outpath);

    fpga_pci_detach(h);
    return 0;
}
