import 'package:piliplusplus/utils/path_utils.dart';
import 'package:path/path.dart' as path;

sealed class DataSource {
  final String videoSource;
  final String? audioSource;

  DataSource({
    required this.videoSource,
    required this.audioSource,
  });
}

class NetworkSource extends DataSource {
  /// 同一清晰度的备用地址（playurl 的 `backup_url`）。
  ///
  /// 主地址 403/重取失败时由 `PlayCandidates.nextCandidate` 轮换一次
  /// （见 `PlPlayerController._rotateCandidate`），空表示没有备用地址。
  final List<String> backups;

  NetworkSource({
    required super.videoSource,
    required super.audioSource,
    this.backups = const [],
  });
}

class FileSource extends DataSource {
  final String dir;
  final bool isMp4;

  FileSource({
    required this.dir,
    required this.isMp4,
    required bool hasDashAudio,
    required String typeTag,
  }) : super(
         videoSource: path.join(
           dir,
           typeTag,
           isMp4 ? PathUtils.videoNameType1 : PathUtils.videoNameType2,
         ),
         audioSource: isMp4 || !hasDashAudio
             ? null
             : path.join(dir, typeTag, PathUtils.audioNameType2),
       );
}
