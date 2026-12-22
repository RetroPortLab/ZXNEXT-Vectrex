set -e
H=$(cd "$(dirname "$0")" && pwd); R=$H/../rtl; W=$(mktemp -d); cd $W
ghdl -i --std=08 -fsynopsys $R/via6522.vhd $R/sp0256.vhd $R/sp0256_al2_decoded.vhd $R/vectrex_analog_frontend.vhd $R/vectrex.vhd
ghdl -m --std=08 -fsynopsys vectrex 2>&1 | tail -5 || true
ghdl --synth --std=08 -fsynopsys --out=verilog vectrex > $H/vectrex_v.v 2>$H/synth.log || { tail -20 $H/synth.log; exit 1; }
grep -v "^$" $H/synth.log | grep -i error | head || true
wc -l $H/vectrex_v.v; grep -n "^module" $H/vectrex_v.v
