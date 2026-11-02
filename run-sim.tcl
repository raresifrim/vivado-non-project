#!/usr/bin/env tclsh

source [file join [file dirname [info script]] sources.tcl]

proc lshift listVar {
        upvar 1 $listVar L
        set r [lindex $L 0]
        set L [lreplace $L [set L 0] 0]
        return $r
}

proc arg_parser { args } {

        #-------------------------------------------------------
        # Process command line arguments
        #-------------------------------------------------------
        set tb_top ""
        set simulator "vivado"
        set waverviewer "manual"
        set help 0
        set error 0

        if {[llength $args] == 0} { incr help };
        while {[llength $args]} {
                set flag [lshift args]
                switch -exact -- $flag {
                        -m -
                        -module {
                                set tb_top [lshift args]
                        }
                        -s -
                        -simulator {
                                set simulator [lshift args]
                                if {$simulator eq "xsim"} { set simulator "vivado" }
                                if { $simulator ne "vivado" && $simulator ne "verilator" && $simulator ne "iverilog"} {
                                        puts " ERROR - option $simulator is not a valid option."
                                        incr help
                                        incr error
                                }
                        }
                        -w -
                        -waveviewer {
                                set waverviewer [lshift args]
                                if {$waverviewer eq "xsim"} { set waverviewer "vivado" }
                                if { $waverviewer ne "vivado" && $waverviewer ne "surfer" && $waverviewer ne "surver" && $waverviewer ne "gtkwave" && $waverviewer ne "manual"} {
                                        puts " ERROR - option $waverviewer is not a valid option."
                                        incr help
                                        incr error
                                }
                        }
                        -h -
                        -help {
                                incr help
                        }
                        default {
                                puts " ERROR - option '$flag' is not a valid option."
                                incr error
                        }
                }
        }

        if {$tb_top eq ""} {
                puts "ERROR - missing required parameter module."
                incr error
                incr help
        }

        if {$help} {
                set callerflag [lindex [info level [expr [info level] -1]] 0]
                # <-- HELP
                puts [format {
                Usage: ./run-sim.tcl
                [-module|-m module name set as top for simulation (required)]
                [-simulator|-s optional simulator used: vivado(xsim)|verilator|iverilog (default: vivado)]
                [-waveviewer|-w optional wave viewer used: vivado(xsim)|surfer(local)|surver(remote)|gtkwave|manual (default: manual)]
                [-help|-h]
                } $callerflag $callerflag ]
                # HELP -->
                return -code error {}
        }

        # Check validity of arguments. Increment $error to generate an error

        if {$error} {
                return -code error {Oops, something is not correct}
        }

        set r "$tb_top $simulator $waverviewer"
        return $r
}

# Run a command, streaming its stdout and stderr to the terminal and to $log.
# Aborts the whole script with a non-zero exit code if the command fails.
proc run_step { log args } {
        if {[catch {exec {*}$args |& tee $log >@stdout}]} {
                puts "\nERROR - '[lindex $args 0]' failed, see [file join [pwd] $log]"
                exit 1
        }
}

lassign [arg_parser {*}$::argv] tb_top simulator waverviewer
puts "###############################"
puts "Top testbench module: $tb_top"
puts "Simulator: $simulator"
puts "Waveviewer: $waverviewer"
puts "###############################"
puts "\n###Creating sim_build dir###"
set outputDir ./build/sim
file mkdir $outputDir
cd $outputDir
set _cleanup [glob -nocomplain *]
if {[llength $_cleanup]} { file delete -force -- {*}$_cleanup }
unset _cleanup
puts "Current working directory: [pwd]"

#-------------------------------------------------------
# Collect sources (shared by all simulators)
#-------------------------------------------------------
# Every .sv/.v file anywhere under src/design and src/sim is compiled, with
# every directory below them on the include path (see sources.tcl).
set src_dirs {../../src/design ../../src/sim}
set sources [collect_sources $src_dirs]
set include_dirs [collect_include_dirs $src_dirs]

# Compile the SELECTED testbench last
set tb_files [lsearch -all -inline -regexp $sources "/${tb_top}\\.s?v\$"]
if {[llength $tb_files]} {
        set sources [concat [lsearch -all -inline -not -exact $sources [lindex $tb_files 0]] [lindex $tb_files 0]]
}

if {![llength $sources]} {
        puts "ERROR - no .sv or .v sources found under src/design or src/sim"
        exit 1
}
puts "\n###Sources (compile order)###"
foreach f $sources { puts "  $f" }

# Memory init files are copied next to the simulation (see sources.tcl)
copy_mem_files $src_dirs

