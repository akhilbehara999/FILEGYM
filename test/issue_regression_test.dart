import 'dart:convert';
import 'dart:io';

import 'package:filegym/core/utils/csv_records.dart';
import 'package:filegym/core/utils/file_converter.dart';
import 'package:filegym/features/home/presentation/workspace_tools.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  setUp(
    () async => temp = await Directory.systemTemp.createTemp('filegym-qa-'),
  );
  tearDown(() async => temp.delete(recursive: true));

  Future<File> convert(String input, String format) async {
    final copy = await File(
      'test/fixtures/$input',
    ).copy(p.join(temp.path, input));
    final output = File(
      await FileConverter.convert(sourcePath: copy.path, targetFormat: format),
    );
    addTearDown(() async {
      if (await output.exists()) await output.delete();
    });
    return output;
  }

  test('CSV to JSON keeps quoted fields and escaped quotes', () async {
    final output = await convert('qa-quoted.csv', 'JSON');
    final rows = jsonDecode(await output.readAsString()) as List<dynamic>;
    expect(rows[0], {'id': 'A1', 'city': 'Vizag, AP', 'qty': '7'});
    expect(rows[1], {'id': 'A2', 'city': 'He said "Hi"', 'qty': '0'});
  });

  test('CSV multiline fields, CRLF, blank values and BOM are handled', () {
    expect(
      CsvRecords.toObjects('\uFEFFid,note,qty\r\n007,"first\r\nsecond",\r\n'),
      [
        {'id': '007', 'note': 'first\r\nsecond', 'qty': ''},
      ],
    );
    expect(() => CsvRecords.toObjects('a,b\n1,2,3'), throwsFormatException);
    expect(() => CsvRecords.toObjects('a,b\n"1,2'), throwsFormatException);
    expect(() => CsvRecords.toObjects('a,a\n1,2'), throwsFormatException);
  });

  test(
    'valid openpyxl XLSX exports text and numbers with CSV escaping',
    () async {
      final output = await convert('qa-table.xlsx', 'CSV');
      expect(CsvRecords.parse(await output.readAsString()), [
        ['id', 'city', 'qty'],
        ['A1', 'Vizag, AP', '7'],
      ]);
    },
  );

  test(
    'valid transparent or opaque PNG can be exported as a real JPG',
    () async {
      final output = await convert('qa-image-320x180.png', 'JPG');
      final decoded = img.decodeJpg(await output.readAsBytes());
      expect(decoded, isNotNull);
      expect([decoded!.width, decoded.height], [320, 180]);
    },
  );

  test('compressed text PDF exports text from both pages', () async {
    final output = await convert('qa-two-pages.pdf', 'TXT');
    final text = await output.readAsString();
    expect(text, contains('ALPHA-101'));
    expect(text, contains('BETA-202'));
    expect(text.indexOf('ALPHA-101'), lessThan(text.indexOf('BETA-202')));
  });

  test(
    'unsafe destination names are rejected before touching storage',
    () async {
      final source = await File(
        p.join(temp.path, 'file.txt'),
      ).writeAsString('QA');
      for (final name in ['../file.txt', r'a\b.txt', '..', '']) {
        await expectLater(
          FileConverter.saveToDownloads(source, name),
          throwsFormatException,
        );
      }
    },
  );

  test('PDF without selectable text rejects a placeholder export', () async {
    await expectLater(convert('qa-no-text.pdf', 'TXT'), throwsFormatException);
  });

  for (final (width, scale) in [(360.0, 1.0), (320.0, 1.0), (360.0, 2.0)]) {
    testWidgets(
      'workspace long card fits at ${width.toInt()}dp, text scale $scale',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        const title = 'AI Documentation';
        const subtitle = 'Scan + Enhance + Export';
        var tapped = false;
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 640),
                textScaler: TextScaler.linear(scale),
              ),
              child: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(16),
                  child: WorkspaceTools(
                    tools: [
                      WorkspaceTool(
                        title: title,
                        subtitle: subtitle,
                        icon: Icons.document_scanner,
                        color: Colors.orange,
                        onTap: () => tapped = true,
                      ),
                      WorkspaceTool(
                        title: 'Compression Hub',
                        subtitle: 'Direct & ZIP compression',
                        icon: Icons.folder,
                        color: Colors.blue,
                        onTap: () {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        final titleFinder = find.text(title);
        final subtitleFinder = find.text(subtitle);
        final tile = tester.getRect(
          find.ancestor(of: titleFinder, matching: find.byType(InkWell)).first,
        );
        final titleParagraph = tester.renderObject<RenderParagraph>(
          titleFinder,
        );
        expect(
          titleParagraph.getBoxesForSelection(
            const TextSelection(baseOffset: 3, extentOffset: 16),
          ),
          hasLength(1),
        );
        expect(tester.getRect(subtitleFinder).bottom, lessThan(tile.bottom));
        expect(tester.takeException(), isNull);
        await tester.tap(titleFinder);
        expect(tapped, isTrue);
      },
    );
  }
}
