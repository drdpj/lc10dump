BEEBASM ?= beebasm

all: build/DUMP build_sh/DUMPSH dist/lc10dump.ssd

build/DUMP: src/lc10dump.asm
	mkdir -p build && cd build && $(BEEBASM) -i ../src/lc10dump.asm

build_sh/DUMPSH: src/lc10dump.asm
	mkdir -p build_sh
	sed -e 's/^CODE_ORG = &2000.*/CODE_ORG = \&7000/' -e 's/SAVE "DUMP"/SAVE "DUMPSH"/' src/lc10dump.asm > build_sh/lc10dump_shadow.asm
	cd build_sh && $(BEEBASM) -i lc10dump_shadow.asm

dist/lc10dump.ssd: src/lc10dump.asm build_sh/DUMPSH
	mkdir -p dist
	cd build && $(BEEBASM) -i ../src/lc10dump.asm -do ../dist/tmp.ssd >/dev/null
	cd build_sh && $(BEEBASM) -i lc10dump_shadow.asm -di ../dist/tmp.ssd -do ../dist/lc10dump.ssd >/dev/null
	rm dist/tmp.ssd

# needs: pip install py65 pillow
test: build/DUMP build_sh/DUMPSH
	for m in 0 1 2 3 4 5 6 7; do python3 test/test_harness.py $$m & done; wait
	for m in 0 1 2 3 4 5 6 7; do CODE=0x7000 BIN=build_sh/DUMPSH python3 test/test_harness.py $$m shadow & done; wait

clean:
	rm -rf build build_sh out_*.png
