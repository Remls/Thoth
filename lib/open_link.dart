import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'notice.dart';

/// Opens [url] in the browser, or says that it could not be.
Future<void> openLink(String url) async {
  var opened = false;
  try {
    opened = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
  } on PlatformException {
    opened = false;
  }
  if (!opened) showFailure('Could not open the link', detail: url);
}
