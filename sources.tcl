# Source discovery shared by run-sim.tcl (tclsh) and the Vivado synth/impl
# scripts. All paths are relative to the build/<step> directory the flows run in.

set mem_patterns {*.mem *.hex *.dat *.data *.bin *.coe *.mif *.init}

# Recursively collect the files under $dir matching any of the glob $patterns
proc find_files { dir patterns } {
        set result {}
        foreach pattern $patterns {
                lappend result {*}[glob -nocomplain -types f -directory $dir -- $pattern]
        }
        foreach sub [glob -nocomplain -types d -directory $dir -- *] {
                lappend result {*}[find_files $sub $patterns]
        }
        return [lsort $result]
}

# $dir and every directory below it, used as include search paths so that
# `include "x.svh" resolves no matter where the header lives
proc find_dirs { dir } {
        if {![file isdirectory $dir]} { return {} }
        set result [list $dir]
        foreach sub [lsort [glob -nocomplain -types d -directory $dir -- *]] {
                lappend result {*}[find_dirs $sub]
        }
        return $result
}

proc visit_source { f depsVar doneVar outVar } {
        upvar 1 $depsVar deps $doneVar done $outVar out
        if {[dict exists $done $f]} { return }
        # mark before recursing so circular package references can't loop forever
        dict set done $f 1
        foreach d [dict get $deps $f] { visit_source $d deps done out }
        lappend out $f
}

# xvlog, Verilator, iverilog and Vivado synthesis all need a package compiled
# before any file that uses it, so order the sources such that every file comes
# after the files defining the packages it references (pkg::...). Everything
# else keeps its sorted order.
proc order_sources { files } {
        set pkg_file [dict create]
        set text [dict create]
        foreach f $files {
                set fh [open $f r]
                set src [read $fh]
                close $fh
                regsub -all {/\*.*?\*/} $src {} src
                regsub -all -line {//.*$} $src {} src
                dict set text $f $src
                foreach {_ pkg} [regexp -all -inline -line {^\s*package\s+(?:static\s+|automatic\s+)?(\w+)\s*;} $src] {
                        dict set pkg_file $pkg $f
                }
        }
        set deps [dict create]
        foreach f $files {
                set fdeps {}
                foreach {_ name} [regexp -all -inline {\m(\w+)\s*::} [dict get $text $f]] {
                        if {[dict exists $pkg_file $name] && [dict get $pkg_file $name] ne $f} {
                                lappend fdeps [dict get $pkg_file $name]
                        }
                }
                dict set deps $f [lsort -unique $fdeps]
        }
        set done [dict create]
        set out {}
        foreach f $files { visit_source $f deps done out }
        return $out
}

# Every .sv/.v file anywhere under $dirs, in compile order. Headers
# (.svh/.vh) are only reached through `include.
proc collect_sources { dirs } {
        set sources {}
        foreach dir $dirs {
                lappend sources {*}[find_files $dir {*.sv *.v}]
        }
        return [order_sources $sources]
}

proc collect_include_dirs { dirs } {
        set result {}
        foreach dir $dirs {
                lappend result {*}[find_dirs $dir]
        }
        return $result
}

# Memory init files are copied into the current (build) directory so
# $readmemh("x.mem") finds them by bare name wherever they live under $dirs.
# Paths relative to the build directory (e.g. "../../src/sim/x.mem") keep
# working as well. On a name clash the file from the earlier dir wins.
proc copy_mem_files { dirs } {
        global mem_patterns
        foreach dir $dirs {
                foreach f [find_files $dir $mem_patterns] {
                        if {[file exists [file tail $f]]} {
                                puts "WARNING - memory file name [file tail $f] is used more than once under src/, keeping the first one"
                                continue
                        }
                        file copy -- $f .
                }
        }
}

# Vivado only: read the synthesizable sources and constraints into the
# in-memory design and return the include dirs for synth_design.
# Memory files are taken from src/sim too, so a ROM image shared with the
# testbench only has to exist once.
proc read_design_sources { } {
        set design_dirs {../../src/design}
        foreach f [collect_sources $design_dirs] {
                if {[string match "*.sv" $f]} {
                        read_verilog -sv $f
                } else {
                        read_verilog $f
                }
        }
        set xdc_files [find_files ../../src/constr {*.xdc}]
        if {[llength $xdc_files]} {
                read_xdc $xdc_files
        }
        copy_mem_files {../../src/design ../../src/sim}
        # A $readmem file synthesis can't open is only a critical warning by
        # default and silently leaves the memory empty in the bitstream
        set_msg_config -id {Synth 8-4445} -new_severity ERROR
        return [collect_include_dirs $design_dirs]
}
