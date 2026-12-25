# ttrek-web-patch

This private Tcl package dispatches IAM-authorized Lambda events to named Tcl commands. Register tasks in a trusted launcher. For a private event, call `dispatch $tasks $rawJson $context` before HTTP request conversion. Each command receives typed JSON argument fields and the Lambda runtime context and returns a typed JSON value. HTTP routes continue to use the normal request handler.

The namespace is `::ttrek::web::patch`. Use `invoke $target $task Event` to wake a worker, or `invoke $target $task RequestResponse` to wait for its typed result. Optional trailing arguments are a dictionary of typed JSON fields and AWS client configuration. `self $context` resolves the current invocation's ARN including the alias when available. Set a deployment-owned target alias to dispatch to another function. Grant the calling execution role permission to invoke that alias.

Use `schedule $task {rate(5 minutes)}` to generate a JSON SAM ScheduleV2 event. Deploy it under the target function's Events. Cron and one-time at expressions accept an optional IANA time zone and typed argument fields. Deploy-time configuration controls target aliases and permissions.

Use durable job IDs and idempotent handlers for retried events. The example shop enqueues image work, wakes its local task and retries outstanding work on the web host timer.

Use `invoke_self $tasks $task ?mode? ?typedArguments? ?runtimeContext? ?clientOptions?` for a registered task on the current host. When the final `awsEnabled` argument is explicitly `true`, the Lambda runtime API environment or invoked-function ARN selects Lambda Invoke. On a standalone host, `Event` queues the callback on the Tcl event loop and `RequestResponse` runs it immediately and returns its typed result. Local events require a running event loop. Keep callback resources alive until the event runs and use durable storage for work that must survive a process restart.

A trusted standalone host can expose `patch invoke <alias> ?Event|RequestResponse? ?typedArguments?` to an authenticated writable handler. Loading Patch registers its manifest-declared `patch` command with adapters. The host supplies the current route’s grants. Each grant fixes the task, permitted modes and optional exact typed arguments. For a trusted callback, run a single command with its own grants:

```tcl
set grant [dict create task images.resize queue $queue modes Event arguments $arguments]
::ttrek::web::patch::with_grants [dict create images.resize $grant] [list patch invoke images.resize Event $arguments]
```

For durable Event delivery, create a queue with `::ttrek::web::patch::Queue new -connection $db -scope $scope -queue-url $url -initialize $initialize`. Register a worker with `$queue register images.resize $handler files`. The optional final field splits a list into independently retried jobs. Give the safe command a grant containing `queue $queue task images.resize modes Event`. Set the grant's `arguments` to restrict invocation to the exact authorized payload.

The queue stores jobs in tpersist when AWS is disabled and uses SQS when enabled. Omit `-aws-enabled` or pass `false` to use the database queue in every environment. Pass `true` to use SQS. A self-targeted safe grant without a queue also defaults to in-process dispatch. Set its `aws_enabled` field to `true` to enable Lambda invocation. On a standalone host, the event loop wakes the worker. Call `$queue drain` from maintenance to recover after a restart. On Lambda, register `[list $queue dispatch]` for private wakeups and scheduled drains. A remote deployment can configure a target alias in the grant. Destroy the queue when its worker closes.


An application that opts into AWS can declare a shared setting in its own trusted configuration.

```ini
[media]
aws_enabled = true
```

```tcl
set enabled [dict getdef [::tconfig::read_config $configFile] media aws_enabled false]
set store [::ttrek::web::files::create -storage-id site-files -connection $db -scope $scope -bucket $bucket -data-directory $dataDirectory -aws-enabled $enabled]
set queue [::ttrek::web::patch::Queue new -connection $db -scope $scope -queue-url $url -initialize $initialize -aws-enabled $enabled]
```
