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
  Schema? get outputSchema => _asSchema(_value[Keys.outputSchema]);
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

/// The valid primitive types in JSON Schema 2020-12.
///
/// See https://json-schema.org/draft/2020-12/json-schema-core#section-4.2.1.
enum JsonType {
  object('object'),
  list('array'),
  string('string'),
  num('number'),
  int('integer'),
  bool('boolean'),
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

  /// Rejected by a boolean `false` schema.
  falseSchema,

  /// Fatal: `$schema` specifies an unsupported dialect.
  unsupportedDialect,

  /// Fatal: `$ref` or `$dynamicRef` is not supported.
  refResolutionError,

  /// Fatal: validation exceeded `maxDepth`.
  maxDepthExceeded,

  /// Fatal: combinator evaluations exceeded `maxEvaluations`.
  maxEvaluationsExceeded,

  /// Fatal: schema is malformed under JSON Schema 2020-12.
  invalidSchema,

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
  patternPropertyValueInvalid,
  unevaluatedPropertyNotAllowed,

  // Array/List specific
  minItemsNotMet,
  maxItemsExceeded,
  uniqueItemsViolated,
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
  wrongConstValue;

  /// Whether this error is a problem with the schema rather than the data or
  /// resource limits.
  bool get isSchemaError => switch (this) {
    unsupportedDialect || refResolutionError || invalidSchema => true,
    _ => false,
  };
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
  ///
  /// Unrecognized error names fall back to [ValidationErrorType.custom].
  ValidationErrorType get error =>
      ValidationErrorType.values.firstWhereOrNull(
        (value) => value.name == _value[Keys.error],
      ) ??
      ValidationErrorType.custom;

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

/// A JSON Schema 2020-12 definition, either an object ([Schema.fromMap]) or a
/// boolean ([Schema.fromBool]).
///
/// See subtypes [ObjectSchema], [ListSchema], [StringSchema], [NumberSchema],
/// [IntegerSchema], [BooleanSchema], [NullSchema], [ConstSchema], and
/// [EnumSchema].
///
/// Inspect [boolValue] for boolean schemas, or [type], [types], and combinators
/// ([allOf], [anyOf], [oneOf], [not]) for object schemas. For keywords not
/// exposed here, wrap a raw `Map<String, Object?>` with [Schema.fromMap].
///
/// See https://json-schema.org/draft/2020-12/json-schema-core.
extension type const Schema._(Object _value) {
  /// The default JSON Schema dialect URI (JSON Schema 2020-12).
  ///
  /// See https://modelcontextprotocol.io/specification/2026-07-28/basic#json-schema-usage.
  static const defaultDialect = 'https://json-schema.org/draft/2020-12/schema';

  /// Wraps a JSON Schema object map.
  const Schema.fromMap(Map<String, Object?> value) : _value = value;

  /// Wraps a boolean schema (`true` matches any value, `false` matches none).
  ///
  /// See https://json-schema.org/draft/2020-12/json-schema-core#section-4.3.2.
  const Schema.fromBool(core.bool value) : _value = value;

  /// A combined schema, see
  /// https://json-schema.org/draft/2020-12/json-schema-core#section-10.2.
  ///
  /// Specify at most one of [type] or [types]; [types] must be non-empty and
  /// contain unique values. Passing `constValue: null` requires `null`, while
  /// omitting it leaves `const` unset.
  factory Schema.combined({
    String? $schema,
    JsonType? type,
    List<JsonType>? types,
    String? title,
    String? description,
    Iterable<Object?>? enumValues,
    Object? constValue = _omitted,
    List<Schema>? allOf,
    List<Schema>? anyOf,
    List<Schema>? oneOf,
    Schema? not,
  }) {
    if (type != null && types != null) {
      throw ArgumentError('Specify at most one of `type` or `types`.');
    }
    if (types != null) {
      if (types.isEmpty) {
        throw ArgumentError.value(types, 'types', 'Must not be empty');
      }
      if (types.toSet().length != types.length) {
        throw ArgumentError.value(types, 'types', 'Must contain unique types');
      }
    }
    return Schema.fromMap({
      if ($schema != null) Keys.dollarSchema: $schema,
      if (type != null)
        Keys.type: type.typeName
      else if (types != null)
        Keys.type: [for (final t in types) t.typeName],
      if (title != null) Keys.title: title,
      if (description != null) Keys.description: description,
      if (enumValues != null) Keys.enum_: enumValues.toList(growable: false),
      if (!identical(constValue, _omitted)) Keys.const_: constValue,
      if (allOf != null) Keys.allOf: allOf,
      if (anyOf != null) Keys.anyOf: anyOf,
      if (oneOf != null) Keys.oneOf: oneOf,
      if (not != null) Keys.not: not,
    });
  }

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

