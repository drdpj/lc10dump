# lc10dump

Colour screen dump for the BBC Micro (B, B+, Master) to a Star LC-10 Colour
(or anything that understands `ESC r` colour select and `ESC * 4` bit images).
Works in MODEs 0-7 and the shadow modes 128-135.

* MODEs 0-6: pixels read with OSWORD &09, palette with OSWORD &0B, so VDU 19
  palette changes are honoured. Each BBC colour maps to one printer ink colour.
* MODE 7: characters read back with OSBYTE &87 and drawn with the OS font.
  Colour, block graphics, separated graphics and background codes are handled;
  flash, double height, conceal and hold graphics are ignored.
* Output is 640 dots wide (8 in, 80 dpi), each screen row 2 dots tall.

## Download

Get `lc10dump.ssd` (DFS disc image with `DUMP` and `DUMPSH`) from the
[latest release](https://github.com/drdpj/lc10dump/releases/latest).

## Use

    *DUMP                       dump the screen as it is
    CALL &2000                  same, from BASIC
    ?&2003=1 : CALL &2000       swap black and white (saves ink)

`DUMP` loads and runs at `&2000` (uses `&2000`-`&2FFF`). In shadow modes use
`DUMPSH` (`&7000`-`&7FFF`, set `HIMEM=&7000`); do not use it in non-shadow modes
as that is screen memory. Printer must be 8-bit parallel (`*FX5,1`). Works
whether or not the printer's CR auto-LF is on. ESC aborts between bands.

## Build

Needs [beebasm](https://github.com/stardot/beebasm).

    make            # build/DUMP, build_sh/DUMPSH, dist/lc10dump.ssd
    make test       # emulator tests (pip install py65 pillow)

## Status

Tested on real hardware in MODE 2 only. The other modes, and the shadow
version `DUMPSH`, have only been tested under py65 with a fake OS and an LC-10
model (`test/`). Assumptions still to check on a real machine: MODE 3/6 rows
map from y=1023 in steps of 4; OSBYTE &06 returns the old value in X; VDU
variables 8-11 are the text window (used in MODE 7 only).

## Licence

GPL-3.0-or-later. See `LICENSE`.
