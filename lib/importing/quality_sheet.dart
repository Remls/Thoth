import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../export/video_part.dart';
import '../ui/sheet.dart';
import 'video_downloader.dart';
import 'video_quality.dart';

/// Asks for the quality of a download, starting from [quality], and calls
/// [onChanged] with each change. Shows the sizes for [part] of the video
/// once its [info] is known. [followed], when given, is the default quality
/// in Settings, offered first and passed on as null.
Future<void> pickQuality(
  BuildContext context, {
  required VideoQuality? quality,
  required ValueChanged<VideoQuality?> onChanged,
  required ValueListenable<VideoInfo?> info,
  VideoPart? part,
  VideoQuality? followed,
}) {
  var follows = quality == null;
  var current = quality ?? followed ?? defaultQuality;
  return showSheet<void>(
    context,
    builder: (context) => StatefulBuilder(
      builder: (context, setSheet) => SheetBody(
        title: 'Quality',
        children: [
          if (followed != null)
            SheetOption(
              title: 'Use default',
              subtitle: followed.choice.label,
              selected: follows,
              onTap: () {
                onChanged(null);
                Navigator.pop(context);
              },
            ),
          for (final choice in QualityChoice.values)
            ValueListenableBuilder(
              valueListenable: info,
              builder: (context, info, _) => SheetOption(
                title: choice.label,
                subtitle: choice == .automatic
                    ? '1080p when it is under ${current.limitMb} MB, else 480p'
                    : info == null
                    ? null
                    : choiceDetail(info, choice, part),
                selected: !follows && choice == current.choice,
                onTap: () {
                  onChanged((choice: choice, limitMb: current.limitMb));
                  Navigator.pop(context);
                },
              ),
            ),
          const Divider(),
          SheetOption(
            title: 'Limit for automatic',
            subtitle: '${current.limitMb} MB',
            onTap: () async {
              final limit = await _pickLimit(context, current.limitMb);
              if (limit == null || !context.mounted) return;
              setSheet(() {
                current = (choice: current.choice, limitMb: limit);
                follows = false;
              });
              onChanged(current);
            },
          ),
        ],
      ),
    ),
  );
}

Future<int?> _pickLimit(BuildContext context, int current) => showSheet<int>(
  context,
  builder: (context) => SheetBody(
    title: 'Limit for automatic',
    children: [
      for (final limit in qualityLimits)
        SheetOption(
          title: '$limit MB',
          selected: limit == current,
          onTap: () => Navigator.pop(context, limit),
        ),
    ],
  ),
);
