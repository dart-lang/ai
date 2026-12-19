// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of 'server.dart';

typedef ReadResourceHandler =
    FutureOr<ReadResourceResponse?> Function(ReadResourceRequest);

/// A mixin for MCP servers which support the `resources` capability.
///
/// Servers should add [Resource]s using the [addResource] method, typically
/// inside the [initialize] method or constructor, but they may also be added
/// after initialization if needed.
///
/// Resources can later be removed using [removeResource], or the client can be
/// notified of updates using [updateResource].
///
/// Implements the `subscribe` and `listChanges` capabilities for clients, so
/// they can be notified of changes to resources.
///
/// Any [ResourceTemplate]s, should typically be added in [initialize] method or
/// the constructor using [addResourceTemplate]. There is no notification
/// protocol for templates which are added after a client requests them once, so
/// they should be added eagerly.
///
/// See https://modelcontextprotocol.io/docs/concepts/resources.
base mixin ResourcesSupport on MCPServer {
  /// The current resources by URI.
  final Map<String, Resource> _resources = {};

  /// The current resource implementations by URI.
  final Map<String, ReadResourceHandler> _resourceImpls = {};

  /// All the resource templates supported by this server, see
  /// [addResourceTemplate].
  final List<({ResourceTemplate template, ReadResourceHandler handler})>
  _resourceTemplates = [];

  /// The active legacy and modern resource update subscriptions by URI.
  final Map<String, _ResourceUpdateSubscription> _subscribedResources = {};

  /// The [StreamController] which controls [ResourceListChangedNotification]s.
  final StreamController<void> _resourceListChangedController =
      StreamController<void>();

  /// At most, updates for the same resource or list of resources will only be
  /// sent once per this [Duration].
  ///
  /// Override this getter in subtypes in order to configure the delay.
  Duration get resourceUpdateThrottleDelay => const Duration(milliseconds: 500);

  /// Invoked during server feature registration.
  ///
  /// Resources should usually be added in this function using [addResource]
  /// when possible.
  ///
  /// If resources are added, updated, or removed after [initialized] completes,
  /// then the client will be notified of the changes based on their
  /// subscription preferences.
  @override
  FutureOr<void> initialize(MCPServerInitialization initialization) async {
    registerRequestHandler(ListResourcesRequest.methodName, listResources);
    registerRequestHandler(
      ListResourceTemplatesRequest.methodName,
      listResourceTemplates,
    );

    registerRequestHandler(ReadResourceRequest.methodName, readResource);

    registerRequestHandler(SubscribeRequest.methodName, subscribeResource);
    registerRequestHandler(UnsubscribeRequest.methodName, unsubscribeResource);

    await super.initialize(initialization);
    (capabilities.resources ??= Resources())
      ..listChanged = true
      ..subscribe = true;
    runOutsideRequest(
      () => _resourceListChangedController.stream
          .throttle(resourceUpdateThrottleDelay, trailing: true)
          .listen(
            (_) => sendNotification(
              ResourceListChangedNotification.methodName,
              ResourceListChangedNotification(),
            ),
          ),
    );
  }

  @override
  Future<void> shutdown() async {
    await super.shutdown();
    await _resourceListChangedController.close();
    final subscribed = _subscribedResources.values.toList();
    _subscribedResources.clear();
    await subscribed
        .map((subscription) => subscription.controller.close())
        .wait;
  }

  /// Register [resource] to call [impl] when invoked.
  ///
  /// If this server is already initialized and still connected to a client,
  /// then the client will be notified that the resources list has changed.
  ///
  /// Throws a [StateError] if there is already a [Resource] registered with the
  /// same name.
  void addResource(
    Resource resource,
    FutureOr<ReadResourceResponse> Function(ReadResourceRequest) impl,
  ) {
    if (_resources.containsKey(resource.uri)) {
      throw StateError(
        'Failed to add resource ${resource.name}, there is already a '
        'resource that exists at the URI ${resource.uri}.',
      );
    }
    _resources[resource.uri] = resource;
    _resourceImpls[resource.uri] = impl;

    if (ready) {
      _notifyResourceListChanged();
    }
  }

  /// Adds the [ResourceTemplate] [template] with [handler].
  ///
  /// When reading resources, first regular resources added by [addResource]
  /// are prioritized. Then, we call the [handler] for each [template], in the
  /// order they were added (using this method), and the first one to return a
  /// non-null response wins. This package does not automatically handle
  /// matching of templates and handlers must accept URIs in any form.
  ///
  /// Throws a [StateError] if there is already a template registered with the
  /// same uri template.
  void addResourceTemplate(
    ResourceTemplate template,
    ReadResourceHandler handler,
  ) {
    if (_resourceTemplates.any(
      (t) => t.template.uriTemplate == template.uriTemplate,
    )) {
      throw StateError(
        'Failed to add resource template ${template.name}, there is '
        'already a resource template with the same uri pattern '
        '${template.uriTemplate}.',
      );
    }
    _resourceTemplates.add((template: template, handler: handler));
  }

  /// Lists all the [ResourceTemplate]s currently available.
  ///
  /// This returns a [FutureOr] so that overrides may perform async work.
  @mustCallSuper
  FutureOr<ListResourceTemplatesResult> listResourceTemplates([
    ListResourceTemplatesRequest? request,
  ]) {
    return ListResourceTemplatesResult(
      resourceTemplates: [
        for (var descriptor in _resourceTemplates) descriptor.template,
      ],
    );
  }

  /// Notifies the client that [resource] has been updated.
  ///
  /// [resource] replaces the one listed at its URI, so `resources/list`
  /// returns its new metadata, such as its description or size.
  ///
  /// The implementation of that resource can optionally be updated, otherwise
  /// the previous implementation will be used.
  ///
  /// Throws a [StateError] if [resource] does not exist.
  void updateResource(
    Resource resource, {
    FutureOr<ReadResourceResponse> Function(ReadResourceRequest)? impl,
  }) {
    if (!_resources.containsKey(resource.uri)) {
      throw StateError(
        'Failed to update resource ${resource.name}, there is no resource '
        'at the URI ${resource.uri}, you must add it first using addResource.',
      );
    }
    _resources[resource.uri] = resource;
    if (impl != null) _resourceImpls[resource.uri] = impl;

    _subscribedResources[resource.uri]?.controller.add(
      ResourceUpdatedNotification(uri: resource.uri),
    );
  }

  /// Removes a [Resource] by [uri].
  ///
  /// Does not error if the resource hasn't been added yet.
  void removeResource(String uri) {
    _resources.remove(uri);
    _resourceImpls.remove(uri);
    if (ready) _notifyResourceListChanged();
  }

  /// Lists all the resources currently available.
  ///
  /// This returns a [FutureOr] so that overrides may perform async work.
  @mustCallSuper
  FutureOr<ListResourcesResult> listResources(ListResourcesRequest? request) {
    return ListResourcesResult(resources: _resources.values.toList());
  }

  /// Reads the resource at `request.uri`.
  ///
  /// Throws an [RpcException] with the `-32602` code the 2026-07-28 revision
  /// requires if no resource or template answers the URI, carrying that URI as
  /// `data.uri`. Earlier revisions asked for `-32002` here, which this package
  /// has never sent.
  @mustCallSuper
  FutureOr<ReadResourceResponse> readResource(
    ReadResourceRequest request,
  ) async {
    final impl = _resourceImpls[request.uri];
    if (impl == null) {
      // Check if it matches any resource template.
      for (var descriptor in _resourceTemplates) {
        final response = await descriptor.handler(request);
        if (response != null) return response;
      }
    }

    final response = await impl?.call(request);
    if (response == null) {
      throw RpcException(
        error_code.INVALID_PARAMS,
        'Resource not found',
        data: {Keys.uri: request.uri},
      );
    }
    return response;
  }

  /// Subscribes the client to the resource at `request.uri`.
  ///
  /// Throws an [RpcException] with the `-32602` code if no resource is
  /// registered at that URI, carrying it as `data.uri`, the same answer
  /// [readResource] gives. The spec names no code for this case, see
  /// https://modelcontextprotocol.io/specification/2025-11-25/server/resources#subscriptions.
  @mustCallSuper
  FutureOr<EmptyResult> subscribeResource(SubscribeRequest request) {
    if (!_resources.containsKey(request.uri)) {
      throw RpcException(
        error_code.INVALID_PARAMS,
        'Resource not found',
        data: {Keys.uri: request.uri},
      );
    }

    _sendUpdatesFor(request.uri);

    return EmptyResult();
  }

  /// Starts sending [ResourceUpdatedNotification]s for the resource at [uri].
  ///
  /// [subscribeResource] arms one on the revisions that still answer
  /// `resources/subscribe`, and on 2026-07-28 an acknowledged
  /// `resourceSubscriptions` filter arms one instead. A null [subscriptionId]
  /// marks the legacy subscription; otherwise the listen request owns it.
  void _sendUpdatesFor(String uri, {Object? subscriptionId}) {
    final requestIsActive = captureIncomingRequestActivity();
    final subscription = _subscribedResources.putIfAbsent(
      uri,
      () => runOutsideRequest(() {
        final subscription = _ResourceUpdateSubscription();
        subscription.controller.stream
            .throttle(resourceUpdateThrottleDelay, trailing: true)
            .listen((notification) {
              if (!subscription.hasListeners) return;
              sendNotification(
                ResourceUpdatedNotification.methodName,
                notification,
              );
            });
        return subscription;
      }),
    );
    // The legacy protocol has no subscription IDs, so null marks its owner.
    if (subscriptionId == null) {
      subscription.hasLegacyOwner = true;
    } else {
      subscription.modernOwners[subscriptionId] = requestIsActive;
    }
  }

  /// Removes one owner from the resource update subscription for [uri].
  Future<void> _stopUpdatesFor(String uri, {Object? subscriptionId}) async {
    final subscription = _subscribedResources[uri];
    if (subscription == null) return;
    if (!subscription.stopUpdates(subscriptionId)) return;
    _subscribedResources.remove(uri);
    await subscription.controller.close();
  }

  /// Unsubscribes the client to the resource at `request.uri`.
  @mustCallSuper
  Future<EmptyResult> unsubscribeResource(UnsubscribeRequest request) async {
    await _stopUpdatesFor(request.uri);
    return EmptyResult();
  }

  /// Called whenever the list of resources changes, it is the job of the client
  /// to then ask again for the list of tools.
  void _notifyResourceListChanged() => _resourceListChangedController.add(null);
}

/// A single throttled wire subscription and every protocol owner of it.
final class _ResourceUpdateSubscription {
  final controller = StreamController<ResourceUpdatedNotification>();

  /// The `subscriptions/listen` requests holding this subscription open, keyed
  /// by the subscription ID each one was acknowledged under.
  ///
  /// A value answers whether its own request is still uncancelled, and an
  /// update goes out once any owner answers `true`.
  final modernOwners = <Object, bool Function()>{};

  bool hasLegacyOwner = false;

  /// Whether the legacy owner or an uncancelled listen request wants updates.
  bool get hasListeners =>
      hasLegacyOwner || modernOwners.values.any((isActive) => isActive());

  /// Removes the owner [subscriptionId] and returns whether no owner remains
  /// registered, so the caller can close the subscription.
  ///
  /// A null [subscriptionId] is the legacy owner, since the legacy protocol
  /// has no subscription IDs. A cancelled listen request still counts until it
  /// is removed here.
  bool stopUpdates(Object? subscriptionId) {
    if (subscriptionId == null) {
      hasLegacyOwner = false;
    } else {
      modernOwners.remove(subscriptionId);
    }
    return !hasLegacyOwner && modernOwners.isEmpty;
  }
}
