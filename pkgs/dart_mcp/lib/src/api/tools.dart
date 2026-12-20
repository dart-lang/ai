// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of 'api.dart';

/// Sent from the client to request a list of tools the server has.
extension type ListToolsRequest.fromMap(Map<String, Object?> _value)
    implements PaginatedRequest {
  static const methodName = 'tools/list';

  factory ListToolsRequest({Cursor? cursor, MetaWithProgressToken? meta}) =>
      ListToolsRequest.fromMap({
        if (cursor != null) Keys.cursor: cursor,
        if (meta != null) Keys.meta: meta,
      });
}

/// The server's response to a tools/list request from the client.
extension type ListToolsResult.fromMap(Map<String, Object?> _value)
    implements PaginatedResult, CacheableResult {
  factory ListToolsResult({
    required List<Tool> tools,
    Cursor? nextCursor,
    int? ttlMs,
    CacheScope? cacheScope,
    Meta? meta,
  }) {
    assert(ttlMs == null || ttlMs >= 0);
    return ListToolsResult.fromMap({
      Keys.tools: tools,
      if (nextCursor != null) Keys.nextCursor: nextCursor,
      if (ttlMs != null) Keys.ttlMs: ttlMs,
      if (cacheScope != null) Keys.cacheScope: cacheScope.name,
      if (meta != null) Keys.meta: meta,
    });
  }

  List<Tool> get tools {
    final tools = (_value[Keys.tools] as List?)?.cast<Tool>();
    if (tools == null) {
      throw ArgumentError('Missing ${Keys.tools} field in $ListToolsResult');
    }
    return tools;
  }
}

/// A response to a `tools/call` request, which is either a [CallToolResult]
/// or an [InputRequiredResult].
///
/// Check [isInputRequired] and then cast to one of those.
///
/// This type is not intended to be constructed directly and thus has no public
/// constructor.
extension type CallToolResponse._fromMap(Map<String, Object?> _value)
    implements Result {
  /// A complete result with no input required.
  static const callToolResult = CallToolResult.new;

  /// A result that requires further input from the client.
  static const inputRequiredResult = InputRequiredResult.new;
}

/// The server's completed response to a tool call.
///
/// Any errors that originate from the tool SHOULD be reported inside the result
/// object, with `isError` set to true, _not_ as an MCP protocol-level error
/// response. Otherwise, the LLM would not be able to see that an error occurred
/// and self-correct.
///
/// However, any errors in _finding_ the tool, an error indicating that the
/// server does not support tool calls, or any other exceptional conditions,
/// should be reported as an MCP error response.
extension type CallToolResult.fromMap(Map<String, Object?> _value)
    implements CallToolResponse {
  factory CallToolResult({
    Meta? meta,
    required List<Content> content,
    Object? structuredContent = _omitted,
    bool? isError,
  }) => CallToolResult.fromMap({
    Keys.content: content,
    if (!identical(structuredContent, _omitted))
      Keys.structuredContent: structuredContent,
    if (isError != null) Keys.isError: isError,
    if (meta != null) Keys.meta: meta,
  });

  /// The returned content, either [TextContent], [ImageContent],
  /// [AudioContent], [ResourceLink] or [EmbeddedResource].
  List<Content> get content {
    final content = (_value[Keys.content] as List?)?.cast<Content>();
    if (content == null) {
      throw ArgumentError('Missing ${Keys.content} field in $CallToolResult');
    }
    return content;
  }

  /// The structured output, which can be any JSON value.
  ///
  /// See https://modelcontextprotocol.io/specification/2026-07-28/server/tools#structured-content.
  ///
  /// Use [hasStructuredContent] to tell an explicit JSON `null` from an
  /// omitted field.
  Object? get structuredContent => _value[Keys.structuredContent];

  /// Whether [structuredContent] is present, even when it is JSON `null`.
  bool get hasStructuredContent => _value.containsKey(Keys.structuredContent);

  /// Whether the tool call ended in an error.
  ///
  /// If not set, this is assumed to be false (the call was successful).
  bool? get isError => _value[Keys.isError] as bool?;
}

/// Used by the client to invoke a tool provided by the server.
extension type CallToolRequest._fromMap(Map<String, Object?> _value)
    implements WithInputResponses {
  static const methodName = 'tools/call';

  factory CallToolRequest({
    required String name,
    Map<String, Object?>? arguments,
    Map<String, Result>? inputResponses,
    String? requestState,
    MetaWithProgressToken? meta,
  }) => CallToolRequest._fromMap({
    Keys.name: name,
    if (arguments != null) Keys.arguments: arguments,
    if (inputResponses != null) Keys.inputResponses: inputResponses,
    if (requestState != null) Keys.requestState: requestState,
    if (meta != null) Keys.meta: meta,
  });

  /// The name of the method to invoke.
  String get name {
    final name = _value[Keys.name] as String?;
    if (name == null) {
      throw ArgumentError('Missing ${Keys.name} field in $CallToolRequest');
    }
    return name;
  }

  /// The arguments to pass to the method.
  Map<String, Object?>? get arguments =>
      (_value[Keys.arguments] as Map?)?.cast<String, Object?>();
}

/// An optional notification from the server to the client, informing it that
/// the list of tools it offers has changed.
///
/// This may be issued by servers without any previous subscription from the
/// client.
extension type ToolListChangedNotification.fromMap(Map<String, Object?> _value)
    implements Notification {
  static const methodName = 'notifications/tools/list_changed';

  factory ToolListChangedNotification({Meta? meta}) =>
      ToolListChangedNotification.fromMap({if (meta != null) Keys.meta: meta});
}

/// Definition for a tool the client can call.
extension type Tool.fromMap(Map<String, Object?> _value)
    implements BaseMetadata {
  factory Tool({
    required String name,
    String? title,
    String? description,
    required ObjectSchema inputSchema,
    // Only supported since version `ProtocolVersion.v2025_06_18`.
    Schema? outputSchema,
    // Only supported since version `ProtocolVersion.v2025_03_26`.
    ToolAnnotations? annotations,
    // Only supported since version `ProtocolVersion.v2025_03_26`.
    Meta? meta,
    List<Icon>? icons,
  }) => Tool.fromMap({
    Keys.name: name,
    if (title != null) Keys.title: title,
    if (description != null) Keys.description: description,
    Keys.inputSchema: inputSchema,
    if (outputSchema != null) Keys.outputSchema: outputSchema,
    if (annotations != null) Keys.annotations: annotations,
    if (meta != null) Keys.meta: meta,
    if (icons != null) Keys.icons: icons,
  });

  /// Optional set of sized icons that the client can display in a user
  /// interface.
  List<Icon>? get icons => (_value[Keys.icons] as List?)?.cast<Icon>();

  /// Optional additional tool information.
  ///
  /// Only supported since version [ProtocolVersion.v2025_03_26].
  ToolAnnotations? get toolAnnotations =>
      (_value[Keys.annotations] as Map?)?.cast<String, Object?>()
          as ToolAnnotations?;

  /// A human-readable description of the tool.
  String? get description => _value[Keys.description] as String?;

  /// A JSON [ObjectSchema] object defining the expected parameters for the
  /// tool.
  ObjectSchema get inputSchema {
    final inputSchema = _value[Keys.inputSchema] as ObjectSchema?;
    if (inputSchema == null) {
      throw ArgumentError('Missing ${Keys.inputSchema} field in $Tool');
    }
    return inputSchema;
  }

  /// An optional JSON [Schema] defining the expected schema of the tool
  /// output.
  ///
  /// If the `outputSchema` is specified, then the output from the tool must
  /// conform to the schema.
  ///
  /// See https://modelcontextprotocol.io/specification/2026-07-28/server/tools#output-schema.
  Schema? get outputSchema => _value[Keys.outputSchema] as Schema?;
}

/// Additional properties describing a Tool to clients.
///
/// NOTE: all properties in ToolAnnotations are **hints**. They are not
/// guaranteed to provide a faithful description of tool behavior (including
/// descriptive properties like `title`).
///
/// Clients should never make tool use decisions based on ToolAnnotations
/// received from untrusted servers.
extension type ToolAnnotations.fromMap(Map<String, Object?> _value) {
  factory ToolAnnotations({
    bool? destructiveHint,
    bool? idempotentHint,
    bool? openWorldHint,
    bool? readOnlyHint,
    String? title,
  }) => ToolAnnotations.fromMap({
    if (destructiveHint != null) Keys.destructiveHint: destructiveHint,
    if (idempotentHint != null) Keys.idempotentHint: idempotentHint,
    if (openWorldHint != null) Keys.openWorldHint: openWorldHint,
    if (readOnlyHint != null) Keys.readOnlyHint: readOnlyHint,
    if (title != null) Keys.title: title,
  });

  /// If true, the tool may perform destructive updates to its environment.
  ///
  /// If false, the tool performs only additive updates.
  ///
  /// (This property is meaningful only when `readOnlyHint == false`)
  bool? get destructiveHint => _value[Keys.destructiveHint] as bool?;

