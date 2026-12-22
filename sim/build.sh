N=$(cd "$(dirname "$0")/.." && pwd)
SOC=${SOC:-soc_stub.v}
verilator --cc --exe --build -j 2 -O3 --x-assign fast --x-initial fast --noassert -CFLAGS "-O2 -march=native" -Wno-fatal -Wno-BLKANDNBLK -Wno-WIDTH -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT -Wno-CASEINCOMPLETE -Wno-UNSIGNED -Wno-CMPCONST -Wno-MULTIDRIVEN -Wno-PINMISSING -Wno-SYNCASYNCNET -Wno-BLKSEQ -Wno-INITIALDLY -Wno-COMBDLY -Wno-DECLFILENAME -Wno-REALCVT -Wno-TIMESCALEMOD -Wno-LATCH -Wno-ASCRANGE -Wno-SELRANGE \
 -DSIM --top-module simtop --Mdir ${OUT:-obj} simtop.v $SOC $N/rtl/vfb_control_pkg.sv $N/rtl/vectrex_save_catalog.sv vectrex_v.v $N/rtl/mc6809.v $N/rtl/mc6809is.v $N/rtl/compressor.sv $N/rtl/random_xor.v \
 $N/rtl/jt49/*.v $N/rtl/vx_cart.sv $N/rtl/vectrex_eeprom.sv $N/rtl/vectrex_11aa010.sv $N/rtl/vectrex_24c02.sv $N/rtl/vectrex_1wire.sv $N/rtl/vectrex_high_scores.sv $N/rtl/vectrex_beam_adapter.sv \
 $N/next/vectrexnext_core.sv $N/next/vx_mem.sv $N/next/video_vx.sv $N/next/next_io.v osd_sim.v $N/next/hdmi/*.sv $EXTRA ${TB:-tb.cpp} 2>&1
