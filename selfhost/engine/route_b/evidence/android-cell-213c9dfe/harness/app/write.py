"""write.py <app dir> <code tag> <greeting> <blob seed> <blob KiB>: writes lib/main.dart and the two assets.

The app logs shape:code, shape:asset (the text asset) and shape:blob (size and sha256 prefix of the
binary asset), so a launch's log says which code and which asset bytes the device ran.
"""
import hashlib
import os
import random
import sys

app, code, greeting, seed, kib = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), int(sys.argv[5])
os.makedirs(f'{app}/assets', exist_ok=True)
os.makedirs(f'{app}/lib', exist_ok=True)
with open(f'{app}/assets/greeting.txt', 'w') as f:
    f.write(greeting + '\n')
rnd = random.Random(seed)
blob = bytes(rnd.getrandbits(8) for _ in range(kib * 1024))
with open(f'{app}/assets/blob.bin', 'wb') as f:
    f.write(blob)
MAIN = '''import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void log(String shape, Object? value) => debugPrint('shape:$shape=$value');

// Crash trigger for the native crash check: the harness pushes this file into the app's
// external files dir; its content is `segv` (write through a bad pointer, dart:ffi) or `abort` (libc abort()).
const triggerPath = '/sdcard/Android/data/dev.selfhost.assets.android/files/crash_trigger';

void pollTrigger() {
  Timer.periodic(const Duration(seconds: 1), (t) {
    try {
      final f = File(triggerPath);
      if (!f.existsSync()) return;
      final what = f.readAsStringSync().trim();
      f.deleteSync();
      log('crash', 'triggering $what');
      if (what == 'segv') {
        Pointer<Int32>.fromAddress(8).value = 1;
      } else if (what == 'abort') {
        DynamicLibrary.process().lookupFunction<Void Function(), void Function()>('abort')();
      }
    } on Object catch (e) {
      log('crash', 'ERROR $e');
    }
  });
}

const codeTag = '@CODE@';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  log('code', codeTag);
  pollTrigger();
  var greeting = '?';
  try {
    greeting = (await rootBundle.loadString('assets/greeting.txt', cache: false)).trim();
    log('asset', greeting);
  } on Object catch (e) {
    log('asset', 'ERROR $e');
  }
  try {
    final b = await rootBundle.load('assets/blob.bin');
    final bytes = b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes);
    log('blob', '${bytes.length} ${sha256.convert(bytes).toString().substring(0, 16)}');
  } on Object catch (e) {
    log('blob', 'ERROR $e');
  }
  runApp(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: Text('$codeTag\\n$greeting', textScaler: const TextScaler.linear(2)),
        ),
      ),
    ),
  );
}
'''
with open(f'{app}/lib/main.dart', 'w') as f:
    f.write(MAIN.replace('@CODE@', code))
print(f'wrote code={code} greeting={greeting!r} blob={len(blob)} {hashlib.sha256(blob).hexdigest()[:16]}')
