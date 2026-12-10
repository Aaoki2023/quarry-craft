// Session FSM and once-per-frame update sequencer.
// All tile RAM traffic of a PLAY update happens inside vertical blanking
// through one synchronous read/write port; the snapshot is published at
// COMMIT, so the renderer sees one consistent world per frame.
module game_ctrl (
    input logic clk, video_reset, game_reset, frame_tick, vblank,
    input game_pkg::controls_t controls,
    output logic consume, fault,
    // tile RAM game port
    output logic game_read, game_write,
    output game_pkg::addr_t game_addr,
    output game_pkg::tile_t write_tile,
    input game_pkg::tile_t game_tile,
    // world generator
    output logic gen_start,
    input logic gen_busy, gen_done,
    input logic [4:0] spawn_row,
    input logic [game_pkg::NUM_CAVES-1:0][8:0] ent_x,
    input logic [game_pkg::NUM_CAVES-1:0][4:0] ent_row,
    // inventory
    input game_pkg::item_t sel_item,
    output logic inv_add, inv_use_one, inv_open, inv_close, inv_click, inv_move,
    output game_pkg::item_t inv_add_item,
    output logic [6:0] inv_add_count,
    output logic [1:0] inv_dir,
    // snapshot
    output game_pkg::scene_t scene
);
    import game_pkg::*;

    typedef enum logic [4:0] {
        ST_IDLE, ST_SUP, ST_HEAD, ST_TP, ST_XP, ST_XR, ST_YP, ST_YR,
        ST_YSET, ST_TG, ST_ACT, ST_WR, ST_FELL, ST_FELL_CHK, ST_FELL_WR,
        ST_LEAF, ST_LEAF_CHK, ST_LEAF_WR, ST_COMMIT
    } step_t;

    localparam int WATCHDOG = 3000;

    step_t step;
    mode_t mode;
    controls_t cap;
    logic [11:0] elapsed;

    // working player state
    logic lvl;
    logic signed [14:0] px, py;
    logic signed [4:0] vy;
    logic face, sneak, supported, moved;
    logic [2:0] anim;
    logic [1:0] xrem;
    logic signed [1:0] xdir;
    logic [3:0] yrem;
    logic [3:0] selected;

    // probes
    logic [2:0] pi;
    logic ph;
    tile_t res [5];
    tile_t sup_l, sup_r;
    int ptx, pty;
    logic p_in;

    // mining / placing
    logic [5:0] mine_prog;
    addr_t mine_addr;
    logic [2:0] place_cd;
    addr_t wr_addr_r;
    tile_t wr_tile_r;
    logic do_add, do_use;
    item_t add_item_r;
    logic [6:0] add_count_r;
    logic signed [9:0] tgt_x;
    logic signed [5:0] tgt_y;
    logic tgt_valid, tgt_legal;
    logic [1:0] crack;

    // tree felling
    logic signed [9:0] fell_x;
    logic signed [5:0] fell_y, top_y;
    logic [6:0] fell_n;
    item_t fell_item;
    logic [2:0] leaf_dx, leaf_dy;

    assign consume = frame_tick;

    // ------------------------------------------------ derived positions
    int cx, fy, hy, fdir;
    assign cx = (int'(px) + 6) >>> 4;
    assign fy = (int'(py) + PLAYER_H - 1) >>> 4;
    assign hy = int'(py) >>> 4;
    assign fdir = face ? 1 : -1;

    // ------------------------------------------------ probe addresses
    logic [2:0] probe_last;
    always_comb begin
        ptx = 0;
        pty = 0;
        probe_last = 0;
        case (step)
            ST_SUP: begin
                ptx = (int'(px) + (pi[0] ? PLAYER_W-1 : 0)) >>> 4;
                pty = (int'(py) + PLAYER_H) >>> 4;
                probe_last = 1;
            end
            ST_HEAD: begin
                ptx = cx;
                pty = hy - 1;
            end
            ST_XP: begin
                if (pi < 3) begin
                    ptx = (xdir > 0 ? int'(px) + PLAYER_W : int'(px) - 1) >>> 4;
                    pty = (int'(py) + (pi == 0 ? 0 : (pi == 1 ? 14 : PLAYER_H-1))) >>> 4;
                end else begin
                    ptx = (int'(px) + int'(xdir) + (pi == 4 ? PLAYER_W-1 : 0)) >>> 4;
                    pty = (int'(py) + PLAYER_H) >>> 4;
                end
                probe_last = (sneak && supported) ? 3'd4 : 3'd2;
            end
            ST_YP: begin
                ptx = (int'(px) + (pi[0] ? PLAYER_W-1 : 0)) >>> 4;
                pty = (vy < 0 ? int'(py) - 1 : int'(py) + PLAYER_H) >>> 4;
                probe_last = 1;
            end
            ST_TG: begin
                ptx = cx + fdir;
                pty = pi == 0 ? fy : (pi == 1 ? hy : fy + 1);
                probe_last = 2;
            end
            ST_FELL: begin
                ptx = int'(fell_x);
                pty = int'(fell_y);
            end
            ST_LEAF: begin
                ptx = int'(fell_x) + int'(leaf_dx) - 2;
                pty = int'(top_y) + int'(leaf_dy) - 2;
            end
            default: begin end
        endcase
        p_in = in_world(ptx, pty);
    end

    // ------------------------------------------------ action decision
    logic placing, legal_place, legal_mine, act_place;
    logic [1:0] ti_place, ti_mine, ti;
    int ttx, tty;
    tile_t tt;
    logic [5:0] frames;
    addr_t taddr;
    always_comb begin
        placing = is_block_item(sel_item);
        if (sneak) begin
            ti_place = 2;
            ti_mine = 2;
        end else begin
            ti_place = res[0] == T_AIR ? 2'd0 : (res[1] == T_AIR ? 2'd1 : 2'd0);
            // body-height blocks first, otherwise dig the ground in front
            ti_mine = res[0] != T_AIR ? 2'd0 : (res[1] != T_AIR ? 2'd1 : 2'd2);
        end
        ttx = cx + fdir;
        tty = ti_place == 1 ? hy : (ti_place == 2 ? fy + 1 : fy);
        legal_place = placing && in_world(ttx, tty) && res[ti_place] == T_AIR &&
            !overlaps(int'(px), int'(py), PLAYER_W, PLAYER_H, ttx*16, tty*16, 16, 16);
        act_place = legal_place;
        ti = act_place ? ti_place : ti_mine;
        tty = ti == 1 ? hy : (ti == 2 ? fy + 1 : fy);
        tt = res[ti];
        frames = mine_frames(tt, sel_item);
        legal_mine = in_world(ttx, tty) && frames != 0;
        taddr = tile_addr(lvl, ttx, tty);
    end

    logic [5:0] prog;
    assign prog = (mine_addr == taddr && mine_prog != 0) ? mine_prog + 1'b1 : 6'd1;

    // up-teleport destination: surface row of the nearest entrance
    logic [4:0] up_row;
    always_comb begin
        up_row = spawn_row;
        for (int k = 0; k < NUM_CAVES; k++)
            if (cx >= int'(ent_x[k]) - 2 && cx <= int'(ent_x[k]) + 2)
                up_row = ent_row[k];
    end

    // ------------------------------------------------ RAM port
    logic busy_update, abort;
    assign busy_update = step != ST_IDLE;
    assign abort = busy_update && (!vblank || elapsed == WATCHDOG);

    always_comb begin
        game_read = 0;
        game_write = 0;
        game_addr = '0;
        write_tile = T_AIR;
        if (vblank && !video_reset && !game_reset && !fault && !abort) begin
            case (step)
                ST_SUP, ST_HEAD, ST_XP, ST_YP, ST_TG, ST_FELL, ST_LEAF: begin
                    game_read = ph == 0 && p_in;
                    game_addr = tile_addr(lvl, ptx, pty);
                end
                ST_WR, ST_FELL_WR, ST_LEAF_WR: begin
                    game_write = 1;
                    game_addr = wr_addr_r;
                    write_tile = wr_tile_r;
                end
                default: begin end
            endcase
        end
    end

    // ------------------------------------------------ inventory commands
    always_comb begin
        inv_add = 0;
        inv_use_one = 0;
        inv_add_item = add_item_r;
        inv_add_count = add_count_r;
        if (step == ST_COMMIT && !abort) begin
            inv_add = do_add;
            inv_use_one = do_use;
        end
    end

    // menu commands are issued straight from the frame tick
    logic menu_tick;
    assign menu_tick = frame_tick && !video_reset && !game_reset && !fault;
    always_comb begin
        inv_open = 0;
        inv_close = 0;
        inv_click = 0;
        inv_move = 0;
        inv_dir = 0;
        if (menu_tick && mode == M_PLAY && controls.inv)
            inv_open = 1;
        if (menu_tick && mode == M_INV) begin
            if (controls.inv || controls.esc) inv_close = 1;
            else if (controls.nav_up) begin inv_move = 1; inv_dir = 0; end
            else if (controls.nav_down) begin inv_move = 1; inv_dir = 1; end
            else if (controls.nav_left) begin inv_move = 1; inv_dir = 2; end
            else if (controls.nav_right) begin inv_move = 1; inv_dir = 3; end
            else if (controls.use_press) inv_click = 1;
        end
    end

    assign gen_start = mode == M_BOOT && frame_tick && !video_reset && !game_reset;

    // ------------------------------------------------ probe step helper
    task automatic probe_advance(input step_t done_step);
        if (pi == probe_last) begin
            pi <= 0;
            step <= done_step;
        end else
            pi <= pi + 1'b1;
        ph <= 0;
    endtask

    function automatic logic [12:0] camera(input logic signed [14:0] x);
        int c;
        c = int'(x) + 6 - VIEW_W/2;
        if (c < 0) c = 0;
        if (c > CAM_MAX) c = CAM_MAX;
        return 13'(c);
    endfunction

    logic signed [4:0] vy_next;
    always_comb begin
        if (cap.jump || cap.jump_held) begin
            if (supported) vy_next = -5'sd7;
            else vy_next = vy >= 8 ? 5'sd8 : vy + 1'b1;
        end else
            vy_next = vy >= 8 ? 5'sd8 : vy + 1'b1;
    end

    // ------------------------------------------------ sequencer
    always_ff @(posedge clk) begin
        if (video_reset || game_reset) begin
            mode <= M_BOOT;
            step <= ST_IDLE;
            fault <= 0;
            scene <= '0;
            scene.mode <= M_BOOT;
            scene.face_right <= 1;
            pi <= 0;
            ph <= 0;
            mine_prog <= 0;
            place_cd <= 0;
            vy <= 0;
            selected <= 0;
            anim <= 0;
        end else if (abort) begin
            step <= ST_IDLE;
            fault <= 1;
        end else if (!fault) begin
            if (busy_update) elapsed <= elapsed + 1'b1;
            case (mode)
                M_BOOT: if (frame_tick) begin
                    mode <= M_GEN;
                    scene.mode <= M_GEN;
                end
                M_GEN: if (gen_done) begin
                    mode <= M_TITLE;
                    scene.mode <= M_TITLE;
                    scene.gen_done <= 1;
                end
                M_TITLE: if (frame_tick) begin
                    if (controls.help) begin
                        mode <= M_HELP;
                        scene.mode <= M_HELP;
                        scene.help_from_title <= 1;
                    end else if (controls.use_press) begin
                        mode <= M_PLAY;
                        scene.mode <= M_PLAY;
                        lvl <= 0;
                        px <= 15'(SPAWN_COL*16 + 2);
                        py <= 15'(int'(spawn_row)*16 - PLAYER_H);
                        vy <= 0;
                        face <= 1;
                        scene.level <= 0;
                        scene.x <= 13'(SPAWN_COL*16 + 2);
                        scene.y <= 9'(int'(spawn_row)*16 - PLAYER_H);
                        scene.cam_x <= camera(15'(SPAWN_COL*16 + 2));
                        scene.face_right <= 1;
                        scene.selected <= 0;
                    end
                end
                M_HELP: if (frame_tick && (controls.help || controls.esc || controls.use_press)) begin
                    mode <= scene.help_from_title ? M_TITLE : M_PLAY;
                    scene.mode <= scene.help_from_title ? M_TITLE : M_PLAY;
                    scene.help_from_title <= 0;
                end
                M_INV: if (frame_tick && (controls.inv || controls.esc)) begin
                    mode <= M_PLAY;
                    scene.mode <= M_PLAY;
                end
                M_PLAY: begin
                    case (step)
                        ST_IDLE: if (frame_tick) begin
                            if (controls.help) begin
                                mode <= M_HELP;
                                scene.mode <= M_HELP;
                                scene.help_from_title <= 0;
                                mine_prog <= 0;
                            end else if (controls.inv) begin
                                mode <= M_INV;
                                scene.mode <= M_INV;
                                mine_prog <= 0;
                            end else begin
                                cap <= controls;
                                if (controls.digit != 0) selected <= controls.digit - 1'b1;
                                sneak <= controls.down;
                                moved <= 0;
                                do_add <= 0;
                                do_use <= 0;
                                elapsed <= 0;
                                pi <= 0;
                                ph <= 0;
                                step <= ST_SUP;
                            end
                        end
                        // -------- support under both feet corners
                        ST_SUP: begin
                            if (ph == 0 && p_in) ph <= 1;
                            else begin
                                res[pi] <= ph ? game_tile : T_BEDROCK;
                                probe_advance(lvl && cap.jump ? ST_HEAD : ST_TP);
                            end
                        end
                        ST_HEAD: begin
                            if (ph == 0 && p_in) ph <= 1;
                            else begin
                                res[2] <= ph ? game_tile : T_BEDROCK;
                                probe_advance(ST_TP);
                            end
                        end
                        // -------- teleports, velocity, horizontal setup
                        ST_TP: begin
                            sup_l <= res[0];
                            sup_r <= res[1];
                            supported <= is_solid(res[0]) || is_solid(res[1]);
                            if (!lvl && cap.down_press &&
                                (res[0] == T_PASSAGE || res[1] == T_PASSAGE)) begin
                                lvl <= 1;
                                py <= 15'(CAVE_LAND_ROW*16 - PLAYER_H);
                                vy <= 0;
                                step <= ST_TG;
                            end else if (lvl && cap.jump && res[2] == T_PASSAGE) begin
                                lvl <= 0;
                                py <= 15'(int'(up_row)*16 - PLAYER_H);
                                vy <= 0;
                                step <= ST_TG;
                            end else begin
                                // horizontal: the most recently pressed held key wins
                                if (cap.face_right ? cap.right : (cap.right && !cap.left)) begin
                                    xdir <= 1;
                                    face <= 1;
                                end else if (cap.left) begin
                                    xdir <= -1;
                                    face <= 0;
                                end else begin
                                    xdir <= 0;
                                    face <= cap.face_right;
                                end
                                xrem <= (cap.left || cap.right) ? (sneak ? 2'd1 : 2'd2) : 2'd0;
                                step <= (cap.left || cap.right) ? ST_XP : ST_YSET;
                            end
                        end
                        ST_XP: begin
                            if (ph == 0 && p_in) ph <= 1;
                            else begin
                                res[pi] <= ph ? game_tile : T_BEDROCK;
                                probe_advance(ST_XR);
                            end
                        end
                        ST_XR: begin
                            if (!is_solid(res[0]) && !is_solid(res[1]) && !is_solid(res[2]) &&
                                !(sneak && supported && !is_solid(res[3]) && !is_solid(res[4]))) begin
                                px <= px + 15'(xdir);
                                moved <= 1;
                                if (xrem == 1) begin
                                    xrem <= 0;
                                    step <= ST_YSET;
                                end else begin
                                    xrem <= xrem - 1'b1;
                                    step <= ST_XP;
                                end
                            end else
                                step <= ST_YSET;
                        end
                        ST_YSET: begin
                            vy <= vy_next;
                            yrem <= vy_next < 0 ? 4'(-vy_next) : 4'(vy_next);
                            step <= vy_next == 0 ? ST_TG : ST_YP;
                        end
                        // resolve one vertical pixel step
                        ST_YR: begin
                            if (is_solid(res[0]) || is_solid(res[1])) begin
                                vy <= 0;
                                step <= ST_TG;
                            end else begin
                                py <= py + (vy < 0 ? -15'sd1 : 15'sd1);
                                if (yrem == 1) step <= ST_TG;
                                else begin
                                    yrem <= yrem - 1'b1;
                                    step <= ST_YP;
                                end
                            end
                        end
                        ST_YP: begin
                            if (ph == 0 && p_in) ph <= 1;
                            else begin
                                res[pi] <= ph ? game_tile : T_BEDROCK;
                                probe_advance(ST_YR);
                            end
                        end
                        // -------- target tiles after motion
                        ST_TG: begin
                            if (ph == 0 && p_in) ph <= 1;
                            else begin
                                res[pi] <= ph ? game_tile : T_BEDROCK;
                                probe_advance(ST_ACT);
                            end
                        end
                        ST_ACT: begin
                            tgt_x <= 10'(ttx);
                            tgt_y <= 6'(tty);
                            tgt_valid <= in_world(ttx, tty) && (act_place || tt != T_AIR);
                            tgt_legal <= act_place || legal_mine;
                            crack <= 0;
                            if (place_cd != 0) place_cd <= place_cd - 1'b1;
                            step <= ST_COMMIT;
                            if (act_place) begin
                                // a tap places one block; holding never repeats,
                                // so a block that was just mined is not put back
                                mine_prog <= 0;
                                if (cap.use_press) begin
                                    wr_addr_r <= taddr;
                                    wr_tile_r <= tile_t'(sel_item);
                                    do_use <= 1;
                                    place_cd <= 3'd6;
                                    step <= ST_WR;
                                end
                            end else if (cap.use_held && legal_mine) begin
                                mine_addr <= taddr;
                                if (prog >= frames) begin
                                    mine_prog <= 0;
                                    wr_addr_r <= taddr;
                                    wr_tile_r <= T_AIR;
                                    if (is_tree(tt)) begin
                                        fell_x <= 10'(ttx);
                                        fell_y <= 6'(tty - 1);
                                        fell_n <= 1;
                                        fell_item <= drop_item(tt);
                                        step <= ST_FELL_WR;   // clear the cut log first
                                    end else begin
                                        add_item_r <= drop_item(tt);
                                        add_count_r <= 1;
                                        do_add <= drop_item(tt) != I_NONE;
                                        step <= ST_WR;
                                    end
                                end else begin
                                    mine_prog <= prog;
                                    crack <= prog*4 >= frames*3 ? 2'd3 :
                                             (prog*2 >= frames ? 2'd2 : (prog*4 >= frames ? 2'd1 : 2'd0));
                                end
                            end else
                                mine_prog <= 0;
                        end
                        ST_WR: step <= ST_COMMIT;
                        // -------- tree felling: walk up the trunk, then clear leaves
                        ST_FELL_WR: step <= ST_FELL;   // write happens in this state
                        ST_FELL: begin
                            if (ph == 0 && p_in) ph <= 1;
                            else begin
                                res[0] <= ph ? game_tile : T_BEDROCK;
                                ph <= 0;
                                step <= ST_FELL_CHK;
                            end
                        end
                        ST_FELL_CHK: begin
                            if (is_tree(res[0]) && fell_n < 12) begin
                                wr_addr_r <= tile_addr(lvl, int'(fell_x), int'(fell_y));
                                wr_tile_r <= T_AIR;
                                fell_n <= fell_n + 1'b1;
                                fell_y <= fell_y - 1'b1;
                                step <= ST_FELL_WR;
                            end else begin
                                top_y <= fell_y + 1'b1;
                                leaf_dx <= 0;
                                leaf_dy <= 0;
                                step <= ST_LEAF;
                            end
                        end
                        ST_LEAF: begin
                            if (ph == 0 && p_in) ph <= 1;
                            else begin
                                res[0] <= ph ? game_tile : T_BEDROCK;
                                ph <= 0;
                                step <= ST_LEAF_CHK;
                            end
                        end
                        ST_LEAF_CHK, ST_LEAF_WR: begin
                            if (step == ST_LEAF_CHK && is_leaves(res[0])) begin
                                wr_addr_r <= tile_addr(lvl, int'(fell_x) + int'(leaf_dx) - 2,
                                                       int'(top_y) + int'(leaf_dy) - 2);
                                wr_tile_r <= T_AIR;
                                step <= ST_LEAF_WR;
                            end else if (leaf_dx == 4 && leaf_dy == 4) begin
                                add_item_r <= fell_item;
                                add_count_r <= fell_n;
                                do_add <= 1;
                                step <= ST_COMMIT;
                            end else begin
                                if (leaf_dx == 4) begin
                                    leaf_dx <= 0;
                                    leaf_dy <= leaf_dy + 1'b1;
                                end else
                                    leaf_dx <= leaf_dx + 1'b1;
                                step <= ST_LEAF;
                            end
                        end
                        ST_COMMIT: begin
                            step <= ST_IDLE;
                            if (moved) anim <= anim + 1'b1;
                            else anim <= 0;
                            scene.level <= lvl;
                            scene.x <= 13'(px);
                            scene.y <= 9'(py);
                            scene.cam_x <= camera(px);
                            scene.face_right <= face;
                            scene.walking <= moved;
                            scene.anim <= moved ? anim + 1'b1 : 3'd0;
                            scene.sneak <= sneak;
                            scene.target_x <= tgt_x;
                            scene.target_y <= tgt_y;
                            scene.target_valid <= tgt_valid;
                            scene.target_legal <= tgt_legal;
                            scene.crack <= crack;
                            scene.selected <= selected;
                        end
                        default: begin
                            step <= ST_IDLE;
                            fault <= 1;
                        end
                    endcase
                end
                default: mode <= M_BOOT;
            endcase
        end
    end
endmodule
