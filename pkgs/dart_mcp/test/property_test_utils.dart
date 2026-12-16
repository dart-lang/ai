// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:math';

import 'package:test/test.dart';

/// A generator of random values for property-based tests.
final class Gen<T> {
  final T Function(Random random) _generate;

  const Gen(this._generate);

  /// Generates a value from [random].
  T generate(Random random) => _generate(random);

  /// Transforms generated values with [transform].
  Gen<R> map<R>(R Function(T value) transform) =>
      Gen((random) => transform(_generate(random)));
}

/// Runs [body] on [maxExamples] values from [generator].
void forAll<T>(
  Gen<T> generator,
  void Function(T value) body, {
  int maxExamples = 100,
  required int seed,
}) {
  final random = Random(seed);
  for (var i = 0; i < maxExamples; i++) {
    final value = generator.generate(random);
    try {
      body(value);
    } on Object catch (e, st) {
      final message = e is TestFailure ? e.message : e.toString();
      Error.throwWithStackTrace(
        TestFailure('Property failed on example $i (seed: $seed):\n$message'),
        st,
      );
    }
  }
}

/// A generator that always produces `null`.
const Gen<Null> null_ = Gen(_generateNull);

/// Always returns `null`.
Null _generateNull(Random _) => null;

/// Generates booleans.
Gen<bool> boolean() => Gen((random) => random.nextBool());

/// Always generates [value].
Gen<T> constant<T>(T value) => Gen((_) => value);

/// Picks a random element from [values].
Gen<T> constantFrom<T>(List<T> values) {
  if (values.isEmpty) {
    throw ArgumentError.value(values, 'values', 'must not be empty');
  }
  return Gen((random) => values[random.nextInt(values.length)]);
}

/// Generates integers in `[min, max]` (inclusive), biased toward boundaries.
Gen<int> integer({int min = -100, int max = 100}) {
  if (min > max) {
    throw ArgumentError('min ($min) must be <= max ($max)');
  }
  final span = max - min;
  final boundaries = [min, max, if (min < 0 && max > 0) 0];
  return Gen((random) {
    if (random.nextInt(6) == 0) {
      return boundaries[random.nextInt(boundaries.length)];
    }
    return min + random.nextInt(span + 1);
  });
}

/// Generates doubles, including `NaN`, `±Infinity`, and boundary values.
Gen<double> float() {
  const specials = [
    0.0,
    -0.0,
    1.0,
    -1.0,
    double.maxFinite,
    -double.maxFinite,
    double.minPositive,
    double.nan,
    double.infinity,
    double.negativeInfinity,
  ];
  return Gen((random) {
    if (random.nextInt(4) == 0) {
      return specials[random.nextInt(specials.length)];
    }
    final mantissa = random.nextDouble() * 2 - 1;
    final exponent = random.nextInt(12) - 4;
    return mantissa * pow(10, exponent);
  });
}

/// Generates printable ASCII strings with length in `[minLength, maxLength]`.
Gen<String> string({int minLength = 0, int maxLength = 10}) {
  if (minLength < 0 || minLength > maxLength) {
    throw ArgumentError('Invalid string length bounds: $minLength..$maxLength');
  }
  return Gen((random) {
    final length = _pickLength(random, minLength, maxLength);
    return String.fromCharCodes(
      Iterable.generate(length, (_) => 0x20 + random.nextInt(0x5f)),
    );
  });
}

/// Picks a random generator from [generators].
Gen<T> oneOf<T>(List<Gen<T>> generators) {
  if (generators.isEmpty) {
    throw ArgumentError.value(generators, 'generators', 'must not be empty');
  }
  return Gen(
    (random) => generators[random.nextInt(generators.length)].generate(random),
  );
}

/// Picks a generator according to its weight.
Gen<T> frequency<T>(List<(int, Gen<T>)> weighted) {
  if (weighted.isEmpty) {
    throw ArgumentError.value(weighted, 'weighted', 'must not be empty');
  }
  var total = 0;
  for (final (weight, _) in weighted) {
    if (weight <= 0) {
      throw ArgumentError.value(weight, 'weight', 'must be positive');
    }
    total += weight;
  }
  return Gen((random) {
    var target = random.nextInt(total);
    for (final (weight, generator) in weighted) {
      if (target < weight) return generator.generate(random);
      target -= weight;
    }
    return weighted.last.$2.generate(random);
  });
}

