The simulation (Verilator 5, GHDL 4; run in this folder):
`bash conv.sh` turns the VHDL into vectrex_v.v; `bash build.sh` builds the machine with its settings
driven by the bench (tb.cpp; POS=x,y,x,y the picture's position, VGA=1 the 15 kHz signal too); with `SOC="../next/host_soc.v ../next/picorv32.v" OUT=objfw TB=tbfw.cpp`
it is the whole core with its firmware (fw_?.hex copied here) and an SD card image. Both write frames as .ppm.
