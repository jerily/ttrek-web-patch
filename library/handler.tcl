package require ttrek-web-adapters 0.1.10
namespace eval ::ttrek::web::patch {}

# Invoke only a task and mode explicitly granted to this safe handler.
proc ::ttrek::web::patch::safe_interp_patch {aliases operation alias {mode Event} {arguments {}}} {
    if {$operation ne "invoke" || ![dict exists $aliases $alias]} {throw {TTREK DATA 422} "Patch task unavailable"}
    set spec [dict get $aliases $alias]
    if {$mode ni {Event RequestResponse} || $mode ni [dict get $spec modes]} {throw {TTREK DATA 422} "Patch invocation mode unavailable"}
    if {[dict exists $spec arguments] && $arguments ne [dict get $spec arguments]} {throw {TTREK DATA 422} "Patch arguments unavailable"}
    if {[dict exists $spec callback]} {
        tailcall {*}[dict get $spec callback] $operation $alias $mode $arguments
    }
    if {[dict exists $spec queue]} {
        if {$mode ne "Event"} {throw {TTREK DATA 422} "Queued tasks require Event"}
        return [[dict get $spec queue] invoke [dict get $spec task] $arguments [dict getdef $spec context {}] [dict getdef $spec options {}] [dict getdef $spec target self]]
    }
    package require ttrek-web-patch 0.1.2
    set awsEnabled [aws_enabled [dict getdef $spec aws_enabled false]]
    if {!$awsEnabled || [dict getdef $spec target self] eq "self"} {
        return [invoke_self [dict get $spec tasks] [dict get $spec task] $mode $arguments \
            [dict getdef $spec context {}] [dict getdef $spec options {}] $awsEnabled]
    }
    invoke [dict get $spec target] [dict get $spec task] $mode $arguments [dict getdef $spec options {}]
}

::ttrek::web::adapters::register_safe_interp ttrek-web-patch
package provide ttrek-web-patch::handler 1.0
