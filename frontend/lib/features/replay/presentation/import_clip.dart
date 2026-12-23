import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gully_umpire/cv/live/import_codec.dart';
import 'package:gully_umpire/features/replay/presentation/replay_viewer_screen.dart';

Future<Uint8List> _readClip(String path) async {
  final file = File(path);
  try {
    return await Isolate.run(() => packClip(File(path).readAsBytesSync()));
  } finally {
    if (await file.exists()) await file.delete();
  }
}

class ImportClip extends StatefulWidget {
  const ImportClip({super.key});

  @override
  State<ImportClip> createState() => _ImportClipState();
}

class _ImportClipState extends State<ImportClip> {
  static const _channel = MethodChannel('com.gullyumpire.gully_umpire/review');
  bool _busy = false;
  String _start = '';
  String? _error;

  Future<void> _choose() async {
    final seconds = _start.trim().isEmpty
        ? 0.0
        : double.tryParse(_start.trim().replaceAll(',', '.'));
    if (seconds == null || !seconds.isFinite || seconds < 0 || seconds > 86400) {
      setState(() => _error = 'Enter a starting time between 0 and 86400 seconds.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final path = await _channel.invokeMethod<String>('pick', {
        'startMs': (seconds * 1000).round(),
      });
      if (path == null) return;
      final replay = await _readClip(path);
      if (!mounted) return;
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => ReplayViewerScreen.imported(bytes: replay)));
    } on Object {
      if (mounted) {
        setState(
          () => _error =
              'Could not read two frames at that time. Check the start time or try a local MP4 video.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ExpansionTile(
        leading: const Icon(Icons.video_library_outlined),
        title: const Text('Review a recorded ball'),
        subtitle: const Text('Slow motion, ball trace and timing'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          const Text(
            'Choose a video on this phone. Start just before release. Review up to 4 seconds in black and white, without audio. The clip stays on this phone and is separate from the score.',
          ),
          const SizedBox(height: 12),
          TextFormField(
            initialValue: _start,
            enabled: !_busy,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Start time in seconds', hintText: '0'),
            onChanged: (text) => _start = text,
          ),
          if (_error != null)
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          const SizedBox(height: 12),
          if (_busy) const LinearProgressIndicator(),
          FilledButton.icon(
            onPressed: _busy ? null : _choose,
            icon: const Icon(Icons.video_file_outlined),
            label: Text(_busy ? 'Preparing frames…' : 'Choose video'),
          ),
        ],
      ),
    );
  }
}
