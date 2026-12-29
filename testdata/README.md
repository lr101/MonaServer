# Local test data

A repeatable fixture for testing the Flutter app against the Go API.
`accounts.sql` creates the accounts, because sign-up needs an email server.
`seed.mjs` creates everything else through the API, so authentication,
visibility and presigned image URLs are exercised together. Start both with
`mise run stack` or `mise run e2e`; see
[the local stack guide](../docs/AGENT_LOCAL_STACK.md).

## Fixture scenarios

All three accounts use the generated password in the ignored `testdata/.env.test`:

| Account | Purpose |
|---|---|
| `stickitviewer` | Default app login; member of the public member group, but not of the unjoined groups |
| `stickitowner` | Owns every fixture group and creates the fixture pins |
| `stickitmember` | Member of the public member group and both the public and private unjoined groups |

The stable group names and scenarios are:

| Group | Visibility | Viewer membership | Data |
|---|---:|---:|---|
| `Stick-It Fixture - Public Member Group` | public | yes | Two pins, created by the viewer and another member |
| `Stick-It Fixture - Public Unjoined Pins` | public | no | Two pins visible to the viewer despite no membership; one has a viewer like |
| `Stick-It Fixture - Private Unjoined Group` | private | no | One pin that must not be visible to the viewer |
| `Stick-It Fixture - Empty Public Group` | public | no | No pins, for empty-state and join-flow checks |

The full declarative fixture is in [`scenarios.json`](scenarios.json). The
generated `testdata/.seed-state.json` maps scenario keys to database IDs for
API-level checks.
