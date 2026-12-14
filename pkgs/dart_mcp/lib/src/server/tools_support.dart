// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of 'server.dart';

/// A mixin for MCP servers which support the `tools` capability.
///
/// Servers should register tools using the [registerTool] method, typically
/// inside the [initialize] method, but they may also be registered after
/// initialization if needed.
///
/// See https://modelcontextprotocol.io/docs/concepts/tools.
base mixin ToolsSupport on MCPServer {
  /// The registered tools by name.
  final Map<String, Tool> _registeredTools = {};

  /// The tools registered on this server, by name.
  ///
  /// [registerTool] and [unregisterTool] are what change this; the view
  /// itself is read only. Reading it does not run [listTools], so a transport
  /// can look a tool up without invoking an override.
  late final Map<String, Tool> registeredTools = UnmodifiableMapView(
    _registeredTools,
  );

  /// The registered tool implementations by name.
  final Map<String, FutureOr<CallToolResponse> Function(CallToolRequest)>
  _registeredToolImpls = {};

  /// Invoked during server feature registration.
  ///
  /// Tools should usually be registered in this function using [registerTool]
  /// when possible.
  ///
  /// If tools are registered after [initialized] completes, then the server
  /// will notify the client
  @override
  FutureOr<void> initialize(MCPServerInitialization initialization) async {
    registerRequestHandler(ListToolsRequest.methodName, listTools);
    registerRequestHandler(CallToolRequest.methodName, callTool);

    await super.initialize(initialization);
    (capabilities.tools ??= Tools()).listChanged = true;
  }

  /// Register [tool] to call [impl] when invoked.
  ///
  /// If this server is already initialized and still connected to a client,
  /// then the client will be notified that the tools list has changed.
  ///
  /// Throws a [StateError] if there is already a [Tool] registered with the
  /// same name.
  ///
  /// If [validateArguments] is true, then request arguments are automatically
  /// validated against the [tool]s input schema.
  void registerTool(
    Tool tool,
    FutureOr<CallToolResponse> Function(CallToolRequest) impl, {
    bool validateArguments = true,
  }) {
    if (_registeredTools.containsKey(tool.name)) {
      throw StateError(
        'Failed to register tool ${tool.name}, it is already registered',
      );
    }
    _registeredTools[tool.name] = tool;
    _registeredToolImpls[tool.name] =
        validateArguments
            ? (request) {
              final errors = tool.inputSchema.validate(
                request.arguments ?? const <String, Object?>{},
              );
              if (errors.isNotEmpty) {
                if (errors.any((e) => e.error.isSchemaError)) {
                  throw RpcException(
                    error_code.INTERNAL_ERROR,
                    'Invalid input schema for tool "${tool.name}": '
                    '${errors.map((e) => e.toErrorString()).join('; ')}',
                  );
                }
                return CallToolResult(
                  content: [
                    Content.text(
                      text:
                          'Invalid tool arguments, make sure to read the '
                          'schema and try again:',
                    ),
                    for (final error in errors)
                      Content.text(text: error.toErrorString()),
                  ],
                  isError: true,
                );
              }
              return impl(request);
            }
            : impl;

    if (ready) {
      _notifyToolListChanged();
    }
  }

  /// Un-registers a [Tool] by [name].
  ///
  /// Does not error if the tool hasn't been registered yet.
  void unregisterTool(String name) {
    _registeredTools.remove(name);
    _registeredToolImpls.remove(name);

    if (ready) {
      _notifyToolListChanged();
    }
  }

  /// Returns the list of supported tools for this server.
  ///
  /// This returns a [FutureOr] so that overrides may perform async work.
  @mustCallSuper
  FutureOr<ListToolsResult> listTools([ListToolsRequest? request]) =>
      ListToolsResult(tools: [for (var tool in _registeredTools.values) tool]);

  /// Invoked when one of the registered tools is called.
  ///
  /// Throws an [RpcException] with the `-32602` code if no tool is registered
  /// as `request.name`, carrying that name as `data.name`. A registered tool
  /// that throws anything else is answered with an `isError` result instead.
  /// See https://modelcontextprotocol.io/specification/2026-07-28/server/tools#error-handling.
  @mustCallSuper
  Future<CallToolResponse> callTool(CallToolRequest request) async {
    final impl = _registeredToolImpls[request.name];
    if (impl == null) {
      throw RpcException(
        error_code.INVALID_PARAMS,
        'Tool not found',
        data: {Keys.name: request.name},
      );
    }

    try {
      return await impl(request);
    } catch (e, s) {
      if (e is RpcException) {
        // These exceptions should bubble up as proper RPC errors and not be
        // converted into failed tool call responses.
        rethrow;
      }
      return CallToolResult(
        isError: true,
        content: [TextContent(text: '$e\n$s')],
      );
    }
  }

  /// Called whenever the list of tools changes, it is the job of the client to
  /// then ask again for the list of tools.
  void _notifyToolListChanged() => sendNotification(
    ToolListChangedNotification.methodName,
    ToolListChangedNotification(),
  );
}
