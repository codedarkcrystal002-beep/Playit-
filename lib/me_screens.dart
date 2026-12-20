import 'dart:io';
import 'dart:math';
import 'dart:ui';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:video_thumbnail/video_thumbnail.dart' as video_thumb;
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'players.dart';




class MeTabScreen extends StatefulWidget {
  final Color accent;
  final String? wall;
  final double op;
  final double bl;
  final Function(Color, String?, double, double) onSaveTheme;
  final VoidCallback onRefresh;

  const MeTabScreen({
    super.key,
    required this.accent,
    required this.wall,
    required this.op,
    required this.bl,
    required this.onSaveTheme,
    required this.onRefresh,
  });

  @override
  State<MeTabScreen> createState() => _MeTabScreenState();
}

class _MeTabScreenState extends State<MeTabScreen> {
  String _captureDir = '/storage/emulated/0/Pictures/PLAYit';

  @override
  void initState() {
    super.initState();
    _loadCaptureDir();
  }

  Future<void> _loadCaptureDir() async {
    final p = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() => _captureDir = p.getString('capture_dir') ?? '/storage/emulated/0/Pictures/PLAYit');
    }
  }

  Future<void> _pickCaptureFolder() async {
    Directory currentDir = Directory('/storage/emulated/0');
    if (!await currentDir.exists()) currentDir = Directory('/');
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (_, setSt) {
          List<Directory> dirs = [];
          try {
            dirs = currentDir
                .listSync()
                .whereType<Directory>()
                .where((d) => !d.path.split('/').last.startsWith('.'))
                .toList()
              ..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
          } catch (_) {}
          return AlertDialog(
            backgroundColor: const Color(0xFF1A1A1A),
            title: const Text('Frame Capture Folder', style: TextStyle(fontSize: 17)),
            content: SizedBox(
              width: 340,
              height: 320,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Current: ${currentDir.path}', style: TextStyle(fontSize: 11, color: widget.accent)),
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.reply, color: widget.accent),
                    title: const Text('Folder up'),
                    onTap: () {
                      if (currentDir.path != '/storage/emulated/0' && currentDir.parent.path != currentDir.path) {
                        setSt(() => currentDir = currentDir.parent);
                      }
                    },
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView.builder(
                      itemCount: dirs.length,
                      itemBuilder: (_, i) => ListTile(
                        dense: true,
                        leading: const Icon(Icons.folder, color: Colors.white),
                        title: Text(dirs[i].path.split('/').last),
                        onTap: () => setSt(() => currentDir = dirs[i]),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: widget.accent),
                onPressed: () async {
                  final p = await SharedPreferences.getInstance();
                  await p.setString('capture_dir', currentDir.path);
                  setState(() => _captureDir = currentDir.path);
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Select This Folder', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 120),
      children: [
        _card(
          context,
          Icons.palette_outlined,
          'Theme',
          null,
          () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ThemeEditorScreen(
                accent: widget.accent,
                wall: widget.wall,
                opacity: widget.op,
                blur: widget.bl,
                onSave: widget.onSaveTheme,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        _card(
          context,
          Icons.lock_outline,
          'Privacy Folder',
          null,
          () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => PrivacyAuthScreen(
                accent: widget.accent,
                wall: widget.wall,
                op: widget.op,
                bl: widget.bl,
                onRefreshMain: widget.onRefresh,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        _card(
          context,
          Icons.delete_outline,
          'Recycle Bin',
          null,
          () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => RecycleBinScreen(
                accent: widget.accent,
                wall: widget.wall,
                op: widget.op,
                bl: widget.bl,
                onRefreshMain: widget.onRefresh,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        _card(
          context,
          Icons.content_cut,
          'Frame Capture Folder',
          _captureDir.replaceFirst('/storage/emulated/0', 'Internal Storage'),
          _pickCaptureFolder,
        ),
      ],
    );
  }

  Widget _card(BuildContext context, IconData icon, String title, String? sub, VoidCallback onTap) {
    return ListTile(
      onTap: onTap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      tileColor: Colors.white.withValues(alpha: 0.08),
      leading: Icon(icon, color: widget.accent, size: 26),
      title: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
      subtitle: sub != null
          ? Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Colors.white60))
          : null,
      trailing: const Icon(Icons.chevron_right, color: Colors.white54),
    );
  }
}

class RecycleBinScreen extends StatefulWidget {
  final Color accent;
  final String? wall;
  final double op;
  final double bl;
  final VoidCallback onRefreshMain;
  const RecycleBinScreen({
    super.key,
    required this.accent,
    required this.wall,
    required this.op,
    required this.bl,
    required this.onRefreshMain,
  });
  @override
  State<RecycleBinScreen> createState() => _RecycleBinScreenState();
}

class _RecycleBinScreenState extends State<RecycleBinScreen> {
  List<String> _items = []; // current: assetId|title|path|v/a|timestamp; legacy entries also supported

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    setState(() => _items = p.getStringList('recycle_bin') ?? []);
  }

  Future<void> _restore(int idx) async {
    final parts = _items[idx].split('|');
    final p = await SharedPreferences.getInstance();
    try {
      if (parts.isNotEmpty && parts[0] == 'vault' && parts.length >= 6) {
        final privatePath = parts[1];
        final privateFile = File(privatePath);
        if (!await privateFile.exists()) throw Exception('Recycled private file not found');
        final vaultEntries = List<String>.from(p.getStringList('vault_v2') ?? <String>[]);
        final restoredEntry = '$privatePath|${parts[2]}|${parts[3]}|${parts[4]}';
        if (!vaultEntries.contains(restoredEntry)) vaultEntries.add(restoredEntry);
        await p.setStringList('vault_v2', vaultEntries);
      } else if (parts.length >= 5) {
        // The source asset was hidden, not moved; restoring means removing its hidden ID.
        final hidden = p.getStringList('hidden_ids') ?? <String>[];
        hidden.remove(parts[0]);
        await p.setStringList('hidden_ids', hidden);
      } else if (parts.length >= 4) {
        // Backward compatibility for legacy copied-to-bin entries.
        final binFile = File(parts[0]);
        final destPath = '${parts[1]}/${parts[2]}';
        if (await binFile.exists()) {
          await binFile.copy(destPath);
          await binFile.delete();
          await const MethodChannel('com.playit.pro/audio_fx').invokeMethod<String>(
            'scanMedia', {'path': destPath},
          );
        }
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Restore failed: $e')));
      return;
    }
    _items.removeAt(idx);
    await p.setStringList('recycle_bin', _items);
    widget.onRefreshMain();
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: const Text('Restored successfully'), backgroundColor: widget.accent),
      );
    }
  }

  Future<void> _deletePerm(int idx) async {
    final parts = _items[idx].split('|');
    try {
      if (parts.isNotEmpty && parts[0] == 'vault' && parts.length >= 6) {
        final privateFile = File(parts[1]);
        if (await privateFile.exists()) await privateFile.delete();
      } else if (parts.length >= 5) {
        // Permanently delete the original MediaStore asset, not just its app-list entry.
        await PhotoManager.editor.deleteWithIds([parts[0]]);
        final p = await SharedPreferences.getInstance();
        final hidden = p.getStringList('hidden_ids') ?? <String>[];
        hidden.remove(parts[0]);
        await p.setStringList('hidden_ids', hidden);
      } else if (parts.isNotEmpty) {
        final f = File(parts[0]);
        if (await f.exists()) await f.delete();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Delete failed: $e')));
      return;
    }
    final p = await SharedPreferences.getInstance();
    _items.removeAt(idx);
    await p.setStringList('recycle_bin', _items);
    if (mounted) setState(() {});
    widget.onRefreshMain();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF121212),
        image: widget.wall != null ? DecorationImage(image: FileImage(File(widget.wall!)), fit: BoxFit.cover) : null,
      ),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: widget.bl, sigmaY: widget.bl),
        child: Scaffold(
          backgroundColor: Colors.black.withValues(alpha: widget.wall != null ? widget.op : 0.0),
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const Text('Recycle Bin'),
            actions: [
              if (_items.isNotEmpty)
                TextButton(
                  onPressed: () async {
                    for (int i = _items.length - 1; i >= 0; i--) {
                      await _deletePerm(i);
                    }
                  },
                  child: const Text('Empty', style: TextStyle(color: Colors.redAccent)),
                ),
            ],
          ),
          body: _items.isEmpty
              ? const Center(child: Text('Recycle Bin is empty', style: TextStyle(color: Colors.white70)))
              : ListView.builder(
                  itemCount: _items.length,
                  itemBuilder: (_, i) {
                    final parts = _items[i].split('|');
                    final isVault = parts.isNotEmpty && parts[0] == 'vault' && parts.length >= 6;
                    final current = parts.length >= 5 && !isVault;
                    final name = isVault ? parts[3] : current ? parts[1] : (parts.length > 2 ? parts[2] : 'Deleted File');
                    final isVid = isVault ? parts[4] == '1' : current ? parts[3] == 'v' : (parts.length > 3 && parts[3] == '1');
                    return ListTile(
                      leading: Icon(isVid ? Icons.video_file : Icons.audio_file, color: widget.accent),
                      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: Icon(Icons.restore, color: widget.accent),
                            tooltip: 'Restore',
                            onPressed: () => _restore(i),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_forever, color: Colors.redAccent),
                            tooltip: 'Delete Forever',
                            onPressed: () => _deletePerm(i),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}

class PrivacyAuthScreen extends StatefulWidget {
  final Color accent;
  final String? wall;
  final double op;
  final double bl;
  final VoidCallback onRefreshMain;
  const PrivacyAuthScreen({
    super.key,
    required this.accent,
    this.wall,
    required this.op,
    required this.bl,
    required this.onRefreshMain,
  });
  @override
  State<PrivacyAuthScreen> createState() => _PrivacyAuthScreenState();
}

class _PrivacyAuthScreenState extends State<PrivacyAuthScreen> {
  String? _pin;
  String? _pattern;
  int _lockType = 0; // 0: PIN, 1: Pattern, 2: Fingerprint, 3: Face Lock
  final TextEditingController _pinCtrl = TextEditingController();
  final List<int> _patternNodes = [];
  final LocalAuthentication _auth = LocalAuthentication();

  @override
  void initState() {
    super.initState();
    _loadLock();
  }

  Future<void> _loadLock() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _pin = p.getString('priv_pin');
      _pattern = p.getString('priv_pat');
      _lockType = p.getInt('priv_type') ?? 0;
    });
    if (_pin != null && (_lockType == 2 || _lockType == 3)) {
      _tryBiometric();
    }
  }

  Future<void> _tryBiometric() async {
    try {
      final canCheck = await _auth.canCheckBiometrics || await _auth.isDeviceSupported();
      if (!canCheck) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Biometric not set up in phone settings')),
          );
        }
        return;
      }
      final ok = await _auth.authenticate(
        localizedReason: _lockType == 3 ? 'Scan Face to unlock Privacy Vault' : 'Scan Fingerprint to unlock Privacy Vault',
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
          useErrorDialogs: true,
        ),
      );
      if (ok && mounted) _openVault();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Biometric error: $e')),
        );
      }
    }
  }

  void _openVault() {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => PrivacyVaultScreen(
          accent: widget.accent,
          wall: widget.wall,
          op: widget.op,
          bl: widget.bl,
          onRefreshMain: widget.onRefreshMain,
        ),
      ),
    );
  }

  void _onPatternNodeTouch(int idx) {
    if (_patternNodes.contains(idx)) return;
    setState(() => _patternNodes.add(idx));
  }

  Future<void> _verifyOrSavePattern() async {
    if (_patternNodes.length < 4) {
      setState(() => _patternNodes.clear());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connect at least 4 to 9 dots'), backgroundColor: Colors.redAccent),
      );
      return;
    }
    final entered = _patternNodes.join('-');
    final p = await SharedPreferences.getInstance();
    if (_pattern == null) {
      await p.setString('priv_pat', entered);
      _pattern = entered;
      if (mounted) _openVault();
    } else if (entered == _pattern) {
      if (mounted) _openVault();
    } else {
      setState(() => _patternNodes.clear());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Wrong Pattern! Try again'), backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF141810),
        image: widget.wall != null ? DecorationImage(image: FileImage(File(widget.wall!)), fit: BoxFit.cover) : null,
      ),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: widget.bl, sigmaY: widget.bl),
        child: Scaffold(
          backgroundColor: Colors.black.withValues(alpha: widget.wall != null ? widget.op : 0.0),
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            centerTitle: true,
            title: const Text('Privacy Lock'),
          ),
          body: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: _pin == null
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Icon(Icons.lock_outline_rounded, size: 54, color: widget.accent),
                        const SizedBox(height: 14),
                        const Text(
                          'Set 4-Digit Privacy PIN',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 20),
                        SizedBox(
                          width: 220,
                          child: TextField(
                            controller: _pinCtrl,
                            maxLength: 4,
                            autofocus: true,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 26, letterSpacing: 12, fontWeight: FontWeight.bold),
                            decoration: InputDecoration(
                              counterText: '',
                              hintText: '••••',
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(color: Colors.white24),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(color: widget.accent, width: 2),
                              ),
                            ),
                            onChanged: (v) async {
                              if (v.trim().length == 4) {
                                final p = await SharedPreferences.getInstance();
                                await p.setString('priv_pin', v.trim());
                                await p.setInt('priv_type', 0);
                                _pin = v.trim();
                                _pinCtrl.clear();
                                if (mounted) _openVault();
                              }
                            },
                          ),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        if (_lockType == 0) ...[
                          const Text(
                            'Enter 4-Digit PIN',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 16, color: Colors.white70),
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            width: 220,
                            child: TextField(
                              controller: _pinCtrl,
                              maxLength: 4,
                              autofocus: true,
                              obscureText: true,
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 28, letterSpacing: 12, fontWeight: FontWeight.bold),
                              decoration: InputDecoration(
                                counterText: '',
                                hintText: '••••',
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: const BorderSide(color: Colors.white24),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide(color: widget.accent, width: 2),
                                ),
                              ),
                              onChanged: (v) {
                                if (v.trim() == _pin?.trim()) {
                                  _openVault();
                                } else if (v.trim().length == 4) {
                                  _pinCtrl.clear();
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Wrong PIN! Try again'), backgroundColor: Colors.redAccent),
                                  );
                                }
                              },
                            ),
                          ),
                        ] else if (_lockType == 1) ...[
                          Text(
                            _pattern == null ? 'Draw Pattern (up to 9 dots)' : 'Draw Pattern to Unlock',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 16, color: Colors.white70),
                          ),
                          const SizedBox(height: 20),
                          SizedBox(
                            width: 240,
                            height: 240,
                            child: GestureDetector(
                              onPanUpdate: (details) {
                                final box = details.localPosition;
                                const cell = 80.0;
                                final col = (box.dx / cell).floor();
                                final row = (box.dy / cell).floor();
                                if (col >= 0 && col < 3 && row >= 0 && row < 3) {
                                  final center = Offset(col * cell + 40, row * cell + 40);
                                  if ((box - center).distance < 34) {
                                    _onPatternNodeTouch(row * 3 + col);
                                  }
                                }
                              },
                              onPanEnd: (_) => _verifyOrSavePattern(),
                              child: GridView.builder(
                                physics: const NeverScrollableScrollPhysics(),
                                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 3,
                                  mainAxisSpacing: 24,
                                  crossAxisSpacing: 24,
                                ),
                                itemCount: 9,
                                itemBuilder: (_, idx) {
                                  final sel = _patternNodes.contains(idx);
                                  return GestureDetector(
                                    onTap: () {
                                      _onPatternNodeTouch(idx);
                                      if (_patternNodes.length == 9) _verifyOrSavePattern();
                                    },
                                    child: AnimatedContainer(
                                      duration: const Duration(milliseconds: 150),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: sel ? widget.accent.withValues(alpha: 0.25) : Colors.white10,
                                        border: Border.all(
                                          color: sel ? widget.accent : Colors.white30,
                                          width: sel ? 3 : 1.5,
                                        ),
                                      ),
                                      child: Center(
                                        child: Container(
                                          width: sel ? 18 : 12,
                                          height: sel ? 18 : 12,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: sel ? widget.accent : Colors.white54,
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                          if (_patternNodes.isNotEmpty)
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                TextButton(
                                  onPressed: () => setState(() => _patternNodes.clear()),
                                  child: const Text('Clear', style: TextStyle(color: Colors.white70)),
                                ),
                                const SizedBox(width: 12),
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(backgroundColor: widget.accent, foregroundColor: Colors.black),
                                  onPressed: _verifyOrSavePattern,
                                  child: const Text('Done'),
                                ),
                              ],
                            ),
                        ] else ...[
                          GestureDetector(
                            onTap: _tryBiometric,
                            child: Container(
                              padding: const EdgeInsets.all(24),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: widget.accent.withValues(alpha: 0.14),
                                border: Border.all(color: widget.accent, width: 2),
                              ),
                              child: Icon(
                                _lockType == 2 ? Icons.fingerprint_rounded : Icons.face_rounded,
                                size: 68,
                                color: widget.accent,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            _lockType == 2 ? 'Tap Fingerprint to Unlock' : 'Tap Face Lock to Unlock',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
                          ),
                        ],
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class PrivacyVaultScreen extends StatefulWidget {
  final Color accent;
  final String? wall;
  final double op;
  final double bl;
  final VoidCallback onRefreshMain;
  const PrivacyVaultScreen({
    super.key,
    required this.accent,
    required this.wall,
    required this.op,
    required this.bl,
    required this.onRefreshMain,
  });
  @override
  State<PrivacyVaultScreen> createState() => _PrivacyVaultScreenState();
}

class _PrivacyVaultScreenState extends State<PrivacyVaultScreen> {
  static const MethodChannel _mediaChannel = MethodChannel('com.playit.pro/audio_fx');
  List<String> _entries = [];
  int _vaultTab = 0; // 0 = Videos, 1 = Music

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    setState(() => _entries = p.getStringList('vault_v2') ?? []);
  }

  final Set<String> _selectedEntries = <String>{};
  final Map<String, Future<Uint8List?>> _privateThumbs = <String, Future<Uint8List?>>{};
  bool _selectionMode = false;

  Future<Uint8List?> _privateThumbnail(String path) {
    return _privateThumbs.putIfAbsent(path, () => video_thumb.VideoThumbnail.thumbnailData(
      video: path,
      timeMs: 1000,
      imageFormat: video_thumb.ImageFormat.JPEG,
      maxWidth: 320,
      quality: 85,
    ));
  }

  Future<void> _moveAssetToVault(AssetEntity asset, bool isVid) async {
    final f = await asset.originFile ?? await asset.file;
    if (f == null) throw Exception('Could not access selected media');
    final dir = await getApplicationDocumentsDirectory();
    final vaultDir = Directory('${dir.path}/.private_vault');
    if (!await vaultDir.exists()) await vaultDir.create(recursive: true);
    final origName = f.path.split('/').last;
    final origDir = f.parent.path;
    final dest = '${vaultDir.path}/${DateTime.now().microsecondsSinceEpoch}_$origName';
    final entry = '$dest|$origDir|$origName|${isVid ? '1' : '0'}';
    var metadataSaved = false;
    var mediaEntryRemoved = false;
    try {
      await f.copy(dest);
      final vaultCopy = File(dest);
      if (!await vaultCopy.exists() || await vaultCopy.length() != await f.length()) {
        throw Exception('Private copy could not be verified');
      }
      final prefs = await SharedPreferences.getInstance();
      final updated = List<String>.from(_entries)..add(entry);
      await prefs.setStringList('vault_v2', updated);
      metadataSaved = true;
      await PhotoManager.editor.deleteWithIds([asset.id]);
      final remaining = await AssetEntity.fromId(asset.id);
      if (remaining != null) {
        throw Exception('Approve Android delete confirmation and try again');
      }
      mediaEntryRemoved = true;
      if (await f.exists()) await f.delete();
      if (await f.exists()) throw Exception('Android did not remove the original completely');
      _entries.add(entry);
    } catch (_) {
      if (mediaEntryRemoved) {
        if (!_entries.contains(entry)) _entries.add(entry);
        if (metadataSaved) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setStringList('vault_v2', _entries);
        }
      } else {
        if (metadataSaved) {
          final prefs = await SharedPreferences.getInstance();
          final updated = List<String>.from(_entries)..remove(entry);
          await prefs.setStringList('vault_v2', updated);
        }
        final partial = File(dest);
        if (await partial.exists()) await partial.delete();
      }
      rethrow;
    }
  }

  Future<void> _addMedia(bool isVid) async {
    final paths = await PhotoManager.getAssetPathList(
      type: isVid ? RequestType.video : RequestType.audio,
    );
    if (paths.isEmpty) return;
    final items = await paths.first.getAssetListRange(start: 0, end: 500);
    if (!mounted) return;
    final selected = <int>{};
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF171717),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final allSelected = items.isNotEmpty && selected.length == items.length;
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(context).size.height * 0.78,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                    child: Row(children: [
                      Expanded(child: Text(isVid ? 'Select Videos' : 'Select Music', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
                      TextButton(
                        onPressed: () => setSheetState(() {
                          if (allSelected) { selected.clear(); } else { selected.addAll(List<int>.generate(items.length, (i) => i)); }
                        }),
                        child: Text(allSelected ? 'Clear All' : 'Select All'),
                      ),
                    ]),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: items.length,
                      itemBuilder: (_, i) {
                        final asset = items[i];
                        final checked = selected.contains(i);
                        return ListTile(
                          leading: Icon(isVid ? Icons.video_library : Icons.music_note, color: widget.accent),
                          title: Text(asset.title ?? 'Media File', maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text(checked ? 'Selected' : 'Tap to select'),
                          trailing: Checkbox(value: checked, activeColor: widget.accent, onChanged: (v) => setSheetState(() { if (v == true) selected.add(i); else selected.remove(i); })),
                          onLongPress: () => setSheetState(() => selected.add(i)),
                          onTap: () => setSheetState(() { if (checked) selected.remove(i); else selected.add(i); }),
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: widget.accent, foregroundColor: Colors.black),
                        onPressed: selected.isEmpty ? null : () async {
                          final chosen = selected.toList()..sort();
                          Navigator.pop(sheetContext);
                          var moved = 0;
                          final errors = <String>[];
                          for (final index in chosen) {
                            try { await _moveAssetToVault(items[index], isVid); moved++; }
                            catch (e) { errors.add('${items[index].title ?? 'File'}: $e'); }
                          }
                          widget.onRefreshMain();
                          if (mounted) {
                            setState(() {});
                            ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(
                              content: Text(errors.isEmpty ? '$moved file(s) moved to Privacy Folder' : '$moved moved, ${errors.length} failed. ${errors.first}'),
                              duration: const Duration(seconds: 5),
                            ));
                          }
                        },
                        child: Text('Add ${selected.length} to Privacy Folder'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _moveSelectedToRecycleBin() async {
    if (_selectedEntries.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final bin = List<String>.from(prefs.getStringList('recycle_bin') ?? <String>[]);
    final remaining = List<String>.from(_entries);
    var moved = 0;
    for (final entry in _selectedEntries.toList()) {
      final index = remaining.indexOf(entry);
      if (index < 0) continue;
      final parts = entry.split('|');
      if (parts.length < 4) continue;
      final file = File(parts[0]);
      if (!await file.exists()) continue;
      bin.add('vault|${parts[0]}|${parts[1]}|${parts[2]}|${parts[3]}|${DateTime.now().millisecondsSinceEpoch}');
      remaining.removeAt(index);
      moved++;
    }
    await prefs.setStringList('recycle_bin', bin);
    await prefs.setStringList('vault_v2', remaining);
    if (!mounted) return;
    setState(() {
      _entries = remaining;
      _selectedEntries.clear();
      _selectionMode = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$moved item(s) moved to Recycle Bin')));
  }

  void _toggleEntrySelection(String entry) {
    setState(() {
      _selectionMode = true;
      if (!_selectedEntries.add(entry)) _selectedEntries.remove(entry);
      if (_selectedEntries.isEmpty) _selectionMode = false;
    });
  }

  Future<void> _selectAllVisible() async {
    final visible = _entries.where((entry) {
      final parts = entry.split('|');
      final isVideo = parts.length > 3 && parts[3] == '1';
      return (_vaultTab == 0 && isVideo) || (_vaultTab == 1 && !isVideo);
    }).toList();
    setState(() {
      if (_selectedEntries.length == visible.length && visible.every(_selectedEntries.contains)) {
        _selectedEntries.clear();
        _selectionMode = false;
      } else {
        _selectedEntries..clear()..addAll(visible);
        _selectionMode = visible.isNotEmpty;
      }
    });
  }

  Future<String?> _restoreVaultEntry(String entry) async {
    final parts = entry.split('|');
    if (parts.length < 4) return 'Invalid private file record';
    final vFile = File(parts[0]);
    final originalDir = Directory(parts[1]);
    final dest = File('${parts[1]}/${parts[2]}');
    var copiedForRestore = false;
    try {
      if (!await vFile.exists()) throw Exception('Private media file not found');
      if (!await originalDir.exists()) await originalDir.create(recursive: true);
      if (await dest.exists()) throw Exception('A file with this name already exists in the original folder');
      await vFile.copy(dest.path);
      copiedForRestore = true;
      if (!await dest.exists() || await dest.length() != await vFile.length()) {
        throw Exception('Restored file could not be verified');
      }
      await _mediaChannel.invokeMethod<String>('scanMedia', {'path': dest.path});
      await vFile.delete();
    } catch (e) {
      if (copiedForRestore && await dest.exists() && await vFile.exists()) {
        await dest.delete();
      }
      return e.toString();
    }
    final prefs = await SharedPreferences.getInstance();
    _entries.remove(entry);
    _privateThumbs.remove(parts[0]);
    await prefs.setStringList('vault_v2', _entries);
    return null;
  }

  Future<void> _unhide(int idx) async {
    if (idx < 0 || idx >= _entries.length) return;
    final error = await _restoreVaultEntry(_entries[idx]);
    if (error != null) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not restore file: $error')),
      );
      return;
    }
    widget.onRefreshMain();
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Restored to internal storage')),
      );
    }
  }

  Future<void> _restoreSelectedToInternalStorage() async {
    if (_selectedEntries.isEmpty) return;
    final chosen = _selectedEntries.toList();
    var restored = 0;
    final failures = <String>[];
    for (final entry in chosen) {
      final parts = entry.split('|');
      final name = parts.length > 2 ? parts[2] : 'Private file';
      final error = await _restoreVaultEntry(entry);
      if (error == null) {
        restored++;
      } else {
        failures.add('$name: $error');
      }
    }
    if (!mounted) return;
    setState(() {
      _selectedEntries.clear();
      _selectionMode = false;
    });
    if (restored > 0) widget.onRefreshMain();
    final message = failures.isEmpty
        ? '$restored file(s) restored to internal storage'
        : '$restored restored, ${failures.length} failed. ${failures.first}';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 5)),
    );
  }

  Widget _buildPrivateAudioBar() {
    return ValueListenableBuilder<String?>(
      valueListenable: GlobalAudio.currentTitle,
      builder: (_, title, __) {
        if (title == null || !GlobalAudio.isPrivateTrack.value) {
          return const SizedBox.shrink();
        }
        return Container(
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF1A1E19),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: widget.accent.withValues(alpha: 0.45)),
          ),
          child: Row(
            children: [
              Icon(Icons.music_note, color: widget.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: widget.accent, fontWeight: FontWeight.w600),
                ),
              ),
              StreamBuilder<ja.PlayerState>(
                stream: GlobalAudio.player.playerStateStream,
                builder: (_, snap) {
                  final playing = snap.data?.playing ?? false;
                  return IconButton(
                    icon: Icon(playing ? Icons.pause_circle : Icons.play_circle, color: widget.accent, size: 30),
                    onPressed: () => playing ? GlobalAudio.player.pause() : GlobalAudio.player.play(),
                  );
                },
              ),
              IconButton(
                tooltip: 'Stop & Close',
                icon: const Icon(Icons.close, color: Colors.white70),
                onPressed: GlobalAudio.stopAndClose,
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF121212),
        image: widget.wall != null ? DecorationImage(image: FileImage(File(widget.wall!)), fit: BoxFit.cover) : null,
      ),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: widget.bl, sigmaY: widget.bl),
        child: Scaffold(
          backgroundColor: Colors.black.withValues(alpha: widget.wall != null ? widget.op : 0.0),
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const Text('Privacy Folder'),
            actions: [
              if (_selectionMode)
                IconButton(
                  tooltip: 'Cancel selection',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() { _selectionMode = false; _selectedEntries.clear(); }),
                ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert_rounded),
                color: const Color(0xFF1E221A),
                onSelected: (action) async {
                  if (action == 'select_all') { await _selectAllVisible(); return; }
                  if (action == 'multi') { setState(() => _selectionMode = !_selectionMode); return; }
                  if (action == 'recycle') { await _moveSelectedToRecycleBin(); return; }
                  if (action == 'restore') { await _restoreSelectedToInternalStorage(); return; }
                  final t = int.tryParse(action);
                  if (t == null) return;
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setInt('priv_type', t);
                  if (t == 1) await prefs.remove('priv_pat');
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t == 0 ? 'Lock method changed to PIN' : t == 1 ? 'Lock method changed to Pattern (draw new pattern next time)' : t == 2 ? 'Lock method changed to Fingerprint' : 'Lock method changed to Face Lock')));
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'multi', child: Text(_selectionMode ? 'Exit Multi Select' : 'Multi Select')),
                  const PopupMenuItem(value: 'select_all', child: Text('Select All')),
                  PopupMenuItem(value: 'recycle', enabled: _selectedEntries.isNotEmpty, child: Text('Move selected to Recycle Bin')),
                  PopupMenuItem(value: 'restore', enabled: _selectedEntries.isNotEmpty, child: Text('Restore selected to Internal Storage')),
                  const PopupMenuDivider(),
                  const PopupMenuItem(value: '0', child: Text('Use 4-Digit PIN')),
                  const PopupMenuItem(value: '1', child: Text('Use Pattern Lock')),
                  const PopupMenuItem(value: '2', child: Text('Use Fingerprint')),
                  const PopupMenuItem(value: '3', child: Text('Use Face Lock')),
                ],
              ),
            ],
          ),
          bottomNavigationBar: SafeArea(child: _buildPrivateAudioBar()),
          floatingActionButton: FloatingActionButton(
            backgroundColor: widget.accent,
            foregroundColor: Colors.black,
            onPressed: () {
              showModalBottomSheet(
                context: context,
                backgroundColor: const Color(0xFF1A1A1A),
                builder: (_) => SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ListTile(
                        leading: Icon(Icons.video_library, color: widget.accent),
                        title: const Text('Hide Video'),
                        onTap: () {
                          Navigator.pop(context);
                          _addMedia(true);
                        },
                      ),
                      ListTile(
                        leading: Icon(Icons.music_note, color: widget.accent),
                        title: const Text('Hide Audio'),
                        onTap: () {
                          Navigator.pop(context);
                          _addMedia(false);
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
            child: const Icon(Icons.add),
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: Row(
                  children: [
                    for (final tab in const [(0, 'Videos'), (1, 'Music')])
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: ChoiceChip(
                            label: Center(child: Text(tab.$2)),
                            selected: _vaultTab == tab.$1,
                            selectedColor: widget.accent.withValues(alpha: 0.25),
                            onSelected: (_) => setState(() => _vaultTab = tab.$1),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Builder(builder: (_) {
                  final visible = <int>[];
                  for (var i = 0; i < _entries.length; i++) {
                    final parts = _entries[i].split('|');
                    final isVideo = parts.length > 3 && parts[3] == '1';
                    if ((_vaultTab == 0 && isVideo) || (_vaultTab == 1 && !isVideo)) visible.add(i);
                  }
                  if (visible.isEmpty) {
                    return Center(child: Text(_entries.isEmpty ? 'No private files yet. Tap + to hide videos or music.' : (_vaultTab == 0 ? 'No private videos' : 'No private music')));
                  }
                  return GestureDetector(
                    onHorizontalDragEnd: (details) {
                      final velocity = details.primaryVelocity ?? 0;
                      if (velocity.abs() < 120) return;
                      setState(() => _vaultTab = (velocity < 0 ? _vaultTab + 1 : _vaultTab - 1).clamp(0, 1).toInt());
                    },
                    child: ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (_, row) {
                        final i = visible[row];
                        final parts = _entries[i].split('|');
                        final name = parts.length > 2 ? parts[2] : 'Private File';
                        final isVid = parts.length > 3 && parts[3] == '1';
                        return ListTile(
                          leading: _selectionMode
                              ? Checkbox(value: _selectedEntries.contains(_entries[i]), activeColor: widget.accent, onChanged: (_) => _toggleEntrySelection(_entries[i]))
                              : isVid
                                  ? FutureBuilder<Uint8List?>(
                                      future: _privateThumbnail(parts[0]),
                                      builder: (_, snap) {
                                        if (snap.hasError || snap.data == null) {
                                          return Container(width: 64, height: 48, decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(6)), child: Icon(Icons.video_file, color: widget.accent));
                                        }
                                        return ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.memory(snap.data!, width: 64, height: 48, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Icon(Icons.video_file, color: widget.accent)));
                                      },
                                    )
                                  : Icon(Icons.music_note, color: widget.accent, size: 30),
                          title: Text(name, maxLines: 2, softWrap: true, overflow: TextOverflow.ellipsis),
                          trailing: _selectionMode
                              ? null
                              : IconButton(icon: const Icon(Icons.lock_open, color: Colors.white70), tooltip: 'Unhide', onPressed: () => _unhide(i)),
                          onLongPress: () => _toggleEntrySelection(_entries[i]),
                          onTap: () async {
                            if (_selectionMode) { _toggleEntrySelection(_entries[i]); return; }
                            final privateFile = File(parts[0]);
                            if (!await privateFile.exists()) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Private media file not found')));
                              return;
                            }
                            if (isVid) {
                              if (!mounted) return;
                              Navigator.push(context, MaterialPageRoute(builder: (_) => SwipeVideoPlayer(file: privateFile, title: name, accent: widget.accent)));
                            } else {
                              try { await GlobalAudio.playPrivateFile(privateFile, name); }
                              catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Unable to play private audio: $e'))); }
                            }
                          },
                        );
                      },
                    ),
                  );
                }),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ThemeEditorScreen extends StatefulWidget {
  final Color accent;
  final String? wall;
  final double opacity;
  final double blur;
  final Function(Color, String?, double, double) onSave;
  const ThemeEditorScreen({
    super.key,
    required this.accent,
    required this.wall,
    required this.opacity,
    required this.blur,
    required this.onSave,
  });
  @override
  State<ThemeEditorScreen> createState() => _ThemeEditorScreenState();
}

class _ThemeEditorScreenState extends State<ThemeEditorScreen> {
  late Color _c;
  String? _w;
  late double _op;
  late double _bl;
  List<Color> _palette = [
    const Color(0xFF00E676),
    const Color(0xFF2979FF),
    const Color(0xFFFF1744),
    const Color(0xFFFF9100),
    const Color(0xFFD500F9),
    const Color(0xFF00E5FF),
    const Color(0xFFFFEA00),
    const Color(0xFFFFFFFF),
    const Color(0xFF90A4AE),
  ];

  @override
  void initState() {
    super.initState();
    _c = widget.accent;
    _w = widget.wall;
    _op = widget.opacity;
    _bl = widget.blur;
    if (_w != null) _extractColors(_w!);
  }

  Future<void> _extractColors(String path) async {
    try {
      final pg = await PaletteGenerator.fromImageProvider(
        ResizeImage(FileImage(File(path)), width: 120),
        maximumColorCount: 8,
      );
      final extracted = pg.colors.toList();
      if (extracted.isNotEmpty && mounted) {
        setState(() {
          const defaults = <Color>[
            Color(0xFF00E676),
            Color(0xFF2979FF),
            Color(0xFFFF1744),
            Color(0xFFFF9100),
            Color(0xFFD500F9),
            Color(0xFF00E5FF),
            Color(0xFFFFEA00),
            Color(0xFFFFFFFF),
            Color(0xFF90A4AE),
          ];
          final combined = <Color>[];
          for (final color in [...extracted, ...defaults]) {
            if (!combined.any((existing) => existing.value == color.value)) {
              combined.add(color);
            }
          }
          _palette = combined;
        });
      }
    } catch (_) {}
  }

  Future<void> _pickAndCrop() async {
    final p = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (p == null) return;
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    final cropped = await ImageCropper().cropImage(
      sourcePath: p.path,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: 'Crop',
          toolbarColor: Colors.black,
          statusBarColor: Colors.black,
          cropFrameColor: Colors.black,
          backgroundColor: Colors.black,
          activeControlsWidgetColor: _c,
          toolbarWidgetColor: Colors.white,
          initAspectRatio: CropAspectRatioPreset.original,
          lockAspectRatio: false,
        ),
      ],
    );
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (cropped == null) return;
    String finalPath = cropped.path;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final saved = await File(cropped.path).copy('${dir.path}/wall_${DateTime.now().millisecondsSinceEpoch}.jpg');
      finalPath = saved.path;
    } catch (_) {}
    if (mounted) setState(() => _w = finalPath);
    await _extractColors(finalPath);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF141414),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Customize', style: TextStyle(fontSize: 18)),
        actions: [
          TextButton(
            onPressed: () {
              widget.onSave(_c, _w, _op, _bl);
              Navigator.pop(context);
            },
            child: Text('Confirm', style: TextStyle(color: _c, fontSize: 16, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 52, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Colors.white24, width: 2),
                color: const Color(0xFF1E1E1E),
                image: _w != null ? DecorationImage(image: ResizeImage(FileImage(File(_w!)), width: 480), fit: BoxFit.cover) : null,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(22),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: _bl, sigmaY: _bl),
                  child: Container(
                    color: Colors.black.withValues(alpha: _w != null ? _op : 0.0),
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('PLAYit', style: TextStyle(color: _c, fontWeight: FontWeight.bold, fontSize: 16)),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Text('Video', style: TextStyle(color: _c, fontSize: 11, fontWeight: FontWeight.bold)),
                            const SizedBox(width: 10),
                            const Text('Folder', style: TextStyle(color: Colors.white60, fontSize: 11)),
                            const SizedBox(width: 10),
                            const Text('Playlist', style: TextStyle(color: Colors.white60, fontSize: 11)),
                          ],
                        ),
                        const SizedBox(height: 16),
                        for (int i = 1; i <= 3; i++)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Row(
                              children: [
                                Container(
                                  width: 48,
                                  height: 30,
                                  decoration: BoxDecoration(
                                    color: _c.withValues(alpha: 0.25),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Icon(Icons.play_arrow, color: _c, size: 16),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('Sample Video $i.mp4', style: const TextStyle(fontSize: 10)),
                                      Text('Anime', style: TextStyle(fontSize: 9, color: _c)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          OutlinedButton(
            onPressed: _pickAndCrop,
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: Colors.white54),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(25)),
            ),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 10),
              child: Text('Change background', style: TextStyle(color: Colors.white)),
            ),
          ),
          if (_w != null)
            TextButton(
              onPressed: () => setState(() => _w = null),
              child: const Text('Remove Wallpaper', style: TextStyle(color: Colors.redAccent, fontSize: 12)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Column(
              children: [
                Row(
                  children: [
                    const Text('Color', style: TextStyle(color: Colors.white70)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SizedBox(
                        height: 36,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: _palette
                              .map(
                                (col) => GestureDetector(
                                  onTap: () => setState(() => _c = col),
                                  child: Container(
                                    margin: const EdgeInsets.only(right: 10),
                                    width: 32,
                                    height: 32,
                                    decoration: BoxDecoration(
                                      color: col,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: _c == col ? Colors.white : Colors.transparent,
                                        width: 2.5,
                                      ),
                                    ),
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const SizedBox(width: 85, child: Text('Transparency')),
                    Expanded(
                      child: Slider(
                        activeColor: _c,
                        min: 0.1,
                        max: 0.9,
                        value: _op,
                        onChanged: (v) => setState(() => _op = v),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const SizedBox(width: 85, child: Text('Blurry')),
                    Expanded(
                      child: Slider(
                        activeColor: _c,
                        min: 0.0,
                        max: 15.0,
                        value: _bl,
                        onChanged: (v) => setState(() => _bl = v),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
