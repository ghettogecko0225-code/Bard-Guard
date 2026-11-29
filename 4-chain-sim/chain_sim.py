#!/usr/bin/env python3
"""Bard Guard step 5 -- 'chain' (charge recycling) circuit simulation.

ngspice transient sims of a chain of 8 Black/White switch pairs (16 switches),
each switch driving a load capacitor CL, using the PTM 45nm HP BSIM4 transistor
model (models/PTM45nm_HP.sp, VDD = 1.0 V).

Versions (same switching work: every switch node goes 0->VDD->0 once per clock):
  v1 normal       : all 16 plain CMOS inverters flip in phase
  v2 checkerboard : Black (A) and White (B) flip in opposite phase, plain CMOS
  v3 chain        : checkerboard + at each flip, drivers go off for a short window
                    and the falling side's charge is poured into the rising side
                    through pass switches (direct charge sharing -> splash loss),
                    then drivers finish the job
  v4 chain+coil   : like v3 but the pour goes through an inductor (the harvest net
                    as a coil): LC resonant transfer, timed to half a resonance
  v5 adiabatic    : checkerboard, but each node is charged slowly through a pass
                    switch from a ramping 'power clock' (energy measured at the
                    power clock source; generator losses NOT included)

Energy counted = everything drawn from the VDD supply (drivers, all the control
buffers that drive the switches' gates) + net energy from the coil branch /
power-clock sources. In steady state this equals the heat made.
"""
import math, os, re, subprocess, sys, json

HERE = os.path.dirname(os.path.abspath(__file__))
MODEL = os.path.join(HERE, "models", "PTM45nm_HP.sp")
NET = os.path.join(HERE, "netlists")
os.makedirs(NET, exist_ok=True)

VDD = 1.0
NPAIR = 8
CL = 10e-15          # load per switch node (wire + fanout), 10 fF
LN = "45n"
WN, WP = "0.4u", "0.8u"         # plain inverter driver
WNT, WPT = "0.8u", "1.6u"       # tristate driver (2-stack, sized 2x)
WTG = "0.8u"                    # pass switch (transmission gate) n and p width
NCYC_SETTLE, NCYC_MEAS = 3, 4


def header(title):
    return f"* {title}\n.include {MODEL}\n.option nomod\n.param vdd={VDD}\n" \
           f"Vdd vdd 0 {VDD}\nVctl vctl 0 {VDD}\n"


def buf(name, inp, out, wn="0.4u", wp="0.8u"):
    # 2-inverter buffer powered from VDD (so control-gate energy is counted)
    return (f"Mp{name}a {name}m {inp} vctl vctl pmos W={wp} L={LN}\n"
            f"Mn{name}a {name}m {inp} 0 0 nmos W={wn} L={LN}\n"
            f"Mp{name}b {out} {name}m vctl vctl pmos W={wp} L={LN}\n"
            f"Mn{name}b {out} {name}m 0 0 nmos W={wn} L={LN}\n")


def inv(name, inp, out, wn=WN, wp=WP, sup="vdd"):
    return (f"Mp{name} {out} {inp} {sup} {sup} pmos W={wp} L={LN}\n"
            f"Mn{name} {out} {inp} 0 0 nmos W={wn} L={LN}\n")


def tristate(name, inp, en, enb, out):
    # out = not(inp) when en=1; floating when en=0
    return (f"Mp{name}1 {name}p {inp} vdd vdd pmos W={WPT} L={LN}\n"
            f"Mp{name}2 {out} {enb} {name}p vdd pmos W={WPT} L={LN}\n"
            f"Mn{name}2 {out} {en} {name}n 0 nmos W={WNT} L={LN}\n"
            f"Mn{name}1 {name}n {inp} 0 0 nmos W={WNT} L={LN}\n")


def tg(name, a, b, g, gb, w=WTG):
    return (f"Mn{name} {a} {g} {b} 0 nmos W={w} L={LN}\n"
            f"Mp{name} {a} {gb} {b} vdd pmos W={w} L={LN}\n")


def pulse(name, node, v1, v2, delay, tr, pw, per):
    return f"V{name} {node} 0 PULSE({v1} {v2} {delay} {tr} {tr} {pw} {per})\n"


