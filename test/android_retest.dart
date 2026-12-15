import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:filegym/core/utils/csv_records.dart';
import 'package:filegym/core/utils/file_converter.dart';
import 'package:filegym/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;

import 'android_retest_fixtures.dart';

void main() => runApp(const MaterialApp(home: RetestScreen()));

/// Separate debug-only build target. The release app does not import this file.
class RetestScreen extends StatefulWidget {
  const RetestScreen({super.key});

  @override
  State<RetestScreen> createState() => _RetestScreenState();
}

class _RetestScreenState extends State<RetestScreen> {
  final results = <String>[];
  bool running = false;

  void log(String line) {
    debugPrint('FILEGYM_QA $line');
    if (mounted) setState(() => results.add(line));
  }

  void require(bool condition, String message) {
    if (!condition) throw StateError(message);
  }

  Future<void> run() async {
    setState(() {
      running = true;
      results.clear();
    });
    final temp = await Directory.systemTemp.createTemp('FileGymAndroidRetest-');
    for (final fixture in fixtureData.entries) {
      await File(
        p.join(temp.path, fixture.key),
      ).writeAsBytes(base64Decode(fixture.value));
    }
    var passed = 0;
    var failed = 0;
    Future<void> check(String title, Future<void> Function() action) async {
      try {
        await action();
        passed++;
        log('PASS $title');
      } catch (error) {
        failed++;
        log('FAIL $title: $error');
      }
    }

    Future<File> convert(String name, String format) async {
      return File(
        await FileConverter.convert(
          sourcePath: p.join(temp.path, name),
          targetFormat: format,
        ),
      );
    }

    Future<void> save(File file, String label) async {
      final saved = await FileConverter.saveToDownloads(file, 'retest-$label');
      log('SAVED $saved');
      if (Platform.isAndroid) {
        final exported = File('/storage/emulated/0/Download/$saved');
        require(await exported.exists(), 'File not in Downloads.');
        final expected = await file.readAsBytes();
        final actual = await exported.readAsBytes();
        require(
          actual.length == expected.length &&
              List.generate(
                actual.length,
                (i) => actual[i] == expected[i],
              ).every((same) => same),
          'Saved bytes differ.',
        );
      }
    }

    await check('Fresh-install Save and JPG to real WebP', () async {
      final output = await convert('qa-image-2.jpg', 'WEBP');
      final bytes = await output.readAsBytes();
      require(
        utf8.decode(bytes.take(4).toList(), allowMalformed: true) == 'RIFF' &&
            utf8.decode(bytes.sublist(8, 12), allowMalformed: true) == 'WEBP',
        'Not a WebP file.',
      );
      final decoded = image.decodeWebP(bytes);
      require(
        decoded?.width == 320 && decoded?.height == 180,
        'Wrong WebP dimensions.',
      );
      await save(output, 'image.webp');
    });
    await check('PNG to JPG', () async {
      final output = await convert('qa-image-320x180.png', 'JPG');
      final decoded = image.decodeJpg(await output.readAsBytes());
      require(
        decoded?.width == 320 && decoded?.height == 180,
        'Wrong JPEG dimensions or format.',
      );
      await save(output, 'image.jpg');
    });
    await check('Quoted CSV to JSON', () async {
      final output = await convert('qa-quoted.csv', 'JSON');
      final rows = jsonDecode(await output.readAsString()) as List;
      require(
        rows.length == 2 &&
            rows[0]['city'] == 'Vizag, AP' &&
            rows[0]['qty'] == '7' &&
            rows[1]['city'] == 'He said "Hi"' &&
            rows[1]['qty'] == '0',
        'CSV values were changed.',
      );
      await save(output, 'quoted.json');
    });
    await check('Valid XLSX to CSV', () async {
      final output = await convert('qa-table.xlsx', 'CSV');
      final rows = CsvRecords.parse(await output.readAsString());
      require(
        rows.length == 2 && rows[1][1] == 'Vizag, AP' && rows[1][2] == '7',
        'Spreadsheet cells were changed.',
      );
      await save(output, 'sheet.csv');
    });
    await check('Two-page PDF to text', () async {
      final output = await convert('qa-two-pages.pdf', 'TXT');
      final text = await output.readAsString();
      require(
        text.contains('ALPHA-101') &&
            text.contains('BETA-202') &&
            text.indexOf('ALPHA-101') < text.indexOf('BETA-202'),
        'PDF page text is missing or out of order.',
      );
      await save(output, 'pdf.txt');
    });
    await check(
      'No-text PDF reports failure without claiming success',
      () async {
        try {
          await convert('qa-no-text.pdf', 'TXT');
        } on FormatException catch (error) {
          require(
            error.message.toString().contains('No selectable text'),
            'Unclear PDF error.',
          );
          return;
        }
        throw StateError('An empty PDF was reported as a successful export.');
      },
    );
    await check('WebP to genuine PNG', () async {
      final output = await convert('qa-real.webp', 'PNG');
      final bytes = await output.readAsBytes();
      const signature = [137, 80, 78, 71, 13, 10, 26, 10];
      require(
        bytes.length >= 24 &&
            List.generate(
              8,
              (i) => bytes[i] == signature[i],
            ).every((same) => same),
        'Output is not PNG.',
      );
      final header = ByteData.sublistView(bytes);
      require(
        header.getUint32(16) == 320 && header.getUint32(20) == 180,
        'Wrong PNG dimensions.',
      );
      await save(output, 'image.png');
    });
    await check('Image resize to 160 by 90', () async {
      final path = await FileConverter.resizeImage(
        sourcePath: p.join(temp.path, 'qa-image-2.jpg'),
        width: 160,
        height: 90,
        targetFormat: 'jpg',
      );
      final output = File(path);
      final decoded = image.decodeJpg(await output.readAsBytes());
      require(
        decoded?.width == 160 && decoded?.height == 90,
        'Wrong resized image.',
      );
      await save(output, 'resized.jpg');
    });
    log('DONE $passed passed, $failed failed');
    if (mounted) setState(() => running = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('FileGym Android retest')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FilledButton(
            onPressed: running ? null : run,
            child: const Text('Run Android retest'),
          ),
          OutlinedButton(
            onPressed: running ? null : app.main,
            child: const Text('Open FileGym'),
          ),
          for (final result in results)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(result),
            ),
        ],
      ),
    );
  }
}
