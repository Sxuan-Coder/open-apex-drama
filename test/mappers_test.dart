import 'package:apexduanju/data/mappers.dart';
import 'package:apexduanju/models/playback.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openhongguo/openhongguo.dart';

void main() {
  group('publishBadge', () {
    test('ISO 时间转为 MM-DD', () {
      expect(
        publishBadge('2026-11-10T16:04:04'),
        '11-10',
      );
    });

    test('空串返回 null（不显示角标）', () {
      expect(publishBadge(''), isNull);
    });

    test('无法解析时原样返回', () {
      expect(publishBadge('未知'), '未知');
    });
  });

  group('bundleFrom', () {
    test('保留分段电影的独立音轨地址', () {
      final PlaybackBundle bundle = bundleFrom(
        PlaybackResult(
          playback: Playback(
            episodeId: 'movie-ep1',
            streams: <VideoStream>[
              VideoStream(
                definition: '1080p',
                url: 'https://cdn.example/movie-1080.mp4',
                height: 1080,
                dash: true,
              ),
            ],
            audioUrl: 'https://cdn.example/movie-audio.mp4',
          ),
        ),
      );

      expect(bundle.audioUrl, 'https://cdn.example/movie-audio.mp4');
      expect(bundle.hasAudioTrack, isTrue);
    });

    test('单文件流的独立音轨为空', () {
      final PlaybackBundle bundle = bundleFrom(
        PlaybackResult(
          playback: Playback(
            episodeId: 'drama-ep1',
            streams: <VideoStream>[
              VideoStream(
                definition: '720p',
                url: 'https://cdn.example/drama-720.mp4',
                height: 720,
              ),
            ],
          ),
        ),
      );

      expect(bundle.audioUrl, isEmpty);
      expect(bundle.hasAudioTrack, isFalse);
    });
  });
}