def build(version, freq, L=None, Q=10.0, share_frac=0.25, cl=None, npair=None):
    CL = cl if cl else globals()["CL"]
    NPAIR = int(npair) if npair else globals()["NPAIR"]
    sc = NPAIR / 8.0                       # control buffers scaled with how many pairs share them
    s1 = math.sqrt(sc)                     # tapered: stage1 grows sqrt, stage2 grows linearly
    def um(x): return f"{x:.4g}u"
    def cbuf(name, inp, out):
        return (f"Mp{name}a {name}m {inp} vctl vctl pmos W={um(3.2*s1)} L={LN}\n"
                f"Mn{name}a {name}m {inp} 0 0 nmos W={um(1.6*s1)} L={LN}\n"
                f"Mp{name}b {out} {name}m vctl vctl pmos W={um(3.2*sc)} L={LN}\n"
                f"Mn{name}b {out} {name}m 0 0 nmos W={um(1.6*sc)} L={LN}\n")
    def cinv(name, inp, out):
        return inv(name, inp, out, um(1.6*sc), um(3.2*sc), "vctl")
    T = 1.0 / freq
    h = T / 2
    tr = min(50e-12, T / 200)
    s = header(f"Bard Guard chain sim {version} f={freq/1e6:.0f}MHz")
    extra_src = []   # extra sources whose net energy counts as heat
    if version in ("v1", "v2"):
        # data clock: A side = in-phase; B side = in-phase (v1) or inverted (v2)
        s += pulse("ca", "ca_i", 0, VDD, 0, tr, h - tr, T)
        if version == "v1":
            s += pulse("cb", "cb_i", 0, VDD, 0, tr, h - tr, T)
        else:
            s += pulse("cb", "cb_i", VDD, 0, 0, tr, h - tr, T)
        s += cbuf("BA", "ca_i", "ca") + cbuf("BB", "cb_i", "cb")
        for i in range(NPAIR):
            s += inv(f"A{i}", "ca", f"a{i}") + inv(f"B{i}", "cb", f"b{i}")
            s += f"CA{i} a{i} 0 {CL}\nCB{i} b{i} 0 {CL}\n"
    elif version in ("v3", "v4"):
        ts = share_frac * h          # share window at the start of each half cycle
        g = 20e-12                   # guard gap between share-off and drive-on
        # data: A input high in first half -> a = low first half? choose:
        # a goes HIGH in 1st half, LOW in 2nd; b opposite.  inverter -> input = ~a
        dly = ts + g
        s += pulse("da", "da_i", VDD, 0, dly, tr, h - tr, T)   # input of A (inverted)
        s += pulse("db", "db_i", 0, VDD, dly, tr, h - tr, T)
        # enable low during [0,ts+g] and [h, h+ts+g]
        s += pulse("en", "en_i", 0, VDD, dly, tr, h - dly - 2 * tr, h)
        s += pulse("sh", "sh_i", 0, VDD, 0, tr, ts - 2 * tr, h)
        s += cbuf("BDA", "da_i", "da") + cbuf("BDB", "db_i", "db")
        s += cbuf("BEN", "en_i", "en") + cinv("ENB", "en", "enb")
        s += cbuf("BSH", "sh_i", "sh") + cinv("SHB", "sh", "shb")
        for i in range(NPAIR):
            s += tristate(f"A{i}", "da", "en", "enb", f"a{i}")
            s += tristate(f"B{i}", "db", "en", "enb", f"b{i}")
            s += f"CA{i} a{i} 0 {CL}\nCB{i} b{i} 0 {CL}\n"
            s += tg(f"GA{i}", f"a{i}", "ra", "sh", "shb")
            s += tg(f"GB{i}", f"b{i}", "rb", "sh", "shb")
        s += "Cra ra 0 1f\nCrb rb 0 1f\n"
        if version == "v3":
            s += "Rshort ra rb 1\n"
        else:
            w0 = 1.0 / math.sqrt(L * (NPAIR * CL / 2))
            R = w0 * L / Q
            s += f"Lc ra rx {L}\nRc rx rb {R}\n"
            s += "Rbl ra 0 1e6\nRbr rb 0 1e6\n"
    elif version == "v5":
        # power clocks: pa ramps up in 1st half, pb in 2nd half (trapezoid)
        rt = 0.4 * h
        s += f"Vpa pa 0 PULSE(0 {VDD} 0 {rt} {rt} {h-rt} {T})\n"
        s += f"Vpb pb 0 PULSE({VDD} 0 0 {rt} {rt} {h-rt} {T})\n"
        extra_src += ["vpa", "vpb"]
        # pass switches always on (n gate = VDD, p gate = 0) -> node follows ramp
        for i in range(NPAIR):
            s += tg(f"GA{i}", f"a{i}", "pa", "vdd", "0", "1.6u")
            s += tg(f"GB{i}", f"b{i}", "pb", "vdd", "0", "1.6u")
            s += f"CA{i} a{i} 0 {CL}\nCB{i} b{i} 0 {CL}\n"
    t0, t1 = NCYC_SETTLE * T, (NCYC_SETTLE + NCYC_MEAS) * T
    step = T / 4000
    s += f".tran {step} {t1}\n.control\nset noaskquit\nrun\n"
    s += f"let pv = -v(vdd)*i(vdd)\nmeas tran evdd integ pv from={t0} to={t1}\n"
    s += f"let pc = -v(vctl)*i(vctl)\nmeas tran ectl integ pc from={t0} to={t1}\n"
    if extra_src:
        expr = " + ".join(f"-v({n[1:]})*i({n})" for n in extra_src)
        s += f"let px = {expr}\nmeas tran ex integ px from={t0} to={t1}\n"
    else:
        s += "let ex = 0\nprint ex\n"
    # swing check: min/max of a0, b0 in measure window
    s += f"meas tran amax max v(a0) from={t0} to={t1}\nmeas tran amin min v(a0) from={t0} to={t1}\n"
    s += f"meas tran bmax max v(b0) from={t0} to={t1}\nmeas tran bmin min v(b0) from={t0} to={t1}\n"
    if version in ("v3", "v4"):
        te = t0 + share_frac * h - 2e-12
        s += f"meas tran ash find v(a0) at={te}\nmeas tran bsh find v(b0) at={te}\n"
    s += ".endc\n.end\n"
    return s


