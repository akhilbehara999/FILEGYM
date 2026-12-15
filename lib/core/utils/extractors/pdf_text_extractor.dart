import 'dart:io' show Platform, zlib;
import 'package:flutter/services.dart';
import 'dart:typed_data';

/// Extracts text content from PDF files using pure-Dart stream parsing.
class PdfTextExtractor {
  /// Use the Android document parser for normal, embedded-font PDFs. No
  /// success is reported for an empty extraction, and no placeholder is saved.
  static Future<String> extractFile(String sourcePath, Uint8List bytes) async {
    if (bytes.length < 5 || String.fromCharCodes(bytes.take(5)) != '%PDF-') {
      throw const FormatException('Not a valid PDF file.');
    }
    final String text;
    if (Platform.isAndroid) {
      const channel = MethodChannel('com.akhilbehara.filegym/media_scanner');
      try {
        text = await channel.invokeMethod<String>('extractPdfText', {
          'sourcePath': sourcePath,
        }) ?? '';
      } on PlatformException catch (error) {
        throw FormatException(error.message ?? 'This PDF could not be read.');
      }
    } else {
      text = extractText(bytes);
    }
    if (text.trim().isEmpty || text.startsWith('(PDF contains no extractable') ||
        text.startsWith('Failed to extract text')) {
      throw const FormatException(
        'No selectable PDF text could be read. Image-only PDFs require OCR.',
      );
    }
    return text;
  }

  /// Extracts text from PDF bytes by parsing stream/endstream blocks
  /// for text operators (Tj, TJ, ').
  static String extractText(Uint8List bytes) {
    if (bytes.isEmpty) {
      return '(Empty PDF — no content to extract)';
    }

    // Validate PDF magic header
    if (bytes.length < 5 || String.fromCharCodes(bytes.sublist(0, 5)) != '%PDF-') {
      throw Exception('Not a valid PDF file');
    }

    try {
      final extractedParts = <String>[];

      int index = 0;
      while (index < bytes.length) {
        // Find 'stream'
        final streamPos = _indexOf(bytes, [115, 116, 114, 101, 97, 109], index); // 'stream'
        if (streamPos == -1) break;

        // The start of stream data is after 'stream' followed by a newline: \r\n (13, 10) or \n (10)
        int streamDataStart = streamPos + 6;
        if (streamDataStart < bytes.length && bytes[streamDataStart] == 13) {
          streamDataStart++;
        }
        if (streamDataStart < bytes.length && bytes[streamDataStart] == 10) {
          streamDataStart++;
        }

        // Find corresponding 'endstream'
        final endstreamPos = _indexOf(bytes, [101, 110, 100, 115, 116, 114, 101, 97, 109], streamDataStart); // 'endstream'
        if (endstreamPos == -1) {
          index = streamDataStart;
          continue;
        }

        // The end of stream data is right before 'endstream' (ignoring any trailing newline \r or \n)
        int streamDataEnd = endstreamPos;
        if (streamDataEnd > streamDataStart && bytes[streamDataEnd - 1] == 10) {
          streamDataEnd--;
        }
        if (streamDataEnd > streamDataStart && bytes[streamDataEnd - 1] == 13) {
          streamDataEnd--;
        }

        if (streamDataEnd > streamDataStart) {
          final streamBytes = bytes.sublist(streamDataStart, streamDataEnd);

          // Check if this stream is compressed.
          // Look backward from streamPos for '/Filter' and '/FlateDecode'
          final lookbackStart = streamPos - 200 > 0 ? streamPos - 200 : 0;
          final headerBytes = bytes.sublist(lookbackStart, streamPos);
          final headerStr = String.fromCharCodes(headerBytes);
          
          final hasFlate = RegExp(r'/(?:FlateDecode|Fl)\b').hasMatch(headerStr);
          final hasAscii85 = RegExp(r'/(?:ASCII85Decode|A85)\b').hasMatch(headerStr);
          String streamContent;
          try {
            final filtered = hasAscii85 ? _decodeAscii85(streamBytes) : streamBytes;
            streamContent = String.fromCharCodes(hasFlate ? zlib.decode(filtered) : filtered);
          } on FormatException {
            index = endstreamPos + 9;
            continue;
          }

          // Parse text operators from streamContent
          // Tj operator: (text) Tj
          final tjRegex = RegExp(r'\(([^)]*?)\)\s*Tj');
          for (final tj in tjRegex.allMatches(streamContent)) {
            final text = tj.group(1) ?? '';
            if (text.trim().isNotEmpty) extractedParts.add(text);
          }
          // TJ operator: [(text) num (text)] TJ
          final tjArrayRegex = RegExp(r'\[([^\]]*)\]\s*TJ');
          for (final tjArr in tjArrayRegex.allMatches(streamContent)) {
            final inner = tjArr.group(1) ?? '';
            final innerTexts = RegExp(r'\(([^)]*?)\)');
            for (final t in innerTexts.allMatches(inner)) {
              final text = t.group(1) ?? '';
              if (text.trim().isNotEmpty) extractedParts.add(text);
            }
          }
          // ' operator: (text) '
          final quoteRegex = RegExp(r"\(([^)]*?)\)\s*'");
          for (final q in quoteRegex.allMatches(streamContent)) {
            final text = q.group(1) ?? '';
            if (text.trim().isNotEmpty) extractedParts.add(text);
          }
        }

        index = endstreamPos + 9;
      }

      final extractedText = extractedParts.join(' ').trim();
      if (extractedText.isNotEmpty) {
        return extractedText;
      }
    } catch (e) {
      return 'Failed to extract text: $e';
    }

    return '(PDF contains no extractable text — may be image-only or protected)';
  }

