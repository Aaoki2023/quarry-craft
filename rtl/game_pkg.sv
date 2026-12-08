package game_pkg;
    localparam int MAP_WIDTH = 40, MAP_HEIGHT = 30;
    localparam int MAP_SIZE = MAP_WIDTH * MAP_HEIGHT;
    localparam int PLAYER_W = 12, PLAYER_H = 14;
    localparam int SPAWN_X = 52, SPAWN_Y = 370;
    typedef logic [1:0] tile_t;
    localparam tile_t AIR = 0, DIRT = 1, STONE = 2;
    typedef enum logic [2:0] {BOOT, LOAD, READY, PLAY, FALL, CLEAR} mode_t;

    typedef struct packed {
        logic left, right, jump, action, build;
    } controls_t;

    typedef struct packed {
        mode_t mode;
        logic signed [10:0] x, y;
        logic signed [4:0] vy;
        logic face_right, build;
        logic [3:0] stock;
        logic signed [6:0] target_x, target_y;
        logic target_valid, target_legal;
    } scene_t;

    function automatic logic inside_map(input int tx, ty);
        return tx >= 0 && tx < MAP_WIDTH && ty >= 0 && ty < MAP_HEIGHT;
    endfunction

    function automatic logic [10:0] address(input int tx, ty);
        return (ty << 5) + (ty << 3) + tx;
    endfunction

    function automatic logic overlaps(
        input int ax, ay, aw, ah, bx, by, bw, bh
    );
        return ax < bx+bw && ax+aw > bx && ay < by+bh && ay+ah > by;
    endfunction
endpackage
