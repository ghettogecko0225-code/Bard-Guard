// ============================================================================
// Bard Guard step 4 -- F2 register tool (big test).
// Hive Pulse Interactive, 2026-11-28. Talks to the loaded AFI through the
// SDK's fpga_pci_peek/poke (AppPF BAR0 = the OCL AXI-Lite registers, map in
// rtl/bg_regs.v). Grown from step3/test_bard_guard.c.
//
// Commands (slot is always 0):
//   bg_tool info
//       ID / VERSION / NBOXES / NSENS / STATUS as JSON on stdout.
//   bg_tool calibrate <out.json>
//       Boxes off. For every sensor: try coarse delay 0..15, pick the one
//       whose average rising-edge reading is nearest the middle of the line
//       (NTAPS/2). Then a 2 s idle window per sensor: "big dip" threshold
//       = the lowest idle reading minus 1 (anything below it is a deeper dip
//       than the idle chip ever showed). Writes the whole sweep as JSON.
//   bg_tool window <label> <mode> <speed> <drift> <guard> <groups> <legacy>
//                  <seconds> <slot_seconds> <out.jsonl>
//       mode: 0 baseline, 1 checkerboard, 2 guard, -1 = boxes off (run=0).
//       Soft reset, set the knobs, clear the card's power meter, start.
//       Every slot_seconds: freeze sensors, read all sensor statistics and
//       the hardware counters, read the card's power meter
//       (fpga-describe-local-image -S 0 -C: the -M metrics, then clear, so
//       each reading's Average/Max cover that slot), check the counters,
//       append one JSON line, clear + restart the sensors.
//   bg_tool peek <addr> | poke <addr> <value>
// Units: sensor readings are RELATIVE delay-line taps (not volts). Power
// meter numbers are the card's own Vccint meter (whole watts) -- a meter
// reading, not an estimate. Exit code != 0 = hard failure (fail loud).
// ============================================================================
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>
#include <time.h>
#include <sys/time.h>
#include "fpga_pci.h"
#include "fpga_mgmt.h"

#define REG_CONTROL   0x000
#define REG_STATUS    0x004
#define REG_A_LO      0x008
#define REG_B_LO      0x010
#define REG_G_LO      0x018
#define REG_PERIODS   0x020
#define REG_NBOXES    0x024
#define REG_ID        0x028
#define REG_VERSION   0x02C
#define REG_SPEED     0x030
#define REG_DRIFT     0x034
#define REG_GUARD     0x038
#define REG_GROUPS    0x03C
#define REG_BGMODE    0x040
#define REG_SENS_CTRL 0x044
#define REG_SENS_CRS  0x048
#define REG_SENS_THR0 0x050
#define REG_CYC_LO    0x060
#define REG_NSENS     0x070
#define SENS_BASE(s, p) (0x800u + (uint32_t)(s) * 0x200u + (uint32_t)(p) * 0x100u)

#define NSENS  4
#define NTAPS  384          /* 48 CARRY8 x 8, see rtl/bg_tdc.v */
#define NBINS  16
#define BOXES_PER_PERIOD_CLOCKS 256

static pci_bar_handle_t H;
static int g_slot = 0;

static void die(const char *m) { fprintf(stderr, "bg_tool FATAL: %s\n", m); exit(2); }

static uint32_t rd(uint32_t a) {
    uint32_t v = 0;
    if (fpga_pci_peek(H, a, &v)) { fprintf(stderr, "peek 0x%x failed\n", a); exit(2); }
    return v;
}
static void wr(uint32_t a, uint32_t v) {
    if (fpga_pci_poke(H, a, v)) { fprintf(stderr, "poke 0x%x failed\n", a); exit(2); }
}
static uint64_t rd64(uint32_t a) { uint64_t lo = rd(a), hi = rd(a + 4); return (hi << 32) | lo; }

static double now_s(void) { struct timeval t; gettimeofday(&t, NULL); return t.tv_sec + t.tv_usec / 1e6; }
static void sleep_s(double s) { if (s > 0) usleep((useconds_t)(s * 1e6)); }

