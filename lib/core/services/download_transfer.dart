import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'audio_file_validation.dart';

/// Never append on the strength of a byte count alone. A strong validator
/// and an exact Content-Range are required, including across process restarts.
Future<int> transferOriginal({
  required Dio dio,
  required String url,
  required File partial,
  required CancelToken token,
  required String? suffix,
  required int? originalSize,
  required ProgressCallback onProgress,
}) async {
  final validator = File('${partial.path}.etag');
  final tag = await validator.exists() ? await validator.readAsString() : '';
  final strong = RegExp(r'^"[^"\r\n]+"$');
  final offset = strong.hasMatch(tag) && await partial.exists()
      ? await partial.length()
      : 0;
  if (token.isCancelled) throw token.cancelError!;
  final response = await dio.get<ResponseBody>(
    url,
    cancelToken: token,
    options: Options(
      responseType: ResponseType.stream,
      headers: {
        'Accept-Encoding': 'identity',
        if (offset > 0) ...{'Range': 'bytes=$offset-', 'If-Range': tag},
      },
      validateStatus: (code) => code == 200 || code == 206 || code == 416,
    ),
  );
  final body = response.data!;
  final headers = response.headers;
  final nextTag = headers.value('etag') ?? '';
  final append = response.statusCode == 206;
  final range = RegExp(
    r'^bytes (\d+)-(\d+)/(\d+)$',
  ).firstMatch(headers.value('content-range') ?? '');
  final total = int.tryParse(range?[3] ?? '');
  if (response.statusCode == 416 ||
      (append &&
          (offset == 0 ||
              range == null ||
              int.tryParse(range[1]!) != offset ||
              total == null ||
              total <= offset ||
              int.tryParse(range[2]!) != total - 1 ||
              ((originalSize ?? 0) > 0 && originalSize != total) ||
              nextTag != tag))) {
    await body.stream.listen(null).cancel();
    if (await validator.exists()) await validator.delete();
    if (offset == 0) throw const FormatException('无效的下载范围');
    // A missing or changed validator is not proof that the prefix belongs
    // to this response. Discard it and retry once without a Range header.
    if (await partial.exists()) await partial.delete();
    return transferOriginal(
      dio: dio,
      url: url,
      partial: partial,
      token: token,
      suffix: suffix,
      originalSize: originalSize,
      onProgress: onProgress,
    );
  }
  final expected = append
      ? total
      : int.tryParse(headers.value('content-length') ?? '');
  if (!append) {
    if (await validator.exists()) await validator.delete();
    await partial.writeAsBytes(const []);
    if (strong.hasMatch(nextTag)) await validator.writeAsString(nextTag);
  }
  var received = append ? offset : 0;
  final sink = partial.openWrite(mode: FileMode.append);
  try {
    await sink.addStream(
      body.stream.timeout(const Duration(seconds: 45)).map((chunk) {
        if (token.isCancelled) throw token.cancelError!;
        received += chunk.length;
        if (expected != null && expected > 0) onProgress(received, expected);
        return chunk;
      }),
    );
  } finally {
    await sink.close();
  }
  if (token.isCancelled) throw token.cancelError!;
  if (await validator.exists()) await validator.delete();
  if ((originalSize ?? 0) > 0 && received != originalSize) {
    throw const FormatException('下载长度与原文件不符');
  }
  return validateAudioFile(
    partial,
    headers: headers,
    offset: append ? offset : 0,
    expectedSize: expected,
    originalSuffix: suffix,
  );
}
