if {[package vsatisfies [package provide Tcl] 9.1]} {
    package ifneeded ttrek-web-patch::manifest 0.1.2 [list apply {{dir} {
        package require ttrek-web-core 0.2.6
        ::ttrek::web::core::register ttrek-web-patch $dir
        package provide ttrek-web-patch::manifest 0.1.2
    }} $dir]
    package ifneeded ttrek-web-patch::handler 1.0 [list source [file join $dir library handler.tcl]]
    package ifneeded ttrek-web-patch 0.1.2 [list source [file join $dir library patch.tcl]]
}
