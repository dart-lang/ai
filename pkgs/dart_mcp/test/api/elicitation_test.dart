// Copyright (c) 2025, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:convert';

import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/server.dart';
import 'package:test/test.dart';

import '../test_utils.dart';

// Fixture from the 2026-07-28 PrimitiveSchemaDefinition union.
// https://raw.githubusercontent.com/modelcontextprotocol/modelcontextprotocol/main/schema/2026-07-28/schema.json
const _validMultiSelectSchemas = <Map<String, Object?>>[
  <String, Object?>{
    'type': 'array',
    'items': <String, Object?>{
      'type': 'string',
      'enum': <Object?>['red', 'green'],
    },
  },
  <String, Object?>{
    'type': 'array',
    'items': <String, Object?>{
      'anyOf': <Object?>[
        <String, Object?>{'const': '#FF0000', 'title': 'Red'},
      ],
    },
  },
];

// Valid TitledSingleSelectEnumSchema from the 2026-07-28 MCP schema.
const _titledSingleSelectSchema = <String, Object?>{
  'type': 'string',
  'title': 'Choice',
  'description': 'Choose one option',
  'default': 'b',
  'oneOf': <Object?>[
    <String, Object?>{'const': 'a', 'title': 'A'},
    <String, Object?>{'const': 'b', 'title': 'B'},
  ],
};

