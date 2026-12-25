if {[package vsatisfies [package provide Tcl] 9.1]} {
    package ifneeded ttrek-web-patch::manifest 0.2.0 [list apply {{dir} {
        package require ttrek-web-core 0.3.0
        ::ttrek::web::core::register ttrek-web-patch $dir
        package provide ttrek-web-patch::manifest 0.2.0
    }} $dir]
    package ifneeded ttrek-web-patch::handler 1.0 [list source [file join $dir library handler.tcl]]
    package ifneeded ttrek-web-patch 0.2.0 [list source [file join $dir library patch.tcl]]
}
