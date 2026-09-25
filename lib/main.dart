import 'dart:io';
import 'dart:math';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:audio_service/audio_service.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 🔧 Configuración corregida del servicio de fondo y notificación
  await JustAudioBackground.init(
    androidNotificationChannelId:
        'com.example.flutter_reproductor_mp3.channel.audio',
    androidNotificationChannelName: 'Reproductor MP3',
    androidNotificationOngoing: true, // mantiene los botones activos
    androidShowNotificationBadge: true,
    androidNotificationClickStartsActivity: true,
  );

  runApp(const ReproductorApp());
}

class ReproductorApp extends StatelessWidget {
  const ReproductorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Aura Music Player',
      theme: ThemeData.dark(),
      home: const MusicHomePage(),
    );
  }
}

class MusicHomePage extends StatefulWidget {
  const MusicHomePage({super.key});

  @override
  State<MusicHomePage> createState() => _MusicHomePageState();
}

class _MusicHomePageState extends State<MusicHomePage> {
  final AudioPlayer _player = AudioPlayer();
  final Random _random = Random();

  List<FileSystemEntity> _songs = [];
  int? _currentIndex;
  bool _isShuffle = false;
  String _currentFolder = "";

  StreamSubscription<FileSystemEvent>? _folderWatcher;
  StreamSubscription<int?>? _indexListener;

  String? _artPath;
  ConcatenatingAudioSource? _playlist;

