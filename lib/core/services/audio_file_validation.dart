import 'dart:io';
import 'package:dio/dio.dart';

/// Inspect only the prefix. Some servers send application/octet-stream even
/// for valid music, others send a login page with a successful status code.
Future<int> validateAudioFile(
  File file, {
  Headers? headers,
  int offset = 0,
  int? expectedSize,
  String? originalSuffix,
  bool requireKnownFormat = false,
}) async {
  final type = headers?.value(Headers.contentTypeHeader)?.toLowerCase() ?? '';
  final length = int.tryParse(
    headers?.value(Headers.contentLengthHeader) ?? '',
  );
  final size = await file.length();
  if (size < 4 ||
      size <= offset ||
      (length != null && size != length + offset) ||
      (expectedSize != null && size != expectedSize) ||
      type.startsWith('text/') ||
      type.contains('json') ||
      type.contains('xml') ||
      type.startsWith('image/')) {
    throw const FormatException('下载内容或文件长度异常');
  }
  final bytes = await file.openRead(0, size.clamp(0, 512)).first;
  final head = String.fromCharCodes(bytes);
  final text = head.replaceFirst('\xef\xbb\xbf', '').trimLeft();
  if (text.startsWith('<') ||
      text.startsWith('{') ||
      text.startsWith('[') ||
      head.startsWith('MZ') ||
      head.startsWith('PK\x03\x04')) {
    throw const FormatException('服务器没有返回音频');
  }
  final frame = bytes.length > 1 && bytes[0] == 255 && bytes[1] & 0xe0 == 0xe0;
  final matches = switch (originalSuffix?.toLowerCase()) {
    'flac' =>
      head.startsWith('fLaC') ||
          (!requireKnownFormat && head.startsWith('ID3')),
    'mp3' || 'mp2' => head.startsWith('ID3') || frame,
    'wav' || 'wave' => head.startsWith('RIFF') || head.startsWith('RF64'),
    'ogg' || 'oga' || 'opus' => head.startsWith('OggS'),
    'm4a' || 'mp4' => head.length >= 8 && head.startsWith('ftyp', 4),
    _ => !requireKnownFormat,
  };
  if (!matches) throw const FormatException('文件与原始音频格式不匹配');
  return size;
}
