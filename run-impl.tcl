#!/usr/bin/env tclsh

if { $argc != 2 } {
	puts "The script requires two inputs for implementation of design: <top_module_name> <fpga_part>"
        puts "Please try again."
	exit 1
}

set outputDir ./build/impl
file mkdir $outputDir
cd $outputDir
file delete -force -- {*}[glob -nocomplain *]
puts "Current working directory: [pwd]"

if {[catch {exec vivado -mode batch -source ../../vivado-bitstream.tcl -tclargs {*}$::argv >@stdout 2>@stderr}]} {
        puts "ERROR - Vivado failed, see [file join [pwd] vivado.log]"
        exit 1
}