import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:saf_stream/saf_stream.dart';
import 'package:saf_util/saf_util.dart';

/// Read and write text files under the Obsidian vault, addressed by path segments below the vault root.
abstract class VaultFiles {
  /// File content, or null if the file does not exist.
  Future<String?> read(List<String> path);

  /// Replaces the content of an existing file. Returns false if the file does not exist.
  Future<bool> write(List<String> path, String content);
}

/// A vault in an ordinary folder (tests, desktop).
class DirectoryVaultFiles implements VaultFiles {
  const DirectoryVaultFiles(this.root);

  final String root;

  File _file(List<String> path) =>
      File([root, ...path].join(Platform.pathSeparator));

  @override
  Future<String?> read(List<String> path) async {
    final f = _file(path);
    return await f.exists() ? f.readAsString() : null;
  }

  @override
  Future<bool> write(List<String> path, String content) async {
    final f = _file(path);
    if (!await f.exists()) return false;
    await f.writeAsString(content);
    return true;
  }
}

/// A vault chosen through Android's folder picker (Storage Access Framework): [treeUri] is the picked folder.
class SafVaultFiles implements VaultFiles {
  SafVaultFiles(this.treeUri);

  final String treeUri;
  final _util = SafUtil();
  final _stream = SafStream();

  @override
  Future<String?> read(List<String> path) async {
    final doc = await _util.child(treeUri, path);
    if (doc == null || doc.isDir) return null;
    final bytes = await _stream.readFileBytes(doc.uri);
    return utf8.decode(bytes);
  }

  @override
  Future<bool> write(List<String> path, String content) async {
    final doc = await _util.child(treeUri, path);
    if (doc == null || doc.isDir) return false;
    await _stream.writeFileUriBytes(
      doc.uri,
      Uint8List.fromList(utf8.encode(content)),
    );
    return true;
  }
}
