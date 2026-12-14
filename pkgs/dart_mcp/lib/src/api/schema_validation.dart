// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

part of 'api.dart';

/// Supported JSON Schema dialect URIs (JSON Schema 2020-12).
///
/// See https://modelcontextprotocol.io/specification/2026-07-28/basic#json-schema-usage.
const _supportedSchemaDialects = {
  Schema.defaultDialect,
  '${Schema.defaultDialect}#',
};

const _jsonTypeByName = <String, JsonType>{
  'object': JsonType.object,
  'array': JsonType.list,
  'string': JsonType.string,
  'number': JsonType.num,
  'integer': JsonType.int,
  'boolean': JsonType.bool,
  'null': JsonType.nil,
};

const _unsupportedRefKeys = [Keys.dollarRef, Keys.dollarDynamicRef];

/// JSON Schema 2020-12 validation for [Schema].
///
/// Defaults to 2020-12 when `$schema` is omitted, fails closed on unsupported
/// dialects and `$ref`/`$dynamicRef`, and bounds nesting depth and combinator
/// evaluations by default.
///
/// See https://modelcontextprotocol.io/specification/2026-07-28/basic#json-schema-usage
/// and https://json-schema.org/draft/2020-12/json-schema-core.
extension SchemaValidation on Schema {
  /// Default maximum nesting depth for schema and value traversal.
  static const defaultMaxDepth = 64;

  /// Default maximum combinator (`allOf`, `anyOf`, `oneOf`, `not`) branch
  /// evaluations per [validate] call.
  static const defaultMaxEvaluations = 10000;

  /// Validates [data] against this schema under JSON Schema 2020-12 rules.
  ///
  /// Returns an empty list if valid, or the list of [ValidationError]s.
  ///
  /// Fatal errors (unsupported dialect, `$ref`/`$dynamicRef`, malformed schema,
  /// or exceeded limits) abort immediately, are never swallowed by `anyOf`/
  /// `oneOf` or inverted by `not`, and are returned alone.
  ///
  /// [maxDepth] bounds schema and structural equality/hashing depth;
  /// [maxEvaluations] bounds combinator branch evaluations. Neither bounds
  /// regex backtracking. Pass `null` to lift a limit; values `< 1` throw
  /// [ArgumentError].
  List<ValidationError> validate(
    Object? data, {
    int? maxDepth = defaultMaxDepth,
    int? maxEvaluations = defaultMaxEvaluations,
  }) {
    if (maxDepth != null && maxDepth < 1) {
      throw ArgumentError.value(maxDepth, 'maxDepth', 'Must be at least 1');
    }
    if (maxEvaluations != null && maxEvaluations < 1) {
      throw ArgumentError.value(
        maxEvaluations,
        'maxEvaluations',
        'Must be at least 1',
      );
    }

    final failures = _createHashSet();
    final state = _ValidationState(
      maxDepth: maxDepth,
      maxEvaluations: maxEvaluations,
    );
    _validateValue(_value, data, [], failures, state, depth: 1);
    if (state.hasFatalError) return state.fatalErrors.toList();
    return failures.toList();
  }
}

/// Per-[SchemaValidation.validate] state for limits, regex cache, and fatal
/// errors.
final class _ValidationState {
  _ValidationState({required this.maxDepth, required this.maxEvaluations});

  final int? maxDepth;
  final int? maxEvaluations;
  int _combinatorEvaluations = 0;

  HashSet<ValidationError>? _fatalErrors;
  Map<String, RegExp?>? _regexCache;

  bool get hasFatalError => _fatalErrors != null && _fatalErrors!.isNotEmpty;

  Iterable<ValidationError> get fatalErrors => _fatalErrors ?? const [];

  void addFatal(ValidationErrorType type, List<String> path, String details) {
    (_fatalErrors ??= _createHashSet()).add(
      ValidationError(type, path: path, details: details),
    );
  }

  void invalidSchema(List<String> path, String details) =>
      addFatal(ValidationErrorType.invalidSchema, path, details);

  bool checkDepth(int depth, List<String> path) {
    if (maxDepth case final limit? when depth > limit) {
      addFatal(
        ValidationErrorType.maxDepthExceeded,
        path,
        'Schema validation exceeded maximum depth of $limit',
      );
      return false;
    }
    return true;
  }

  bool consumeCombinatorEvaluation(List<String> path) {
    if (maxEvaluations case final limit?
        when ++_combinatorEvaluations > limit) {
      addFatal(
        ValidationErrorType.maxEvaluationsExceeded,
        path,
        'Schema validation exceeded maximum of $limit combinator evaluations',
      );
      return false;
    }
    return true;
  }

  /// Compiles [pattern] in ECMA-262 Unicode mode, or returns `null` if invalid.
  RegExp? compilePattern(String pattern) =>
      (_regexCache ??= {}).putIfAbsent(pattern, () {
        try {
          return RegExp(pattern, unicode: true);
        } on FormatException {
          return null;
        }
      });
}

