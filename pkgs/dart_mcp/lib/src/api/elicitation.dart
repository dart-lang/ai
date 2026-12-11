// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of 'api.dart';

/// The mode of an elicitation request.
enum ElicitationMode { form, url }

/// The parameters for an `elicitation/create` request.
extension type ElicitRequest._fromMap(Map<String, Object?> _value)
    implements Request {
  static const methodName = 'elicitation/create';

  /// Creates a form-mode elicitation request.
  static const form = ElicitRequest.new;

  @Deprecated('Use `ElicitRequest.form` instead.')
  factory ElicitRequest({
    required String message,
    required ObjectSchema requestedSchema,
    MetaWithProgressToken? meta,
  }) {
    assert(
      validateRequestedSchema(requestedSchema),
      'Invalid requestedSchema. Must be a flat object of primitive values.',
    );
    return ElicitRequest._fromMap({
      Keys.mode: ElicitationMode.form.name,
      Keys.message: message,
      Keys.requestedSchema: requestedSchema,
      if (meta != null) Keys.meta: meta,
    });
  }

  /// Creates a URL-mode elicitation request.
  ///
  /// See [ElicitRequest.elicitationId] for when to pass [elicitationId].
  factory ElicitRequest.url({
    required String message,
    required String url,
    String? elicitationId,
    MetaWithProgressToken? meta,
  }) {
    return ElicitRequest._fromMap({
      Keys.mode: ElicitationMode.url.name,
      Keys.message: message,
      Keys.url: url,
      if (elicitationId != null) Keys.elicitationId: elicitationId,
      if (meta != null) Keys.meta: meta,
    });
  }

  /// The mode of this elicitation as it came in, before [mode] resolves it.
  ///
  /// Null when the sender named no mode, which [mode] reads as
  /// [ElicitationMode.form]. A caller that has to tell a missing mode apart
  /// from an unknown one reads this instead, since [mode] throws on the
  /// second.
  Object? get rawMode => _value[Keys.mode];

  /// The mode of this elicitation.
  ElicitationMode get mode {
    final mode = rawMode;
    // Default to form for backward compatibility unless specified.
    if (mode == null) return ElicitationMode.form;
    return ElicitationMode.values.firstWhere((value) => value.name == mode);
  }

  /// A message to display to the user when collecting the response.
  String get message {
    final message = _value[Keys.message] as String?;
    if (message == null) {
      throw ArgumentError('Missing required message field in $ElicitRequest');
    }
    return message;
  }

  /// A unique identifier for the elicitation.
  ///
  /// Only 2025-11-25 sends this, and requires it for [ElicitationMode.url].
  /// 2026-07-28 removed it. When it is null, a server fills in a unique id
  /// before sending the request to a 2025-11-25 client.
  String? get elicitationId => _value[Keys.elicitationId] as String?;

  /// The URL that the user should navigate to.
  ///
  /// Required for [ElicitationMode.url].
  String? get url => _value[Keys.url] as String?;

  /// A flat object schema of primitive or enum properties describing the
  /// expected response.
  ///
  /// Required for [ElicitationMode.form].
  ///
  /// See https://modelcontextprotocol.io/specification/2026-07-28/schema#primitiveschemadefinition.
  ObjectSchema? get requestedSchema =>
      _value[Keys.requestedSchema] as ObjectSchema?;

  /// Whether [schema] is a valid flat object of primitive or enum properties.
  ///
  /// See https://modelcontextprotocol.io/specification/2026-07-28/schema#primitiveschemadefinition.
  static bool validateRequestedSchema(ObjectSchema schema) {
    final value = schema._value;
    if (schema.type != JsonType.object ||
        _hasSchemaCombinators(value) ||
        !_hasValidAnnotations(value)) {
      return false;
    }
    if (value.containsKey(Keys.patternProperties) ||
        value.containsKey(Keys.propertyNames) ||
        value.containsKey(Keys.const_)) {
      return false;
    }
    if (value.containsKey(r'$schema') && value[r'$schema'] is! String) {
      return false;
    }
    if (value.containsKey(Keys.additionalProperties) &&
        value[Keys.additionalProperties] is! bool) {
      return false;
    }
    if (value.containsKey(Keys.unevaluatedProperties) &&
        value[Keys.unevaluatedProperties] is! bool) {
      return false;
    }
    if (value.containsKey(Keys.minProperties) &&
        value[Keys.minProperties] is! int) {
      return false;
    }
    if (value.containsKey(Keys.maxProperties) &&
        value[Keys.maxProperties] is! int) {
      return false;
    }
    if (value.containsKey(Keys.required) &&
        !_isStringList(value[Keys.required])) {
      return false;
    }

    if (!value.containsKey(Keys.properties)) {
      return true;
    }
    final properties = value[Keys.properties];
    if (properties is! Map ||
        (properties is! Map<String, Object?> &&
            !properties.keys.every((key) => key is String))) {
      return false;
    }

    return properties.values.every(
      (propertySchema) =>
          propertySchema is Map<String, Object?> &&
          _isValidPropertySchema(Schema.fromMap(propertySchema)),
    );
  }

  static bool _isValidPropertySchema(Schema propertySchema) {
    final value = propertySchema._value;
    if (EnumSchema.fromMap(value).isWellFormed) return true;
    if (_hasSchemaCombinators(value) ||
        !_hasValidAnnotations(value) ||
        value.containsKey(Keys.const_)) {
      return false;
    }

    return switch (propertySchema.type) {
      JsonType.string => _isValidStringProperty(value),
      JsonType.num || JsonType.int => _isValidNumberProperty(value),
      JsonType.bool =>
        !value.containsKey(Keys.enum_) &&
            !value.containsKey(Keys.enumNames) &&
            (!value.containsKey(Keys.default_) || value[Keys.default_] is bool),
      // ignore: deprecated_member_use_from_same_package
      JsonType.enumeration => _isValidLegacyEnumerationProperty(value),
      JsonType.list || JsonType.object || JsonType.nil || null => false,
    };
  }

  static bool _isValidStringProperty(Map<String, Object?> value) {
    if (value.containsKey(Keys.enum_) ||
        value.containsKey(Keys.enumNames) ||
        value.containsKey(Keys.pattern)) {
      return false;
    }
    if (value.containsKey(Keys.minLength) && value[Keys.minLength] is! int) {
      return false;
    }
    if (value.containsKey(Keys.maxLength) && value[Keys.maxLength] is! int) {
      return false;
    }
    if (value.containsKey(Keys.default_) && value[Keys.default_] is! String) {
      return false;
    }
    if (value.containsKey(Keys.format)) {
      final format = value[Keys.format];
      if (!StringFormat.values.any((f) => f.name == format)) {
        return false;
      }
    }
    return true;
  }

  static bool _isValidNumberProperty(Map<String, Object?> value) {
    if (value.containsKey(Keys.enum_) || value.containsKey(Keys.enumNames)) {
      return false;
    }
    for (final key in const [
      Keys.default_,
      Keys.minimum,
      Keys.maximum,
      Keys.exclusiveMinimum,
      Keys.exclusiveMaximum,
      Keys.multipleOf,
    ]) {
      if (value.containsKey(key) && value[key] is! num) {
        return false;
      }
    }
    return true;
  }

  static bool _isValidLegacyEnumerationProperty(Map<String, Object?> value) {
    if (value.containsKey(Keys.pattern)) return false;
    if (value.containsKey(Keys.minLength) && value[Keys.minLength] is! int) {
      return false;
    }
    if (value.containsKey(Keys.maxLength) && value[Keys.maxLength] is! int) {
      return false;
    }
    if (value.containsKey(Keys.default_) && value[Keys.default_] is! String) {
      return false;
    }
    if (value.containsKey(Keys.enumNames)) {
      final values = value[Keys.enum_];
      final names = value[Keys.enumNames];
      return values is List<Object?> &&
          names is List<Object?> &&
          _isStringList(values) &&
          _isStringList(names) &&
          names.length == values.length;
    }
    if (value.containsKey(Keys.enum_)) {
      return _isStringList(value[Keys.enum_]);
    }
    return true;
  }
}