  /// If true, calling the tool repeatedly with the same arguments will have no
  /// additional effect on the its environment.
  ///
  /// (This property is meaningful only when `readOnlyHint == false`)
  bool? get idempotentHint => _value[Keys.idempotentHint] as bool?;

  /// If true, this tool may interact with an "open world" of external entities.
  ///
  /// If false, the tool's domain of interaction is closed. For example, the
  /// world of a web search tool is open, whereas that of a memory tool is not.
  bool? get openWorldHint => _value[Keys.openWorldHint] as bool?;

  /// If true, the tool does not modify its environment.
  bool? get readOnlyHint => _value[Keys.readOnlyHint] as bool?;

  /// A human-readable title for the tool.
  String? get title => _value[Keys.title] as String?;
}

/// The valid types for properties in a JSON-RCP2 schema.
enum JsonType {
  object('object'),
  list('array'),
  string('string'),
  num('number'),
  int('integer'),
  bool('boolean'),
  @Deprecated('Use JsonType.string')
  enumeration('enum'),
  nil('null');

  const JsonType(this.typeName);

  final String typeName;
}

/// Enum representing the types of validation failures when checking data
/// against a schema.
enum ValidationErrorType {
  // For custom validation.
  custom,

  // General
  typeMismatch,

  // Schema combinators
  allOfNotMet,
  anyOfNotMet,
  oneOfNotMet,
  notConditionViolated,

  // Object specific
  requiredPropertyMissing,
  additionalPropertyNotAllowed,
  minPropertiesNotMet,
  maxPropertiesExceeded,
  @Deprecated(
    'These events are no longer emitted, just emit a single error for the '
    'key itself',
  )
  propertyNamesInvalid,
  @Deprecated(
    'These events are no longer emitted, just emit a single error for the '
    'property itself',
  )
  propertyValueInvalid,
  patternPropertyValueInvalid,
  unevaluatedPropertyNotAllowed,

  // Array/List specific
  minItemsNotMet,
  maxItemsExceeded,
  uniqueItemsViolated,
  @Deprecated(
    'These events are no longer emitted, just emit a single error for the '
    'item itself',
  )
  itemInvalid,
  @Deprecated(
    'These events are no longer emitted, just emit a single error for the '
    'prefix item itself',
  )
  prefixItemInvalid,
  unevaluatedItemNotAllowed,

  // String specific
  minLengthNotMet,
  maxLengthExceeded,
  patternMismatch,

  // Enum specific
  enumValueNotAllowed,

  // Number/Integer specific
  minimumNotMet,
  maximumExceeded,
  exclusiveMinimumNotMet,
  exclusiveMaximumExceeded,
  multipleOfInvalid,

  // Constant values
  wrongConstValue,
}

/// A validation error with detailed information about the location of the
/// error.
extension type ValidationError.fromMap(Map<String, Object?> _value) {
  factory ValidationError(
    ValidationErrorType error, {
    required List<String> path,
    String? details,
  }) => ValidationError.fromMap({
    Keys.error: error.name,
    Keys.path: path.toList(),
    if (details != null) Keys.details: details,
  });

  factory ValidationError.typeMismatch({
    required List<String> path,
    required Type expectedType,
    required Object? actualValue,
  }) => ValidationError(
    ValidationErrorType.typeMismatch,
    path: path,
    details: 'Value `$actualValue` is not of type `$expectedType`',
  );

  /// The type of validation error that occurred.
  ValidationErrorType get error => ValidationErrorType.values.firstWhere(
    (value) => value.name == _value[Keys.error],
  );

  /// The path to the object that had the error.
  List<String> get path => (_value[Keys.path] as List).cast<String>();

  /// Additional details about the error (optional).
  String? get details => _value[Keys.details] as String?;

  String toErrorString() {
    return '${details != null ? '$details' : error.name} at path '
        '#root${path.map((p) => '["$p"]').join('')}'
        '';
  }
}

/// A JSON Schema object defining the any kind of property.
///
/// See the subtypes [ObjectSchema], [ListSchema], [StringSchema],
/// [NumberSchema], [IntegerSchema], [BooleanSchema], [NullSchema].
///
/// To get an instance of a subtype, you should inspect the [type] as well as
/// check for any schema combinators ([allOf], [anyOf], [oneOf], [not]), as both
/// may be present.
///
/// If a [type] is provided, it applies to all sub-schemas, and you can cast all
/// the sub-schemas directly to the specified type from the parent schema.
///
/// See https://json-schema.org/understanding-json-schema/reference for the full
/// specification.
///
/// **Note:** Only a subset of the json schema spec is supported by these types,
/// if you need something more complex you can create your own
/// `Map<String, Object?>` and cast it to [Schema] (or [ObjectSchema]) directly.
extension type Schema.fromMap(Map<String, Object?> _value) {
  /// A combined schema, see
  /// https://json-schema.org/understanding-json-schema/reference/combining#schema-composition
  factory Schema.combined({
    JsonType? type,
    String? title,
    String? description,
    List<Schema>? allOf,
    List<Schema>? anyOf,
    List<Schema>? oneOf,
    List<Schema>? not,
  }) => Schema.fromMap({
    if (type != null) Keys.type: type.typeName,
    if (title != null) Keys.title: title,
    if (description != null) Keys.description: description,
    if (allOf != null) Keys.allOf: allOf,
    if (anyOf != null) Keys.anyOf: anyOf,
    if (oneOf != null) Keys.oneOf: oneOf,
    if (not != null) Keys.not: not,
  });

  /// Alias for [StringSchema.new].
  static const string = StringSchema.new;

  /// Alias for [BooleanSchema.new].
  static const bool = BooleanSchema.new;

  /// Alias for [NumberSchema.new].
  static const num = NumberSchema.new;

  /// Alias for [IntegerSchema.new].
  static const int = IntegerSchema.new;

  /// Alias for [ListSchema.new].
  static const list = ListSchema.new;

  /// Alias for [ObjectSchema.new].
  static const object = ObjectSchema.new;

  /// Alias for [NullSchema.new].
  static const nil = NullSchema.new;

  /// The [JsonType] of this schema, if present.
  ///
  /// Use this in switch statements to determine the type of schema and cast to
  /// the appropriate subtype.
  ///
  /// Note that it is good practice to include a default case, to avoid breakage
  /// in the case that a new type is added.
  ///
  /// This is not required, and commonly won't be present if one of the schema
  /// combinators ([allOf], [anyOf], [oneOf], or [not]) are used.
  JsonType? get type =>
      JsonType.values.firstWhereOrNull((t) => t.typeName == _value[Keys.type]);

  /// A title for this schema, should be short.
  String? get title => _value[Keys.title] as String?;

  /// A description of this schema.
  String? get description => _value[Keys.description] as String?;

  /// Schema combinator that requires all sub-schemas to match.
  List<Schema>? get allOf => (_value[Keys.allOf] as List?)?.cast<Schema>();

  /// Schema combinator that requires at least one of the sub-schemas to match.
  List<Schema>? get anyOf => (_value[Keys.anyOf] as List?)?.cast<Schema>();

  /// Schema combinator that requires exactly one of the sub-schemas to match.
  List<Schema>? get oneOf => (_value[Keys.oneOf] as List?)?.cast<Schema>();

  /// Schema combinator that requires none of the sub-schemas to match.
  List<Schema>? get not => (_value[Keys.not] as List?)?.cast<Schema>();
}

extension SchemaValidation on Schema {
  /// Validates the given [data] against this schema.
  ///
  /// Returns a list of [ValidationError] if validation fails,
  /// or an empty list if validation succeeds.
  List<ValidationError> validate(Object? data) {
    final failures = _createHashSet();
    _validateSchema(data, [], failures);

    return failures.toList();
  }

