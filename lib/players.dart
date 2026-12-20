import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:audio_service/audio_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:volume_controller/volume_controller.dart';

class PlayitEqualizerController {
  static const MethodChannel _fxChannel = MethodChannel('com.playit.pro/audio_fx');
  // Keep the native Android effects attached to the active audio session.
  // Recreating them on every slider movement can cause audible clicks/buzzing.
  static int _activeSessionId = 0;
  // Keep the last native-channel error visible to the app's diagnostics instead
  // of silently making every Android audio effect appear to work.
  static String? lastNativeError;
  static Set<String> unavailableNativeEffects = <String>{};

  static bool enabled = false;
  static String preset = 'Normal';
  static List<double> bands = [0.0, 0.0, 0.0, 0.0, 0.0]; // -12.0 to +12.0 dB
  static int reverbIndex = 0; // 0: None, 1..6: Presets
  static double bassBoost = 0.0; // 0.0 to 1.0
  static double virtualizer = 0.0; // 0.0 to 1.0

  static const List<String> bandLabels = ['60Hz', '230Hz', '910Hz', '3600Hz', '14000Hz'];
  static const List<String> reverbNames = [
    'None',
    'Small Room',
    'Medium Room',
    'Large Room',
    'Medium Hall',
    'Large Hall',
    'Plate',
  ];