void main() {
  group('elicitation', () {
    test('a result without form data carries no content key', () {
      for (final action in [
        ElicitationAction.decline,
        ElicitationAction.cancel,
      ]) {
        expect(ElicitResult(action: action) as Map<String, Object?>, {
          'action': action.name,
        });
      }
      expect(
        ElicitResult(
              action: ElicitationAction.accept,
              content: {'answer': 'yes'},
            )
            as Map<String, Object?>,
        {
          'action': 'accept',
          'content': {'answer': 'yes'},
        },
      );
    });

    bool isValidProperty(Map<String, Object?> property) =>
        ElicitRequest.validateRequestedSchema(
          ObjectSchema(properties: {'selection': Schema.fromMap(property)}),
        );

    test('valid primitive and root schemas', () {
      expect(
        ElicitRequest.validateRequestedSchema(
          ObjectSchema(
            title: 'Form',
            description: 'Details',
            properties: {
              'str': StringSchema(
                title: 'Name',
                minLength: 1,
                maxLength: 50,
                format: StringFormat.email,
                defaultValue: 'a@b.c',
              ),
              'num': NumberSchema(minimum: 0, maximum: 10, defaultValue: 1.5),
              'int': IntegerSchema(minimum: 0, maximum: 10, defaultValue: 2),
              'bool': BooleanSchema(defaultValue: true),
              'untitled': EnumSchema.untitledSingleSelect(values: ['a', 'b']),
              'titled': EnumSchema.titledSingleSelect(
                values: [EnumValueWithTitle(constValue: 'a', title: 'A')],
              ),
              'legacy': const Schema.fromMap({
                'type': 'string',
                'enum': ['a', 'b'],
                'enumNames': ['A', 'B'],
              }),
            },
            required: ['str'],
            additionalProperties: const Schema.fromBool(false),
          ),
        ),
        isTrue,
      );

      // Omitted or empty properties maps are valid.
      expect(
        ElicitRequest.validateRequestedSchema(
          const ObjectSchema.fromMap({'type': 'object'}),
        ),
        isTrue,
      );
      expect(
        ElicitRequest.validateRequestedSchema(
          const ObjectSchema.fromMap({
            r'$schema': 'https://json-schema.org/draft/2020-12/schema',
            'type': 'object',
            'properties': {},
          }),
        ),
        isTrue,
      );
    });

    test('titled enum JSON round trip', () {
      for (final property in <Schema>[
        EnumSchema.titledSingleSelect(
          title: 'Choice',
          description: 'Choose one option',
          defaultValue: 'b',
          values: [
            EnumValueWithTitle(constValue: 'a', title: 'A'),
            EnumValueWithTitle(constValue: 'b', title: 'B'),
          ],
        ),
        const TitledSingleSelectEnumSchema.fromMap(_titledSingleSelectSchema),
      ]) {
        expect(property as Map<String, Object?>, _titledSingleSelectSchema);
        final requestedSchema = ObjectSchema(
          properties: {'selection': property},
        );
        expect(ElicitRequest.validateRequestedSchema(requestedSchema), isTrue);

        final request = ElicitRequest.form(
          message: 'Choose an option',
          requestedSchema: requestedSchema,
        );
        final wire = jsonDecode(jsonEncode(request)) as Map<String, Object?>;
        expect(wire, {
          'mode': 'form',
          'message': 'Choose an option',
          'requestedSchema': {
            'type': 'object',
            'properties': {'selection': _titledSingleSelectSchema},
          },
        });

        final decoded = ObjectSchema.fromMap(
          wire['requestedSchema'] as Map<String, Object?>,
        );
        expect(ElicitRequest.validateRequestedSchema(decoded), isTrue);
        final restored = TitledSingleSelectEnumSchema.fromMap(
          decoded.properties!['selection']! as Map<String, Object?>,
        );
        expect(restored.defaultValue, 'b');
        expect(restored.values.map((value) => value.constValue), ['a', 'b']);
        expect(restored.values.map((value) => value.title), ['A', 'B']);
      }
    });

    test(
      'titled enum option lists allow empty, extra fields, and duplicates',
      () {
        for (final options in <List<Object?>>[
          [],
          [
            {
              'const': 'a',
              'title': 'A',
              'description': 'Option detail',
              'x-extra': 'extra',
            },
          ],
          // Duplicate options are allowed.
          [
            {'const': 'a', 'title': 'A'},
            {'const': 'a', 'title': 'A'},
          ],
        ]) {
          final property = <String, Object?>{
            'type': 'string',
            'oneOf': options,
          };
          final requestedSchema = ObjectSchema(
            properties: {'selection': Schema.fromMap(property)},
          );
          expect(
            ElicitRequest.validateRequestedSchema(requestedSchema),
            isTrue,
          );
          final request = ElicitRequest.form(
            message: 'Choose an option',
            requestedSchema: requestedSchema,
          );
          expect(
            jsonDecode(
              jsonEncode(request.requestedSchema!.properties!['selection']),
            ),
            property,
          );
        }
      },
    );

    test('invalid titled enum shapes', () {
      for (final oneOf in <Object?>[
        null,
        'a',
        {'const': 'a', 'title': 'A'},
        <Object>{
          {'const': 'a', 'title': 'A'},
        },
        ['a'],
        [null],
        [
          <Object?, Object?>{'const': 'a', 'title': 'A'},
        ],
        [
          {'type': 'string'},
        ],
        [
          {'title': 'A'},
        ],
        [
          {'const': 'a'},
        ],
        [
          {'const': 1, 'title': 'A'},
        ],
        [
          {'const': 'a', 'title': 1},
        ],
        [
          {'const': null, 'title': 'A'},
        ],
        [
          {'const': 'a', 'title': null},
        ],
        [
          {
            'const': {'nested': 'value'},
            'title': 'A',
          },
        ],
        [
          {'const': 'a', 'title': 'A', 'allOf': 'bad'},
        ],
        [
          {'const': 'a', 'title': 'A', 'type': 'number'},
        ],
        [
          {'const': 'a', 'title': 'A'},
          {'type': 'string'},
        ],
      ]) {
        expect(
          isValidProperty({'type': 'string', 'oneOf': oneOf}),
          isFalse,
          reason: 'oneOf: $oneOf',
        );
      }

      for (final property in <Map<String, Object?>>[
        {'oneOf': _titledSingleSelectSchema['oneOf']},
        {'type': null, 'oneOf': _titledSingleSelectSchema['oneOf']},
        for (final type in <Object>[
          'unknown',
          'number',
          'integer',
          'boolean',
          'object',
          'array',
          'null',
          'enum',
          7,
          <Object?>['string'],
        ])
          {'type': type, 'oneOf': _titledSingleSelectSchema['oneOf']},
      ]) {
        expect(isValidProperty(property), isFalse, reason: '$property');
      }
    });

    test('properties reject disallowed combinators', () {
      for (final base in <Map<String, Object?>>[
        {'type': 'string'},
        _titledSingleSelectSchema,
      ]) {
        for (final key in ['allOf', 'anyOf', 'not']) {
          for (final combinatorValue in <Object?>[
            <Object?>[
              <String, Object?>{'type': 'string'},
            ],
            'invalid',
            null,
            <String, Object?>{'type': 'string'},
          ]) {
            expect(
              isValidProperty({...base, key: combinatorValue}),
              isFalse,
              reason: '$key: $combinatorValue',
            );
          }
        }
      }
    });

    test('validates sibling properties alongside titled enums', () {
      expect(
        ElicitRequest.validateRequestedSchema(
          ObjectSchema(
            properties: {
              'selection': const Schema.fromMap(_titledSingleSelectSchema),
              'nested': ObjectSchema(properties: {'child': StringSchema()}),
            },
          ),
        ),
        isFalse,
      );
    });

    test('invalid primitive, enum, and root schemas', () {
      for (final property in <Map<String, Object?>>[
        // Missing or invalid types.
        {},
        {'type': null},
        {'type': 7},
        {
          'type': ['string'],
        },
        {'type': 'null'},
        {'type': 'unknown'},
        // Disallowed or mistyped string keywords.
        {'type': 'string', 'pattern': r'^(a+)+$'},
        {'type': 'string', 'pattern': '['},
        {'type': 'string', 'minLength': '1'},
        {'type': 'string', 'maxLength': '1'},
        {'type': 'string', 'default': 5},
        {'type': 'string', 'format': 5},
        {'type': 'string', 'format': 'bogus'},
        {'type': 'string', 'title': 5},
        {'type': 'string', 'description': 5},
        {'type': 'string', 'const': 'a'},
        // Invalid single-select and legacy enums.
        {'type': 'string', 'enum': 'a'},
        {'type': 'string', 'enum': null},
        {
          'type': 'string',
          'enum': {'a', 'b'},
        },
        {
          'type': 'string',
          'enum': [1, 2],
        },
        {
          'type': 'string',
          'enum': ['a', 1],
        },
        {
          'type': 'string',
          'enum': ['a'],
          'oneOf': _titledSingleSelectSchema['oneOf'],
        },
        {
          'type': 'string',
          'enum': ['a', 'b'],
          'enumNames': ['A'],
        },
        {
          'type': 'string',
          'enum': ['a'],
          'enumNames': 'bad',
        },
        {
          'type': 'string',
          'enum': ['a'],
          'enumNames': [1],
        },
        {
          'type': 'string',
          'enum': ['a'],
          'enumNames': null,
        },
        {
          'type': 'string',
          'enum': ['a'],
          'enumNames': {'A'},
        },
        {
          'type': 'string',
          'enumNames': ['A'],
        },
        {
          'type': 'string',
          'oneOf': _titledSingleSelectSchema['oneOf'],
          'enumNames': ['A'],
        },
        // Non-string primitives with enum keys or bad bounds.
        {
          'type': 'number',
          'enum': [1, 2],
        },
        {
          'type': 'number',
          'enumNames': ['One'],
        },
        {'type': 'number', 'minimum': '0'},
        {'type': 'number', 'default': '1'},
        {
          'type': 'integer',
          'enum': [1, 2],
        },
        {
          'type': 'integer',
          'enumNames': ['One'],
        },
        {'type': 'integer', 'maximum': '10'},
        {'type': 'boolean', 'enum': 'bad'},
        {
          'type': 'boolean',
          'enumNames': ['True'],
        },
        {'type': 'boolean', 'default': 'true'},
        // Invalid deprecated `type: 'enum'` schemas.
        {'type': 'enum', 'enum': 'bad'},
        {
          'type': 'enum',
          'enum': [1, 2],
        },
        {
          'type': 'enum',
          'enumNames': ['A'],
        },
        {
          'type': 'enum',
          'enum': ['a', 'b'],
          'enumNames': ['A'],
        },
        {'type': 'enum', 'pattern': '['},
        {'type': 'enum', 'minLength': '1'},
      ]) {
        expect(isValidProperty(property), isFalse, reason: '$property');
      }

      // Invalid root schemas.
      for (final root in <Map<String, Object?>>[
        {'type': 7},
        {
          'type': ['object'],
        },
        {'type': 'object', 'properties': null},
        {'type': 'object', 'properties': 'not a map'},
        {'type': 'object', 'properties': <Object?>[]},
        {
          'type': 'object',
          'properties': {'a': 'not a schema'},
        },
        {
          'type': 'object',
          'properties': {'a': null},
        },
        {
          'type': 'object',
          'properties': <Object?, Object?>{
            1: {'type': 'string'},
          },
        },
        {
          'type': 'object',
          'properties': {
            'a': <Object?, Object?>{'type': 'string'},
          },
        },
        {
          'type': 'object',
          'properties': <String, Object?>{},
          'allOf': [
            {'type': 'object'},
          ],
        },
        {
          'type': 'object',
          'properties': <String, Object?>{},
          'oneOf': [
            {'type': 'object'},
          ],
        },
        {
          'type': 'object',
          'properties': <String, Object?>{},
          'additionalProperties': {'type': 'object'},
        },
        {
          'type': 'object',
          'properties': <String, Object?>{},
          'patternProperties': {
            '.*': {'type': 'object'},
          },
        },
        {
          'type': 'object',
          'properties': <String, Object?>{},
          'propertyNames': {'type': 'string'},
        },
        {
          'type': 'object',
          'properties': <String, Object?>{},
          'const': <String, Object?>{},
        },
        {'type': 'object', 'properties': <String, Object?>{}, 'required': 'a'},
        {
          'type': 'object',
          'properties': <String, Object?>{},
          'required': [1],
        },
        {
          'type': 'object',
          'properties': <String, Object?>{},
          'minProperties': '1',
        },
        {
          'type': 'object',
          'properties': <String, Object?>{},
          'maxProperties': '1',
        },
        {
          'type': 'object',
          'properties': <String, Object?>{},
          'unevaluatedProperties': 'no',
        },
        {'type': 'object', 'properties': <String, Object?>{}, r'$schema': 5},
        {'type': 'object', 'properties': <String, Object?>{}, 'title': 5},
      ]) {
        expect(
          ElicitRequest.validateRequestedSchema(ObjectSchema.fromMap(root)),
          isFalse,
          reason: 'root: $root',
        );
      }
    });

    test('a form takes both multi-select enum schemas', () {
      for (final schema in _validMultiSelectSchemas) {
        final requestedSchema = ObjectSchema(
          properties: {'selection': Schema.fromMap(schema)},
        );
        expect(ElicitRequest.validateRequestedSchema(requestedSchema), isTrue);
        final request = ElicitRequest.form(
          message: 'Pick your colours',
          requestedSchema: requestedSchema,
        );
        final wire = jsonDecode(jsonEncode(request)) as Map<String, Object?>;
        expect(
          ElicitRequest.validateRequestedSchema(
            ObjectSchema.fromMap(
              wire['requestedSchema'] as Map<String, Object?>,
            ),
          ),
          isTrue,
        );
      }
    });

    test('validateRequestedSchema refuses invalid multi-select arrays', () {
      for (final property in <Map<String, Object?>>[
        // Freeform list, non-map items, and null items.
        Schema.list(items: Schema.string()) as Map<String, Object?>,
        {'type': 'array', 'items': 'red'},
        {'type': 'array', 'items': null},
        // Invalid untitled multi-select items.
        {
          'type': 'array',
          'items': {
            'type': 'number',
            'enum': ['red', 'green'],
          },
        },
        {
          'type': 'array',
          'items': {
            'type': 'string',
            'enum': [1, 2],
          },
        },
        {
          'type': 'array',
          'items': {'type': 'string', 'enum': null},
        },
        {
          'type': 'array',
          'items': {'type': 'string', 'enum': 'red'},
        },
        {
          'type': 'array',
          'items': {
            'type': 'string',
            'enum': {'red', 'green'},
          },
        },
        // Invalid titled multi-select items.
        {
          'type': 'array',
          'items': {
            'anyOf': [
              {'title': 'Red'},
            ],
          },
        },
        {
          'type': 'array',
          'items': {
            'anyOf': [
              {'const': '#FF0000'},
            ],
          },
        },
        {
          'type': 'array',
          'items': {'anyOf': null},
        },
        {
          'type': 'array',
          'items': {
            'anyOf': ['red'],
          },
        },
        {
          'type': 'array',
          'items': {
            'anyOf': {'const': '#FF0000', 'title': 'Red'},
          },
        },
        {
          'type': 'array',
          'items': {
            'anyOf': {
              {'const': '#FF0000', 'title': 'Red'},
            },
          },
        },
        // Mixed keys, combinators, bad item type, and prefixItems.
        {
          'type': 'array',
          'items': {
            'type': 'string',
            'enum': ['red'],
            'anyOf': [
              {'const': '#FF0000', 'title': 'Red'},
            ],
          },
        },
        {
          'type': 'array',
          'items': {
            'type': 'string',
            'enum': ['red'],
            'allOf': [
              {'type': 'object'},
            ],
          },
        },
        {
          'type': 'array',
          'items': {
            'anyOf': [
              {'const': '#FF0000', 'title': 'Red'},
            ],
            'oneOf': [
              {'type': 'object'},
            ],
          },
        },
        {
          'type': 'array',
          'items': {
            'type': 'number',
            'anyOf': [
              {'const': '#FF0000', 'title': 'Red'},
            ],
          },
        },
        {
          'type': 'array',
          'items': {
            'type': 7,
            'anyOf': [
              {'const': '#FF0000', 'title': 'Red'},
            ],
          },
        },
        {
          'type': 'array',
          'prefixItems': [
            {'type': 'object'},
          ],
          'items': {
            'type': 'string',
            'enum': ['red'],
          },
        },
      ]) {
        expect(isValidProperty(property), isFalse, reason: '$property');
      }
    });

    test('ElicitRequest.form asserts on invalid schemas', () {
      for (final requestedSchema in <ObjectSchema>[
        ObjectSchema(
          properties: {
            'selection': const Schema.fromMap({
              'type': 'string',
              'oneOf': 'invalid',
            }),
          },
        ),
        ObjectSchema(
          properties: {
            'selection': const Schema.fromMap({
              'type': 'string',
              'enum': [1, 2],
            }),
          },
        ),
        ObjectSchema(
          properties: {'freeform': Schema.list(items: Schema.string())},
        ),
        ObjectSchema(
          properties: {
            'selection': Schema.fromMap(_validMultiSelectSchemas.first),
            'nested': ObjectSchema(),
          },
        ),
        // A legacy array-valued `not` combinator is still rejected.
        ObjectSchema(
          properties: {
            'selection': const Schema.fromMap({
              'type': 'string',
              'not': [
                {'type': 'string'},
              ],
            }),
          },
        ),
        // Boolean schemas are not primitive elicitation property schemas.
        ObjectSchema(properties: {'flag': const Schema.fromBool(true)}),
      ]) {
        expect(
          () => ElicitRequest.form(
            message: 'Pick your colours',
            requestedSchema: requestedSchema,
          ),
          throwsA(isA<AssertionError>()),
        );
      }
    }, testOn: '!exe');

    test('server can elicit information from client', () async {
      final elicitationCompleter = Completer<ElicitResult>();
      final environment = TestEnvironment(
        TestMCPClientWithElicitationSupport(
          elicitationHandler: (request) {
            return elicitationCompleter.future;
          },
        ),
        TestMCPServerWithElicitationRequestSupport.new,
      );
      final server = environment.server;
      unawaited(server.initialized);
      await environment.serverConnection.initialize(
        InitializeRequest(
          protocolVersion: ProtocolVersion.lastLegacyVersion,
          capabilities: environment.client.capabilities,
          clientInfo: environment.client.implementation,
        ),
      );

      final elicitationRequest = server.sendRequest<ElicitResult>(
        ElicitRequest.methodName,
        request: ElicitRequest.form(
          message: 'What is your name?',
          requestedSchema: ObjectSchema(
            properties: {'name': StringSchema(description: 'Your name')},
            required: ['name'],
          ),
        ),
      );

      elicitationCompleter.complete(
        ElicitResult(
          action: ElicitationAction.accept,
          content: {'name': 'John Doe'},
        ),
      );

      final result = await elicitationRequest;
      expect(result.action, ElicitationAction.accept);
      expect(result.content, {'name': 'John Doe'});
    });
  });
}

final class TestMCPClientWithElicitationSupport extends TestMCPClient
    with ElicitationSupport {
  TestMCPClientWithElicitationSupport({required this.elicitationHandler});

  FutureOr<ElicitResult> Function(ElicitRequest request) elicitationHandler;

  @override
  FutureOr<ElicitResult> handleElicitation(ElicitRequest request, _) {
    return elicitationHandler(request);
  }
}

base class TestMCPServerWithElicitationRequestSupport extends TestMCPServer
    with LoggingSupport, ElicitationRequestSupport {
  TestMCPServerWithElicitationRequestSupport(super.channel);
}