/// Validates [data] against a raw schema (`bool` or JSON object).
///
/// When this schema succeeds, evaluated keys/indices at the current location
/// are merged into [evaluatedProperties]/[evaluatedItems].
bool _validateValue(
  Object? rawSchema,
  Object? data,
  List<String> currentPath,
  HashSet<ValidationError>? accumulatedFailures,
  _ValidationState state, {
  required int depth,
  Set<String>? evaluatedProperties,
  Set<int>? evaluatedItems,
}) {
  if (state.hasFatalError) return false;
  if (!state.checkDepth(depth, currentPath)) return false;

  if (rawSchema is bool) {
    if (rawSchema) return true;
    accumulatedFailures?.add(
      ValidationError(
        ValidationErrorType.falseSchema,
        path: currentPath,
        details: 'Schema is false and rejects all values',
      ),
    );
    return false;
  }

  final mapSchema = _asJsonObject(rawSchema);
  if (mapSchema == null) {
    state.invalidSchema(
      currentPath,
      'Schema must be a boolean or object, got ${_preview(rawSchema)}',
    );
    return false;
  }

  return _validateMapSchema(
    mapSchema,
    data,
    currentPath,
    accumulatedFailures,
    state,
    depth: depth,
    evaluatedProperties: evaluatedProperties,
    evaluatedItems: evaluatedItems,
  );
}

