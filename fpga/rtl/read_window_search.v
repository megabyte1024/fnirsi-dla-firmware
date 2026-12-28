/*
 * SPDX-License-Identifier: MIT
 */

`timescale 1 ns / 1 ps

module read_window_search (
    input  wire         clk,
    input  wire         start,
    input  wire         memory_idle,
    input  wire         write_done,
    input  wire         read_done,
    input  wire         read_right,
    output reg          write_request = 1'b0,
    output reg          read_request = 1'b0,
    output reg          training_reset_n = 1'b1,
    output reg          clear = 1'b0,
    output reg          done = 1'b0,
    output reg  [5:0]   position = 6'd39,
    output reg  [5:0]   first = 6'd0,
    output reg  [4:0]   count = 5'd0
);

  localparam [5:0] FIRST_POSITION = 6'd28;
  localparam [5:0] LAST_POSITION = 6'd51;
  localparam [5:0] PROVEN_POSITION = 6'd39;
  localparam [7:0] LAST_TURN = 8'd255;
  localparam [7:0] RESET_ENDS = 8'd127;
  localparam [7:0] SETTLED = 8'd255;

  localparam [2:0] IDLE = 3'd0, SETTLE = 3'd1, WRITE = 3'd2, READ = 3'd3, JUDGE = 3'd4, NEXT = 3'd5, CHOOSE = 3'd6;

  reg  [2:0]  state = IDLE;
  reg  [7:0]  timer = 8'd0;
  reg  [7:0]  turn = 8'd0;
  reg         chosen = 1'b0;
  reg         position_right = 1'b0;
  reg  [5:0]  run_first = 6'd0;
  reg  [4:0]  run_count = 5'd0;

  always @(posedge clk) begin
    done <= 1'b0;
    case (state)
      IDLE:
        if (start) begin
          first <= 6'd0;
          count <= 5'd0;
          chosen <= 1'b0;
          position <= FIRST_POSITION;
          run_count <= 5'd0;
          timer <= 8'd0;
          state <= SETTLE;
        end

      SETTLE: begin
        training_reset_n <= timer >= RESET_ENDS;
        clear <= timer != SETTLED;
        turn <= 8'd0;
        if (timer != SETTLED) begin
          timer <= timer + 8'd1;
        end else if (memory_idle) begin
          done <= chosen;
          state <= chosen ? IDLE : WRITE;
        end
      end

      WRITE: begin
        write_request <= !write_done;
        if (write_done) state <= READ;
      end

      READ: begin
        read_request <= !read_done;
        if (read_done) begin
          turn <= turn + 8'd1;
          position_right <= read_right;
          state <= read_right && turn != LAST_TURN ? WRITE : JUDGE;
        end
      end

      JUDGE: begin
        if (run_count == 5'd0) run_first <= position;
        run_count <= position_right ? run_count + 5'd1 : 5'd0;
        state <= NEXT;
      end

      NEXT: begin
        if (run_count > count) {first, count} <= {run_first, run_count};
        position <= position + 6'd1;
        timer <= 8'd0;
        state <= position == LAST_POSITION ? CHOOSE : SETTLE;
      end

      default: begin
        chosen <= 1'b1;
        position <= count == 5'd0 ? PROVEN_POSITION : first + {2'd0, count[4:1]} - {5'd0, !count[0]};
        timer <= 8'd0;
        state <= SETTLE;
      end
    endcase
  end

endmodule
