class NovaProfile {
  final String name;
  final String host;
  final int port;
  final String link;

  const NovaProfile._(this.name, this.host, this.port, this.link);

  factory NovaProfile.parse(String input) {
    final link = input.trim();
    if (link.length > 8192) {
      throw const FormatException('Слишком длинный ключ.');
    }
    try {
      final uri = Uri.parse(link);
      if (uri.scheme != 'vless' ||
          uri.host.isEmpty ||
          !uri.hasPort ||
          uri.port < 1 ||
          uri.port > 65535 ||
          !RegExp(
            r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
          ).hasMatch(uri.userInfo)) {
        throw const FormatException(
          'Нужна корректная ссылка VLESS с UUID и портом.',
        );
      }
      final name = uri.fragment.trim().replaceAll(
        RegExp(r'[\x00-\x1f\x7f]'),
        ' ',
      );
      return NovaProfile._(
        name.isEmpty ? uri.host : name,
        uri.host,
        uri.port,
        link,
      );
    } catch (_) {
      // Do not include the original URI in an error message.
      throw const FormatException(
        'Нужна корректная ссылка VLESS с UUID и портом.',
      );
    }
  }

  String get endpoint => '${host.contains(':') ? '[$host]' : host}:$port';
}
