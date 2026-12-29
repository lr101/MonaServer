# API contract

`openapi.yaml` is the only source for the Go server interfaces, the Dart client
and the documentation at `/public/api-docs`. Edit it directly. Installed app
versions depend on operation IDs, field names, required fields, formats, status
codes and security, so change those only when the task asks for it.

After an edit:

1. Run `mise run generate`. It needs Java.
2. If the change touches a file listed in
   `go-server/internal/gen/server/.openapi-generator-ignore`, edit that file by
   hand. The generator cannot express its behavior, and a wire-level test covers it.
3. Implement the operation in `go-server/internal/handler/`.
4. Put the route in the public, user or admin group in `go-server/cmd/server/main.go`.
   The `security` entry in the contract does not protect a route.
5. Add a test in `go-server/cmd/server/server_test.go` for signed-out and
   signed-in requests.
