import 'dart:typed_data';
import 'package:flutter/material.dart';

/// Loads only when the lazily built message row enters the list's cache window.
/// The future remains stable across ordinary message refreshes.
class ConnectImagePreview extends StatefulWidget {
  const ConnectImagePreview({super.key, required this.load, this.onOpen});
  final Future<Uint8List> Function() load;
  final void Function(Uint8List)? onOpen;

  @override
  State<ConnectImagePreview> createState() => _ConnectImagePreviewState();
}

class _ConnectImagePreviewState extends State<ConnectImagePreview> {
  late Future<Uint8List> _image;

  @override
  void initState() {
    super.initState();
    _image = widget.load();
  }

  void _retry() {
    final next = Future<Uint8List>.sync(widget.load);
    // The request may fail before FutureBuilder subscribes on the next frame.
    // Attach an error listener immediately; FutureBuilder still receives the
    // original future and displays the retry UI.
    next.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    setState(() { _image = next; });
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 240,
    height: 180,
    child: FutureBuilder<Uint8List>(
      future: _image,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError || !snapshot.hasData) {
          return Center(child: TextButton.icon(
            onPressed: _retry,
            icon: const Icon(Icons.refresh),
            label: const Text('تلاش مجدد برای دریافت عکس'),
          ));
        }
        final bytes = snapshot.data!;
        return Semantics(
          label: 'باز کردن عکس',
          button: true,
          child: InkWell(
            onTap: widget.onOpen == null ? null : () => widget.onOpen!(bytes),
            child: Image.memory(bytes, fit: BoxFit.contain, cacheWidth: 480,
              errorBuilder: (_, error, stack) => Center(child: TextButton.icon(
                onPressed: _retry,
                icon: const Icon(Icons.broken_image_outlined),
                label: const Text('دریافت مجدد عکس'),
              )),
            ),
          ),
        );
      },
    ),
  );
}
