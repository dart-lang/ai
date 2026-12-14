// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';

import 'package:dart_mcp/client.dart';
import 'package:test/test.dart';

void main() {
  group('JSON Schema 2020-12 conformance', () {
    group('boolean schemas', () {
      test('Schema.fromBool(true) accepts any JSON value', () {
        const schema = Schema.fromBool(true);
        expect(schema.boolValue, isTrue);
        expect(schema.type, isNull);
        expect(schema.types, isNull);
        expect(schema.$schema, isNull);
        expect(schema.hasConst, isFalse);

        for (final value in [
          null,
          true,
          false,
          0,
          1.5,
          'hello',
          <Object?>[],
          <String, Object?>{'a': 1},
        ]) {
          expect(schema.validate(value), isEmpty);
        }
      });

      test('Schema.fromBool(false) rejects every value with falseSchema', () {
        const schema = Schema.fromBool(false);
        expect(schema.boolValue, isFalse);

        for (final value in [
          null,
          true,
          0,
          'hello',
          <Object?>[],
          <String, Object?>{},
        ]) {
          expect(schema.validate(value), [
            isA<ValidationError>()
                .having(
                  (e) => e.error,
                  'error',
                  ValidationErrorType.falseSchema,
                )
                .having((e) => e.path, 'path', isEmpty),
          ]);
        }
      });

      test('Tool.outputSchema supports boolean schemas', () {
        final acceptAll = Tool(
          name: 'accept_all',
          inputSchema: ObjectSchema(),
          outputSchema: const Schema.fromBool(true),
        );
        expect(acceptAll.outputSchema?.boolValue, isTrue);
        expect(acceptAll.outputSchema?.validate('anything'), isEmpty);

        final rejectAll = Tool(
          name: 'reject_all',
          inputSchema: ObjectSchema(),
          outputSchema: const Schema.fromBool(false),
        );
        expect(rejectAll.outputSchema?.boolValue, isFalse);
        expect(
          rejectAll.outputSchema?.validate('anything').map((e) => e.error),
          [ValidationErrorType.falseSchema],
        );
      });

      test('boolean schemas work in all subschema positions', () {
        final objSchema = ObjectSchema(
          properties: {
            'allowed': const Schema.fromBool(true),
            'forbidden': const Schema.fromBool(false),
          },
          patternProperties: {r'^x-': const Schema.fromBool(false)},
          propertyNames: const Schema.fromBool(true),
          additionalProperties: const Schema.fromBool(false),
        );
        expect(objSchema.properties?['allowed']?.boolValue, isTrue);
        expect(objSchema.properties?['forbidden']?.boolValue, isFalse);
        expect(objSchema.additionalProperties?.boolValue, isFalse);
        expect(objSchema.validate({'allowed': 123}), isEmpty);
        expect(
          objSchema
              .validate({'forbidden': 123})
              .map((e) => (e.error, e.path.join('/'))),
          [(ValidationErrorType.falseSchema, 'forbidden')],
        );
        expect(
          objSchema
              .validate({'x-bad': 1})
              .map((e) => (e.error, e.path.join('/'))),
          [(ValidationErrorType.falseSchema, 'x-bad')],
        );

        final noKeysObj = ObjectSchema(
          propertyNames: const Schema.fromBool(false),
        );
        expect(noKeysObj.validate(<String, Object?>{}), isEmpty);
        expect(
          noKeysObj.validate({'a': 1}).map((e) => (e.error, e.path.join('/'))),
          [(ValidationErrorType.falseSchema, 'a')],
        );

        final tupleOnly = ListSchema(
          prefixItems: [Schema.int(), const Schema.fromBool(true)],
          items: const Schema.fromBool(false),
        );
        expect(tupleOnly.items?.boolValue, isFalse);
        expect(tupleOnly.validate([1, 'any']), isEmpty);
        expect(
          tupleOnly
              .validate([1, 'any', 'extra'])
              .map((e) => (e.error, e.path.join('/'))),
          [(ValidationErrorType.falseSchema, '2')],
        );

        final combinators = Schema.combined(
          allOf: [const Schema.fromBool(true)],
          anyOf: [const Schema.fromBool(false), const Schema.fromBool(true)],
          oneOf: [const Schema.fromBool(false), const Schema.fromBool(true)],
          not: const Schema.fromBool(false),
        );
        expect(combinators.validate('anything'), isEmpty);
      });
    });

    group('type arrays and Schema.types', () {
      test('Schema.combined(types:) serializes array and validates', () {
        final nullableString = Schema.combined(
          types: [JsonType.string, JsonType.nil],
        );
        expect(nullableString, {
          'type': ['string', 'null'],
        });
        expect(nullableString.type, isNull);
        expect(nullableString.types, [JsonType.string, JsonType.nil]);

        expect(nullableString.validate('hi'), isEmpty);
        expect(nullableString.validate(null), isEmpty);
        expect(nullableString.validate(42).map((e) => e.error), [
          ValidationErrorType.typeMismatch,
        ]);
      });

      test(
        'Schema.types works for single-type schemas and malformed inputs',
        () {
          final str = Schema.string();
          expect(str.type, JsonType.string);
          expect(str.types, [JsonType.string]);

          const emptyType = Schema.fromMap({'type': <Object?>[]});
          expect(emptyType.type, isNull);
          expect(emptyType.types, isNull);
          expect(emptyType.validate('a').map((e) => e.error), [
            ValidationErrorType.invalidSchema,
          ]);

          const dupType = Schema.fromMap({
            'type': ['string', 'string'],
          });
          expect(dupType.types, isNull);
          expect(dupType.validate('a').map((e) => e.error), [
            ValidationErrorType.invalidSchema,
          ]);

          const unknownType = Schema.fromMap({'type': 'date'});
          expect(unknownType.type, isNull);
          expect(unknownType.types, isNull);
          expect(unknownType.validate('2026-01-01').map((e) => e.error), [
            ValidationErrorType.invalidSchema,
          ]);
        },
      );
    });

    group('untyped and generic keywords', () {
      test(
        'type-specific keywords apply by instance type when type omitted',
        () {
          const schema = Schema.fromMap({
            'minLength': 3,
            'minimum': 10,
            'required': ['id'],
            'minItems': 2,
          });

          expect(schema.validate('abc'), isEmpty);
          expect(schema.validate('ab').map((e) => e.error), [
            ValidationErrorType.minLengthNotMet,
          ]);

          expect(schema.validate(10), isEmpty);
          expect(schema.validate(5).map((e) => e.error), [
            ValidationErrorType.minimumNotMet,
          ]);

          expect(schema.validate({'id': 1}), isEmpty);
          expect(schema.validate(<String, Object?>{}).map((e) => e.error), [
            ValidationErrorType.requiredPropertyMissing,
          ]);

          expect(schema.validate([1, 2]), isEmpty);
          expect(schema.validate([1]).map((e) => e.error), [
            ValidationErrorType.minItemsNotMet,
          ]);

          expect(schema.validate(true), isEmpty);
          expect(schema.validate(null), isEmpty);
        },
      );

      test(
        'generic enum supports all JSON value types and structural equality',
        () {
          final schema = Schema.combined(
            enumValues: [
              1,
              true,
              null,
              'ok',
              [1, 2],
              {'a': 1},
            ],
          );
          expect(schema.enumValues, hasLength(6));

          expect(schema.validate(1), isEmpty);
          expect(schema.validate(1.0), isEmpty);
          expect(schema.validate(true), isEmpty);
          expect(schema.validate(null), isEmpty);
          expect(schema.validate('ok'), isEmpty);
          expect(schema.validate([1, 2]), isEmpty);
          expect(schema.validate({'a': 1.0}), isEmpty);

          expect(schema.validate(false).map((e) => e.error), [
            ValidationErrorType.enumValueNotAllowed,
          ]);
          expect(schema.validate(2).map((e) => e.error), [
            ValidationErrorType.enumValueNotAllowed,
          ]);
          expect(schema.validate([1, 3]).map((e) => e.error), [
            ValidationErrorType.enumValueNotAllowed,
          ]);
        },
      );

      test('empty enum is valid schema and rejects every value', () {
        const schema = Schema.fromMap({'enum': <Object?>[]});
        expect(schema.validate(null).map((e) => e.error), [
          ValidationErrorType.enumValueNotAllowed,
        ]);
      });

      test('Schema.combined constValue distinguishes null from omitted', () {
        final omitted = Schema.combined(type: JsonType.string);
        expect(omitted.hasConst, isFalse);
        expect(omitted.constValue, isNull);

        final constNull = Schema.combined(constValue: null);
        expect(constNull.hasConst, isTrue);
        expect(constNull.constValue, isNull);
        expect(constNull.validate(null), isEmpty);
        expect(constNull.validate('nope').map((e) => e.error), [
          ValidationErrorType.wrongConstValue,
        ]);

        final constObj = Schema.combined(
          constValue: {
            'a': [1, 2],
          },
        );
        expect(
          constObj.validate({
            'a': [1.0, 2],
          }),
          isEmpty,
        );
      });
    });

    group('combinators and unevaluated annotations', () {
      test('combinator branches do not inherit sibling restrictions', () {
        // Sibling properties and passing anyOf branches both count as
        // evaluated.
        final schema = Schema.fromMap({
          'type': 'object',
          'properties': {'a': Schema.int()},
          'anyOf': [
            Schema.fromMap({
              'properties': {'b': Schema.string()},
              'required': ['b'],
            }),
            Schema.fromMap({
              'properties': {'c': Schema.bool()},
              'required': ['c'],
            }),
          ],
          'unevaluatedProperties': false,
        });

        expect(schema.validate({'a': 1, 'b': 'hi'}), isEmpty);
        expect(schema.validate({'a': 1, 'c': true}), isEmpty);
        expect(schema.validate({'a': 1, 'b': 'hi', 'c': true}), isEmpty);
        expect(
          schema
              .validate({'a': 1, 'b': 'hi', 'extra': 0})
              .map((e) => (e.error, e.path.join('/'))),
          [(ValidationErrorType.unevaluatedPropertyNotAllowed, 'extra')],
        );
      });

      test('anyOf collects annotations from all passing branches', () {
        const schema = Schema.fromMap({
          'anyOf': [
            {
              'properties': {'a': true},
            },
            {
              'properties': {'b': true},
            },
          ],
          'unevaluatedProperties': false,
        });
        expect(schema.validate({'a': 1, 'b': 2}), isEmpty);
        expect(
          schema
              .validate({'a': 1, 'b': 2, 'c': 3})
              .map((e) => (e.error, e.path.join('/'))),
          [(ValidationErrorType.unevaluatedPropertyNotAllowed, 'c')],
        );
      });

      test('failing subschema drops its annotations', () {
        const schema = Schema.fromMap({
          'anyOf': [
            {
              'properties': {
                'a': {'type': 'string'},
              },
            },
            {
              'properties': {
                'b': {'type': 'integer'},
              },
            },
          ],
          'unevaluatedProperties': false,
        });
        // Branch 1 fails (`a` is an int) and drops its annotation; branch 2
        // only evaluates `b`, leaving `a` unevaluated.
        expect(
          schema
              .validate({'a': 1, 'b': 2})
              .map((e) => (e.error, e.path.join('/'))),
          [(ValidationErrorType.unevaluatedPropertyNotAllowed, 'a')],
        );
      });

      test(
        'oneOf propagates annotations only when exactly one branch matches',
        () {
          const schema = Schema.fromMap({
            'oneOf': [
              {
                'properties': {
                  'a': {'type': 'string'},
                },
                'required': ['a'],
              },
              {
                'properties': {
                  'b': {'type': 'integer'},
                },
                'required': ['b'],
              },
            ],
            'unevaluatedProperties': false,
          });
          expect(schema.validate({'a': 'ok'}), isEmpty);
          expect(schema.validate({'b': 1}), isEmpty);
          expect(
            schema.validate({'a': 'ok', 'b': 1}).map((e) => e.error),
            containsAll([
              ValidationErrorType.oneOfNotMet,
              ValidationErrorType.unevaluatedPropertyNotAllowed,
            ]),
          );
        },
      );

      test('not discards annotations from its subschema', () {
        const schema = Schema.fromMap({
          'not': {
            'properties': {
              'a': {'type': 'string'},
            },
            'required': ['a'],
          },
          'unevaluatedProperties': false,
        });
        // `not` succeeds, but does not mark `a` as evaluated.
        expect(
          schema.validate({'a': 1}).map((e) => (e.error, e.path.join('/'))),
          [(ValidationErrorType.unevaluatedPropertyNotAllowed, 'a')],
        );
      });

      test(
        'unevaluatedProperties supports schema values and nested propagation',
        () {
          final schema = ObjectSchema(
            properties: {'name': Schema.string()},
            unevaluatedProperties: Schema.int(minimum: 0),
          );
          expect(schema.validate({'name': 'x', 'count': 5}), isEmpty);
          expect(
            schema
                .validate({'name': 'x', 'count': -1})
                .map((e) => (e.error, e.path.join('/'))),
            [(ValidationErrorType.minimumNotMet, 'count')],
          );

          const nested = Schema.fromMap({
            'allOf': [
              {
                'properties': {'a': true},
                'unevaluatedProperties': {'type': 'integer'},
              },
            ],
            'unevaluatedProperties': false,
          });
          // Inner `unevaluatedProperties` evaluates `b`, so outer sees `a` and
          // `b`.
          expect(nested.validate({'a': 'x', 'b': 1}), isEmpty);
          expect(
            nested.validate({'a': 'x', 'b': 'bad'}).map((e) => e.error),
            contains(ValidationErrorType.typeMismatch),
          );
        },
      );

      test(
        'unevaluatedItems supports schema values and combinator annotations',
        () {
          const schema = Schema.fromMap({
            'allOf': [
              {
                'prefixItems': [
                  {'type': 'string'},
                ],
              },
              {
                'prefixItems': [
                  true,
                  {'type': 'integer'},
                ],
              },
            ],
            'unevaluatedItems': {'type': 'boolean'},
          });
          expect(schema.validate(['a', 1, true, false]), isEmpty);
          expect(
            schema
                .validate(['a', 1, 'nope'])
                .map((e) => (e.error, e.path.join('/'))),
            [(ValidationErrorType.typeMismatch, '2')],
          );
        },
      );

      test(
        'legacy list value for `not` throws on getter and fails validation',
        () {
          const schema = Schema.fromMap({
            'not': [
              {'type': 'string'},
            ],
          });
          expect(() => schema.not, throwsArgumentError);
          expect(schema.validate(123).map((e) => e.error), [
            ValidationErrorType.invalidSchema,
          ]);
        },
      );

      test('additionalProperties does not see combinator annotations', () {
        final schema = Schema.fromMap({
          'type': 'object',
          'properties': {'a': Schema.int()},
          'allOf': [
            {
              'properties': {'b': Schema.string()},
            },
          ],
          'additionalProperties': false,
        });
        expect(schema.validate({'a': 1}), isEmpty);
        expect(
          schema
              .validate({'a': 1, 'b': 'hi'})
              .map((e) => (e.error, e.path.join('/'))),
          [(ValidationErrorType.additionalPropertyNotAllowed, 'b')],
        );
      });

      test('sibling constraints do not leak into not/anyOf/oneOf', () {
        const notSchema = Schema.fromMap({
          'type': 'string',
          'minLength': 5,
          'not': {'pattern': 'bad'},
        });
        expect(
          notSchema.validate('bad').map((e) => e.error),
          containsAll([
            ValidationErrorType.minLengthNotMet,
            ValidationErrorType.notConditionViolated,
          ]),
        );

        const anyOfSchema = Schema.fromMap({
          'type': 'object',
          'properties': {
            'a': {'type': 'integer'},
          },
          'additionalProperties': false,
          'anyOf': [
            {
              'required': ['a'],
            },
            {
              'required': ['b'],
            },
          ],
        });
        // Fails sibling `additionalProperties`, but satisfies `anyOf` branch 2.
        expect(anyOfSchema.validate({'b': 1}).map((e) => e.error), [
          ValidationErrorType.additionalPropertyNotAllowed,
        ]);
      });

      test('unevaluated annotation edge cases across combinators', () {
        // propertyNames does NOT mark keys as evaluated.
        const propNames = Schema.fromMap({
          'propertyNames': {'minLength': 1},
          'unevaluatedProperties': false,
        });
        expect(propNames.validate({'a': 1}).map((e) => e.error), [
          ValidationErrorType.unevaluatedPropertyNotAllowed,
        ]);

        // additionalProperties inside allOf evaluates keys for outer
        // unevaluatedProperties.
        const addlInAllOf = Schema.fromMap({
          'allOf': [
            {
              'additionalProperties': {'type': 'integer'},
            },
          ],
          'unevaluatedProperties': false,
        });
        expect(addlInAllOf.validate({'a': 1, 'b': 2}), isEmpty);

        // unevaluatedProperties: true inside allOf marks all keys evaluated.
        const unevalTrue = Schema.fromMap({
          'allOf': [
            {'unevaluatedProperties': true},
          ],
          'unevaluatedProperties': false,
        });
        expect(unevalTrue.validate({'a': 1}), isEmpty);

        // unevaluatedItems with anyOf, oneOf, not, and items inside allOf.
        const itemsInAllOf = Schema.fromMap({
          'allOf': [
            {
              'items': {'type': 'integer'},
            },
          ],
          'unevaluatedItems': false,
        });
        expect(itemsInAllOf.validate([1, 2, 3]), isEmpty);

        const itemsInAnyOf = Schema.fromMap({
          'anyOf': [
            {
              'prefixItems': [true],
            },
            {
              'prefixItems': [true, true],
            },
          ],
          'unevaluatedItems': false,
        });
        expect(itemsInAnyOf.validate([1, 2]), isEmpty);
        expect(
          itemsInAnyOf
              .validate([1, 2, 3])
              .map((e) => (e.error, e.path.join('/'))),
          [(ValidationErrorType.unevaluatedItemNotAllowed, '2')],
        );

        const itemsInNot = Schema.fromMap({
          'not': {
            'prefixItems': [
              {'type': 'string'},
            ],
          },
          'unevaluatedItems': false,
        });
        expect(
          itemsInNot.validate([1]).map((e) => (e.error, e.path.join('/'))),
          [(ValidationErrorType.unevaluatedItemNotAllowed, '0')],
        );
      });

      test('uniqueItems cross-type numeric and boolean semantics', () {
        final unique = Schema.list(uniqueItems: true);
        expect(unique.validate([1, 1.0]).map((e) => e.error), [
          ValidationErrorType.uniqueItemsViolated,
        ]);
        expect(unique.validate([0, -0.0]).map((e) => e.error), [
          ValidationErrorType.uniqueItemsViolated,
        ]);
        expect(
          unique
              .validate([
                {'a': 1},
                {'a': 1.0},
              ])
              .map((e) => e.error),
          [ValidationErrorType.uniqueItemsViolated],
        );
        expect(unique.validate([1, true]), isEmpty);
        expect(unique.validate([0, false]), isEmpty);
        expect(Schema.list(uniqueItems: false).validate([1, 1]), isEmpty);
      });
    });

    group('numeric and string edge cases', () {
      test(
        'IntegerSchema rejects non-finite doubles and accepts integral doubles',
        () {
          final schema = Schema.int();
          expect(schema.validate(10), isEmpty);
          expect(schema.validate(10.0), isEmpty);
          expect(schema.validate(-0.0), isEmpty);
          expect(schema.validate(1e20), isEmpty);
          expect(schema.validate(-1e20), isEmpty);

          for (final bad in [
            10.5,
            double.nan,
            double.infinity,
            double.negativeInfinity,
          ]) {
            expect(schema.validate(bad).map((e) => e.error), [
              ValidationErrorType.typeMismatch,
            ], reason: 'expected $bad to fail integer validation');
          }
        },
      );

      test('NumberSchema rejects NaN and infinities even with bounds', () {
        final bounded = Schema.num(minimum: 0, maximum: 100);
        for (final bad in [
          double.nan,
          double.infinity,
          double.negativeInfinity,
        ]) {
          final errors = bounded.validate(bad);
          expect(errors, isNotEmpty, reason: 'expected $bad to fail');
          expect(
            errors.map((e) => e.error),
            contains(ValidationErrorType.typeMismatch),
          );
        }

        // Untyped schema with bounds still rejects NaN.
        const untypedBounded = Schema.fromMap({'minimum': 0, 'maximum': 100});
        expect(
          untypedBounded.validate(double.nan).map((e) => e.error),
          containsAll([
            ValidationErrorType.minimumNotMet,
            ValidationErrorType.maximumExceeded,
          ]),
        );
      });

      test('multipleOf rejects non-positive and non-finite factors', () {
        for (final badFactor in [0, -2, -0.5, double.nan, double.infinity]) {
          final schema = Schema.num(multipleOf: badFactor);
          expect(schema.validate(4).map((e) => e.error), [
            ValidationErrorType.invalidSchema,
          ], reason: 'expected multipleOf: $badFactor to be invalidSchema');
        }
      });

      test('whole-double integer keywords work for getters and validation', () {
        const obj = ObjectSchema.fromMap({
          'type': 'object',
          'minProperties': 1.0,
          'maxProperties': 2.0,
        });
        expect(obj.minProperties, 1);
        expect(obj.maxProperties, 2);
        expect(obj.validate({'a': 1}), isEmpty);
        expect(obj.validate(<String, Object?>{}).map((e) => e.error), [
          ValidationErrorType.minPropertiesNotMet,
        ]);

        const str = StringSchema.fromMap({
          'type': 'string',
          'minLength': 2.0,
          'maxLength': 3.0,
        });
        expect(str.minLength, 2);
        expect(str.maxLength, 3);
        expect(str.validate('ab'), isEmpty);

        // Huge integral doubles, non-finite, fractional, and `-0.0` getters.
        const huge = StringSchema.fromMap({
          'type': 'string',
          'minLength': 1e25,
        });
        expect(huge.minLength, isNull);
        expect(huge.validate('short').map((e) => e.error), [
          ValidationErrorType.minLengthNotMet,
        ]);

        const negZero = StringSchema.fromMap({
          'type': 'string',
          'minLength': -0.0,
        });
        expect(negZero.minLength, 0);
        expect(negZero.validate(''), isEmpty);

        for (final badInt in [
          1.5,
          double.nan,
          double.infinity,
          double.negativeInfinity,
          '2',
        ]) {
          final s = StringSchema.fromMap({
            'type': 'string',
            'minLength': badInt,
          });
          expect(s.minLength, isNull, reason: 'expected $badInt -> null');
        }
      });

      test(
        'StringSchema.format and rawFormat handle unrecognized formats safely',
        () {
          const uuid = StringSchema.fromMap({
            'type': 'string',
            'format': 'uuid',
          });
          expect(uuid.rawFormat, 'uuid');
          expect(uuid.format, isNull);
          expect(uuid.validate('not-a-uuid'), isEmpty);

          final email = StringSchema(format: StringFormat.email);
          expect(email.rawFormat, 'email');
          expect(email.format, StringFormat.email);
        },
      );

      test('Unicode regexes and invalid regex patterns', () {
        final unicodeProp = Schema.string(pattern: r'^\p{L}+$');
        expect(unicodeProp.validate('café'), isEmpty);
        expect(unicodeProp.validate('123').map((e) => e.error), [
          ValidationErrorType.patternMismatch,
        ]);

        // Non-BMP character counts as 1 code point for `.` in Unicode mode.
        final singleDot = Schema.string(pattern: r'^.$');
        expect(singleDot.validate('😀'), isEmpty);

        // Valid escaped hyphen inside character class passes Unicode mode.
        final charClassHyphen = Schema.string(pattern: r'^[a-z\-]+$');
        expect(charClassHyphen.validate('a-b'), isEmpty);

        // Invalid Unicode regexes fail as invalidSchema regardless of data
        // type.
        for (final bad in [
          '[unclosed',
          r'^\-$',
          r'\p{Unknown}',
          r'\u{110000}',
          'a{',
        ]) {
          final badPattern = Schema.string(pattern: bad);
          expect(badPattern.validate('abc').map((e) => e.error), [
            ValidationErrorType.invalidSchema,
          ], reason: 'expected pattern $bad to fail');
          expect(badPattern.validate(123).map((e) => e.error), [
            ValidationErrorType.invalidSchema,
          ], reason: 'expected pattern $bad to fail on non-string data');
        }
      });

      test('untyped maps (e.g. {} or web dartify()) work as JSON objects', () {
        final dynamic empty = <dynamic, dynamic>{};
        final dynamic obj = <Object?, Object?>{'a': 1};
        final dynamic nonStringKey = <Object?, Object?>{1: 'a'};

        expect(ObjectSchema().validate(empty), isEmpty);
        expect(
          ObjectSchema(required: ['a']).validate(empty).map((e) => e.error),
          [ValidationErrorType.requiredPropertyMissing],
        );
        expect(
          ObjectSchema(properties: {'a': Schema.int()}).validate(obj),
          isEmpty,
        );
        expect(ObjectSchema().validate(nonStringKey).map((e) => e.error), [
          ValidationErrorType.typeMismatch,
        ]);

        // Untyped empty map inside schema positions is also valid.
        const untypedSub = Schema.fromMap({'not': <dynamic, dynamic>{}});
        expect(untypedSub.not?.boolValue, isNull);
        expect(untypedSub.validate(1).map((e) => e.error), [
          ValidationErrorType.notConditionViolated,
        ]);
      });

      test('Schema getters, ArgumentErrors, and JSON round-trips', () {
        expect(
          () => Schema.combined(type: JsonType.string, types: [JsonType.int]),
          throwsArgumentError,
        );
        expect(() => Schema.combined(types: []), throwsArgumentError);
        expect(
          () => Schema.combined(types: [JsonType.string, JsonType.string]),
          throwsArgumentError,
        );

        // JSON round-trip of boolean schemas, enumValues set, and getters.
        final original = ObjectSchema(
          $schema: Schema.defaultDialect,
          properties: {
            'choice': Schema.combined(
              enumValues: {'a', 'b'},
              not: const Schema.fromBool(false),
            ),
            'tuple': ListSchema(
              prefixItems: [Schema.int()],
              items: const Schema.fromBool(false),
              unevaluatedItems: const Schema.fromBool(true),
            ),
          },
          propertyNames: Schema.string(minLength: 1),
          additionalProperties: const Schema.fromBool(false),
          unevaluatedProperties: const Schema.fromBool(false),
        );
        final decoded = ObjectSchema.fromMap(
          (jsonDecode(jsonEncode(original)) as Map).cast<String, Object?>(),
        );
        expect(decoded.boolValue, isNull);
        expect(decoded.$schema, Schema.defaultDialect);
        expect(decoded.additionalProperties?.boolValue, isFalse);
        expect(decoded.unevaluatedProperties?.boolValue, isFalse);
        expect(decoded.propertyNames?.type, JsonType.string);
        expect(decoded.properties?['choice']?.not?.boolValue, isFalse);
        expect(decoded.properties?['choice']?.enumValues, ['a', 'b']);
        final tuple = decoded.properties?['tuple'] as ListSchema;
        expect(tuple.items?.boolValue, isFalse);
        expect(tuple.unevaluatedItems?.boolValue, isTrue);

        // Malformed schema getters throw ArgumentError.
        final badTool = Tool.fromMap({
          'name': 'bad',
          'inputSchema': <String, Object?>{'type': 'object'},
          'outputSchema': 'not-a-schema',
        });
        expect(() => badTool.outputSchema, throwsArgumentError);
        const badProps = ObjectSchema.fromMap({
          'type': 'object',
          'properties': {'a': 123},
        });
        expect(() => badProps.properties, throwsArgumentError);
        const badAllOf = Schema.fromMap({
          'allOf': ['not-a-schema'],
        });
        expect(() => badAllOf.allOf, throwsArgumentError);

        // Unrecognized ValidationErrorType on wire falls back to custom.
        final unknownErr = ValidationError.fromMap({
          'error': 'futureErrorType',
          'path': <String>[],
        });
        expect(unknownErr.error, ValidationErrorType.custom);
      });
    });

    group('MCP 2026-07-28 dialect, reference, and resource guardrails', () {
      test(
        r'$schema defaults to 2020-12 and accepts explicit 2020-12 URIs',
        () {
          final implicit = ObjectSchema(properties: {'a': Schema.string()});
          expect(implicit.$schema, isNull);
          expect(implicit.validate({'a': 'ok'}), isEmpty);

          final explicit = ObjectSchema(
            $schema: Schema.defaultDialect,
            properties: {'a': Schema.string()},
          );
          expect(explicit.$schema, Schema.defaultDialect);
          expect(explicit.validate({'a': 'ok'}), isEmpty);

          final withFragment = ObjectSchema(
            $schema: '${Schema.defaultDialect}#',
            properties: {'a': Schema.string()},
          );
          expect(withFragment.validate({'a': 'ok'}), isEmpty);
        },
      );

      test(r'unsupported $schema fails closed with unsupportedDialect', () {
        for (final badDialect in [
          'http://json-schema.org/draft-07/schema#',
          'https://json-schema.org/draft/2019-09/schema',
          'https://example.com/custom-dialect',
          123,
        ]) {
          final schema = Schema.fromMap({r'$schema': badDialect});
          expect(schema.validate('anything').map((e) => e.error), [
            ValidationErrorType.unsupportedDialect,
          ], reason: 'expected dialect $badDialect to fail');
        }
      });

      test(r'$ref and $dynamicRef fail closed and are never dereferenced', () {
        for (final refSchema in [
          const Schema.fromMap({r'$ref': r'#/$defs/item'}),
          const Schema.fromMap({r'$ref': 'https://example.com/schema.json'}),
          const Schema.fromMap({r'$dynamicRef': '#meta'}),
        ]) {
          expect(refSchema.validate({'any': 'data'}).map((e) => e.error), [
            ValidationErrorType.refResolutionError,
          ]);
        }
      });

      test(
        'fatal schema errors are never inverted by not or swallowed by anyOf/oneOf',
        () {
          const refInNot = Schema.fromMap({
            'not': {r'$ref': 'https://example.com/schema.json'},
          });
          expect(refInNot.validate('anything').map((e) => e.error), [
            ValidationErrorType.refResolutionError,
          ]);

          const refInAnyOf = Schema.fromMap({
            'anyOf': [
              true,
              {r'$ref': r'#/$defs/missing'},
            ],
          });
          expect(refInAnyOf.validate('anything').map((e) => e.error), [
            ValidationErrorType.refResolutionError,
          ]);

          const dialectInOneOf = Schema.fromMap({
            'oneOf': [
              {'type': 'string'},
              {r'$schema': 'http://json-schema.org/draft-07/schema#'},
            ],
          });
          expect(dialectInOneOf.validate('hello').map((e) => e.error), [
            ValidationErrorType.unsupportedDialect,
          ]);
        },
      );

      test('maxDepth bounds nested schemas and cannot be inverted by not', () {
        Schema buildNestedNot(int depth) {
          var current = const Schema.fromBool(true);
          for (var i = 0; i < depth; i++) {
            current = Schema.combined(not: current);
          }
          return current;
        }

        // 5 `not` wrappers + leaf = 6 levels.
        final nested = buildNestedNot(5);
        expect(nested.validate('x', maxDepth: 5).map((e) => e.error), [
          ValidationErrorType.maxDepthExceeded,
        ]);
        // With sufficient depth, 5 `not`s on `true` invert to false.
        expect(nested.validate('x', maxDepth: 6).map((e) => e.error), [
          ValidationErrorType.notConditionViolated,
        ]);
        // Null lifts the depth limit.
        expect(nested.validate('x', maxDepth: null).map((e) => e.error), [
          ValidationErrorType.notConditionViolated,
        ]);

        // Default limit (64) stops deeply nested schemas.
        final tooDeep = buildNestedNot(SchemaValidation.defaultMaxDepth);
        expect(tooDeep.validate('x').map((e) => e.error), [
          ValidationErrorType.maxDepthExceeded,
        ]);

        expect(
          () => const Schema.fromBool(true).validate('x', maxDepth: 0),
          throwsArgumentError,
        );
      });

      test(
        'maxDepth bounds deeply nested data in const, enum, and uniqueItems',
        () {
          Object? buildDeep(int depth) {
            Object? node = 1;
            for (var i = 0; i < depth; i++) {
              node = <Object?>[node];
            }
            return node;
          }

          final deeplyNested = buildDeep(200);
          final deeplyNestedCopy = buildDeep(200);

          expect(
            Schema.list(
              uniqueItems: true,
            ).validate([deeplyNested, 1]).map((e) => e.error),
            [ValidationErrorType.maxDepthExceeded],
          );
          expect(
            ConstSchema(
              constValue: deeplyNested,
            ).validate(deeplyNestedCopy).map((e) => e.error),
            [ValidationErrorType.maxDepthExceeded],
          );
          expect(
            Schema.combined(
              enumValues: [deeplyNested],
            ).validate(deeplyNestedCopy).map((e) => e.error),
            [ValidationErrorType.maxDepthExceeded],
          );
        },
      );

      test(
        'maxEvaluations bounds combinators without limiting flat arrays',
        () {
          // Large flat array has 0 combinator evaluations and passes default
          // limits cleanly.
          expect(
            Schema.list(
              items: Schema.string(),
            ).validate(List.filled(10000, 'a')),
            isEmpty,
          );

          // Binary `anyOf` tree: 2^(levels + 1) - 2 evaluations at depth
          // levels + 1.
          Schema buildAnyOfTree(int levels) {
            var node = const Schema.fromBool(true);
            for (var i = 0; i < levels; i++) {
              node = Schema.combined(anyOf: [node, node]);
            }
            return node;
          }

          // 2^15 - 2 = 32766 combinator evaluations > defaultMaxEvaluations.
          final bomb = buildAnyOfTree(14);
          expect(bomb.validate('x').map((e) => e.error), [
            ValidationErrorType.maxEvaluationsExceeded,
          ]);

          // Wrapping the bomb in `not` still reports maxEvaluationsExceeded.
          final notBomb = Schema.combined(not: bomb);
          expect(notBomb.validate('x').map((e) => e.error), [
            ValidationErrorType.maxEvaluationsExceeded,
          ]);

          // Custom limit works and `null` lifts it.
          final smallTree = buildAnyOfTree(4); // 2^5 - 2 = 30 evaluations
          expect(
            smallTree.validate('x', maxEvaluations: 10).map((e) => e.error),
            [ValidationErrorType.maxEvaluationsExceeded],
          );
          expect(smallTree.validate('x', maxEvaluations: 30), isEmpty);
          expect(smallTree.validate('x', maxEvaluations: null), isEmpty);

          expect(
            () => const Schema.fromBool(true).validate('x', maxEvaluations: 0),
            throwsArgumentError,
          );
        },
      );

      test(
        'fatal errors in nested applicators keep path and drop partial errors',
        () {
          const refInUneval = Schema.fromMap({
            'unevaluatedProperties': {r'$ref': r'#/$defs/x'},
          });
          expect(
            refInUneval
                .validate({'a': 1})
                .map((e) => (e.error, e.path.join('/'))),
            [(ValidationErrorType.refResolutionError, 'a')],
          );

          const refInUnevalItems = Schema.fromMap({
            'unevaluatedItems': {r'$ref': r'#/$defs/x'},
          });
          expect(
            refInUnevalItems
                .validate([10])
                .map((e) => (e.error, e.path.join('/'))),
            [(ValidationErrorType.refResolutionError, '0')],
          );

          const refInAddl = Schema.fromMap({
            'additionalProperties': {r'$ref': r'#/$defs/x'},
          });
          expect(
            refInAddl
                .validate({'k': 1})
                .map((e) => (e.error, e.path.join('/'))),
            [(ValidationErrorType.refResolutionError, 'k')],
          );

          // Fatal error discards earlier non-fatal errors.
          const mixedFatal = Schema.fromMap({
            'required': ['missing'],
            'properties': {
              'bad': {r'$ref': r'#/$defs/x'},
            },
          });
          expect(
            mixedFatal
                .validate({'bad': 1})
                .map((e) => (e.error, e.path.join('/'))),
            [(ValidationErrorType.refResolutionError, 'bad')],
          );
        },
      );

      test(
        'ValidationErrorType.isSchemaError classifies schema vs data errors',
        () {
          expect(ValidationErrorType.unsupportedDialect.isSchemaError, isTrue);
          expect(ValidationErrorType.refResolutionError.isSchemaError, isTrue);
          expect(ValidationErrorType.invalidSchema.isSchemaError, isTrue);
          expect(ValidationErrorType.maxDepthExceeded.isSchemaError, isFalse);
          expect(
            ValidationErrorType.maxEvaluationsExceeded.isSchemaError,
            isFalse,
          );
          expect(ValidationErrorType.falseSchema.isSchemaError, isFalse);
          expect(ValidationErrorType.typeMismatch.isSchemaError, isFalse);
        },
      );

      test(
        'malformed untrusted schemas return invalidSchema instead of throwing',
        () {
          final malformedSchemas = <Map<String, Object?>>[
            {'type': 42},
            {'enum': 'not-a-list'},
            {'minLength': -1},
            {'maxLength': 1.5},
            {'pattern': 123},
            {'minimum': 'ten'},
            {'maximum': double.nan},
            {'minProperties': -2},
            {'maxProperties': 'two'},
            {'required': 'name'},
            {
              'required': [123],
            },
            {
              'required': ['a', 'a'],
            },
            {'properties': 'not-a-map'},
            {'patternProperties': 'not-a-map'},
            {
              'patternProperties': {'[bad': true},
            },
            {'propertyNames': 123},
            {'additionalProperties': 'nope'},
            {'unevaluatedProperties': 42},
            {'minItems': -1},
            {'maxItems': true},
            {'uniqueItems': 'yes'},
            {'prefixItems': <Object?>[]},
            {'prefixItems': 'not-a-list'},
            {'items': 123},
            {'unevaluatedItems': 'nope'},
            {'allOf': 'not-a-list'},
            {
              'allOf': [123],
            },
            {'anyOf': <Object?>[]},
            {
              'anyOf': [123],
            },
            {'oneOf': 123},
            {
              'oneOf': ['bad'],
            },
            {'not': 123},
            {
              'properties': {'a': 123},
            },
            {
              'patternProperties': {'^a': 123},
            },
            {
              'prefixItems': [123],
            },
            {
              'type': ['string', 42],
            },
            {
              'type': ['string', 'date'],
            },
            {'minimum': double.infinity},
            {'exclusiveMinimum': double.negativeInfinity},
            {'exclusiveMaximum': double.nan},
          ];

          for (final raw in malformedSchemas) {
            final schema = Schema.fromMap(raw);
            expect(schema.validate('data').map((e) => e.error), [
              ValidationErrorType.invalidSchema,
            ], reason: 'expected $raw to fail with invalidSchema');
          }
        },
      );
    });
  });
}
