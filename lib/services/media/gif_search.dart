//    ByteChat
//    Copyright (C) 2026 Saurabh Kumar Yadav
//
//    This program is free software: you can redistribute it and/or modify
//    it under the terms of the GNU General Public License as published by
//    the Free Software Foundation, either version 3 of the License, or
//    (at your option) any later version.
//
//    This program is distributed in the hope that it will be useful,
//    but WITHOUT ANY WARRANTY; without even the implied warranty of
//    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//    GNU General Public License for more details.
//
//    You should have received a copy of the GNU General Public License
//    along with this program.  If not, see <https://www.gnu.org/licenses/>.

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../models/attachment.dart';
import 'media_prep.dart';

/// One GIF in a set of search results.
class GifResult {
  const GifResult({
    required this.id,
    required this.preview,
    required this.full,
    this.width,
    this.height,
  });

  final String id;

  /// A small rendition for the grid.
  final String preview;

  /// The rendition that gets downloaded and sent.
  final String full;
  final int? width;
  final int? height;
}

/// GIF search through GIPHY.
///
/// The one feature here that talks to a third party, so its reach is kept
/// as small as it can be. The search, and the previews in the grid, do go
/// to GIPHY from this phone — there is no way to search their library
/// without asking them. But the GIF that is chosen is downloaded here and
/// sent to the other phone *as a file*, over the same encrypted link as
/// everything else. The person receiving it never contacts GIPHY, so GIPHY
/// never learns that they got a GIF, from whom, or where they are.
///
/// Off unless a key is supplied at build time, which keeps the key out of
/// the repository:
///
///     flutter run --dart-define=GIPHY_API_KEY=...
class GifSearch {
  GifSearch._();

  static const String _key = String.fromEnvironment('GIPHY_API_KEY');
  static const String _host = 'api.giphy.com';
  static const Duration _timeout = Duration(seconds: 12);

  static bool get available => _key.isNotEmpty;

  static Future<List<GifResult>> trending() =>
      _query('/v1/gifs/trending', const {});

  static Future<List<GifResult>> search(String text) {
    final q = text.trim();
    if (q.isEmpty) return trending();
    return _query('/v1/gifs/search', {'q': q});
  }

  static Future<List<GifResult>> _query(
    String path,
    Map<String, String> params,
  ) async {
    if (!available) return const [];
    final uri = Uri.https(_host, path, {
      ...params,
      'api_key': _key,
      'limit': '30',
      'rating': 'pg-13',
      'bundle': 'messaging_non_clips',
    });
    final response = await http.get(uri).timeout(_timeout);
    if (response.statusCode != 200) {
      throw StateError('GIPHY answered ${response.statusCode}');
    }
    final data = (jsonDecode(response.body) as Map<String, dynamic>)['data'];
    if (data is! List) return const [];
    return [
      for (final item in data.whereType<Map<String, dynamic>>()) ?_parse(item),
    ];
  }

  static GifResult? _parse(Map<String, dynamic> item) {
    final images = item['images'];
    if (images is! Map<String, dynamic>) return null;

    String? url(String rendition) {
      final r = images[rendition];
      return r is Map && r['url'] is String && (r['url'] as String).isNotEmpty
          ? r['url'] as String
          : null;
    }

    int? dimension(String rendition, String field) {
      final r = images[rendition];
      return r is Map ? int.tryParse('${r[field]}') : null;
    }

    final preview = url('fixed_width_small') ?? url('fixed_width');
    // "downsized" is GIPHY's rendition kept under 2 MB, which is a sensible
    // size to push over Bluetooth; the others can run to tens of megabytes.
    final full = url('downsized') ?? url('fixed_width');
    final id = item['id'];
    if (preview == null || full == null || id is! String) return null;
    return GifResult(
      id: id,
      preview: preview,
      full: full,
      width: dimension('downsized', 'width'),
      height: dimension('downsized', 'height'),
    );
  }

  /// The chosen GIF's bytes, checked to really be a GIF of sendable size.
  static Future<Uint8List?> download(GifResult gif) async {
    final uri = Uri.tryParse(gif.full);
    if (uri == null || uri.scheme != 'https') return null;
    final response = await http.get(uri).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) return null;
    final bytes = response.bodyBytes;
    if (bytes.length > Attachment.maxSize) return null;
    if (MediaPrep.sniff(bytes) != 'image/gif') return null;
    return bytes;
  }
}
