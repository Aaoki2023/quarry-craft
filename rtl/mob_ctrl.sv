// Minecraft-style mobs on the surface level: zombie, skeleton, spider, creeper.
//
// Once per frame the lead pulses mob_go after game_ctrl has committed. The
// mobs then own the tile RAM game port (mob_read / mob_write / mob_addr, one
// access per clock, read data in game_tile one clock later) and the surface
// height table (height_col -> height_row one clock later) until mob_done.
// A watchdog ends the update after BUDGET clocks.
//
// Mobs live on level 0 only and never go underground: every tile at or below
// the original surface row counts as solid for them, so they walk over holes
// the player digs and never enter caves. While the player is in the caves the
// mobs freeze and nothing spawns.
//
// State bus format: see mob_render.sv.
module mob_ctrl #(
    parameter int BUDGET = 7900,
    parameter int SPAWN_FRAMES = 90
) (
    input logic clk, reset,
    input logic enable,                 // scene mode == PLAY
    input logic frame_tick,             // unused, kept for the contract
    input logic mob_go,
    input logic [12:0] player_x,
    input logic [8:0] player_y,
    input logic player_level,
    input logic player_face_right,
    input logic attack_en,
    input logic [3:0] attack_damage,
    input logic [4:0] game_tile,
    input logic [4:0] height_row,
    output logic mob_done,              // one-clock pulse: port released
    output logic mob_busy,              // high from mob_go until mob_done
    output logic mob_read, mob_write,
    output logic [14:0] mob_addr,
    output logic [4:0] mob_wtile,
    output logic [8:0] height_col,
    output logic mob_in_reach,
    output logic hurt_en,
    output logic [4:0] hurt_amount,
    output logic drop_en,
    output logic [5:0] drop_item,
    output logic [6:0] drop_count,
    output logic [239:0] mob_bus
);
    import game_pkg::*;
    localparam int MOBS = 6;
    localparam logic [1:0] ZOMBIE = 0, SKELETON = 1, SPIDER = 2, CREEPER = 3;
    localparam int FUSE_FRAMES = 90;    // 1.5 s

    function automatic int mob_w(input logic [1:0] k);
        return k == SPIDER ? 28 : 12;
    endfunction
    function automatic int mob_h(input logic [1:0] k);
        case (k)
            SPIDER: return 12;
            CREEPER: return 26;
            default: return 28;
        endcase
    endfunction
    function automatic logic [4:0] max_hp(input logic [1:0] k);
        return k == SPIDER ? 5'd16 : 5'd20;
    endfunction

    // ---------------- mob table
    logic act [MOBS];
    logic [1:0] kind [MOBS];
    logic [12:0] mx [MOBS];
    logic [8:0] my [MOBS];
    logic signed [4:0] mvy [MOBS];
    logic face [MOBS], moving [MOBS];
    logic [4:0] hp [MOBS];
    logic [3:0] flash [MOBS];
    logic [6:0] cool [MOBS], fuse [MOBS];
    logic [2:0] knock [MOBS];
    logic kdir [MOBS];
    logic signed [1:0] wdir [MOBS];

    // arrows
    logic aact [2], adir [2];
    logic [12:0] ax [2];
    logic [8:0] ay [2];
    logic [5:0] alife [2];

    logic [15:0] rng;
    logic [7:0] frame_count;
    always_ff @(posedge clk) begin
        if (reset) rng <= 16'hACE1;
        else rng <= {rng[14:0], rng[15] ^ rng[13] ^ rng[12] ^ rng[10]};
    end

    // ---------------- bus
    always_comb begin
        mob_bus = '0;
        for (int i = 0; i < MOBS; i++)
            mob_bus[32*i +: 32] = {act[i], kind[i], mx[i], my[i], face[i], flash[i] != 0,
                                   kind[i] == CREEPER && fuse[i] != 0 && fuse[i][3],
                                   moving[i] && frame_count[3], 3'b000};
        for (int j = 0; j < 2; j++)
            mob_bus[192 + 24*j +: 24] = {aact[j], ax[j], ay[j], adir[j]};
    end

    // ---------------- player reach (combinational on the committed table)
    int pcx, pcy;
    assign pcx = int'(player_x) + 6;
    assign pcy = int'(player_y) + 14;
    logic [2:0] reach_idx;
    logic reach_any;
    always_comb begin
        int gap, best, l, r, t, b;
        reach_any = 0;
        reach_idx = 0;
        best = 1000;
        for (int i = 0; i < MOBS; i++) begin
            l = int'(mx[i]);
            r = l + mob_w(kind[i]);
            t = int'(my[i]);
            b = t + mob_h(kind[i]);
            gap = player_face_right ? l - (int'(player_x) + 12) : int'(player_x) - r;
            if (act[i] && enable && !player_level &&
                gap <= 28 && (player_face_right ? r > pcx : l < pcx) &&
                b > int'(player_y) - 8 && t < int'(player_y) + 36 && gap < best) begin
                best = gap;
                reach_any = 1;
                reach_idx = 3'(i);
            end
        end
    end
    assign mob_in_reach = reach_any;

    // ---------------- sequencer
    typedef enum logic [4:0] {
        S_IDLE, S_ATTACK, S_SPAWN, S_SPAWN_H, S_MOB, S_SUP, S_XP, S_XR, S_YSET,
        S_YP, S_YR, S_MOB_END, S_ARROW, S_ARROW_RD, S_ARROW_R, S_EXPL, S_EXPL_CHK, S_EXPL_WR,
        S_DROP1, S_DROP2, S_DONE
    } state_t;
    state_t st;

    logic pend_attack;
    logic [2:0] pend_target;
    logic [3:0] pend_damage;
    logic [2:0] mi;                 // current mob
    logic aj;                       // current arrow
    logic [1:0] pi;
    logic ph;
    logic [12:0] spawn_timer;
    logic [8:0] spawn_col;
    logic [2:0] spawn_slot;
    logic [7:0] hurt_acc;
    logic [12:0] cycles;

    // working copy of the current mob
    logic [1:0] wk;
    logic [12:0] wx;
    logic [8:0] wy;
    logic signed [4:0] wvy;
    logic wface, wmoved, wsup, wblocked;
    logic signed [1:0] wdirx;
    logic [1:0] wrem;
    logic [3:0] yrem;
    logic [2:0] wknock;
    logic psolid [3];
    logic wsup_valid, climbing;

    // explosion
    logic expl_pend;
    logic signed [9:0] ex;
    logic signed [5:0] ey;
    logic signed [2:0] edx, edy;
    logic [4:0] etile;

    // drops
    logic [5:0] d1_item, d2_item;
    logic [1:0] d1_count, d2_count;

    // ---------------- probe address
    int ptx, pty, W, H;
    logic p_in;
    always_comb begin
        W = mob_w(wk);
        H = mob_h(wk);
        ptx = 0;
        pty = 0;
        case (st)
            S_SUP: begin
                ptx = (int'(wx) + (pi[0] ? W-1 : 0)) >>> 4;
                pty = (int'(wy) + H) >>> 4;
            end
            S_XP: begin
                ptx = (wdirx > 0 ? int'(wx) + W : int'(wx) - 1) >>> 4;
                pty = (int'(wy) + (pi == 0 ? 0 : (pi == 1 ? H/2 : H-1))) >>> 4;
            end
            S_YP: begin
                ptx = (int'(wx) + (pi[0] ? W-1 : 0)) >>> 4;
                pty = (wvy < 0 ? int'(wy) - 1 : int'(wy) + H) >>> 4;
            end
            S_ARROW_RD, S_ARROW_R: begin
                ptx = (int'(ax[aj]) + (adir[aj] ? 7 : 0)) >>> 4;
                pty = int'(ay[aj]) >>> 4;
            end
            S_EXPL, S_EXPL_CHK, S_EXPL_WR: begin
                ptx = int'(ex) + int'(edx);
                pty = int'(ey) + int'(edy);
            end
            default: begin end
        endcase
        p_in = ptx >= 0 && ptx < WORLD_W && pty >= 0 && pty < LEVEL_H;
    end

    // solid for mobs: real solids, the world edge, and anything underground
    logic vsolid;
    assign vsolid = !p_in || is_solid(game_tile) || pty >= int'(height_row);

    always_comb begin
        mob_read = 0;
        mob_write = 0;
        mob_addr = '0;
        mob_wtile = T_AIR;
        height_col = 9'(ptx < 0 ? 0 : (ptx > WORLD_W-1 ? WORLD_W-1 : ptx));
        if (st == S_SPAWN_H || st == S_SPAWN) height_col = spawn_col;
        case (st)
            S_ARROW_RD: begin
                mob_read = p_in;
                mob_addr = {1'b0, 9'(ptx), 5'(pty)};
            end
            S_SUP, S_XP, S_YP, S_EXPL: begin
                mob_read = ph == 0 && p_in;
                mob_addr = {1'b0, 9'(ptx), 5'(pty)};
            end
            S_EXPL_WR: begin
                mob_write = 1;
                mob_addr = {1'b0, 9'(ptx), 5'(pty)};
                mob_wtile = T_AIR;
            end
            default: begin end
        endcase
    end

    // AI for the mob being loaded
    int dxp, dyp, adx, ady;
    logic near;
    always_comb begin
        dxp = pcx - (int'(mx[mi]) + mob_w(kind[mi]) / 2);
        dyp = pcy - (int'(my[mi]) + mob_h(kind[mi]) / 2);
        adx = dxp < 0 ? -dxp : dxp;
        ady = dyp < 0 ? -dyp : dyp;
        near = !player_level && adx < 256 && ady < 160;
    end

    // drop counts 0-2
    function automatic logic [1:0] count3(input logic [1:0] r);
        return r == 2'd3 ? 2'd0 : r;
    endfunction

    logic contact;
    always_comb
        contact = !player_level &&
            overlaps(int'(wx) - 2, int'(wy) - 2, mob_w(wk) + 4, mob_h(wk) + 4,
                     int'(player_x), int'(player_y), PLAYER_W, PLAYER_H);

    int free_slot, free_arrow, count_active;
    always_comb begin
        free_slot = -1;
        count_active = 0;
        for (int i = MOBS-1; i >= 0; i--) begin
            if (!act[i]) free_slot = i;
            else count_active++;
        end
        free_arrow = !aact[0] ? 0 : (!aact[1] ? 1 : -1);
    end

    // explosion damage by distance (half-hearts)
    function automatic logic [4:0] blast(input int d);
        if (d < 24) return 5'd10;
        if (d < 40) return 5'd7;
        if (d < 56) return 5'd4;
        if (d < 72) return 5'd2;
        return 5'd0;
    endfunction

    task automatic probe_next(input logic [1:0] last, input state_t after);
        ph <= 0;
        if (pi == last) begin
            pi <= 0;
            st <= after;
        end else pi <= pi + 1'b1;
    endtask

    task automatic next_mob();
        if (mi == MOBS-1) begin
            aj <= 0;
            ph <= 0;
            st <= S_ARROW;
        end else begin
            mi <= mi + 1'b1;
            st <= S_MOB;
        end
    endtask

    always_ff @(posedge clk) begin
        mob_done <= 0;
        hurt_en <= 0;
        drop_en <= 0;
        if (attack_en && reach_any) begin
            pend_attack <= 1;
            pend_target <= reach_idx;
            pend_damage <= attack_damage;
        end
        if (reset) begin
            st <= S_IDLE;
            mob_busy <= 0;
            pend_attack <= 0;
            spawn_timer <= 0;
            frame_count <= 0;
            expl_pend <= 0;
            for (int i = 0; i < MOBS; i++) begin
                act[i] <= 0; kind[i] <= 0; mx[i] <= 0; my[i] <= 0; mvy[i] <= 0;
                face[i] <= 0; moving[i] <= 0; hp[i] <= 0; flash[i] <= 0; cool[i] <= 0;
                fuse[i] <= 0; knock[i] <= 0; kdir[i] <= 0; wdir[i] <= 0;
            end
            for (int j = 0; j < 2; j++) begin
                aact[j] <= 0; adir[j] <= 0; ax[j] <= 0; ay[j] <= 0; alife[j] <= 0;
            end
        end else begin
            if (st != S_IDLE) cycles <= cycles + 1'b1;
            if (st != S_IDLE && st != S_DONE && cycles >= BUDGET) begin
                st <= S_DONE;        // out of time: finish what is safe
                expl_pend <= 0;
            end else case (st)
                S_IDLE: if (mob_go) begin
                    mob_busy <= 1;
                    cycles <= 0;
                    hurt_acc <= 0;
                    d1_count <= 0;
                    d2_count <= 0;
                    frame_count <= frame_count + 1'b1;
                    if (!enable || player_level) st <= S_DONE;
                    else st <= S_ATTACK;
                end
                // -------- player hit from the previous frame
                S_ATTACK: begin
                    st <= S_SPAWN;
                    if (spawn_timer < 13'(SPAWN_FRAMES)) spawn_timer <= spawn_timer + 1'b1;
                    if (pend_attack) begin
                        pend_attack <= 0;
                        if (act[pend_target]) begin
                            if (pend_damage >= hp[pend_target]) begin
                                act[pend_target] <= 0;
                                case (kind[pend_target])
                                    ZOMBIE: begin d1_item <= I_ROTTEN_FLESH; d1_count <= count3(rng[1:0]); end
                                    SKELETON: begin
                                        d1_item <= I_BONE; d1_count <= count3(rng[1:0]);
                                        d2_item <= I_ARROW; d2_count <= count3(rng[3:2]);
                                    end
                                    SPIDER: begin d1_item <= I_STRING; d1_count <= count3(rng[1:0]); end
                                    default: begin d1_item <= I_GUNPOWDER; d1_count <= count3(rng[1:0]); end
                                endcase
                            end else begin
                                hp[pend_target] <= hp[pend_target] - 5'(pend_damage);
                                flash[pend_target] <= 4'd8;
                                knock[pend_target] <= 3'd5;
                                kdir[pend_target] <= player_face_right;
                                mvy[pend_target] <= -5'sd4;
                                fuse[pend_target] <= 0;
                            end
                        end
                    end
                end
                // -------- spawn one mob out of view
                S_SPAWN: begin
                    int pc, c;
                    pc = pcx >>> 4;
                    c = rng[8] ? pc + 24 + int'(rng[3:0]) : pc - 24 - int'(rng[3:0]);
                    if (c < 2 || c > WORLD_W-3)
                        c = rng[8] ? pc - 24 - int'(rng[3:0]) : pc + 24 + int'(rng[3:0]);
                    spawn_col <= 9'(c < 2 ? 2 : (c > WORLD_W-3 ? WORLD_W-3 : c));
                    spawn_slot <= 3'(free_slot);
                    if (spawn_timer >= 13'(SPAWN_FRAMES) && free_slot >= 0) begin
                        spawn_timer <= 0;
                        st <= S_SPAWN_H;
                    end else begin
                        mi <= 0;
                        st <= S_MOB;
                    end
                end
                S_SPAWN_H: begin
                    // height_col = spawn_col was presented last cycle and is still held
                    if (ph == 0) ph <= 1;
                    else begin
                        ph <= 0;
                        act[spawn_slot] <= 1;
                        kind[spawn_slot] <= rng[5:4];
                        mx[spawn_slot] <= {spawn_col, 4'd2};
                        my[spawn_slot] <= 9'(int'(height_row)*16 - mob_h(rng[5:4]));
                        mvy[spawn_slot] <= 0;
                        hp[spawn_slot] <= max_hp(rng[5:4]);
                        face[spawn_slot] <= int'(spawn_col)*16 < pcx;
                        flash[spawn_slot] <= 0;
                        cool[spawn_slot] <= 7'd30;
                        fuse[spawn_slot] <= 0;
                        knock[spawn_slot] <= 0;
                        wdir[spawn_slot] <= 0;
                        moving[spawn_slot] <= 0;
                        mi <= 0;
                        st <= S_MOB;
                    end
                end
                // -------- per-mob update
                S_MOB: begin
                    if (!act[mi]) next_mob();
                    else if (adx > 768) begin
                        act[mi] <= 0;                  // too far away: despawn
                        next_mob();
                    end else begin
                        int spd;
                        logic signed [1:0] d;
                        wk <= kind[mi];
                        wx <= mx[mi];
                        wy <= my[mi];
                        wvy <= mvy[mi];
                        wknock <= knock[mi];
                        wmoved <= 0;
                        wblocked <= 0;
                        d = 0;
                        spd = kind[mi] == SPIDER ? 2 : 1;
                        if (knock[mi] != 0) begin
                            d = kdir[mi] ? 2'sd1 : -2'sd1;
                            spd = 3;
                        end else if (kind[mi] == CREEPER && fuse[mi] != 0)
                            d = 0;
                        else if (near) begin
                            if (kind[mi] == SKELETON)
                                d = adx < 80 ? (dxp > 0 ? -2'sd1 : 2'sd1) :
                                    (adx > 128 ? (dxp > 0 ? 2'sd1 : -2'sd1) : 2'sd0);
                            else
                                d = adx < 6 ? 2'sd0 : (dxp > 0 ? 2'sd1 : -2'sd1);
                        end else
                            d = wdir[mi];
                        wdirx <= d;
                        wrem <= d == 0 ? 2'd0 : 2'(spd);
                        if (near) wface <= dxp > 0;
                        else if (d != 0) wface <= d > 0;
                        else wface <= face[mi];
                        pi <= 0;
                        ph <= 0;
                        wsup_valid <= 0;
                        climbing <= 0;
                        st <= S_SUP;
                    end
                end
                S_SUP: begin
                    if (ph == 0 && p_in) ph <= 1;
                    else begin
                        psolid[pi] <= ph ? vsolid : 1'b1;
                        probe_next(2'd1, S_XR);
                    end
                end
                // S_XR first evaluates support (pi == 0 path) then each x step
                S_XP: begin
                    if (ph == 0 && p_in) ph <= 1;
                    else begin
                        psolid[pi] <= ph ? vsolid : 1'b1;
                        probe_next(2'd2, S_XR);
                    end
                end
                S_XR: begin
                    if (!wsup_valid) begin
                        wsup <= psolid[0] || psolid[1];
                        wsup_valid <= 1;
                        st <= wrem != 0 ? S_XP : S_YSET;
                    end else if (!psolid[0] && !psolid[1] && !psolid[2]) begin
                        wx <= 13'(int'(wx) + int'(wdirx));
                        wmoved <= 1;
                        wrem <= wrem - 1'b1;
                        st <= wrem == 1 ? S_YSET : S_XP;
                    end else begin
                        wblocked <= 1;
                        st <= S_YSET;
                    end
                end
                S_YSET: begin
                    logic signed [4:0] v;
                    logic climb;
                    climb = wk == SPIDER && wblocked && wknock == 0;
                    if (climb) v = -5'sd2;                                       // climb the wall
                    else if (wblocked && wsup && wknock == 0) v = -5'sd6;        // hop up a block
                    else v = wvy >= 8 ? 5'sd8 : wvy + 1'b1;
                    wvy <= v;
                    climbing <= climb;
                    yrem <= v < 0 ? 4'(-v) : 4'(v);
                    pi <= 0;
                    ph <= 0;
                    st <= v == 0 ? S_MOB_END : S_YP;
                end
                S_YP: begin
                    if (ph == 0 && p_in) ph <= 1;
                    else begin
                        psolid[pi] <= ph ? vsolid : 1'b1;
                        probe_next(2'd1, S_YR);
                    end
                end
                S_YR: begin
                    if (psolid[0] || psolid[1]) begin
                        wvy <= 0;
                        st <= S_MOB_END;
                    end else begin
                        wy <= 9'(int'(wy) + (wvy < 0 ? -1 : 1));
                        if (yrem == 1) begin
                            st <= S_MOB_END;
                        end else begin
                            yrem <= yrem - 1'b1;
                            st <= S_YP;
                        end
                    end
                end
                S_MOB_END: begin
                    mx[mi] <= wx;
                    my[mi] <= wy;
                    mvy[mi] <= climbing ? 5'sd0 : wvy;
                    face[mi] <= wface;
                    moving[mi] <= wmoved;
                    if (flash[mi] != 0) flash[mi] <= flash[mi] - 1'b1;
                    if (knock[mi] != 0) knock[mi] <= knock[mi] - 1'b1;
                    if (cool[mi] != 0) cool[mi] <= cool[mi] - 1'b1;
                    if (rng[4:0] == 0) wdir[mi] <= rng[6:5] == 0 ? -2'sd1 : (rng[6:5] == 1 ? 2'sd1 : 2'sd0);
                    case (wk)
                        ZOMBIE, SPIDER: if (contact && cool[mi] == 0) begin
                            hurt_acc <= hurt_acc + (wk == ZOMBIE ? 8'd3 : 8'd2);
                            cool[mi] <= 7'd60;
                        end
                        SKELETON: if (near && cool[mi] == 0 && adx < 192 && ady < 40 && free_arrow >= 0) begin
                            aact[free_arrow] <= 1;
                            adir[free_arrow] <= dxp > 0;
                            ax[free_arrow] <= dxp > 0 ? wx + 13'd12 : wx - 13'd8;
                            ay[free_arrow] <= wy + 9'd12;
                            alife[free_arrow] <= 6'd60;
                            cool[mi] <= 7'd90 + 7'(rng[4:0]);
                        end
                        default: begin                    // creeper
                            if (!player_level && adx < 48 && ady < 40) begin
                                if (fuse[mi] == FUSE_FRAMES - 1) begin
                                    act[mi] <= 0;
                                    fuse[mi] <= 0;
                                    hurt_acc <= hurt_acc + 8'(blast(adx > ady ? adx : ady));
                                    if (!expl_pend) begin
                                        expl_pend <= 1;
                                        ex <= 10'((int'(wx) + 6) >>> 4);
                                        ey <= 6'((int'(wy) + 13) >>> 4);
                                    end
                                end else fuse[mi] <= fuse[mi] + 1'b1;
                            end else if (fuse[mi] != 0)
                                fuse[mi] <= fuse[mi] > 2 ? fuse[mi] - 7'd2 : 7'd0;
                        end
                    endcase
                    next_mob();
                end
                // -------- arrows: fly 4 px, stop on a solid tile or the player
                S_ARROW: begin
                    edx <= -3'sd2;
                    edy <= -3'sd2;
                    if (!aact[aj]) begin
                        if (aj) st <= expl_pend ? S_EXPL : S_DROP1;
                        else aj <= 1;
                    end else begin
                        ax[aj] <= adir[aj] ? ax[aj] + 13'd4 : ax[aj] - 13'd4;
                        st <= S_ARROW_RD;
                    end
                end
                S_ARROW_RD: st <= S_ARROW_R;      // tip tile read issued here
                S_ARROW_R: begin
                    alife[aj] <= alife[aj] - 1'b1;
                    if (!player_level && overlaps(int'(ax[aj]), int'(ay[aj]), 8, 2,
                            int'(player_x), int'(player_y), PLAYER_W, PLAYER_H)) begin
                        aact[aj] <= 0;
                        hurt_acc <= hurt_acc + 8'd2 + 8'(rng[1:0] == 3 ? 2'd2 : rng[1:0]);
                    end else if (!p_in || is_solid(game_tile) || alife[aj] <= 1)
                        aact[aj] <= 0;
                    if (aj) st <= expl_pend ? S_EXPL : S_DROP1;
                    else begin
                        aj <= 1;
                        st <= S_ARROW;
                    end
                end
                // -------- creeper crater (radius ~2 tiles, corners kept)
                S_EXPL: begin
                    if (ph == 0 && p_in) ph <= 1;
                    else begin
                        etile <= ph ? game_tile : T_BEDROCK;
                        ph <= 0;
                        st <= S_EXPL_CHK;
                    end
                end
                S_EXPL_CHK, S_EXPL_WR: begin
                    logic corner, last;
                    corner = (edx == 2 || edx == -2) && (edy == 2 || edy == -2);
                    last = edx == 2 && edy == 2;
                    if (st == S_EXPL_CHK && !corner && p_in && ptx > 0 && ptx < WORLD_W-1 &&
                        etile != T_AIR && etile != T_BEDROCK && etile != T_PASSAGE)
                        st <= S_EXPL_WR;
                    else if (last) begin
                        expl_pend <= 0;
                        st <= S_DROP1;
                    end else begin
                        if (edx == 2) begin
                            edx <= -3'sd2;
                            edy <= edy + 1'b1;
                        end else edx <= edx + 1'b1;
                        st <= S_EXPL;
                    end
                end
                // -------- drops and hurt, then release the port
                S_DROP1: begin
                    if (d1_count != 0) begin
                        drop_en <= 1;
                        drop_item <= d1_item;
                        drop_count <= 7'(d1_count);
                    end
                    st <= S_DROP2;
                end
                S_DROP2: begin
                    if (d2_count != 0) begin
                        drop_en <= 1;
                        drop_item <= d2_item;
                        drop_count <= 7'(d2_count);
                    end
                    st <= S_DONE;
                end
                S_DONE: begin
                    if (hurt_acc != 0) begin
                        hurt_en <= 1;
                        hurt_amount <= hurt_acc > 31 ? 5'd31 : 5'(hurt_acc);
                    end
                    hurt_acc <= 0;
                    d1_count <= 0;
                    d2_count <= 0;
                    mob_done <= 1;
                    mob_busy <= 0;
                    st <= S_IDLE;
                end
                default: st <= S_IDLE;
            endcase
        end
    end

endmodule