  Map<String, Object?>? get _map => _asJsonObject(_value);

  /// The boolean value if this is a boolean schema, or `null` otherwise.
  core.bool? get boolValue => switch (_value) {
    final core.bool value => value,
    _ => null,
  };

  /// The `$schema` dialect URI declared on this schema, if present.
  String? get $schema => _map?[Keys.dollarSchema] as String?;

  /// The single [JsonType] of this schema, or `null` if `type` is absent, a
  /// type array (use [types]), unrecognized, or this is a boolean schema.
  JsonType? get type {
    final raw = _map?[Keys.type];
    return raw is String ? _jsonTypeByName[raw] : null;
  }

  /// The allowed [JsonType]s (from a single type or type array), or `null` if
  /// absent, malformed, or a boolean schema.
  List<JsonType>? get types {
    final raw = _map?[Keys.type];
    if (raw is String) {
      final parsed = _jsonTypeByName[raw];
      return parsed == null ? null : [parsed];
    }
    if (raw is List) {
      if (raw.isEmpty) return null;
      final result = <JsonType>[];
      for (final entry in raw) {
        final parsed = entry is String ? _jsonTypeByName[entry] : null;
        if (parsed == null || result.contains(parsed)) return null;
        result.add(parsed);
      }
      return result;
    }
    return null;
  }

  /// A title for this schema, should be short.
  String? get title => _map?[Keys.title] as String?;

  /// A description of this schema.
  String? get description => _map?[Keys.description] as String?;

  /// The allowed values (`enum`).
  List<Object?>? get enumValues =>
      (_map?[Keys.enum_] as List?)?.cast<Object?>();

  /// The required constant value (`const`).
  ///
  /// Use [hasConst] to distinguish `"const": null` from an omitted `const`.
  Object? get constValue => _map?[Keys.const_];

  /// Whether this schema defines a `const` constraint (including `null`).
  core.bool get hasConst => _map?.containsKey(Keys.const_) ?? false;

  /// Schema combinator that requires all sub-schemas to match.
  List<Schema>? get allOf => _asSchemaList(_map?[Keys.allOf]);

  /// Schema combinator that requires at least one of the sub-schemas to match.
  List<Schema>? get anyOf => _asSchemaList(_map?[Keys.anyOf]);

  /// Schema combinator that requires exactly one of the sub-schemas to match.
  List<Schema>? get oneOf => _asSchemaList(_map?[Keys.oneOf]);

