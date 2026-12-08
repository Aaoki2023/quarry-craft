module game_ctrl (
    input logic clk, video_reset, game_reset, frame_tick, vblank,
    input game_pkg::controls_t controls,
    input game_pkg::tile_t seed_tile, game_tile,
    output logic consume, flush, fault,
    output logic game_read, game_write,
    output logic [10:0] game_addr, seed_addr,
    output game_pkg::tile_t write_tile,
    output game_pkg::scene_t scene
);
    import game_pkg::*;
    typedef enum logic [3:0] {
        IDLE, PROBE, WAIT_TILE, RESOLVE, TERMINAL, TOOL_REQ,
        TOOL_WAIT, TOOL_CHECK, COMMIT
    } step_t;
    typedef enum logic [1:0] {SUPPORT, MOVE_X, MOVE_Y} axis_t;

    mode_t mode;
    step_t step;
    axis_t axis;
    scene_t working;
    controls_t captured;
    logic load_to_play, second_corner, blocked, edit;
    logic signed [3:0] remaining_x;
    logic [3:0] remaining_y;
    logic [7:0] elapsed;
    tile_t target_tile, edit_tile;
    logic [10:0] edit_addr;

    int px, py, probe_x, probe_y, probe_tx, probe_ty;
    int dx, dy, next_velocity, target_tx, target_ty;
    logic probe_in_bounds, target_in_bounds, legal, abort_update;

    assign consume = frame_tick;
    assign flush = mode == BOOT || mode == LOAD || game_reset;
    assign abort_update = !vblank || elapsed == 255;
    assign px = int'($signed(working.x));
    assign py = int'($signed(working.y));
    assign dx = remaining_x < 0 ? -1 : 1;
    assign dy = working.vy < 0 ? -1 : 1;

    always_comb begin
        probe_x = px + (second_corner ? PLAYER_W-1 : 0);
        probe_y = py + PLAYER_H;
        case (axis)
            MOVE_X: begin
                probe_x = px + (dx > 0 ? PLAYER_W : -1);
                probe_y = py + (second_corner ? PLAYER_H-1 : 0);
            end
            MOVE_Y: probe_y = py + (dy > 0 ? PLAYER_H : -1);
            default: begin end
        endcase
    end

    assign probe_tx = probe_x >>> 4;
    assign probe_ty = probe_y >>> 4;
    assign probe_in_bounds = inside_map(probe_tx, probe_ty);
    assign next_velocity = captured.jump && blocked ? -8 :
        (working.vy >= 8 ? 8 : int'($signed(working.vy)) + 1);
    assign target_tx = ((px + 6) >>> 4) + (working.face_right ? 1 : -1);
    assign target_ty = ((py + PLAYER_H - 1) >>> 4) + (working.build ? 1 : 0);
    assign target_in_bounds = inside_map(target_tx, target_ty);
    assign legal = target_in_bounds && (working.build ?
        (target_tile == AIR && working.stock != 0 &&
         !overlaps(px, py, PLAYER_W, PLAYER_H, target_tx*16, target_ty*16, 16, 16) &&
         !overlaps(target_tx*16, target_ty*16, 16, 16, 576, 352, 32, 32)) :
        (target_tile == DIRT && working.stock != 15));

    always_comb begin
        game_read = 0;
        game_write = 0;
        game_addr = 0;
        write_tile = AIR;
        if (vblank && !video_reset && !game_reset && !fault) begin
            if (mode == LOAD) begin
                game_write = 1;
                game_addr = seed_addr;
                write_tile = seed_tile;
            end else if (mode == PLAY && !abort_update) begin
                case (step)
                    PROBE: begin
                        game_read = probe_in_bounds;
                        game_addr = probe_in_bounds ? address(probe_tx, probe_ty) : 11'd0;
                    end
                    TOOL_REQ: begin
                        game_read = target_in_bounds;
                        game_addr = target_in_bounds ? address(target_tx, target_ty) : 11'd0;
                    end
                    COMMIT: begin
                        game_write = edit;
                        game_addr = edit_addr;
                        write_tile = edit_tile;
                    end
                    default: begin end
                endcase
            end
        end
    end

    function automatic scene_t spawn_scene(input logic playing, build);
        scene_t spawn;
        spawn = '0;
        if (playing) spawn.mode = PLAY;
        else spawn.mode = READY;
        spawn.x = SPAWN_X;
        spawn.y = SPAWN_Y;
        spawn.face_right = 1;
        spawn.build = build;
        spawn.target_x = 4;
        spawn.target_y = build ? 24 : 23;
        spawn.target_valid = playing;
        return spawn;
    endfunction

    always_ff @(posedge clk) begin
        if (video_reset) begin
            mode <= BOOT;
            scene <= '0;
            step <= IDLE;
            seed_addr <= 0;
            fault <= 0;
        end else if (game_reset) begin
            mode <= BOOT;
            step <= IDLE;
            seed_addr <= 0;
            fault <= 0;
            if (frame_tick)
                scene.mode <= BOOT;
        end else if (!fault) begin
            case (mode)
                BOOT, READY, FALL, CLEAR: begin
                    if (frame_tick && (mode == BOOT || controls.action)) begin
                        load_to_play <= mode != BOOT;
                        seed_addr <= 0;
                        mode <= LOAD;
                        scene.mode <= LOAD;
                    end
                end
                LOAD: begin
                    if (!vblank) begin
                        fault <= 1;
                    end else if (seed_addr == MAP_SIZE-1) begin
                        scene <= spawn_scene(load_to_play, controls.build);
                        if (load_to_play) mode <= PLAY;
                        else mode <= READY;
                    end else begin
                        seed_addr <= seed_addr + 1'b1;
                    end
                end
                PLAY: begin
                    if (step != IDLE)
                        elapsed <= elapsed + 1'b1;
                    if (step != IDLE && abort_update) begin
                        step <= IDLE;
                        fault <= 1;
                    end else begin
                        case (step)
                            IDLE: if (frame_tick) begin
                                captured <= controls;
                                working <= scene;
                                working.build <= controls.build;
                                if (controls.left != controls.right)
                                    working.face_right <= controls.right;
                                remaining_x <= controls.left == controls.right ? 0 :
                                    (controls.right ? 4'sd3 : -4'sd3);
                                axis <= SUPPORT;
                                second_corner <= 0;
                                edit <= 0;
                                edit_addr <= 0;
                                edit_tile <= AIR;
                                elapsed <= 0;
                                step <= PROBE;
                            end
                            PROBE: begin
                                if (probe_in_bounds) begin
                                    step <= WAIT_TILE;
                                end else begin
                                    blocked <= 1;
                                    step <= RESOLVE;
                                end
                            end
                            WAIT_TILE: begin
                                if (game_tile != AIR || second_corner) begin
                                    blocked <= game_tile != AIR;
                                    second_corner <= 0;
                                    step <= RESOLVE;
                                end else begin
                                    second_corner <= 1;
                                    step <= PROBE;
                                end
                            end
                            RESOLVE: begin
                                second_corner <= 0;
                                case (axis)
                                    SUPPORT: begin
                                        working.vy <= next_velocity;
                                        remaining_y <= next_velocity < 0 ? -next_velocity : next_velocity;
                                        if (remaining_x == 0) axis <= MOVE_Y;
                                        else axis <= MOVE_X;
                                        if (remaining_x == 0 && next_velocity == 0) step <= TERMINAL;
                                        else step <= PROBE;
                                    end
                                    MOVE_X: begin
                                        if (!blocked) begin
                                            working.x <= px + dx;
                                            remaining_x <= remaining_x - dx;
                                        end
                                        if (blocked || remaining_x == dx) begin
                                            axis <= MOVE_Y;
                                            if (remaining_y == 0) step <= TERMINAL;
                                            else step <= PROBE;
                                        end else begin
                                            step <= PROBE;
                                        end
                                    end
                                    MOVE_Y: begin
                                        if (blocked) begin
                                            working.vy <= 0;
                                            step <= TERMINAL;
                                        end else begin
                                            working.y <= py + dy;
                                            remaining_y <= remaining_y - 1'b1;
                                            if (remaining_y == 1 || py + dy + PLAYER_H >= 464)
                                                step <= TERMINAL;
                                            else step <= PROBE;
                                        end
                                    end
                                    default: step <= TERMINAL;
                                endcase
                            end
                            TERMINAL: begin
                                if (py + PLAYER_H >= 464 ||
                                    overlaps(px, py, PLAYER_W, PLAYER_H, 576, 352, 32, 32)) begin
                                    working.mode <= py + PLAYER_H >= 464 ? FALL : CLEAR;
                                    working.target_valid <= 0;
                                    step <= COMMIT;
                                end else begin
                                    step <= TOOL_REQ;
                                end
                            end
                            TOOL_REQ: begin
                                working.target_x <= target_tx;
                                working.target_y <= target_ty;
                                working.target_valid <= target_in_bounds;
                                target_tile <= AIR;
                                if (target_in_bounds) step <= TOOL_WAIT;
                                else step <= TOOL_CHECK;
                            end
                            TOOL_WAIT: begin
                                target_tile <= game_tile;
                                step <= TOOL_CHECK;
                            end
                            TOOL_CHECK: begin
                                working.target_legal <= legal && !captured.action;
                                if (legal && captured.action) begin
                                    edit <= 1;
                                    edit_addr <= address(target_tx, target_ty);
                                    edit_tile <= working.build ? DIRT : AIR;
                                    working.stock <= working.build ?
                                        working.stock - 1'b1 : working.stock + 1'b1;
                                end
                                step <= COMMIT;
                            end
                            COMMIT: begin
                                scene <= working;
                                mode <= working.mode;
                                step <= IDLE;
                            end
                            default: begin
                                step <= IDLE;
                                fault <= 1;
                            end
                        endcase
                    end
                end
                default: mode <= BOOT;
            endcase
        end
    end
endmodule