/// Validates [data] against a JSON Schema object [schema].
bool _validateMapSchema(
  Map<String, Object?> schema,
  Object? data,
  List<String> currentPath,
  HashSet<ValidationError>? accumulatedFailures,
  _ValidationState state, {
  required int depth,
  Set<String>? evaluatedProperties,
  Set<int>? evaluatedItems,
}) {
  // 1. Dialect and unsupported $ref/$dynamicRef checks.
  if (schema.containsKey(Keys.dollarSchema)) {
    final dialect = schema[Keys.dollarSchema];
    if (dialect is! String || !_supportedSchemaDialects.contains(dialect)) {
      state.addFatal(
        ValidationErrorType.unsupportedDialect,
        currentPath,
        'Unsupported JSON Schema dialect: ${_preview(dialect)}',
      );
      return false;
    }
  }

  for (final refKey in _unsupportedRefKeys) {
    if (schema.containsKey(refKey)) {
      state.addFatal(
        ValidationErrorType.refResolutionError,
        currentPath,
        'Cannot resolve $refKey "${_preview(schema[refKey])}": '
        'reference resolution is not supported',
      );
      return false;
    }
  }

  var isValid = true;
  final dataObject = _asJsonObject(data);
  final dataList = data is List<Object?> ? data : null;
  final localEvaluatedProperties =
      dataObject != null &&
              (evaluatedProperties != null ||
                  schema.containsKey(Keys.unevaluatedProperties))
          ? <String>{}
          : null;
  final localEvaluatedItems =
      dataList != null &&
              (evaluatedItems != null ||
                  schema.containsKey(Keys.unevaluatedItems))
          ? <int>{}
          : null;

  // 2. General keywords (`type`, `const`, `enum`).
  if (schema.containsKey(Keys.type)) {
    isValid =
        _validateTypeKeyword(
          schema[Keys.type],
          data,
          dataObject,
          currentPath,
          accumulatedFailures,
          state,
        ) &&
        isValid;
    if (state.hasFatalError) return false;
  }

  if (schema.containsKey(Keys.const_)) {
    final constValue = schema[Keys.const_];
    final equal = _jsonEquals(data, constValue, state, currentPath, depth);
    if (state.hasFatalError) return false;
    if (!equal) {
      isValid = false;
      accumulatedFailures?.add(
        ValidationError(
          ValidationErrorType.wrongConstValue,
          path: currentPath,
          details:
              'Value ${_preview(data)} does not match constant '
              '${_preview(constValue)}',
        ),
      );
    }
  }

  if (schema.containsKey(Keys.enum_)) {
    final enumValues = schema[Keys.enum_];
    if (enumValues is! List<Object?>) {
      state.invalidSchema(
        currentPath,
        '"${Keys.enum_}" must be an array, got ${_preview(enumValues)}',
      );
      return false;
    }
    var matchedEnum = false;
    for (final allowed in enumValues) {
      if (_jsonEquals(data, allowed, state, currentPath, depth)) {
        matchedEnum = true;
        break;
      }
      if (state.hasFatalError) return false;
    }
    if (!matchedEnum) {
      isValid = false;
      accumulatedFailures?.add(
        ValidationError(
          ValidationErrorType.enumValueNotAllowed,
          path: currentPath,
          details:
              'Value `${_preview(data)}` is not one of the allowed values: '
              '${_previewList(enumValues)}',
        ),
      );
    }
  }

  // 3. Instance-type keywords (apply by runtime type even when `type` is
  // omitted; keyword shapes are validated unconditionally).
  isValid =
      _validateStringKeywords(
        schema,
        data,
        currentPath,
        accumulatedFailures,
        state,
      ) &&
      isValid;
  if (state.hasFatalError) return false;

  isValid =
      _validateNumericKeywords(
        schema,
        data,
        currentPath,
        accumulatedFailures,
        state,
      ) &&
      isValid;
  if (state.hasFatalError) return false;

  isValid =
      _validateObjectKeywords(
        schema,
        dataObject,
        currentPath,
        accumulatedFailures,
        state,
        depth: depth,
        evaluatedProperties: localEvaluatedProperties,
      ) &&
      isValid;
  if (state.hasFatalError) return false;

  isValid =
      _validateListKeywords(
        schema,
        dataList,
        currentPath,
        accumulatedFailures,
        state,
        depth: depth,
        evaluatedItems: localEvaluatedItems,
      ) &&
      isValid;
  if (state.hasFatalError) return false;

  // 4. Combinators. Failing branches never mutate evaluated sets (step 6).
  final allOfList = _readNonEmptyList(schema, Keys.allOf, currentPath, state);
  if (state.hasFatalError) return false;
  if (allOfList != null) {
    var allSubSchemasAreValid = true;
    for (final subSchema in allOfList) {
      if (!state.consumeCombinatorEvaluation(currentPath)) return false;
      final subValid = _validateValue(
        subSchema,
        data,
        currentPath,
        accumulatedFailures,
        state,
        depth: depth + 1,
        evaluatedProperties: localEvaluatedProperties,
        evaluatedItems: localEvaluatedItems,
      );
      if (state.hasFatalError) return false;
      if (!subValid) allSubSchemasAreValid = false;
    }
    if (!allSubSchemasAreValid) {
      isValid = false;
      accumulatedFailures?.add(
        ValidationError(ValidationErrorType.allOfNotMet, path: currentPath),
      );
    }
  }

  final anyOfList = _readNonEmptyList(schema, Keys.anyOf, currentPath, state);
  if (state.hasFatalError) return false;
  if (anyOfList != null) {
    var anyPassed = false;
    // Evaluate all branches so annotations from every passing branch are
    // collected for `unevaluatedProperties` / `unevaluatedItems`.
    for (final subSchema in anyOfList) {
      if (!state.consumeCombinatorEvaluation(currentPath)) return false;
      final subValid = _validateValue(
        subSchema,
        data,
        currentPath,
        null,
        state,
        depth: depth + 1,
        evaluatedProperties: localEvaluatedProperties,
        evaluatedItems: localEvaluatedItems,
      );
      if (state.hasFatalError) return false;
      if (subValid) anyPassed = true;
    }
    if (!anyPassed) {
      isValid = false;
      accumulatedFailures?.add(
        ValidationError(
          ValidationErrorType.anyOfNotMet,
          path: currentPath,
          details: 'No sub-schema passed validation for ${_preview(data)}',
        ),
      );
    }
  }

  final oneOfList = _readNonEmptyList(schema, Keys.oneOf, currentPath, state);
  if (state.hasFatalError) return false;
  if (oneOfList != null) {
    var matchingCount = 0;
    final matchedProps = localEvaluatedProperties != null ? <String>{} : null;
    final matchedItems = localEvaluatedItems != null ? <int>{} : null;
    for (final subSchema in oneOfList) {
      if (!state.consumeCombinatorEvaluation(currentPath)) return false;
      final subValid = _validateValue(
        subSchema,
        data,
        currentPath,
        null,
        state,
        depth: depth + 1,
        evaluatedProperties: matchingCount == 0 ? matchedProps : null,
        evaluatedItems: matchingCount == 0 ? matchedItems : null,
      );
      if (state.hasFatalError) return false;
      if (subValid) matchingCount++;
    }
    if (matchingCount == 1) {
      if (matchedProps != null) localEvaluatedProperties!.addAll(matchedProps);
      if (matchedItems != null) localEvaluatedItems!.addAll(matchedItems);
    } else {
      isValid = false;
      accumulatedFailures?.add(
        ValidationError(
          ValidationErrorType.oneOfNotMet,
          path: currentPath,
          details:
              'Exactly one sub-schema must match ${_preview(data)} but '
              '$matchingCount did',
        ),
      );
    }
  }

  final notRaw = _readRawSchema(schema, Keys.not, currentPath, state);
  if (state.hasFatalError) return false;
  if (notRaw != null) {
    if (!state.consumeCombinatorEvaluation(currentPath)) return false;
    // Discard annotations from `not` subschemas.
    final matched = _validateValue(
      notRaw,
      data,
      currentPath,
      null,
      state,
      depth: depth + 1,
    );
    if (state.hasFatalError) return false;
    if (matched) {
      isValid = false;
      accumulatedFailures?.add(
        ValidationError(
          ValidationErrorType.notConditionViolated,
          path: currentPath,
          details: '${_preview(data)} matched the schema ${_preview(notRaw)}',
        ),
      );
    }
  }

  // 5. Unevaluated keywords (`unevaluatedProperties`, `unevaluatedItems`).
  final unevalPropsRaw = _readRawSchema(
    schema,
    Keys.unevaluatedProperties,
    currentPath,
    state,
  );
  if (state.hasFatalError) return false;
  if (unevalPropsRaw != null &&
      dataObject != null &&
      localEvaluatedProperties != null) {
    isValid =
        _validateRemainingProperties(
          unevalPropsRaw,
          dataObject,
          localEvaluatedProperties,
          currentPath,
          accumulatedFailures,
          state,
          depth: depth + 1,
          disallowedError: ValidationErrorType.unevaluatedPropertyNotAllowed,
          label: 'Unevaluated',
        ) &&
        isValid;
    if (state.hasFatalError) return false;
  }

  final unevalItemsRaw = _readRawSchema(
    schema,
    Keys.unevaluatedItems,
    currentPath,
    state,
  );
  if (state.hasFatalError) return false;
  if (unevalItemsRaw != null &&
      dataList != null &&
      localEvaluatedItems != null) {
    if (unevalItemsRaw == true) {
      for (var i = 0; i < dataList.length; i++) {
        localEvaluatedItems.add(i);
      }
    } else {
      for (var i = 0; i < dataList.length; i++) {
        if (!localEvaluatedItems.add(i)) continue;
        currentPath.add(i.toString());
        if (unevalItemsRaw == false) {
          isValid = false;
          accumulatedFailures?.add(
            ValidationError(
              ValidationErrorType.unevaluatedItemNotAllowed,
              path: currentPath,
              details: 'Unevaluated item in list at index $i',
            ),
          );
        } else {
          isValid =
              _validateValue(
                unevalItemsRaw,
                dataList[i],
                currentPath,
                accumulatedFailures,
                state,
                depth: depth + 1,
              ) &&
              isValid;
        }
        currentPath.removeLast();
        if (state.hasFatalError) return false;
      }
    }
  }

  // 6. Propagate annotations to parent only on success.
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

bool _validateTypeKeyword(
  Object? rawType,
  Object? data,
  Map<String, Object?>? dataObject,
  List<String> currentPath,
  HashSet<ValidationError>? accumulatedFailures,
  _ValidationState state,
) {
  final List<JsonType> allowedTypes;
  if (rawType is String) {
    final parsed = _jsonTypeByName[rawType];
    if (parsed == null) {
      state.invalidSchema(currentPath, 'Unknown JSON Schema type: "$rawType"');
      return false;
    }
    allowedTypes = [parsed];
  } else if (rawType is List<Object?>) {
    if (rawType.isEmpty) {
      state.invalidSchema(
        currentPath,
        '"${Keys.type}" array must not be empty',
      );
      return false;
    }
    allowedTypes = [];
    for (final entry in rawType) {
      final parsed = entry is String ? _jsonTypeByName[entry] : null;
      if (parsed == null) {
        state.invalidSchema(
          currentPath,
          'Unknown JSON Schema type in array: ${_preview(entry)}',
        );
        return false;
      }
      if (allowedTypes.contains(parsed)) {
        state.invalidSchema(
          currentPath,
          'Duplicate JSON Schema type in array: "$entry"',
        );
        return false;
      }
      allowedTypes.add(parsed);
    }
  } else {
    state.invalidSchema(
      currentPath,
      '"${Keys.type}" must be a string or array, got ${_preview(rawType)}',
    );
    return false;
  }

  if (allowedTypes.any((type) => _matchesJsonType(data, dataObject, type))) {
    return true;
  }

  if (accumulatedFailures != null) {
    if (allowedTypes.length == 1) {
      final expected = allowedTypes.single;
      if (expected == JsonType.int && data is num) {
        accumulatedFailures.add(
          ValidationError(
            ValidationErrorType.typeMismatch,
            path: currentPath,
            details: 'Value $data is a number, but is not an integer',
          ),
        );
      } else {
        accumulatedFailures.add(
          ValidationError.typeMismatch(
            path: currentPath,
            expectedType: _dartTypeFor(expected),
            actualValue: _preview(data),
          ),
        );
      }
    } else {
      accumulatedFailures.add(
        ValidationError(
          ValidationErrorType.typeMismatch,
          path: currentPath,
          details:
              'Value `${_preview(data)}` does not match any allowed type: '
              '${allowedTypes.map((t) => t.typeName).join(', ')}',
        ),
      );
    }
  }
  return false;
}

bool _matchesJsonType(
  Object? data,
  Map<String, Object?>? dataObject,
  JsonType type,
) => switch (type) {
  JsonType.object => dataObject != null,
  JsonType.list => data is List<Object?>,
  JsonType.string => data is String,
  JsonType.num => data is num && data.isFinite,
  JsonType.int => _isJsonInteger(data),
  JsonType.bool => data is bool,
  JsonType.nil => data == null,
};

Type _dartTypeFor(JsonType type) => switch (type) {
  JsonType.object => Map<String, Object?>,
  JsonType.list => List<Object?>,
  JsonType.string => String,
  JsonType.num => num,
  JsonType.int => int,
  JsonType.bool => bool,
  JsonType.nil => Null,
};

bool _validateStringKeywords(
  Map<String, Object?> schema,
  Object? data,
  List<String> currentPath,
  HashSet<ValidationError>? accumulatedFailures,
  _ValidationState state,
) {
  final minLen = _readNonNegativeInt(
    schema,
    Keys.minLength,
    currentPath,
    state,
  );
  final maxLen = _readNonNegativeInt(
    schema,
    Keys.maxLength,
    currentPath,
    state,
  );
  if (state.hasFatalError) return false;

  RegExp? compiledPattern;
  if (schema.containsKey(Keys.pattern)) {
    final rawPattern = schema[Keys.pattern];
    if (rawPattern is! String) {
      state.invalidSchema(
        currentPath,
        '"${Keys.pattern}" must be a string, got ${_preview(rawPattern)}',
      );
      return false;
    }
    compiledPattern = state.compilePattern(rawPattern);
    if (compiledPattern == null) {
      state.invalidSchema(
        currentPath,
        'Invalid regular expression in "${Keys.pattern}": $rawPattern',
      );
      return false;
    }
  }

  if (data is! String) return true;

  var isValid = true;
  if (minLen != null || maxLen != null) {
    final runeLength = data.runes.length;
    if (minLen != null && runeLength < minLen) {
      isValid = false;
      accumulatedFailures?.add(
        ValidationError(
          ValidationErrorType.minLengthNotMet,
          path: currentPath,
          details:
              'String "${_preview(data)}" is not at least $minLen characters '
              'long',
        ),
      );
    }
    if (maxLen != null && runeLength > maxLen) {
      isValid = false;
      accumulatedFailures?.add(
        ValidationError(
          ValidationErrorType.maxLengthExceeded,
          path: currentPath,
          details:
              'String "${_preview(data)}" is more than $maxLen characters long',
        ),
      );
    }
  }
  if (compiledPattern != null && !compiledPattern.hasMatch(data)) {
    isValid = false;
    accumulatedFailures?.add(
      ValidationError(
        ValidationErrorType.patternMismatch,
        path: currentPath,
        details:
            'String "${_preview(data)}" doesn\'t match the pattern '
            '"${compiledPattern.pattern}"',
      ),
    );
  }
  return isValid;
}

bool _validateNumericKeywords(
  Map<String, Object?> schema,
  Object? data,
  List<String> currentPath,
  HashSet<ValidationError>? accumulatedFailures,
  _ValidationState state,
) {
  final minimum = _readFiniteNum(schema, Keys.minimum, currentPath, state);
  final maximum = _readFiniteNum(schema, Keys.maximum, currentPath, state);
  final exclusiveMinimum = _readFiniteNum(
    schema,
    Keys.exclusiveMinimum,
    currentPath,
    state,
  );
  final exclusiveMaximum = _readFiniteNum(
    schema,
    Keys.exclusiveMaximum,
    currentPath,
    state,
  );
  final multipleOf = _readFiniteNum(
    schema,
    Keys.multipleOf,
    currentPath,
    state,
  );
  if (state.hasFatalError) return false;

  if (multipleOf != null && multipleOf <= 0) {
    state.invalidSchema(
      currentPath,
      '"${Keys.multipleOf}" must be strictly greater than 0, got $multipleOf',
    );
    return false;
  }

  if (data is! num) return true;

  var isValid = true;
  if (minimum != null && (data.isNaN || _compareNum(data, minimum) < 0)) {
    isValid = false;
    accumulatedFailures?.add(
      ValidationError(
        ValidationErrorType.minimumNotMet,
        path: currentPath,
        details: 'Value $data is less than the minimum of $minimum',
      ),
    );
  }
  if (maximum != null && (data.isNaN || _compareNum(data, maximum) > 0)) {
    isValid = false;
    accumulatedFailures?.add(
      ValidationError(
        ValidationErrorType.maximumExceeded,
        path: currentPath,
        details: 'Value $data is more than the maximum of $maximum',
      ),
    );
  }
  if (exclusiveMinimum != null &&
      (data.isNaN || _compareNum(data, exclusiveMinimum) <= 0)) {
    isValid = false;
    accumulatedFailures?.add(
      ValidationError(
        ValidationErrorType.exclusiveMinimumNotMet,
        path: currentPath,
        details: 'Value $data is not greater than $exclusiveMinimum',
      ),
    );
  }
  if (exclusiveMaximum != null &&
      (data.isNaN || _compareNum(data, exclusiveMaximum) >= 0)) {
    isValid = false;
    accumulatedFailures?.add(
      ValidationError(
        ValidationErrorType.exclusiveMaximumExceeded,
        path: currentPath,
        details: 'Value $data is not less than $exclusiveMaximum',
      ),
    );
  }
  if (multipleOf != null && !_isMultipleOf(data, multipleOf)) {
    isValid = false;
    accumulatedFailures?.add(
      ValidationError(
        ValidationErrorType.multipleOfInvalid,
        path: currentPath,
        details: 'Value $data is not a multiple of $multipleOf',
      ),
    );
  }
  return isValid;
}

bool _validateObjectKeywords(
  Map<String, Object?> schema,
  Map<String, Object?>? data,
  List<String> currentPath,
  HashSet<ValidationError>? accumulatedFailures,
  _ValidationState state, {
  required int depth,
  Set<String>? evaluatedProperties,
}) {
  final minProps = _readNonNegativeInt(
    schema,
    Keys.minProperties,
    currentPath,
    state,
  );
  final maxProps = _readNonNegativeInt(
    schema,
    Keys.maxProperties,
    currentPath,
    state,
  );
  if (state.hasFatalError) return false;

  Set<String>? requiredProps;
  if (schema.containsKey(Keys.required)) {
    final rawRequired = schema[Keys.required];
    if (rawRequired is! List<Object?>) {
      state.invalidSchema(
        currentPath,
        '"${Keys.required}" must be an array of strings, '
        'got ${_preview(rawRequired)}',
      );
      return false;
    }
    requiredProps = <String>{};
    for (final item in rawRequired) {
      if (item is! String) {
        state.invalidSchema(
          currentPath,
          '"${Keys.required}" must be an array of strings, '
          'got ${_preview(rawRequired)}',
        );
        return false;
      }
      if (!requiredProps.add(item)) {
        state.invalidSchema(
          currentPath,
          'Duplicate entry "$item" in "${Keys.required}"',
        );
        return false;
      }
    }
  }

  Map<String, Object?>? propertiesMap;
  if (schema.containsKey(Keys.properties)) {
    final rawProps = _asJsonObject(schema[Keys.properties]);
    if (rawProps == null) {
      state.invalidSchema(
        currentPath,
        '"${Keys.properties}" must be an object, '
        'got ${_preview(schema[Keys.properties])}',
      );
      return false;
    }
    for (final entry in rawProps.entries) {
      if (!_isRawSchema(entry.value)) {
        state.invalidSchema(
          [...currentPath, entry.key],
          'Schema for property "${entry.key}" must be a boolean or object, '
          'got ${_preview(entry.value)}',
        );
        return false;
      }
    }
    propertiesMap = rawProps;
  }

  List<(RegExp, Object?)>? compiledPatternProps;
  if (schema.containsKey(Keys.patternProperties)) {
    final rawPatternProps = _asJsonObject(schema[Keys.patternProperties]);
    if (rawPatternProps == null) {
      state.invalidSchema(
        currentPath,
        '"${Keys.patternProperties}" must be an object, '
        'got ${_preview(schema[Keys.patternProperties])}',
      );
      return false;
    }
    compiledPatternProps = [];
    for (final entry in rawPatternProps.entries) {
      final regex = state.compilePattern(entry.key);
      if (regex == null) {
        state.invalidSchema(
          currentPath,
          'Invalid regular expression in "${Keys.patternProperties}": '
          '${entry.key}',
        );
        return false;
      }
      if (!_isRawSchema(entry.value)) {
        state.invalidSchema(
          currentPath,
          'Schema for pattern "${entry.key}" must be a boolean or object, '
          'got ${_preview(entry.value)}',
        );
        return false;
      }
      compiledPatternProps.add((regex, entry.value));
    }
  }

  final rawPropertyNames = _readRawSchema(
    schema,
    Keys.propertyNames,
    currentPath,
    state,
  );
  final rawAdditionalProperties = _readRawSchema(
    schema,
    Keys.additionalProperties,
    currentPath,
    state,
  );
  if (state.hasFatalError) return false;

  if (data == null) return true;

  var isValid = true;
  final evaluatedKeys =
      evaluatedProperties ??
      (rawAdditionalProperties != null ? <String>{} : null);

  if (minProps != null && data.length < minProps) {
    isValid = false;
    accumulatedFailures?.add(
      ValidationError(
        ValidationErrorType.minPropertiesNotMet,
        path: currentPath,
        details:
            'There should be at least $minProps properties. '
            'Only ${data.length} were found',
      ),
    );
  }

  if (maxProps != null && data.length > maxProps) {
    isValid = false;
    accumulatedFailures?.add(
      ValidationError(
        ValidationErrorType.maxPropertiesExceeded,
        path: currentPath,
        details:
            'Exceeded ${Keys.maxProperties} limit of $maxProps '
            '(${data.length})',
      ),
    );
  }

  if (requiredProps != null) {
    for (final reqProp in requiredProps) {
      if (!data.containsKey(reqProp)) {
        isValid = false;
        accumulatedFailures?.add(
          ValidationError(
            ValidationErrorType.requiredPropertyMissing,
            path: currentPath,
            details: 'Required property "$reqProp" is missing',
          ),
        );
      }
    }
  }

  if (propertiesMap != null) {
    for (final entry in propertiesMap.entries) {
      if (!data.containsKey(entry.key)) continue;
      evaluatedKeys?.add(entry.key);
      currentPath.add(entry.key);
      isValid =
          _validateValue(
            entry.value,
            data[entry.key],
            currentPath,
            accumulatedFailures,
            state,
            depth: depth + 1,
          ) &&
          isValid;
      currentPath.removeLast();
      if (state.hasFatalError) return false;
    }
  }

  if (compiledPatternProps != null) {
    for (final (pattern, subSchema) in compiledPatternProps) {
      for (final MapEntry(:key, :value) in data.entries) {
        if (!pattern.hasMatch(key)) continue;
        evaluatedKeys?.add(key);
        currentPath.add(key);
        isValid =
            _validateValue(
              subSchema,
              value,
              currentPath,
              accumulatedFailures,
              state,
              depth: depth + 1,
            ) &&
            isValid;
        currentPath.removeLast();
        if (state.hasFatalError) return false;
      }
    }
  }

  if (rawPropertyNames != null) {
    for (final key in data.keys) {
      currentPath.add(key);
      isValid =
          _validateValue(
            rawPropertyNames,
            key,
            currentPath,
            accumulatedFailures,
            state,
            depth: depth + 1,
          ) &&
          isValid;
      currentPath.removeLast();
      if (state.hasFatalError) return false;
    }
  }

  if (rawAdditionalProperties != null && evaluatedKeys != null) {
    isValid =
        _validateRemainingProperties(
          rawAdditionalProperties,
          data,
          evaluatedKeys,
          currentPath,
          accumulatedFailures,
          state,
          depth: depth + 1,
          disallowedError: ValidationErrorType.additionalPropertyNotAllowed,
          label: 'Additional',
        ) &&
        isValid;
    if (state.hasFatalError) return false;
  }

  return isValid;
}

bool _validateRemainingProperties(
  Object rawSchema,
  Map<String, Object?> data,
  Set<String> evaluatedKeys,
  List<String> currentPath,
  HashSet<ValidationError>? accumulatedFailures,
  _ValidationState state, {
  required int depth,
  required ValidationErrorType disallowedError,
  required String label,
}) {
  if (rawSchema == true) {
    evaluatedKeys.addAll(data.keys);
    return true;
  }
  var isValid = true;
  for (final MapEntry(:key, :value) in data.entries) {
    if (!evaluatedKeys.add(key)) continue;
    currentPath.add(key);
    if (rawSchema == false) {
      isValid = false;
      accumulatedFailures?.add(
        ValidationError(
          disallowedError,
          path: currentPath,
          details: '$label property "$key" is not allowed',
        ),
      );
    } else {
      isValid =
          _validateValue(
            rawSchema,
            value,
            currentPath,
            accumulatedFailures,
            state,
            depth: depth,
          ) &&
          isValid;
    }
    currentPath.removeLast();
    if (state.hasFatalError) return false;
  }
  return isValid;
}

bool _validateListKeywords(
  Map<String, Object?> schema,
  List<Object?>? data,
  List<String> currentPath,
  HashSet<ValidationError>? accumulatedFailures,
  _ValidationState state, {
  required int depth,
  Set<int>? evaluatedItems,
}) {
  final minItems = _readNonNegativeInt(
    schema,
    Keys.minItems,
    currentPath,
    state,
  );
  final maxItems = _readNonNegativeInt(
    schema,
    Keys.maxItems,
    currentPath,
    state,
  );
  if (state.hasFatalError) return false;

  bool? uniqueItems;
  if (schema.containsKey(Keys.uniqueItems)) {
    final rawUnique = schema[Keys.uniqueItems];
    if (rawUnique is! bool) {
      state.invalidSchema(
        currentPath,
        '"${Keys.uniqueItems}" must be a boolean, got ${_preview(rawUnique)}',
      );
      return false;
    }
    uniqueItems = rawUnique;
  }

  final prefixItemsList = _readNonEmptyList(
    schema,
    Keys.prefixItems,
    currentPath,
    state,
  );
  if (state.hasFatalError) return false;
  if (prefixItemsList != null) {
    for (var i = 0; i < prefixItemsList.length; i++) {
      if (!_isRawSchema(prefixItemsList[i])) {
        state.invalidSchema(
          [...currentPath, i.toString()],
          'Schema in "${Keys.prefixItems}" at index $i must be a boolean or '
          'object, got ${_preview(prefixItemsList[i])}',
        );
        return false;
      }
    }
  }

  final rawItems = _readRawSchema(schema, Keys.items, currentPath, state);
  if (state.hasFatalError) return false;

  if (data == null) return true;

  var isValid = true;

  if (minItems != null && data.length < minItems) {
    isValid = false;
    accumulatedFailures?.add(
      ValidationError(
        ValidationErrorType.minItemsNotMet,
        path: currentPath,
        details:
            'List has ${data.length} items, but must have at least $minItems',
      ),
    );
  }

  if (maxItems != null && data.length > maxItems) {
    isValid = false;
    accumulatedFailures?.add(
      ValidationError(
        ValidationErrorType.maxItemsExceeded,
        path: currentPath,
        details:
            'List has ${data.length} items, but must have at most $maxItems',
      ),
    );
  }

  if (uniqueItems == true && data.length > 1) {
    bool itemEquals(Object? a, Object? b) =>
        _jsonEquals(a, b, state, currentPath, depth);
    int itemHash(Object? value) => _jsonHash(value, state, currentPath, depth);

    final seenItems = LinkedHashSet<Object?>(
      equals: itemEquals,
      hashCode: itemHash,
    );
    LinkedHashSet<Object?>? duplicates;
    for (final item in data) {
      final added = seenItems.add(item);
      if (state.hasFatalError) return false;
      if (!added) {
        if (accumulatedFailures == null) {
          isValid = false;
          break;
        }
        (duplicates ??= LinkedHashSet<Object?>(
              equals: itemEquals,
              hashCode: itemHash,
            ))
            .add(item);
        if (state.hasFatalError) return false;
      }
    }
    if (duplicates != null && duplicates.isNotEmpty) {
      isValid = false;
      accumulatedFailures?.add(
        ValidationError(
          ValidationErrorType.uniqueItemsViolated,
          path: currentPath,
          details: 'List contains duplicate items: ${_previewList(duplicates)}',
        ),
      );
    }
  }

  if (prefixItemsList != null) {
    for (var i = 0; i < prefixItemsList.length && i < data.length; i++) {
      evaluatedItems?.add(i);
      currentPath.add(i.toString());
      isValid =
          _validateValue(
            prefixItemsList[i],
            data[i],
            currentPath,
            accumulatedFailures,
            state,
            depth: depth + 1,
          ) &&
          isValid;
      currentPath.removeLast();
      if (state.hasFatalError) return false;
    }
  }

  if (rawItems != null) {
    final startIndex = prefixItemsList?.length ?? 0;
    for (var i = startIndex; i < data.length; i++) {
      evaluatedItems?.add(i);
      currentPath.add(i.toString());
      isValid =
          _validateValue(
            rawItems,
            data[i],
            currentPath,
            accumulatedFailures,
            state,
            depth: depth + 1,
          ) &&
          isValid;
      currentPath.removeLast();
      if (state.hasFatalError) return false;
    }
  }

  return isValid;
}

bool _isRawSchema(Object? value) =>
    value is bool || _asJsonObject(value) != null;

Object? _readRawSchema(
  Map<String, Object?> schema,
  String key,
  List<String> currentPath,
  _ValidationState state,
) {
  if (!schema.containsKey(key)) return null;
  final value = schema[key];
  if (_isRawSchema(value)) return value;
  state.invalidSchema(
    currentPath,
    '"$key" must be a schema, got ${_preview(value)}',
  );
  return null;
}

List<Object?>? _readNonEmptyList(
  Map<String, Object?> schema,
  String key,
  List<String> currentPath,
  _ValidationState state,
) {
  if (!schema.containsKey(key)) return null;
  final value = schema[key];
  if (value is List<Object?> && value.isNotEmpty) return value;
  state.invalidSchema(
    currentPath,
    '"$key" must be a non-empty array, got ${_preview(value)}',
  );
  return null;
}

bool _isJsonInteger(Object? value) =>
    value is num &&
    value.isFinite &&
    (value is int || value.truncateToDouble() == value);

num? _readNonNegativeInt(
  Map<String, Object?> schema,
  String key,
  List<String> currentPath,
  _ValidationState state,
) {
  if (!schema.containsKey(key)) return null;
  final value = schema[key];
  if (value is num && _isJsonInteger(value) && value >= 0) {
    return value;
  }
  state.invalidSchema(
    currentPath,
    '"$key" must be a non-negative integer, got ${_preview(value)}',
  );
  return null;
}

num? _readFiniteNum(
  Map<String, Object?> schema,
  String key,
  List<String> currentPath,
  _ValidationState state,
) {
  if (!schema.containsKey(key)) return null;
  final value = schema[key];
  if (value is num && value.isFinite) return value;
  state.invalidSchema(
    currentPath,
    '"$key" must be a finite number, got ${_preview(value)}',
  );
  return null;
}

/// Compares non-NaN numbers with `-0.0 == 0.0`, avoiding `int`-to-`double`
/// precision loss.
int _compareNum(num a, num b) {
  if (a == 0 && b == 0) return 0;
  return a.compareTo(b);
}

/// Depth-bounded structural JSON equality per JSON Schema 2020-12 Core §4.2.2.
bool _jsonEquals(
  Object? a,
  Object? b,
  _ValidationState state,
  List<String> currentPath,
  int depth,
) {
  if (state.hasFatalError) return false;
  if (!state.checkDepth(depth, currentPath)) return false;

  if (identical(a, b)) {
    return a is! double || !a.isNaN;
  }
  if (a is num && b is num) {
    if (a.isNaN || b.isNaN) return false;
    return _compareNum(a, b) == 0;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_jsonEquals(a[i], b[i], state, currentPath, depth + 1)) {
        return false;
      }
    }
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key) ||
          !_jsonEquals(
            entry.value,
            b[entry.key],
            state,
            currentPath,
            depth + 1,
          )) {
        return false;
      }
    }
    return true;
  }
  return a == b;
}

