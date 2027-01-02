import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;

import '../features/desktop/files.dart' as desktop;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<T?> _wallpaper<T>(String action, [Object? arg]) => defaultTargetPlatform == TargetPlatform.windows
    ? desktop.wallpaper<T>(action, arg)
    : _channel.invokeMethod<T>(action, arg);
const appBackgroundKey = 'app_background_v1';
const _channel = MethodChannel('newclass/wallpaper');
final _fileName = RegExp(r'^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}\.jpg$');

/// Crop offsets are fractions of the excess image size after fitting to cover.
class BackgroundStyle {
  const BackgroundStyle({
    this.enabled = true,
    this.x = .5,
    this.y = .5,
    this.zoom = 1,
    this.brightness = 0,
    this.blur = 0,
    this.opacity = .85,
  });

  final bool enabled;
  final double x, y, zoom, brightness, blur, opacity;

  factory BackgroundStyle.fromJson(Map<String, dynamic> json) {
    double read(String key, double fallback, double min, double max) {
      final value = json[key];
      if (value is! num || !value.isFinite) return fallback;
      return value.clamp(min, max).toDouble();
    }

    return BackgroundStyle(
      enabled: json['enabled'] == true,
      x: read('x', .5, 0, 1),
      y: read('y', .5, 0, 1),
      zoom: read('zoom', 1, 1, 4),
      brightness: read('brightness', 0, -1, 1),
      blur: read('blur', 0, 0, 20),
      opacity: read('opacity', .85, 0, 1),
    );
  }

  Map<String, Object> toJson() => {
    'enabled': enabled,
    'x': x,
    'y': y,
    'zoom': zoom,
    'brightness': brightness,
    'blur': blur,
    'opacity': opacity,
  };

  BackgroundStyle copyWith({
    bool? enabled,
    double? x,
    double? y,
    double? zoom,
    double? brightness,
    double? blur,
    double? opacity,
  }) => BackgroundStyle(
    enabled: enabled ?? this.enabled,
    x: x ?? this.x,
    y: y ?? this.y,
    zoom: zoom ?? this.zoom,
    brightness: brightness ?? this.brightness,
    blur: blur ?? this.blur,
    opacity: opacity ?? this.opacity,
  );

  Rect crop(Size image, Size view) {
    final scale =
        math.max(view.width / image.width, view.height / image.height) * zoom;
    final size = view / scale;
    return Offset(
          (image.width - size.width) * x,
          (image.height - size.height) * y,
        ) &
        size;
  }

  BackgroundStyle transform(
    Size image,
    Size view,
    Offset start,
    Offset focal,
    double scale,
  ) {
    final next = copyWith(zoom: (zoom * scale).clamp(1.0, 4.0));
    final oldRect = crop(image, view);
    final rect = next.crop(image, view);
    final anchor = oldRect.topLeft + start * (oldRect.width / view.width);
    final origin = anchor - focal * (rect.width / view.width);
    double fraction(double delta, double excess) =>
        excess <= .0001 ? .5 : (delta / excess).clamp(0.0, 1.0);
    return next.copyWith(
      x: fraction(origin.dx, image.width - rect.width),
      y: fraction(origin.dy, image.height - rect.height),
    );
  }
}

/// The editor owns a separate image handle so changing drafts cannot invalidate
/// the shell's current frame. Only a newly picked, uncommitted photo needs bytes.
class BackgroundPhoto {
  BackgroundPhoto._(this.image, this._samples, this.name, this._bytes);
  final ui.Image image;
  final ByteData _samples;
  final String? name;
  final Uint8List? _bytes;
  Size get size => Size(image.width.toDouble(), image.height.toDouble());
  static const _side = 32;

  BackgroundPhoto clone({String? savedAs}) => BackgroundPhoto._(
    image.clone(),
    _samples,
    savedAs ?? name,
    savedAs == null ? _bytes : null,
  );

  static Future<BackgroundPhoto?> pick() async {
    final bytes = await _wallpaper<Uint8List>('pick');
    return bytes == null ? null : decode(bytes);
  }