def run(version, freq, **kw):
    tag = f"{version}_{freq/1e6:.0f}MHz" + "".join(f"_{k}{v:.3g}" for k, v in sorted(kw.items()) if v is not None)
    path = os.path.join(NET, tag + ".cir")
    net = build(version, freq, **kw)
    logp = path.replace(".cir", ".log")
    if os.path.exists(path) and os.path.exists(logp) and open(path).read() == net \
            and re.search(r"^\s*evdd\s*=", open(logp).read(), re.M):
        txt = open(logp).read()          # resume: reuse finished run
    else:
        open(path, "w").write(net)
        out = subprocess.run(["ngspice", "-b", path], capture_output=True, text=True, timeout=3600)
        txt = out.stdout + out.stderr
        open(logp, "w").write(txt)
    def grab(n):
        m = re.search(rf"^\s*{n}\s*=\s*([-+0-9.eE]+)", txt, re.M)
        return float(m.group(1)) if m else float("nan")
    r = {k: grab(k) for k in ("evdd", "ectl", "ex", "ash", "bsh", "amax", "amin", "bmax", "bmin")}
    k = 1e15 / NCYC_MEAS / (int(kw["npair"]) if kw.get("npair") else NPAIR)
    ex = 0 if math.isnan(r["ex"]) else r["ex"]
    r.update(tag=tag, version=version, freq=freq,
             E_drive_fJ=r["evdd"] * k, E_ctrl_fJ=r["ectl"] * k, E_x_fJ=ex * k,
             E_pair_fJ=(r["evdd"] + r["ectl"] + ex) * k, **{k2: v for k2, v in kw.items()})
    return r


if __name__ == "__main__":
    print(json.dumps(run(sys.argv[1], float(sys.argv[2]) * 1e6), indent=1))