  static Uint8List _decodeAscii85(List<int> bytes) {
    final result = BytesBuilder(copy: false);
    var count = 0;
    var group = 0;
    for (var i = 0; i < bytes.length; i++) {
      final byte = bytes[i];
      if (byte == 126) break; // ~>
      if (byte == 0 || byte == 9 || byte == 10 || byte == 12 ||
          byte == 13 || byte == 32) continue;
      if (byte == 60 && i + 1 < bytes.length && bytes[i + 1] == 126 && count == 0) {
        i++; // optional <~ prefix
        continue;
      }
      if (byte == 122 && count == 0) {
        result.add(const [0, 0, 0, 0]);
      } else if (byte >= 33 && byte <= 117) {
        group = group * 85 + byte - 33;
        count++;
        if (count == 5) {
          if (group > 0xffffffff) throw const FormatException('Invalid PDF ASCII85 group.');
          for (var shift = 24; shift >= 0; shift -= 8) {
            result.addByte((group >> shift) & 255);
          }
          count = 0;
          group = 0;
        }
      } else {
        throw const FormatException('Invalid PDF ASCII85 stream.');
      }
    }
    if (count == 1) throw const FormatException('Incomplete PDF ASCII85 stream.');
    if (count > 1) {
      for (var i = count; i < 5; i++) {
        group = group * 85 + 84;
      }
      if (group > 0xffffffff) throw const FormatException('Invalid PDF ASCII85 group.');
      for (var i = 0; i < count - 1; i++) {
        result.addByte((group >> (24 - 8 * i)) & 255);
      }
    }
    return result.takeBytes();
  }

  static int _indexOf(Uint8List bytes, List<int> pattern, int start) {
    if (pattern.isEmpty) return -1;
    for (int i = start; i <= bytes.length - pattern.length; i++) {
      bool found = true;
      for (int j = 0; j < pattern.length; j++) {
        if (bytes[i + j] != pattern[j]) {
          found = false;
          break;
        }
      }
      if (found) return i;
    }
    return -1;
  }
}
