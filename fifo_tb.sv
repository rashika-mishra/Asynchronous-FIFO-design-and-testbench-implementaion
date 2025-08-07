
//	initial begin
//		$dumpfile("async_fifo.wdb");
//		$dumpvars(0, top);
//	end

// Transaction Classes
//++++++++++++++++++++++++++++++++++++
class wr_tx;
	rand bit wr_en;
	rand bit [7:0] wdata;
	bit full;
	bit overflow; // Mapped to wr_error
	function void print();
		$display("wr_en = %0b, wdata = %0d, full = %0b, overflow = %b", wr_en, wdata, full, overflow);
	endfunction
endclass

class rd_tx;
	rand bit rd_en;
	bit [7:0] rdata;
	bit empty;
	bit underflow; // Mapped to rd_error
	function void print();
		$display("rd_en = %b, rdata = %0d, empty = %b, underflow = %b", rd_en, rdata, empty, underflow);
	endfunction
endclass

//++++++++++++++++++++++++++++++++++++
// Common Class
//++++++++++++++++++++++++++++++++++++
class fifo_common;
	static string testname;
	static mailbox gen2bfm_wr = new();
	static mailbox gen2bfm_rd = new();
	static int wr_count = 10;
	static int rd_count = 10; // Made equal for basic test
	static mailbox mon2sbd_wr = new();
	static mailbox mon2sbd_rd = new();
	static int match= 0; // Corrected from 'match'
	static int mis_matches = 0;
endclass

//++++++++++++++++++++++++++++++++++++
// Generator Classes
//++++++++++++++++++++++++++++++++++++
class wr_gen;
	wr_tx tx;
    localparam int FIFO_DEPTH = 16;
	task run();
		case (fifo_common::testname)
			"test_wr": begin
				$display("[GEN] Performing %0d write transactions", fifo_common::wr_count);
				write(fifo_common::wr_count);
			end
			"test_full": begin
				$display("[GEN] Performing FULL test (writing %0d items)", FIFO_DEPTH);
				write(FIFO_DEPTH);
			end
			"test_overflow": begin
				$display("[GEN] Performing OVERFLOW test (writing %0d items)", FIFO_DEPTH + 2);
				write(FIFO_DEPTH + 2);
			end
			default: begin
				$display("[GEN] Default test: Performing %0d writes", fifo_common::wr_count);
				write(fifo_common::wr_count);
			end
		endcase
	endtask

	task write(int count);
		repeat (count) begin
			tx = new();
			if (!tx.randomize() with { wr_en == 1; }) $error("Write Gen Randomization Failed!");
			fifo_common::gen2bfm_wr.put(tx);
		end
	endtask
endclass

class rd_gen;
	rd_tx tx;
    localparam int FIFO_DEPTH = 16;
	task run();
        wr_gen temp_wr_gen; // Declared at top of task scope

		case (fifo_common::testname)
			"test_wr": begin
				read(fifo_common::rd_count);
			end
            "test_full": begin
				read(FIFO_DEPTH);
			end
            "test_overflow": begin
				read(FIFO_DEPTH);
			end
			"test_underflow": begin
				$display("[GEN] Performing UNDERFLOW test");
				@(posedge top.pif.wr_clk);
				#20;
				temp_wr_gen = new();
				temp_wr_gen.write(5);
				read(7); 
			end
			default: read(fifo_common::rd_count);
		endcase
	endtask

	task read(int count);
		@(posedge top.pif.rd_clk);
		#50;
		repeat (count) begin
			tx = new();
			if (!tx.randomize() with { rd_en == 1; }) $error("Read Gen Randomization Failed!");
			fifo_common::gen2bfm_rd.put(tx);
		end
	endtask
endclass

//++++++++++++++++++++++++++++++++++++
// BFM Classes
//++++++++++++++++++++++++++++++++++++
class wr_bfm;
	wr_tx tx;
	virtual fifo_intf vif;
	task run();
		vif = top.pif;
		forever begin
			fifo_common::gen2bfm_wr.get(tx);
			drive_tx(tx);
		end
	endtask
	task drive_tx(wr_tx tx);
		@(posedge vif.wr_clk);
		if (tx.wr_en) begin
			vif.wr_en <= tx.wr_en;
			vif.wdata <= tx.wdata;
			@(posedge vif.wr_clk);
			vif.wr_en <= 0;
		end
	endtask
endclass

class rd_bfm;
	rd_tx tx;
	virtual fifo_intf vif;
	task run();
		vif = top.pif;
		forever begin
			fifo_common::gen2bfm_rd.get(tx);
			drive_tx(tx);
		end
	endtask
	task drive_tx(rd_tx tx);
		@(posedge vif.rd_clk);
		if (tx.rd_en) begin
			vif.rd_en <= tx.rd_en;
			@(posedge vif.rd_clk);
			vif.rd_en <= 0;
		end
	endtask
endclass

//++++++++++++++++++++++++++++++++++++
// Monitor Classes
//++++++++++++++++++++++++++++++++++++
class wr_mon;
	wr_tx tx;
	virtual fifo_intf vif;
	task run();
        vif = top.pif;
		forever begin
			@(posedge vif.wr_clk);
			if (vif.wr_en == 1) begin
				tx = new();
				tx.wr_en = vif.wr_en;
				tx.wdata = vif.wdata;
				tx.full = vif.full;
				tx.overflow = vif.overflow;
				fifo_common::mon2sbd_wr.put(tx);
				$display("[WR_MON] Detected Write:");
				tx.print();
			end
		end
	endtask
