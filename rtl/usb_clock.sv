/* Fractional clock divider, built from clock_to_beep.

The original divider toggles its output every counter_end+1 input clocks, so it
can only make 50 MHz / (2*(counter_end+1)): 12.5 MHz, 8.33 MHz, ... USB
low-speed needs 1.5 Mbit/s within 1.5%, and 12.5 MHz is 4% off, so a plain
counter cannot hit it.

This version adds NUMERATOR to an accumulator every input clock and subtracts
DENOMINATOR whenever it would overflow. Each overflow is one output tick, so
the average tick rate is exactly clock * NUMERATOR / DENOMINATOR.
	50 MHz * 6 / 25 = 12 MHz  ->  8 ticks per USB low-speed bit (1.5 MHz)
A tick is a one-clock enable pulse, not a new clock, so everything stays on the
50 MHz clock. The ticks are at most one input clock (20 ns) early or late,
which the keyboard's receiver absorbs because it re-locks on every edge.

beep is the same square wave as before (it flips on every tick), so
NUMERATOR = 1, DENOMINATOR = counter_end+1 behaves like clock_to_beep.
*/
module usb_clock_divider #(
	parameter int NUMERATOR = 6,
	parameter int DENOMINATOR = 25
)(
	input logic clock,
	input logic reset_switch,
	output logic tick,  // one clock wide, NUMERATOR/DENOMINATOR of the clocks on average
	output logic beep   // square wave at half the tick rate
);

	// the accumulator never reaches DENOMINATOR
	logic [$clog2(DENOMINATOR+1)-1:0] counter;

	always_ff @(posedge clock or posedge reset_switch) begin

		// reset function
		if (reset_switch) begin
			counter <= 'd0; // counter is 0
			tick <= 1'b0;
			beep <= 1'b0; // output 0

		end else begin
			// when adding would reach the end, wrap around and tick
			if (counter >= DENOMINATOR - NUMERATOR) begin
				counter <= counter + NUMERATOR - DENOMINATOR;
				tick <= 1'b1;
				beep <= ~beep; // flip the output flip flop
			end else begin
				counter <= counter + NUMERATOR; // add every positive clock edge
				tick <= 1'b0;
			end
		end
	end
endmodule
