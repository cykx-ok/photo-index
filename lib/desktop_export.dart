import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'scanner.dart';

typedef ExportOptions = ({int pixels, double quality, bool keepMetadata});

class DesktopExport {
  DesktopExport(this.directory, List<MediaFile> targets, this.options)
    : targets = List.unmodifiable(targets);

  final Directory directory;
  final List<MediaFile> targets;
  final ExportOptions options;
  final _saved = <int>{};
  final _failed = <int>{};
  final _names = <String>{};
  int _inputBytes = 0;
  int _outputBytes = 0;
  int get inputBytes => _inputBytes;
  int get outputBytes => _outputBytes;
  int get completed => _saved.length + _failed.length;
  int get failures => _failed.length;
  int get total => targets.length;

  Future<void> run({
    required Future<Process> Function(ExportOptions) launch,
    required bool Function() shouldStop,
    required void Function(int, bool) processChanged,
    required void Function() progress,
    Duration timeout = const Duration(minutes: 3),
  }) async {
    _failed.clear();
    final work = <int>[
      for (var index = 0; index < targets.length; index++)
        if (!_saved.contains(index)) index,
    ];
    progress();
    if (work.isEmpty || shouldStop()) return;
    final staging = await directory.createTemp('.菜鱼导出-');
    try {
      const batchSize = 80;
      for (
        var start = 0;
        start < work.length && !shouldStop();
        start += batchSize
      ) {
        final requested = <String, int>{};
        final lines = StringBuffer();
        for (final index in work.skip(start).take(batchSize)) {
          final path = targets[index].fullPath;
          if (path.contains(RegExp(r'[\t\r\n]'))) {
            _failed.add(index);
            continue;
          }
          final tempPath = '${staging.path}/$index.jpg';
          requested[tempPath] = index;
          lines.writeln('$path\t$tempPath');
        }
        if (requested.isEmpty) {
          progress();
          continue;
        }
        final process = await launch(options);
        processChanged(process.pid, true);
        final responses = <String, int>{};
        final stdout = process.stdout
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())
            .forEach((line) {
              final fields = line.split('\t');
              if (fields.length == 3 && requested.containsKey(fields[0])) {
                responses[fields[0]] = int.tryParse(fields[2]) ?? 0;
              }
            });
        final stderr = process.stderr.drain<void>();
        final write = _send(process, lines.toString());
        final drained = Future.wait<void>([
          stdout,
          stderr,
          write,
        ], eagerError: true);
        final stopWatch = Timer.periodic(const Duration(milliseconds: 200), (
          _,
        ) {
          if (shouldStop()) process.kill(ProcessSignal.sigkill);
        });
        if (shouldStop()) process.kill(ProcessSignal.sigkill);
        int status;
        try {
          status = await process.exitCode.timeout(
            timeout,
            onTimeout: () {
              process.kill(ProcessSignal.sigkill);
              return -1;
            },
          );
          await drained.timeout(const Duration(seconds: 10));
        } finally {
          stopWatch.cancel();
          processChanged(process.pid, false);
        }
        final interrupted = shouldStop();
        for (final entry in requested.entries) {
          final index = entry.value;
          final temp = File(entry.key);
          final length = responses[entry.key] ?? 0;
          if (length > 0 && await _completeJpeg(temp, length)) {
            try {
              await _publish(temp, targets[index]);
              _saved.add(index);
              _inputBytes += targets[index].size;
              _outputBytes += length;
            } on FileSystemException {
              _failed.add(index);
            }
          } else if (!interrupted &&
              (status == 0 || responses.containsKey(entry.key))) {
            _failed.add(index);
          }
        }
        progress();
        if (status != 0 && !interrupted) {
          throw ProcessException(
            'photocore',
            const ['export'],
            '导出引擎中断或超时',
            status,
          );
        }
      }
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  static Future<void> _send(Process process, String input) async {
    final done = process.stdin.done.then<void>(
      (_) {},
      onError: (Object error) {},
    );
    try {
      process.stdin.write(input);
      await process.stdin.close();
    } on Exception catch (_) {
      await done;
    }
  }

  static Future<bool> _completeJpeg(File file, int expectedLength) async {
    if (expectedLength < 4 || !await file.exists()) return false;
    final reader = await file.open();
    try {
      if (await reader.length() != expectedLength ||
          await reader.readByte() != 0xff ||
          await reader.readByte() != 0xd8) {
        return false;
      }
      await reader.setPosition(expectedLength - 2);
      return await reader.readByte() == 0xff && await reader.readByte() == 0xd9;
    } finally {
      await reader.close();
    }
  }

  Future<void> _publish(File completed, MediaFile source) async {
    final relative = source.relPath.split('/');
    final valid = relative.every(
      (part) => part.isNotEmpty && part != '.' && part != '..',
    );
    final parts = valid
        ? relative
        : [File(source.fullPath).uri.pathSegments.last];
    final name = parts.removeLast();
    final suffix = name.lastIndexOf('.');
    final stem = suffix > 0 ? name.substring(0, suffix) : name;
    final extension = suffix > 0
        ? name.substring(suffix + 1).toLowerCase()
        : '';
    final base = extension.isEmpty || extension == 'jpg' || extension == 'jpeg'
        ? stem
        : '${stem}_$extension';
    var parent = directory.path;
    for (final part in parts) {
      parent = '$parent/$part';
      final type = await FileSystemEntity.type(parent, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        await Directory(parent).create();
      } else if (type != FileSystemEntityType.directory) {
        throw FileSystemException('导出路径中的子目录已被占用', parent);
      }
    }
    for (var version = 1; ; version++) {
      final output = '$parent/$base${version == 1 ? '' : ' ($version)'}.jpg';
      final key = output.toLowerCase();
      if (_names.contains(key) ||
          await FileSystemEntity.type(output, followLinks: false) !=
              FileSystemEntityType.notFound) {
        continue;
      }
      await completed.rename(output);
      _names.add(key);
      break;
    }
  }
}
