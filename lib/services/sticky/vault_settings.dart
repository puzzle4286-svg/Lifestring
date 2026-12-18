import 'package:flutter/foundation.dart';
import 'package:saf_util/saf_util.dart';

import '../../repositories/ui_state_store.dart';
import 'vault_files.dart';

/// Which Obsidian vault folder Lifestring may read and write; chosen once with Android's folder picker.
class StickyVaultSettings extends ChangeNotifier {
  StickyVaultSettings(this._uiState);

  static const uriKey = 'sticky.vault';
  static const nameKey = 'sticky.vaultName';

  final UiStateStore _uiState;

  String? get _uri => _uiState.get(uriKey);

  /// Display name of the chosen folder, null if none.
  String? get name => _uri == null ? null : _uiState.get(nameKey);

  /// Access to the vault, null until a folder is chosen.
  VaultFiles? get files => _uri == null ? null : SafVaultFiles(_uri!);

  /// Opens the folder picker. Returns false if the user cancelled.
  Future<bool> choose() async {
    final dir = await SafUtil().pickDirectory(
      writePermission: true,
      persistablePermission: true,
    );
    if (dir == null) return false;
    await _uiState.set(uriKey, dir.uri);
    await _uiState.set(nameKey, dir.name);
    notifyListeners();
    return true;
  }
}
