import 'package:http/http.dart' as http;

/// Налаштування доступу до приватного репозиторію з прошивкою.
class GithubConfig {
  final String owner, repo, branch, path, token;
  const GithubConfig({
    required this.owner,
    required this.repo,
    required this.branch,
    required this.path,
    required this.token,
  });

  bool get isComplete =>
      owner.isNotEmpty && repo.isNotEmpty && branch.isNotEmpty && token.isNotEmpty;
}

/// Тягне version.txt і firmware.bin із приватного репо через GitHub Contents API
/// (працює з приватними репозиторіями за fine-grained токеном, Contents: Read).
class GithubService {
  static Uri _contentsUrl(GithubConfig c, String file) {
    final p = c.path.isEmpty ? file : '${c.path}/$file';
    return Uri.parse(
        'https://api.github.com/repos/${c.owner}/${c.repo}/contents/$p?ref=${c.branch}');
  }

  static Map<String, String> _headers(GithubConfig c) => {
        'Authorization': 'Bearer ${c.token}',
        'User-Agent': 't2can-app',
        'Accept': 'application/vnd.github.raw', // віддає сирий вміст файлу
        'X-GitHub-Api-Version': '2022-11-28',
      };

  /// Номер версії з version.txt.
  static Future<int> fetchVersion(GithubConfig c) async {
    final r = await http.get(_contentsUrl(c, 'version.txt'), headers: _headers(c));
    if (r.statusCode != 200) {
      throw 'version.txt: HTTP ${r.statusCode}';
    }
    return int.tryParse(r.body.trim()) ?? 0;
  }

  /// Байти firmware.bin (з прогресом завантаження).
  static Future<List<int>> fetchFirmware(
    GithubConfig c, {
    void Function(int received, int total)? onProgress,
  }) async {
    final req = http.Request('GET', _contentsUrl(c, 'firmware.bin'));
    req.headers.addAll(_headers(c));
    final resp = await http.Client().send(req);
    if (resp.statusCode != 200) {
      throw 'firmware.bin: HTTP ${resp.statusCode}';
    }
    final total = resp.contentLength ?? 0;
    final bytes = <int>[];
    await for (final chunk in resp.stream) {
      bytes.addAll(chunk);
      onProgress?.call(bytes.length, total);
    }
    return bytes;
  }
}
