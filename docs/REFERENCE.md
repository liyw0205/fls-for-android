# Project reference and behavior

The reference repository is
[`tall-1997/daidai-panel-native`](https://github.com/tall-1997/daidai-panel-native).
This project borrows the product-level distinction between a managed local
instance and saved remote panels, and the idea of hosting a local process behind
a narrow Android service boundary. It does not copy the reference Flutter
screens, Kotlin implementation, API models, or assets.

## Native interface

Remote panels and a running local panel share native Flutter pages for
overview, tasks and collections, files and online scripts, history and logs,
environments, variables and configuration, proxies, notifications, backups
and maintenance. The existing Flask-rendered frontend remains available
through an explicit WebView compatibility entry.

Local instance management also provides native controls for the container,
service, source updates and persistent data. App updates and online script
browsing, installation and updates have native workflows.

## Behavior boundaries

The app consumes real FLS data and preserves backend authorization and
validation. Supported operations depend on the connected panel's API
capabilities. A native implementation does not by itself establish device
compatibility or final release acceptance.

The Android foreground service manages the local PRoot process. Container
replacement, source updates and persistent panel data have separate ownership
boundaries, described in [Architecture](ARCHITECTURE.md). Local execution and
upgrade behavior still require physical Android validation.

See the [project overview](../README.md) for scope and build commands, and
[third-party notices](THIRD_PARTY_NOTICES.md) for the bundled runner's license.
