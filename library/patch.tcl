package require Tcl 9.1
package require tjson 1.0.30
namespace eval ::ttrek::web::patch {variable root [file dirname [file dirname [file normalize [info script]]]]}

# Validate the task identifier used in direct and scheduled events.
proc ::ttrek::web::patch::task_name {task} {
    if {![regexp {^[a-z][a-z0-9_.-]{0,95}$} $task]} {error "Invalid patch task name"}
    return $task
}

# Encode an invocation with optional typed JSON arguments.
proc ::ttrek::web::patch::event {task {arguments {}}} {
    set fields [dict create source {S ttrek.patch} task [list S [task_name $task]]]
    if {[dict size $arguments]} {dict set fields arguments [list M $arguments]}
    set json [::tjson::typed_to_json [list M $fields]]
    if {[string length [encoding convertto utf-8 $json]] > 65536} {error "Patch payload exceeds 64 KiB"}
    return $json
}

# Dispatch an exact private event to a trusted command registered by the launcher.
proc ::ttrek::web::patch::dispatch {tasks json context} {
    lassign [::tjson::json_to_typed -maxbytes 65536 -maxdepth 16 $json] type fields
    if {$type ne "M" || [lsort [dict keys $fields]] ni {{source task} {arguments source task}} ||
        [dict get $fields source] ne {S ttrek.patch} || [lindex [dict get $fields task] 0] ne "S"} {
        error "Expected a private patch event"
    }
    set task [task_name [lindex [dict get $fields task] 1]]
    if {![dict exists $tasks $task]} {error "Unknown patch task"}
    lassign [dict getdef $fields arguments {M {}}] type arguments
    if {$type ne "M"} {error "Expected an arguments object"}
    set details "task=$task arg_count=[dict size $arguments] event_bytes=[string length [encoding convertto utf-8 $json]]"
    puts stderr "Patch task start $details"
    set status failed
    try {
        set result [{*}[dict get $tasks $task] $arguments $context]
        set response [::tjson::typed_to_json [list M [dict create ok {BOOL 1} task [list S $task] result $result]]]
        set status ok
        return $response
    } finally {
        puts stderr "Patch task end $details status=$status"
    }
}

# Choose the invoked function or its alias for a self invocation.
proc ::ttrek::web::patch::self {context} {
    if {[dict exists $context lambda-runtime-invoked-function-arn]} {
        return [dict get $context lambda-runtime-invoked-function-arn]
    }
    if {[info exists ::env(AWS_LAMBDA_FUNCTION_NAME)]} {return $::env(AWS_LAMBDA_FUNCTION_NAME)}
    error "Configure the target Lambda function or alias"
}

# Deliver a direct AWS invocation and validate the result for synchronous callers.
proc ::ttrek::web::patch::invoke {target task {mode Event} {arguments {}} {options {}}} {
    if {$mode ni {Event RequestResponse}} {error "Expected Event or RequestResponse"}
    if {$target eq {}} {error "A target Lambda function is required"}
    set json [event $task $arguments]
    package require pure-tcl-aws-lambda 1.0.0
    set client [::aws::lambda::create $options]
    try {set reply [$client invoke_function $target $json $mode]} finally {$client destroy}
    if {$mode eq "Event"} {return}
    lassign [::tjson::json_to_typed $reply] type fields
    if {$type ne "M" || [dict getdef $fields ok {}] ne {BOOL 1} ||
        [dict getdef $fields task {}] ne [list S $task] || ![dict exists $fields result]} {
        error "Private patch invocation failed"
    }
    return [dict get $fields result]
}

# Accept only the two literal values supported by the backend setting.
proc ::ttrek::web::patch::aws_enabled {value} {
    if {$value ni {true false}} {error "Expected true or false for -aws-enabled"}
    return $value
}

# Detect the Lambda runtime independently of the configured backend.
proc ::ttrek::web::patch::lambda_runtime {context} {
    expr {[dict exists $context lambda-runtime-invoked-function-arn] ||
        [dict getdef [array get ::env AWS_LAMBDA_RUNTIME_API] AWS_LAMBDA_RUNTIME_API {}] ne {}}
}

# Dispatch a registered task on this host, preserving the caller's invocation mode.
proc ::ttrek::web::patch::invoke_self {tasks task {mode Event} {arguments {}} {context {}} {options {}} {awsEnabled false}} {
    if {![dict exists $tasks $task]} {error "Unknown patch task"}
    if {$mode ni {Event RequestResponse}} {error "Expected Event or RequestResponse"}
    if {[aws_enabled $awsEnabled] && [lambda_runtime $context]} {
        return [invoke [self $context] $task $mode $arguments $options]
    }
    set payload [event $task $arguments]
    if {$mode eq "Event"} {
        after 0 [list ::ttrek::web::patch::dispatch $tasks $payload $context]
        return
    }
    lassign [::tjson::json_to_typed [dispatch $tasks $payload $context]] type fields
    return [dict get $fields result]
}

# Emit a SAM ScheduleV2 event for a rate, cron or one-time task.
proc ::ttrek::web::patch::schedule {task expression {timezone UTC} {arguments {}}} {
    if {![regexp {^(rate|cron|at)\([A-Za-z0-9 *?/,#LW:+.-]+\)$} $expression] ||
        ![regexp {^[A-Za-z0-9_+/-]{1,64}$} $timezone]} {error "Invalid schedule expression or time zone"}
    set properties [dict create ScheduleExpression [list S $expression] ScheduleExpressionTimezone [list S $timezone] \
        FlexibleTimeWindow {M {Mode {S OFF}}} Input [list S [event $task $arguments]]]
    ::tjson::typed_to_json [list M [dict create Type {S ScheduleV2} Properties [list M $properties]]]
}
# Invoke only a task and mode explicitly granted to this safe handler.
proc ::ttrek::web::patch::command {aliases operation alias {mode Event} {arguments {}}} {
    if {$operation ne "invoke" || ![dict exists $aliases $alias]} {error "Patch task unavailable"}
    set spec [dict get $aliases $alias]
    if {$mode ni [dict get $spec modes]} {error "Patch invocation mode unavailable"}
    if {[dict exists $spec arguments] && $arguments ne [dict get $spec arguments]} {error "Patch arguments unavailable"}
    if {[dict exists $spec queue]} {
        if {$mode ne "Event"} {error "Queued tasks require Event"}
        return [[dict get $spec queue] invoke [dict get $spec task] $arguments [dict getdef $spec context {}] [dict getdef $spec options {}] [dict getdef $spec target self]]
    }
    set awsEnabled [aws_enabled [dict getdef $spec aws_enabled false]]
    if {!$awsEnabled || [dict getdef $spec target self] eq "self"} {
        return [invoke_self [dict get $spec tasks] [dict get $spec task] $mode $arguments \
            [dict getdef $spec context {}] [dict getdef $spec options {}] $awsEnabled]
    }
    invoke [dict get $spec target] [dict get $spec task] $mode $arguments [dict getdef $spec options {}]
}
source [file join $::ttrek::web::patch::root library queue.tcl]
package provide ttrek-web-patch 0.1.1