static void open_card(void) {
    if (fpga_pci_init()) die("fpga_pci_init failed");
    if (fpga_pci_attach(g_slot, FPGA_APP_PF, APP_PF_BAR0, 0, &H)) die("fpga_pci_attach failed");
    uint32_t id = rd(REG_ID);
    if (id != 0x42475244u) { fprintf(stderr, "ID 0x%08x != 0x42475244 (BGRD) -- wrong AFI?\n", id); exit(2); }
    if (rd(REG_VERSION) != 0x00040001u) die("VERSION is not 0x00040001 -- not the step 4 design");
}

/* ---- sensor statistics ---- */
typedef struct {
    uint32_t min, max;
    uint64_t sum, cnt, below, hist[NBINS];
} pstat_t;

static void read_pstat(int s, int p, pstat_t *o) {
    uint32_t b = SENS_BASE(s, p);
    o->min = rd(b + 0); o->max = rd(b + 4);
    o->sum = rd64(b + 8); o->cnt = rd64(b + 16); o->below = rd64(b + 24);
    for (int i = 0; i < NBINS; i++) o->hist[i] = rd64(b + 32 + 8 * i);
}
static double pmean(const pstat_t *p) { return p->cnt ? (double)p->sum / (double)p->cnt : -1.0; }

static void sens_clear_start(void) { wr(REG_SENS_CTRL, 0x2); wr(REG_SENS_CTRL, 0x1); }
static void sens_stop(void) { wr(REG_SENS_CTRL, 0x0); usleep(10); }

static void json_pstat(FILE *f, const pstat_t *p) {
    fprintf(f, "{\"min\":%u,\"max\":%u,\"sum\":%llu,\"count\":%llu,\"mean\":%.4f,\"below_thr\":%llu,\"hist\":[",
            p->min, p->max, (unsigned long long)p->sum, (unsigned long long)p->cnt, pmean(p),
            (unsigned long long)p->below);
    for (int i = 0; i < NBINS; i++) fprintf(f, "%s%llu", i ? "," : "", (unsigned long long)p->hist[i]);
    fprintf(f, "]}");
}

static void json_str(FILE *f, const char *s) {
    fputc('"', f);
    for (; *s; s++) {
        unsigned char c = (unsigned char)*s;
        if (c == '"' || c == '\\') { fputc('\\', f); fputc(c, f); }
        else if (c == '\n') fputs("\\n", f);
        else if (c == '\t') fputs("\\t", f);
        else if (c < 0x20) fprintf(f, "\\u%04x", c);
        else fputc(c, f);
    }
    fputc('"', f);
}

/* card power meter: full text of fpga-describe-local-image -S 0 -C */
static void meter(char *buf, size_t n) {
    char cmd[128];
    snprintf(cmd, sizeof cmd, "fpga-describe-local-image -S %d -C 2>&1", g_slot);
    FILE *p = popen(cmd, "r");
    size_t k = 0;
    buf[0] = 0;
    if (!p) { snprintf(buf, n, "popen failed"); return; }
    while (k + 1 < n) {
        size_t r = fread(buf + k, 1, n - 1 - k, p);
        if (r == 0) break;
        k += r;
    }
    buf[k] = 0;
    pclose(p);
}

static void cmd_info(void) {
    printf("{\"id\":\"0x%08x\",\"version\":\"0x%08x\",\"nboxes\":%u,\"nsens\":%u,\"status\":\"0x%08x\","
           "\"speed\":%u,\"drift\":%u,\"guard\":%u,\"groups\":%u,\"bgmode\":%u,\"coarse\":\"0x%04x\"}\n",
           rd(REG_ID), rd(REG_VERSION), rd(REG_NBOXES), rd(REG_NSENS), rd(REG_STATUS),
           rd(REG_SPEED), rd(REG_DRIFT), rd(REG_GUARD), rd(REG_GROUPS), rd(REG_BGMODE), rd(REG_SENS_CRS));
}

