# Gemini Workspace Context

This is a living document describing the general structure of this repo and best practices, targeted specifically at coding agents. It should be actively kept up to date if any information is discovered to be out of date, or new features are added which would be relevant to have as context in the future.

## Project Overview

This repository contains a set of Dart packages for building AI-powered tools and applications. The core of the repository is the implementation of the Model Context Protocol (MCP), which allows AI models to interact with local development tools.

The packages in this repository are:

- **`dart_mcp`**: A Dart package for creating MCP (Model Context Protocol) servers and clients. It provides the foundational building blocks for communication between AI models and development tools.
- **`dart_mcp_server`**: An MCP server for Dart projects that exposes a variety of Dart and Flutter development tools to AI-assistant clients. This allows AI models to perform actions like running tests, formatting code, analyzing projects, and more.
- **`manual_evals`**: An experimental suite of skills and evaluation tools designed for AI agents to benchmark skills, inspect environments, analyze tool usage, and conduct automated A/B evaluations.
- **`skills`**: A CLI for managing AI skills shipped in Dart/Flutter packages and git repositories. See `pkgs/skills/AGENTS.md` for detailed package context.

The project is experimental and under active development.

## Code Structure

### `dart_mcp` package

This package provides the core infrastructure for MCP communication.

- **`lib/client.dart` & `lib/server.dart`**: These are the main entry points for creating MCP clients and servers. They export the `MCPClient` and `MCPServer` base classes.
- **`lib/stdio.dart`**: Provides a utility for creating a `StreamChannel` over standard I/O, which is the primary transport mechanism used for communication between the client and server.
- **`lib/streamable_http.dart`**: Provides the Streamable HTTP transport, which is how the `2026-07-28` protocol version is served. `handleStreamableHttpRequest` serves requests on the server side and `streamableHttpClientChannel` connects a client to a server.
- **`lib/src/api/api.dart`**: This is a crucial file that defines the entire MCP API as a set of Dart classes. It includes definitions for all requests, responses, and notifications, structured according to the MCP specification. This file is the source of truth for the data structures that are exchanged between the client and server.
- **`lib/src/client/client.dart`**: Contains the implementation of the `MCPClient`. This class is responsible for connecting to a server, sending requests, and handling responses and notifications. It can be extended with mixins to add support for client-side capabilities.
- **`lib/src/server/server.dart`**: Contains the implementation of the `MCPServer`. This is the base class that developers can extend to create their own MCP servers. It handles the initial handshake with the client and provides a framework for adding server-side capabilities through mixins.
- **`lib/src/shared.dart`**: Contains the `MCPBase` class, which encapsulates the common logic for JSON-RPC 2.0 communication, including registering method handlers, sending requests, and handling progress notifications.

#### Core Mixins (`dart_mcp`)

The `dart_mcp` package provides a set of mixins that add specific MCP capabilities to a client or server.

##### Client-Side Mixins (for `MCPClient`)

These are located in `lib/src/client/` and are mixed into an `MCPClient` implementation.

- **`RootsSupport`**: Manages the list of project root directories. It handles `listRoots` requests from the server and notifies the server whenever the list of roots changes. This is crucial for providing context to the server's tools.
- **`SamplingSupport`**: Allows the server to send prompts _to_ the client's LLM. The client is responsible for implementing `handleCreateMessage`, which should typically involve getting user consent before sending the prompt to the LLM and returning the response.
- **`ElicitationFormSupport`** and **`ElicitationUrlSupport`**: Handle requests from the server that require direct user input, either through a form (e.g., asking a question, requesting a file path) or by sending the user to a URL. The client must implement the `handleElicitation` method to define how it collects this input from the user. `ElicitationSupport` is a deprecated alias for `ElicitationFormSupport`.

##### Server-Side Mixins (for `MCPServer`)

These are located in `lib/src/server/` and are mixed into an `MCPServer` implementation.

- **`ToolsSupport`**: The core of most MCP servers. It allows you to `registerTool` and `unregisterTool`, exposing functions that the client's AI can call. It handles listing the available tools and invoking them when requested.
- **`ResourcesSupport`**: Manages exposing data and files to the client as "resources". You can `addResource`, `updateResource`, and `removeResource`. It also supports `ResourceTemplate`s for dynamic resources and handles client subscriptions to be notified of resource changes.
- **`PromptsSupport`**: Allows the server to provide a list of pre-defined prompts to the client. The client can then request a specific prompt by name, and the server will return the fully-formed prompt content.
- **`LoggingSupport`**: Provides a structured way for the server to send log messages to the client. It supports different logging levels, and the client can change the active level.
- **`CompletionsSupport`**: Adds the ability for the server to provide custom code-completion suggestions to the client.
- **`RootsTrackingSupport`**: A utility mixin for servers that works with `RootsSupport` on the client. It automatically tracks the client's project roots, updating its internal list whenever the client sends a notification that the roots have changed. Deprecated, since 2026-07-28 deprecated roots.
- **`ElicitationRequestSupport`**: The server-side counterpart to `ElicitationFormSupport` and `ElicitationUrlSupport`. It provides capability checks and, before `2026-07-28`, completion notifications for elicitation. To ask the client for input, a handler answers with an `InputRequiredResult` (see the "Asking the Client for Input" section of `pkgs/dart_mcp/README.md`).
- **`SubscriptionsSupport`**: Serves `subscriptions/listen` requests from `2026-07-28` on, which is how a client hears list changed and resource updated notifications on that version. The client side is `ServerConnection.listen`.

