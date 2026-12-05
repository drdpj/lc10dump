#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Daniel Jameson
# This program is free software: you can redistribute it and/or modify it under
# the terms of the GNU General Public License as published by the Free Software
# Foundation, either version 3 of the License, or (at your option) any later
# version. It is distributed WITHOUT ANY WARRANTY; see the LICENSE file.
"""
Run DUMP under py65 with a fake BBC OS (OSWRCH/OSBYTE/OSWORD) and a model of an
LC-10 Colour, then compare the dots "printed" with an independently computed
expectation.

usage: test_harness.py MODE [swap] [autolf]
"""
import sys, random
from py65.devices.mpu6502 import MPU

import os
CODE = int(os.environ.get("CODE", "0x2000"), 0)
INK_RGB = {0: (0, 0, 0), 1: (220, 40, 130), 2: (0, 170, 220), 3: (80, 60, 200),
           4: (250, 230, 0), 5: (240, 100, 20), 6: (0, 160, 70)}
# BBC physical colour -> printer ink (independent restatement of the intent)
PHYS2INK = {0: 0, 1: 5, 2: 6, 3: 4, 4: 3, 5: 1, 6: 2, 7: None}

# ---------------------------------------------------------------- font
def make_font():
    try:
        from PIL import Image, ImageDraw, ImageFont
        f = ImageFont.load_default(size=8)
        font = {}
        for c in range(32, 128):
            im = Image.new("1", (8, 8), 0)
            ImageDraw.Draw(im).text((1, -1), chr(c), font=f, fill=1)
            font[c] = [sum((im.getpixel((x, y)) and 1 or 0) << (7 - x) for x in range(8)) for y in range(8)]
        return font
    except Exception:
        rnd = random.Random(1)
        return {c: [rnd.randrange(256) for _ in range(8)] for c in range(32, 128)}
FONT = make_font()

