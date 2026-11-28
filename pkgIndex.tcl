if {[package vsatisfies [package provide Tcl] 9.1]} {
    package ifneeded ttrek-web-patch::manifest 0.1.1 [list apply {{dir} {
        package require ttrek-web-core 0.2.2
        ::ttrek::web::core::register ttrek-web-patch $dir
        package provide ttrek-web-patch::manifest 0.1.1
    }} $dir]
    package ifneeded ttrek-web-patch 0.1.1 [list source [file join $dir library patch.tcl]]
}
