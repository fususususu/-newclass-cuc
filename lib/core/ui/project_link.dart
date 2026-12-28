import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_links.dart';

/// Opens the 协和 GitHub project (or its updates page) in the system browser.
/// Falls back to copying the address when no browser is available.
Future<void> openProjectLink(
  BuildContext context, {
  bool updates = false,
}) async {
  final address = updates ? appGithubUpdatesUrl : appGithubUrl;
  final uri = Uri.tryParse(address);
  if (uri == null || uri.scheme != 'https' || uri.host != 'github.com') {
    return;
  }
  try {
    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
  } catch (_) {}
  if (!context.mounted) return;
  await Clipboard.setData(ClipboardData(text: address));
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('链接已复制，可在浏览器中打开')));
  }
}
