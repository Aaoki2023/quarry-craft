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
    output logic inv_open_table, inv_open_furnace,
    output logic inv_wear,
    output logic [1:0] inv_wear_amount,
    output game_pkg::item_t inv_add_item,
    output logic [6:0] inv_add_count,
    output logic [1:0] inv_dir,
    // mobs (MOB_INTERFACE.md)
    input logic hurt_en,
    input logic [4:0] hurt_amount,
    input logic mob_in_reach,
    output logic update_done,          // PLAY update committing this clock
    output logic attack_en,
    output logic [3:0] attack_damage,
    // snapshot
    output game_pkg::scene_t scene
);
    import game_pkg::*;

    typedef enum logic [4:0] {
        ST_IDLE, ST_SUP, ST_HEAD, ST_TP, ST_XP, ST_XR, ST_YP, ST_YR,
        ST_YSET, ST_TG, ST_ACT, ST_WR, ST_FELL, ST_FELL_CHK, ST_FELL_WR,
        ST_LEAF, ST_LEAF_CHK, ST_LEAF_WR, ST_COMMIT, ST_NEAR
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
    logic [3:0] pi;
    logic ph;
    tile_t res [5];
    tile_t sup_l, sup_r;
    int ptx, pty;
    logic p_in;

    // mining / placing / fighting
    logic [9:0] mine_prog;
    logic do_attack, do_wear;
    logic [1:0] wear_r;
    logic [3:0] attack_dmg_r;
    logic near_table, near_furnace;
    logic open_pulse, close_pulse;

    // health
    logic [4:0] health, hurt_pend, fall_pend;
    logic [4:0] invul;
    logic [3:0] flash;
    logic [7:0] regen_t;
    logic fall_en, respawn;
    logic [4:0] fall_amount;
    logic signed [14:0] fall_top;
    scene_t sc;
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
    logic [3:0] probe_last;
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
                probe_last = (sneak && supported) ? 4'd4 : 4'd2;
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
            // 3 x 3 around the body, looking for a crafting table or furnace
            ST_NEAR: begin
                ptx = cx - 1 + (pi >= 6 ? 2 : (pi >= 3 ? 1 : 0));
                pty = (pi == 0 || pi == 3 || pi == 6) ? hy :
                      ((pi == 1 || pi == 4 || pi == 7) ? fy : fy + 1);
                probe_last = 8;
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
    logic [9:0] frames;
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

    logic [9:0] prog;
    assign prog = (mine_addr == taddr && mine_prog != 0) ? mine_prog + 1'b1 : 10'd1;
    item_t drop;
    assign drop = can_harvest(tt, sel_item) ? drop_item(tt) : I_NONE;
    // swords wear twice as fast on blocks, other tools twice as fast in a fight
    logic [1:0] block_wear, hit_wear;
    assign block_wear = !is_tool(sel_item) ? 2'd0 : (tool_kind(sel_item) == 3 ? 2'd2 : 2'd1);
    assign hit_wear = !is_tool(sel_item) ? 2'd0 : (tool_kind(sel_item) == 3 ? 2'd1 : 2'd2);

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
                ST_SUP, ST_HEAD, ST_XP, ST_YP, ST_TG, ST_FELL, ST_LEAF, ST_NEAR: begin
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
        inv_wear = 0;
        inv_wear_amount = wear_r;
        inv_add_item = add_item_r;
        inv_add_count = add_count_r;
        attack_en = 0;
        attack_damage = attack_dmg_r;
        if (step == ST_COMMIT && !abort) begin
            inv_add = do_add;
            inv_use_one = do_use;
            inv_wear = do_wear;
            attack_en = do_attack;
        end
    end

    // menu commands are issued straight from the frame tick
    logic menu_tick;
    assign menu_tick = frame_tick && !video_reset && !game_reset && !fault;
    always_comb begin
        inv_open = open_pulse;
        inv_open_table = near_table;
        inv_open_furnace = near_furnace;
        inv_close = close_pulse;
        inv_click = 0;
        inv_move = 0;
        inv_dir = 0;
        if (menu_tick && (mode == M_INV || mode == M_FURN) && health != 0) begin
            if (controls.inv || controls.esc) inv_close = 1;
            else if (controls.nav_up) begin inv_move = 1; inv_dir = 0; end
            else if (controls.nav_down) begin inv_move = 1; inv_dir = 1; end
            else if (controls.nav_left) begin inv_move = 1; inv_dir = 2; end
            else if (controls.nav_right) begin inv_move = 1; inv_dir = 3; end
            else if (controls.use_press) inv_click = 1;
        end
    end

    always_comb begin
        scene = sc;
        scene.health = health;
        scene.hurt_flash = flash != 0;
    end

    // ------------------------------------------------ health
    // 20 half-hearts. Mob damage has 0.5 s of invulnerability after it, as in
    // Minecraft; falls hurt (blocks - 3); one half-heart heals every 4 s.
    logic alive_mode;
    int dmg;
    assign dmg = int'(invul == 0 ? hurt_pend : 5'd0) + int'(fall_pend);
    assign alive_mode = mode == M_PLAY || mode == M_INV || mode == M_FURN;
    always_ff @(posedge clk) begin
        if (video_reset || game_reset || respawn) begin
            health <= 20;
            hurt_pend <= 0;
            fall_pend <= 0;
            invul <= 0;
            flash <= 0;
            regen_t <= 0;
        end else begin
            if (hurt_en && invul == 0)
                hurt_pend <= (int'(hurt_pend) + int'(hurt_amount) > 20) ? 5'd20 : hurt_pend + hurt_amount;
            if (fall_en)
                fall_pend <= fall_amount;
            if (frame_tick && alive_mode && health != 0) begin
                hurt_pend <= 0;
                fall_pend <= 0;
                if (invul != 0) invul <= invul - 1'b1;
                if (flash != 0) flash <= flash - 1'b1;
                if ((invul == 0 && hurt_pend != 0) || fall_pend != 0) begin
                    health <= dmg >= int'(health) ? 5'd0 : health - 5'(dmg);
                    flash <= 4'd12;
                    regen_t <= 0;
                    if (invul == 0 && hurt_pend != 0) invul <= 5'd30;
                end else if (regen_t == 239) begin
                    regen_t <= 0;
                    if (health < 20) health <= health + 1'b1;
                end else
                    regen_t <= regen_t + 1'b1;
            end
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
            sc <= '0;
            sc.mode <= M_BOOT;
            sc.face_right <= 1;
            pi <= 0;
            ph <= 0;
            mine_prog <= 0;
            place_cd <= 0;
            vy <= 0;
            selected <= 0;
            anim <= 0;
            open_pulse <= 0;
            close_pulse <= 0;
            fall_en <= 0;
            respawn <= 0;
            near_table <= 0;
            near_furnace <= 0;
        end else if (abort) begin
            step <= ST_IDLE;
            fault <= 1;
        end else if (!fault) begin
            open_pulse <= 0;
            close_pulse <= 0;
            fall_en <= 0;
            respawn <= 0;
            if (busy_update) elapsed <= elapsed + 1'b1;
            case (mode)
                M_BOOT: if (frame_tick) begin
                    mode <= M_GEN;
                    sc.mode <= M_GEN;
                end
                M_GEN: if (gen_done) begin
                    mode <= M_TITLE;
                    sc.mode <= M_TITLE;
                    sc.gen_done <= 1;
                end
                M_TITLE: if (frame_tick) begin
                    if (controls.help) begin
                        mode <= M_HELP;
                        sc.mode <= M_HELP;
                        sc.help_from_title <= 1;
                    end else if (controls.use_press) begin
                        mode <= M_PLAY;
                        sc.mode <= M_PLAY;
                        lvl <= 0;
                        px <= 15'(SPAWN_COL*16 + 2);
                        py <= 15'(int'(spawn_row)*16 - PLAYER_H);
                        fall_top <= 15'(int'(spawn_row)*16 - PLAYER_H);
                        vy <= 0;
                        face <= 1;
                        sc.level <= 0;
                        sc.x <= 13'(SPAWN_COL*16 + 2);
                        sc.y <= 9'(int'(spawn_row)*16 - PLAYER_H);
                        sc.cam_x <= camera(15'(SPAWN_COL*16 + 2));
                        sc.face_right <= 1;
                        sc.selected <= 0;
                    end
                end
                M_HELP: if (frame_tick && (controls.help || controls.esc || controls.use_press)) begin
                    mode <= sc.help_from_title ? M_TITLE : M_PLAY;
                    sc.mode <= sc.help_from_title ? M_TITLE : M_PLAY;
                    sc.help_from_title <= 0;
                end
                M_INV, M_FURN: if (frame_tick) begin
                    if (health == 0) begin
                        close_pulse <= 1;
                        mode <= M_DEAD;
                        sc.mode <= M_DEAD;
                    end else if (controls.inv || controls.esc) begin
                        mode <= M_PLAY;
                        sc.mode <= M_PLAY;
                    end
                end
                M_DEAD: if (frame_tick && controls.use_press) begin
                    respawn <= 1;
                    mode <= M_PLAY;
                    sc.mode <= M_PLAY;
                    lvl <= 0;
                    px <= 15'(SPAWN_COL*16 + 2);
                    py <= 15'(int'(spawn_row)*16 - PLAYER_H);
                    fall_top <= 15'(int'(spawn_row)*16 - PLAYER_H);
                    vy <= 0;
                    mine_prog <= 0;
                    sc.level <= 0;
                    sc.x <= 13'(SPAWN_COL*16 + 2);
                    sc.y <= 9'(int'(spawn_row)*16 - PLAYER_H);
                    sc.cam_x <= camera(15'(SPAWN_COL*16 + 2));
                    sc.target_valid <= 0;
                end
                M_PLAY: begin
                    case (step)
                        ST_IDLE: if (frame_tick) begin
                            if (health == 0) begin
                                mode <= M_DEAD;
                                sc.mode <= M_DEAD;
                                mine_prog <= 0;
                            end else if (controls.help) begin
                                mode <= M_HELP;
                                sc.mode <= M_HELP;
                                sc.help_from_title <= 0;
                                mine_prog <= 0;
                            end else if (controls.inv) begin
                                // look for a crafting table or furnace next to the player
                                mine_prog <= 0;
                                near_table <= 0;
                                near_furnace <= 0;
                                elapsed <= 0;
                                pi <= 0;
                                ph <= 0;
                                step <= ST_NEAR;
                            end else begin
                                cap <= controls;
                                if (controls.digit != 0) selected <= controls.digit - 1'b1;
                                sneak <= controls.down;
                                moved <= 0;
                                do_add <= 0;
                                do_use <= 0;
                                do_wear <= 0;
                                do_attack <= 0;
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
                            // highest point since last standing, for fall damage
                            if (is_solid(res[0]) || is_solid(res[1]) || py < fall_top)
                                fall_top <= py;
                            sup_l <= res[0];
                            sup_r <= res[1];
                            supported <= is_solid(res[0]) || is_solid(res[1]);
                            if (!lvl && cap.down_press &&
                                (res[0] == T_PASSAGE || res[1] == T_PASSAGE)) begin
                                lvl <= 1;
                                py <= 15'(CAVE_LAND_ROW*16 - PLAYER_H);
                                fall_top <= 15'(CAVE_LAND_ROW*16 - PLAYER_H);
                                vy <= 0;
                                step <= ST_TG;
                            end else if (lvl && cap.jump && res[2] == T_PASSAGE) begin
                                lvl <= 0;
                                py <= 15'(int'(up_row)*16 - PLAYER_H);
                                fall_top <= 15'(int'(up_row)*16 - PLAYER_H);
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
                                // landing: Minecraft fall damage = blocks fallen - 3
                                if (vy > 0 && ((int'(py) - int'(fall_top)) >>> 4) > 3) begin
                                    fall_en <= 1;
                                    fall_amount <= ((int'(py) - int'(fall_top)) >>> 4) - 3 > 20 ? 5'd20 :
                                                   5'(((int'(py) - int'(fall_top)) >>> 4) - 3);
                                end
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
                            attack_dmg_r <= attack_damage_of(sel_item);
                            if (cap.use_press && mob_in_reach) begin
                                // hit the mob in front instead of mining or placing
                                mine_prog <= 0;
                                do_attack <= 1;
                                do_wear <= hit_wear != 0;
                                wear_r <= hit_wear;
                            end else if (act_place) begin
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
                                        add_item_r <= drop;
                                        add_count_r <= 1;
                                        do_add <= drop != I_NONE;
                                        step <= ST_WR;
                                    end
                                    do_wear <= block_wear != 0;
                                    wear_r <= block_wear;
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
                        ST_NEAR: begin
                            if (ph == 0 && p_in) ph <= 1;
                            else begin
                                if (ph && game_tile == T_TABLE) near_table <= 1;
                                if (ph && game_tile == T_FURNACE) near_furnace <= 1;
                                if (pi == 8) begin
                                    pi <= 0;
                                    step <= ST_IDLE;
                                    open_pulse <= 1;
                                    // the furnace wins when both are nearby (as the
                                    // registered flags settle this cycle, test the tile too)
                                    if (near_furnace || (ph && game_tile == T_FURNACE)) begin
                                        mode <= M_FURN;
                                        sc.mode <= M_FURN;
                                    end else begin
                                        mode <= M_INV;
                                        sc.mode <= M_INV;
                                    end
                                    sc.at_table <= near_table || (ph && game_tile == T_TABLE);
                                end else
                                    pi <= pi + 1'b1;
                                ph <= 0;
                            end
                        end
                        ST_COMMIT: begin
                            step <= ST_IDLE;
                            if (moved) anim <= anim + 1'b1;
                            else anim <= 0;
                            sc.level <= lvl;
                            sc.x <= 13'(px);
                            sc.y <= 9'(py);
                            sc.cam_x <= camera(px);
                            sc.face_right <= face;
                            sc.walking <= moved;
                            sc.anim <= moved ? anim + 1'b1 : 3'd0;
                            sc.sneak <= sneak;
                            sc.target_x <= tgt_x;
                            sc.target_y <= tgt_y;
                            sc.target_valid <= tgt_valid;
                            sc.target_legal <= tgt_legal;
                            sc.crack <= crack;
                            sc.selected <= selected;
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
    assign update_done = mode == M_PLAY && step == ST_COMMIT;
endmodule