# ---------------------------------------------------------------- machine model
class Machine:
    GEOM = {  # mode: (W, H, dx, ncol)
        0: (640, 256, 2, 2), 1: (320, 256, 4, 4), 2: (160, 256, 8, 16), 3: (640, 200, 2, 2),
        4: (320, 256, 4, 2), 5: (160, 256, 8, 4), 6: (320, 200, 4, 2)}

    def __init__(self, mode, shadow=False):
        self.mode = mode
        self.reported_mode = mode | (128 if shadow else 0)
        self.mpu = MPU()
        self.mem = self.mpu.memory
        self.ignore = 10
        self.printer_on = False
        self.vdu_need = 0
        self.vdu_buf = []
        self.printer = []
        self.leaks = []
        self.cur = (0, 0)
        self.win = [0, 24, 39, 0]       # l b r t
        self.win_changes = []
        self.palette = list(range(16))
        self.screen = None              # graphics: screen[row][col]
        self.chars = None               # mode 7: chars[row][col]
        self.escape = 0
        self.osword9_calls = 0

    # --- VDU
    def oswrch(self, a):
        if self.vdu_need:
            self.vdu_buf.append(a); self.vdu_need -= 1
            if self.vdu_need == 0:
                self.vdu_done()
            return
        if a in (1, 2, 3, 28, 31):
            if self.printer_on and a not in (1, 2, 3):
                self.leaks.append(a)
            self.vdu_code = a; self.vdu_buf = []
            if a == 2: self.printer_on = True
            elif a == 3: self.printer_on = False
            elif a == 1: self.vdu_need = 1
            elif a == 28: self.vdu_need = 4
            elif a == 31: self.vdu_need = 2
        else:
            self.leaks.append(('char', a))

    def vdu_done(self):
        c, b = self.vdu_code, self.vdu_buf
        if c == 1:
            if self.printer_on and b[0] != self.ignore:
                self.printer.append(b[0])
        elif c == 28:
            self.win = list(b); self.win_changes.append(tuple(b)); self.cur = (b[0], b[3])
        elif c == 31:
            l, bt, r, t = self.win
            x, y = l + b[0], t + b[1]
            if l <= x <= r and t <= y <= bt:
                self.cur = (x, y)

    # --- OSBYTE
    def osbyte(self, a, x, y):
        if a == 6:
            old = self.ignore; self.ignore = x; return old, y
        if a == 0x87:
            ch = 0
            if self.chars is not None:
                ch = self.chars[self.cur[1]][self.cur[0]]
            return ch, self.reported_mode
        if a == 134:
            return self.cur[0] - self.win[0], self.cur[1] - self.win[3]
        if a == 160:
            return {8: self.win[0], 9: self.win[1], 10: self.win[2], 11: self.win[3]}[x], 0
        if a == 126:
            self.escape = 0; return x, y
        raise Exception("unhandled OSBYTE %d" % a)

    # --- OSWORD
    def osword(self, a, xy):
        m = self.mem
        if a == 9:
            self.osword9_calls += 1
            W, H, dx, nc = self.GEOM[self.mode]
            x = m[xy] | m[xy + 1] << 8
            y = m[xy + 2] | m[xy + 3] << 8
            v = 255
            if 0 <= x < 1280 and 0 <= y < 1024:
                col = x // dx
                row = (1023 - y) // 4
                if col < W and row < H:
                    v = self.screen[row][col]
            m[xy + 4] = v
        elif a == 10:
            c = m[xy]
            for i in range(8):
                m[xy + 1 + i] = FONT.get(c, [0] * 8)[i]
        elif a == 11:
            l = m[xy]
            m[xy + 1] = self.palette[l]
            m[xy + 2] = m[xy + 3] = m[xy + 4] = 0
        else:
            raise Exception("unhandled OSWORD %d" % a)

    # --- run
    def run(self, binary, options=0, maxinstr=400_000_000):
        mpu, mem = self.mpu, self.mem
        mem[CODE:CODE + len(binary)] = list(binary)
        mem[CODE + 3] = options
        # RTS target: 0x8000 -> use sentinel
        mpu.sp = 0xFF
        ret = 0x7FFF
        mem[0x1FF] = ret >> 8; mem[0x1FE] = ret & 255; mpu.sp = 0xFD
        mpu.pc = CODE
        n = 0
        while True:
            pc = mpu.pc
            if pc == 0x8000:
                break
            if pc in (0xFFEE, 0xFFF1, 0xFFF4):
                a, x, y = mpu.a, mpu.x, mpu.y
                if pc == 0xFFEE:
                    self.oswrch(a)
                elif pc == 0xFFF1:
                    self.osword(a, x | y << 8)
                else:
                    x, y = self.osbyte(a, x, y)
                    mpu.x, mpu.y = x & 255, y & 255
                lo = mem[0x100 + ((mpu.sp + 1) & 255)]
                hi = mem[0x100 + ((mpu.sp + 2) & 255)]
                mpu.sp = (mpu.sp + 2) & 255
                mpu.pc = ((hi << 8 | lo) + 1) & 0xFFFF
                continue
            mpu.step()
            n += 1
            if n > maxinstr:
                raise Exception("runaway")
        self.instructions = n

