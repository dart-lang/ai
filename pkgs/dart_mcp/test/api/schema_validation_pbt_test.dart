// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:dart_mcp/server.dart';
import 'package:kiri_check/kiri_check.dart';
import 'package:test/test.dart';

/// Generates bounded-depth JSON values.
Arbitrary<Object?> _anyJson({int maxDepth = 2}) {
  final smallKey = constantFrom(['a', 'b', 'c', 'x-1', '']);
  final primitives = oneOf([
    null_(),
    boolean(),
    integer(min: -10, max: 10),
    constantFrom([0.0, -0.0, 0.1, 0.25, 0.5, 1.0, 1.5, -2.5]),
    constantFrom(['', 'a', 'ab', '😀', 'a😀', 'e\u0301', 'x-1']),
    string(minLength: 0, maxLength: 6),
  ]);

  return recursive<Object?>(
    () => primitives,
    (child) =>
        () =>
            frequency([
              (4, primitives),
              (3, list(child(), minLength: 0, maxLength: 3)),
              (3, map(smallKey, child(), minLength: 0, maxLength: 3)),
            ]).cast<Object?>(),
    maxDepth: maxDepth,
  );
}

/// Generates edge-case Dart values, including non-finite and large doubles.
Arbitrary<Object?> _hostileData() {
  final scalars = oneOf([
    null_(),
    boolean(),
    integer(min: -1000000, max: 1000000),
    float(nan: true, infinity: true),
    constant(-0.0),
    constant(1e20),
    constant(-1e20),
    constant(double.nan),
    constant(double.infinity),
    constant(double.negativeInfinity),
    string(minLength: 0, maxLength: 10),
  ]);
  return frequency([
    (5, scalars),
    (2, list(scalars, minLength: 0, maxLength: 4)),
    (
      3,
      map(
        string(minLength: 0, maxLength: 4),
        scalars,
        minLength: 0,
        maxLength: 4,
      ),
    ),
  ]);
}

Arbitrary<Schema> _leafSchema() {
  final strSchema = combine3(
    oneOf([null_(), integer(min: 0, max: 4)]),
    oneOf([null_(), integer(min: 0, max: 6)]),
    oneOf([null_(), constant(r'^[a-z]*$'), constant(r'^x-')]),
  ).map(
    (t) => Schema.string(
      minLength: t.$1 as int?,
      maxLength: t.$2 as int?,
      pattern: t.$3 as String?,
    ),
  );

  final numSchema = combine4(
    oneOf([null_(), integer(min: -5, max: 5)]),
    oneOf([null_(), integer(min: -5, max: 5)]),
    oneOf([null_(), integer(min: -5, max: 5)]),
    oneOf([
      null_(),
      constantFrom<num>([0.1, 0.5, 1, 2]),
    ]),
  ).map(
    (t) => Schema.num(
      minimum: t.$1 as num?,
      maximum: t.$2 as num?,
      exclusiveMinimum: t.$3 as num?,
      multipleOf: t.$4 as num?,
    ),
  );

  final intSchema = combine4(
    oneOf([null_(), integer(min: -5, max: 5)]),
    oneOf([null_(), integer(min: -5, max: 5)]),
    oneOf([null_(), integer(min: -5, max: 5)]),
    oneOf([
      null_(),
      constantFrom<num>([0.1, 0.5, 1, 2, 3]),
    ]),
  ).map(
    (t) => Schema.int(
      minimum: t.$1 as num?,
      maximum: t.$2 as num?,
      exclusiveMinimum: t.$3 as num?,
      multipleOf: t.$4 as num?,
    ),
  );

  final constSchema = oneOf([
    null_(),
    boolean(),
    integer(min: -2, max: 2),
    constantFrom(['a', '', '😀']),
    constant(<Object?>[1, 2]),
    constant(<String, Object?>{'a': 1}),
  ]).map((v) => ConstSchema(constValue: v));

  return oneOf([
    constant<Schema>(Schema.bool()),
    constant<Schema>(Schema.nil()),
    strSchema,
    numSchema,
    intSchema,
    constSchema,
  ]).cast<Schema>();
}