/// Depth-bounded structural JSON hash consistent with [_jsonEquals].
int _jsonHash(
  Object? value,
  _ValidationState state,
  List<String> currentPath,
  int depth,
) {
  if (state.hasFatalError) return 0;
  if (!state.checkDepth(depth, currentPath)) return 0;

  if (value is num) {
    if (value == 0) return 0.hashCode;
    return value.hashCode;
  }
  if (value is List) {
    var hash = 0;
    for (final item in value) {
      hash = Object.hash(hash, _jsonHash(item, state, currentPath, depth + 1));
      if (state.hasFatalError) return 0;
    }
    return Object.hash(hash, value.length);
  }
  if (value is Map) {
    var hash = 0;
    for (final entry in value.entries) {
      final entryHash = Object.hash(
        entry.key,
        _jsonHash(entry.value, state, currentPath, depth + 1),
      );
      if (state.hasFatalError) return 0;
      hash = (hash + entryHash) & 0x3fffffff;
    }
    return Object.hash(hash, value.length);
  }
  return value.hashCode;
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
  if (!value.isFinite || !factor.isFinite || factor <= 0) return false;
  if (value == 0) return true;
  final (valueDigits, valueScale) = _decimalParts(value);
  final (factorDigits, factorScale) = _decimalParts(factor);
  final shift = BigInt.from(10).pow((valueScale - factorScale).abs());
  return valueScale >= factorScale
      ? valueDigits % (factorDigits * shift) == BigInt.zero
      : valueDigits * shift % factorDigits == BigInt.zero;
}

