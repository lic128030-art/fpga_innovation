# Run with an open project, or: vivado -mode batch -source refresh_sources.tcl
set project_dir [file dirname [file normalize [info script]]]
if {[llength [get_projects -quiet]] == 0} {
    open_project [file join $project_dir project_1.xpr]
}
set rtl_dir [file join $project_dir project_1.srcs sources_1 new]
foreach name {branch_0.v cache_0.v cache_mem_adapter.v csr_file_0.v} {
    set path [file normalize [file join $rtl_dir $name]]
    if {[llength [get_files -quiet $path]] == 0} {
        add_files -fileset sources_1 -norecurse $path
    }
    set_property USED_IN {synthesis implementation simulation} [get_files $path]
    set_property FILE_TYPE {Verilog} [get_files $path]
    set_property IS_ENABLED true [get_files $path]
}
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1
set_property top rv32i_cpu_top [get_filesets sources_1]
set_property top cpu_tb [get_filesets sim_1]
catch {close_sim -force}
puts "INFO: enhanced RTL sources registered and compile order refreshed."
launch_simulation