  /// Performs validation based on the direct, non-combinator keywords of this
  /// schema.
  ///
  /// Adds failures to [accumulatedFailures] and returns `false` if any occur.
  /// Updates [evaluatedProperties] and [evaluatedItems] directly, even if
  /// validation fails.
  bool _performDirectValidation(
    Object? data,
    List<String> currentPath,
    HashSet<ValidationError> accumulatedFailures, {
    required JsonType? effectiveType,
    Set<String>? evaluatedProperties,
    Set<int>? evaluatedItems,
  }) {
    var isValid = true;
    if (effectiveType case final schemaType?) {
      switch (schemaType) {
        case JsonType.object:
          isValid = (this as ObjectSchema)._validateObject(
            data,
            currentPath,
            accumulatedFailures,
            evaluatedProperties: evaluatedProperties,
          );
        case JsonType.list:
          isValid = (this as ListSchema)._validateList(
            data,
            currentPath,
            accumulatedFailures,
            evaluatedItems: evaluatedItems,
          );
        case JsonType.string:
        case JsonType
            .enumeration: // ignore: deprecated_member_use_from_same_package
          isValid = (this as StringSchema)._validateString(
            data,
            currentPath,
            accumulatedFailures,
          );
        case JsonType.num:
          isValid = (this as NumberSchema)._validateNumber(
            data,
            currentPath,
            accumulatedFailures,
          );
        case JsonType.int:
          isValid = (this as IntegerSchema)._validateInteger(
            data,
            currentPath,
            accumulatedFailures,
          );
        case JsonType.bool:
          if (data is! bool) {
            isValid = false;
            accumulatedFailures.add(
              ValidationError.typeMismatch(
                path: currentPath,
                expectedType: bool,
                actualValue: data,
              ),
            );
          }
        case JsonType.nil:
          if (data != null) {
            isValid = false;
            accumulatedFailures.add(
              ValidationError.typeMismatch(
                path: currentPath,
                expectedType: Null,
                actualValue: data,
              ),
            );
          }
      }
    }
    // A `null` const is still a constraint, and JSON Schema compares arrays
    // and objects structurally, so `==` is not enough for decoded JSON.
    if (_value case {
      Keys.const_: final constValue,
    } when !const DeepCollectionEquality().equals(data, constValue)) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.wrongConstValue,
          path: currentPath,
          details: 'Value $data does not match constant $constValue',
        ),
      );
    }
    assert(
      !_value.containsKey(Keys.enum_) || _value[Keys.enum_] is Iterable,
      "The '${Keys.enum_}' property must be a list.",
    );
    if (_value case {Keys.enum_: final Iterable<Object?> enumValues}
        when !enumValues.any(
          (value) => const DeepCollectionEquality().equals(data, value),
        )) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.enumValueNotAllowed,
          path: currentPath,
          details:
              'Value $data is not one of the allowed values: '
              '${enumValues.join(', ')}',
        ),
      );
    }
    return isValid;
  }

  /// Validates data against the schema.
  ///
  /// Adds failures to [accumulatedFailures] and returns `false` if any occur.
  /// Updates [evaluatedProperties] and [evaluatedItems] only if validation
  /// succeeds.
  bool _validateSchema(
    Object? data,
    List<String> currentPath,
    HashSet<ValidationError> accumulatedFailures, {
    JsonType? inheritedType,
    Set<String>? evaluatedProperties,
    Set<int>? evaluatedItems,
  }) {
    final effectiveType = type ?? inheritedType;
    final localEvaluatedProperties =
        data is Map<String, Object?> ? <String>{} : null;
    final localEvaluatedItems = data is List<Object?> ? <int>{} : null;

    // Validate data against the non-combinator keywords of the current schema
    // ('this').
    var isValid = _performDirectValidation(
      data,
      currentPath,
      accumulatedFailures,
      effectiveType: effectiveType,
      evaluatedProperties: localEvaluatedProperties,
      evaluatedItems: localEvaluatedItems,
    );

    // Validate combinator sub-schemas independently, inheriting `type` if
    // omitted. Collect evaluated properties and items from passing branches for
    // `unevaluatedProperties` and `unevaluatedItems` below.
    if (allOf case final allOfList?) {
      var allSubSchemasAreValid = true;

      for (final subSchemaMember in allOfList) {
        allSubSchemasAreValid =
            subSchemaMember._validateSchema(
              data,
              currentPath,
              accumulatedFailures,
              inheritedType: effectiveType,
              evaluatedProperties: localEvaluatedProperties,
              evaluatedItems: localEvaluatedItems,
            ) &&
            allSubSchemasAreValid;
      }
      if (!allSubSchemasAreValid) {
        isValid = false;
        accumulatedFailures.add(
          ValidationError(ValidationErrorType.allOfNotMet, path: currentPath),
        );
      }
    }
    if (anyOf case final anyOfList?) {
      var oneSubSchemaPassed = false;
      for (final element in anyOfList) {
        if (element._validateSchema(
          data,
          currentPath,
          _createHashSet(),
          inheritedType: effectiveType,
          evaluatedProperties: localEvaluatedProperties,
          evaluatedItems: localEvaluatedItems,
        )) {
          oneSubSchemaPassed = true;
        }
      }
      if (!oneSubSchemaPassed) {
        isValid = false;
        accumulatedFailures.add(
          ValidationError(
            ValidationErrorType.anyOfNotMet,
            path: currentPath,
            details: 'No sub-schema passed validation for $data',
          ),
        );
      }
    }
    if (oneOf case final oneOfList?) {
      var matchingSubSchemaCount = 0;
      Set<String>? matchedProperties;
      Set<int>? matchedItems;
      for (final subSchemaMember in oneOfList) {
        final subEvaluatedProperties =
            localEvaluatedProperties != null ? <String>{} : null;
        final subEvaluatedItems = localEvaluatedItems != null ? <int>{} : null;
        if (subSchemaMember._validateSchema(
          data,
          currentPath,
          _createHashSet(),
          inheritedType: effectiveType,
          evaluatedProperties: subEvaluatedProperties,
          evaluatedItems: subEvaluatedItems,
        )) {
          matchingSubSchemaCount++;
          matchedProperties = subEvaluatedProperties;
          matchedItems = subEvaluatedItems;
        }
      }
      if (matchingSubSchemaCount == 1) {
        if (matchedProperties != null) {
          localEvaluatedProperties?.addAll(matchedProperties);
        }
        if (matchedItems != null) {
          localEvaluatedItems?.addAll(matchedItems);
        }
      } else {
        isValid = false;
        accumulatedFailures.add(
          ValidationError(
            ValidationErrorType.oneOfNotMet,
            path: currentPath,
            details:
                'Exactly one sub-schema must match $data but '
                '$matchingSubSchemaCount did',
          ),
        );
      }
    }
    if (not case final notList?) {
      for (final subSchemaInNot in notList) {
        // Drop annotations from `not` sub-schemas.
        if (subSchemaInNot._validateSchema(
          data,
          currentPath,
          _createHashSet(),
          inheritedType: effectiveType,
        )) {
          isValid = false;
          accumulatedFailures.add(
            ValidationError(
              ValidationErrorType.notConditionViolated,
              path: currentPath,
              details: '$data matched the schema $subSchemaInNot',
            ),
          );
        }
      }
    }

    if (effectiveType == JsonType.object &&
        data is Map<String, Object?> &&
        localEvaluatedProperties != null) {
      if (_value[Keys.unevaluatedProperties]
          case final bool allowUnevaluatedProperties) {
        if (!allowUnevaluatedProperties) {
          for (final dataKey in data.keys) {
            if (localEvaluatedProperties.contains(dataKey)) continue;
            isValid = false;
            currentPath.add(dataKey);
            accumulatedFailures.add(
              ValidationError(
                ValidationErrorType.unevaluatedPropertyNotAllowed,
                path: currentPath,
                details: 'Unevaluated property "$dataKey" is not allowed',
              ),
            );
            currentPath.removeLast();
          }
        } else {
          localEvaluatedProperties.addAll(data.keys);
        }
      }
    }

    if (effectiveType == JsonType.list &&
        data is List<Object?> &&
        localEvaluatedItems != null) {
      if (_value[Keys.unevaluatedItems] case final bool allowUnevaluatedItems) {
        if (!allowUnevaluatedItems) {
          for (var i = 0; i < data.length; i++) {
            if (!localEvaluatedItems.contains(i)) {
              currentPath.add(i.toString());
              isValid = false;
              accumulatedFailures.add(
                ValidationError(
                  ValidationErrorType.unevaluatedItemNotAllowed,
                  path: currentPath,
                  details: 'Unevaluated item in list at index $i',
                ),
              );
              currentPath.removeLast();
              // Report only the first unevaluated item.
              break;
            }
          }
        } else {
          for (var i = 0; i < data.length; i++) {
            localEvaluatedItems.add(i);
          }
        }
      }
    }

    if (isValid) {
      if (evaluatedProperties != null && localEvaluatedProperties != null) {
        evaluatedProperties.addAll(localEvaluatedProperties);
      }
      if (evaluatedItems != null && localEvaluatedItems != null) {
        evaluatedItems.addAll(localEvaluatedItems);
      }
    }

    return isValid;
  }
}