  @override
  void initState() {
    super.initState();

    // 🔁 Activa el modo circular global para que los botones de notificación no desaparezcan
    _player.setLoopMode(LoopMode.all);

    // Cuando termina una canción, pasa automáticamente a la siguiente
    _player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        _nextSong();
      }
    });

    // 🔄 Sincroniza el nombre de la canción cuando cambia desde la notificación
    _indexListener = _player.currentIndexStream.listen((index) {
      if (index != null &&
          index != _currentIndex &&
          index >= 0 &&
          index < _songs.length) {
        setState(() {
          _currentIndex = index;
        });
      }
    });

    _loadLastFolder();
  }

  @override
  void dispose() {
    _folderWatcher?.cancel();
    _indexListener?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _loadLastFolder() async {
    final prefs = await SharedPreferences.getInstance();
    final lastFolder = prefs.getString("lastFolder");
    if (lastFolder != null && Directory(lastFolder).existsSync()) {
      _loadSongsFromFolder(lastFolder);
      _startWatchingFolder(lastFolder);
    }
  }

  Future<void> _saveLastFolder(String path) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString("lastFolder", path);
  }

  Future<void> _selectFolder() async {
    final path = await getDirectoryPath();
    if (path != null) {
      _saveLastFolder(path);
      _loadSongsFromFolder(path);
      _startWatchingFolder(path);
    }
  }

  void _startWatchingFolder(String path) {
    _folderWatcher?.cancel();
    final dir = Directory(path);
    _folderWatcher = dir.watch().listen((event) {
      if (event.type == FileSystemEvent.create ||
          event.type == FileSystemEvent.delete ||
          event.type == FileSystemEvent.modify) {
        _loadSongsFromFolder(path);
      }
    });
  }

  void _loadSongsFromFolder(String path) {
    final dir = Directory(path);
    final files = dir
        .listSync()
        .where(
          (file) => file.path.toLowerCase().endsWith('.mp3') && file is File,
        )
        .toList();

    setState(() {
      _currentFolder = path;
      _songs = files;
      _currentIndex = null;
      _playlist = null;
    });
  }

  Future<String?> _copyAssetToLocalFile(
    String assetPath,
    String fileName,
  ) async {
    try {
      final byteData = await rootBundle.load(assetPath);
      final file = File('${(await getTemporaryDirectory()).path}/$fileName');
      await file.writeAsBytes(
        byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        ),
      );
      return file.path;
    } catch (e) {
      debugPrint('Error al copiar el asset: $e');
      return null;
    }
  }

  Future<void> _ensurePlaylistBuilt() async {
    if (_artPath == null) {
      _artPath = await _copyAssetToLocalFile(
        "assets/images/Aura Music Player.png",
        "aura_music_player.png",
      );
    }
    if (_songs.isEmpty) {
      _playlist = null;
      return;
    }
    _playlist = ConcatenatingAudioSource(
      children: _songs.map((file) {
        return AudioSource.uri(
          Uri.file(file.path),
          tag: MediaItem(
            id: file.path,
            album: "Aura Music Player",
            title: _getFileName(file),
            artUri: _artPath != null ? Uri.file(_artPath!) : null,
          ),
        );
      }).toList(),
    );
  }

  Future<void> _playSong(int index) async {
    if (_songs.isEmpty || index < 0 || index >= _songs.length) return;

    if (_isShuffle && _songs.length > 1) {
      int newIndex;
      do {
        newIndex = _random.nextInt(_songs.length);
      } while (newIndex == _currentIndex);
      index = newIndex;
    }

    setState(() {
      _currentIndex = index;
    });

    try {
      await _ensurePlaylistBuilt();
      if (_playlist == null) return;

      // 🔁 modo circular asegurado en cada reproducción
      await _player.setLoopMode(LoopMode.all);

      await _player.setAudioSource(
        _playlist!,
        initialIndex: index,
        initialPosition: Duration.zero,
      );

      await _player.play();
    } catch (e) {
      debugPrint('Error al reproducir archivo: $e');
    }
  }

  void _pause() => _player.pause();

  Future<void> _stop() async {
    await _player.stop();
    await AudioService.stop();
    setState(() {
      _currentIndex = null;
    });
  }

  // 🔁 Siguiente canción (circular)
  Future<void> _nextSong() async {
    final seq = _player.sequence;
    final curr = _player.currentIndex;

    if (seq != null && seq.isNotEmpty && curr != null) {
      int next;
      if (_isShuffle && seq.length > 1) {
        do {
          next = _random.nextInt(seq.length);
        } while (next == curr);
      } else {
        next = (curr + 1) % seq.length;
      }

      await _player.seek(Duration.zero, index: next);
      await _player.play();
      setState(() => _currentIndex = next);
      return;
    }

    if (_songs.isEmpty) return;
    int nextIndex;
    if (_isShuffle && _songs.length > 1) {
      do {
        nextIndex = _random.nextInt(_songs.length);
      } while (nextIndex == _currentIndex);
    } else if (_currentIndex == null) {
      nextIndex = 0;
    } else {
      nextIndex = (_currentIndex! + 1) % _songs.length;
    }
    await _playSong(nextIndex);
  }

  // 🔁 Canción anterior (circular)
  Future<void> _previousSong() async {
    final seq = _player.sequence;
    final curr = _player.currentIndex;

    if (seq != null && seq.isNotEmpty && curr != null) {
      int prev;
      if (_isShuffle && seq.length > 1) {
        do {
          prev = _random.nextInt(seq.length);
        } while (prev == curr);
      } else {
        prev = (curr - 1 + seq.length) % seq.length;
      }

      await _player.seek(Duration.zero, index: prev);
      await _player.play();
      setState(() => _currentIndex = prev);
      return;
    }

    if (_songs.isEmpty) return;
    int prevIndex;
    if (_isShuffle && _songs.length > 1) {
      do {
        prevIndex = _random.nextInt(_songs.length);
      } while (prevIndex == _currentIndex);
    } else if (_currentIndex == null) {
      prevIndex = 0;
    } else {
      prevIndex = (_currentIndex! - 1 + _songs.length) % _songs.length;
    }
    await _playSong(prevIndex);
  }

  Future<void> _rewind10s() async {
    final pos = _player.position;
    final newPos = pos - const Duration(seconds: 10);
    _player.seek(newPos >= Duration.zero ? newPos : Duration.zero);
  }

  Future<void> _forward10s() async {
    final pos = _player.position;
    final newPos = pos + const Duration(seconds: 10);
    _player.seek(newPos);
  }

  String _formatDuration(Duration d) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    final minutes = twoDigits(d.inMinutes.remainder(60));
    final seconds = twoDigits(d.inSeconds.remainder(60));
    return "$minutes:$seconds";
  }

  String _getFileName(FileSystemEntity file) {
    return p.basenameWithoutExtension(file.path);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Aura Music Player"),
        backgroundColor: const Color.fromARGB(255, 51, 10, 174),
        actions: [
          IconButton(icon: const Icon(Icons.folder), onPressed: _selectFolder),
        ],
      ),
      body: Column(
        children: [
          if (_songs.isEmpty)
            const Expanded(
              child: Center(
                child: Text(
                  "Selecciona una carpeta con música",
                  style: TextStyle(color: Colors.white, fontSize: 18),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.builder(
                itemCount: _songs.length,
                itemBuilder: (context, index) {
                  final file = _songs[index];
                  return Card(
                    color: Colors.grey[900],
                    child: ListTile(
                      leading: const Icon(
                        Icons.music_note,
                        color: Colors.white,
                      ),
                      title: Text(
                        _getFileName(file),
                        style: const TextStyle(color: Colors.white),
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: IconButton(
                        icon: Icon(
                          _currentIndex == index && _player.playing
                              ? Icons.pause_circle
                              : Icons.play_circle,
                          color: const Color.fromARGB(255, 51, 10, 174),
                          size: 32,
                        ),
                        onPressed: () {
                          if (_currentIndex == index && _player.playing) {
                            _pause();
                          } else {
                            _playSong(index);
                          }
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          if (_currentIndex != null)
            Container(
              color: Colors.grey[900],
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Column(
                children: [
                  Text(
                    _getFileName(_songs[_currentIndex!]),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  StreamBuilder<Duration?>(
                    stream: _player.durationStream,
                    builder: (context, snapshot) {
                      final duration = snapshot.data ?? Duration.zero;
                      return StreamBuilder<Duration>(
                        stream: _player.positionStream,
                        builder: (context, snapshot) {
                          var position = snapshot.data ?? Duration.zero;
                          double maxMillis = duration.inMilliseconds.toDouble();
                          double posMillis = position.inMilliseconds.toDouble();
                          if (maxMillis <= 0) maxMillis = 1.0;
                          if (posMillis > maxMillis) posMillis = maxMillis;
                          return Column(
                            children: [
                              Slider(
                                min: 0.0,
                                max: maxMillis,
                                value: posMillis,
                                activeColor: Colors.greenAccent,
                                inactiveColor: Colors.grey,
                                onChanged: (value) {
                                  _player.seek(
                                    Duration(milliseconds: value.toInt()),
                                  );
                                },
                              ),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    _formatDuration(position),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                    ),
                                  ),
                                  Text(
                                    _formatDuration(duration),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          );
                        },
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        icon: const Icon(
                          Icons.skip_previous,
                          color: Colors.white,
                          size: 20,
                        ),
                        onPressed: _previousSong,
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.replay_10,
                          color: Colors.white,
                          size: 20,
                        ),
                        onPressed: _rewind10s,
                      ),
                      IconButton(
                        icon: Icon(
                          _player.playing
                              ? Icons.pause_circle
                              : Icons.play_circle,
                          color: Colors.white,
                          size: 30,
                        ),
                        onPressed: () {
                          if (_player.playing) {
                            _pause();
                          } else {
                            _player.play();
                          }
                        },
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.stop,
                          color: Colors.white,
                          size: 20,
                        ),
                        onPressed: _stop,
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.forward_10,
                          color: Colors.white,
                          size: 20,
                        ),
                        onPressed: _forward10s,
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.skip_next,
                          color: Colors.white,
                          size: 20,
                        ),
                        onPressed: _nextSong,
                      ),
                      IconButton(
                        icon: Icon(
                          Icons.shuffle,
                          color: _isShuffle ? Colors.greenAccent : Colors.white,
                          size: 20,
                        ),
                        onPressed: () {
                          setState(() {
                            _isShuffle = !_isShuffle;
                          });
                        },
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
