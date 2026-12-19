import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:path_provider/path_provider.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:just_audio_background/just_audio_background.dart';
import 'players.dart';
import 'me_screens.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  // Diagnostic build: never hide AudioService startup failures.
  try {
    await JustAudioBackground.init(
      androidNotificationChannelId: 'com.playit.pro.channel.audio',
      androidNotificationChannelName: 'PLAYit Pro Audio',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: false,
      notificationColor: const Color(0xFFFF4D6D),
      androidNotificationChannelDescription: 'Music playback controls',
    );
    GlobalAudio.recordDiagnostic('AudioService init: SUCCESS');
  } catch (e, st) {
    GlobalAudio.recordDiagnostic('AudioService init: FAILED - $e');
    GlobalAudio.recordDiagnostic(st.toString());
  }

  if (Platform.isAndroid) {
    try {
      final status = await Permission.notification.request();
      GlobalAudio.recordDiagnostic('Notification permission: ${status.name}');
    } catch (e) {
      GlobalAudio.recordDiagnostic('Notification permission request error: $e');
    }
  }
  runApp(const PlayitApp());
}

class PlayitApp extends StatefulWidget {
  const PlayitApp({super.key});
  @override
  State<PlayitApp> createState() => _PlayitAppState();
}

class _PlayitAppState extends State<PlayitApp> {
  Color _accent = const Color(0xFF00E676);
  String? _wallpaper;
  double _opacity = 0.55;
  double _blur = 0.0;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _accent = Color(p.getInt('accent') ?? 0xFF00E676);
      final wp = p.getString('wall');
      _wallpaper = (wp != null && File(wp).existsSync()) ? wp : null;
      _opacity = p.getDouble('opacity') ?? 0.55;
      _blur = p.getDouble('blur') ?? 0.0;
    });
    GlobalAudio.wallPath = _wallpaper;
  }

  Future<void> _saveTheme(Color c, String? w, double op, double bl) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('accent', c.toARGB32());
    if (w != null) {
      await p.setString('wall', w);
    } else {
      await p.remove('wall');
    }
    await p.setDouble('opacity', op);
    await p.setDouble('blur', bl);
    final wallpaperChanged = GlobalAudio.wallPath != w;
    GlobalAudio.wallPath = w;
    setState(() {
      _accent = c;
      _wallpaper = w;
      _opacity = op;
      _blur = bl;
    });
    // Refresh Android's media artwork only when the selected wallpaper changes.
    if (wallpaperChanged && GlobalAudio.queue.isNotEmpty) {
      await GlobalAudio.refreshNotificationArtwork();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: Colors.transparent,
        colorScheme: ColorScheme.dark(primary: _accent),
      ),
      home: HomeShell(
        accent: _accent,
        wallpaper: _wallpaper,
        opacity: _opacity,
        blur: _blur,
        onSaveTheme: _saveTheme,
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  final Color accent;
  final String? wallpaper;
  final double opacity;
  final double blur;
  final Function(Color, String?, double, double) onSaveTheme;

  const HomeShell({
    super.key,
    required this.accent,
    required this.wallpaper,
    required this.opacity,
    required this.blur,
    required this.onSaveTheme,
  });

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _navIndex = 0;
  int _videoSubTab = 0;
  int _musicSubTab = 0;
  bool _isGrid = false;
  final PageController _mainPageCtrl = PageController();
  final PageController _vidSubCtrl = PageController();
  final PageController _audSubCtrl = PageController();
  List<AssetEntity> _videos = [];
  List<AssetEntity> _audios = [];
  List<AssetPathEntity> _vidFolders = [];
  List<AssetPathEntity> _audFolders = [];
  Set<String> _hiddenIds = {};
  Set<String> _favIds = {};
  Map<String, String> _songArts = {};
  int _sortBy = 1;
  bool _sortAsc = true;
  bool _loading = true;
  bool _permDenied = false;

  @override
  void initState() {
    super.initState();
    GlobalAudio.initListener();
    _initScan();
  }

  Future<void> _initScan() async {
    if (_videos.isEmpty && _audios.isEmpty) setState(() => _loading = true);
    
    final p = await SharedPreferences.getInstance();
    _hiddenIds = (p.getStringList('hidden_ids') ?? []).toSet();
    _favIds = (p.getStringList('fav_ids') ?? []).toSet();
    final artKeys = p.getStringList('art_keys') ?? [];
    for (final k in artKeys) {
      final path = p.getString('art_$k');
      if (path != null && File(path).existsSync()) _songArts[k] = path;
    }

    if (Platform.isAndroid) {
      await [Permission.videos, Permission.audio, Permission.storage].request();
      if (!await Permission.manageExternalStorage.isGranted) {
        await Permission.manageExternalStorage.request();
      }
      if (!await Permission.ignoreBatteryOptimizations.isGranted) {
        await Permission.ignoreBatteryOptimizations.request();
      }
    }

    final ps = await PhotoManager.requestPermissionExtend();
    if (!ps.isAuth && !ps.hasAccess) {
      setState(() {
        _permDenied = true;
        _loading = false;
      });
      return;
    }

    final vPaths = await PhotoManager.getAssetPathList(type: RequestType.video);
    final aPaths = await PhotoManager.getAssetPathList(type: RequestType.audio);
    final vAll = await PhotoManager.getAssetPathList(type: RequestType.video, onlyAll: true);
    final aAll = await PhotoManager.getAssetPathList(type: RequestType.audio, onlyAll: true);

    List<AssetEntity> vids = [];
    List<AssetEntity> auds = [];
    if (vAll.isNotEmpty) {
      final total = await vAll.first.assetCountAsync;
      if (total > 0) vids = await vAll.first.getAssetListRange(start: 0, end: total);
    }
    if (aAll.isNotEmpty) {
      final total = await aAll.first.assetCountAsync;
      if (total > 0) auds = await aAll.first.getAssetListRange(start: 0, end: total);
    }

    vids = vids.where((e) => !_hiddenIds.contains(e.id)).toList();
    auds = auds.where((e) => !_hiddenIds.contains(e.id)).toList();

    // TEMPORARY DIAGNOSTIC: exclude the known HEVC test asset from the app's
    // video list while leaving the original file untouched in the phone gallery.
    // This lets us test whether this specific MediaStore asset triggers the issue.
    vids = vids.where((e) {
      final title = (e.title ?? '').toLowerCase();
      return !(title.contains('jojo') && title.contains('s04e14'));
    }).toList();

    final nonEmptyVids = <AssetPathEntity>[];
    for (final f in vPaths) {
      if (!f.isAll && (await f.assetCountAsync) > 0) nonEmptyVids.add(f);
    }
    final nonEmptyAuds = <AssetPathEntity>[];
    for (final f in aPaths) {
      if (!f.isAll && (await f.assetCountAsync) > 0) nonEmptyAuds.add(f);
    }

    setState(() {
      _videos = vids;
      _audios = auds;
      _vidFolders = nonEmptyVids;
      _audFolders = nonEmptyAuds;
      _permDenied = false;
      _loading = false;
    });
    _applySort();
  }
  

  int _naturalCompare(String a, String b) {
    final reg = RegExp(r'(\d+|\D+)');
    final ma = reg.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
    final mb = reg.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
    final len = min(ma.length, mb.length);
    for (int i = 0; i < len; i++) {
      final na = int.tryParse(ma[i]);
      final nb = int.tryParse(mb[i]);
      if (na != null && nb != null) {
        if (na != nb) return na.compareTo(nb);
      } else {
        final cmp = ma[i].compareTo(mb[i]);
        if (cmp != 0) return cmp;
      }
    }
    return ma.length.compareTo(mb.length);
  }

  void _applySort() {
    int cmp(AssetEntity a, AssetEntity b) {
      int res = 0;
      if (_sortBy == 0) {
        res = b.createDateTime.compareTo(a.createDateTime);
      } else if (_sortBy == 1) {
        res = _naturalCompare(a.title ?? '', b.title ?? '');
      } else if (_sortBy == 2) {
        res = a.duration.compareTo(b.duration);
      } else {
        res = (a.size.width * a.size.height).compareTo(b.size.width * b.size.height);
      }
      return _sortAsc ? res : -res;
    }

    setState(() {
      _videos.sort(cmp);
      _audios.sort(cmp);
      _vidFolders.sort((a, b) => _sortAsc ? _naturalCompare(a.name, b.name) : _naturalCompare(b.name, a.name));
      _audFolders.sort((a, b) => _sortAsc ? _naturalCompare(a.name, b.name) : _naturalCompare(b.name, a.name));
    });
  }
    Future<void> _setSongCover(String id) async {
    final xf = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (xf == null) return;
    final cropped = await ImageCropper().cropImage(
      sourcePath: xf.path,
      aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1),
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: 'Crop Cover Image',
          toolbarColor: Colors.black,
          toolbarWidgetColor: widget.accent,
          activeControlsWidgetColor: widget.accent,
          lockAspectRatio: true,
        ),
      ],
    );
    if (cropped == null) return;
    final dir = await getApplicationDocumentsDirectory();
    final dest = '${dir.path}/art_$id.jpg';
    await File(cropped.path).copy(dest);
    final p = await SharedPreferences.getInstance();
    final keys = (p.getStringList('art_keys') ?? []).toSet()..add(id);
    await p.setStringList('art_keys', keys.toList());
    await p.setString('art_$id', dest);
    setState(() => _songArts[id] = dest);
    // Android media artwork intentionally follows the app wallpaper, not per-song covers.
  }

  Future<void> _toggleFav(String id) async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      if (_favIds.contains(id)) {
        _favIds.remove(id);
      } else {
        _favIds.add(id);
      }
    });
    await p.setStringList('fav_ids', _favIds.toList());
  }

  Future<void> _moveToRecycleBin(AssetEntity item, bool isVid) async {
    final f = await item.originFile ?? await item.file;
    
    if (f == null) return;
    final p = await SharedPreferences.getInstance();
    final bin = p.getStringList('recycle_bin') ?? [];
    bin.add('${item.id}|${item.title ?? 'File'}|${f.path}|${isVid ? 'v' : 'a'}|${DateTime.now().millisecondsSinceEpoch}');
    await p.setStringList('recycle_bin', bin);
    _hiddenIds.add(item.id);
    await p.setStringList('hidden_ids', _hiddenIds.toList());
    setState(() {
      _videos.removeWhere((e) => e.id == item.id);
      _audios.removeWhere((e) => e.id == item.id);
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: const Text('Moved to Recycle Bin'), backgroundColor: widget.accent),
      );
    }
  }

  void _openSortSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.black,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (_, setSt) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Sort by', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: widget.accent)),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _sortIcon(Icons.calendar_today, 'Date', 0, setSt),
                  _sortIcon(Icons.sort_by_alpha, 'Name', 1, setSt),
                  _sortIcon(Icons.timer, 'Length', 2, setSt),
                  _sortIcon(Icons.sd_storage, 'Size', 3, setSt),
                ],
              ),
              const Divider(height: 24, color: Colors.white24),
              if (_sortBy == 0) ...[
                _sortTile('Newest', true, () {
                  setState(() => _sortAsc = true);
                  _applySort();
                  Navigator.pop(ctx);
                }),
                _sortTile('Oldest', false, () {
                  setState(() => _sortAsc = false);
                  _applySort();
                  Navigator.pop(ctx);
                }),
              ] else ...[
                _sortTile('Ascending', true, () {
                  setState(() => _sortAsc = true);
                  _applySort();
                  Navigator.pop(ctx);
                }),
                _sortTile('Descending', false, () {
                  setState(() => _sortAsc = false);
                  _applySort();
                  Navigator.pop(ctx);
                }),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _sortIcon(IconData icon, String label, int idx, StateSetter setSt) {
    final sel = _sortBy == idx;
    return GestureDetector(
      onTap: () => setSt(() => _sortBy = idx),
      child: Column(
        children: [
          CircleAvatar(
            backgroundColor: sel ? widget.accent : Colors.white12,
            child: Icon(icon, color: sel ? Colors.black : Colors.white),
          ),
          const SizedBox(height: 6),
          Text(label, style: TextStyle(color: sel ? widget.accent : Colors.white70, fontSize: 12)),
        ],
      ),
    );
  }

  Widget _sortTile(String label, bool asc, VoidCallback onTap) {
    final sel = _sortAsc == asc;
    return ListTile(
      title: Text(label, style: TextStyle(color: sel ? widget.accent : Colors.white)),
      trailing: sel ? Icon(Icons.check, color: widget.accent) : null,
      onTap: onTap,
    );
  }

  void _openSearch() {
    final list = _navIndex == 0 ? _videos : _audios;
    showSearch(
      context: context,
      delegate: MediaSearchDelegate(
        items: list,
        isVid: _navIndex == 0,
        accent: widget.accent,
        wall: widget.wallpaper,
        op: widget.opacity,
        bl: widget.blur,
        favIds: _favIds,
        songArts: _songArts,
        onToggleFav: _toggleFav,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool showSortBtn = (_navIndex == 0 && (_videoSubTab == 0 || _videoSubTab == 2)) ||
        (_navIndex == 1 && (_musicSubTab == 0 || _musicSubTab == 2));

    return Stack(
      fit: StackFit.expand,
      children: [
        if (widget.wallpaper != null)
          Image(image: ResizeImage(FileImage(File(widget.wallpaper!)), width: 1080), fit: BoxFit.cover, filterQuality: FilterQuality.low)
        else
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF141810), Color(0xFF0A0C08)],
              ),
            ),
          ),
        BackdropFilter(
          filter: ImageFilter.blur(sigmaX: widget.blur, sigmaY: widget.blur),
          child: Container(
            color: Colors.black.withValues(alpha: widget.wallpaper != null ? widget.opacity : 0.0),
          ),
        ),
        Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            title: Text(
              'PLAYit',
              style: TextStyle(color: widget.accent, fontWeight: FontWeight.bold, fontSize: 23),
            ),
            actions: [
              IconButton(
                tooltip: 'Music diagnostics',
                icon: const Icon(Icons.bug_report_outlined, color: Colors.white70),
                onPressed: _openMusicDiagnostics,
              ),
              if (_navIndex != 2)
                IconButton(icon: const Icon(Icons.search, color: Colors.white), onPressed: _openSearch),
              if (showSortBtn)
                IconButton(icon: const Icon(Icons.swap_vert, color: Colors.white), onPressed: _openSortSheet),
              if (_navIndex == 0 && _videoSubTab == 0)
                IconButton(
                  icon: Icon(_isGrid ? Icons.view_list_rounded : Icons.grid_view_rounded, color: Colors.white),
                  onPressed: () => setState(() => _isGrid = !_isGrid),
                ),
            ],
          ),
          body: Stack(
            children: [
              _permDenied
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Storage Permission Required to Load Videos & Music', textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(backgroundColor: widget.accent),
                            onPressed: () async {
                              await openAppSettings();
                              _initScan();
                            },
                            child: const Text('Grant Permission', style: TextStyle(color: Colors.black)),
                          ),
                        ],
                      ),
                    )
                  : _loading
                      ? Center(child: CircularProgressIndicator(color: widget.accent))
                      : PageView(
                          controller: _mainPageCtrl,
                          onPageChanged: (i) => setState(() => _navIndex = i),
                          children: [
                            _buildMediaTab(true),
                            _buildMediaTab(false),
                            MeTabScreen(
                              accent: widget.accent,
                              wall: widget.wallpaper,
                              op: widget.opacity,
                              bl: widget.blur,
                              onSaveTheme: widget.onSaveTheme,
                              onRefresh: _initScan,
                            ),
                          ],
                        ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildMiniAudioBar(),
                      _buildFloatingNavBar(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _checkAndroidMediaNotification() async {
    GlobalAudio.recordDiagnostic('Android notification check: started');
    try {
      final result = await const MethodChannel('com.playit.pro/audio_fx')
          .invokeMapMethod<String, dynamic>('getMediaNotificationDiagnostics');
      if (result == null) {
        GlobalAudio.recordDiagnostic('Android notification check: no response');
        return;
      }
      GlobalAudio.recordDiagnostic('Android notifications enabled: ${result['notificationsEnabled']}');
      GlobalAudio.recordDiagnostic('Media channel exists: ${result['channelExists']}');
      GlobalAudio.recordDiagnostic('Media channel importance: ${result['channelImportance']}');
      GlobalAudio.recordDiagnostic('Active app notifications: ${result['activeCount']}');
      final active = result['activeNotifications'];
      if (active is List) {
        for (final item in active) {
          GlobalAudio.recordDiagnostic('Active notification: $item');
        }
      }
    } catch (e) {
      GlobalAudio.recordDiagnostic('Android notification check FAILED: $e');
    }
  }

  void _openMusicDiagnostics() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF171B14),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.62,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text('Music Service Diagnostics',
                        style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                    ),
                    IconButton(
                      tooltip: 'Copy diagnostics',
                      icon: const Icon(Icons.copy_rounded, color: Colors.white70),
                      onPressed: () {
                        final report = GlobalAudio.diagnosticEntries.value.join('\n');
                        Clipboard.setData(ClipboardData(text: report));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Diagnostics copied')),
                        );
                      },
                    ),
                  ],
                ),
                ValueListenableBuilder<String>(
                  valueListenable: GlobalAudio.serviceStatus,
                  builder: (_, status, __) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text('Service: $status', style: TextStyle(color: widget.accent)),
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _checkAndroidMediaNotification,
                    icon: const Icon(Icons.notifications_active_outlined),
                    label: const Text('Check Android notification status'),
                    style: TextButton.styleFrom(foregroundColor: widget.accent),
                  ),
                ),
                const Divider(color: Colors.white24),
                Expanded(
                  child: ValueListenableBuilder<List<String>>(
                    valueListenable: GlobalAudio.diagnosticEntries,
                    builder: (_, entries, __) => entries.isEmpty
                        ? const Center(child: Text('No diagnostic events yet', style: TextStyle(color: Colors.white54)))
                        : ListView.builder(
                            itemCount: entries.length,
                            itemBuilder: (_, i) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: SelectableText(entries[i], style: const TextStyle(color: Colors.white70, fontSize: 12)),
                            ),
                          ),
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: GlobalAudio.clearDiagnostics,
                    child: Text('Clear log', style: TextStyle(color: widget.accent)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMediaTab(bool isVid) {
    final sub = isVid ? _videoSubTab : _musicSubTab;
    final subCtrl = isVid ? _vidSubCtrl : _audSubCtrl;
    return Column(
      children: [
        Row(
          children: [
            _subTabBtn(isVid ? 'Video' : 'All Songs', 0, sub, (v) => subCtrl.animateToPage(v, duration: const Duration(milliseconds: 240), curve: Curves.easeOut)),
            _subTabBtn('Playlist', 1, sub, (v) => subCtrl.animateToPage(v, duration: const Duration(milliseconds: 240), curve: Curves.easeOut)),
            _subTabBtn('Folder', 2, sub, (v) => subCtrl.animateToPage(v, duration: const Duration(milliseconds: 240), curve: Curves.easeOut)),
          ],
        ),
        const SizedBox(height: 6),
        Expanded(
          child: PageView(
            controller: subCtrl,
            onPageChanged: (v) => setState(() => isVid ? _videoSubTab = v : _musicSubTab = v),
            children: [
              _buildMediaList(isVid ? _videos : _audios, isVid),
              PlaylistTabView(
                isVid: isVid,
                allItems: isVid ? _videos : _audios,
                favIds: _favIds,
                accent: widget.accent,
                wall: widget.wallpaper,
                op: widget.opacity,
                bl: widget.blur,
                songArts: _songArts,
                onToggleFav: _toggleFav,
              ),
              _buildFolderList(isVid ? _vidFolders : _audFolders, isVid),
            ],
          ),
        ),
      ],
    );
  }

  Widget _subTabBtn(String label, int idx, int curr, Function(int) onTap) {
    final sel = idx == curr;
    return GestureDetector(
      onTap: () => onTap(idx),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          children: [
            Text(
              label,
              style: TextStyle(
                color: sel ? widget.accent : Colors.white70,
                fontWeight: sel ? FontWeight.bold : FontWeight.normal,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 4),
            Container(height: 3, width: 24, color: sel ? widget.accent : Colors.transparent),
          ],
        ),
      ),
    );
  }

  Widget _buildFolderList(List<AssetPathEntity> folders, bool isVid) {
    if (folders.isEmpty) return const Center(child: Text('No folders found', style: TextStyle(color: Colors.white54)));
    return RefreshIndicator(
      color: widget.accent,
      onRefresh: _initScan,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 130),
        itemCount: folders.length,
        itemBuilder: (_, i) {
          final f = folders[i];
          return FutureBuilder<int>(
            future: f.assetCountAsync,
            builder: (_, snap) => ListTile(
              leading: Icon(Icons.folder_rounded, color: widget.accent, size: 42),
              title: Text(f.name, style: const TextStyle(fontWeight: FontWeight.w500)),
              subtitle: Text('${snap.data ?? 0} ${isVid ? 'videos' : 'songs'}', style: const TextStyle(color: Colors.white54, fontSize: 12)),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => FolderItemsScreen(
                    folder: f,
                    isVid: isVid,
                    hiddenIds: _hiddenIds,
                    favIds: _favIds,
                    accent: widget.accent,
                    wall: widget.wallpaper,
                    op: widget.opacity,
                    bl: widget.blur,
                    songArts: _songArts,
                    onToggleFav: _toggleFav,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMediaList(List<AssetEntity> items, bool isVid) {
    if (items.isEmpty) return Center(child: Text(isVid ? 'No videos found' : 'No songs found', style: const TextStyle(color: Colors.white54)));
    if (isVid && _isGrid) {
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 130),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          childAspectRatio: 1.25,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final item = items[i];
          return GestureDetector(
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => SwipeVideoPlayer(
                  videos: items,
                  initialIndex: i,
                  accent: widget.accent,
                  favIds: _favIds,
                  onToggleFav: _toggleFav,
                ),
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AssetThumbWidget(asset: item, width: 320, height: 220),
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      color: Colors.black54,
                      child: Text(
                        item.title ?? 'Video',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    }

    return RefreshIndicator(
      color: widget.accent,
      onRefresh: _initScan,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 130),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final item = items[i];
          final dur = '${(item.duration / 60).floor().toString().padLeft(2, '0')}:${(item.duration % 60).toString().padLeft(2, '0')}';
          final artPath = _songArts[item.id];

          return ValueListenableBuilder<AssetEntity?>(
            valueListenable: GlobalAudio.currentSong,
            builder: (_, playingSong, __) {
              final bool isPlayingThisSong = !isVid && playingSong?.id == item.id;
              return ListTile(
                leading: isVid
                    ? SizedBox(
                        width: 112,
                        height: 64,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: AssetThumbWidget(asset: item, width: 220, height: 130),
                            ),
                            Positioned(
                              bottom: 4,
                              right: 4,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(4)),
                                child: Text(dur, style: const TextStyle(fontSize: 10, color: Colors.white)),
                              ),
                            ),
                          ],
                        ),
                      )
                    : Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: widget.accent.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(10),
                          image: artPath != null && File(artPath).existsSync()
                              ? DecorationImage(image: FileImage(File(artPath)), fit: BoxFit.cover)
                              : null,
                        ),
                        child: artPath == null ? Icon(Icons.music_note, color: widget.accent) : null,
                      ),
                title: Text(
                  item.title ?? 'Unknown',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: isPlayingThisSong ? FontWeight.bold : FontWeight.w500,
                    color: isPlayingThisSong ? widget.accent : Colors.white,
                  ),
                ),
                subtitle: Text(
                  isVid ? '${item.width}x${item.height}' : dur,
                  style: TextStyle(fontSize: 11, color: isPlayingThisSong ? widget.accent.withValues(alpha: 0.85) : Colors.white54),
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.more_vert, size: 18, color: Colors.white54),
                  onPressed: () {
                    showModalBottomSheet(
                      context: context,
                      backgroundColor: Colors.black,
                      builder: (ctx) => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!isVid)
                            ListTile(
                              leading: Icon(Icons.image, color: widget.accent),
                              title: const Text('Set Cover Image'),
                              onTap: () {
                                Navigator.pop(ctx);
                                _setSongCover(item.id);
                              },
                            ),
                          if (!isVid && _songArts.containsKey(item.id))
                            ListTile(
                              leading: const Icon(Icons.hide_image_outlined, color: Colors.redAccent),
                              title: const Text('Remove Cover Image'),
                              onTap: () async {
                                Navigator.pop(ctx);
                                final p = await SharedPreferences.getInstance();
                                final keys = (p.getStringList('art_keys') ?? []).toSet()..remove(item.id);
                                await p.setStringList('art_keys', keys.toList());
                                await p.remove('art_${item.id}');
                                setState(() => _songArts.remove(item.id));
                              },
                            ),
                          
                          ListTile(
                                                        leading: Icon(_favIds.contains(item.id) ? Icons.star : Icons.star_border, color: widget.accent),
                            title: Text(_favIds.contains(item.id) ? 'Remove from Favorites' : 'Add to Favorites'),
                            onTap: () {
                              _toggleFav(item.id);
                              Navigator.pop(ctx);
                            },
                          ),
                          ListTile(
                            leading: Icon(Icons.playlist_add, color: widget.accent),
                            title: const Text('Add to Playlist'),
                            onTap: () async {
                              Navigator.pop(ctx);
                              final p = await SharedPreferences.getInstance();
                              final pls = (p.getStringList(isVid ? 'vid_playlists' : 'aud_playlists') ?? ['Favorites'])
                                  .where((n) => n != 'Favorites')
                                  .toList();
                              if (pls.isEmpty) {
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Create a playlist first in Playlist tab')));
                                }
                                return;
                              }
                              if (!mounted) return;
                              showModalBottomSheet(
                                context: context,
                                backgroundColor: Colors.black,
                                builder: (pCtx) => ListView.builder(
                                  shrinkWrap: true,
                                  itemCount: pls.length,
                                  itemBuilder: (_, idx) => ListTile(
                                    leading: Icon(Icons.playlist_play, color: widget.accent),
                                    title: Text(pls[idx]),
                                    onTap: () async {
                                      final key = '${isVid ? 'vpl_' : 'apl_'}${pls[idx]}';
                                      final ids = p.getStringList(key) ?? [];
                                      if (!ids.contains(item.id)) {
                                        ids.add(item.id);
                                        await p.setStringList(key, ids);
                                      }
                                      if (pCtx.mounted) Navigator.pop(pCtx);
                                      if (mounted) {
                                        setState(() {});
                                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Added to ${pls[idx]}'), backgroundColor: widget.accent));
                                      }
                                    },
                                  ),
                                ),
                              );
                            },
                          ),
                          ListTile(
                            leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
                            title: const Text('Move to Recycle Bin'),
                            onTap: () {
                              Navigator.pop(ctx);
                              _moveToRecycleBin(item, isVid);
                            },
                          ),
                        ],
                      ),
                    );
                  },
                ),
                onTap: () async {
                  if (isVid) {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SwipeVideoPlayer(
                          videos: items,
                          initialIndex: i,
                          accent: widget.accent,
                          favIds: _favIds,
                          onToggleFav: _toggleFav,
                        ),
                      ),
                    );
                  } else {
                    await GlobalAudio.playList(items, i);
                    if (mounted) {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => VinylAudioPlayer(
                            accent: widget.accent,
                            wall: widget.wallpaper,
                            opacity: widget.opacity,
                            blur: widget.blur,
                            favIds: _favIds,
                            songArts: _songArts,
                            onToggleFav: _toggleFav,
                          ),
                        ),
                      );
                    }
                  }
                },
              );
            },
          );
        },
      ),
    );
  }         
    Widget _buildFloatingNavBar() {
    return Container(
      margin: const EdgeInsets.fromLTRB(26, 4, 26, 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF1E221D).withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(36),
        border: Border.all(color: Colors.white12),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 12, offset: Offset(0, 4))],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _navPillItem(0, Icons.play_arrow_rounded, 'VIDEO'),
          _navPillItem(1, Icons.music_note_rounded, 'MUSIC'),
          _navPillItem(2, Icons.settings_rounded, 'ME'),
        ],
      ),
    );
  }

  Widget _navPillItem(int idx, IconData icon, String label) {
    final sel = _navIndex == idx;
    return GestureDetector(
      onTap: () => _mainPageCtrl.animateToPage(idx, duration: const Duration(milliseconds: 260), curve: Curves.easeOut),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: EdgeInsets.symmetric(horizontal: sel ? 22 : 16, vertical: 10),
        decoration: BoxDecoration(
          color: sel ? widget.accent.withValues(alpha: 0.22) : Colors.transparent,
          borderRadius: BorderRadius.circular(28),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: sel ? widget.accent : Colors.white70, size: 22),
            if (sel) ...[
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(color: widget.accent, fontWeight: FontWeight.bold, fontSize: 13, letterSpacing: 0.6),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMiniAudioBar() {
    return ValueListenableBuilder<String?>(
      valueListenable: GlobalAudio.currentTitle,
      builder: (_, title, __) {
        if (title == null) return const SizedBox.shrink();
        return GestureDetector(
          onTap: () {
            if (GlobalAudio.isPrivateTrack.value) return;
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => VinylAudioPlayer(
                  accent: widget.accent,
                  wall: widget.wallpaper,
                  opacity: widget.opacity,
                  blur: widget.blur,
                  favIds: _favIds,
                  songArts: _songArts,
                  onToggleFav: _toggleFav,
                ),
              ),
            );
          },
          child: Container(
            height: 58,
            margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF1A1E19).withValues(alpha: 0.95),
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: widget.accent.withValues(alpha: 0.45)),
            ),
            child: Row(
              children: [
                _MiniPlayingBars(color: widget.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: widget.accent),
                  ),
                ),
                StreamBuilder<ja.PlayerState>(
                  stream: GlobalAudio.player.playerStateStream,
                  builder: (_, snap) {
                    final playing = snap.data?.playing ?? false;
                    return IconButton(
                      icon: Icon(playing ? Icons.pause_circle : Icons.play_circle, color: widget.accent, size: 32),
                      onPressed: () => playing ? GlobalAudio.player.pause() : GlobalAudio.player.play(),
                    );
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.skip_next, color: Colors.white, size: 26),
                  onPressed: GlobalAudio.isPrivateTrack.value ? null : GlobalAudio.next,
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white70, size: 22),
                  tooltip: 'Stop & Close',
                  onPressed: GlobalAudio.stopAndClose,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
        }
        class _MiniPlayingBars extends StatefulWidget {
  final Color color;
  const _MiniPlayingBars({required this.color});
  @override
  State<_MiniPlayingBars> createState() => _MiniPlayingBarsState();
}

class _MiniPlayingBarsState extends State<_MiniPlayingBars> with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 550))..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<ja.PlayerState>(
      stream: GlobalAudio.player.playerStateStream,
      builder: (_, snap) {
        final playing = snap.data?.playing ?? GlobalAudio.player.playing;
        return AnimatedBuilder(
          animation: _ctrl,
          builder: (_, __) {
            final t = playing ? _ctrl.value : 0.15;
            final h1 = 5.0 + 13.0 * sin(t * pi).abs();
            final h2 = 5.0 + 15.0 * cos(t * pi * 0.85).abs();
            final h3 = 5.0 + 12.0 * sin(t * pi + 1.1).abs();
            final h4 = 5.0 + 14.0 * cos(t * pi + 0.6).abs();
            return SizedBox(
              width: 22,
              height: 22,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [h1, h2, h3, h4]
                    .map((h) => Container(
                          width: 3,
                          height: h,
                          decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(2)),
                        ))
                    .toList(),
              ),
            );
          },
        );
      },
    );
  }
}

