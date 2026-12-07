import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
// Retain the SDK facade for compatibility with the original Flutter project.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Flips the first decoded frame without changing [bytes] or using storage.
///
/// A horizontal flip mirrors left/right; a vertical flip mirrors top/bottom.
/// The result is a fresh PNG with the original pixel dimensions. Decode and
/// encode failures are propagated to the caller.
Future<Uint8List> flipNoteImage(
  Uint8List bytes, {
  required bool horizontal,
}) async {
  final image = await _decodeImage(bytes);
  try {
    return await _renderPng(image.width, image.height, (canvas) {
      canvas.translate(
        horizontal ? image.width.toDouble() : 0,
        horizontal ? 0 : image.height.toDouble(),
      );
      canvas.scale(horizontal ? -1 : 1, horizontal ? 1 : -1);
      final bounds = ui.Rect.fromLTWH(
        0,
        0,
        image.width.toDouble(),
        image.height.toDouble(),
      );
      canvas.drawImageRect(image, bounds, bounds, _pixelPaint());
    });
  } finally {
    image.dispose();
  }
}

/// Crops the first decoded frame to a new PNG, leaving [bytes] untouched.
///
/// Validation is strict: all edges must be finite, inside [0, 1], and have
/// positive width and height. Invalid selections throw [ArgumentError] before
/// decoding. Left/top are floored and right/bottom are ceiled to pixel edges,
/// so the selected region is covered deterministically by at least one pixel.
/// Pixels are copied 1:1 without resampling. This helper never accesses files.
Future<Uint8List> cropNoteImage(Uint8List bytes, Rect normalizedCrop) async {
  if (!normalizedCrop.left.isFinite ||
      !normalizedCrop.top.isFinite ||
      !normalizedCrop.right.isFinite ||
      !normalizedCrop.bottom.isFinite ||
      normalizedCrop.left < 0 ||
      normalizedCrop.top < 0 ||
      normalizedCrop.right > 1 ||
      normalizedCrop.bottom > 1 ||
      normalizedCrop.width <= 0 ||
      normalizedCrop.height <= 0) {
    throw ArgumentError.value(
      normalizedCrop,
      'normalizedCrop',
      'Must be finite, positive, and wholly inside the unit rectangle.',
    );
  }

  final image = await _decodeImage(bytes);
  try {
    final left = (normalizedCrop.left * image.width)
        .floor()
        .clamp(0, image.width - 1)
        .toInt();
    final top = (normalizedCrop.top * image.height)
        .floor()
        .clamp(0, image.height - 1)
        .toInt();
    final right = (normalizedCrop.right * image.width)
        .ceil()
        .clamp(left + 1, image.width)
        .toInt();
    final bottom = (normalizedCrop.bottom * image.height)
        .ceil()
        .clamp(top + 1, image.height)
        .toInt();
    final width = right - left;
    final height = bottom - top;
    final source = ui.Rect.fromLTRB(
      left.toDouble(),
      top.toDouble(),
      right.toDouble(),
      bottom.toDouble(),
    );
    return await _renderPng(width, height, (canvas) {
      canvas.drawImageRect(
        image,
        source,
        ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        _pixelPaint(),
      );
    });
  } finally {
    image.dispose();
  }
}

ui.Paint _pixelPaint() => ui.Paint()
  ..isAntiAlias = false
  ..filterQuality = ui.FilterQuality.none
  ..blendMode = ui.BlendMode.src;