  static const Map<String, List<double>> presets = {
    'Normal': [0.0, 0.0, 0.0, 0.0, 0.0],
    'Classical': [4.0, 3.0, -1.5, 3.5, 4.0],
    'Dance': [5.0, 3.5, 1.0, 3.5, 2.0],
    'Flat': [0.0, 0.0, 0.0, 0.0, 0.0],
    'Folk': [3.0, 2.0, 0.0, 2.0, -1.0],
    'Heavy Metal': [4.5, 1.5, 3.5, 4.0, 1.5],
    'Hip Hop': [5.5, 3.5, 0.5, 2.5, 3.0],
    'Jazz': [3.5, 2.0, -1.5, 2.5, 4.0],
    'Pop': [-1.0, 2.5, 4.5, 3.0, -1.0],
    'Rock': [4.5, 2.5, -1.0, 2.5, 4.0],
  };

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    enabled = p.getBool('eq_enabled') ?? false;
    preset = p.getString('eq_preset') ?? 'Normal';
    reverbIndex = (p.getInt('eq_reverb') ?? 0).clamp(0, reverbNames.length - 1).toInt();
    bassBoost = (p.getDouble('eq_bass') ?? 0.0).clamp(0.0, 1.0).toDouble();
    virtualizer = (p.getDouble('eq_virt') ?? 0.0).clamp(0.0, 1.0).toDouble();
    final raw = p.getStringList('eq_bands');
    if (raw != null && raw.length == 5) {
      bands = raw.map((e) => (double.tryParse(e) ?? 0.0).clamp(-12.0, 12.0).toDouble()).toList();
    }
  }

    static Future<void> saveAndApply({int? audioSessionId}) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('eq_enabled', enabled);
    await p.setString('eq_preset', preset);
    await p.setInt('eq_reverb', reverbIndex);
    await p.setDouble('eq_bass', bassBoost);
    await p.setDouble('eq_virt', virtualizer);
    await p.setStringList('eq_bands', bands.map((e) => e.toStringAsFixed(2)).toList());
    await syncToNative(sessionId: audioSessionId);
    
    GlobalAudio.eqEnabled = enabled;
    GlobalAudio.eqBands = List<double>.from(bands);
  } 

  static Future<void> selectPreset(String name, {int? audioSessionId}) async {

    final vals = presets[name];
    if (vals != null) {
      bands = List<double>.from(vals);
    }
    preset = name;
    await saveAndApply(audioSessionId: audioSessionId);
  }
  // Release Android AudioEffect objects after the OFF transition. This avoids
  // leaving a disabled effect attached to the audio session and allows a clean
  // reinitialization the next time the Equalizer is switched ON.
  static Future<void> releaseNativeEffects() async {
    try {
      await _fxChannel.invokeMethod('release');
      _activeSessionId = 0;
    } on PlatformException catch (e) {
      lastNativeError = '${e.code}: ${e.message ?? 'Could not release Android audio effects'}';
    } catch (e) {
      lastNativeError = e.toString();
    }
  }

  static Future<void> syncToNative({int? sessionId}) async {
    try {
      final targetSessionId = sessionId ?? 0;
      // Android AudioEffect instances must be attached to the active just_audio
      // session. Recreate them only when that session changes.
      if (targetSessionId > 0 && targetSessionId != _activeSessionId) {
        await _fxChannel.invokeMethod('init', {'sessionId': targetSessionId});
        _activeSessionId = targetSessionId;
        final status = await _fxChannel.invokeMapMethod<String, bool>('getAudioFxStatus');
        if (status != null) {
          unavailableNativeEffects = status.entries
              .where((entry) => entry.value != true)
              .map((entry) => entry.key)
              .toSet();
        }
      }
      if (targetSessionId <= 0) {
        lastNativeError = 'Waiting for Android audio session';
        return;
      }
      await _fxChannel.invokeMethod('setBands', {'bands': bands});
      await _fxChannel.invokeMethod('setBassBoost', {'strength': bassBoost});
      // Virtualizer is optional and device-dependent. Its failure must not stop
      // Equalizer, BassBoost, or Reverb from being synchronized.
      try {
        await _fxChannel.invokeMethod('setVirtualizer', {'strength': virtualizer});
        unavailableNativeEffects.remove('virtualizer');
      } on PlatformException {
        unavailableNativeEffects.add('virtualizer');
      }
      await _fxChannel.invokeMethod('setReverb', {'preset': reverbIndex});
      await _fxChannel.invokeMethod('setEnabled', {'enabled': enabled});
      lastNativeError = unavailableNativeEffects.isEmpty
          ? null
          : 'Not supported by Android: ${unavailableNativeEffects.join(', ')}';
    } on PlatformException catch (e) {
      lastNativeError = '${e.code}: ${e.message ?? 'Android audio effect error'}';
    } catch (e) {
      lastNativeError = e.toString();
    }
  }
  

  static void showSheet(BuildContext context, Color accent, {int? audioSessionId}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF181B15),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setModal) {
          final presetKeys = ['Custom', ...presets.keys];
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.chevron_left_rounded, color: Colors.white),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                      const Text(
                        'Equalizer',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                      const Spacer(),
                      Text(
                        enabled ? 'ON' : 'OFF',
                        style: TextStyle(
                          color: enabled ? accent : Colors.white54,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Switch(
                        value: enabled,
                        activeColor: accent,
                        onChanged: (v) async {
                          // Disabling Android AudioEffect objects while audio is
                          // flowing can create a brief electrical-sounding buzz.
                          // Pause first, switch the effects off, then resume only
                          // if this track was playing before the toggle.
                          final resumeAfterDisable = !v && GlobalAudio.player.playing;
                          if (resumeAfterDisable) {
                            await GlobalAudio.player.pause();
                            await Future.delayed(const Duration(milliseconds: 80));
                          }
                          setModal(() => enabled = v);
                          await saveAndApply(audioSessionId: audioSessionId);
                          if (!v) {
                            await releaseNativeEffects();
                          }
                          if (resumeAfterDisable) {
                            await GlobalAudio.player.play();
                          }
                        },
                      ),
                    ],
                  ),
                  if (lastNativeError != null) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        lastNativeError!,
                        style: const TextStyle(color: Colors.orangeAccent, fontSize: 11),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 38,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: presetKeys.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, i) {
                        final pName = presetKeys[i];
                        final selected = preset == pName;
                        return ChoiceChip(
                          label: Text(pName),
                          selected: selected,
                          selectedColor: accent,
                          backgroundColor: Colors.white10,
                          labelStyle: TextStyle(
                            color: selected ? Colors.black : Colors.white,
                            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                          ),
                          onSelected: (_) async {
                            if (pName == 'Custom') {
                              setModal(() => preset = 'Custom');
                              await saveAndApply(audioSessionId: audioSessionId);
                            } else {
                              await selectPreset(pName, audioSessionId: audioSessionId);
                              setModal(() {});
                            }
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: List.generate(5, (i) {
                      return Column(
                        children: [
                          SizedBox(
                            height: 155,
                            child: RotatedBox(
                              quarterTurns: -1,
                              child: SliderTheme(
                                data: SliderTheme.of(ctx).copyWith(
                                  trackHeight: 3,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                                ),
                                child: Slider(
                                  min: -12.0,
                                  max: 12.0,
                                  value: bands[i].clamp(-12.0, 12.0),
                                  activeColor: enabled ? accent : Colors.white38,
                                  inactiveColor: Colors.white24,
                                  onChanged: (v) async {
                                    setModal(() {
                                      bands[i] = v;
                                      preset = 'Custom';
                                    });
                                    await saveAndApply(audioSessionId: audioSessionId);
                                  },
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            bandLabels[i],
                            style: const TextStyle(fontSize: 11, color: Colors.white70),
                          ),
                        ],
                      );
                    }),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Reverb', style: TextStyle(color: Colors.white70, fontSize: 14)),
                      DropdownButton<int>(
                        value: reverbIndex,
                        dropdownColor: const Color(0xFF22271E),
                        underline: const SizedBox.shrink(),
                        items: List.generate(
                          reverbNames.length,
                          (i) => DropdownMenuItem(
                            value: i,
                            child: Text(
                              reverbNames[i],
                              style: TextStyle(color: i == 0 ? Colors.white70 : accent),
                            ),
                          ),
                        ),
                        onChanged: (val) async {
                          if (val == null) return;
                          setModal(() => reverbIndex = val);
                          await saveAndApply(audioSessionId: audioSessionId);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'BassBooster (${(bassBoost * 100).round()}%)',
                              style: const TextStyle(fontSize: 12, color: Colors.white70),
                            ),
                            Slider(
                              min: 0.0,
                              max: 1.0,
                              value: bassBoost,
                              activeColor: accent,
                              inactiveColor: Colors.white24,
                              onChanged: (v) async {
                                setModal(() => bassBoost = v);
                                await saveAndApply(audioSessionId: audioSessionId);
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Virtualizer (${(virtualizer * 100).round()}%)',
                              style: const TextStyle(fontSize: 12, color: Colors.white70),
                            ),
                            Slider(
                              min: 0.0,
                              max: 1.0,
                              value: virtualizer,
                              activeColor: accent,
                              inactiveColor: Colors.white24,
                              onChanged: (v) async {
                                setModal(() => virtualizer = v);
                                await saveAndApply(audioSessionId: audioSessionId);
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}


// Video Equalizer is intentionally separate from the Android music Equalizer.
// It applies MPV/FFmpeg audio filters only to the current video Player.
class PlayitVideoEqualizerController {
  static bool enabled = false;
  static String preset = 'Normal';
  static List<double> bands = [0, 0, 0, 0, 0];
  static double bassBoost = 0;
  static double virtualizer = 0;
  static int reverbIndex = 0;
  static String? lastApplyError;
  static const List<String> reverbNames = ['None', 'Small Room', 'Medium Room', 'Large Room', 'Medium Hall', 'Large Hall', 'Plate'];
  static const List<int> frequencies = [60, 230, 910, 3600, 14000];
  static const List<String> labels = ['60Hz', '230Hz', '910Hz', '3.6kHz', '14kHz'];

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    enabled = p.getBool('video_eq_enabled') ?? false;
    preset = p.getString('video_eq_preset') ?? 'Normal';
    bassBoost = (p.getDouble('video_eq_bass') ?? 0).clamp(0.0, 1.0).toDouble();
    virtualizer = (p.getDouble('video_eq_virtualizer') ?? 0).clamp(0.0, 1.0).toDouble();
    reverbIndex = (p.getInt('video_eq_reverb') ?? 0).clamp(0, reverbNames.length - 1).toInt();
    final raw = p.getStringList('video_eq_bands');
    if (raw != null && raw.length == 5) {
      bands = raw.map((v) => (double.tryParse(v) ?? 0).clamp(-12.0, 12.0).toDouble()).toList();
    }
  }

  static Future<void> save(Player player) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('video_eq_enabled', enabled);
    await p.setString('video_eq_preset', preset);
    await p.setDouble('video_eq_bass', bassBoost);
    await p.setDouble('video_eq_virtualizer', virtualizer);
    await p.setInt('video_eq_reverb', reverbIndex);
    await p.setStringList('video_eq_bands', bands.map((v) => v.toStringAsFixed(2)).toList());
    await apply(player);
  }

  static Future<void> apply(Player player) async {
    if (player.platform is! NativePlayer) return;
    final nativePlayer = player.platform as NativePlayer;
    if (!enabled) {
      await nativePlayer.setProperty('af', '');
      return;
    }

    final filters = <String>[];
    for (var i = 0; i < bands.length; i++) {
      final gain = bands[i].clamp(-12.0, 12.0).toDouble();
      if (gain.abs() >= 0.05) {
        filters.add('equalizer=f=${frequencies[i]}:width_type=o:width=1:g=${gain.toStringAsFixed(2)}');
      }
    }
    if (bassBoost > 0.001) {
      filters.add('bass=f=80:width_type=o:width=1:g=${(bassBoost * 12).toStringAsFixed(2)}');
    }
    if (virtualizer > 0.001) {
      filters.add('extrastereo=m=${(1.0 + virtualizer).toStringAsFixed(2)}');
    }
    if (reverbIndex > 0) {
      final delay = 35 + (reverbIndex * 25);
      final decay = (0.20 + reverbIndex * 0.08).clamp(0.0, 0.75).toDouble();
      filters.add('aecho=0.8:0.88:$delay:${decay.toStringAsFixed(2)}');
    }

    // Apply filters one at a time. A single unavailable FFmpeg filter must not
    // take down the entire audio chain. If the final chain still fails, clear
    // it explicitly so MPV can return to the original unfiltered audio.
    final accepted = <String>[];
    final rejected = <String>[];
    try {
      await nativePlayer.setProperty('af', '');
      for (final filter in filters) {
        final candidate = [...accepted, filter];
        final candidateValue = 'lavfi=[${candidate.join(',')}]';
        try {
          await nativePlayer.setProperty('af', candidateValue);
          accepted.add(filter);
        } catch (_) {
          rejected.add(filter.split('=').first);
        }
      }
      // Re-apply the final supported chain, or clear all filters when none work.
      await nativePlayer.setProperty(
        'af',
        accepted.isEmpty ? '' : 'lavfi=[${accepted.join(',')}]',
      );
      lastApplyError = rejected.isEmpty
          ? null
          : 'Unsupported video audio filter(s): ${rejected.join(', ')}';
    } catch (e) {
      // Critical fallback: never leave a failed filter chain attached to playback.
      try {
        await nativePlayer.setProperty('af', '');
        lastApplyError = 'Equalizer unavailable; original audio restored. $e';
      } catch (clearError) {
        lastApplyError = 'Audio filter failed and could not be cleared: $clearError';
      }
    }
  }


  static Future<void> selectPreset(String name, Player player) async {
    final values = PlayitEqualizerController.presets[name];
    if (values != null) bands = List<double>.from(values);
    preset = name;
    await save(player);
  }
  static void showSheet(BuildContext context, Color accent, Player player) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF181B15),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setModal) {
          final presetKeys = ['Custom', ...PlayitEqualizerController.presets.keys];
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.chevron_left_rounded, color: Colors.white),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                      const Text(
                        'Equalizer',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                      const Spacer(),
                      Text(
                        enabled ? 'ON' : 'OFF',
                        style: TextStyle(
                          color: enabled ? accent : Colors.white54,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Switch(
                        value: enabled,
                        activeColor: accent,
                        onChanged: (v) async {
                          setModal(() => enabled = v);
                          await save(player);
                        },
                      ),
                    ],
                  ),
                  if (lastApplyError != null) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        'Video audio filter: ${lastApplyError!}',
                        style: const TextStyle(color: Colors.orangeAccent, fontSize: 11),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 38,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: presetKeys.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, i) {
                        final pName = presetKeys[i];
                        final selected = preset == pName;
                        return ChoiceChip(
                          label: Text(pName),
                          selected: selected,
                          selectedColor: accent,
                          backgroundColor: Colors.white10,
                          labelStyle: TextStyle(
                            color: selected ? Colors.black : Colors.white,
                            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                          ),
                          onSelected: (_) async {
                            if (pName == 'Custom') {
                              setModal(() => preset = 'Custom');
                              await save(player);
                            } else {
                              await selectPreset(pName, player);
                              setModal(() {});
                            }
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: List.generate(5, (i) {
                      return Column(
                        children: [
                          SizedBox(
                            height: 155,
                            child: RotatedBox(
                              quarterTurns: -1,
                              child: SliderTheme(
                                data: SliderTheme.of(ctx).copyWith(
                                  trackHeight: 3,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                                ),
                                child: Slider(
                                  min: -12.0,
                                  max: 12.0,
                                  value: bands[i].clamp(-12.0, 12.0).toDouble(),
                                  activeColor: enabled ? accent : Colors.white38,
                                  inactiveColor: Colors.white24,
                                  onChanged: (v) async {
                                    setModal(() {
                                      bands[i] = v;
                                      preset = 'Custom';
                                    });
                                    await save(player);
                                  },
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            labels[i],
                            style: const TextStyle(fontSize: 11, color: Colors.white70),
                          ),
                        ],
                      );
                    }),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Reverb', style: TextStyle(color: Colors.white70, fontSize: 14)),
                      DropdownButton<int>(
                        value: reverbIndex,
                        dropdownColor: const Color(0xFF22271E),
                        underline: const SizedBox.shrink(),
                        items: List.generate(
                          reverbNames.length,
                          (i) => DropdownMenuItem(
                            value: i,
                            child: Text(
                              reverbNames[i],
                              style: TextStyle(color: i == 0 ? Colors.white70 : accent),
                            ),
                          ),
                        ),
                        onChanged: (val) async {
                          if (val == null) return;
                          setModal(() => reverbIndex = val);
                          await save(player);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'BassBooster (${(bassBoost * 100).round()}%)',
                              style: const TextStyle(fontSize: 12, color: Colors.white70),
                            ),
                            Slider(
                              min: 0.0,
                              max: 1.0,
                              value: bassBoost,
                              activeColor: accent,
                              inactiveColor: Colors.white24,
                              onChanged: (v) async {
                                setModal(() => bassBoost = v);
                                await save(player);
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Virtualizer (${(virtualizer * 100).round()}%)',
                              style: const TextStyle(fontSize: 12, color: Colors.white70),
                            ),
                            Slider(
                              min: 0.0,
                              max: 1.0,
                              value: virtualizer,
                              activeColor: accent,
                              inactiveColor: Colors.white24,
                              onChanged: (v) async {
                                setModal(() => virtualizer = v);
                                await save(player);
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class GlobalAudio {
  static final ja.AudioPlayer player = ja.AudioPlayer();
  static final ValueNotifier<AssetEntity?> currentSong = ValueNotifier<AssetEntity?>(null);
  // Also tracks private files, which are not represented by AssetEntity.
  static final ValueNotifier<String?> currentTitle = ValueNotifier<String?>(null);
  static final ValueNotifier<bool> isPrivateTrack = ValueNotifier<bool>(false);
  static List<AssetEntity> queue = [];
  static int index = 0;
  static int playMode = 0; // 0: loop all, 1: loop one, 2: shuffle
  static String? wallPath;
  static double opacity = 0.55;
  static double blur = 0.0;
  static bool eqEnabled = false;
  static List<double> eqBands = [0.0, 0.0, 0.0, 0.0, 0.0];
  static Timer? sleepTimer;
  static int sleepMode = 0;
  static final ValueNotifier<int> sleepRemainingSec = ValueNotifier<int>(0);
  static bool _listenerAttached = false;

  static void initListener() {
    if (_listenerAttached) return;
    _listenerAttached = true;
    player.androidAudioSessionIdStream.listen((sessionId) {
      if (sessionId != null && sessionId > 0) {
        PlayitEqualizerController.saveAndApply(audioSessionId: sessionId);
      }
    });
    player.currentIndexStream.listen((idx) {
      if (idx != null && idx >= 0 && idx < queue.length) {
        index = idx;
        currentSong.value = queue[idx];
        currentTitle.value = queue[idx].title ?? 'Unknown Track';
        isPrivateTrack.value = false;
      }
    });
    player.processingStateStream.listen((state) {
      if (state == ja.ProcessingState.completed && playMode == 0) {
        next();
      }
    });
  }

  static Future<void> loadSavedSettings() async {
    final p = await SharedPreferences.getInstance();
    playMode = p.getInt('aud_play_mode') ?? 0;
    await PlayitEqualizerController.load();
    eqEnabled = PlayitEqualizerController.enabled;
    eqBands = List<double>.from(PlayitEqualizerController.bands);
  }

  static Future<void> savePlayMode() async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('aud_play_mode', playMode);
  }

  static Future<void> applyEqualizer() async {
    PlayitEqualizerController.enabled = eqEnabled;
    PlayitEqualizerController.bands = List<double>.from(eqBands);
    await PlayitEqualizerController.saveAndApply(
      audioSessionId: player.androidAudioSessionId,
    );
  }

  static Future<void> playList(List<AssetEntity> list, int idx) async {
    if (list.isEmpty || idx < 0 || idx >= list.length) return;
    initListener();
    queue = list;
    index = idx;
    final song = list[idx];
    currentSong.value = song;
    currentTitle.value = null;
    currentTitle.value = song.title ?? 'Unknown Track';
    isPrivateTrack.value = false;
    final f = await song.originFile ?? await song.file;
    if (f == null) return;

    Uri? defaultArtUri;
    if (wallPath != null && File(wallPath!).existsSync()) {
      defaultArtUri = Uri.file(wallPath!);
    }

    final sources = <ja.AudioSource>[];
    int validInitialIdx = 0;
    for (int i = 0; i < list.length; i++) {
      final s = list[i];
      final sf = (i == idx) ? f : (await s.originFile ?? await s.file);
      if (sf != null) {
        if (i == idx) validInitialIdx = sources.length;
        // The selected app wallpaper is the media-session artwork on Android.
        // Per-song cover art remains available inside the app UI only.
        final itemArt = defaultArtUri;
        sources.add(
          ja.AudioSource.uri(
            Uri.file(sf.path),
            tag: MediaItem(
              id: s.id,
              album: 'PLAYit Pro',
              title: s.title ?? 'Unknown Track',
              artist: 'PLAYit Pro',
              duration: s.duration > 0 ? Duration(seconds: s.duration) : null,
              artUri: itemArt,
            ),
          ),
        );
      }
    }
    if (sources.isEmpty) return;
    await player.setAudioSource(
      ja.ConcatenatingAudioSource(children: sources),
      initialIndex: validInitialIdx,
    );
    await player.setLoopMode(playMode == 1 ? ja.LoopMode.one : ja.LoopMode.all);
    await player.setShuffleModeEnabled(playMode == 2);
    await applyEqualizer();
    await player.play();
  }

  static Future<void> refreshNotificationArtwork() async {
    if (queue.isEmpty) return;

    final current = (player.currentIndex ?? index).clamp(0, queue.length - 1).toInt();
    final wasPlaying = player.playing;
    final position = player.position;

    Uri? wallpaperArt;
    final wallpaper = wallPath;
    if (wallpaper != null && await File(wallpaper).exists()) {
      wallpaperArt = Uri.file(wallpaper);
    }

    final sources = <ja.AudioSource>[];
    var selectedIndex = 0;
    for (var i = 0; i < queue.length; i++) {
      final song = queue[i];
      final file = await song.originFile ?? await song.file;
      if (file == null) continue;
      if (i == current) selectedIndex = sources.length;
      sources.add(
        ja.AudioSource.uri(
          Uri.file(file.path),
          tag: MediaItem(
            id: song.id,
            album: 'PLAYit Pro',
            title: song.title ?? 'Unknown Track',
            artist: 'PLAYit Pro',
            duration: song.duration > 0 ? Duration(seconds: song.duration) : null,
            artUri: wallpaperArt,
          ),
        ),
      );
    }

    if (sources.isEmpty) return;
    await player.pause();
    await player.setAudioSource(
      ja.ConcatenatingAudioSource(children: sources),
      initialIndex: selectedIndex,
    );
    await player.setLoopMode(playMode == 1 ? ja.LoopMode.one : ja.LoopMode.all);
    await player.setShuffleModeEnabled(playMode == 2);
    await applyEqualizer();
    await player.seek(position);
    if (wasPlaying) {
      await player.play();
    }
  }

  static Future<void> playPrivateFile(File file, String title) async {
    if (!await file.exists()) throw Exception('Private media file not found');
    initListener();
    // Private files live outside MediaStore, so the mini-player tracks their title separately.
    queue = [];
    index = 0;
    currentSong.value = null;
    currentTitle.value = null;
    currentTitle.value = title;
    isPrivateTrack.value = true;
    try {
      await player.setAudioSource(
        ja.AudioSource.uri(
          Uri.file(file.path),
          tag: MediaItem(
            id: file.path,
            album: 'PLAYit Pro - Privacy Folder',
            title: title,
            artist: 'PLAYit Pro',
          ),
        ),
      );
      await player.setLoopMode(ja.LoopMode.off);
      await player.setShuffleModeEnabled(false);
      await player.play();
    } catch (_) {
      currentTitle.value = null;
      isPrivateTrack.value = false;
      rethrow;
    }
  }

  static Future<void> stopAndClose() async {
    sleepTimer?.cancel();
    sleepMode = 0;
    sleepRemainingSec.value = 0;
    await player.stop();
    queue = [];
    currentSong.value = null;
    currentTitle.value = null;
    isPrivateTrack.value = false;
  }

  static void next() {
    if (queue.isEmpty) return;
    if (player.hasNext) {
      player.seekToNext();
    } else if (playMode == 2) {
      playList(queue, Random().nextInt(queue.length));
    } else {
      playList(queue, (index + 1) % queue.length);
    }
  }

  static void prev() {
    if (queue.isEmpty) return;
    if (player.hasPrevious) {
      player.seekToPrevious();
    } else {
      playList(queue, (index - 1 + queue.length) % queue.length);
    }
  }

  static void setSleepTimer(int mins) {
    sleepTimer?.cancel();
    sleepMode = mins;
    if (mins > 0) {
      sleepRemainingSec.value = mins * 60;
      sleepTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (sleepRemainingSec.value <= 1) {
          t.cancel();
          player.pause();
          sleepMode = 0;
          sleepRemainingSec.value = 0;
        } else {
          sleepRemainingSec.value--;
        }
      });
    } else {
      sleepRemainingSec.value = 0;
    }
  }
}


/// Bridges the existing just_audio player to Android's media session.
/// This is the single owner of notification and lock-screen state.
class PlayitAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  final ja.AudioPlayer _player = GlobalAudio.player;

  PlayitAudioHandler() {
    _player.playbackEventStream.listen(
      _broadcastPlaybackState,
      onError: (Object error, StackTrace stackTrace) {
        playbackState.add(
          playbackState.value.copyWith(
            playing: false,
            processingState: AudioProcessingState.error,
          ),
        );
      },
    );

    _player.sequenceStateStream.listen((sequenceState) {
      final sequence = sequenceState?.sequence ?? [];
      final items = sequence
          .map((source) => source.tag)
          .whereType<MediaItem>()
          .toList(growable: false);
      queue.add(items);

      final currentTag = sequenceState?.currentSource?.tag;
      if (currentTag is MediaItem) {
        mediaItem.add(currentTag);
      }
    });

    _player.currentIndexStream.listen((index) {
      final sequence = _player.sequence ?? [];
      if (index != null && index >= 0 && index < sequence.length) {
        final tag = sequence[index].tag;
        if (tag is MediaItem) mediaItem.add(tag);
      }
    });
  }

  void _broadcastPlaybackState(ja.PlaybackEvent event) {
    final processingState = switch (_player.processingState) {
      ja.ProcessingState.idle => AudioProcessingState.idle,
      ja.ProcessingState.loading => AudioProcessingState.loading,
      ja.ProcessingState.buffering => AudioProcessingState.buffering,
      ja.ProcessingState.ready => AudioProcessingState.ready,
      ja.ProcessingState.completed => AudioProcessingState.completed,
    };

    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (_player.playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: processingState,
        playing: _player.playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: event.currentIndex,
      ),
    );
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> skipToNext() async {
    if (_player.hasNext) {
      await _player.seekToNext();
    } else {
      GlobalAudio.next();
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (_player.hasPrevious) {
      await _player.seekToPrevious();
    } else {
      GlobalAudio.prev();
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    final sequence = _player.sequence ?? [];
    if (index >= 0 && index < sequence.length) {
      await _player.seek(Duration.zero, index: index);
    }
  }

  @override
  Future<void> stop() async {
    await GlobalAudio.stopAndClose();
  }
}

class SwipeVideoPlayer extends StatefulWidget {
  final List<AssetEntity> videos;
  final int initialIndex;
  final File? file;
  final String? title;
  final Color accent;
  final Set<String> favIds;
  final Function(String)? onToggleFav;
  final Map<String, String> songArts;

  const SwipeVideoPlayer({
    super.key,
    this.videos = const [],
    this.initialIndex = 0,
    this.file,
    this.title,
    required this.accent,
    this.favIds = const {},
    this.onToggleFav,
    this.songArts = const {},
  });

  @override
  State<SwipeVideoPlayer> createState() => _SwipeVideoPlayerState();
}

class _SwipeVideoPlayerState extends State<SwipeVideoPlayer> {
  late Player _player;
  late VideoController _videoCtrl;
  late int _idx;
  bool _showControls = true;
  bool _isLocked = false;
  bool _isLandscape = false;
  bool _playing = true;
  bool _isSeeking = false;
  bool _isSwipeSeeking = false;
  double _swipeStartX = 0;
  Duration _swipeBasePosition = Duration.zero;
  Duration _swipePreviewPosition = Duration.zero;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  double _speed = 1.0;
  BoxFit _fit = BoxFit.contain;
  int _loopMode = 2; // 0: shuffle, 1: loop one, 2: next, 3: random
  double _brightness = 0.5;
  double _brightnessBeforeNightMode = 0.5;
  double _volume = 0.5;
  bool _nightMode = false;
  double _audioSyncOffsetSec = 0.0;
  DateTime _lastPositionUiUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  String? _externalSubtitleName;
  String? _gestureText;
  IconData? _gestureIcon;
  String? _toastMsg;
  Timer? _hideTimer;
  Timer? _toastTimer;
  Timer? _vidSleepTimer;
  int _vidSleepMode = 0;
  final List<StreamSubscription> _subsList = [];
  var _subs = [];
  
  
  String _subtitleText = '';
  String _title = '';
  Set<String> _localFavIds = {};

  @override
  void initState() {
    super.initState();
    _idx = widget.initialIndex;
    _localFavIds = Set<String>.from(widget.favIds);
    _player = Player();
    if (_player.platform is NativePlayer) {
      // Allow mpv to select the device's supported hardware decoder (including 4K paths).
      // Actual maximum resolution and codecs still depend on the Android device and file codec.
      (_player.platform as NativePlayer).setProperty('hwdec', 'auto');
      (_player.platform as NativePlayer).setProperty('vd-lavc-dr', 'yes');
      // Give FFmpeg's MP4 demuxer more data/time to inspect files with
      // unusual or late-arriving MP4 metadata (some VidMate downloads).
      (_player.platform as NativePlayer).setProperty('demuxer-lavf-probesize', '33554432');
      (_player.platform as NativePlayer).setProperty('demuxer-lavf-analyzeduration', '20');
      (_player.platform as NativePlayer).setProperty('demuxer-max-bytes', '134217728');
    }
    _videoCtrl = VideoController(_player);
    _attachPlayerStreams();
    _initDeviceHardware();
    _loadVideo(_idx);
    _setControlsVisible(true);
  }

  Future<void> _restoreOriginalVideoAudio() async {
    try {
      final platform = _player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty('af', '');
      }
      await Future<void>.delayed(const Duration(milliseconds: 180));
      if (mounted) await _player.play();
      PlayitVideoEqualizerController.lastApplyError =
          'Video EQ filter failed; original audio was restored.';
    } catch (e) {
      PlayitVideoEqualizerController.lastApplyError =
          'Could not restore original video audio: $e';
    }
  }

  void _setControlsVisible(bool visible) {
    _hideTimer?.cancel();
    setState(() => _showControls = visible);
    if (visible) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      _hideTimer = Timer(const Duration(seconds: 3), () {
        if (mounted && _playing && !_isSeeking) {
          _setControlsVisible(false);
        }
      });
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  void _attachPlayerStreams() {
    _subsList.add(_player.stream.position.listen((p) {
      if (!mounted) return;
      if (!_isSeeking) _pos = p;
      String? found;
      if (_subs.isNotEmpty) {
        final ms = p.inMilliseconds;
        for (final sub in _subs) {
          if (ms >= sub['start'] && ms <= sub['end']) { found = sub['text']; break; }
        }
      }
      final subtitleChanged = (found ?? '') != _subtitleText;
      final now = DateTime.now();
      // Keep the video clock accurate, but rebuild controls at most 4 times per second.
      if (subtitleChanged || now.difference(_lastPositionUiUpdate).inMilliseconds >= 250) {
        _lastPositionUiUpdate = now;
        setState(() { if (_subs.isNotEmpty) _subtitleText = found ?? ''; });
      }
    }));
    _subsList.add(_player.stream.duration.listen((d) {
      if (mounted && d > Duration.zero) setState(() => _dur = d);
    }));
    _subsList.add(_player.stream.playing.listen((pl) {
      if (mounted) setState(() => _playing = pl);
    }));
    _subsList.add(_player.stream.tracks.listen((_) {
      if (mounted) setState(() {});
    }));
    _subsList.add(_player.stream.track.listen((_) {
      if (mounted) setState(() {});
    }));
    _subsList.add(_player.stream.error.listen((err) {
      if (!mounted || err.isEmpty) return;
      final lower = err.toLowerCase();
      if (lower.contains('audio filter') || lower.contains('filter initialized failed')) {
        // MPV can stop the audio output when a lavfi filter fails at runtime.
        // Detach the full filter chain and restart playback with the source audio.
        _showToast('Video EQ failed — restoring original audio');
        unawaited(_restoreOriginalVideoAudio());
      } else {
        _showToast('Playback error: $err');
      }
    }));
    _subsList.add(_player.stream.width.listen((w) {
      final h = _player.state.height ?? 0;
      if (w != null && w > 0 && h > 0) {
        final horiz = w >= h;
        if (_isLandscape != horiz) {
          _isLandscape = horiz;
          SystemChrome.setPreferredOrientations(
            horiz
                ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
                : [DeviceOrientation.portraitUp],
          );
        }
      }
    }));
    _subsList.add(_player.stream.completed.listen((done) {
      if (!done || !mounted) return;
      if (_vidSleepMode == -1) {
        _player.pause();
        setState(() {
          _vidSleepMode = 0;
          _vidSleepTimer?.cancel();
        });
        return;
      }
      if (_loopMode == 1) {
        _player.seek(Duration.zero);
        _player.play();
      } else if (widget.videos.isNotEmpty) {
        if (_loopMode == 0 || _loopMode == 3) {
          _loadVideo(Random().nextInt(widget.videos.length));
        } else if (_loopMode == 2 && _idx + 1 < widget.videos.length) {
          _loadVideo(_idx + 1);
        }
      }
    }));
  }

  Future<void> _initDeviceHardware() async {
    try {
      _brightness = await ScreenBrightness().application;
      _brightnessBeforeNightMode = _brightness;
    } catch (_) {}
    try {
      VolumeController.instance.showSystemUI = false;
      _volume = await VolumeController.instance.getVolume();
    } catch (_) {}
  }

  Future<void> _loadVideo(int i) async {
    File? f = widget.file;
    if (widget.videos.isNotEmpty) {
      f = await widget.videos[i].originFile ?? await widget.videos[i].file;
    }
    if (f == null) return;

    if (GlobalAudio.player.playing) {
      await GlobalAudio.player.pause();
    }
    setState(() {
      _idx = i;
      _title = widget.videos.isNotEmpty
          ? (widget.videos[i].title ?? widget.title ?? f!.path.split('/').last)
          : (widget.title ?? f!.path.split('/').last);
      _pos = Duration.zero;
      _dur = Duration.zero;
      _subs.clear();
      _subtitleText = '';
      _audioSyncOffsetSec = 0.0;
    });
    try {
      await _player.open(Media(f.path), play: true);
    } catch (e) {
      if (mounted) _showToast('Unable to load video');
      return;
    }
    // Ensure embedded subtitle rendering is enabled for the newly opened video.
    if (_player.platform is NativePlayer) {
      (_player.platform as NativePlayer).setProperty('sub-visibility', 'yes');
    }
    await PlayitVideoEqualizerController.load();
    await PlayitVideoEqualizerController.apply(_player);
  }


  void _showToast(String msg) {
    _toastTimer?.cancel();
    setState(() => _toastMsg = msg);
    _toastTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _toastMsg = null);
    });
  }

  Future<void> _captureFrame() async {
    try {
      final Uint8List? bytes = await _player.screenshot(format: 'image/jpeg');
      if (bytes == null || bytes.isEmpty) {
        _showToast('Capture failed');
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      final customDir = prefs.getString('capture_dir') ??
          '/storage/emulated/0/Pictures/PLAYit_Captures';
      final dir = Directory(customDir);
      if (!await dir.exists()) await dir.create(recursive: true);
      final filePath = '${dir.path}/Capture_${DateTime.now().microsecondsSinceEpoch}.jpg';
      await File(filePath).writeAsBytes(bytes, flush: false);
      _showToast('Screenshot saved');
    } catch (e) {
      debugPrint('PLAYit Pro screenshot capture failed: $e');
      _showToast('Capture failed');
    }
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  int _parseSrtTime(String raw) {
    final clean = raw.trim().replaceAll(',', '.');
    final parts = clean.split(':');
    if (parts.length != 3) return 0;
    final h = int.tryParse(parts[0]) ?? 0;
    final m = int.tryParse(parts[1]) ?? 0;
    final secParts = parts[2].split('.');
    final s = int.tryParse(secParts[0]) ?? 0;
    final ms = secParts.length > 1 ? int.tryParse(secParts[1].padRight(3, '0').substring(0, 3)) ?? 0 : 0;
    return h * 3600000 + m * 60000 + s * 1000 + ms;
  }

  Future<void> _pickAndLoadSubtitleFile() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['srt', 'ass', 'ssa', 'vtt'],
      );
      if (res == null || res.files.single.path == null) return;
      final file = File(res.files.single.path!);
      final content = await file.readAsString();
      final blocks = content.replaceAll('\r\n', '\n').split('\n\n');     
      final parsed = [];
      
      
      for (final block in blocks) {
        final lines = block.split('\n').where((l) => l.trim().isNotEmpty).toList();
        if (lines.length < 2) continue;
        final timeLine = lines.firstWhere((l) => l.contains('-->'), orElse: () => '');
        if (timeLine.isEmpty) continue;
        final arrowParts = timeLine.split('-->');
        if (arrowParts.length != 2) continue;
        final startMs = _parseSrtTime(arrowParts[0]);
        final endMs = _parseSrtTime(arrowParts[1].split(' ').first);
        final textLines = lines.skip(lines.indexOf(timeLine) + 1).join('\n').trim();
        if (textLines.isNotEmpty) {
          parsed.add({
            'start': startMs,
            'end': endMs,
            'text': textLines.replaceAll(RegExp(r'<[^>]*>'), ''),
          });
        }
      }

      setState(() {
        _subs = parsed;
        _externalSubtitleName = file.path.split(Platform.pathSeparator).last;
        _subtitleText = '';
      });
      _showToast(parsed.isNotEmpty ? 'Subtitle loaded (${parsed.length} lines)' : 'Subtitle applied');
    } catch (_) {
      _showToast('Failed to load subtitle');
    }
  }

  void _openVideoListSheet() {
    if (widget.videos.isEmpty) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF181B15),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.62,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 12, 10),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text('Video List', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                    ),
                    Text('${widget.videos.length} videos', style: const TextStyle(color: Colors.white54, fontSize: 12)),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white70),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              const Divider(color: Colors.white12, height: 1),
              Expanded(
                child: ListView.builder(
                  itemCount: widget.videos.length,
                  itemBuilder: (_, i) {
                    final item = widget.videos[i];
                    final name = item.title ?? 'Video ${i + 1}';
                    final selected = i == _idx;
                    return ListTile(
                      dense: true,
                      leading: Icon(Icons.play_circle_outline_rounded, color: selected ? widget.accent : Colors.white54),
                      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: selected ? widget.accent : Colors.white, fontWeight: selected ? FontWeight.w600 : FontWeight.normal)),
                      subtitle: Text(item.duration > 0 ? _fmt(Duration(seconds: item.duration)) : 'Video', style: const TextStyle(color: Colors.white38, fontSize: 11)),
                      trailing: selected ? Icon(Icons.equalizer_rounded, color: widget.accent) : null,
                      onTap: () {
                        Navigator.pop(ctx);
                        if (i != _idx) _loadVideo(i);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openSubtitleSheet() {
    final subtitleTracks = _player.state.tracks.subtitle
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1A1E15),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.42,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                    const Expanded(
                      child: Text(
                        'Subtitle',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Colors.white12),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    ListTile(
                      dense: true,
                      title: const Text('None', style: TextStyle(color: Colors.white)),
                      trailing: (_subs.isEmpty && _player.state.track.subtitle.id == 'no')
                          ? Icon(Icons.check, color: widget.accent)
                          : null,
                      onTap: () {
                        setState(() {
                          _subs.clear();
                          _subtitleText = '';
                          _externalSubtitleName = null;
                        });
                        _player.setSubtitleTrack(SubtitleTrack.no());
                        if (_player.platform is NativePlayer) {
                          (_player.platform as NativePlayer).setProperty('sub-visibility', 'no');
                        }
                        Navigator.pop(ctx);
                        _showToast('Subtitles OFF');
                      },
                    ),
                    ...subtitleTracks.map((track) => ListTile(
                      dense: true,
                      title: Text(
                        track.title ?? track.language ?? 'Embedded subtitle ${track.id}',
                        style: const TextStyle(color: Colors.white),
                      ),
                      trailing: _player.state.track.subtitle.id == track.id
                          ? Icon(Icons.check_circle, color: widget.accent)
                          : null,
                      onTap: () {
                        setState(() {
                          _subs.clear();
                          _subtitleText = '';
                          _externalSubtitleName = null;
                        });
                        _player.setSubtitleTrack(track);
                        if (_player.platform is NativePlayer) {
                          (_player.platform as NativePlayer).setProperty('sub-visibility', 'yes');
                        }
                        Navigator.pop(ctx);
                      },
                    )),
                    if (_externalSubtitleName != null)
                      ListTile(
                        dense: true,
                        title: Text(_externalSubtitleName!, style: const TextStyle(color: Colors.white)),
                        subtitle: const Text('External subtitle', style: TextStyle(color: Colors.white54)),
                        trailing: Icon(Icons.check_circle, color: widget.accent),
                        onTap: () {
                          _player.setSubtitleTrack(SubtitleTrack.no());
                          Navigator.pop(ctx);
                        },
                      ),
                    ListTile(
                      dense: true,
                      title: const Text('Select files', style: TextStyle(color: Colors.white)),
                      trailing: Icon(Icons.folder_open_rounded, color: widget.accent),
                      onTap: () async {
                        Navigator.pop(ctx);
                        await _pickAndLoadSubtitleFile();
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _applyAudioSyncOffset(double newOffset) {
    setState(() => _audioSyncOffsetSec = double.parse(newOffset.toStringAsFixed(1)));
    if (_player.platform is NativePlayer) {
      (_player.platform as NativePlayer).setProperty(
        'audio-delay',
        _audioSyncOffsetSec.toStringAsFixed(1),
      );
    }
  }

  void _openAudioTrackSheet() {
    final audios = _player.state.tracks.audio;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1A1E15),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (stCtx, setModal) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.chevron_left_rounded, color: Colors.white),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                        const Text('Audio track', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                      ],
                    ),
                    ListTile(
                      dense: true,
                      leading: Icon(
                        _player.state.track.audio.id == 'no' ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                        color: _player.state.track.audio.id == 'no' ? widget.accent : Colors.white54,
                      ),
                      title: const Text('None', style: TextStyle(color: Colors.white)),
                      onTap: () {
                        _player.setAudioTrack(AudioTrack.no());
                        setModal(() {});
                      },
                    ),
                    ListTile(
                      dense: true,
                      leading: Icon(
                        _player.state.track.audio.id == 'auto' ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                        color: _player.state.track.audio.id == 'auto' ? widget.accent : Colors.white54,
                      ),
                      title: const Text('Default', style: TextStyle(color: Colors.white)),
                      onTap: () {
                        _player.setAudioTrack(AudioTrack.auto());
                        setModal(() {});
                      },
                    ),
                    ...audios.where((a) => a.id != 'auto' && a.id != 'no').map(
                      (a) => ListTile(
                        dense: true,
                        leading: Icon(
                          _player.state.track.audio.id == a.id ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                          color: _player.state.track.audio.id == a.id ? widget.accent : Colors.white54,
                        ),
                        title: Text(a.title ?? a.language ?? a.id, style: const TextStyle(color: Colors.white)),
                        onTap: () {
                          _player.setAudioTrack(a);
                          setModal(() {});
                        },
                      ),
                    ),
                    const Divider(color: Colors.white12),
                    Row(
                      children: [
                        const Expanded(
                          child: Text('Sync adjust', style: TextStyle(color: Colors.white, fontSize: 15)),
                        ),
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline, color: Colors.white70),
                          onPressed: () {
                            _applyAudioSyncOffset(_audioSyncOffsetSec - 0.1);
                            setModal(() {});
                          },
                        ),
                        Container(
                          constraints: const BoxConstraints(minWidth: 64),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white10,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${_audioSyncOffsetSec.toStringAsFixed(1)}s',
                            style: TextStyle(color: widget.accent, fontWeight: FontWeight.bold),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.add_circle_outline, color: Colors.white70),
                          onPressed: () {
                            _applyAudioSyncOffset(_audioSyncOffsetSec + 0.1);
                            setModal(() {});
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openVideoTimerSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1E15),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Timer', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Colors.white)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Off'),
                    selected: _vidSleepMode == 0,
                    selectedColor: widget.accent,
                    onSelected: (_) {
                      _vidSleepTimer?.cancel();
                      setState(() => _vidSleepMode = 0);
                      Navigator.pop(ctx);
                      _showToast('Timer OFF');
                    },
                  ),
                  ChoiceChip(
                    label: const Text('End of video'),
                    selected: _vidSleepMode == -1,
                    selectedColor: widget.accent,
                    onSelected: (_) {
                      _vidSleepTimer?.cancel();
                      setState(() => _vidSleepMode = -1);
                      Navigator.pop(ctx);
                      _showToast('Pause at end of video');
                    },
                  ),
                  ...[15, 30, 45, 60].map(
                    (mins) => ChoiceChip(
                      label: Text('$mins min'),
                      selected: _vidSleepMode == mins,
                      selectedColor: widget.accent,
                      onSelected: (_) {
                        _vidSleepTimer?.cancel();
                        setState(() => _vidSleepMode = mins);
                        _vidSleepTimer = Timer(Duration(minutes: mins), () {
                          if (mounted) {
                            _player.pause();
                            setState(() => _vidSleepMode = 0);
                          }
                        });
                        Navigator.pop(ctx);
                        _showToast('Timer set: $mins min');
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Custom minutes'),
                  onPressed: () {
                    final controller = TextEditingController();
                    showDialog<void>(
                      context: ctx,
                      builder: (dialogCtx) => AlertDialog(
                        title: const Text('Set custom timer'),
                        content: TextField(
                          controller: controller,
                          autofocus: true,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Minutes (1–1440)'),
                        ),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(dialogCtx), child: const Text('Cancel')),
                          TextButton(
                            onPressed: () {
                              final mins = int.tryParse(controller.text.trim());
                              if (mins == null || mins < 1 || mins > 1440) return;
                              _vidSleepTimer?.cancel();
                              setState(() => _vidSleepMode = mins);
                              _vidSleepTimer = Timer(Duration(minutes: mins), () {
                                if (mounted) {
                                  _player.pause();
                                  setState(() => _vidSleepMode = 0);
                                }
                              });
                              Navigator.pop(dialogCtx);
                              Navigator.pop(ctx);
                              _showToast('Timer set: $mins min');
                            },
                            child: const Text('Set'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openMoreMenuSheet() {
    final currentId = widget.videos.isNotEmpty ? widget.videos[_idx].id : (_title.isNotEmpty ? _title : 'file');
    bool isFav = _localFavIds.contains(currentId);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF181B15),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => StatefulBuilder(
        builder: (stCtx, setModal) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _menuActionBtn(
                      icon: Icons.audiotrack_rounded,
                      label: 'Audio track',
                      accent: widget.accent,
                      active: false,
                      onTap: () {
                        Navigator.pop(ctx);
                        _openAudioTrackSheet();
                      },
                    ),
                    _menuActionBtn(
                      icon: Icons.tune_rounded,
                      label: 'Equalizer',
                      accent: widget.accent,
                      active: PlayitVideoEqualizerController.enabled,
                      onTap: () {
                        Navigator.pop(ctx);
                        PlayitVideoEqualizerController.showSheet(context, widget.accent, _player);
                      },
                    ),
                    _menuActionBtn(
                      icon: isFav ? Icons.star_rounded : Icons.star_border_rounded,
                      label: 'Favorite',
                      accent: widget.accent,
                      active: isFav,
                      onTap: () async {
                        setModal(() {
                          isFav = !isFav;
                          if (isFav) {
                            _localFavIds.add(currentId);
                          } else {
                            _localFavIds.remove(currentId);
                          }
                        });
                        widget.onToggleFav?.call(currentId);
                        final p = await SharedPreferences.getInstance();
                        await p.setStringList('fav_ids', _localFavIds.toList());
                        _showToast(isFav ? 'Added to Favorites' : 'Removed from Favorites');
                      },
                    ),
                    _menuActionBtn(
                      icon: Icons.timer_outlined,
                      label: 'Timer',
                      accent: widget.accent,
                      active: _vidSleepMode != 0,
                      onTap: () {
                        Navigator.pop(ctx);
                        _openVideoTimerSheet();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                const Text('Loop', style: TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _loopPill(
                      icon: Icons.shuffle_rounded,
                      selected: _loopMode == 0,
                      accent: widget.accent,
                      onTap: () {
                        setModal(() => _loopMode = 0);
                        setState(() => _loopMode = 0);
                        _showToast('Shuffle');
                      },
                    ),
                    const SizedBox(width: 10),
                    _loopPill(
                      icon: Icons.repeat_one_rounded,
                      selected: _loopMode == 1,
                      accent: widget.accent,
                      onTap: () {
                        setModal(() => _loopMode = 1);
                        setState(() => _loopMode = 1);
                        _showToast('Loop one');
                      },
                    ),
                    const SizedBox(width: 10),
                    _loopPill(
                      icon: Icons.playlist_play_rounded,
                      selected: _loopMode == 2,
                      accent: widget.accent,
                      onTap: () {
                        setModal(() => _loopMode = 2);
                        setState(() => _loopMode = 2);
                        _showToast('Play next');
                      },
                    ),
                    const SizedBox(width: 10),
                    _loopPill(
                      icon: Icons.all_inclusive_rounded,
                      selected: _loopMode == 3,
                      accent: widget.accent,
                      onTap: () {
                        setModal(() => _loopMode = 3);
                        setState(() => _loopMode = 3);
                        _showToast('Random play');
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Icon(Icons.brightness_6_rounded, color: Colors.white70, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Slider(
                        min: 0.0,
                        max: 1.0,
                        value: _brightness.clamp(0.0, 1.0),
                        activeColor: widget.accent,
                        inactiveColor: Colors.white24,
                        onChanged: (v) async {
                          setModal(() {
                            _brightness = v;
                            if (_nightMode) _brightnessBeforeNightMode = v;
                          });
                          setState(() {
                            _brightness = v;
                            if (_nightMode) _brightnessBeforeNightMode = v;
                          });
                          try {
                            await ScreenBrightness().setApplicationScreenBrightness(_nightMode ? min(v, 0.25).toDouble() : v);
                          } catch (_) {}
                        },
                      ),
                    ),
                    SizedBox(
                      width: 42,
                      child: Text(
                        '${(_brightness * 100).round()}%',
                        textAlign: TextAlign.end,
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.nightlight_round,
                          color: _nightMode ? widget.accent : Colors.white70,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        const Text('Night mode', style: TextStyle(color: Colors.white, fontSize: 15)),
                      ],
                    ),
                    Switch(
                      value: _nightMode,
                      activeColor: widget.accent,
                      onChanged: (val) async {
                        if (val) {
                          _brightnessBeforeNightMode = _brightness;
                        }
                        setModal(() => _nightMode = val);
                        setState(() => _nightMode = val);
                        final targetBrightness = val
                            ? min(_brightness, 0.25).toDouble()
                            : _brightnessBeforeNightMode;
                        try {
                          await ScreenBrightness().setApplicationScreenBrightness(targetBrightness);
                        } catch (_) {}
                        _showToast(val ? 'Night mode ON' : 'Night mode OFF');
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _menuActionBtn({
    required IconData icon,
    required String label,
    required Color accent,
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: active ? accent.withValues(alpha: 0.22) : Colors.white10,
                border: Border.all(color: active ? accent : Colors.white24),
              ),
              child: Icon(icon, color: active ? accent : Colors.white, size: 22),
            ),
            const SizedBox(height: 6),
            Text(label, style: const TextStyle(fontSize: 11, color: Colors.white70)),
          ],
        ),
      ),
    );
  }

  Widget _loopPill({
    required IconData icon,
    required bool selected,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          height: 38,
          decoration: BoxDecoration(
            color: selected ? accent : Colors.white10,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Icon(icon, color: selected ? Colors.black : Colors.white70, size: 20),
        ),
      ),
    );
  }

  void _openSpeedSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1E15),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => Padding(
        padding: const EdgeInsets.all(20),
        child: Wrap(
          spacing: 10,
          children: [0.5, 0.75, 1.0, 1.25, 1.5, 2.0].map((sp) {
            final sel = _speed == sp;
            return ChoiceChip(
              label: Text('${sp}x'),
              selected: sel,
              selectedColor: widget.accent,
              onSelected: (_) {
                setState(() => _speed = sp);
                _player.setRate(sp);
                Navigator.pop(context);
              },
            );
          }).toList(),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _toastTimer?.cancel();
    _vidSleepTimer?.cancel();
    for (final s in _subsList) {
      s.cancel();
    }
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final maxMs = max(1, _dur.inMilliseconds).toDouble();
    final valMs = _pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          // In lock mode, taps only reveal/hide the separate unlock button.
          // Normal playback controls remain disabled until the lock button is tapped.
          _setControlsVisible(!_showControls);
        },
        onHorizontalDragStart: (d) {
          if (_isLocked || _dur <= Duration.zero) return;
          _hideTimer?.cancel();
          _isSwipeSeeking = true;
          _isSeeking = true;
          _swipeStartX = d.localPosition.dx;
          _swipeBasePosition = _pos;
          _swipePreviewPosition = _pos;
          setState(() {});
        },
        onHorizontalDragUpdate: (d) {
          if (!_isSwipeSeeking || _isLocked) return;
          final deltaMs = ((d.localPosition.dx - _swipeStartX) * 250).round();
          final target = _swipeBasePosition + Duration(milliseconds: deltaMs);
          _swipePreviewPosition = target < Duration.zero
              ? Duration.zero
              : (target > _dur ? _dur : target);
          setState(() {});
        },
        onHorizontalDragEnd: (_) {
          if (!_isSwipeSeeking) return;
          final target = _swipePreviewPosition;
          _isSwipeSeeking = false;
          _isSeeking = false;
          _player.seek(target);
          setState(() => _pos = target);
          _setControlsVisible(true);
        },
        onHorizontalDragCancel: () {
          if (!_isSwipeSeeking) return;
          _isSwipeSeeking = false;
          _isSeeking = false;
          _setControlsVisible(true);
        },
        onDoubleTapDown: (d) {
          if (_isLocked) return;
          final w = MediaQuery.of(context).size.width;
          if (d.localPosition.dx < w * 0.4) {
            final target = _pos - const Duration(seconds: 10);
            _player.seek(target < Duration.zero ? Duration.zero : target);
            _showToast('-10s');
          } else if (d.localPosition.dx > w * 0.6) {
            final target = _pos + const Duration(seconds: 10);
            _player.seek(target > _dur ? _dur : target);
            _showToast('+10s');
          } else {
            _playing ? _player.pause() : _player.play();
          }
        },
        onVerticalDragUpdate: (d) async {
          if (_isLocked) return;
          final w = MediaQuery.of(context).size.width;
          final delta = -d.delta.dy / 220;
          if (d.localPosition.dx < w * 0.5) {
            _brightness = (_brightness + delta).clamp(0.0, 1.0).toDouble();
            if (_nightMode) _brightnessBeforeNightMode = _brightness;
            try {
              await ScreenBrightness().setApplicationScreenBrightness(_nightMode ? min(_brightness, 0.25).toDouble() : _brightness);
            } catch (_) {}
            setState(() {
              _gestureIcon = Icons.brightness_6_rounded;
              _gestureText = '${(_brightness * 100).round()}%';
            });
          } else {
            _volume = (_volume + delta).clamp(0.0, 1.0).toDouble();
            try {
              VolumeController.instance.setVolume(_volume);
            } catch (_) {}
            setState(() {
              _gestureIcon = Icons.volume_up_rounded;
              _gestureText = '${(_volume * 100).round()}%';
            });
          }
        },
        onVerticalDragEnd: (_) => setState(() => _gestureText = null),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Center(
              child: Stack(
                fit: StackFit.passthrough,
                children: [
                  Video(
                    controller: _videoCtrl,
                    fit: _fit,
                    controls: NoVideoControls,
                  ),
                  if (_nightMode)
                    const Positioned.fill(
                      child: IgnorePointer(
                        child: ColoredBox(color: Color(0x66000000)),
                      ),
                    ),
                ],
              ),
            ),
            if (_subtitleText.isNotEmpty)
              Positioned(
                bottom: _showControls ? 95 : 28,
                left: 20,
                right: 20,
                child: Text(
                  _subtitleText,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 16,
                    color: Colors.white,
                    backgroundColor: Colors.black54,
                  ),
                ),
              ),
            if (_isSwipeSeeking)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(14)),
                child: Text(
                  '${_fmt(_swipePreviewPosition)}  [${_swipePreviewPosition >= _swipeBasePosition ? '+' : '-'}${_fmt((_swipePreviewPosition - _swipeBasePosition).abs())}]',
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
                ),
              ),
            if (_gestureText != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(14)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_gestureIcon, color: widget.accent),
                    const SizedBox(width: 8),
                    Text(_gestureText!, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            if (_toastMsg != null)
              Positioned(
                top: 72,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(20)),
                  child: Text(_toastMsg!, style: TextStyle(color: widget.accent, fontWeight: FontWeight.bold)),
                ),
              ),
            if (_isLocked && _showControls) ...[
              // Keep Unlock on the left and Screen Capture on the right,
              // matching the normal video-control layout.
              Positioned(
                left: 12,
                top: 0,
                bottom: 0,
                child: Center(
                  child: Material(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(30),
                    child: IconButton(
                      tooltip: 'Unlock',
                      icon: Icon(Icons.lock_rounded, color: widget.accent, size: 28),
                      onPressed: () {
                        setState(() {
                          _isLocked = false;
                          _showControls = true;
                        });
                        _setControlsVisible(true);
                      },
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 12,
                top: 0,
                bottom: 0,
                child: Center(
                  child: Material(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(30),
                    child: IconButton(
                      tooltip: 'Screen Capture',
                      icon: const Icon(Icons.content_cut_rounded, color: Colors.white, size: 26),
                      onPressed: _captureFrame,
                    ),
                  ),
                ),
              ),
            ],
            if (_showControls && !_isLocked) ...[
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(8, 28, 8, 8),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black87, Colors.transparent],
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                        onPressed: () => Navigator.pop(context),
                      ),
                      Expanded(
                        child: Text(
                          _title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (widget.videos.isNotEmpty)
                        IconButton(
                          tooltip: 'Video List',
                          icon: const Icon(Icons.list_alt_rounded, color: Colors.white),
                          onPressed: _openVideoListSheet,
                        ),
                      IconButton(
                        icon: const Icon(Icons.subtitles_rounded, color: Colors.white),
                        onPressed: _openSubtitleSheet,
                      ),
                      IconButton(
                        icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
                        onPressed: _openMoreMenuSheet,
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 12,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.lock_open_rounded, color: Colors.white),
                      tooltip: 'Lock Mode',
                      onPressed: () {
                        _hideTimer?.cancel();
                        setState(() {
                          _isLocked = true;
                          _showControls = false;
                        });
                        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.screen_rotation_rounded, color: Colors.white),
                      onPressed: () {
                        setState(() => _isLandscape = !_isLandscape);
                        SystemChrome.setPreferredOrientations(
                          _isLandscape
                              ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
                              : [DeviceOrientation.portraitUp],
                        );
                        _setControlsVisible(true);
                      },
                    ),
                  ],
                ),
              ),
              Positioned(
                right: 12,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.content_cut_rounded, color: Colors.white),
                      onPressed: _captureFrame,
                    ),
                    IconButton(
                      icon: const Icon(Icons.aspect_ratio_rounded, color: Colors.white),
                      onPressed: () {
                        setState(() {
                          if (_fit == BoxFit.contain) {
                            _fit = BoxFit.cover;
                          } else if (_fit == BoxFit.cover) {
                            _fit = BoxFit.fill;
                          } else {
                            _fit = BoxFit.contain;
                          }
                        });
                        _showToast(_fit == BoxFit.cover
                            ? 'Zoom Fill'
                            : (_fit == BoxFit.fill ? 'Stretch' : 'Fit Screen'));
                        _setControlsVisible(true);
                      },
                    ),
                  ],
                ),
              ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [Colors.black87, Colors.transparent],
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Text(_fmt(_pos), style: const TextStyle(fontSize: 12)),
                          Expanded(
                            child: Slider(
                              activeColor: widget.accent,
                              inactiveColor: Colors.white24,
                              min: 0,
                              max: maxMs,
                              value: valMs,
                              onChangeStart: (_) => setState(() => _isSeeking = true),
                              onChanged: (v) => setState(() => _pos = Duration(milliseconds: v.toInt())),
                              onChangeEnd: (v) {
                                _player.seek(Duration(milliseconds: v.toInt()));
                                setState(() => _isSeeking = false);
                                _setControlsVisible(true);
                              },
                            ),
                          ),
                          Text(_fmt(_dur), style: const TextStyle(fontSize: 12)),
                        ],
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              IconButton(
                                icon: const Icon(Icons.skip_previous_rounded, color: Colors.white),
                                onPressed: _idx > 0 ? () => _loadVideo(_idx - 1) : null,
                              ),
                              IconButton(
                                icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 32, color: Colors.white),
                                onPressed: () {
                                  _playing ? _player.pause() : _player.play();
                                  _setControlsVisible(true);
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
                                onPressed: _idx + 1 < widget.videos.length ? () => _loadVideo(_idx + 1) : null,
                              ),
                            ],
                          ),
                          TextButton(
                            onPressed: _openSpeedSheet,
                            child: Text('${_speed}x', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class VinylAudioPlayer extends StatefulWidget {
  final Color accent;
  final String? wall;
  final double opacity;
  final double blur;
  final VoidCallback? onFavChanged;
  final Set<String> favIds;
  final Function(String)? onToggleFav;
  final Map<String, String> songArts;

  const VinylAudioPlayer({
    super.key,
    required this.accent,
    this.wall,
    required this.opacity,
    required this.blur,
    this.onFavChanged,
    this.favIds = const {},
    this.onToggleFav,
    this.songArts = const {},
  });

  @override
  State<VinylAudioPlayer> createState() => _VinylAudioPlayerState();
}

class _VinylAudioPlayerState extends State<VinylAudioPlayer> with TickerProviderStateMixin {
  late AnimationController _spin;
  late AnimationController _vizCtrl;
  Set<String> _favs = {};
  Map<String, String> _songArts = {};
  String? _toastMsg;
  Timer? _toastTimer;

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(vsync: this, duration: const Duration(seconds: 14))..repeat();
    _vizCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    final f = p.getStringList('fav_ids') ?? [];
    final keys = p.getStringList('art_keys') ?? [];
    final m = <String, String>{};
    for (final k in keys) {
      final path = p.getString('art_$k');
      if (path != null) m[k] = path;
    }
    if (mounted) {
      setState(() {
        _favs = f.toSet();
        _songArts = m;
      });
    }
  }

  void _showToast(String msg) {
    _toastTimer?.cancel();
    setState(() => _toastMsg = msg);
    _toastTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _toastMsg = null);
    });
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void _openEqualizer() {
    PlayitEqualizerController.showSheet(
      context,
      widget.accent,
      audioSessionId: GlobalAudio.player.androidAudioSessionId,
    );
  }

  void _openSleepTimer() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1E15),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              children: [0, 15, 30, 45, 60].map((m) {
                return ChoiceChip(
                  label: Text(m == 0 ? 'Off' : '$m min'),
                  selected: GlobalAudio.sleepMode == m,
                  selectedColor: widget.accent,
                  onSelected: (_) {
                    GlobalAudio.setSleepTimer(m);
                    Navigator.pop(context);
                    _showToast(m == 0 ? 'Sleep Timer Off' : 'Sleep Timer: $m min');
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Custom minutes'),
                onPressed: () {
                  final controller = TextEditingController();
                  showDialog<void>(
                    context: context,
                    builder: (dialogCtx) => AlertDialog(
                      title: const Text('Set custom sleep timer'),
                      content: TextField(
                        controller: controller,
                        autofocus: true,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Minutes (1–1440)'),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogCtx),
                          child: const Text('Cancel'),
                        ),
                        TextButton(
                          onPressed: () {
                            final mins = int.tryParse(controller.text.trim());
                            if (mins == null || mins < 1 || mins > 1440) return;
                            GlobalAudio.setSleepTimer(mins);
                            Navigator.pop(dialogCtx);
                            Navigator.pop(context);
                            _showToast('Sleep Timer: $mins min');
                          },
                          child: const Text('Set'),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _spin.dispose();
    _vizCtrl.dispose();
    _toastTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AssetEntity?>(
      valueListenable: GlobalAudio.currentSong,
      builder: (_, song, __) {
        if (song == null) return const Scaffold(backgroundColor: Colors.black);
        final isFav = _favs.contains(song.id);

        return Container(
          decoration: BoxDecoration(
            color: const Color(0xFF141810),
            image: widget.wall != null ? DecorationImage(image: FileImage(File(widget.wall!)), fit: BoxFit.cover) : null,
          ),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: widget.blur, sigmaY: widget.blur),
            child: Scaffold(
              backgroundColor: Colors.black.withValues(alpha: widget.wall != null ? widget.opacity : 0.0),
              appBar: AppBar(
                backgroundColor: Colors.transparent,
                title: Text(song.title ?? 'Unknown Track', maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              body: Stack(
                alignment: Alignment.center,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Spacer(flex: 2),
                        SizedBox(
                          width: 290,
                          height: 290,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              RepaintBoundary(
                                child: AnimatedBuilder(
                                  animation: _vizCtrl,
                                  builder: (_, __) => CustomPaint(
                                    size: const Size(290, 290),
                                    painter: _CircleVisualizerPainter(
                                      phase: _vizCtrl.value,
                                      isPlaying: GlobalAudio.player.playing,
                                      color: widget.accent,
                                    ),
                                  ),
                                ),
                              ),
                              RotationTransition(
                                turns: _spin,
                                child: Container(
                                  width: 205,
                                  height: 205,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: Colors.black,
                                    border: Border.all(color: Colors.white12, width: 3),
                                    boxShadow: [BoxShadow(color: widget.accent.withValues(alpha: 0.25), blurRadius: 20)],
                                  ),
                                  child: Center(
                                    child: ClipOval(
                                      child: (_songArts[song.id] != null && File(_songArts[song.id]!).existsSync())
                                          ? Image(
                                              image: ResizeImage(FileImage(File(_songArts[song.id]!)), width: 400),
                                              width: 132, height: 132, fit: BoxFit.cover,
                                            )
                                          : Container(
                                              width: 132, height: 132,
                                              decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.black),
                                              child: Icon(Icons.music_note_rounded, color: widget.accent, size: 42),
                                            ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(flex: 2),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            IconButton(
                              icon: Icon(isFav ? Icons.star_rounded : Icons.star_border_rounded, color: isFav ? widget.accent : Colors.white70, size: 28),
                              onPressed: () async {
                                final p = await SharedPreferences.getInstance();
                                setState(() {
                                  if (isFav) {
                                    _favs.remove(song.id);
                                  } else {
                                    _favs.add(song.id);
                                  }
                                });
                                await p.setStringList('fav_ids', _favs.toList());
                                widget.onFavChanged?.call();
                                widget.onToggleFav?.call(song.id);
                              },
                            ),
                            IconButton(
                              icon: Icon(
                                Icons.tune_rounded,
                                color: PlayitEqualizerController.enabled ? widget.accent : Colors.white70,
                                size: 26,
                              ),
                              onPressed: _openEqualizer,
                            ),
                            IconButton(
                              icon: Icon(Icons.timer_outlined, color: GlobalAudio.sleepMode > 0 ? widget.accent : Colors.white70, size: 26),
                              onPressed: _openSleepTimer,
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        StreamBuilder<Duration>(
                          stream: GlobalAudio.player.positionStream,
                          builder: (_, snap) {
                            final pos = snap.data ?? Duration.zero;
                            final rawDur = GlobalAudio.player.duration;
                            final fallbackDur = Duration(seconds: song.duration > 0 ? song.duration : 1);
                            final dur = (rawDur != null && rawDur.inSeconds > 1) ? rawDur : fallbackDur;
                            final maxMs = max(1, dur.inMilliseconds).toDouble();
                            final valMs = pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
                            return Column(
                              children: [
                                Slider(
                                  activeColor: widget.accent,
                                  inactiveColor: Colors.white24,
                                  min: 0,
                                  max: maxMs,
                                  value: valMs,
                                  onChanged: (v) => GlobalAudio.player.seek(Duration(milliseconds: v.toInt())),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 20),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(_fmt(pos), style: const TextStyle(fontSize: 12, color: Colors.white70)),
                                      Text(_fmt(dur), style: const TextStyle(fontSize: 12, color: Colors.white70)),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            IconButton(
                              icon: Icon(Icons.shuffle_rounded, color: GlobalAudio.playMode == 2 ? widget.accent : Colors.white54),
                              onPressed: () async {
                                GlobalAudio.playMode = GlobalAudio.playMode == 2 ? 0 : 2;
                                await GlobalAudio.player.setShuffleModeEnabled(GlobalAudio.playMode == 2);
                                await GlobalAudio.savePlayMode();
                                if (mounted) setState(() {});
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.skip_previous_rounded, size: 36, color: Colors.white),
                              onPressed: GlobalAudio.prev,
                            ),
                            StreamBuilder<ja.PlayerState>(
                              stream: GlobalAudio.player.playerStateStream,
                              builder: (_, snap) {
                                final playing = snap.data?.playing ?? false;
                                return GestureDetector(
                                  onTap: () => playing ? GlobalAudio.player.pause() : GlobalAudio.player.play(),
                                  child: CircleAvatar(
                                    radius: 30,
                                    backgroundColor: widget.accent,
                                    child: Icon(
                                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                      size: 36,
                                      color: Colors.black,
                                    ),
                                  ),
                                );
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.skip_next_rounded, size: 36, color: Colors.white),
                              onPressed: GlobalAudio.next,
                            ),
                            IconButton(
                              icon: Icon(
                                GlobalAudio.playMode == 1 ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                                color: GlobalAudio.playMode == 1 ? widget.accent : Colors.white54,
                              ),
                              onPressed: () async {
                                GlobalAudio.playMode = GlobalAudio.playMode == 1 ? 0 : 1;
                                await GlobalAudio.player.setLoopMode(
                                  GlobalAudio.playMode == 1 ? ja.LoopMode.one : ja.LoopMode.all,
                                );
                                await GlobalAudio.savePlayMode();
                                if (mounted) setState(() {});
                              },
                            ),
                          ],
                        ),
                        const Spacer(),
                      ],
                    ),
                  ),
                  if (_toastMsg != null)
                    Positioned(
                      top: 20,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(20)),
                        child: Text(_toastMsg!, style: TextStyle(color: widget.accent, fontWeight: FontWeight.bold)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CircleVisualizerPainter extends CustomPainter {
  final double phase;
  final bool isPlaying;
  final Color color;

    const _CircleVisualizerPainter({
    required this.phase,
    required this.isPlaying,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    
    final center = Offset(size.width / 2, size.height / 2);
    const innerR = 110.0;
    const bars = 72;
    final paint = Paint()
      ..color = color.withValues(alpha: 0.85)
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i < bars; i++) {
      final angle = (i / bars) * 2 * pi;
      final wave = isPlaying
          ? (sin(angle * 4 + phase * 2 * pi).abs() * 14.0) +
              (cos(angle * 7 - phase * 4 * pi).abs() * 8.0) +
              3.0
          : 3.0;
      final p1 = Offset(center.dx + cos(angle) * innerR, center.dy + sin(angle) * innerR);
      final p2 = Offset(center.dx + cos(angle) * (innerR + wave), center.dy + sin(angle) * (innerR + wave));
      canvas.drawLine(p1, p2, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _CircleVisualizerPainter old) =>
      old.phase != phase || old.isPlaying != isPlaying || old.color != color;
}