if {[string match "vivado" $simulator]} {
        if {![info exists ::env(XILINX_VIVADO)]} {
                puts "ERROR - XILINX_VIVADO is not set, source Vivado's settings64.sh first"
                exit 1
        }
        puts "\n###Compiling design and simulation sources###"
        # A single xvlog call over a project file keeps the compile order and
        # lets `define macros carry across files like Verilator and iverilog do.
        set prj [open xvlog.prj w]
        foreach f $sources {
                if {[string match "*.sv" $f]} { set lang sv } else { set lang verilog }
                puts $prj "$lang work \"$f\""
        }
        # Vivado's UNISIM primitives reference the glbl module for the global
        # set/reset (GSR) net, so it must be compiled and elaborated alongside
        # the testbench, otherwise elaboration fails with "'glbl' is not declared".
        puts $prj "verilog work \"$::env(XILINX_VIVADO)/data/verilog/src/glbl.v\""
        close $prj
        set xvlog_incs {}
        foreach d $include_dirs { lappend xvlog_incs -i $d }
        run_step compile.log xvlog {*}$xvlog_incs -prj xvlog.prj

        puts "\n###Elaborating provided top testbench module $tb_top###"
        # -L unisims_ver / -L secureip link Vivado's pre-compiled UNISIM simulation
        # library so instantiated primitives (DSP48E2, DSP48E1, CARRY4, CARRY8,
        # FDRE, ...) resolve during elaboration instead of "Module not found".
        # $tb_top and glbl are both given as top units (glbl drives GSR).
        #
        # NOTE: do NOT pass -override_timeunit/-override_timeprecision here. glbl.v
        # declares `timescale 1ps/1ps and releases the global GSR after
        # ROC_WIDTH=100000 (=100ns); forcing every module to 1ns/1ps would stretch
        # that pulse to 100us, holding every DSP/register in reset for the whole run
        # (all outputs stuck at 0). -timescale only sets the default for modules
        # that declare none, so glbl keeps its own units.
        run_step elaborate.log xelab -debug all -L unisims_ver -L secureip -snapshot tb_snapshot -timescale 1ns/1ps $tb_top glbl

        puts "\n###Starting simulation###"

        if {[string match "vivado" $waverviewer]} {
                puts "###Opening wave viewer###"
                run_step simulate.log xsim -runall tb_snapshot -gui
                return -code ok {}
        } else {
                run_step simulate.log xsim -runall tb_snapshot
                # xsim exits with 0 even after $fatal, unlike Verilator and vvp
                set fh [open simulate.log r]
                set sim_log [read $fh]
                close $fh
                if {[regexp -line {^Fatal: } $sim_log]} {
                        puts "\nERROR - simulation stopped by \$fatal, see [file join [pwd] simulate.log]"
                        exit 1
                }
        }
} elseif {[string match "verilator" $simulator]} {
        puts "\n###Compiling design and simulation sources using Verilator###"
        # --timescale matches the xsim flow's default for modules without a `timescale
        set verilator_flags [list --binary --cc --build -j 0 -x-assign fast --Wno-fatal -Wno-HIERPARAM --trace --assert --timing --timescale 1ns/1ps -prefix Vtop -top $tb_top -Dverilatorsim]
        foreach d $include_dirs { lappend verilator_flags -I$d }
        # GNU Make (used by --build) refuses to build in a path containing
        # spaces, so in that case build the model in a temporary directory
        set mdir ./obj_dir
        if {[string first " " [pwd]] >= 0} { set mdir [exec mktemp -d] }
        lappend verilator_flags --Mdir $mdir
        run_step compile.log verilator {*}$verilator_flags {*}$sources

        puts "\n###Starting simulation###"
        run_step simulate.log $mdir/Vtop
        if {$mdir ne "./obj_dir"} { file delete -force -- $mdir }
} elseif {[string match "iverilog" $simulator]} {
        puts "\n###Compiling design and simulation sources using Icarus Verilog###"
        # +timescale (only accepted in a command file) matches the xsim flow's
        # default for modules without a `timescale; iverilog's own default is 1s/1s.
        set cmdfile [open iverilog.f w]
        puts $cmdfile "+timescale+1ns/1ps"
        close $cmdfile
        set iverilog_flags [list -g2012 -c iverilog.f -s $tb_top -o top.out]
        foreach d $include_dirs { lappend iverilog_flags -I$d }
        run_step compile.log iverilog {*}$iverilog_flags {*}$sources

        puts "\n###Starting simulation###"
        # Run through vvp explicitly: the #! line of top.out can't be used when
        # vvp is itself a wrapper script (e.g. oss-cad-suite).
        run_step simulate.log vvp top.out
}

if {[string match "surver" $waverviewer]} {
        puts "###Opening wave viewer###"
        exec surfer server --file dump.vcd >@stdout
} elseif {[string match "surfer" $waverviewer]} {
        puts "###Opening wave viewer###"
        exec surfer dump.vcd >@stdout
}  elseif {[string match "gtkwave" $waverviewer]} {
        puts "###Opening wave viewer###"
        exec gtkwave dump.vcd >@stdout
}  elseif {[string match "manual" $waverviewer] && [file exists dump.vcd]} {
        puts "Wave file dump.vcd created in ./build/sim directory"
}
