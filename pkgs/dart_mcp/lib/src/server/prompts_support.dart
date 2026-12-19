// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of 'server.dart';

/// A mixin for MCP servers which support the `prompts` capability.
///
/// Call [addPrompt] to add new prompts, and [removePrompt] to delete prompts,
/// these are typically done in the [initialize] method, but may be done at any
/// time.
///
/// Supports `listChanged` notifications for changes to the prompts list.
///
/// See https://modelcontextprotocol.io/docs/concepts/prompts.
base mixin PromptsSupport on MCPServer {
  /// The added prompts by name.
  final Map<String, Prompt> _prompts = {};

  /// The added prompt implementations by name.
  final Map<String, FutureOr<GetPromptResponse> Function(GetPromptRequest)>
  _promptImpls = {};

  @override
  FutureOr<void> initialize(MCPServerInitialization initialization) async {
    registerRequestHandler(ListPromptsRequest.methodName, listPrompts);

    registerRequestHandler(GetPromptRequest.methodName, getPrompt);

    await super.initialize(initialization);
    (capabilities.prompts ??= Prompts()).listChanged = true;
  }

  /// Lists the available prompts.
  @mustCallSuper
  FutureOr<ListPromptsResult> listPrompts([ListPromptsRequest? request]) =>
      ListPromptsResult(prompts: _prompts.values.toList());

  /// Gets the response for a given prompt.
  ///
  /// Throws an [RpcException] with the `-32602` code if no prompt is
  /// registered as `request.name`, carrying that name as `data.name`. Also
  /// throws one, without calling the prompt's handler, when `request` leaves
  /// out an argument the prompt marks as required, listing the missing names
  /// as `data.arguments`. See
  /// https://modelcontextprotocol.io/specification/2026-07-28/server/prompts#error-handling.
  @mustCallSuper
  FutureOr<GetPromptResponse> getPrompt(GetPromptRequest request) {
    final impl = _promptImpls[request.name];
    if (impl == null) {
      throw RpcException(
        error_code.INVALID_PARAMS,
        'Prompt not found',
        data: {Keys.name: request.name},
      );
    }
    final arguments = request.arguments;
    final missingArguments = [
      for (final argument
          in _prompts[request.name]!.arguments ?? const <PromptArgument>[])
        if (argument.required == true && arguments?[argument.name] == null)
          argument.name,
    ];
    if (missingArguments.isNotEmpty) {
      throw RpcException(
        error_code.INVALID_PARAMS,
        'Missing required prompt arguments',
        data: {Keys.name: request.name, Keys.arguments: missingArguments},
      );
    }
    return impl(request);
  }

  /// Adds a prompt and notifies clients that the list has changed.
  void addPrompt(
    Prompt prompt,
    FutureOr<GetPromptResponse> Function(GetPromptRequest) impl,
  ) {
    if (_prompts.containsKey(prompt.name)) {
      throw StateError(
        'Failed to add prompt ${prompt.name}, it already exists',
      );
    }
    _prompts[prompt.name] = prompt;
    _promptImpls[prompt.name] = impl;
    if (ready) {
      _notifyPromptListChanged();
    }
  }

  /// Removes a prompt and notifies clients that the list has changed.
  void removePrompt(String name) {
    _prompts.remove(name);
    _promptImpls.remove(name);
    if (ready) {
      _notifyPromptListChanged();
    }
  }

  /// Notifies clients that the prompts list has changed.
  void _notifyPromptListChanged() => sendNotification(
    PromptListChangedNotification.methodName,
    PromptListChangedNotification(),
  );
}
