/// RFC 4180-style comma records. Values stay strings so IDs such as 007
/// and user-entered whitespace are not silently changed.
class CsvRecords {
  static List<List<String>> parse(String source) {
    if (source.startsWith('\uFEFF')) source = source.substring(1);
    final rows = <List<String>>[];
    var row = <String>[];
    var field = StringBuffer();
    var quoted = false;
    var closedQuote = false;
    var started = false;

    void endField() {
      row.add(field.toString());
      field = StringBuffer();
      closedQuote = false;
      started = false;
    }

    void endRow() {
      endField();
      rows.add(row);
      row = <String>[];
    }

    for (var i = 0; i < source.length; i++) {
      final char = source[i];
      if (quoted) {
        if (char != '"') {
          field.write(char);
        } else if (i + 1 < source.length && source[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          quoted = false;
          closedQuote = true;
        }
      } else if (char == ',') {
        endField();
      } else if (char == '\n' || char == '\r') {
        endRow();
        if (char == '\r' && i + 1 < source.length && source[i + 1] == '\n') {
          i++;
        }
      } else if (char == '"' && !started && !closedQuote) {
        quoted = true;
        started = true;
      } else if (closedQuote || char == '"') {
        throw FormatException(
          'Invalid quote in CSV record ${rows.length + 1}.',
        );
      } else {
        field.write(char);
        started = true;
      }
    }
    if (quoted) {
      throw FormatException('Unclosed quote in CSV record ${rows.length + 1}.');
    }
    if (row.isNotEmpty || started || closedQuote) endRow();
    return rows;
  }

  static List<Map<String, String>> toObjects(String source) {
    final rows = parse(source);
    if (rows.isEmpty) return [];
    final headers = rows.first.map((header) => header.trim()).toList();
    if (headers.any((header) => header.isEmpty) ||
        headers.toSet().length != headers.length) {
      throw const FormatException('CSV headers must be non-empty and unique.');
    }
    final result = <Map<String, String>>[];
    for (var i = 1; i < rows.length; i++) {
      final row = rows[i];
      if (row.length == 1 && row.single.isEmpty && headers.length > 1) {
        continue;
      }
      if (row.length != headers.length) {
        throw FormatException(
          'CSV record ${i + 1} has ${row.length} fields; expected ${headers.length}.',
        );
      }
      result.add({for (var j = 0; j < headers.length; j++) headers[j]: row[j]});
    }
    return result;
  }

  static String encodeRow(Iterable<String> row) => row
      .map((value) {
        if (!value.contains(RegExp('[,"\\r\\n]'))) return value;
        return '"${value.replaceAll('"', '""')}"';
      })
      .join(',');
}