static int cmd_calibrate(const char *outpath) {
    FILE *f = fopen(outpath, "w");
    if (!f) die("cannot open calibration output");
    double mean_r[16][NSENS], mean_f[16][NSENS];
    pstat_t ps;
    wr(REG_CONTROL, 0x08);                 /* soft reset, boxes off */
    usleep(1000);
    wr(REG_CONTROL, 0x00);
    for (int c = 0; c < 16; c++) {
        uint32_t crs = (uint32_t)(c | (c << 4) | (c << 8) | (c << 12));
        wr(REG_SENS_CRS, crs);
        usleep(1000);
        sens_clear_start();
        usleep(20000);                      /* 20 ms = 5 million samples */
        sens_stop();
        for (int s = 0; s < NSENS; s++) {
            read_pstat(s, 1, &ps); mean_r[c][s] = pmean(&ps);
            read_pstat(s, 0, &ps); mean_f[c][s] = pmean(&ps);
        }
    }
    int best[NSENS];
    uint32_t crs = 0;
    int ok = 1;
    for (int s = 0; s < NSENS; s++) {
        double bd = 1e9;
        best[s] = 8;
        for (int c = 0; c < 16; c++) {
            double d = mean_r[c][s] - NTAPS / 2.0;
            if (d < 0) d = -d;
            if (d < bd) { bd = d; best[s] = c; }
        }
        /* usable only if the chosen point is off the rails */
        if (mean_r[best[s]][s] < 8 || mean_r[best[s]][s] > NTAPS - 8) ok = 0;
        crs |= (uint32_t)best[s] << (4 * s);
    }
    wr(REG_SENS_CRS, crs);
    usleep(1000);
    /* idle window for the big-dip threshold */
    for (int s = 0; s < NSENS; s++) wr(REG_SENS_THR0 + 4 * s, 0);
    sens_clear_start();
    sleep(2);
    sens_stop();
    uint32_t thr[NSENS];
    pstat_t idle[NSENS][2];
    for (int s = 0; s < NSENS; s++) {
        read_pstat(s, 1, &idle[s][1]);
        read_pstat(s, 0, &idle[s][0]);
        thr[s] = idle[s][1].min > 0 ? idle[s][1].min - 1 : 0;
        wr(REG_SENS_THR0 + 4 * s, thr[s]);
    }
    fprintf(f, "{\"ntaps\":%d,\"target\":%d,\"calibration_ok\":%s,\"sweep\":[", NTAPS, NTAPS / 2, ok ? "true" : "false");
    for (int c = 0; c < 16; c++) {
        fprintf(f, "%s{\"coarse\":%d,\"rising_mean\":[", c ? "," : "", c);
        for (int s = 0; s < NSENS; s++) fprintf(f, "%s%.3f", s ? "," : "", mean_r[c][s]);
        fprintf(f, "],\"falling_mean\":[");
        for (int s = 0; s < NSENS; s++) fprintf(f, "%s%.3f", s ? "," : "", mean_f[c][s]);
        fprintf(f, "]}");
    }
    fprintf(f, "],\"chosen_coarse\":[%d,%d,%d,%d],\"coarse_reg\":\"0x%04x\",\"threshold\":[%u,%u,%u,%u],\"idle\":[",
            best[0], best[1], best[2], best[3], crs, thr[0], thr[1], thr[2], thr[3]);
    for (int s = 0; s < NSENS; s++) {
        fprintf(f, "%s{\"sensor\":%d,\"rising\":", s ? "," : "", s);
        json_pstat(f, &idle[s][1]);
        fprintf(f, ",\"falling\":");
        json_pstat(f, &idle[s][0]);
        fprintf(f, "}");
    }
    fprintf(f, "]}\n");
    fclose(f);
    printf("calibration %s: coarse %d %d %d %d, thresholds %u %u %u %u\n", ok ? "OK" : "NOT OK (sensor stuck at an end)",
           best[0], best[1], best[2], best[3], thr[0], thr[1], thr[2], thr[3]);
    return 0;
}

static int popcount4(unsigned g) { int n = 0; for (int i = 0; i < 4; i++) n += (g >> i) & 1; return n; }