/// A JSON Schema definition for an object with properties.
///
/// `ObjectSchema` is used to define the expected structure, data types, and
/// constraints for MCP argument objects. It allows you to specify:
///
/// - Which properties an object can or must have ([properties], [required]).
/// - The schema for each of those properties (e.g., string, number, nested
///   object).
/// - Whether additional properties not explicitly defined are allowed
///   ([additionalProperties], [unevaluatedProperties]).
/// - Constraints on the number of properties ([minProperties],
///   [maxProperties]).
/// - Constraints on property names ([propertyNames]).
///
/// See https://json-schema.org/understanding-json-schema/reference/object.html
/// for more details on object schemas.
///
/// Example:
///
/// To define a schema for a product object that requires `productId` and
/// `productName`, has an optional `price` (non-negative number) and optional
/// `tags` (list of unique strings), and optional `dimensions` (an object with
/// required numeric length, width, and height):
///
/// ```dart
/// final productSchema = ObjectSchema(
///   title: 'Product',
///   description: 'Schema for a product object',
///   required: ['productId', 'productName'],
///   properties: {
///     'productId': Schema.string(
///       description: 'Unique identifier for the product',
///     ),
///     'productName': Schema.string(description: 'Name of the product'),
///     'price': Schema.num(
///       description: 'Price of the product',
///       minimum: 0,
///     ),
///     'tags': Schema.list(
///       description: 'Optional list of tags for the product',
///       items: Schema.string(),
///       uniqueItems: true,
///     ),
///     'dimensions': ObjectSchema(
///       description: 'Optional product dimensions',
///       properties: {
///         'length': Schema.num(),
///         'width': Schema.num(),
///         'height': Schema.num(),
///       },
///       required: ['length', 'width', 'height'],
///     ),
///   },
///   additionalProperties: false, // No other properties allowed beyond those defined
/// );
/// ```
///
/// This schema can then be used with the `validate` method to check if a given
/// JSON-like map conforms to the defined structure.
///
/// For example, valid data might look like:
///
/// ```json
/// {
///   "productId": "ABC12345",
///   "productName": "Super Widget",
///   "price": 19.99,
///   "tags": ["electronics", "gadget"],
///   "dimensions": {"length": 10, "width": 5, "height": 2.5}
/// }
/// ```
///
/// And invalid data (e.g., missing productName, or an extra undefined
/// property):
/// ```json
/// {
///   "productId": "XYZ67890",
///   "price": 9.99
/// }
/// ```
///
/// ```json
/// {
///   "productId": "DEF4567",
///   "productName": "Another Gadget",
///   "color": "blue" // Invalid if additionalProperties is false
/// }
/// ```
extension type ObjectSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory ObjectSchema({
    String? title,
    String? description,
    Map<String, Schema>? properties,
    Map<String, Schema>? patternProperties,
    List<String>? required,

    /// Must be one of bool, Schema, or Null
    Object? additionalProperties,
    bool? unevaluatedProperties,
    StringSchema? propertyNames,
    int? minProperties,
    int? maxProperties,
  }) => ObjectSchema.fromMap({
    Keys.type: JsonType.object.typeName,
    if (title != null) Keys.title: title,
    if (description != null) Keys.description: description,
    // Some MCP tools define an inputSchema without a `properties` field.
    // Although the MCP specification only requires `type` for tool input
    // schemas, some clients (e.g., Claude Code, LMStudio, VS Code) expect
    // `properties` to be present and will throw validation errors if it is
    // missing.
    // See issue [#170](https://github.com/dart-lang/ai/issues/170)
    // for details.
    Keys.properties: properties ?? const <String, Schema>{},
    if (patternProperties != null) Keys.patternProperties: patternProperties,
    if (required != null) Keys.required: required,
    if (additionalProperties != null)
      Keys.additionalProperties: additionalProperties,
    if (unevaluatedProperties != null)
      Keys.unevaluatedProperties: unevaluatedProperties,
    if (propertyNames != null) Keys.propertyNames: propertyNames,
    if (minProperties != null) Keys.minProperties: minProperties,
    if (maxProperties != null) Keys.maxProperties: maxProperties,
  });

  /// A map of the properties of the object to the nested [Schema]s for those
  /// properties.
  Map<String, Schema>? get properties =>
      (_value[Keys.properties] as Map?)?.cast<String, Schema>();

  /// A map of the property patterns of the object to the nested [Schema]s for
  /// those properties.
  ///
  /// For example, to define a schema where any property name starting with
  /// "x-" should have a string value:
  ///
  /// ```dart
  /// final schema = ObjectSchema(patternProperties: {r'^x-': Schema.string()});
  /// ```
  ///
  Map<String, Schema>? get patternProperties =>
      (_value[Keys.patternProperties] as Map?)?.cast<String, Schema>();

  /// A list of the required properties by name.
  ///
  /// For example, to define a schema for an object that requires a `name`
  /// property:
  ///
  /// ```dart
  /// final schema = ObjectSchema(
  ///   required: ['name'],
  ///   properties: {'name': Schema.string()},
  /// );
  /// ```
  ///
  /// In this schema, an object like `{'name': 'John'}` would be valid, but
  /// `{}` or `{'age': 30}` would be invalid because they do not contain the
  /// required `name` property. Note that the type of the `name` property is
  /// also defined using the `properties` field; `required` only enforces the
  /// presence of the property, not its type or value, which are handled by
  /// the corresponding schema in the `properties` map (if provided, otherwise
  /// any value is accepted).
  ///
  /// Properties in this list must be set in the object.
  List<String>? get required =>
      (_value[Keys.required] as List?)?.cast<String>();

  /// Rules for additional properties that don't match the
  /// [properties] or [patternProperties] schemas.
  ///
  /// Can be either a [bool] or a [Schema], if it is a [Schema] then additional
  /// properties should match that [Schema].
  ///
  /// For example, to define a schema where any property not explicitly defined
  /// in `properties` should have an integer value:
  ///
  /// ```dart
  /// final schema = ObjectSchema(
  ///   properties: {'name': Schema.string()},
  ///   additionalProperties: Schema.int(),
  /// );
  /// ```
  ///
  /// In this schema, an object like `{'name': 'John', 'age': 30}` would be
  /// valid, but `{'name': 'John', 'age': 'thirty'}` would be invalid because
  /// `age` is not a defined property and its value is not an integer as
  /// required by `additionalProperties`.
  Object? get additionalProperties => _value[Keys.additionalProperties];

  /// Similar to [additionalProperties] but more flexible, see
  /// https://json-schema.org/understanding-json-schema/reference/object#unevaluatedproperties
  /// for more details.
  ///
  /// For example, to define a schema where any property not explicitly defined
  /// in `properties` or matched by `patternProperties` is disallowed:
  ///
  /// ```dart
  /// final schema = ObjectSchema(
  ///   properties: {'name': Schema.string()},
  ///   patternProperties: {r'^x-': Schema.string()},
  ///   unevaluatedProperties: false,
  /// );
  /// ```
  ///
  /// In this schema, an object like `{'name': 'John', 'x-id': '123'}` would be
  /// valid, but `{'name': 'John', 'age': 30}` would be invalid because `age` is
  /// neither a defined property nor matches the pattern, and
  /// `unevaluatedProperties` is set to `false`.
  bool? get unevaluatedProperties =>
      _value[Keys.unevaluatedProperties] as bool?;

  /// A list of valid patterns for all property names.
  ///
  /// For example, to define a schema where all property names must start with
  /// a lowercase letter:
  ///
  /// ```dart
  /// final schema = ObjectSchema(
  ///   propertyNames: Schema.string(pattern: r'^[a-z].*$'),
  /// );
  /// ```
  ///
  /// In this schema, an object like `{'name': 'John', 'age': 30}` would be
  /// valid, but `{'Name': 'John', 'Age': 30}` would be invalid because the
  /// property names do not start with a lowercase letter.
  StringSchema? get propertyNames =>
      (_value[Keys.propertyNames] as Map?)?.cast<String, Object?>()
          as StringSchema?;

  /// The minimum number of properties in this object.
  ///
  /// If the object has less than this many properties, it will be invalid.
  int? get minProperties => _value[Keys.minProperties] as int?;

  /// The maximum number of properties in this object.
  ///
  /// If the object has more than this many properties, it will be invalid.
  int? get maxProperties => _value[Keys.maxProperties] as int?;

  bool _validateObject(
    Object? data,
    List<String> currentPath,
    HashSet<ValidationError> accumulatedFailures, {
    Set<String>? evaluatedProperties,
  }) {
    if (data is! Map<String, Object?>) {
      accumulatedFailures.add(
        ValidationError.typeMismatch(
          path: currentPath,
          expectedType: Map<String, Object?>,
          actualValue: data,
        ),
      );
      return false;
    }

    var isValid = true;

    if (minProperties case final min? when data.keys.length < min) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.minPropertiesNotMet,
          path: currentPath,
          details:
              'There should be at least $minProperties '
              'properties. Only ${data.keys.length} were found',
        ),
      );
    }

    if (maxProperties case final max? when data.keys.length > max) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.maxPropertiesExceeded,
          path: currentPath,
          details:
              'Exceeded ${Keys.maxProperties} limit of $maxProperties '
              '(${data.keys.length})',
        ),
      );
    }

    for (final reqProp in required ?? const []) {
      if (!data.containsKey(reqProp)) {
        isValid = false;
        accumulatedFailures.add(
          ValidationError(
            ValidationErrorType.requiredPropertyMissing,
            path: currentPath,
            details: 'Required property "$reqProp" is missing',
          ),
        );
      }
    }

    // Check for property values that match any defined properties in the
    // `properties` map. If a property name exists in the `properties` map, the
    // value of that property is validated against the schema associated with
    // that property.
    final evaluatedKeys = evaluatedProperties ?? <String>{};
    if (properties case final props?) {
      for (final entry in props.entries) {
        if (data.containsKey(entry.key)) {
          currentPath.add(entry.key);
          evaluatedKeys.add(entry.key);
          isValid =
              entry.value._validateSchema(
                data[entry.key],
                currentPath,
                accumulatedFailures,
              ) &&
              isValid;
          currentPath.removeLast();
        }
      }
    }

    // Check for property values that match any defined pattern properties.
    // If a property name matches a pattern in `patternProperties`, the value
    // of that property is validated against the schema associated with that
    // pattern.
    if (patternProperties case final patternProps?) {
      for (final entry in patternProps.entries) {
        final pattern = RegExp(entry.key);
        for (final dataKey in data.keys) {
          if (pattern.hasMatch(dataKey)) {
            currentPath.add(dataKey);
            evaluatedKeys.add(dataKey);
            isValid =
                entry.value._validateSchema(
                  data[dataKey],
                  currentPath,
                  accumulatedFailures,
                ) &&
                isValid;
            currentPath.removeLast();
          }
        }
      }
    }

    // If a `propertyNames` schema is defined, iterate over each key (property
    // name) in the input `data` object and validate it against that schema.
    // If any property name is invalid, mark the overall validation as failed
    // and record the specific errors.
    if (propertyNames case final propNamesSchema?) {
      for (final key in data.keys) {
        currentPath.add(key);
        isValid =
            propNamesSchema._validateSchema(
              key,
              currentPath,
              accumulatedFailures,
            ) &&
            isValid;
        currentPath.removeLast();
      }
    }

    // Validate remaining properties against `additionalProperties` and mark
    // them evaluated. `unevaluatedProperties` runs later in `_validateSchema`
    // after combinators finish.
    if (additionalProperties case final additional?) {
      for (final dataKey in data.keys) {
        if (evaluatedKeys.contains(dataKey)) continue;
        evaluatedKeys.add(dataKey);
        currentPath.add(dataKey);
        if (additional is bool && !additional) {
          isValid = false;
          accumulatedFailures.add(
            ValidationError(
              ValidationErrorType.additionalPropertyNotAllowed,
              path: currentPath,
              details: 'Additional property "$dataKey" is not allowed',
            ),
          );
        } else if (additional case final Schema additionalSchema) {
          isValid =
              additionalSchema._validateSchema(
                data[dataKey],
                currentPath,
                accumulatedFailures,
              ) &&
              isValid;
        }
        currentPath.removeLast();
      }
    }
    return isValid;
  }
}

