import 'package:flutter/material.dart';

String serverOrigin(Uri uri) {
  final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  return '${uri.scheme}://$host${uri.hasPort ? ':${uri.port}' : ''}';
}

// The login page has no address bar: this is how the agent sees whose sign-in
// form it is typing into.
class ServerBar extends StatelessWidget {
  final Uri uri;

  const ServerBar({super.key, required this.uri});

  @override
  Widget build(BuildContext context) {
    final secure = uri.scheme == 'https';
    return Container(
      width: double.infinity,
      color: const Color(0xFFF2F2F5),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Icon(
            secure ? Icons.lock : Icons.lock_open,
            key: Key(secure ? 'server-secure' : 'server-insecure'),
            size: 16,
            color: secure ? Colors.green.shade700 : Colors.red,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              serverOrigin(uri),
              key: const Key('server-origin'),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: Colors.black87),
            ),
          ),
        ],
      ),
    );
  }
}