(BigInt, int) _decimalParts(num number) {
  final [mantissa, ...exponent] = number.toString().toLowerCase().split('e');
  final [whole, ...fraction] = mantissa.split('.');
  final decimals = fraction.join();
  return (
    BigInt.parse(whole + decimals),
    decimals.length - int.parse(exponent.firstOrNull ?? '0'),
  );
}

const _maxPreviewLength = 120;

/// Formats [value] for error messages, capping output length to avoid
/// stringifying huge payloads.
String _preview(Object? value) {
  if (value is String) {
    return value.length <= _maxPreviewLength
        ? value
        : '${value.substring(0, _maxPreviewLength)}...';
  }
  if (value is List || value is Map) {
    final out = StringBuffer();
    _writePreview(value, out, 0);
    return out.toString();
  }
  final text = value.toString();
  return text.length <= _maxPreviewLength
      ? text
      : '${text.substring(0, _maxPreviewLength)}...';
}

String _previewList(Iterable<Object?> values) {
  final out = StringBuffer();
  var first = true;
  for (final value in values) {
    if (!first) out.write(', ');
    first = false;
    if (out.length >= _maxPreviewLength) {
      out.write('...');
      break;
    }
    out.write(_preview(value));
  }
  return out.toString();
}

void _writePreview(Object? value, StringBuffer out, int depth) {
  if (out.length >= _maxPreviewLength) {
    out.write('...');
    return;
  }
  if (depth > 8) {
    out.write('...');
    return;
  }
  if (value is List) {
    out.write('[');
    for (var i = 0; i < value.length; i++) {
      if (i > 0) out.write(', ');
      if (out.length >= _maxPreviewLength) {
        out.write('...');
        break;
      }
      _writePreview(value[i], out, depth + 1);
    }
    out.write(']');
  } else if (value is Map) {
    out.write('{');
    var first = true;
    for (final entry in value.entries) {
      if (!first) out.write(', ');
      first = false;
      if (out.length >= _maxPreviewLength) {
        out.write('...');
        break;
      }
      _writePreview(entry.key, out, depth + 1);
      out.write(': ');
      _writePreview(entry.value, out, depth + 1);
    }
    out.write('}');
  } else {
    final text = value.toString();
    final remaining = _maxPreviewLength - out.length;
    if (text.length <= remaining) {
      out.write(text);
    } else {
      out.write(text.substring(0, remaining));
      out.write('...');
    }
  }
}