/// A JSON Schema definition for a String.
extension type const StringSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory StringSchema({
    String? title,
    String? description,
    int? minLength,
    int? maxLength,
    String? pattern,
    String? defaultValue,
    StringFormat? format,
    @Deprecated('Use UntitledSingleSelectEnumSchema instead.')
    Iterable<String>? enumValues,
  }) => StringSchema.fromMap({
    Keys.type: JsonType.string.typeName,
    if (title != null) Keys.title: title,
    if (description != null) Keys.description: description,
    if (minLength != null) Keys.minLength: minLength,
    if (maxLength != null) Keys.maxLength: maxLength,
    if (pattern != null) Keys.pattern: pattern,
    if (defaultValue != null) Keys.default_: defaultValue,
    if (format != null) Keys.format: format.name,
    if (enumValues != null) Keys.enum_: enumValues.toList(growable: false),
  });

  /// The minimum allowed length of this String.
  int? get minLength => _value[Keys.minLength] as int?;

  /// The maximum allowed length of this String.
  int? get maxLength => _value[Keys.maxLength] as int?;

  /// A regular expression pattern that the String must match.
  String? get pattern => _value[Keys.pattern] as String?;

  /// The default value for this schema.
  String? get defaultValue => _value[Keys.default_] as String?;

  /// The format of this String, corresponds to the `format` key.
  StringFormat? get format {
    final format = _value[Keys.format] as String?;
    if (format == null) return null;
    return StringFormat.values.firstWhere((value) => value.name == format);
  }

  /// The allowed values for this String, corresponds to the `enum` key.
  Iterable<String>? get enumValues {
    final values = (_value[Keys.enum_] as Iterable?)?.cast<String>();
    assert(
      values?.toSet().length == values?.length,
      "The '${Keys.enum_}' property has duplicate entries.",
    );
    return values;
  }

  bool _validateString(
    Object? data,
    List<String> currentPath,
    HashSet<ValidationError> accumulatedFailures,
  ) {
    if (data is! String) {
      accumulatedFailures.add(
        ValidationError.typeMismatch(
          path: currentPath,
          expectedType: String,
          actualValue: data,
        ),
      );
      return false;
    }
    var isValid = true;
    if (minLength case final minLen? when data.runes.length < minLen) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.minLengthNotMet,
          path: currentPath,
          details: 'String "$data" is not at least $minLen characters long',
        ),
      );
    }
    if (maxLength case final maxLen? when data.runes.length > maxLen) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.maxLengthExceeded,
          path: currentPath,
          details: 'String "$data" is more than $maxLen characters long',
        ),
      );
    }
    if (pattern case final dataPattern?
        when !RegExp(dataPattern).hasMatch(data)) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.patternMismatch,
          path: currentPath,
          details: 'String "$data" doesn\'t match the pattern "$dataPattern"',
        ),
      );
    }
    return isValid;
  }
}

/// The valid string formats.
enum StringFormat {
  email,
  uri,
  date,
  dateTime('date-time');

  const StringFormat([this._name]);
  final String? _name;

  String get name => _name ?? EnumName(this).name;
}