# ---------------------------------------------------------------- LC-10 model
class LC10:
    def __init__(self, autolf=False):
        self.autolf = autolf
        self.dots = {}          # (x, dotrow) -> ink code
        self.y216 = 0
        self.x = 0
        self.spacing = 36
        self.colour = 0
        self.uni = 0
        self.errors = []
        self.passes = 0

    def feed(self, data):
        i, n = 0, len(data)
        while i < n:
            b = data[i]; i += 1
            if b == 27:
                c = data[i]; i += 1
                if c == 0x33: self.spacing = data[i]; i += 1
                elif c == 0x55: self.uni = data[i]; i += 1
                elif c == 0x4A: self.y216 += data[i]; i += 1
                elif c == 0x72: self.colour = data[i]; i += 1
                elif c == 0x32: self.spacing = 36
                elif c == 0x2A:
                    m, n1, n2 = data[i:i + 3]; i += 3
                    if m != 4: self.errors.append("mode %d" % m)
                    cnt = n1 + 256 * n2
                    if cnt != 640: self.errors.append("count %d" % cnt)
                    if self.y216 % 3: self.errors.append("unaligned y %d" % self.y216)
                    self.passes += 1
                    for k in range(cnt):
                        v = data[i + k]
                        for pin in range(8):
                            if v >> (7 - pin) & 1:
                                key = (self.x + k, self.y216 // 3 + pin)
                                if key in self.dots:
                                    self.errors.append("overstrike %s" % (key,))
                                self.dots[key] = self.colour
                    i += cnt
                    self.x += cnt
                else:
                    self.errors.append("unknown ESC %d" % c)
            elif b == 13:
                self.x = 0
                if self.autolf: self.y216 += self.spacing
            elif b == 10:
                self.y216 += self.spacing
            else:
                self.errors.append("stray byte %d at %d" % (b, i))

# ---------------------------------------------------------------- scenarios
def graphics_scene(mode, seed=3):
    W, H, dx, nc = Machine.GEOM[mode]
    rnd = random.Random(seed)
    scr = [[0] * W for _ in range(H)]
    for r in range(H):
        for c in range(W):
            v = ((c // 7) + (r // 5) * 3 + ((c * r) >> 6)) % nc
            scr[r][c] = v
    # a couple of solid blocks so some bands are single-colour / empty
    for r in range(0, 16):
        for c in range(W):
            scr[r][c] = 0
    for r in range(H - 8, H):
        for c in range(W):
            scr[r][c] = nc - 1
    return scr

def palette_for(mode, variant):
    nc = Machine.GEOM[mode][3]
    p = list(range(16))
    if nc == 2:
        p[0], p[1] = (0, 7)
    elif nc == 4:
        p[:4] = [0, 4, 2, 7] if variant else [0, 1, 3, 7]
    else:
        p[:16] = list(range(16))
    if variant and nc == 2:
        p[0], p[1] = 4, 3          # blue on yellow
    return p

def expected_graphics(m, swap):
    W, H, dx, nc = m.GEOM[m.mode]
    rep = 640 // W
    exp = {}
    for r in range(H):
        for c in range(W):
            phys = m.palette[m.screen[r][c]] & 7
            ink = PHYS2INK[phys]
            if swap:
                if phys == 0: ink = None
                elif phys == 7: ink = 0
            if ink is None: continue
            for k in range(rep):
                for d in (0, 1):
                    exp[(c * rep + k, 2 * r + d)] = ink
    return exp

SEXT = [[0x01, 0x02], [0x04, 0x08], [0x10, 0x40]]
def expected_teletext(chars, swap):
    exp = {}
    def ink(phys):
        i = PHYS2INK[phys]
        if swap:
            if phys == 0: return None
            if phys == 7: return 0
        return i
    for row in range(25):
        fg, bg, gfx, sep = 7, 0, False, False
        for col in range(40):
            ch = chars[row][col]
            if ch == 156: bg = 0
            if ch == 157: bg = fg
            for fy in range(8):
                for fx in range(8):
                    on = False
                    if ch < 128:
                        if gfx and ch & 0x20:
                            rr = 0 if fy < 3 else 1 if fy < 5 else 2
                            on = bool(ch & SEXT[rr][1 if fx >= 4 else 0])
                            if sep and (fx % 4 == 3 or fy in (2, 4, 7)): on = False
                        elif ch >= 33:
                            on = bool(FONT[ch][fy] >> (7 - fx) & 1)
                    k = ink((fg if on else bg))
                    if k is None: continue
                    for kx in range(2):
                        for ky in range(2):
                            exp[((col * 8 + fx) * 2 + kx, (row * 8 + fy) * 2 + ky)] = k
            if ch >= 128:
                if 129 <= ch <= 135: fg, gfx = ch & 7, False
                elif 145 <= ch <= 151: fg, gfx = ch & 7, True
                elif ch == 153: sep = False
                elif ch == 154: sep = True
    return exp

def teletext_scene(kind):
    rnd = random.Random(7)
    rows = []
    pool = list(range(32, 128)) * 3 + [129, 130, 131, 132, 133, 134, 135, 145, 146, 147, 148, 149, 150, 151,
                                       153, 154, 156, 157, 136, 140, 141, 152, 158, 159]
    for r in range(25):
        if kind == "demo":
            row = [32] * 40
            if r == 0:
                s = [157, 132] + [ord(c) for c in " BBC MICRO TELETEXT "] + [156]
                row[:len(s)] = s
            elif r < 9:
                row[0] = 129 + (r % 7)
                for i, c in enumerate("Colour %d text" % r): row[1 + i] = ord(c)
            elif r < 17:
                row[0] = 145 + (r % 7)
                if r % 2: row[1] = 154
                for i in range(2, 38): row[i] = 32 + ((i * 3 + r) % 64) if (i + r) % 5 else 160 + (i % 32) - 128 + 0
                row[2:38] = [rnd.choice(list(range(32, 64)) + list(range(96, 128))) for _ in range(36)]
            else:
                row[0] = 157; row[1] = 134
                row[2] = 145 if r % 2 else 156
                for i, c in enumerate("A quick brown fox"): row[3 + i] = ord(c)
        else:
            row = [rnd.choice(pool) for _ in range(40)]
        rows.append(row)
    return rows

# ---------------------------------------------------------------- main
def main():
    mode = int(sys.argv[1])
    swap = "swap" in sys.argv
    autolf = "autolf" in sys.argv
    variant = 1 if "pal2" in sys.argv else 0
    binary = open(os.environ.get("BIN", "build/DUMP"), "rb").read()
    shadow = "shadow" in sys.argv
    m = Machine(mode, shadow)
    if mode == 7:
        kind = "random" if "random" in sys.argv else "demo"
        m.chars = teletext_scene(kind)
        m.cur = (13, 17); m.win = [3, 22, 30, 4] if "win" in sys.argv else [0, 24, 39, 0]
        if "win" in sys.argv: m.cur = (13, 17)
        orig_win, orig_cur = list(m.win), m.cur
    else:
        m.screen = graphics_scene(mode)
        m.palette = palette_for(mode, variant)
    m.run(binary, options=1 if swap else 0)
    lc = LC10(autolf)
    lc.feed(m.printer)
    if mode == 7:
        exp = expected_teletext(m.chars, swap)
    else:
        exp = expected_graphics(m, swap)
    ok = (lc.dots == exp) and not lc.errors and not m.leaks
    bad = [k for k in set(lc.dots) | set(exp) if lc.dots.get(k) != exp.get(k)]
    print("mode %d%s%s%s: %s  instr=%d printed_bytes=%d passes=%d osword9=%d ignore_restored=%s"
          % (mode, " swap" if swap else "", " autolf" if autolf else "", " pal2" if variant else "",
             "PASS" if ok else "FAIL", m.instructions, len(m.printer), lc.passes, m.osword9_calls,
             m.ignore == 10))
    if mode == 7:
        print("   window restored:", m.win == orig_win, "cursor restored:", m.cur == orig_cur,
              "window changes:", m.win_changes)
    if not ok:
        print("   errors:", lc.errors[:5], "leaks:", m.leaks[:5], "mismatching dots:", len(bad), bad[:8])
        if bad:
            k = bad[0]; print("   e.g.", k, "got", lc.dots.get(k), "want", exp.get(k))
    # save image for a look
    try:
        from PIL import Image
        h = (max([k[1] for k in lc.dots] or [0]) + 8) // 8 * 8
        im = Image.new("RGB", (640, h), (255, 255, 255))
        for (x, y), c in lc.dots.items():
            im.putpixel((x, y), INK_RGB[c])
        tag = "m%d%s%s%s" % (mode, "_swap" if swap else "", "_pal2" if variant else "",
                             "_rand" if "random" in sys.argv else "")
        im.save("out_%s.png" % tag)
    except Exception as e:
        print("png failed", e)
    sys.exit(0 if ok else 1)

main()