class AssetThumbWidget extends StatefulWidget {
  final AssetEntity asset;
  final int width;
  final int height;

  const AssetThumbWidget({
    super.key,
    required this.asset,
    required this.width,
    required this.height,
  });

  @override
  State<AssetThumbWidget> createState() => _AssetThumbWidgetState();
}

class _AssetThumbWidgetState extends State<AssetThumbWidget> {
  static final Map<String, Uint8List?> _cache = {};
  static Future<void> _thumbnailQueue = Future<void>.value();
  Uint8List? _bytes;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _loadThumbnail();
  }

  Future<void> _loadThumbnail() async {
    final key = '${widget.asset.id}_${widget.width}x${widget.height}_mediastore';
    if (_cache.containsKey(key)) {
      if (mounted) {
        setState(() {
          _bytes = _cache[key];
          _finished = true;
        });
      }
      return;
    }

    // Keep thumbnail extraction serialized and use Android MediaStore.
    // The optional video_thumbnail plugin was removed because its Android
    // Gradle script is incompatible with this project's current Gradle setup.
    final completer = Completer<Uint8List?>();
    _thumbnailQueue = _thumbnailQueue.then((_) async {
      Uint8List? data;
      try {
        data = await widget.asset.thumbnailDataWithSize(
          ThumbnailSize(widget.width, widget.height),
        );
      } catch (_) {
        data = null;
      }

      _cache[key] = data;
      if (_cache.length > 160) _cache.remove(_cache.keys.first);
      completer.complete(data);
    });

    final data = await completer.future;
    if (!mounted) return;
    setState(() {
      _bytes = data;
      _finished = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes != null) {
      return RepaintBoundary(
        child: Image.memory(
          _bytes!,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          cacheWidth: widget.width,
          cacheHeight: widget.height,
          filterQuality: FilterQuality.low,
        ),
      );
    }
    return RepaintBoundary(
      child: Container(
        color: Colors.white10,
        alignment: Alignment.center,
        child: Icon(
          _finished ? Icons.video_file : Icons.hourglass_empty,
          color: Colors.white30,
        ),
      ),
    );
  }
}