/// Union type for all enum schemas.
///
/// Includes [UntitledSingleSelectEnumSchema], [TitledSingleSelectEnumSchema],
/// [UntitledMultiSelectEnumSchema], and [TitledMultiSelectEnumSchema].
extension type EnumSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  /// Alias for [UntitledSingleSelectEnumSchema.new].
  static const untitledSingleSelect = UntitledSingleSelectEnumSchema.new;

  /// Alias for [TitledSingleSelectEnumSchema.new].
  static const titledSingleSelect = TitledSingleSelectEnumSchema.new;

  /// Alias for [UntitledMultiSelectEnumSchema.new].
  static const untitledMultiSelect = UntitledMultiSelectEnumSchema.new;

  /// Alias for [TitledMultiSelectEnumSchema.new].
  static const titledMultiSelect = TitledMultiSelectEnumSchema.new;

  /// A title for this schema, should be short.
  String? get title => _value[Keys.title] as String?;

  /// A description of this schema.
  String? get description => _value[Keys.description] as String?;

  /// Whether or not this schema looks like an untitled single-select enum.
  ///
  /// Shallow shape check; use [isWellFormedSingleSelect] to validate.
  bool get isUntitledSingleSelect =>
      type == JsonType.string && _value[Keys.enum_] != null;

  /// Whether or not this schema looks like a titled single-select enum.
  ///
  /// Shallow shape check; use [isWellFormedSingleSelect] to validate.
  bool get isTitledSingleSelect =>
      type == JsonType.string && _value[Keys.oneOf] != null;

  /// Whether or not this schema looks like an untitled multi-select enum.
  ///
  /// Shallow shape check; use [isWellFormedMultiSelect] to validate.
  bool get isUntitledMultiSelect {
    final items = _value[Keys.items];
    return type == JsonType.list &&
        items is Map<String, Object?> &&
        items[Keys.enum_] != null;
  }

  /// Whether or not this schema looks like a titled multi-select enum.
  ///
  /// Shallow shape check; use [isWellFormedMultiSelect] to validate.
  bool get isTitledMultiSelect {
    final items = _value[Keys.items];
    return type == JsonType.list &&
        items is Map<String, Object?> &&
        items[Keys.anyOf] != null;
  }

  /// Whether this schema is a valid single-select, multi-select, or legacy
  /// titled (`enumNames`) enum.
  ///
  /// Validates structure and types, but not option uniqueness.
  ///
  /// See https://modelcontextprotocol.io/specification/2026-07-28/schema#enumschema.
  bool get isWellFormed =>
      isWellFormedSingleSelect ||
      isWellFormedMultiSelect ||
      _isWellFormedLegacyTitled;

  /// Whether this schema is a valid single-select enum (untitled or titled).
  ///
  /// Excludes legacy `enumNames` schemas (use [isWellFormed] to include them).
  /// Validates structure and types, but not option uniqueness.
  ///
  /// See https://modelcontextprotocol.io/specification/2026-07-28/schema#singleselectenumschema.
  bool get isWellFormedSingleSelect {
    if (type != JsonType.string ||
        !_hasValidAnnotations(_value) ||
        _value.containsKey(Keys.const_) ||
        _value.containsKey(Keys.enumNames) ||
        _hasDisallowedEnumStringKeywords(_value)) {
      return false;
    }
    if (_value.containsKey(Keys.default_) && _value[Keys.default_] is! String) {
      return false;
    }
    if (_value.containsKey(Keys.enum_)) {
      return !_hasSchemaCombinators(_value) &&
          _isStringList(_value[Keys.enum_]);
    }
    if (_value.containsKey(Keys.oneOf)) {
      return !_hasSchemaCombinators(_value, except: Keys.oneOf) &&
          _isTitledOptionList(_value[Keys.oneOf]);
    }
    return false;
  }

  bool get _isWellFormedLegacyTitled {
    if (type != JsonType.string ||
        _hasSchemaCombinators(_value) ||
        !_hasValidAnnotations(_value) ||
        _value.containsKey(Keys.const_) ||
        _hasDisallowedEnumStringKeywords(_value)) {
      return false;
    }
    if (_value.containsKey(Keys.default_) && _value[Keys.default_] is! String) {
      return false;
    }
    final values = _value[Keys.enum_];
    final names = _value[Keys.enumNames];
    return values is List<Object?> &&
        names is List<Object?> &&
        _isStringList(values) &&
        _isStringList(names) &&
        names.length == values.length;
  }

  /// Whether this schema is a valid multi-select enum (untitled or titled).
  ///
  /// Checks structure and types only, not option uniqueness.
  ///
  /// See https://modelcontextprotocol.io/specification/2026-07-28/schema#multiselectenumschema.
  bool get isWellFormedMultiSelect {
    if (type != JsonType.list ||
        _hasSchemaCombinators(_value) ||
        _value.containsKey(Keys.prefixItems) ||
        _value.containsKey(Keys.const_) ||
        !_hasValidAnnotations(_value)) {
      return false;
    }
    if (_value.containsKey(Keys.minItems) && _value[Keys.minItems] is! int) {
      return false;
    }
    if (_value.containsKey(Keys.maxItems) && _value[Keys.maxItems] is! int) {
      return false;
    }
    if (_value.containsKey(Keys.default_) &&
        !_isStringList(_value[Keys.default_])) {
      return false;
    }
    if (_value.containsKey(Keys.uniqueItems) &&
        _value[Keys.uniqueItems] is! bool) {
      return false;
    }
    if (_value.containsKey(Keys.unevaluatedItems) &&
        _value[Keys.unevaluatedItems] is! bool) {
      return false;
    }
    final items = _value[Keys.items];
    if (items is! Map<String, Object?> ||
        items.containsKey(Keys.const_) ||
        _hasDisallowedEnumStringKeywords(items)) {
      return false;
    }
    if (items.containsKey(Keys.enum_)) {
      return !_hasSchemaCombinators(items) &&
          items[Keys.type] == JsonType.string.typeName &&
          _isStringList(items[Keys.enum_]);
    }
    if (items.containsKey(Keys.anyOf)) {
      return !_hasSchemaCombinators(items, except: Keys.anyOf) &&
          (!items.containsKey(Keys.type) ||
              items[Keys.type] == JsonType.string.typeName) &&
          _isTitledOptionList(items[Keys.anyOf]);
    }
    return false;
  }

  static bool _isTitledOptionList(Object? values) =>
      values is List<Object?> &&
      values.every(
        (value) =>
            value is Map<String, Object?> &&
            value[Keys.const_] is String &&
            value[Keys.title] is String &&
            _hasValidAnnotations(value) &&
            !_hasSchemaCombinators(value) &&
            !value.containsKey(Keys.enum_) &&
            !_hasDisallowedEnumStringKeywords(value) &&
            (!value.containsKey(Keys.type) ||
                value[Keys.type] == JsonType.string.typeName),
      );
}

/// Common properties for single-select enum schemas.
extension type SingleSelectEnumSchema.fromMap(Map<String, Object?> _value)
    implements EnumSchema {
  /// The default value for this schema.
  String? get defaultValue => _value[Keys.default_] as String?;
}

/// Schema for single-selection enumeration without display titles for options.
extension type UntitledSingleSelectEnumSchema.fromMap(
  Map<String, Object?> _value
) implements SingleSelectEnumSchema {
  factory UntitledSingleSelectEnumSchema({
    String? title,
    String? description,
    String? defaultValue,
    required Iterable<String> values,
  }) => UntitledSingleSelectEnumSchema.fromMap({
    Keys.type: JsonType.string.typeName,
    if (title != null) Keys.title: title,
    if (description != null) Keys.description: description,
    if (defaultValue != null) Keys.default_: defaultValue,
    Keys.enum_: values.toList(growable: false),
  });

  /// The allowed enum values.
  Iterable<String> get values {
    final values = (_value[Keys.enum_] as Iterable?)?.cast<String>();
    if (values == null) {
      throw ArgumentError('Missing required property "enum"');
    }
    assert(
      values.toSet().length == values.length,
      'The "enum" property has duplicate entries.',
    );
    return values;
  }
}

/// Schema for single-selection enumeration with display titles for each option.
extension type TitledSingleSelectEnumSchema.fromMap(Map<String, Object?> _value)
    implements SingleSelectEnumSchema {
  factory TitledSingleSelectEnumSchema({
    String? title,
    String? description,
    String? defaultValue,
    required Iterable<EnumValueWithTitle> values,
  }) => TitledSingleSelectEnumSchema.fromMap({
    Keys.type: JsonType.string.typeName,
    if (title != null) Keys.title: title,
    if (description != null) Keys.description: description,
    if (defaultValue != null) Keys.default_: defaultValue,
    Keys.oneOf: values.toList(growable: false),
  });

  Iterable<EnumValueWithTitle> get values {
    final values =
        (_value[Keys.oneOf] as Iterable?)?.cast<EnumValueWithTitle>();
    if (values == null) {
      throw ArgumentError('Missing required property "oneOf"');
    }
    assert(
      values.toSet().length == values.length,
      'The "oneOf" property has duplicate entries.',
    );
    return values;
  }
}

/// Common properties for multi-select enum schemas.
extension type MultiSelectEnumSchema._fromMap(Map<String, Object?> _value)
    implements EnumSchema {
  /// Optional default value.
  Iterable<String>? get defaultValue =>
      (_value[Keys.default_] as Iterable?)?.cast<String>();

  /// The minimum number of items to select.
  int? get minItems => _value[Keys.minItems] as int?;

  /// The maximum number of items to select.
  int? get maxItems => _value[Keys.maxItems] as int?;
}

/// Schema for multiple-selection enumeration without display titles.
extension type UntitledMultiSelectEnumSchema.fromMap(
  Map<String, Object?> _value
) implements MultiSelectEnumSchema {
  factory UntitledMultiSelectEnumSchema({
    String? title,
    String? description,
    Iterable<String>? defaultValue,
    int? minItems,
    int? maxItems,
    required Iterable<String> values,
  }) => UntitledMultiSelectEnumSchema.fromMap({
    Keys.type: JsonType.list.typeName,
    if (title != null) Keys.title: title,
    if (description != null) Keys.description: description,
    if (defaultValue != null)
      Keys.default_: defaultValue.toList(growable: false),
    if (minItems != null) Keys.minItems: minItems,
    if (maxItems != null) Keys.maxItems: maxItems,
    Keys.items: {
      Keys.enum_: values.toList(growable: false),
      Keys.type: JsonType.string.typeName,
    },
  });

  /// The allowed enum values.
  Iterable<String> get values {
    final values =
        ((_value[Keys.items] as Map?)?[Keys.enum_] as Iterable?)
            ?.cast<String>();
    if (values == null) {
      throw ArgumentError('Missing required property "${Keys.enum_}"');
    }
    assert(
      values.toSet().length == values.length,
      "The '${Keys.enum_}' property has duplicate entries.",
    );
    return values;
  }
}

/// Schema for multiple-selection enumeration with display titles.
extension type TitledMultiSelectEnumSchema.fromMap(Map<String, Object?> _value)
    implements MultiSelectEnumSchema {
  factory TitledMultiSelectEnumSchema({
    String? title,
    String? description,
    Iterable<String>? defaultValue,
    int? minItems,
    int? maxItems,
    required Iterable<EnumValueWithTitle> values,
  }) => TitledMultiSelectEnumSchema.fromMap({
    Keys.type: JsonType.list.typeName,
    if (title != null) Keys.title: title,
    if (description != null) Keys.description: description,
    if (defaultValue != null)
      Keys.default_: defaultValue.toList(growable: false),
    if (minItems != null) Keys.minItems: minItems,
    if (maxItems != null) Keys.maxItems: maxItems,
    Keys.items: {Keys.anyOf: values.toList(growable: false)},
  });

  /// The allowed enum values.
  Iterable<EnumValueWithTitle> get values {
    final values =
        ((_value[Keys.items] as Map?)?[Keys.anyOf] as Iterable?)
            ?.cast<EnumValueWithTitle>();
    if (values == null) {
      throw ArgumentError('Missing required property "${Keys.anyOf}"');
    }
    assert(
      values.toSet().length == values.length,
      "The '${Keys.anyOf}' property has duplicate entries.",
    );
    return values;
  }
}

