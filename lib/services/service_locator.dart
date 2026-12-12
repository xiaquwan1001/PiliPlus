import 'package:piliplusplus/services/audio_handler.dart';
import 'package:piliplusplus/services/audio_session.dart';

VideoPlayerServiceHandler? videoPlayerServiceHandler;
AudioSessionHandler? audioSessionHandler;

Future<void>? _setupFuture;

/// 幂等：重复调用（热重启、`initAudioService` 晚到）不会叠加第二套 handler
/// 与音频监听，拿到的都是同一个 Future（B2-17）。
Future<void> setupServiceLocator() => _setupFuture ??= _setup();

Future<void> _setup() async {
  videoPlayerServiceHandler = await initAudioService();
  audioSessionHandler = AudioSessionHandler();
}
