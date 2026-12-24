import 'dart:io';

void main() {
  _patchAndroid();
  _patchApple();
  _patchLinux();
  _repairToolPermissions();
  stdout.writeln(
    'Generated platform security/capability configuration applied.',
  );
}

void _patchAndroid() {
  final gradle = File('android/app/build.gradle.kts');
  if (gradle.existsSync()) {
    var text = gradle.readAsStringSync();
    text = text.replaceFirst('minSdk = flutter.minSdkVersion', 'minSdk = 30');
    if (!text.contains('abiFilters += listOf("arm64-v8a")')) {
      text = text.replaceFirst(
        'minSdk = 30',
        'minSdk = 30\n        ndk { abiFilters += listOf("arm64-v8a") }',
      );
    }
    gradle.writeAsStringSync(text);
  }

  final manifest = File('android/app/src/main/AndroidManifest.xml');
  if (manifest.existsSync()) {
    var text = manifest.readAsStringSync();
    if (!text.contains('android.permission.INTERNET')) {
      text = text.replaceFirst(
        '<manifest xmlns:android="http://schemas.android.com/apk/res/android">',
        '<manifest xmlns:android="http://schemas.android.com/apk/res/android">\n'
            '    <uses-permission android:name="android.permission.INTERNET" />',
      );
    }
    for (final permission in ['CAMERA', 'RECORD_AUDIO']) {
      if (!text.contains('android.permission.$permission')) {
        text = text.replaceFirst(
          '<application',
          '<uses-permission android:name="android.permission.$permission" />\n    <application',
        );
      }
    }
    if (!text.contains('android.hardware.camera.any')) {
      text = text.replaceFirst(
        '<application',
        '<uses-feature android:name="android.hardware.camera.any" android:required="false" />\n    <application',
      );
    }
    if (!text.contains('android.intent.action.TTS_SERVICE')) {
      final query =
          '<intent><action android:name="android.intent.action.TTS_SERVICE" /></intent>';
      text = text.contains('<queries>')
          ? text.replaceFirst('<queries>', '<queries>\n        $query')
          : text.replaceFirst(
              '</manifest>',
              '<queries>$query</queries>\n</manifest>',
            );
    }
    if (!text.contains('android:usesCleartextTraffic')) {
      text = text.replaceFirst(
        '<application',
        '<application android:usesCleartextTraffic="false"',
      );
    }
    manifest.writeAsStringSync(text);
  }
}

void _patchApple() {
  for (final path in ['ios/Runner/Info.plist', 'macos/Runner/Info.plist']) {
    final file = File(path);
    if (!file.existsSync()) continue;
    var text = file.readAsStringSync();
    for (final entry in const {
      'NSCameraUsageDescription':
          'Preview and broadcast the camera when you start capture.',
      'NSMicrophoneUsageDescription':
          'Capture broadcast audio and pause chat speech while you are speaking, when enabled.',
    }.entries) {
      if (!text.contains(entry.key)) {
        final end = text.lastIndexOf('</dict>');
        if (end >= 0)
          text =
              '${text.substring(0, end)}<key>${entry.key}</key>\n<string>${entry.value}</string>\n${text.substring(end)}';
      }
    }
    file.writeAsStringSync(text);
  }
  const deploymentTargets = <String, (String, String)>{
    'ios/Runner.xcodeproj/project.pbxproj': (
      'IPHONEOS_DEPLOYMENT_TARGET',
      '16.0',
    ),
    'macos/Runner.xcodeproj/project.pbxproj': (
      'MACOSX_DEPLOYMENT_TARGET',
      '12.0',
    ),
  };
  for (final entry in deploymentTargets.entries) {
    final file = File(entry.key);
    if (!file.existsSync()) continue;
    final (setting, version) = entry.value;
    final text = file.readAsStringSync().replaceAll(
      RegExp('$setting = [^;]+;'),
      '$setting = $version;',
    );
    file.writeAsStringSync(text);
  }

  for (final path in <String>['ios/Podfile', 'macos/Podfile']) {
    final file = File(path);
    if (!file.existsSync()) continue;
    var text = file.readAsStringSync();
    final target = path.startsWith('ios')
        ? "platform :ios, '16.0'"
        : "platform :osx, '12.0'";
    final pattern = path.startsWith('ios')
        ? RegExp(r"#?\s*platform :ios, '[^']+'")
        : RegExp(r"#?\s*platform :osx, '[^']+'");
    if (pattern.hasMatch(text)) {
      text = text.replaceFirst(pattern, target);
    } else {
      text = '$target\n$text';
    }
    file.writeAsStringSync(text);
  }

  for (final path in <String>[
    'macos/Runner/DebugProfile.entitlements',
    'macos/Runner/Release.entitlements',
  ]) {
    final file = File(path);
    if (!file.existsSync()) continue;
    var text = file.readAsStringSync();
    if (!text.contains('com.apple.security.network.client')) {
      text = text.replaceFirst(
        '</dict>',
        '\t<key>com.apple.security.network.client</key>\n\t<true/>\n</dict>',
      );
    }
    for (final entitlement in [
      'com.apple.security.device.camera',
      'com.apple.security.device.audio-input',
    ]) {
      if (!text.contains(entitlement)) {
        text = text.replaceFirst(
          '</dict>',
          '<key>$entitlement</key>\n<true/>\n</dict>',
        );
      }
    }
    file.writeAsStringSync(text);
  }
}

void _patchLinux() {
  final template = File('tool/linux_main_software.cc');
  final destination = File('linux/runner/main.cc');
  if (!template.existsSync() || !destination.parent.existsSync()) return;
  destination.writeAsStringSync(template.readAsStringSync());

  stdout.writeln(
    'Linux runner configured for responsive Crostini X11 with a capability-'
    'based CPU-OpenGL fallback and isolated media workloads.',
  );
}

void _repairToolPermissions() {
  if (Platform.isWindows) return;
  for (final path in <String>[
    'tool/bootstrap.sh',
    'tool/verify_linux_ready.sh',
  ]) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final result = Process.runSync('chmod', <String>['u+x', path]);
    if (result.exitCode != 0) {
      stderr.writeln(
        'Warning: could not mark $path executable. Run: chmod +x $path',
      );
    }
  }
}