/// A const value for an enum schema with an attached title.
extension type EnumValueWithTitle.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory EnumValueWithTitle({
    required String title,
    required String constValue,
  }) =>
      EnumValueWithTitle.fromMap({Keys.title: title, Keys.const_: constValue});

  /// The title for this enum entry.
  String get title => _value[Keys.title] as String;

  /// The constant value for this enum entry.
  ///
  /// Cannot be called `const` since this is a reserved keyword in Dart.
  String get constValue => _value[Keys.const_] as String;
}

/// A JSON Schema definition for a [num].
extension type NumberSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory NumberSchema({
    String? title,
    String? description,
    num? minimum,
    num? maximum,
    num? exclusiveMinimum,
    num? exclusiveMaximum,
    num? multipleOf,
    num? defaultValue,
  }) => NumberSchema.fromMap({
    Keys.type: JsonType.num.typeName,
    if (title != null) Keys.title: title,
    if (description != null) Keys.description: description,
    if (defaultValue != null) Keys.default_: defaultValue,
    if (minimum != null) Keys.minimum: minimum,
    if (maximum != null) Keys.maximum: maximum,
    if (exclusiveMinimum != null) Keys.exclusiveMinimum: exclusiveMinimum,
    if (exclusiveMaximum != null) Keys.exclusiveMaximum: exclusiveMaximum,
    if (multipleOf != null) Keys.multipleOf: multipleOf,
  });

  /// The minimum value (inclusive) for this number.
  num? get minimum => _value[Keys.minimum] as num?;

  /// The maximum value (inclusive) for this number.
  num? get maximum => _value[Keys.maximum] as num?;

  /// The minimum value (exclusive) for this number.
  num? get exclusiveMinimum => _value[Keys.exclusiveMinimum] as num?;

  /// The maximum value (exclusive) for this number.
  num? get exclusiveMaximum => _value[Keys.exclusiveMaximum] as num?;

  /// The value must be a multiple of this number.
  num? get multipleOf => _value[Keys.multipleOf] as num?;

  /// The default value for this schema.
  num? get defaultValue => _value[Keys.default_] as num?;

  bool _validateNumber(
    Object? data,
    List<String> currentPath,
    HashSet<ValidationError> accumulatedFailures,
  ) {
    if (data is! num) {
      accumulatedFailures.add(
        ValidationError.typeMismatch(
          path: currentPath,
          expectedType: num,
          actualValue: data,
        ),
      );
      return false;
    }

    var isValid = true;
    // Use negated comparisons so NaN fails bounds checks.
    if (minimum case final min? when !(data >= min)) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.minimumNotMet,
          path: currentPath,
          details: 'Value $data is not at least $min',
        ),
      );
    }
    if (maximum case final max? when !(data <= max)) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.maximumExceeded,
          path: currentPath,
          details: 'Value $data is larger than $max',
        ),
      );
    }
    if (exclusiveMinimum case final exclusiveMin? when !(data > exclusiveMin)) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.exclusiveMinimumNotMet,
          path: currentPath,

          details: 'Value $data is not greater than $exclusiveMin',
        ),
      );
    }
    if (exclusiveMaximum case final exclusiveMax? when !(data < exclusiveMax)) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.exclusiveMaximumExceeded,
          path: currentPath,
          details: 'Value $data is not less than $exclusiveMax',
        ),
      );
    }
    if (multipleOf case final multOf?
        when multOf != 0 && !_isMultipleOf(data, multOf)) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.multipleOfInvalid,
          path: currentPath,
          details: 'Value $data is not a multiple of $multipleOf',
        ),
      );
    }
    return isValid;
  }
}

/// A JSON Schema definition for an [int].
extension type IntegerSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory IntegerSchema({
    String? title,
    String? description,
    num? minimum,
    num? maximum,
    num? exclusiveMinimum,
    num? exclusiveMaximum,
    num? multipleOf,
    num? defaultValue,
  }) => IntegerSchema.fromMap({
    Keys.type: JsonType.int.typeName,
    if (title != null) Keys.title: title,
    if (description != null) Keys.description: description,
    if (defaultValue != null) Keys.default_: defaultValue,
    if (minimum != null) Keys.minimum: minimum,
    if (maximum != null) Keys.maximum: maximum,
    if (exclusiveMinimum != null) Keys.exclusiveMinimum: exclusiveMinimum,
    if (exclusiveMaximum != null) Keys.exclusiveMaximum: exclusiveMaximum,
    if (multipleOf != null) Keys.multipleOf: multipleOf,
  });

  /// The minimum value (inclusive) for this integer.
  num? get minimum => _value[Keys.minimum] as num?;

  /// The maximum value (inclusive) for this integer.
  num? get maximum => _value[Keys.maximum] as num?;

  /// The minimum value (exclusive) for this integer.
  num? get exclusiveMinimum => _value[Keys.exclusiveMinimum] as num?;

  /// The maximum value (exclusive) for this integer.
  num? get exclusiveMaximum => _value[Keys.exclusiveMaximum] as num?;

  /// The value must be a multiple of this number.
  num? get multipleOf => _value[Keys.multipleOf] as num?;

  /// The default value for this schema.
  num? get defaultValue => _value[Keys.default_] as num?;

  bool _validateInteger(
    Object? data,
    List<String> currentPath,
    HashSet<ValidationError> accumulatedFailures,
  ) {
    if (data is! num) {
      accumulatedFailures.add(
        ValidationError.typeMismatch(
          path: currentPath,
          expectedType: int,
          actualValue: data,
        ),
      );
      return false;
    }
    if (!data.isFinite || (data is! int && data.truncateToDouble() != data)) {
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.typeMismatch,
          path: currentPath,
          details: 'Value $data is a number, but is not an integer',
        ),
      );
      return false;
    }
    var isValid = true;
    if (minimum case final min? when data < min) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.minimumNotMet,
          path: currentPath,
          details: 'Value $data is less than the minimum of $min',
        ),
      );
    }
    if (maximum case final max? when data > max) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.maximumExceeded,
          path: currentPath,
          details: 'Value $data is more than the maximum of $max',
        ),
      );
    }
    if (exclusiveMinimum case final exclusiveMin? when data <= exclusiveMin) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.exclusiveMinimumNotMet,
          path: currentPath,
          details: 'Value $data is not greater than $exclusiveMin',
        ),
      );
    }
    if (exclusiveMaximum case final exclusiveMax? when data >= exclusiveMax) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.exclusiveMaximumExceeded,
          path: currentPath,
          details: 'Value $data is not less than $exclusiveMax',
        ),
      );
    }
    if (multipleOf case final multOf?
        when multOf != 0 && !_isMultipleOf(data, multOf)) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.multipleOfInvalid,
          path: currentPath,
          details: 'Value $data is not a multiple of $multOf',
        ),
      );
    }
    return isValid;
  }
}

/// A JSON Schema definition for a [bool].
extension type BooleanSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory BooleanSchema({
    String? title,
    String? description,
    bool? defaultValue,
  }) => BooleanSchema.fromMap({
    Keys.type: JsonType.bool.typeName,
    if (title != null) Keys.title: title,
    if (description != null) Keys.description: description,
    if (defaultValue != null) Keys.default_: defaultValue,
  });

  /// The default value for this schema.
  bool? get defaultValue => _value[Keys.default_] as bool?;
}

/// A JSON Schema definition for `null`.
extension type NullSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory NullSchema({String? title, String? description}) =>
      NullSchema.fromMap({
        Keys.type: JsonType.nil.typeName,
        if (title != null) Keys.title: title,
        if (description != null) Keys.description: description,
      });
}

