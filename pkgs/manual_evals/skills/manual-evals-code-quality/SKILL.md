---
name: manual-evals-code-quality
description: Grades the Dart code in a directory from A+ to F by the problems the Dart analyzer reports in it, and lists the most frequent problems and the files with the most. Use to check the code an agent wrote, or to compare the code from different runs, for example in A/B evaluations.
---

# Code quality

1. If the directory to grade has a `pubspec.yaml`, run `dart pub get` in it
   first. Imports that can't be resolved are reported as errors.
2. Run the script from this skill's directory, with the absolute path of the
   directory to grade (a relative path is read relative to this skill's
   directory):
   ```bash
   dart run scripts/code_quality.dart <directory>
   ```
3. Show the user the Markdown report it prints.
