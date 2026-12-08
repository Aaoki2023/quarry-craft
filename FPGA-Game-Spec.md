# Quarry Crossing
## DE10-Standard FPGA game specification

**Version 1.0 · December 6, 2026 · Seven-day implementation target**

Build a single-screen, Terraria-inspired mining and building game with an original level and simple geometric graphics. The player mines dirt, spends it to bridge a pit, and reaches an exit. Falling into the pit ends the run. A fresh attempt restores the level. The reference design uses SystemVerilog, VGA, and the board’s own buttons and switches.

## 1. Requirements and acceptance

| ID | Required behavior | Acceptance |
|---|---|---|
| R01 | Start, win, fall, and retry | From power-up, ACTION starts a run. Reaching the exit displays CLEAR. Falling displays RETRY. A fresh ACTION press from either ending restores the initial map, inventory, and spawn. |
| R02 | Walk and jump | Held buttons move left or right. Pressing both yields zero horizontal motion. Jump begins only on a fresh press while supported. Walls, floors, and ceilings stop the player without penetration. |
| R03 | Mine and collect | In MINE mode, ACTION removes one valid dirt tile and adds one dirt unit. An invalid action changes neither map nor inventory. |
| R04 | Build and spend | In BUILD mode, ACTION places one dirt tile and spends one dirt unit. Placement requires an empty valid target, stock, and no player overlap. A rejected edit changes neither map nor inventory. |
| R05 | Communicate state | Show the player, terrain types, exit, pit, target outline, current tool, and exact dirt count. Use distinct outline colors for legal and illegal targets. Show READY, CLEAR, and RETRY prompts. |
| R06 | Stable board output | Display 640 × 480 VGA at approximately 60 Hz. Update gameplay once per frame, during vertical blanking. The player, tile map, and HUD reflect a consistent committed update throughout the active image. |
| R07 | Recover and observe | A board reset restores READY and a pristine map. A cycle-budget failure sets a sticky debug LED and suppresses further game writes until board reset. |
| R08 | Reproduce the build | Hand in RTL, map initialization logic, simulation tests, Quartus project and constraints, a JTAG .sof image, and a short programming and controls guide. |

The seven-day target has one room, one player, one resource, and one exit. Scrolling, combat, enemies, crafting, procedural generation, save files, audio, external memory, HPS software, and keyboard input are outside the release scope.

## 2. Equipment and controls

