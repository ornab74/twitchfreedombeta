import 'dart:io';

const Map<String, String> expected = <String, String>{
  'cryptography': '2.9.0',
  'cryptography_flutter': '2.3.4',
  'flutter_secure_storage': '10.3.1',
  'sqlite3': '3.5.0',
  'http': '1.6.0',
  'flutter_tts': '4.2.5',
  'record': '7.2.0',
  'camera': '0.12.2',
  'battery_plus': '7.1.2',
  'media_kit': '1.2.6',
  'media_kit_video': '2.0.1',
  'video_player': '2.13.0',
};
const Map<String, String> newerButPotentiallyConstrained = <String, String>{};

void main(List<String> arguments) {
  final strict = arguments.contains('--strict');
  final lock = File('pubspec.lock');
  if (!lock.existsSync()) {
    stderr.writeln('pubspec.lock is missing. Run flutter pub get first.');
    exitCode = strict ? 2 : 0;
    return;
  }

  final resolved = _parseLock(lock.readAsLinesSync());
  final mismatches = <String>[];
  for (final entry in expected.entries) {
    final actual = resolved[entry.key];
    if (actual == null) {
      mismatches.add(
        '${entry.key}: expected ${entry.value}, package not present',
      );
    } else if (actual != entry.value) {
      mismatches.add('${entry.key}: expected ${entry.value}, resolved $actual');
    }
  }

  stdout.writeln('Resolved packages inspected: ${resolved.length}');
  if (mismatches.isEmpty) {
    stdout.writeln(
      'The studio direct dependency baseline matches all present packages.',
    );
  } else {
    stdout.writeln('Resolution differences (${mismatches.length}):');
    for (final mismatch in mismatches) {
      stdout.writeln('  - $mismatch');
    }
  }

  stdout.writeln('\nNewer transitive versions reported by pub but not forced:');
  for (final entry in newerButPotentiallyConstrained.entries) {
    stdout.writeln('  - ${entry.key} ${entry.value}');
  }
  stdout.writeln(
    'These remain solver-owned because forcing Flutter SDK or native-asset '
    'transitives can break the package graph or ABI.',
  );

  if (strict && mismatches.isNotEmpty) exitCode = 1;
}

Map<String, String> _parseLock(List<String> lines) {
  final result = <String, String>{};
  String? current;
  for (final line in lines) {
    final package = RegExp(r'^  ([A-Za-z0-9_]+):$').firstMatch(line);
    if (package != null) {
      current = package.group(1);
      continue;
    }
    if (current == null) continue;
    final version = RegExp(r'^    version: "?([^"\s]+)"?$').firstMatch(line);
    if (version != null) {
      result[current] = version.group(1)!;
      current = null;
    }
  }
  return result;
}
