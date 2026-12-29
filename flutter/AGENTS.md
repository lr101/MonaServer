# Flutter guidance

Read [ARCHITECTURE.md](ARCHITECTURE.md) for current ownership, implemented
behavior, dependency rules and remaining migration work. Update it when a slice
changes those boundaries; distinguish implemented behavior from planned design.

For visible UI changes or reviews, use [DESIGN_LANGUAGE.md](DESIGN_LANGUAGE.md)
to distinguish the app's established visual language from known inconsistencies.

## Rebuild-sensitive providers

Providers that feed map markers, images, or other media need stable rebuild
behavior. An unintended provider rebuild can cause an expensive decode or make
the widget briefly show a placeholder. On map screens, that can look like a
marker flickering.

- Subscribe to the stable data stream before starting cache or network work.
  Do not make an async refresh the provider's stream initialization gate.
- Use `select` and stable provider parameters so unrelated state changes do not
  recreate media providers.
- If a database update changes only metadata, preserve the identity of cached
  image bytes. A new `Uint8List` with the same pixels is a new `ImageProvider`
  to Flutter, and an equal byte event should not reach dependent providers.
- Use `gaplessPlayback: true` when an image replacement must not blank the
  previous frame. This is a visual safeguard, not a substitute for preventing
  unnecessary rebuilds and decodes.
- Add a regression test when changing a provider that supplies media. Cover
  both the order of subscription and refresh, and the behavior of metadata-only
  updates.

## Browser tests

Run `mise run e2e` when a change affects startup, routing, authentication,
groups, galleries, the camera or web-only behavior. CI runs the same tests on
every pull request. [The local stack guide](../docs/AGENT_LOCAL_STACK.md) explains
the database it needs and how to keep the stack running for a manual session.
A bug found in the browser gets a test in `e2e/tests/`.
