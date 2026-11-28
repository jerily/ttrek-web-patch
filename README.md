# ttrek-web-patch

This private Tcl package dispatches IAM-authorized Lambda events to named Tcl commands. Register tasks in a trusted launcher. For a private event, call `dispatch $tasks $rawJson $context` before HTTP request conversion. Each command receives typed JSON argument fields and the Lambda runtime context and returns a typed JSON value. HTTP routes continue to use the normal request handler.

The namespace is `::ttrek::web::patch`. Use `invoke $target $task Event` to wake a worker, or `invoke $target $task RequestResponse` to wait for its typed result. Optional trailing arguments are a dictionary of typed JSON fields and AWS client configuration. `self $context` resolves the current invocation's ARN including the alias when available. Set a deployment-owned target alias to dispatch to another function. Grant the calling execution role permission to invoke that alias.

Use `schedule $task {rate(5 minutes)}` to generate a JSON SAM ScheduleV2 event. Deploy it under the target function's Events. Cron and one-time at expressions accept an optional IANA time zone and typed argument fields. Deploy-time configuration controls target aliases and permissions.

Use durable job IDs and idempotent handlers for retried events. The example shop enqueues image work, wakes its local task and retries outstanding work on the web host timer.

Use `invoke_self $tasks $task ?mode? ?typedArguments? ?runtimeContext? ?clientOptions?` for a registered task on the current host. The Lambda runtime API environment or invoked-function ARN selects Lambda Invoke. On a standalone host, `Event` queues the callback on the Tcl event loop and `RequestResponse` runs it immediately and returns its typed result. Local events require a running event loop. Keep callback resources alive until the event runs and use durable storage for work that must survive a process restart.

A trusted standalone host can expose `patch invoke <alias> ?Event|RequestResponse? ?typedArguments?` to an authenticated writable handler. Bind `::ttrek::web::patch::command` to an alias dictionary. Each server-owned alias declares its target, task, permitted modes and optional client options. A self-targeted grant supplies the trusted task dictionary and optional runtime context. The shop's upload callback invokes its registered worker from trusted code.