/// A JSON Schema definition for a [List].
extension type ListSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory ListSchema({
    String? title,
    String? description,
    Schema? items,
    List<Schema>? prefixItems,
    bool? unevaluatedItems,
    int? minItems,
    int? maxItems,
    bool? uniqueItems,
  }) => ListSchema.fromMap({
    Keys.type: JsonType.list.typeName,
    if (title != null) Keys.title: title,
    if (description != null) Keys.description: description,
    if (items != null) Keys.items: items,
    if (prefixItems != null) Keys.prefixItems: prefixItems,
    if (unevaluatedItems != null) Keys.unevaluatedItems: unevaluatedItems,
    if (minItems != null) Keys.minItems: minItems,
    if (maxItems != null) Keys.maxItems: maxItems,
    if (uniqueItems != null) Keys.uniqueItems: uniqueItems,
  });

  /// The schema for all the items in this list, or all those after
  /// [prefixItems] (if present).
  ///
  /// For example, to define a schema for a list where all items must be
  /// strings:
  ///
  /// ```dart
  /// final schema = ListSchema(items: Schema.string());
  /// ```
  ///
  /// In this schema, a list like `['apple', 'banana', 'cherry']` would be
  /// valid, but `['apple', 42, 'cherry']` would be invalid because it
  /// contains a non-string item.
  ///
  /// Note that if you want to define a schema for a list where the initial
  /// items have specific types and the remaining items follow a different
  /// schema, you can use the `prefixItems` property in conjunction with
  /// `items`. For example, to allow a string followed by an integer, and
  /// then any number of booleans:
  ///
  /// ```dart
  /// final schema = ListSchema(
  ///   prefixItems: [Schema.string(), Schema.int()],
  ///   items: Schema.bool(),
  /// );
  /// ```
  Schema? get items => _value[Keys.items] as Schema?;

  /// The schema for the initial items in this list, if specified.
  ///
  /// For example, to define a schema for a list where the first item must be
  /// a string and the second item must be an integer:
  ///
  /// ```dart
  /// final schema = ListSchema(
  ///   prefixItems: [Schema.string(), Schema.int()],
  /// );
  /// ```
  ///
  /// In this schema, a list like `['hello', 42]` would be valid, but
  /// `[42, 'hello']` or `['hello']` would be invalid because they do not
  /// conform to the specified order and types of the prefix items.
  ///
  /// Note that if you want to allow additional items in the list that do not
  /// match the prefix items, you can use the `items` property to define a
  /// schema for those additional items. For example, to allow any number of
  /// additional strings after the initial string and integer:
  ///
  /// ```dart
  /// final schema = ListSchema(
  ///   prefixItems: [Schema.string(), Schema.int()],
  ///   items: Schema.string()
  /// );
  /// ```
  List<Schema>? get prefixItems =>
      (_value[Keys.prefixItems] as List?)?.cast<Schema>();

  /// Whether or not  additional items in the list are allowed that don't
  /// match the [items] or [prefixItems] schemas.
  ///
  /// For example, to define a schema for a list where only items matching
  /// `prefixItems` or `items` are allowed:
  ///
  /// ```dart
  /// final schema = ListSchema(
  ///   prefixItems: [Schema.string(), Schema.int()],
  ///   items: Schema.bool(),
  ///   unevaluatedItems: false,
  /// );
  /// ```
  ///
  /// In this schema, a list like `['hello', 42, true]` would be valid, but
  /// `['hello', 42, true, 123]` would be invalid because the last item does
  /// not match the schema defined by `items` (which applies to items
  /// beyond those covered by `prefixItems`), and `unevaluatedItems` is set
  /// to `false`, disallowing any items not explicitly matched by the
  /// schema.
  bool? get unevaluatedItems => _value[Keys.unevaluatedItems] as bool?;

  /// The minimum number of items in this list.
  int? get minItems => _value[Keys.minItems] as int?;

  /// The maximum number of items in this list.
  int? get maxItems => _value[Keys.maxItems] as int?;

  /// Whether or not all the items in this list must be unique.
  ///
  /// For example, to define a schema for a list where all items must be
  /// unique:
  ///
  /// ```dart
  /// final schema = ListSchema(
  ///   items: Schema.string(),
  ///   uniqueItems: true,
  /// );
  /// ```
  ///
  /// In this schema, a list like `['apple', 'banana', 'cherry']` would be
  /// valid, but `['apple', 'banana', 'apple']` would be invalid because it
  /// contains duplicate items. Note that the type of the items is also
  /// defined using the `items` property; `uniqueItems` only enforces the
  /// uniqueness of the items, not their type or value, which are handled by
  /// the corresponding schema in the `items` property.
  bool? get uniqueItems => _value[Keys.uniqueItems] as bool?;

  bool _validateList(
    Object? data,
    List<String> currentPath,
    HashSet<ValidationError> accumulatedFailures, {
    Set<int>? evaluatedItems,
  }) {
    if (data is! List<dynamic>) {
      accumulatedFailures.add(
        ValidationError.typeMismatch(
          path: currentPath,
          expectedType: List<dynamic>,
          actualValue: data,
        ),
      );
      return false;
    }

    var isValid = true;

    if (minItems case final min? when data.length < min) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.minItemsNotMet,
          path: currentPath,
          details:
              'List has ${data.length} items, but must have at least '
              '$min',
        ),
      );
    }

    if (maxItems case final max? when data.length > max) {
      isValid = false;
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.maxItemsExceeded,
          path: currentPath,
          details:
              'List has ${data.length} items, but must have less than '
              '$max',
        ),
      );
    }

    if (uniqueItems == true) {
      // JSON Schema compares items by instance equality, which is structural
      // for arrays and objects, so `==` is not enough for decoded JSON.
      const equality = DeepCollectionEquality();
      final seenItems = LinkedHashSet<Object?>(
        equals: equality.equals,
        hashCode: equality.hash,
      );
      final duplicates = LinkedHashSet<Object?>(
        equals: equality.equals,
        hashCode: equality.hash,
      );
      for (final item in data) {
        if (!seenItems.add(item)) duplicates.add(item);
      }
      if (duplicates.isNotEmpty) {
        isValid = false;
        accumulatedFailures.add(
          ValidationError(
            ValidationErrorType.uniqueItemsViolated,
            path: currentPath,
            details: 'List contains duplicate items: ${duplicates.join(', ')}',
          ),
        );
      }
    }

    if (prefixItems case final pItems?) {
      for (var i = 0; i < pItems.length && i < data.length; i++) {
        evaluatedItems?.add(i);
        currentPath.add(i.toString());
        isValid =
            pItems[i]._validateSchema(
              data[i],
              currentPath,
              accumulatedFailures,
            ) &&
            isValid;
        currentPath.removeLast();
      }
    }
    if (items case final itemSchema?) {
      final startIndex = prefixItems?.length ?? 0;
      for (var i = startIndex; i < data.length; i++) {
        evaluatedItems?.add(i);
        currentPath.add(i.toString());
        isValid =
            itemSchema._validateSchema(
              data[i],
              currentPath,
              accumulatedFailures,
            ) &&
            isValid;
        currentPath.removeLast();
      }
    }
    return isValid;
  }
}

/// A JSON Schema definition for a constant value.
extension type ConstSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory ConstSchema({
    String? title,
    String? description,
    required Object? constValue,
  }) => ConstSchema.fromMap({
    Keys.const_: constValue,
    if (title != null) Keys.title: title,
    if (description != null) Keys.description: description,
  });

  /// The constant value for this schema.
  Object? get constValue {
    if (!_value.containsKey(Keys.const_)) {
      throw ArgumentError('Missing ${Keys.const_} field in $ConstSchema');
    }
    return _value[Keys.const_];
  }

  /// The human readable title for this constant value.
  String? get title => _value[Keys.title] as String?;

  /// The description for this constant value.
  String? get description => _value[Keys.description] as String?;
}

HashSet<ValidationError> _createHashSet() {
  return HashSet<ValidationError>(
    equals: (ValidationError a, ValidationError b) {
      return const ListEquality<String>().equals(a.path, b.path) &&
          a.details == b.details &&
          a.error == b.error;
    },
    hashCode: (ValidationError error) {
      return Object.hashAll([...error.path, error.details, error.error]);
    },
  );
}

bool _isMultipleOf(num value, num factor) {
  if (!value.isFinite || !factor.isFinite) return false;
  final (valueDigits, valueScale) = _decimalParts(value);
  final (factorDigits, factorScale) = _decimalParts(factor);
  final shift = BigInt.from(10).pow((valueScale - factorScale).abs());
  return valueScale >= factorScale
      ? valueDigits % (factorDigits * shift) == BigInt.zero
      : valueDigits * shift % factorDigits == BigInt.zero;
}

(BigInt, int) _decimalParts(num number) {
  final [mantissa, ...exponent] = number.toString().split('e');
  final [whole, ...fraction] = mantissa.split('.');
  final decimals = fraction.join();
  return (
    BigInt.parse(whole + decimals),
    decimals.length - int.parse(exponent.firstOrNull ?? '0'),
  );
}

bool _hasSchemaCombinators(Map<String, Object?> value, {String? except}) =>
    (except != Keys.allOf && value.containsKey(Keys.allOf)) ||
    (except != Keys.anyOf && value.containsKey(Keys.anyOf)) ||
    (except != Keys.oneOf && value.containsKey(Keys.oneOf)) ||
    (except != Keys.not && value.containsKey(Keys.not));

bool _isStringList(Object? values) =>
    values is List<Object?> && values.every((value) => value is String);

bool _hasValidAnnotations(Map<String, Object?> value) =>
    (!value.containsKey(Keys.title) || value[Keys.title] is String) &&
    (!value.containsKey(Keys.description) || value[Keys.description] is String);

bool _hasDisallowedEnumStringKeywords(Map<String, Object?> value) =>
    value.containsKey(Keys.minLength) ||
    value.containsKey(Keys.maxLength) ||
    value.containsKey(Keys.pattern) ||
    value.containsKey(Keys.format);

/// An omitted `structuredContent`, since JSON `null` is a valid value.
const _omitted = Object();