Use the DE10-Standard, a VGA-capable display and cable, the board power supply, and a host with Quartus and USB-Blaster II access. Select the device from the DE10-Standard reference project and verify it against the board. Copy the applicable pin and I/O-standard assignments for the 50 MHz clock, KEY, SW, LEDR and VGA pins. Confirm the switch-bank jumper setting and I/O standard together. The board provides an 8-bit DAC per VGA color channel and four FPGA pushbuttons. [Terasic DE10-Standard User Manual, §§3.6.1, 3.6.2, 3.6.7](https://www.mouser.com/datasheet/3/996/1/DE10-Standard_User_manual.pdf) and [Terasic reference downloads](https://www.terasic.com.tw/cgi-bin/page/archive.pl?CategoryNo=165&Language=English&No=1081&PartNo=4).

| Input | Meaning | Sampling |
|---|---|---|
| KEY[0], KEY[1] | LEFT, RIGHT | Held levels sampled at frame start. Neutral on simultaneous press. |
| KEY[2] | JUMP | Fresh press, consumed once at the next game update. |
| KEY[3] | ACTION | Fresh press, starts or retries in menus and operates the tool in PLAY. |
| SW[0] | 0 MINE, 1 BUILD | Stable level captured with the frame input. |
| SW[9] | High holds game reset | Synchronize and filter. Release arms initialization after the video clock is stable. |

Normalize active-low KEY inputs after synchronization. Use two flip-flops per asynchronous input and start with a 5 ms stable-level filter. Latch rising events until the next update, one pending bit per button. If consumption and a fresh edge coincide, retain the fresh edge for the next update. Drain events every frame even in menus and discard events during LOAD. Require release before rearming event buttons after reset. A held ACTION must never start a session and then edit a tile. A mode change and ACTION captured in the same frame use the newly captured mode.

## 3. World, motion, and tools

### Level definition

The 640 × 480 playfield is a fixed grid of 40 × 30 tiles, each 16 × 16 pixels. Tile coordinate (0,0) is the upper left, and pixel y increases downward. Tile IDs are 0 air, 1 dirt, 2 bedrock, and 3 reserved. Treat the reserved value as solid and surface it in simulation. Dirt and bedrock are solid. The tile RAM holds 1,200 × 2 bits, or 2,400 logical bits before fitting overhead. Tile address is ty × 40 + tx, valid for tx 0–39 and ty 0–29. Check signed bounds before conversion. For collision, the ceiling and side edges behave as solid. The bottom is a fall boundary.

| Feature | Original map definition |
|---|---|
| Spawn | Player top-left at pixel (52, 370), facing right, velocity zero and stock zero. The player is 12 × 14 pixels. |
| Ground | Bedrock on rows 24–29 except pit columns 17–22. Keep columns 0 and 39 solid through every row. |
| Dirt supply | Dirt on row 23, columns 7–14. All other interior tiles above ground default to air. |
| Pit | Columns 17–22 are air below ground. Draw a hazard-colored background in those cells. Trigger FALL when the player foot first reaches y = 464 (exclusive bottom coordinate). |
| Exit | Non-solid rectangular trigger and visible marker over columns 36–37, rows 22–23. Reserve those four cells from placement. |

The bridge spans 96 pixels. The reference jump covers roughly 51 pixels at floor height and cannot clear the original pit. The player can mine the eight dirt cells from left to right on the ground, then place at least six blocks at floor height. To start the bridge, the player stands with center in column 16, faces right, and places into column 17. Advance the player’s center onto each new block before placing the next. The player may bridge partway and jump the remaining distance.

### Motion rules

Use integer pixels and signed intermediates. The player box covers x through x+11 and y through y+13. Requested horizontal displacement is −3, 0, or +3 pixels per update. Use the last nonzero directional input as facing, even when blocked. Against the existing map, probe a one-pixel downward move for support at the frame start. If a jump press qualifies, use vertical velocity −8 for this update. Otherwise use previous velocity +1, capped at +8. Resolve horizontal movement first, then vertical movement. Move one pixel per substep, probing the two tiles at the leading edge (collapse duplicate addresses if desired). On the first solid contact, stop the axis and zero vertical velocity for vertical contact. The player box is smaller than a tile on both axes, so the two leading corners cover every tile touched by a one-pixel step. Check fall before further reads once a proposed downward step reaches the fall threshold.

### Edit rules

Compute the tool target after motion. Let cx be the tile column containing x+6, and fy the tile row containing y+13. Use (cx + facing, fy) for MINE and (cx + facing, fy + 1) for BUILD. Derive the on-screen outline with the same coordinate and legality rules. Snapshot the tool switch at frame start. Keep menu and game inputs out of the raster path.

| Action | Guard | Commit |
|---|---|---|
| Mine | Target in bounds, dirt, stock below 15 | Write air and increment stock. |
| Build | Target in bounds, air, stock above 0, no player box overlap, and outside exit cells | Write dirt and decrement stock. |
| Invalid action | Any failed guard | Keep the map and stock unchanged. |
| Exit or fall | Resolved player reaches terminal condition | Skip the edit. Commit the terminal state and pose together. |

Use a 4-bit stock counter. Dirt can float, and placed dirt is mineable. Existing map contents govern movement for the current frame. A build becomes solid for the next update. After mining away support the player can fall beginning on the next update. In PLAY without a terminal result, recompute the displayed legality against the post-edit tile and stock. For this one-tile transaction the edit result can be forwarded to the legality calculation, avoiding a same-cycle RAM read and write.

## 4. RTL architecture and timing

**Data flow.** Buttons and switches → input adapter → session controller and update sequencer → motion and tool logic → tile RAM and committed snapshot → tile renderer → VGA DAC. The raster timing block drives the renderer and issues the vertical-blank tick to the session controller. The snapshot contains session mode, player box and facing, tool mode, reticle coordinate and legality, and stock.

| RTL block | Interface and responsibility |
|---|---|
| board_top | Own pin polarity, PLL, reset synchronization, and connections. Keep clocks and resets explicit at module boundaries. |
| vga_timing | Output x[9:0], y[9:0], active video, HS, VS, and a one-clock frame_tick at the first vertical blank pixel. Counters run through all game states. |
| input_adapter | Output stable directional and mode levels plus jump_pending and action_pending. Accept consume at frame_tick. |
| game_ctrl | Own session FSM, loader address, working and committed player state, and frame watchdog. Launch at most one update per frame. |
| physics and tool logic | Form checked addresses and candidate results using the sequencer’s RAM port. Return final pose, terminal flags, and optional write data. These can be internal stages in game_ctrl. |
| tile_ram | Simple dual-port or true dual-port synchronous RAM. Renderer gets one read port. Game port reads or writes one address on a rising edge. An address and read enable presented before a rising edge produce registered data after that edge. The sequencer captures it on the following rising edge. Use one writer. |
| tile_renderer | Read tile at the active pixel address, combine palette and overlays, and pipeline the timing outputs to match RGB. Independently generate READY/LOAD presentation so partial initialization is hidden. |

### Clock and VGA contract

Use a PLL with the board 50 MHz input and a pixel clock near 25.175 MHz, with 25.2 MHz an acceptable initial target for approximately 60 Hz. Verify the generated frequency and lock in Quartus and on the monitor. Run raster, gameplay, RAM, and input synchronization in the pixel-clock domain. Use clock enables for game updates. Use separate synchronized reset release for any separate clock domain introduced during implementation. A game reset clears gameplay while the locked raster continues. Hold raster startup until PLL lock is synchronized.

| Axis | Active | Front porch | Sync low | Back porch | Total |
|---|---:|---:|---:|---:|---:|
| Horizontal | 640 | 16 | 96 | 48 | 800 pixels |
| Vertical | 480 | 10 | 2 | 33 | 525 lines |

HS is low at x 656–751 and VS is low at y 490–491. frame_tick occurs at (0,480). Vertical blanking has 45 × 800 = 36,000 pixel clocks, about 1.43 ms. Target ≤256 clocks per PLAY update and ≤1,202 clocks per map reload from its start. Gate renderer RAM requests with raw active, and flush pipeline output at active-to-blank transition. Delay x/y-derived overlay decisions, blanking, and sync by the same number of stages as RGB. Drive VGA_BLANK_N with delayed active and black RGB in blanking. Use separate HS/VS and verify VGA_CLK phase and VGA_SYNC_N wiring against Terasic’s reference circuit. Confirm VGA setup/hold and sample phase on the fitted design.

### Memory ownership and commit

Only LOAD and edit COMMIT write tile RAM. Schedule writes within vertical blanking, accounting for any pipeline tail before the first write. The renderer only issues active-region reads, preventing same-address renderer read/game write ambiguity. Map initialization writes ascending addresses 0–1199 from a deterministic combinational seed function. Keep the rendered scene in the loading/ready presentation until the entire reload is complete. Do not reset all RAM cells in parallel, which can prevent block-RAM inference.

For PLAY, keep working registers private through all reads and validation. The COMMIT edge writes the optional tile edit and publishes the new snapshot. Once the next active image begins, RAM and snapshot are stable until the following vertical blank. Even a rejected edit may publish valid player motion. A frame overrun must suppress the write before returning to idle and raise a sticky fault. Gate writes with vertical blank, reset inactive, and the watchdog healthy. A loader failure leaves the loading presentation in place until reset and reload.

## 5. Finite-state machines

### Session transitions

    RESET → LOAD(target READY) → READY
                               READY → LOAD(target PLAY) → PLAY
    PLAY → FALL or CLEAR → LOAD(target PLAY) → PLAY
    Any state → RESET when board reset is asserted

The initial reload makes READY deterministic. Reloading again on START keeps the same path used by retry. RESET overrides other events. At each PLAY commit, FALL has priority over CLEAR if both flags are asserted. Terminal modes freeze physics and edits immediately. Menu transitions and loader starts use vertical blanking.

| Current | Event or guard | Next | Action |
|---|---|---|---|
| RESET | SW[9] held or clock unavailable | RESET | Disable game writes and clear pending events, watchdog and session registers. |
| RESET | Clock stable, reset released, frame_tick | LOAD | Set destination READY, reset loader address and start loading in blanking. |
| LOAD | Address 0–1198 write accepted | LOAD | Increment loader address. Flush game button events. |
| LOAD | Address 1199 write accepted | READY or PLAY | Publish destination, spawn pose, stock zero, and initial reticle data. |
| READY | frame_tick with fresh ACTION | LOAD | Set destination PLAY and start a full reload. Consume ACTION. |
| PLAY | frame_tick and sequencer idle | PLAY | Capture inputs and launch one transaction. |
| PLAY | Commit with fall | FALL | Publish fall pose and RETRY prompt. Discard edit. |
| PLAY | Commit with exit and no fall | CLEAR | Publish final pose and CLEAR prompt. Discard edit. |
| PLAY | Commit without terminal event | PLAY | Publish pose, reticle and stock. Apply any validated edit. |
| FALL or CLEAR | frame_tick with fresh ACTION | LOAD | Restore the initial world using destination PLAY. |
| Any | Reset asserted | RESET | Abort updates and cancel writes. Reload after release. |
| Any | No applicable event | Same | Hold session mode. |

On a sticky watchdog fault, hold the current presentation and reject session progress until RESET. If the display needs additional diagnostic output, reserve one LED for the fault and the others for a frame heartbeat, active session code, and successful edit pulse stretched for visibility.

### PLAY update sequencer

Non-read stages take one clock each unless the implementation’s measured cycle bound specifies otherwise. Use one outstanding RAM read. Carry the active phase, corner index and substep count until the matching response. Each signed address is checked before any request.

| State | Operation | Next |
|---|---|---|
| IDLE | Wait for the session’s frame launch | SAMPLE on launch |
| SAMPLE | Copy the already captured frame inputs into working registers and initialize the support probe | PROBE |
| PROBE | Build address for next leading corner. Apply boundary rule locally if outside map. | READ_WAIT on issued read, or RESOLVE when all relevant corner results are known |
| READ_WAIT | Consume the matching synchronous read result | PROBE for another corner or RESOLVE for the current step |
| RESOLVE | Resolve support, X or Y step. Update candidate position or stop axis. Increment bounded substep counters. | PROBE for another step, TERMINAL after motion or immediate fall |
| TERMINAL | Evaluate fall and exit with final pose | COMMIT for terminal result, TOOL_REQ otherwise |
| TOOL_REQ | Derive target, check bounds, issue one read for in-range target | TOOL_CHECK when out of range, TOOL_WAIT otherwise |
| TOOL_WAIT | Capture returned tile | TOOL_CHECK |
| TOOL_CHECK | Evaluate legality and stage optional edit, stock and rendered reticle | COMMIT |
| COMMIT | Publish the snapshot and optional tile write on one edge | IDLE |
| Any active state | Reset, timeout, or unexpected end of blank | IDLE | 

The final transition cancels pending writes and latches a fault for timeout or unexpected end of blank. The motion pass needs at most 24 corner probes per update (2 for support, 6 for X and 16 for Y), plus one target probe. A three-clock per-probe implementation uses at most 75 clocks for those probes. Allocate the remainder of the 256-clock budget to state overhead, step resolution, and publication. Measure the worst case in simulation and assert the bound.

## 6. Verification and acceptance plan

Run self-checking SystemVerilog tests before programming the integrated image. Drive deterministic inputs against a small reference model or scoreboard for the map and inventory. Save the first failing seed and waveform. Use a full raster test for VGA timing and a shorter injected frame-tick harness for rapid game tests. Follow both with an integrated multi-frame run using actual raster timing.

| Test | Covers | Stimulus and pass condition |
|---|---|---|
| T01 Raster | R06 | Count 800 clocks/line, 525 lines/frame, 640 × 480 active pixels, and exact HS and VS windows. Check one blank-start tick per frame. Use colored corner pixels to catch RGB/blanking/sync alignment errors. |
| T02 Input | R01, R02, R03, R04 | Inject short bounces, a sustained press, two directions, simultaneous mode/action and an edge on consumption. Confirm filtering, one-shot behavior, neutral motion and defined event priority. |
| T03 Load/reset | R01, R07 | Reset during LOAD, mid-physics and immediately before an edit commit. Assert no stale write after reset and reproduce all 1,200 cells and initial registers after reload. |
| T04 Motion | R02 | Move into a wall, land on a seam, walk off an edge, hit a ceiling and press jump midair. Check position/velocity against the model and assert no penetration or out-of-range RAM access. |
| T05 Mining | R03 | Mine valid dirt, air, bedrock and out-of-range targets. Repeat the same target and force full stock. Check exact map and stock deltas and saturation behavior. |
| T06 Building | R04 | Place with stock, then try occupied, overlapping, reserved and out-of-bounds cells and zero stock. Confirm rejected edits are atomic. Walk onto a newly placed tile in the next update. |
| T07 End states | R01, R05 | Force overlap with the exit, fall past threshold, and inject both flags in the FSM test. Assert terminal freezes, fall priority, no terminal edit, and correct prompts. Hold ACTION across state changes, then release and retry. |
| T08 Integration | R01–R06 | Start from the original map and use only player inputs to mine, bridge and win. In a second run, walk into the pit and retry. Compare the visible tile, outline and stock to the same committed transaction. |
| T09 Ownership and deadline | R06, R07 | Assert every write is in vertical blank at a valid address. Assert at most one edit per PLAY frame and a stable snapshot during active video. Force a transaction timeout and check fault LED, write suppression and reset recovery. |
| T10 Compile and board | R06–R08 | Inspect pin assignments, PLL frequency, inferred RAM, unconstrained paths and setup/hold reports. Require timing closure on all defined clocks. Program a clean .sof and record ten minutes of stable display and three successful complete playthroughs. |

**Useful invariants**

- Whenever a PLAY edit commits, exactly one cell changes and stock changes by one in the opposite direction. During a run, dirt cells on the map plus stock remain equal to the original total.
- No game write occurs on reset, watchdog fault, active video, or a terminal gameplay commit.
- Every RAM request has an address between 0 and 1,199. A signed out-of-bounds coordinate never wraps into RAM.
- In steady state, every game update starts with a fresh snapshot and completes before the next active pixel. LOAD writes each address exactly once per successful reload.
- Cover every listed session transition, including reset from each mode. Use simulation assertions for the legal state set and an explicit reset path for illegal encodings.

**Board walkthrough.** Load the image by JTAG and check READY. Start, try both directions and jump, mine at least six blocks, then switch to BUILD and place forward from the near edge. Cross and reach CLEAR. Retry and confirm stock is zero and the original dirt patch is restored. Walk into the pit to reach RETRY. Reset once mid-play and confirm READY returns with VGA still synchronized. Record the Quartus version, selected device, clock reports, monitor used, and pass/fail results.

## 7. Seven-day build and decision gates

| Day | Work | Exit evidence |
|---|---|---|
| 1 | Set up Quartus, import board assignments, program a color-bar design and read controls on LEDs. | Real monitor locks to VGA and all mapped inputs respond. Save a known-good bitstream. |
| 2 | Implement raster tile address, read latency alignment, map seed, RAM loader and player rectangle. | Intended scene and corner markers appear. Read/write ordering and map checks pass. |
| 3 | Implement frame input, axis-resolved motion and collision. | Walk and jump on hardware. Collision tests pass and falling reaches the terminal threshold. |
| 4 | Implement mining, placement, inventory and target outline. | Demonstrate stock updates and a traversable constructed bridge. T05 and T06 pass. |
| 5 | Integrate READY, CLEAR, FALL and retry. Add basic HUD and prompts. | First full board win and reset walkthrough. Freeze feature scope. |
| 6 | Run integrated regression, review fitting and timing, exercise fault and reset, fix issues. | Timing closes and T01–T09 pass with recorded evidence. |
| 7 | Rebuild from clean sources, run board acceptance, package files and rehearse. | T10 passes and a second person can identify the controls and repeat the demo from the guide. |

If VGA remains blocked at the end of Day 1, start from the vendor reference output and add the tile pipeline after basic DAC output works. If the RAM infers registers, isolate the synchronous RAM template from reset and inspect the fitter report. If the combined gameplay path misses timing, register the RAM address and result logic, then remeasure the blanking budget. If the schedule slips, reduce display art to solid fills, a small bitmap font and simple outlines. Keep the mine–build–cross loop, clean retry, and board acceptance in the demo build.

## 8. Handoff checklist

Include the DE10-Standard top-level RTL, testbench or simulator commands, deterministic map seed, Quartus .qpf/.qsf/.sdc files, PLL sources or generation settings, .sof image, build instructions and board controls. Archive a passing simulation summary and the final timing and fitter reports. Mark any deviation from these design defaults in the README and in the demo test record.
