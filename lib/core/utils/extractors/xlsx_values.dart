import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

/// Read the first populated worksheet, keeping the older Excel decoder for
/// normal workbooks and using OOXML values when it cannot read a style.
class XlsxValues {
  static List<List<String>> firstSheet(Uint8List bytes) {
    try {
      final workbook = Excel.decodeBytes(bytes);
      for (final sheet in workbook.tables.values) {
        if (sheet.rows.isNotEmpty) {
          return sheet.rows
              .map(
                (row) =>
                    row.map((cell) => cell?.value?.toString() ?? '').toList(),
              )
              .toList();
        }
      }
    } catch (_) {
      // Valid worksheets with uncommon stylesheet entries can still be read.
    }
    return _readXml(bytes);
  }

  static List<List<String>> _readXml(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    XmlDocument? part(String name) {
      final entry = archive.findFile(name);
      if (entry == null || !entry.isFile) return null;
      if (entry.size > 30 * 1024 * 1024) {
        throw const FormatException('A workbook part is too large to export.');
      }
      return XmlDocument.parse(utf8.decode(entry.content as List<int>));
    }

    final workbook = part('xl/workbook.xml');
    final relationships = part('xl/_rels/workbook.xml.rels');
    if (workbook == null || relationships == null) {
      throw const FormatException(
        'The XLSX workbook or its sheet index is missing.',
      );
    }
    final targets = <String, String>{};
    for (final relationship in relationships.findAllElements('Relationship')) {
      final id = relationship.getAttribute('Id');
      final target = relationship.getAttribute('Target');
      if (id != null &&
          target != null &&
          relationship.getAttribute('TargetMode') != 'External' &&
          (relationship.getAttribute('Type')?.endsWith('/worksheet') ??
              false)) {
        final path = p.posix.normalize(
          target.startsWith('/') ? target.substring(1) : 'xl/$target',
        );
        if (path.startsWith('xl/')) targets[id] = path;
      }
    }

    String stringValue(XmlElement node) => node
        .findAllElements('t')
        .where(
          (text) => !text.ancestors.whereType<XmlElement>().any(
            (parent) => parent.name.local == 'rPh',
          ),
        )
        .map((text) => text.innerText)
        .join();

    final sharedStrings =
        part(
          'xl/sharedStrings.xml',
        )?.findAllElements('si').map(stringValue).toList() ??
        const <String>[];
    for (final sheet in workbook.findAllElements('sheet')) {
      final ids = sheet.attributes.where((attr) => attr.name.local == 'id');
      if (ids.isEmpty) continue;
      final target = targets[ids.first.value];
      if (target == null) continue;
      final sheetXml = part(target);
      if (sheetXml == null) continue;
      final rows = <List<String>>[];
      for (final row in sheetXml.findAllElements('row')) {
        final values = <String>[];
        for (final cell in row.findElements('c')) {
          final reference = cell.getAttribute('r') ?? '';
          final letters = RegExp(r'^[A-Za-z]+').stringMatch(reference);
          var column = values.length;
          if (letters != null) {
            column = 0;
            for (final letter in letters.toUpperCase().codeUnits) {
              column = column * 26 + letter - 64;
            }
            column--;
          }
          if (column < 0 || column >= 16384) {
            throw const FormatException('Invalid Excel column reference.');
          }
          final type = cell.getAttribute('t');
          final rawValue = cell.getElement('v')?.innerText ?? '';
          final String value;
          if (type == 's') {
            final index = int.tryParse(rawValue);
            if (index == null || index < 0 || index >= sharedStrings.length) {
              throw const FormatException(
                'Invalid Excel shared-string reference.',
              );
            }
            value = sharedStrings[index];
          } else if (type == 'inlineStr') {
            value = stringValue(cell);
          } else if (type == 'b' && rawValue.isNotEmpty) {
            value = rawValue == '1' ? 'TRUE' : 'FALSE';
          } else {
            value = rawValue;
          }
          while (values.length <= column) {
            values.add('');
          }
          values[column] = value;
        }
        rows.add(values);
      }
      if (rows.any((row) => row.isNotEmpty)) return rows;
    }
    throw const FormatException('No populated worksheet was found.');
  }
}