/// The client's response to an `elicitation/create` request.
extension type ElicitResult.fromMap(Map<String, Object?> _value)
    implements Result {
  factory ElicitResult({
    required ElicitationAction action,
    Map<String, Object?>? content,
  }) => ElicitResult.fromMap({
    Keys.action: action.name,
    if (content != null) Keys.content: content,
  });

  /// The action taken by the user in response to an elicitation request.
  ///
  /// - [ElicitationAction.accept]: The user accepted the request and provided
  ///   the requested information.
  /// - [ElicitationAction.decline]: The user explicitly declined the action.
  /// - [ElicitationAction.cancel]: The user dismissed without making an
  ///   explicit choice.
  ElicitationAction get action {
    var action = _value[Keys.action] as String?;
    if (action == null) {
      throw ArgumentError('Missing required action field in $ElicitResult');
    }
    // There was a bug in the initial schema, where the `decline` action was
    // named `reject` instead. Handle using that as an alias for `decline` in
    // case some clients use the old name.
    if (action == 'reject') action = Keys.decline;

    return ElicitationAction.values.firstWhere((value) => value.name == action);
  }

  /// The content of the response, if the user accepted the request.
  ///
  /// Must be `null` if the user didn't accept the request, or if it was a
  /// URL-mode elicitation.
  ///
  /// The content must conform to the [ElicitRequest]'s `requestedSchema` in
  /// form mode.
  Map<String, Object?>? get content =>
      _value[Keys.content] as Map<String, Object?>?;
}

/// The action taken by the user in response to an elicitation request.
enum ElicitationAction {
  /// The user accepted the request and provided the requested information.
  accept,

  /// The user explicitly declined the action.
  decline,

  /// The user dismissed without making an explicit choice.
  cancel;

  @Deprecated('Use `ElicitationAction.decline` instead.')
  static const reject = decline;
}

/// A notification from the server to the client that a URL elicitation has
/// completed.
extension type ElicitationCompleteNotification.fromMap(
  Map<String, Object?> _value
) implements Notification {
  static const methodName = 'notifications/elicitation/complete';

  factory ElicitationCompleteNotification({
    required String elicitationId,
    Meta? meta,
  }) => ElicitationCompleteNotification.fromMap({
    Keys.elicitationId: elicitationId,
    if (meta != null) Keys.meta: meta,
  });

  /// The identifier of the completed elicitation.
  String get elicitationId {
    final id = _value[Keys.elicitationId] as String?;
    if (id == null) {
      throw ArgumentError(
        'Missing elicitationId in $ElicitationCompleteNotification',
      );
    }
    return id;
  }
}