Future<ui.Image> _decodeImage(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

Future<Uint8List> _renderPng(
  int width,
  int height,
  void Function(ui.Canvas) draw,
) async {
  final recorder = ui.PictureRecorder();
  ui.Picture? picture;
  ui.Image? output;
  try {
    draw(ui.Canvas(recorder));
    picture = recorder.endRecording();
    output = await picture.toImage(width, height);
    final data = await output.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      throw StateError('Could not encode the edited image as PNG.');
    }
    return Uint8List.fromList(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  } finally {
    output?.dispose();
    picture?.dispose();
    // A drawing failure may occur before endRecording has been reached.
    if (recorder.isRecording) {
      recorder.endRecording().dispose();
    }
  }
}

/// Displays a crop preview and returns its normalized image-space selection.
///
/// Cancel, dismiss, and Back return null. Apply returns the selection only;
/// neither the preview nor this dialog changes or re-encodes [bytes]. Call
/// [cropNoteImage] after Apply to perform the actual edit.
Future<Rect?> showNoteImageCropDialog(BuildContext context, Uint8List bytes) =>
    showDialog<Rect>(
      context: context,
      builder: (context) => _NoteImageCropDialog(bytes: bytes),
    );

class _NoteImageCropDialog extends StatefulWidget {
  const _NoteImageCropDialog({required this.bytes});

  final Uint8List bytes;

  @override
  State<_NoteImageCropDialog> createState() => _NoteImageCropDialogState();
}

enum _CropDrag { move, topLeft, topRight, bottomLeft, bottomRight }

class _NoteImageCropDialogState extends State<_NoteImageCropDialog> {
  static const _fullCrop = Rect.fromLTWH(0, 0, 1, 1);
  static const _minimumExtent = 0.05;
  static const _handleSize = 36.0;

  late final Future<Size> _imageSize;
  Rect _selection = _fullCrop;
  Rect? _dragStartSelection;
  Offset? _dragStartPosition;
  Size? _dragImageSize;
  _CropDrag? _activeDrag;

  @override
  void initState() {
    super.initState();
    _imageSize = _decodeSize();
  }

  Future<Size> _decodeSize() async {
    final image = await _decodeImage(widget.bytes);
    try {
      return Size(image.width.toDouble(), image.height.toDouble());
    } finally {
      image.dispose();
    }
  }

  void _beginDrag(_CropDrag drag, DragStartDetails details, Size imageSize) {
    _activeDrag = drag;
    _dragStartSelection = _selection;
    _dragStartPosition = details.globalPosition;
    _dragImageSize = imageSize;
  }

  void _endDrag() {
    _activeDrag = null;
    _dragStartSelection = null;
    _dragStartPosition = null;
    _dragImageSize = null;
  }

  void _updateDrag(_CropDrag drag, DragUpdateDetails details) {
    final start = _dragStartSelection;
    final origin = _dragStartPosition;
    final size = _dragImageSize;
    if (_activeDrag != drag ||
        start == null ||
        origin == null ||
        size == null) {
      return;
    }
    // Always apply total travel to the start rect, never repeatedly to the
    // previous selection. The size excludes all contain-fit letterboxing.
    final travel = details.globalPosition - origin;
    final dx = travel.dx / size.width;
    final dy = travel.dy / size.height;
    var left = start.left;
    var top = start.top;
    var right = start.right;
    var bottom = start.bottom;
    if (drag == _CropDrag.move) {
      left = (start.left + dx).clamp(0.0, 1 - start.width).toDouble();
      top = (start.top + dy).clamp(0.0, 1 - start.height).toDouble();
      right = (left + start.width).clamp(0.0, 1.0).toDouble();
      bottom = (top + start.height).clamp(0.0, 1.0).toDouble();
    } else {
      if (drag == _CropDrag.topLeft || drag == _CropDrag.bottomLeft) {
        left = (start.left + dx)
            .clamp(0.0, math.max(0.0, right - _minimumExtent))
            .toDouble();
      } else {
        right = (start.right + dx)
            .clamp(math.min(1.0, left + _minimumExtent), 1.0)
            .toDouble();
      }
      if (drag == _CropDrag.topLeft || drag == _CropDrag.topRight) {
        top = (start.top + dy)
            .clamp(0.0, math.max(0.0, bottom - _minimumExtent))
            .toDouble();
      } else {
        bottom = (start.bottom + dy)
            .clamp(math.min(1.0, top + _minimumExtent), 1.0)
            .toDouble();
      }
    }
    setState(() => _selection = Rect.fromLTRB(left, top, right, bottom));
  }

  void _reset() {
    _endDrag();
    setState(() => _selection = _fullCrop);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) => SizedBox(
          width: math.min(720.0, constraints.maxWidth),
          height: math.min(640.0, constraints.maxHeight),
          child: FutureBuilder<Size>(
            future: _imageSize,
            builder: (context, snapshot) {
              final size = snapshot.data;
              return Column(
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Text('Crop image', style: TextStyle(fontSize: 20)),
                  ),
                  Expanded(
                    child: snapshot.hasError
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: Text(
                                'This image could not be opened.',
                                key: ValueKey('crop-error'),
                              ),
                            ),
                          )
                        : size == null
                        ? const Center(
                            child: CircularProgressIndicator(
                              key: ValueKey('crop-loading'),
                            ),
                          )
                        : _buildPreview(size),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: OverflowBar(
                      spacing: 8,
                      overflowSpacing: 4,
                      alignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          key: const ValueKey('crop-reset'),
                          onPressed: size == null ? null : _reset,
                          child: const Text('Reset'),
                        ),
                        TextButton(
                          key: const ValueKey('crop-cancel'),
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          key: const ValueKey('crop-apply'),
                          onPressed: size == null
                              ? null
                              : () => Navigator.of(context).pop(_selection),
                          child: const Text('Apply crop'),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildPreview(Size imageSize) => LayoutBuilder(
    builder: (context, constraints) {
      final viewport = Size(constraints.maxWidth, constraints.maxHeight);
      // Keep corner hit targets inside the viewport even for a full selection.
      final available = Size(
        math.max(1.0, viewport.width - _handleSize - 4),
        math.max(1.0, viewport.height - _handleSize - 4),
      );
      final fitted = applyBoxFit(BoxFit.contain, imageSize, available);
      final imageRect = Alignment.center.inscribe(
        fitted.destination,
        Offset.zero & viewport,
      );
      final cropRect = Rect.fromLTRB(
        imageRect.left + _selection.left * imageRect.width,
        imageRect.top + _selection.top * imageRect.height,
        imageRect.left + _selection.right * imageRect.width,
        imageRect.top + _selection.bottom * imageRect.height,
      );
      return Stack(
        key: const ValueKey('crop-viewport'),
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned.fromRect(
            rect: imageRect,
            child: Image.memory(
              widget.bytes,
              key: const ValueKey('crop-image-bounds'),
              fit: BoxFit.contain,
              gaplessPlayback: true,
              filterQuality: FilterQuality.none,
              excludeFromSemantics: true,
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _CropOverlayPainter(
                  imageRect: imageRect,
                  cropRect: cropRect,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
          ),
          Positioned.fromRect(
            rect: cropRect,
            child: Semantics(
              label: 'Move crop selection',
              child: _dragTarget(
                keyName: 'crop-selection',
                drag: _CropDrag.move,
                imageSize: imageRect.size,
                child: const SizedBox.expand(),
              ),
            ),
          ),
          _corner(
            'crop-top-left',
            _CropDrag.topLeft,
            cropRect.topLeft,
            imageRect,
          ),
          _corner(
            'crop-top-right',
            _CropDrag.topRight,
            cropRect.topRight,
            imageRect,
          ),
          _corner(
            'crop-bottom-left',
            _CropDrag.bottomLeft,
            cropRect.bottomLeft,
            imageRect,
          ),
          _corner(
            'crop-bottom-right',
            _CropDrag.bottomRight,
            cropRect.bottomRight,
            imageRect,
          ),
        ],
      );
    },
  );

  Widget _corner(
    String keyName,
    _CropDrag drag,
    Offset center,
    Rect imageRect,
  ) {
    return Positioned(
      left: center.dx - _handleSize / 2,
      top: center.dy - _handleSize / 2,
      width: _handleSize,
      height: _handleSize,
      child: Semantics(
        label: 'Resize crop ${keyName.substring(5).replaceAll('-', ' ')}',
        child: _dragTarget(
          keyName: keyName,
          drag: drag,
          imageSize: imageRect.size,
          child: Center(
            child: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 2,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _dragTarget({
    required String keyName,
    required _CropDrag drag,
    required Size imageSize,
    required Widget child,
  }) => GestureDetector(
    key: ValueKey(keyName),
    behavior: HitTestBehavior.opaque,
    dragStartBehavior: DragStartBehavior.down,
    onPanStart: (details) => _beginDrag(drag, details, imageSize),
    onPanUpdate: (details) => _updateDrag(drag, details),
    onPanEnd: (_) => _endDrag(),
    onPanCancel: _endDrag,
    child: child,
  );
}

class _CropOverlayPainter extends CustomPainter {
  const _CropOverlayPainter({
    required this.imageRect,
    required this.cropRect,
    required this.color,
  });

  final Rect imageRect;
  final Rect cropRect;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(imageRect)
      ..addRect(cropRect);
    canvas.drawPath(outside, Paint()..color = const Color(0x99000000));
    canvas.drawRect(
      cropRect,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) =>
      oldDelegate.imageRect != imageRect ||
      oldDelegate.cropRect != cropRect ||
      oldDelegate.color != color;
}