### `dart_mcp_server` package

This package is a concrete implementation of an MCP server that exposes a rich set of tools for Dart and Flutter development.

- **`bin/dart_mcp_server.dart`**: The main entry point for the server executable.
- **`lib/dart_mcp_server.dart`**: Exports the main `DartMCPServer` class.
- **`lib/src/server.dart`**: This is the core of the `dart_mcp_server` package. The `DartMCPServer` class extends `MCPServer` from the `dart_mcp` package and uses a series of mixins to add a wide range of tools. It also handles command-line argument parsing, logging, and analytics.
- **`lib/src/mixins/`**: This directory is where the implementations of the various tools are located. Each file is a mixin that adds a specific set of capabilities to the `DartMCPServer`. This is a great place to look to understand how a specific tool is implemented.
  - **`flutter_launcher.dart`**: Provides tools for launching and managing Flutter applications (`launch_app`, `stop_app`, `list_devices`, `get_app_logs`, `list_running_apps`). The `launch_app` tool accepts an `args` list for passing extra `flutter run` flags such as `--flavor`, `--dart-define`, and `--dart-define-from-file`. Managed flags (`--print-dtd`, `--machine`, `--device-id`, `--target`) are blocked and must be provided via their dedicated parameters.
  - **`analyzer.dart`**: Provides tools for static analysis of Dart code.
  - **`dash_cli.dart`**: Provides tools related to the `dash` command-line tool.
  - **`dtd.dart`**: Implements support for the Dart Tooling Daemon (DTD), which allows the server to interact with running Dart and Flutter applications. This is used for features like hot reload and inspecting the widget tree.
  - **`prompts.dart`**: Implements support for prompts.
  - **`pub_dev_search.dart`**: Implements the `pub_dev_search` tool for searching for packages on pub.dev.
  - **`pub.dart`**: Provides tools for interacting with the Dart package manager (`pub`), such as adding and removing dependencies.
  - **`roots_fallback_support.dart`**: Manages the `roots` tool and automatic project root discovery from tool arguments.

### `manual_evals` package

**Experimental**: This package provides shared Dart library utilities (`lib/manual_evals.dart`) and agent skills (`skills/`) for benchmarking skills, inspecting environments, analyzing tool usage, and running automated A/B evaluations.

- **`lib/manual_evals.dart`**: Shared evaluation utilities imported by skill scripts.
- **`skills/`**: Agent skills distributed with the package (prefixed with `manual-evals-` per `package:skills` conventions). Each skill that includes helper scripts (`scripts/`) ships its own standalone `pubspec.yaml` depending on `package:manual_evals` so `dart run` can resolve dependencies in `.pub-cache/` when invoked from a target project. During local development in this repository, an untracked `pubspec_overrides.yaml` in each skill directory points `manual_evals` to `../..`.

## Building and Running

The packages in this repository are standard Dart packages. To use them, you can add them as dependencies in your `pubspec.yaml` file.

### Running the MCP Server

The `dart_mcp_server` can be run directly from the command line:

```bash
dart run pkgs/dart_mcp_server/bin/dart_mcp_server.dart
```

However, it's intended to be run by an MCP client, such as the Gemini CLI.

### Running Tests

Tests can be run using the `dart test` command in each package's directory.

```bash
# To run tests for dart_mcp
(cd pkgs/dart_mcp && dart test)

# To run tests for dart_mcp_server
(cd pkgs/dart_mcp_server && dart test)
```

## Development Conventions

- **Code Style**: The project follows the standard Dart and Flutter team linting rules, enforced by the `dart_flutter_team_lints` package.
- **Testing**: The project has a suite of unit tests that use the `test` package. Tests are located in the `test` directory of each package. The tests for `dart_mcp_server` use a `TestHarness` to start a server and make requests to it.
- **Dependencies**: The project uses standard Dart package management with `pubspec.yaml` files.
- **Contributions**: The `CONTRIBUTING.md` file contains information about contributing to the project.
- **Test Apps**: Use the `test_descriptor` package to create apps for testing, or use the fixture apps in `pkgs/dart_mcp_server/test_fixtures`.
- **Formatting**: Always format code using `dart format` after making changes.