Arbitrary<Schema> _compositeSchema({
  int maxDepth = 2,
  bool includeNot = false,
}) {
  final propKey = constantFrom(['a', 'b', 'c']);
  return recursive<Schema>(
    _leafSchema,
    (child) => () {
      final objSchema = combine6(
        map(propKey, child(), minLength: 0, maxLength: 2),
        list(propKey, minLength: 0, maxLength: 2, unique: true),
        oneOf([null_(), boolean(), child()]),
        oneOf([null_(), boolean()]),
        oneOf([null_(), integer(min: 0, max: 3)]),
        oneOf([null_(), integer(min: 0, max: 3)]),
      ).map(
        (t) => ObjectSchema(
          properties: t.$1,
          required: t.$2.isEmpty ? null : t.$2,
          additionalProperties: t.$3,
          unevaluatedProperties: t.$4 as bool?,
          minProperties: t.$5 as int?,
          maxProperties: t.$6 as int?,
        ),
      );

      final listSchema = combine5(
        oneOf([null_(), child()]),
        oneOf([null_(), list(child(), minLength: 1, maxLength: 2)]),
        oneOf([null_(), boolean()]),
        oneOf([null_(), integer(min: 0, max: 3)]),
        oneOf([null_(), boolean()]),
      ).map(
        (t) => ListSchema(
          items: t.$1 as Schema?,
          prefixItems: t.$2 as List<Schema>?,
          unevaluatedItems: t.$3 as bool?,
          minItems: t.$4 as int?,
          uniqueItems: t.$5 as bool?,
        ),
      );

      final allOfSchema = list(
        child(),
        minLength: 1,
        maxLength: 2,
      ).map((subs) => Schema.combined(allOf: subs));
      final anyOfSchema = list(
        child(),
        minLength: 1,
        maxLength: 2,
      ).map((subs) => Schema.combined(anyOf: subs));
      final oneOfSchema = list(
        child(),
        minLength: 1,
        maxLength: 2,
      ).map((subs) => Schema.combined(oneOf: subs));

      return frequency([
        (3, _leafSchema()),
        (3, objSchema),
        (2, listSchema),
        (2, allOfSchema),
        (2, anyOfSchema),
        (2, oneOfSchema),
        if (includeNot)
          (
            1,
            list(
              child(),
              minLength: 1,
              maxLength: 2,
            ).map((subs) => Schema.combined(not: subs)),
          ),
      ]).cast<Schema>();
    },
    maxDepth: maxDepth,
  );
}

Arbitrary<ObjectSchema> _simpleObjectSchema({
  bool allowUnevaluatedProperties = false,
}) {
  final propKey = constantFrom(['a', 'b', 'c']);
  final propVal =
      oneOf([
        constant<Schema>(Schema.int()),
        constant<Schema>(Schema.string()),
      ]).cast<Schema>();
  return combine4(
    map(propKey, propVal, minLength: 0, maxLength: 2),
    list(propKey, minLength: 0, maxLength: 2, unique: true),
    oneOf([null_(), boolean()]),
    allowUnevaluatedProperties ? oneOf([null_(), boolean()]) : constant(null),
  ).map(
    (t) => ObjectSchema(
      properties: t.$1,
      required: t.$2.isEmpty ? null : t.$2,
      additionalProperties: t.$3,
      unevaluatedProperties: t.$4 as bool?,
    ),
  );
}

Arbitrary<ListSchema> _simpleListSchema({bool allowUnevaluatedItems = false}) {
  final itemVal =
      oneOf([
        constant<Schema>(Schema.int()),
        constant<Schema>(Schema.string()),
      ]).cast<Schema>();
  return combine4(
    oneOf([null_(), itemVal]),
    oneOf([null_(), list(itemVal, minLength: 1, maxLength: 2)]),
    oneOf([null_(), integer(min: 0, max: 3)]),
    allowUnevaluatedItems ? oneOf([null_(), boolean()]) : constant(null),
  ).map(
    (t) => ListSchema(
      items: t.$1 as Schema?,
      prefixItems: t.$2 as List<Schema>?,
      minItems: t.$3 as int?,
      unevaluatedItems: t.$4 as bool?,
    ),
  );
}

/// Returns the keys directly evaluated by a combinator-free [ObjectSchema].
Set<String> _directEvaluatedProperties(
  ObjectSchema schema,
  Map<String, Object?> data,
) {
  final evaluated = <String>{};
  final props = schema.properties;
  if (props != null) {
    for (final key in props.keys) {
      if (data.containsKey(key)) evaluated.add(key);
    }
  }
  if (schema.additionalProperties != null ||
      schema.unevaluatedProperties == true) {
    evaluated.addAll(data.keys);
  }
  return evaluated;
}