class FolderItemsScreen extends StatefulWidget {
  final AssetPathEntity folder;
  final bool isVid;
  final Set<String> hiddenIds;
  final Set<String> favIds;
  final Color accent;
  final String? wall;
  final double op;
  final double bl;
  final Map<String, String> songArts;
  final Function(String) onToggleFav;

  const FolderItemsScreen({
    super.key,
    required this.folder,
    required this.isVid,
    required this.hiddenIds,
    required this.favIds,
    required this.accent,
    required this.wall,
    required this.op,
    required this.bl,
    required this.songArts,
    required this.onToggleFav,
  });

  @override
  State<FolderItemsScreen> createState() => _FolderItemsScreenState();
}

class _FolderItemsScreenState extends State<FolderItemsScreen> {
  List<AssetEntity> _list = [];
  int _sortBy = 1;
  bool _sortAsc = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await widget.folder.assetCountAsync;
    if (c > 0) {
      final raw = await widget.folder.getAssetListRange(start: 0, end: c);
      setState(() => _list = raw.where((e) => !widget.hiddenIds.contains(e.id)).toList());
      _applySort();
    }
  }

  int _naturalCompare(String a, String b) {
    final reg = RegExp(r'(\d+|\D+)');
    final ma = reg.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
    final mb = reg.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
    final len = min(ma.length, mb.length);
    for (int i = 0; i < len; i++) {
      final na = int.tryParse(ma[i]);
      final nb = int.tryParse(mb[i]);
      if (na != null && nb != null) {
        if (na != nb) return na.compareTo(nb);
      } else {
        final cmp = ma[i].compareTo(mb[i]);
        if (cmp != 0) return cmp;
      }
    }
    return ma.length.compareTo(mb.length);
  }

  void _applySort() {
    int cmp(AssetEntity a, AssetEntity b) {
      int res = 0;
      if (_sortBy == 0) {
        res = b.createDateTime.compareTo(a.createDateTime);
      } else if (_sortBy == 1) {
        res = _naturalCompare(a.title ?? '', b.title ?? '');
      } else if (_sortBy == 2) {
        res = a.duration.compareTo(b.duration);
      } else {
        res = (a.size.width * a.size.height).compareTo(b.size.width * b.size.height);
      }
      return _sortAsc ? res : -res;
    }

    setState(() => _list.sort(cmp));
  }

  void _openFolderSort() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.black,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (_, setSt) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Sort by', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: widget.accent)),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _sIcon(Icons.calendar_today, 'Date', 0, setSt),
                  _sIcon(Icons.sort_by_alpha, 'Name', 1, setSt),
                  _sIcon(Icons.timer, 'Length', 2, setSt),
                  _sIcon(Icons.sd_storage, 'Size', 3, setSt),
                ],
              ),
              const Divider(height: 24, color: Colors.white24),
              if (_sortBy == 0) ...[
                _sTile('Newest', true, () {
                  setState(() => _sortAsc = true);
                  _applySort();
                  Navigator.pop(ctx);
                }),
                _sTile('Oldest', false, () {
                  setState(() => _sortAsc = false);
                  _applySort();
                  Navigator.pop(ctx);
                }),
              ] else ...[
                _sTile('Ascending', true, () {
                  setState(() => _sortAsc = true);
                  _applySort();
                  Navigator.pop(ctx);
                }),
                _sTile('Descending', false, () {
                  setState(() => _sortAsc = false);
                  _applySort();
                  Navigator.pop(ctx);
                }),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _sIcon(IconData icon, String label, int idx, StateSetter setSt) {
    final sel = _sortBy == idx;
    return GestureDetector(
      onTap: () => setSt(() => _sortBy = idx),
      child: Column(
        children: [
          CircleAvatar(
            backgroundColor: sel ? widget.accent : Colors.white12,
            child: Icon(icon, color: sel ? Colors.black : Colors.white),
          ),
          const SizedBox(height: 6),
          Text(label, style: TextStyle(color: sel ? widget.accent : Colors.white70, fontSize: 12)),
        ],
      ),
    );
  }

  Widget _sTile(String label, bool asc, VoidCallback onTap) {
    final sel = _sortAsc == asc;
    return ListTile(
      title: Text(label, style: TextStyle(color: sel ? widget.accent : Colors.white)),
      trailing: sel ? Icon(Icons.check, color: widget.accent) : null,
      onTap: onTap,
    );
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
            title: Text(widget.folder.name),
            actions: [
              IconButton(icon: const Icon(Icons.refresh_rounded, color: Colors.white), onPressed: _load),
              IconButton(icon: const Icon(Icons.swap_vert, color: Colors.white), onPressed: _openFolderSort),
            ],
          ),
          body: RefreshIndicator(
            color: widget.accent,
            onRefresh: _load,
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(0, 8, 0, 100),
              itemCount: _list.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                final item = _list[i];
                final artPath = widget.songArts[item.id];
                return ValueListenableBuilder<AssetEntity?>(
                  valueListenable: GlobalAudio.currentSong,
                  builder: (_, playingSong, __) {
                    final bool isPlayingThisSong = !widget.isVid && playingSong?.id == item.id;
                    return ListTile(
                      leading: widget.isVid
                          ? SizedBox(
                              width: 100,
                              height: 58,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: AssetThumbWidget(asset: item, width: 200, height: 120),
                              ),
                            )
                          : Container(
                                                          width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: widget.accent.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(8),
                                image: artPath != null && File(artPath).existsSync()
                                    ? DecorationImage(image: FileImage(File(artPath)), fit: BoxFit.cover)
                                    : null,
                              ),
                              child: artPath == null ? Icon(Icons.music_note, color: widget.accent) : null,
                            ),
                      title: Text(
                        item.title ?? 'File',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isPlayingThisSong ? widget.accent : Colors.white,
                          fontWeight: isPlayingThisSong ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                      onTap: () {
                        if (widget.isVid) {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => SwipeVideoPlayer(
                                videos: _list,
                                initialIndex: i,
                                accent: widget.accent,
                                favIds: widget.favIds,
                                onToggleFav: widget.onToggleFav,
                              ),
                            ),
                          );
                        } else {
                          GlobalAudio.playList(_list, i);
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => VinylAudioPlayer(
                                accent: widget.accent,
                                wall: widget.wall,
                                opacity: widget.op,
                                blur: widget.bl,
                                favIds: widget.favIds,
                                songArts: widget.songArts,
                                onToggleFav: widget.onToggleFav,
                              ),
                            ),
                          );
                        }
                      },
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class PlaylistTabView extends StatefulWidget {
  final bool isVid;
  final List<AssetEntity> allItems;
  final Set<String> favIds;
  final Color accent;
  final String? wall;
  final double op;
  final double bl;
  final Map<String, String> songArts;
  final Function(String) onToggleFav;

  const PlaylistTabView({
    super.key,
    required this.isVid,
    required this.allItems,
    required this.favIds,
    required this.accent,
    required this.wall,
    required this.op,
    required this.bl,
    required this.songArts,
    required this.onToggleFav,
  });

  @override
  State<PlaylistTabView> createState() => _PlaylistTabViewState();
}