  static Future<BackgroundPhoto> decode(Uint8List bytes, {String? name}) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer)
        .whenComplete(buffer.dispose);
    try {
      if (math.max(descriptor.width, descriptor.height) > 3072 ||
          descriptor.width * descriptor.height > 6010000) {
        throw const FormatException('图片尺寸过大');
      }
      // 背景图按最长边 2048 解码（cacheWidth 等价）：原图可达
      // 3072px 全尺寸常驻显存，每帧合成/模糊都付全图成本；
      // 2048 对全屏背景+壁纸导出足够，像素量约降一半。
      const maxSide = 2048;
      final longest = math.max(descriptor.width, descriptor.height);
      final scale = longest > maxSide ? maxSide / longest : 1.0;
      final codec = await descriptor.instantiateCodec(
        targetWidth: (descriptor.width * scale).round(),
        targetHeight: (descriptor.height * scale).round(),
      );
      final image = (await codec.getNextFrame().whenComplete(codec.dispose))
          .image;
      try {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawImageRect(
          image,
          Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          const Rect.fromLTWH(0, 0, 32, 32),
          Paint()..filterQuality = FilterQuality.low,
        );
        final picture = recorder.endRecording();
        final thumbnail = await picture
            .toImage(_side, _side)
            .whenComplete(picture.dispose);
        final pixels = await thumbnail.toByteData().whenComplete(
          thumbnail.dispose,
        );
        return BackgroundPhoto._(
          image,
          pixels!,
          name,
          name == null ? bytes : null,
        );
      } catch (_) {
        image.dispose();
        rethrow;
      }
    } finally {
      descriptor.dispose();
    }
  }

  /// Assess the actual visible crop. A veil protects text over mixed light and
  /// dark regions while preserving detail on an already uniform photograph.
  ({Brightness mode, Color veil}) contrast(BackgroundStyle style, Size view) {
    final rect = style.crop(size, view);
    final left = (rect.left / size.width * _side).floor().clamp(0, _side - 1);
    final top = (rect.top / size.height * _side).floor().clamp(0, _side - 1);
    final right = (rect.right / size.width * _side).ceil().clamp(
      left + 1,
      _side,
    );
    final bottom = (rect.bottom / size.height * _side).ceil().clamp(
      top + 1,
      _side,
    );
    var sum = 0.0, min = 1.0, max = 0.0;
    for (var y = top; y < bottom; y++) {
      for (var x = left; x < right; x++) {
        final i = (y * _side + x) * 4;
        final gray =
            (.2126 * _samples.getUint8(i) +
                .7152 * _samples.getUint8(i + 1) +
                .0722 * _samples.getUint8(i + 2)) /
            255;
        final adjusted =
            gray * (1 - style.brightness.abs()) +
            math.max(0.0, style.brightness);
        sum += adjusted;
        min = math.min(min, adjusted);
        max = math.max(max, adjusted);
      }
    }
    if (sum / ((right - left) * (bottom - top)) < .47) {
      return (
        mode: Brightness.dark,
        veil: Colors.black.withValues(alpha: max <= .38 ? 0 : 1 - .38 / max),
      );
    }
    return (
      mode: Brightness.light,
      veil: Colors.white.withValues(
        alpha: min >= .58 ? 0 : (.58 - min) / (1 - min),
      ),
    );
  }
}

class BackgroundSettings {
  const BackgroundSettings({this.photo, this.style = const BackgroundStyle()});
  final BackgroundPhoto? photo;
  final BackgroundStyle style;
  bool get active => photo != null && style.enabled;
}

final appBackground = ValueNotifier(const BackgroundSettings());

void _replace(BackgroundSettings settings) {
  final old = appBackground.value;
  appBackground.value = settings;
  old.photo?.image.dispose();
}

Future<void> loadAppBackground() async {
  var style = const BackgroundStyle();
  BackgroundPhoto? photo;
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(appBackgroundKey);
    if (raw != null) {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      style = BackgroundStyle.fromJson(json);
      final name = json['image'];
      if (name is String && _fileName.hasMatch(name)) {
        final bytes = await _wallpaper<Uint8List>('read', name);
        if (bytes != null) {
          photo = await BackgroundPhoto.decode(bytes, name: name);
        }
      }
    }
  } catch (_) {
    // A partial restore, unsupported platform or corrupt image must not block startup.
  }
  _replace(BackgroundSettings(style: style, photo: photo));
}

/// Throws on a failed commit. A false result means the new settings are live
/// but the platform could not remove the previous private image.
Future<bool> saveAppBackground(BackgroundSettings draft) async {
  final prefs = await SharedPreferences.getInstance();
  final old = appBackground.value.photo?.name;
  final photo = draft.photo;
  var name = photo?.name;
  if (photo != null && name == null) {
    name = await _wallpaper<String>('store', photo._bytes);
    if (name == null || !_fileName.hasMatch(name)) throw StateError('无法保存图片');
  }
  try {
    final raw = jsonEncode({
      ...draft.style.toJson(),
      'enabled': name != null && draft.style.enabled,
      'image': ?name,
    });
    if (!await prefs.setString(appBackgroundKey, raw)) {
      throw StateError('设置未保存');
    }
  } catch (_) {
    // SharedPreferences updates its cache before the platform write completes.
    await prefs.reload();
    if (name != null && photo?.name == null) {
      await _wallpaper<void>('delete', name);
    }
    rethrow;
  }
  _replace(
    BackgroundSettings(
      style: draft.style,
      photo: photo?.clone(savedAs: name),
    ),
  );
  if (old != null && old != name) {
    try {
      await _wallpaper<void>('delete', old);
    } on PlatformException {
      return false;
    }
  }
  return true;
}
