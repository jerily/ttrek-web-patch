# Keep event delivery, receipt handling and the local retry queue behind the patch command.
oo::class create ::ttrek::web::patch::Queue {
    variable db scope url options client owned local tasks timer running

    constructor {args} {
        package require ttrek-web-core
        set config [::ttrek::web::core::options {-connection {} -scope {} -queue-url {} -initialize false -options {} -client {} -aws-enabled false} {*}$args]
        set db [dict get $config -connection]
        set scope [dict get $config -scope]
        set url [dict get $config -queue-url]
        set options [dict get $config -options]
        set client [dict get $config -client]
        set owned 0
        set tasks {}
        set timer {}
        set running 0
        if {$scope eq {} || [string length $scope] > 128} {error "Invalid patch queue scope"}
        set local [expr {![::ttrek::web::patch::aws_enabled [dict get $config -aws-enabled]]}]
        if {$local} {
            package require tpersist
            if {$db eq {}} {error "A local patch queue requires a database"}
            if {[dict get $config -initialize]} {::tpersist::db_apply_schema $db [file join $::ttrek::web::patch::root sql queue.json] -additive true}
        } elseif {$url eq {}} {error "Configure the patch queue URL"}
    }

    destructor {
        if {$timer ne {}} {after cancel $timer}
        if {$owned} {$client destroy}
    }

    # Register the worker and optionally split one list field into independent queued jobs.
    method register {task handler {items {}}} {
        dict set tasks [::ttrek::web::patch::task_name $task] [dict create handler $handler items $items]
    }

    # Open the remote queue client on the first operation.
    method service {} {
        if {$client eq {}} {
            package require pure-tcl-aws-sqs
            set client [::aws::sqs::create $options]
            set owned 1
        }
        return $client
    }

    # Persist the full invocation before waking the worker, retaining independent receipts.
    method invoke {task arguments context lambdaOptions target} {
        if {![dict exists $tasks $task]} {error "Unknown queued task"}
        set payload [::ttrek::web::patch::event $task $arguments]
        set field [dict get $tasks $task items]
        set jobs [list $payload]
        if {$field ne {}} {
            lassign [dict get $arguments $field] type items
            if {$type ne "L" || [llength $items] < 1 || [llength $items] > 16} {
                error "Expected one to sixteen patch items"
            }
            set jobs {}
            foreach item $items {
                lappend jobs [::ttrek::web::patch::event $task [dict replace $arguments $field [list L [list $item]]]]
            }
        }
        if {$local} {
            package require ksuid
            ::tpersist::db_transaction $db {
                foreach body $jobs {
                    set row [dict create scope $scope id [::ksuid::generate_ksuid] body $body available 0 receipt {}]
                    ::tpersist::db_execute $db [::tpersist::db_values [::tpersist::db_insert web_patch_jobs] $row]
                }
            }
        } else {
            set transport [my service]
            foreach body $jobs {
                set message [::tjson::typed_to_json [list M [dict create scope [list S $scope] event [list S $body]]]]
                {*}$transport send_message $url $message
            }
        }
        if {!$local && ($target ne "self" || [::ttrek::web::patch::lambda_runtime $context])} {
            if {$target eq "self"} {set target [::ttrek::web::patch::self $context]}
            ::ttrek::web::patch::invoke $target $task Event $arguments $lambdaOptions
        } elseif {$timer eq {} && !$running} {
            set timer [after 0 [list [self] wake]]
        }
        return
    }

    # Release the event-loop handle before draining the queue.
    method wake {} {
        set timer {}
        if {[catch {my drain}]} {puts stderr "Patch queue drain failed. Pending jobs will be retried."}
    }

    # Match a local delivery to its scope, identifier and current receipt.
    method match {query id receipt} {
        foreach {column value} [list scope $scope id $id receipt $receipt] {
            set query [::tpersist::db_where $query [::tpersist::db_eq [::tpersist::db_col $column] [::tpersist::db_value $value]]]
        }
        return $query
    }

    # Claim eligible jobs with a lease so an interrupted worker can be replaced.
    method receive {} {
        if {!$local} {
            set transport [my service]
            return [{*}$transport receive_messages $url 5]
        }
        package require ksuid
        set now [clock seconds]
        set messages {}
        set query [::tpersist::db_select web_patch_jobs]
        set query [::tpersist::db_where $query -expr {scope=:scope AND available<=:now}]
        set query [::tpersist::db_limit [::tpersist::db_order_by $query -expr {available ASC, id ASC}] 5]
        foreach row [dict get [::tpersist::db_execute $db $query -params [list scope $scope now $now]] rows] {
            set token [::ksuid::generate_ksuid]
            set id [dict get $row id]
            set claim [::tpersist::db_values [::tpersist::db_update web_patch_jobs] [dict create receipt $token available [expr {$now+120}]]]
            set claim [my match $claim $id [dict get $row receipt]]
            if {[dict get [::tpersist::db_execute $db $claim] rowcount]} {
                lappend messages [dict create MessageId $id ReceiptHandle $token Body [dict get $row body]]
            }
        }
        return $messages
    }

    # Dispatch stored events and acknowledge each receipt after its worker succeeds.
    method drain {{context {}}} {
        if {$running} {return {N 0}}
        set running 1
        set count 0
        set deadline [expr {min([clock milliseconds]+45000, [dict getdef $context lambda-runtime-deadline-ms [expr {[clock milliseconds]+50000}]]-5000)}]
        set handlers {}
        dict for {task spec} $tasks {dict set handlers $task [dict get $spec handler]}
        try {
            for {set n 0} {$n < 8 && [clock milliseconds] < $deadline} {incr n} {
                set messages [my receive]
                if {![llength $messages]} break
                set failed 0
                foreach message $messages {
                    if {[clock milliseconds] >= $deadline} break
                    set body [dict get $message Body]
                    if {[catch {
                        if {!$local} {
                            set envelope [::tjson::json_to_simple $body]
                            if {[dict get $envelope scope] ne $scope} {error "Wrong patch scope"}
                            set body [dict get $envelope event]
                        }
                        ::ttrek::web::patch::dispatch $handlers $body $context
                    }]} {
                        set failed 1
                        puts stderr "Patch job [dict get $message MessageId] failed. Its receipt is pending."
                        continue
                    }
                    set receipt [dict get $message ReceiptHandle]
                    if {$local} {
                        ::tpersist::db_execute $db [my match [::tpersist::db_delete web_patch_jobs] [dict get $message MessageId] $receipt]
                    } else {
                        set transport [my service]
                        {*}$transport delete_message $url $receipt
                    }
                    incr count
                }
                if {$failed} break
            }
        } finally {set running 0}
        return [list N $count]
    }

    # Supply a private Lambda dispatcher for direct wakeups and scheduled drains.
    method dispatch {arguments context} {my drain $context}
}