class _PlaylistTabViewState extends State<PlaylistTabView> {
  List<String> _names = ['Favorites'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    setState(() => _names = p.getStringList(widget.isVid ? 'vid_playlists' : 'aud_playlists') ?? ['Favorites']);
  }

  Future<void> _createPlaylist() async {
    final c = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.black,
        title: const Text('New Playlist'),
        content: TextField(controller: c, decoration: const InputDecoration(hintText: 'Playlist name')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () async {
              final n = c.text.trim();
              if (n.isNotEmpty && !_names.contains(n)) {
                _names.add(n);
                final p = await SharedPreferences.getInstance();
                await p.setStringList(widget.isVid ? 'vid_playlists' : 'aud_playlists', _names);
                setState(() {});
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text('Create', style: TextStyle(color: widget.accent)),
          ),
        ],
      ),
    );
  }

  Future<void> _deletePlaylist(String name) async {
    if (name == 'Favorites') return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.black,
        title: const Text('Delete playlist?'),
        content: Text('Delete "$name"? Media files will not be deleted.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text('Delete', style: TextStyle(color: widget.accent))),
        ],
      ),
    );
    if (confirmed != true) return;
    final p = await SharedPreferences.getInstance();
    final key = widget.isVid ? 'vid_playlists' : 'aud_playlists';
    _names.remove(name);
    await p.setStringList(key, _names);
    await p.remove('${widget.isVid ? 'vpl_' : 'apl_'}$name');
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 130),
      children: [
        ListTile(
          leading: CircleAvatar(backgroundColor: widget.accent, child: const Icon(Icons.add, color: Colors.black)),
          title: const Text('Create new playlist', style: TextStyle(fontWeight: FontWeight.bold)),
          onTap: _createPlaylist,
        ),
        ..._names.map((name) {
          final isFav = name == 'Favorites';
          final count = isFav ? widget.allItems.where((e) => widget.favIds.contains(e.id)).length : 0;
          return ListTile(
            leading: Icon(isFav ? Icons.favorite : Icons.playlist_play, color: widget.accent, size: 32),
            title: Text(name),
            subtitle: Text(isFav ? '$count items' : 'Tap to open', style: const TextStyle(color: Colors.white54, fontSize: 12)),
            trailing: isFav ? null : PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert, color: Colors.white70),
              onSelected: (v) { if (v == 'delete') _deletePlaylist(name); },
              itemBuilder: (_) => const [PopupMenuItem(value: 'delete', child: Text('Delete playlist'))],
            ),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => PlaylistDetailScreen(
                  name: name,
                  isVid: widget.isVid,
                  allItems: widget.allItems,
                  favIds: widget.favIds,
                  accent: widget.accent,
                  wall: widget.wall,
                  op: widget.op,
                  bl: widget.bl,
                  songArts: widget.songArts,
                  onToggleFav: widget.onToggleFav,
                ),
              ),
            ).then((_) => setState(() {})),
          );
        }),
      ],
    );
  }
}
        class PlaylistDetailScreen extends StatefulWidget {
  final String name;
  final bool isVid;
  final List<AssetEntity> allItems;
  final Set<String> favIds;
  final Color accent;
  final String? wall;
  final double op;
  final double bl;
  final Map<String, String> songArts;
  final Function(String) onToggleFav;

  const PlaylistDetailScreen({
    super.key,
    required this.name,
    required this.isVid,
    required this.allItems,
    required this.favIds,
    required this.accent,
    required this.wall,
    required this.op,
    required this.bl,
    required this.songArts,
    required this.onToggleFav,
  });

  @override
  State<PlaylistDetailScreen> createState() => _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends State<PlaylistDetailScreen> {
  List<String> _ids = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    setState(() => _ids = p.getStringList('${widget.isVid ? 'vpl_' : 'apl_'}${widget.name}') ?? []);
  }

  Future<void> _addItems() async {
    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.black,
      builder: (ctx) => StatefulBuilder(
        builder: (_, setSt) => ListView.builder(
          itemCount: widget.allItems.length,
          itemBuilder: (_, i) {
            final item = widget.allItems[i];
            final sel = _ids.contains(item.id);
            return CheckboxListTile(
              activeColor: widget.accent,
              value: sel,
              title: Text(item.title ?? 'Item', maxLines: 1, overflow: TextOverflow.ellipsis),
              onChanged: (v) async {
                setSt(() => v == true ? _ids.add(item.id) : _ids.remove(item.id));
                final p = await SharedPreferences.getInstance();
                await p.setStringList('${widget.isVid ? 'vpl_' : 'apl_'}${widget.name}', _ids);
                setState(() {});
              },
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.name == 'Favorites'
        ? widget.allItems.where((e) => widget.favIds.contains(e.id)).toList()
        : widget.allItems.where((e) => _ids.contains(e.id)).toList();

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
            title: Text(widget.name),
            actions: [
              if (widget.name != 'Favorites')
                IconButton(icon: Icon(Icons.add, color: widget.accent), onPressed: _addItems),
            ],
          ),
          body: ListView.builder(
            itemCount: items.length,
            itemBuilder: (_, i) => ListTile(
              leading: Icon(widget.isVid ? Icons.video_file : Icons.music_note, color: widget.accent),
              title: Text(items[i].title ?? 'Item', maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () {
                if (widget.isVid) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SwipeVideoPlayer(
                        videos: items,
                        initialIndex: i,
                        accent: widget.accent,
                        favIds: widget.favIds,
                        onToggleFav: widget.onToggleFav,
                      ),
                    ),
                  );
                } else {
                  GlobalAudio.playList(items, i);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => VinylAudioPlayer(
                        accent: widget.accent,
                        wall: widget.wall,
                        opacity: widget.op,
                        blur: widget.bl,
                        favIds: widget.favIds,
                        songArts: widget.songArts,
                        onToggleFav: widget.onToggleFav,
                      ),
                    ),
                  );
                }
              },
            ),
          ),
        ),
      ),
    );
  }
}