  /// Schema combinator that requires the sub-schema not to match.
  ///
  /// See https://json-schema.org/draft/2020-12/json-schema-core#section-10.2.1.4.
  Schema? get not => _asSchema(_map?[Keys.not]);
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
///   additionalProperties: Schema.fromBool(false), // No other properties allowed beyond those defined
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
extension type const ObjectSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory ObjectSchema({
    String? $schema,
    String? title,
    String? description,
    Map<String, Schema>? properties,
    Map<String, Schema>? patternProperties,
    List<String>? required,
    Schema? additionalProperties,
    Schema? unevaluatedProperties,
    Schema? propertyNames,
    int? minProperties,
    int? maxProperties,
  }) => ObjectSchema.fromMap({
    if ($schema != null) Keys.dollarSchema: $schema,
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
  Map<String, Schema>? get properties => _asSchemaMap(_value[Keys.properties]);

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
      _asSchemaMap(_value[Keys.patternProperties]);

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
  /// Use [Schema.fromBool] for boolean schemas.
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
  Schema? get additionalProperties =>
      _asSchema(_value[Keys.additionalProperties]);

  /// Like [additionalProperties], but also sees properties evaluated by
  /// combinators (`allOf`, `anyOf`, `oneOf`).
  ///
  /// Use [Schema.fromBool] for boolean schemas.
  ///
  /// See https://json-schema.org/draft/2020-12/json-schema-core#section-11.3.
  Schema? get unevaluatedProperties =>
      _asSchema(_value[Keys.unevaluatedProperties]);

  /// A schema that all property names in the object must satisfy.
  ///
  /// See https://json-schema.org/draft/2020-12/json-schema-core#section-10.3.2.4.
  Schema? get propertyNames => _asSchema(_value[Keys.propertyNames]);

  /// The minimum number of properties in this object.
  ///
  /// If the object has less than this many properties, it will be invalid.
  int? get minProperties => _asInt(_value[Keys.minProperties]);

  /// The maximum number of properties in this object.
  ///
  /// If the object has more than this many properties, it will be invalid.
  int? get maxProperties => _asInt(_value[Keys.maxProperties]);
}

/// A JSON Schema definition for a String.
extension type const StringSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory StringSchema({
    String? $schema,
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
    if ($schema != null) Keys.dollarSchema: $schema,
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
  int? get minLength => _asInt(_value[Keys.minLength]);

  /// The maximum allowed length of this String.
  int? get maxLength => _asInt(_value[Keys.maxLength]);

  /// A regular expression pattern that the String must match.
  String? get pattern => _value[Keys.pattern] as String?;

  /// The default value for this schema.
  String? get defaultValue => _value[Keys.default_] as String?;

  /// The raw `format` string, if any (including formats outside [StringFormat],
  /// such as `uuid` or `ipv4`).
  String? get rawFormat => _value[Keys.format] as String?;

  /// The known [StringFormat], or `null` if absent or unrecognized (see
  /// [rawFormat]).
  StringFormat? get format {
    final format = rawFormat;
    if (format == null) return null;
    return StringFormat.values.firstWhereOrNull(
      (value) => value.name == format,
    );
  }

  /// The allowed values for this String, corresponds to the `enum` key.
  List<String>? get enumValues => (_value[Keys.enum_] as List?)?.cast<String>();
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
extension type const EnumSchema.fromMap(Map<String, Object?> _value)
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
extension type const SingleSelectEnumSchema.fromMap(Map<String, Object?> _value)
    implements EnumSchema {
  /// The default value for this schema.
  String? get defaultValue => _value[Keys.default_] as String?;
}

/// Schema for single-selection enumeration without display titles for options.
extension type const UntitledSingleSelectEnumSchema.fromMap(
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
extension type const TitledSingleSelectEnumSchema.fromMap(
  Map<String, Object?> _value
) implements SingleSelectEnumSchema {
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
extension type const MultiSelectEnumSchema._fromMap(Map<String, Object?> _value)
    implements EnumSchema {
  /// Optional default value.
  Iterable<String>? get defaultValue =>
      (_value[Keys.default_] as Iterable?)?.cast<String>();

  /// The minimum number of items to select.
  int? get minItems => _asInt(_value[Keys.minItems]);

  /// The maximum number of items to select.
  int? get maxItems => _asInt(_value[Keys.maxItems]);
}

/// Schema for multiple-selection enumeration without display titles.
extension type const UntitledMultiSelectEnumSchema.fromMap(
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
extension type const TitledMultiSelectEnumSchema.fromMap(
  Map<String, Object?> _value
) implements MultiSelectEnumSchema {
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
extension type const EnumValueWithTitle.fromMap(Map<String, Object?> _value)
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
extension type const NumberSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory NumberSchema({
    String? $schema,
    String? title,
    String? description,
    num? minimum,
    num? maximum,
    num? exclusiveMinimum,
    num? exclusiveMaximum,
    num? multipleOf,
    num? defaultValue,
  }) => NumberSchema.fromMap({
    if ($schema != null) Keys.dollarSchema: $schema,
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
}

/// A JSON Schema definition for an [int].
extension type const IntegerSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory IntegerSchema({
    String? $schema,
    String? title,
    String? description,
    num? minimum,
    num? maximum,
    num? exclusiveMinimum,
    num? exclusiveMaximum,
    num? multipleOf,
    num? defaultValue,
  }) => IntegerSchema.fromMap({
    if ($schema != null) Keys.dollarSchema: $schema,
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
}

/// A JSON Schema definition for a [bool].
extension type const BooleanSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory BooleanSchema({
    String? $schema,
    String? title,
    String? description,
    bool? defaultValue,
  }) => BooleanSchema.fromMap({
    if ($schema != null) Keys.dollarSchema: $schema,
    Keys.type: JsonType.bool.typeName,
    if (title != null) Keys.title: title,
    if (description != null) Keys.description: description,
    if (defaultValue != null) Keys.default_: defaultValue,
  });

  /// The default value for this schema.
  bool? get defaultValue => _value[Keys.default_] as bool?;
}

/// A JSON Schema definition for `null`.
extension type const NullSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory NullSchema({String? $schema, String? title, String? description}) =>
      NullSchema.fromMap({
        if ($schema != null) Keys.dollarSchema: $schema,
        Keys.type: JsonType.nil.typeName,
        if (title != null) Keys.title: title,
        if (description != null) Keys.description: description,
      });
}

/// A JSON Schema definition for a [List].
extension type const ListSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory ListSchema({
    String? $schema,
    String? title,
    String? description,
    Schema? items,
    List<Schema>? prefixItems,
    Schema? unevaluatedItems,
    int? minItems,
    int? maxItems,
    bool? uniqueItems,
  }) => ListSchema.fromMap({
    if ($schema != null) Keys.dollarSchema: $schema,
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
  /// Use [Schema.fromBool] for boolean schemas.
  ///
  /// See https://json-schema.org/draft/2020-12/json-schema-core#section-10.3.1.2.
  Schema? get items => _asSchema(_value[Keys.items]);

  /// The schema for the initial items in this list, if specified.
  ///
  /// See https://json-schema.org/draft/2020-12/json-schema-core#section-10.3.1.1.
  List<Schema>? get prefixItems => _asSchemaList(_value[Keys.prefixItems]);

  /// The schema for items not evaluated by [prefixItems], [items], or
  /// combinators (`allOf`, `anyOf`, `oneOf`).
  ///
  /// Use [Schema.fromBool] for boolean schemas.
  ///
  /// See https://json-schema.org/draft/2020-12/json-schema-core#section-11.2.
  Schema? get unevaluatedItems => _asSchema(_value[Keys.unevaluatedItems]);

  /// The minimum number of items in this list.
  int? get minItems => _asInt(_value[Keys.minItems]);

  /// The maximum number of items in this list.
  int? get maxItems => _asInt(_value[Keys.maxItems]);

  /// Whether or not all the items in this list must be unique.
  bool? get uniqueItems => _value[Keys.uniqueItems] as bool?;
}

/// A JSON Schema definition for a constant value.
extension type const ConstSchema.fromMap(Map<String, Object?> _value)
    implements Schema {
  factory ConstSchema({
    String? $schema,
    String? title,
    String? description,
    required Object? constValue,
  }) => ConstSchema.fromMap({
    if ($schema != null) Keys.dollarSchema: $schema,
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

Map<String, Object?>? _asJsonObject(Object? value) {
  if (value is Map<String, Object?>) return value;
  if (value is Map && value.keys.every((k) => k is String)) {
    return value.cast<String, Object?>();
  }
  return null;
}

Schema? _asSchema(Object? value) {
  if (value == null) return null;
  if (value is bool) return Schema.fromBool(value);
  final map = _asJsonObject(value);
  if (map != null) return Schema.fromMap(map);
  throw ArgumentError.value(
    value,
    'schema',
    'Expected a boolean or JSON object schema',
  );
}

Schema _requireSchema(Object? value) {
  final schema = _asSchema(value);
  if (schema == null) {
    throw ArgumentError.value(
      value,
      'schema',
      'Expected a boolean or JSON object schema',
    );
  }
  return schema;
}

List<Schema>? _asSchemaList(Object? value) {
  if (value == null) return null;
  if (value is! List) {
    throw ArgumentError.value(value, 'schemas', 'Expected a list of schemas');
  }
  return [for (final item in value) _requireSchema(item)];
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

Map<String, Schema>? _asSchemaMap(Object? value) {
  if (value == null) return null;
  final map = _asJsonObject(value);
  if (map == null) {
    throw ArgumentError.value(value, 'schemas', 'Expected a map of schemas');
  }
  return {
    for (final entry in map.entries) entry.key: _requireSchema(entry.value),
  };
}

/// Converts a JSON integer ([int] or whole [double]) to a 64-bit [int], or
/// returns `null` if non-finite, fractional, or out of range.
int? _asInt(Object? value) {
  if (value is! num || !value.isFinite) return null;
  if (value == 0) return 0;
  if (value is int) {
    if (identical(0, 0.0) &&
        (value < -9223372036854775808.0 || value >= 9223372036854775808.0)) {
      return null;
    }
    return value;
  }
  final d = value as double;
  if (d.truncateToDouble() != d) return null;
  final i = d.toInt();
  return i.compareTo(d) == 0 ? i : null;
}

/// An omitted `structuredContent` or `constValue`, since JSON `null` is a valid
/// value.
const _omitted = Object();