/// Generates lists of [element] with length in `[minLength, maxLength]`.
Gen<List<T>> list<T>(
  Gen<T> element, {
  int minLength = 0,
  int maxLength = 10,
  bool unique = false,
}) {
  if (minLength < 0 || minLength > maxLength) {
    throw ArgumentError('Invalid list length bounds: $minLength..$maxLength');
  }
  return Gen((random) {
    final length = _pickLength(random, minLength, maxLength);
    if (!unique) {
      return [for (var i = 0; i < length; i++) element.generate(random)];
    }
    final result = <T>{};
    final maxAttempts = (length + 1) * 10;
    for (var i = 0; i < maxAttempts && result.length < length; i++) {
      result.add(element.generate(random));
    }
    if (result.length < minLength) {
      throw StateError(
        'Could not generate $minLength unique elements after $maxAttempts '
        'attempts (got ${result.length})',
      );
    }
    return result.toList();
  });
}

/// Generates maps with entry count in `[minLength, maxLength]`.
Gen<Map<K, V>> map<K, V>(
  Gen<K> key,
  Gen<V> value, {
  int minLength = 0,
  int maxLength = 10,
}) {
  if (minLength < 0 || minLength > maxLength) {
    throw ArgumentError('Invalid map length bounds: $minLength..$maxLength');
  }
  return Gen((random) {
    final length = _pickLength(random, minLength, maxLength);
    final result = <K, V>{};
    final maxAttempts = (length + 1) * 10;
    for (var i = 0; i < maxAttempts && result.length < length; i++) {
      final k = key.generate(random);
      if (!result.containsKey(k)) {
        result[k] = value.generate(random);
      }
    }
    if (result.length < minLength) {
      throw StateError(
        'Could not generate $minLength distinct keys after $maxAttempts '
        'attempts (got ${result.length})',
      );
    }
    return result;
  });
}

/// Picks a random length in `[minLength, maxLength]` (inclusive).
int _pickLength(Random random, int minLength, int maxLength) =>
    minLength + random.nextInt(maxLength - minLength + 1);

/// Builds a recursive generator from [base], bounded by [maxDepth].
Gen<T> recursive<T>(
  Gen<T> base,
  Gen<T> Function(Gen<T> child) extend, {
  required int maxDepth,
}) {
  var current = base;
  for (var i = 0; i < maxDepth; i++) {
    current = extend(current);
  }
  return current;
}

/// Combines 2 generators into a record.
Gen<(T1, T2)> combine2<T1, T2>(Gen<T1> g1, Gen<T2> g2) =>
    Gen((r) => (g1.generate(r), g2.generate(r)));

/// Combines 3 generators into a record.
Gen<(T1, T2, T3)> combine3<T1, T2, T3>(Gen<T1> g1, Gen<T2> g2, Gen<T3> g3) =>
    Gen((r) => (g1.generate(r), g2.generate(r), g3.generate(r)));

/// Combines 4 generators into a record.
Gen<(T1, T2, T3, T4)> combine4<T1, T2, T3, T4>(
  Gen<T1> g1,
  Gen<T2> g2,
  Gen<T3> g3,
  Gen<T4> g4,
) => Gen(
  (r) => (g1.generate(r), g2.generate(r), g3.generate(r), g4.generate(r)),
);

/// Combines 5 generators into a record.
Gen<(T1, T2, T3, T4, T5)> combine5<T1, T2, T3, T4, T5>(
  Gen<T1> g1,
  Gen<T2> g2,
  Gen<T3> g3,
  Gen<T4> g4,
  Gen<T5> g5,
) => Gen(
  (r) => (
    g1.generate(r),
    g2.generate(r),
    g3.generate(r),
    g4.generate(r),
    g5.generate(r),
  ),
);

/// Combines 6 generators into a record.
Gen<(T1, T2, T3, T4, T5, T6)> combine6<T1, T2, T3, T4, T5, T6>(
  Gen<T1> g1,
  Gen<T2> g2,
  Gen<T3> g3,
  Gen<T4> g4,
  Gen<T5> g5,
  Gen<T6> g6,
) => Gen(
  (r) => (
    g1.generate(r),
    g2.generate(r),
    g3.generate(r),
    g4.generate(r),
    g5.generate(r),
    g6.generate(r),
  ),
);