class MediaSearchDelegate extends SearchDelegate {
  final List<AssetEntity> items;
  final bool isVid;
  final Color accent;
  final String? wall;
  final double op;
  final double bl;
  final Set<String> favIds;
  final Map<String, String> songArts;
  final Function(String) onToggleFav;

  MediaSearchDelegate({
    required this.items,
    required this.isVid,
    required this.accent,
    required this.wall,
    required this.op,
    required this.bl,
    required this.favIds,
    required this.songArts,
    required this.onToggleFav,
  });

  @override
  ThemeData appBarTheme(BuildContext context) => ThemeData.dark().copyWith(scaffoldBackgroundColor: Colors.black);

  @override
  List<Widget>? buildActions(BuildContext context) => [IconButton(icon: const Icon(Icons.clear), onPressed: () => query = '')];

  @override
  Widget? buildLeading(BuildContext context) => IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => close(context, null));

  @override
  Widget buildResults(BuildContext context) => _list(context);

  @override
  Widget buildSuggestions(BuildContext context) => _list(context);

  Widget _list(BuildContext context) {
    final res = items.where((e) => (e.title ?? '').toLowerCase().contains(query.toLowerCase())).toList();
    return ListView.builder(
      itemCount: res.length,
      itemBuilder: (_, i) => ListTile(
        leading: Icon(isVid ? Icons.video_file : Icons.music_note, color: accent),
        title: Text(res[i].title ?? 'Unknown'),
        onTap: () {
          close(context, null);
          if (isVid) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => SwipeVideoPlayer(
                  videos: res,
                  initialIndex: i,
                  accent: accent,
                  favIds: favIds,
                  onToggleFav: onToggleFav,
                ),
              ),
            );
          } else {
            GlobalAudio.playList(res, i);
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => VinylAudioPlayer(
                  accent: accent,
                  wall: wall,
                  opacity: op,
                  blur: bl,
                  favIds: favIds,
                  songArts: songArts,
                  onToggleFav: onToggleFav,
                ),
              ),
            );
          }
        },
      ),
    );
  }
}
        


