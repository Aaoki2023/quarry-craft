# Quarry Crossing

Quarry Crossing is a single-screen tile game for the Terasic DE10-Standard. Mine dirt, build across the pit, and reach the green exit. See the [game specification](FPGA-Game-Spec.md) for the level rules and state machines.

## Run the first build in simulation

With Icarus Verilog and Make installed, run:

```sh
make sim
```

The gameplay bench drives frame inputs through the RTL to jump, mine, place all six bridge cells, clear the room, fall, and retry. The video bench exercises the full raster, starts through KEY[3], and samples renderer output. Both benches fail on a mismatched assertion. The portable top is `quarry_core` in `rtl/quarry_core.sv` and accepts a pixel clock and synchronous video reset.

## Build on a machine with Quartus

The project targets the Cyclone V on the DE10-Standard. Before programming, verify the device and **JP3 switch-bank setting** on the physical board. The provided QSF assumes 3.3 V on JP3. Pin assignments come from tables 3-5 through 3-8 and 3-19. [Terasic DE10-Standard User Manual](https://www.mouser.com/datasheet/3/996/1/DE10-Standard_User_manual.pdf)

Open `quartus/quarry.qpf`, or from the `quartus` folder run:

```sh
quartus_sh --flow compile quarry
```

Check the fitter for the 25 MHz global pixel clock and block RAM inference. Check the generated clocks and DAC output timing in TimeQuest, then confirm the monitor locks and the VGA colors are correct on hardware. The included SDC describes the clock relationships and asynchronous inputs. The external DAC output delay constraints still need to be confirmed for the board before reporting external interface timing closure. If compilation succeeds, select `quartus/output_files/quarry.sof` in the Quartus Programmer and program by JTAG.

The first build uses an exact divide-by-two pixel clock at 25 MHz (59.52 Hz nominal with the 800 × 525 raster). This avoids generated vendor IP. If the monitor requires tighter VGA clock tolerance, replace the divider in `board_top` with a 25.2 MHz PLL and update the constraints.

## Board controls

| Input | Action |
|---|---|
| KEY[0] / KEY[1] | Walk left / right |
| KEY[2] | Jump |
| KEY[3] | Start, retry, or operate the current tool |
| SW[0] | Down for MINE, up for BUILD |
| SW[9] | Up to hold reset, down to reload and return to READY |

LEDR[2:0] displays the session state (0 boot, 1 load, 2 ready, 3 play, 4 fall, 5 clear). LEDR[3] latches a gameplay timing fault until reset.
