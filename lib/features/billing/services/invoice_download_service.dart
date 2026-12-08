import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

class SavedDownload {
  /// content:// Uri on Android (opens via [InvoiceDownloadService.open]),
  /// plain file path on other platforms.
  final String location;
  final String name;
  const SavedDownload(this.location, this.name);
}

/// Saves invoice PDFs into the phone's public Downloads folder through
/// Android MediaStore (so they appear in the file manager), and opens them.
class InvoiceDownloadService {
  static const _channel = MethodChannel('vaani/downloads');

  /// Returns null if the file could not be saved.
  static Future<SavedDownload?> savePdf(Uint8List bytes, String name) async {
    try {
      if (Platform.isAndroid) {
        // API < 29 writes straight to Downloads and needs the legacy
        // storage permission; 29+ (MediaStore) needs none.
        final sdk = await _sdkInt();
        if (sdk < 29) {
          final status = await Permission.storage.request();
          if (!status.isGranted) return null;
        }
        // Android 13+: notifications are opt-in. Ask once; a denial never
        // blocks the download, it just means no notification is shown.
        if (sdk >= 33 && await Permission.notification.isDenied) {
          await Permission.notification.request();
        }
        final uri = await _channel.invokeMethod<String>('savePdf', {'name': name, 'bytes': bytes});
        if (uri == null) return null;
        return SavedDownload(uri, name);
      }
      final dir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$name');
      await file.writeAsBytes(bytes, flush: true);
      return SavedDownload(file.path, name);
    } catch (e) {
      debugPrint('[InvoiceDownload] save failed: $e');
      return null;
    }
  }

  /// Remote file: delegated to Android's DownloadManager (own progress and
  /// completion notifications, saved to Downloads). Returns the download id.
  static Future<int?> enqueueRemote(String url, String name) async {
    try {
      return await _channel.invokeMethod<int>('enqueueDownload', {'url': url, 'name': name});
    } catch (e) {
      debugPrint('[InvoiceDownload] enqueue failed: $e');
      return null;
    }
  }

  static Future<bool> open(SavedDownload d) async {
    try {
      if (Platform.isAndroid) {
        return await _channel.invokeMethod<bool>('openFile', {'uri': d.location}) ?? false;
      }
    } catch (e) {
      debugPrint('[InvoiceDownload] open failed: $e');
    }
    return false;
  }

  static Future<int> _sdkInt() async {
    try {
      return await _channel.invokeMethod<int>('sdkInt') ?? 29;
    } catch (_) {
      return 29;
    }
  }
}