/// Returns the indices directly evaluated by a combinator-free [ListSchema].
Set<int> _directEvaluatedItems(ListSchema schema, List<Object?> data) {
  final evaluated = <int>{};
  final prefixLen = schema.prefixItems?.length ?? 0;
  for (var i = 0; i < prefixLen && i < data.length; i++) {
    evaluated.add(i);
  }
  if (schema.items != null || schema.unevaluatedItems == true) {
    for (var i = 0; i < data.length; i++) {
      evaluated.add(i);
    }
  }
  return evaluated;
}

Map<String, Object?> _cloneMap(Schema schema) =>
    Map<String, Object?>.from(schema as Map<String, Object?>);

bool _isValid(Schema schema, Object? data) => schema.validate(data).isEmpty;

void main() {
  KiriCheck.verbosity = Verbosity.quiet;

  group('Schema.validate combinator laws', () {
    property('allOf matches A && B', () {
      forAll(
        combine3(
          _compositeSchema(maxDepth: 1, includeNot: true),
          _compositeSchema(maxDepth: 1, includeNot: true),
          _anyJson(),
        ),
        (t) {
          final (a, b, data) = t;
          final combined = Schema.combined(allOf: [a, b]);
          expect(
            _isValid(combined, data),
            equals(_isValid(a, data) && _isValid(b, data)),
            reason:
                'A=${jsonEncode(a)}, B=${jsonEncode(b)}, '
                'data=${jsonEncode(data)}',
          );
        },
        maxExamples: 200,
        seed: 101,
      );
    });

    property('anyOf matches A || B', () {
      forAll(
        combine3(
          _compositeSchema(maxDepth: 1, includeNot: true),
          _compositeSchema(maxDepth: 1, includeNot: true),
          _anyJson(),
        ),
        (t) {
          final (a, b, data) = t;
          final combined = Schema.combined(anyOf: [a, b]);
          expect(
            _isValid(combined, data),
            equals(_isValid(a, data) || _isValid(b, data)),
            reason:
                'A=${jsonEncode(a)}, B=${jsonEncode(b)}, '
                'data=${jsonEncode(data)}',
          );
        },
        maxExamples: 200,
        seed: 102,
      );
    });

    property('oneOf matches A != B', () {
      forAll(
        combine3(
          _compositeSchema(maxDepth: 1, includeNot: true),
          _compositeSchema(maxDepth: 1, includeNot: true),
          _anyJson(),
        ),
        (t) {
          final (a, b, data) = t;
          final combined = Schema.combined(oneOf: [a, b]);
          expect(
            _isValid(combined, data),
            equals(_isValid(a, data) != _isValid(b, data)),
            reason:
                'A=${jsonEncode(a)}, B=${jsonEncode(b)}, '
                'data=${jsonEncode(data)}',
          );
        },
        maxExamples: 200,
        seed: 103,
      );
    });

    property('not(not(A)) matches A', () {
      forAll(
        combine2(_compositeSchema(maxDepth: 1, includeNot: true), _anyJson()),
        (t) {
          final (a, data) = t;
          final doubleNot = Schema.combined(
            not: [
              Schema.combined(not: [a]),
            ],
          );
          expect(
            _isValid(doubleNot, data),
            equals(_isValid(a, data)),
            reason: 'A=${jsonEncode(a)}, data=${jsonEncode(data)}',
          );
        },
        maxExamples: 200,
        seed: 104,
      );
    });

    property('not(anyOf(A, B)) matches allOf(not(A), not(B))', () {
      forAll(
        combine3(
          _compositeSchema(maxDepth: 1),
          _compositeSchema(maxDepth: 1),
          _anyJson(),
        ),
        (t) {
          final (a, b, data) = t;
          final lhs = Schema.combined(
            not: [
              Schema.combined(anyOf: [a, b]),
            ],
          );
          final rhs = Schema.combined(
            allOf: [
              Schema.combined(not: [a]),
              Schema.combined(not: [b]),
            ],
          );
          expect(
            _isValid(lhs, data),
            equals(_isValid(rhs, data)),
            reason:
                'A=${jsonEncode(a)}, B=${jsonEncode(b)}, '
                'data=${jsonEncode(data)}',
          );
        },
        maxExamples: 200,
        seed: 105,
      );
    });

    property(
      'sibling object keywords and combinators validate independently',
      () {
        final objData = map(
          constantFrom(['a', 'b', 'c']),
          oneOf([
            integer(min: 0, max: 2),
            constantFrom(['a', 'b']),
          ]),
          minLength: 0,
          maxLength: 3,
        );
        forAll(
          combine5(
            _simpleObjectSchema(),
            _simpleObjectSchema(),
            _simpleObjectSchema(),
            constantFrom(['allOf', 'anyOf', 'oneOf', 'not']),
            objData,
          ),
          (t) {
            final (base, subA, subB, kind, data) = t;
            final combined = Schema.fromMap({
              ..._cloneMap(base),
              kind: [subA, subB],
            });
            final baseOk = _isValid(base, data);
            final aOk = _isValid(subA, data);
            final bOk = _isValid(subB, data);
            final combinatorOk = switch (kind) {
              'allOf' => aOk && bOk,
              'anyOf' => aOk || bOk,
              'oneOf' => aOk != bOk,
              'not' => !aOk && !bOk,
              _ => throw StateError('Unexpected combinator: $kind'),
            };
            expect(
              _isValid(combined, data),
              equals(baseOk && combinatorOk),
              reason:
                  'schema=${jsonEncode(combined)}, data=${jsonEncode(data)}',
            );
          },
          maxExamples: 250,
          seed: 106,
        );
      },
    );
  });

  group('Schema.validate unevaluated annotations', () {
    property(
      'unevaluatedProperties collects annotations across combinators',
      () {
        final objData = map(
          constantFrom(['a', 'b', 'c']),
          oneOf([
            integer(min: 0, max: 2),
            constantFrom(['a', 'b']),
          ]),
          minLength: 0,
          maxLength: 3,
        );
        forAll(
          combine5(
            _simpleObjectSchema(),
            _simpleObjectSchema(allowUnevaluatedProperties: true),
            _simpleObjectSchema(allowUnevaluatedProperties: true),
            constantFrom(['allOf', 'anyOf', 'oneOf', 'not']),
            objData,
          ),
          (t) {
            final (base, subA, subB, kind, data) = t;
            final combined = Schema.fromMap({
              ..._cloneMap(base),
              'unevaluatedProperties': false,
              kind: [subA, subB],
            });

            final baseOk = _isValid(base, data);
            final aOk = _isValid(subA, data);
            final bOk = _isValid(subB, data);
            final combinatorOk = switch (kind) {
              'allOf' => aOk && bOk,
              'anyOf' => aOk || bOk,
              'oneOf' => aOk != bOk,
              'not' => !aOk && !bOk,
              _ => throw StateError('Unexpected combinator: $kind'),
            };

            final evaluated = _directEvaluatedProperties(base, data);
            switch (kind) {
              case 'allOf':
              case 'anyOf':
                if (aOk) {
                  evaluated.addAll(_directEvaluatedProperties(subA, data));
                }
                if (bOk) {
                  evaluated.addAll(_directEvaluatedProperties(subB, data));
                }
              case 'oneOf':
                if (aOk != bOk) {
                  evaluated.addAll(
                    _directEvaluatedProperties(aOk ? subA : subB, data),
                  );
                }
              case 'not':
                // `not` sub-schemas never contribute annotations.
                break;
            }

            final expectedValid =
                baseOk && combinatorOk && data.keys.every(evaluated.contains);
            expect(
              _isValid(combined, data),
              equals(expectedValid),
              reason:
                  'schema=${jsonEncode(combined)}, data=${jsonEncode(data)}, '
                  'expectedValid=$expectedValid',
            );
          },
          maxExamples: 250,
          seed: 201,
        );
      },
    );

    property('unevaluatedItems collects annotations across combinators', () {
      final listData = list(
        oneOf([
          integer(min: 0, max: 2),
          constantFrom(['a', 'b']),
        ]),
        minLength: 0,
        maxLength: 3,
      );
      forAll(
        combine5(
          _simpleListSchema(),
          _simpleListSchema(allowUnevaluatedItems: true),
          _simpleListSchema(allowUnevaluatedItems: true),
          constantFrom(['allOf', 'anyOf', 'oneOf', 'not']),
          listData,
        ),
        (t) {
          final (base, subA, subB, kind, data) = t;
          final combined = Schema.fromMap({
            ..._cloneMap(base),
            'unevaluatedItems': false,
            kind: [subA, subB],
          });

          final baseOk = _isValid(base, data);
          final aOk = _isValid(subA, data);
          final bOk = _isValid(subB, data);
          final combinatorOk = switch (kind) {
            'allOf' => aOk && bOk,
            'anyOf' => aOk || bOk,
            'oneOf' => aOk != bOk,
            'not' => !aOk && !bOk,
            _ => throw StateError('Unexpected combinator: $kind'),
          };

          final evaluated = _directEvaluatedItems(base, data);
          switch (kind) {
            case 'allOf':
            case 'anyOf':
              if (aOk) evaluated.addAll(_directEvaluatedItems(subA, data));
              if (bOk) evaluated.addAll(_directEvaluatedItems(subB, data));
            case 'oneOf':
              if (aOk != bOk) {
                evaluated.addAll(
                  _directEvaluatedItems(aOk ? subA : subB, data),
                );
              }
            case 'not':
              // `not` sub-schemas never contribute annotations.
              break;
          }

          final allEvaluated = [
            for (var i = 0; i < data.length; i++) i,
          ].every(evaluated.contains);
          final expectedValid = baseOk && combinatorOk && allEvaluated;
          expect(
            _isValid(combined, data),
            equals(expectedValid),
            reason:
                'schema=${jsonEncode(combined)}, data=${jsonEncode(data)}, '
                'expectedValid=$expectedValid',
          );
        },
        maxExamples: 250,
        seed: 202,
      );
    });
  });

  group('Schema.validate leaf invariants', () {
    property('ConstSchema uses structural equality', () {
      forAll(
        combine2(_anyJson(maxDepth: 2), _anyJson(maxDepth: 2)),
        (t) {
          final (constVal, data) = t;
          final freshData = jsonDecode(jsonEncode(data));
          final schema = ConstSchema(constValue: constVal);
          expect(
            _isValid(schema, freshData),
            equals(const DeepCollectionEquality().equals(constVal, freshData)),
            reason:
                'const=${jsonEncode(constVal)}, data=${jsonEncode(freshData)}',
          );
          // A JSON round-trip of `constVal` always matches.
          expect(
            _isValid(schema, jsonDecode(jsonEncode(constVal))),
            isTrue,
            reason: 'const=${jsonEncode(constVal)} should match itself',
          );
        },
        maxExamples: 200,
        seed: 301,
      );
    });

    property('StringSchema minLength/maxLength count Unicode code points', () {
      final unicodeStr =
          oneOf([
            constantFrom(['', 'a', '😀', '😀😀', 'a😀b', 'e\u0301', '𑚭𑧖']),
            string(minLength: 0, maxLength: 6),
          ]).cast<String>();
      forAll(
        combine3(
          oneOf([null_(), integer(min: 0, max: 5)]),
          oneOf([null_(), integer(min: 0, max: 5)]),
          unicodeStr,
        ),
        (t) {
          final (minLen, maxLen, value) = t;
          final min = minLen as int?;
          final max = maxLen as int?;
          final schema = Schema.string(minLength: min, maxLength: max);
          final runeCount = value.runes.length;
          final expected =
              (min == null || runeCount >= min) &&
              (max == null || runeCount <= max);
          expect(
            _isValid(schema, value),
            equals(expected),
            reason: 'min=$min, max=$max, value=$value (runes=$runeCount)',
          );
        },
        maxExamples: 200,
        seed: 302,
      );
    });

    property('ListSchema(uniqueItems: true) uses structural equality', () {
      final item = oneOf([
        integer(min: 0, max: 2),
        constantFrom<Object?>([
          'a',
          'b',
          1.0,
          <Object?>[1, 2],
          <String, Object?>{'a': 1, 'b': 2},
          <String, Object?>{'b': 2, 'a': 1},
        ]),
      ]);
      forAll(
        list(item, minLength: 0, maxLength: 4),
        (xs) {
          final cloned = jsonDecode(jsonEncode(xs)) as List<Object?>;
          const eq = DeepCollectionEquality();
          var hasDup = false;
          for (var i = 0; i < cloned.length && !hasDup; i++) {
            for (var j = i + 1; j < cloned.length; j++) {
              if (eq.equals(cloned[i], cloned[j])) {
                hasDup = true;
                break;
              }
            }
          }
          expect(
            _isValid(ListSchema(uniqueItems: true), cloned),
            equals(!hasDup),
            reason: 'list=${jsonEncode(cloned)}, hasDup=$hasDup',
          );
        },
        maxExamples: 200,
        seed: 303,
      );
    });

    property('IntegerSchema matches NumberSchema on integers', () {
      forAll(
        combine5(
          oneOf([
            null_(),
            constantFrom<num>([-3.5, -2, 0, 0.5, 3]),
          ]),
          oneOf([
            null_(),
            constantFrom<num>([-2.5, 0, 1.5, 3, 5]),
          ]),
          oneOf([
            null_(),
            constantFrom<num>([-3, -0.5, 0, 2]),
          ]),
          oneOf([
            null_(),
            constantFrom<num>([0.1, 0.5, 1, 2, 3]),
          ]),
          integer(min: -5, max: 5),
        ),
        (t) {
          final (min, max, exMin, mult, value) = t;
          final intSchema = IntegerSchema(
            minimum: min as num?,
            maximum: max as num?,
            exclusiveMinimum: exMin as num?,
            multipleOf: mult as num?,
          );
          final numSchema = NumberSchema(
            minimum: min,
            maximum: max,
            exclusiveMinimum: exMin,
            multipleOf: mult,
          );
          expect(
            _isValid(intSchema, value),
            equals(_isValid(numSchema, value)),
            reason: 'schema=${jsonEncode(intSchema)}, value=$value',
          );
          // Whole doubles should match ints.
          expect(
            _isValid(intSchema, value.toDouble()),
            equals(_isValid(intSchema, value)),
            reason:
                'schema=${jsonEncode(intSchema)}, value=${value.toDouble()}',
          );
        },
        maxExamples: 200,
        seed: 304,
      );
    });

    property('NumberSchema rejects NaN when bounded', () {
      forAll(
        combine4(
          oneOf([null_(), integer(min: -10, max: 10)]),
          oneOf([null_(), integer(min: -10, max: 10)]),
          oneOf([null_(), integer(min: -10, max: 10)]),
          oneOf([null_(), integer(min: -10, max: 10)]),
        ),
        (t) {
          final (min, max, exMin, exMax) = t;
          if (min == null && max == null && exMin == null && exMax == null) {
            return;
          }
          final schema = NumberSchema(
            minimum: min as num?,
            maximum: max as num?,
            exclusiveMinimum: exMin as num?,
            exclusiveMaximum: exMax as num?,
          );
          expect(
            _isValid(schema, double.nan),
            isFalse,
            reason: 'schema=${jsonEncode(schema)} must reject NaN',
          );
        },
        maxExamples: 150,
        seed: 305,
      );
    });
  });

  group('Schema.validate purity and safety', () {
    property('is deterministic and does not mutate inputs', () {
      forAll(
        combine2(_compositeSchema(maxDepth: 2, includeNot: true), _anyJson()),
        (t) {
          final (schema, data) = t;
          final schemaBefore = jsonEncode(schema);
          final dataBefore = jsonEncode(data);
          final first = schema.validate(data);
          final second = schema.validate(data);
          expect(jsonEncode(schema), equals(schemaBefore));
          expect(jsonEncode(data), equals(dataBefore));
          expect(
            first.map((e) => e.toErrorString()).toList(),
            equals(second.map((e) => e.toErrorString()).toList()),
          );
        },
        maxExamples: 150,
        seed: 401,
      );
    });

    property('never throws on hostile values', () {
      forAll(
        combine2(
          _compositeSchema(maxDepth: 2, includeNot: true),
          _hostileData(),
        ),
        (t) {
          final (schema, data) = t;
          expect(
            () => schema.validate(data),
            returnsNormally,
            reason:
                'schema=${jsonEncode(schema)}, '
                'data=$data (${data.runtimeType})',
          );
        },
        maxExamples: 250,
        seed: 402,
      );
    });
  });
}
