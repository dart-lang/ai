[![pub package](https://img.shields.io/pub/v/dart_mcp.svg)](https://pub.dev/packages/dart_mcp)
[![package publisher](https://img.shields.io/pub/publisher/dart_mcp.svg)](https://pub.dev/packages/dart_mcp/publisher)

A Dart package for making MCP servers and clients.

**Note**: This package is still experimental and is likely to evolve quickly.

## Implementing Servers

To implement a server, import `package:dart_mcp/server.dart` and extend the
`MCPServer` class. You must provide the server a
`StreamChannel<Map<String, Object?>>` of decoded JSON-RPC messages to send
and receive messages with, such as the one returned by `stdioChannel` from
`package:dart_mcp/stdio.dart`.

For each specific MCP capability or utility your server supports, there is a
corresponding mixin that you can use (`ToolsSupport`, `ResourcesSupport`, etc).

Each mixin has doc comments explaining how to use it - some may require you to
provide implementations of methods, while others may just expose new methods
that you can call.

Register server-specific tools, resources, prompts, and request handlers by
overriding `MCPServer.initialize(MCPServerInitialization)`. Always call the
super method, and declare what your server supports by editing
`MCPServer.capabilities`. This hook can be used independently of the legacy
MCP handshake; the context supplies the protocol version, optional client
information, and client capabilities for either lifecycle. A request-scoped
transport completes `MCPServer.initialized` by calling `handleInitialized()`
after this hook and any transport-specific setup have finished, or serves each
decoded message on a fresh server instance with `handleRequestScopedMessage`.

`MCPServer.initializeLegacy(InitializeRequest)` handles protocol negotiation
and the legacy initialize response. Override it only when you need to customize
that handshake; feature registration belongs in `MCPServer.initialize`.

See the [examples](example/) for some example code (server examples end in `_server.dart`).

### Asking the Client for Input

A tool, prompt or resource handler that needs something from the client answers
with an `InputRequiredResult` naming the elicitation, sampling or roots request
it wants filled in. On 2026-07-28 the client answers by retrying the request
with the responses attached. On earlier revisions the server sends the same
requests itself over the connection and reruns the handler with the answers.
A handler written this way serves every supported revision.

Check `MCPServer.clientCapabilities` before asking for something the client did
not declare. If your server needs a capability for every call, read the
`ClientCapabilities` passed to `MCPServer.initialize` through
`MCPServerInitialization.clientCapabilities` and return an error there, which
gives the client a better message than a failing tool call.

## Implementing Clients

To implement a client, import `package:dart_mcp/client.dart` and extend the
`MCPClient` class, or directly call its constructor with a
`Implementation` if you aren't implementing any "capabilities".

For each specific MCP capability your client supports, there is a corresponding
mixin that you can use (`RootsSupport`, `SamplingSupport`, etc). Each mixin has
doc comments explaining how to use it - some may require you to provide
implementations of methods, while others may just expose new methods that you
can call.

### Connecting to Servers

You can connect this client to STDIO servers by passing the channel returned
by `stdioChannel` to `MCPClient.connectServer`, or any other
`StreamChannel<Map<String, Object?>>` of decoded JSON-RPC messages. The
`jsonRpcChannel` helper in `package:dart_mcp/stdio.dart` adapts a
`StreamChannel<String>` whose events each contain one complete JSON document.

The returned `ServerConnection` should be used for all interactions with the
server, starting with a call to `ServerConnection.initializeAcrossVersions`,
which settles the protocol version through discovery or the legacy initialize
handshake. If a version could not be negotiated or a server does not support
required features, the server connection should be closed (by calling
`ServerConnection.shutdown`).

See [discovery][discovery] and the legacy
[initialization lifecycle][initialization_lifecycle] for information about how
the client and server settle a protocol version.

### Invoking Server Capabilities and Utilities

All server capabilities and utilities are exposed as methods or streams on the
`ServerConnection` class.

Before attempting to call methods on the server however, you should first verify
the capabilities of the server by reading them from the `InitializedServer`
returned from `ServerConnection.initializeAcrossVersions`.

[discovery]: https://modelcontextprotocol.io/specification/2026-07-28/server/discover
[initialization_lifecycle]: https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle#initialization

## Supported Protocol Versions

[2024-11-05](https://modelcontextprotocol.io/specification/2024-11-05/)
[2025-03-26](https://modelcontextprotocol.io/specification/2025-03-26/)
[2025-06-18](https://modelcontextprotocol.io/specification/2025-06-18/)
[2025-11-25](https://modelcontextprotocol.io/specification/2025-11-25/)
[2026-07-28](https://modelcontextprotocol.io/specification/2026-07-28/)

Both `stdio` and Streamable HTTP support 2026-07-28. Over `stdio`, `MCPServer`
and `ServerConnection.initializeAcrossVersions` also negotiate earlier
revisions down to 2024-11-05.

If support for a given protocol version is dropped, that will be released as a
breaking change in this package.

However, we will strive to maintain backwards compatibility where possible.

## Base Utilities

This table describes the state of implementation for the base protocol
[patterns](https://modelcontextprotocol.io/specification/2026-07-28/basic/patterns),
called utilities before 2026-07-28.

Both the `MCPServer` and `MCPClient` support these. A server also needs
`SubscriptionsSupport` to serve subscriptions.

| Utility | Support | Notes |
| --- | --- | --- |
| [Ping](https://modelcontextprotocol.io/specification/2025-11-25/basic/utilities/ping) | :heavy_check_mark: | Up to 2025-11-25. Removed in 2026-07-28, where `handleStreamableHttpRequest` answers it with a method not found error. |
| [Cancellation](https://modelcontextprotocol.io/specification/2025-11-25/basic/utilities/cancellation/) | :heavy_check_mark: | A cancelled incoming request stops sending on the wire, and progress goes out only for the request that owns its token. The handler still runs to the end. Pass a `CancellationToken` to a request method to cancel an outgoing request. |
| [Progress](https://modelcontextprotocol.io/specification/2026-07-28/basic/patterns/progress) | :heavy_check_mark: |  |
| [Subscriptions](https://modelcontextprotocol.io/specification/2026-07-28/basic/patterns/subscriptions) | :heavy_check_mark: | `ServerConnection.listen` on the client and `SubscriptionsSupport` on the server. Before 2026-07-28, `listen` gives a local view of the list changed notifications and `resources/subscribe`. |
| [Multi Round-Trip Requests](https://modelcontextprotocol.io/specification/2026-07-28/basic/patterns/mrtr) | :heavy_check_mark: | A handler answers with an `InputRequiredResult`, and `ServerConnection` answers its input requests and retries. See [Asking the Client for Input](#asking-the-client-for-input). |

## Transport Mechanisms

This table describes the supported
[transport mechanisms](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports).

At its core this package is just built on streams, so any transport mechanism
can be used, but some are directly supported out of the box.

| Transport | Support | Notes |
| --- | --- | --- |
| [Stdio](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/stdio) | :heavy_check_mark: | Supports 2024-11-05 through 2026-07-28 via `server/discover` or the legacy `initialize` handshake. |
| [Streamable HTTP](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http) | :heavy_check_mark: | `handleStreamableHttpRequest` serves requests, answering with an SSE stream when a handler emits related notifications and with a JSON body otherwise. `streamableHttpClientChannel` posts each client message, reads JSON and SSE responses, reports a failure on its request id or on the channel when there is none, and mirrors `x-mcp-header` tool parameters. It speaks only 2026-07-28 and does not fall back to an earlier transport. |

## Batching Requests

Batch requests are not supported. Batching was removed from MCP in protocol
version 2025-06-18, and a batch frame is answered with a single invalid
request error response, including for clients which negotiated 2025-03-26.

## Authorization

Authorization is not supported at this time. This package is primarily targeted
at local MCP server usage for now.

## Server Capabilities

This table describes the state of implementation for the
[server capabilities](https://modelcontextprotocol.io/specification/2026-07-28/server).

**Note:** Servers can also invoke all [client capabilities](#client-capabilities),
see [Invoking Client Capabilities](#invoking-client-capabilities).

| Capability | Support | Notes |
| --- | --- | --- |
| [Discovery](https://modelcontextprotocol.io/specification/2026-07-28/server/discover) | :heavy_check_mark: | `MCPServer.discover` answers it on 2026-07-28. `ServerConnection.initializeAcrossVersions` probes with it and falls back to `initialize`. |
| [Prompts](https://modelcontextprotocol.io/specification/2026-07-28/server/prompts) | :heavy_check_mark: |  |
| [Resources](https://modelcontextprotocol.io/specification/2026-07-28/server/resources) | :heavy_check_mark: |  |
| [Tools](https://modelcontextprotocol.io/specification/2026-07-28/server/tools) | :heavy_check_mark: |  |

## Server Utilities

This table describes the state of implementation for the
[server utilities](https://modelcontextprotocol.io/specification/2026-07-28/server).

| Utility | Support | Notes |
| --- | --- | --- |
| [Caching](https://modelcontextprotocol.io/specification/2026-07-28/server/utilities/caching) | :heavy_check_mark: | On 2026-07-28 a server fills in `ttlMs` and `cacheScope` a handler left out with `0` and `private`, and `ServerConnection` caches results for their `ttlMs` (see `maxCachedResponses` and `maxCachedResponseTtl`). |
| [Completion](https://modelcontextprotocol.io/specification/2026-07-28/server/utilities/completion) | :heavy_check_mark: |  |
| [Logging](https://modelcontextprotocol.io/specification/2026-07-28/server/utilities/logging) | :heavy_check_mark: | [Deprecated](https://modelcontextprotocol.io/specification/2026-07-28/deprecated) in 2026-07-28. There `LoggingSupport` takes the level from each request, and `logging/setLevel` is served only on earlier versions. |
| [Pagination](https://modelcontextprotocol.io/specification/2026-07-28/server/utilities/pagination) | :construction: | https://github.com/dart-lang/ai/issues/28 |

## Client Capabilities

This table describes the state of implementation for the client
[capabilities](https://modelcontextprotocol.io/specification/2026-07-28/client).

**Note:** Clients can also invoke all [server capabilities](#server-capabilities)
and [server utilities](#server-utilities),
see [Invoking Server Capabilities and Utilities](#invoking-server-capabilities-and-utilities).

| Capability | Support | Notes |
| --- | --- | --- |
| [Roots](https://modelcontextprotocol.io/specification/2026-07-28/client/roots)| :heavy_check_mark: | [Deprecated](https://modelcontextprotocol.io/specification/2026-07-28/deprecated) in 2026-07-28, where the server asks for roots through an `InputRequiredResult`. |
| [Sampling](https://modelcontextprotocol.io/specification/2026-07-28/client/sampling)| :heavy_check_mark: | [Deprecated](https://modelcontextprotocol.io/specification/2026-07-28/deprecated) in 2026-07-28, where the server asks for sampling through an `InputRequiredResult`. |
| [Elicitation](https://modelcontextprotocol.io/specification/2026-07-28/client/elicitation)| :heavy_check_mark: | `ElicitationFormSupport`, `ElicitationUrlSupport` ([elicitations_client.dart](example/elicitations_client.dart)) |