endclass

class rd_mon;
	rd_tx tx;
	virtual fifo_intf vif;
	task run();
        vif = top.pif;
		forever begin
			@(posedge vif.rd_clk);
			if (vif.rd_en == 1) begin
				tx = new();
				tx.rd_en = vif.rd_en;
				tx.rdata = vif.rdata;
				tx.empty = vif.empty;
				tx.underflow = vif.underflow;
				fifo_common::mon2sbd_rd.put(tx);
				$display("[RD_MON] Detected Read:");
				tx.print();
			end
		end
	endtask
endclass

//++++++++++++++++++++++++++++++++++++
// Scoreboard Class
//++++++++++++++++++++++++++++++++++++
class fifo_sbd;
	wr_tx data_q[$];
	task run();
		fork
			collect_writes();
			check_reads();
		join
	endtask
	task collect_writes();
		wr_tx wr_item;
		forever begin
			fifo_common::mon2sbd_wr.get(wr_item);
			if (wr_item.overflow == 0) begin
				data_q.push_back(wr_item);
				$display("[SBD] Queued write data: %0d. Queue size: %0d", wr_item.wdata, data_q.size());
			end
		end
	endtask
	task check_reads();
		rd_tx rd_item;
		wr_tx expected_item;
		forever begin
			fifo_common::mon2sbd_rd.get(rd_item);
			if (rd_item.underflow == 0) begin
				if (data_q.size() > 0) begin
					expected_item = data_q.pop_front();
					if (expected_item.wdata == rd_item.rdata) begin
						$display("[SBD] MATCH: Expected %0d, Got %0d", expected_item.wdata, rd_item.rdata);
						fifo_common::match++;
					end else begin
						$error("[SBD] MISMATCH: Expected %0d, Got %0d", expected_item.wdata, rd_item.rdata);
						fifo_common::mis_matches++;
					end
				end else begin
					$error("[SBD] Read from DUT, but scoreboard queue was empty!");
					fifo_common::mis_matches++;
				end
			end
		end
	endtask
endclass

//++++++++++++++++++++++++++++++++++++
// Agent & Environment Classes
//++++++++++++++++++++++++++++++++++++
class wr_agent;
	wr_gen gen; wr_bfm bfm; wr_mon mon;
	task run();
		gen = new(); bfm = new(); mon = new();
		fork 
            gen.run(); 
            bfm.run(); 
            mon.run(); 
        join_none
	endtask
endclass

class rd_agent;
	rd_gen gen; rd_bfm bfm; rd_mon mon;
	task run();
		gen = new(); bfm = new(); mon = new();
		fork 
            gen.run(); 
            bfm.run(); 
            mon.run(); 
        join_none
	endtask
endclass

class fifo_env;
	wr_agent wra; rd_agent rda; fifo_sbd sbd;
	task run();
		wra = new(); rda = new(); sbd = new();
		fork 
            wra.run(); 
            rda.run(); 
            sbd.run(); 
        join_none // <<< THIS IS THE FINAL FIX
	endtask
endclass

//++++++++++++++++++++++++++++++++++++
// Interface and Top Module
//++++++++++++++++++++++++++++++++++++
interface fifo_intf(input bit wr_clk, input bit rd_clk, rst);
	bit wr_en;
	bit rd_en;
	bit [7:0] wdata;
	bit [7:0] rdata;
	bit full;
	bit empty;
	bit overflow;
	bit underflow;
endinterface

module top;
	bit wr_clk, rd_clk, rst;
	fifo_intf pif(wr_clk, rd_clk, rst);
	fifo_env env = new();

	fifo dut(.wr_clk_i(pif.wr_clk), .rd_clk_i(pif.rd_clk), .rst_i(pif.rst),
			 .wr_en_i(pif.wr_en), .rd_en_i(pif.rd_en), .wdata_i(pif.wdata),
			 .rdata_o(pif.rdata), .full_o(pif.full), .empty_o(pif.empty),
			 .wr_error_o(pif.overflow), .rd_error_o(pif.underflow));

	initial wr_clk = 0;
	always #5 wr_clk = ~wr_clk; // 100 MHz

	initial rd_clk = 0;
	always #7 rd_clk = ~rd_clk; // ~71.4 MHz

	initial begin
		rst = 1;
		repeat (2) @(posedge pif.wr_clk);
		rst = 0;
	end

	initial begin
        // Using hard-coded test selection
        fifo_common::testname = "test_overflow";
		
		$display("Starting test (hard-coded): %s", fifo_common::testname);
		env.run();
	end

	initial begin
		#20000; // Increased timeout for longer tests
		$display("\n------------------------------------");
		$display("SIMULATION FINISHED (Timeout)");
		$display("Test Name: %s", fifo_common::testname);
		$display("Final Scoreboard Counts:");
		$display("Matches    = %0d", fifo_common::match);
		$display("Mismatches = %0d", fifo_common::mis_matches);
		$display("------------------------------------");
		$finish;
	end

	initial begin
		$dumpfile("async_fifo.wdb");
		$dumpvars(0);
	end

endmodule