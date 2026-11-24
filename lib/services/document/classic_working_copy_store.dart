import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'classic_checkout_service.dart';

/// App-owned editable files are separate from temporary viewing copies.
class ClassicWorkingCopyStore {
  const ClassicWorkingCopyStore({
    required this.baseUrl,
    required this.username,
    required this.nodeId,
    required this.fileName,
  });

  final String baseUrl;
  final String username;
  final String nodeId;
  final String fileName;

  Future<Directory> documentFolder() async {
    final directory = await getApplicationSupportDirectory();
    final key =
        sha256.convert(utf8.encode('$baseUrl|$username|$nodeId')).toString();
    return Directory(path.join(directory.path, 'checkouts', key));
  }

  Future<File> workingFile(
    CheckoutState checkout,
    ClassicCheckoutService service, {
    bool download = true,
  }) async {
    final workingCopyId = checkout.workingCopyId!;
    final directory = await documentFolder();
    final key =
        sha256
            .convert(
              utf8.encode(
                '$baseUrl|$username|$workingCopyId|${checkout.workingCopyCreatedAt ?? ''}',
              ),
            )
            .toString();
    final folder = Directory(path.join(directory.path, key));
    final name = path
        .basename(fileName)
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final file = File(path.join(folder.path, name));
    if (download && !await file.exists()) {
      await folder.create(recursive: true);
      final partial = File('${file.path}.download');
      try {
        if (await partial.exists()) await partial.delete();
        await service.downloadWorkingCopyToFile(workingCopyId, partial);
        await partial.rename(file.path);
      } catch (_) {
        if (await partial.exists()) await partial.delete();
        rethrow;
      }
    }
    return file;
  }
}