static int cmd_window(int argc, char **argv) {
    if (argc != 12) die("window needs: label mode speed drift guard groups legacy seconds slot_seconds out.jsonl");
    const char *label = argv[2];
    int mode = atoi(argv[3]), speed = atoi(argv[4]), drift = atoi(argv[5]);
    int guard = atoi(argv[6]), groups = atoi(argv[7]), legacy = atoi(argv[8]);
    double secs = atof(argv[9]), slot = atof(argv[10]);
    const char *outpath = argv[11];
    if (mode < -1 || mode > 2 || speed < 0 || speed > 3 || drift < 0 || drift > 2 ||
        guard < 0 || guard > 7 || groups < 0 || groups > 15 || secs <= 0 || slot <= 0)
        die("window: argument out of range");
    FILE *f = fopen(outpath, "a");
    if (!f) die("cannot open window output");
    uint32_t nboxes = rd(REG_NBOXES);
    int run = (mode >= 0);
    int m = run ? mode : 0;
    uint64_t boxes_on = run ? (uint64_t)nboxes * (uint64_t)popcount4((unsigned)groups) / 4u : 0;
    static char mt[16384];
    int fails = 0;

    wr(REG_CONTROL, 0x08 | (uint32_t)(m << 1));     /* soft reset (run -> 0) */
    usleep(1000);
    wr(REG_SPEED, (uint32_t)speed); wr(REG_DRIFT, (uint32_t)drift); wr(REG_GUARD, (uint32_t)guard);
    wr(REG_GROUPS, (uint32_t)groups); wr(REG_BGMODE, (uint32_t)legacy);
    if (rd(REG_SPEED) != (uint32_t)speed || rd(REG_DRIFT) != (uint32_t)drift || rd(REG_GUARD) != (uint32_t)guard ||
        rd(REG_GROUPS) != (uint32_t)groups || rd(REG_BGMODE) != (uint32_t)legacy)
        die("knob registers did not read back");
    meter(mt, sizeof mt);                              /* clears the meter's average/max */
    wr(REG_CONTROL, (uint32_t)(m << 1) | (uint32_t)run);
    sens_clear_start();
    double t0 = now_s(), tslot = t0;
    int n = 0;
    uint64_t pa = 0, pb = 0, pg = 0, pc = 0; uint32_t pp = 0;
    while (1) {
        double next = tslot + slot;
        if (next > t0 + secs + 1e-6) next = t0 + secs;
        sleep_s(next - now_s());
        sens_stop();
        double t = now_s();
        int last = (t >= t0 + secs - 0.05);
        if (last) wr(REG_CONTROL, (uint32_t)(m << 1));  /* stop boxes at the end */
        pstat_t st[NSENS][2];
        for (int s = 0; s < NSENS; s++) { read_pstat(s, 0, &st[s][0]); read_pstat(s, 1, &st[s][1]); }
        /* boxes may still be running while we read: bracket the counters
         * between two period reads so the checks allow for the read time */
        uint32_t per0 = rd(REG_PERIODS);
        uint64_t a = rd64(REG_A_LO), b = rd64(REG_B_LO), g = rd64(REG_G_LO), cyc = rd64(REG_CYC_LO);
        uint32_t per = rd(REG_PERIODS), status = rd(REG_STATUS);
        meter(mt, sizeof mt);
        if (!last) sens_clear_start();

        /* hardware counter checks (cumulative since the window's reset) */
        const char *chk = "ok";
        uint64_t div = 1u << speed;
        uint64_t per_exp = cyc / (BOXES_PER_PERIOD_CLOCKS * div);
        if (!run) {
            if (a || b || g || per || cyc) chk = "FAIL: counters moved with boxes off";
        } else {
            uint64_t lo = per0 > 1 ? (uint64_t)(per0 - 1) * boxes_on : 0, hi = (uint64_t)per * boxes_on;
            if ((uint64_t)per0 > per_exp + 2 || (uint64_t)per + 2 < per_exp) chk = "FAIL: periods vs run cycles";
            else if (per > 2 && (a < (lo > boxes_on ? lo - boxes_on : 0) || a > hi + boxes_on)) chk = "FAIL: A edges vs periods x boxes on";
            else if (per > 2 && (b < (lo > boxes_on ? lo - boxes_on : 0) || b > hi + boxes_on)) chk = "FAIL: B edges vs periods x boxes on";
            else if (mode != 2 && g != 0) chk = "FAIL: guard corrections outside guard mode";
            else if (mode == 2 && drift > 0 && per > 2 && g == 0) chk = "FAIL: guard never corrected";
            else if (g > hi + boxes_on) chk = "FAIL: guard corrections > periods x boxes";
            else if (per > 2 && a == pa && n > 0) chk = "FAIL: counters stopped";
        }
        if (strncmp(chk, "FAIL", 4) == 0) fails++;

        fprintf(f, "{\"label\":"); json_str(f, label);
        fprintf(f, ",\"reading\":%d,\"t_rel_s\":%.3f,\"slot_s\":%.3f,\"unix_time\":%.3f,"
                   "\"mode\":%d,\"run\":%d,\"speed\":%d,\"divider\":%llu,\"drift\":%d,\"guard\":%d,\"groups\":%d,"
                   "\"legacy\":%d,\"nboxes\":%u,\"boxes_on\":%llu,\"status\":\"0x%08x\",\"pwr_state\":%u,"
                   "\"a_edges\":%llu,\"b_edges\":%llu,\"guard_corrections\":%llu,\"periods\":%u,\"run_cycles\":%llu,"
                   "\"d_a_edges\":%llu,\"d_b_edges\":%llu,\"d_guard\":%llu,\"d_periods\":%u,\"d_run_cycles\":%llu,"
                   "\"counter_check\":",
                n, t - t0, t - tslot, t, mode, run, speed, (unsigned long long)div, drift, guard, groups, legacy,
                nboxes, (unsigned long long)boxes_on, status, (status >> 4) & 3,
                (unsigned long long)a, (unsigned long long)b, (unsigned long long)g, per, (unsigned long long)cyc,
                (unsigned long long)(a - pa), (unsigned long long)(b - pb), (unsigned long long)(g - pg),
                per - pp, (unsigned long long)(cyc - pc));
        json_str(f, chk);
        fprintf(f, ",\"sensors\":[");
        for (int s = 0; s < NSENS; s++) {
            fprintf(f, "%s{\"sensor\":%d,\"rising\":", s ? "," : "", s);
            json_pstat(f, &st[s][1]);
            fprintf(f, ",\"falling\":");
            json_pstat(f, &st[s][0]);
            fprintf(f, "}");
        }
        fprintf(f, "],\"meter_raw\":");
        json_str(f, mt);
        fprintf(f, "}\n");
        fflush(f);
        printf("[%s] reading %d t=%.1fs periods=%u A=%llu guard=%llu check=%s sens0 rising mean=%.2f min=%u\n",
               label, n, t - t0, per, (unsigned long long)a, (unsigned long long)g, chk,
               pmean(&st[0][1]), st[0][1].min);
        fflush(stdout);
        pa = a; pb = b; pg = g; pc = cyc; pp = per;
        n++;
        tslot = t;
        if (last) break;
    }
    fclose(f);
    return fails ? 3 : 0;
}

int main(int argc, char **argv) {
    if (argc < 2) die("usage: bg_tool info|calibrate|window|peek|poke ...");
    open_card();
    if (!strcmp(argv[1], "info")) { cmd_info(); return 0; }
    if (!strcmp(argv[1], "calibrate")) { if (argc != 3) die("calibrate <out.json>"); return cmd_calibrate(argv[2]); }
    if (!strcmp(argv[1], "window")) return cmd_window(argc, argv);
    if (!strcmp(argv[1], "peek") && argc == 3) { printf("0x%08x\n", rd((uint32_t)strtoul(argv[2], NULL, 0))); return 0; }
    if (!strcmp(argv[1], "poke") && argc == 4) { wr((uint32_t)strtoul(argv[2], NULL, 0), (uint32_t)strtoul(argv[3], NULL, 0)); return 0; }
    die("unknown command");
    return 2;
}
