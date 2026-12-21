package local.chibi.voice;

import android.content.Context;
import android.media.AudioFormat;
import android.media.MediaCodec;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.net.Uri;
import java.io.File;
import java.io.IOException;
import java.nio.ByteBuffer;

final class Recording {
    static void convert(Context context, Uri uri, File output) throws IOException {
        MediaExtractor input = new MediaExtractor();
        try {
            input.setDataSource(context, uri, null);
            for (int i = 0; i < input.getTrackCount(); i++) {
                MediaFormat format = input.getTrackFormat(i);
                String mime = format.getString(MediaFormat.KEY_MIME);
                if (mime == null || !mime.startsWith("audio/")) continue;
                input.selectTrack(i);
                MediaCodec codec = MediaCodec.createDecoderByType(mime);
                try {
                    codec.configure(format, null, null, 0);
                    codec.start();
                    decode(input, codec).write(output);
                } finally {
                    codec.release();
                }
                return;
            }
            throw new IOException("音声トラックが見つかりません。");
        } finally {
            input.release();
        }
    }

    private static Pcm decode(MediaExtractor input, MediaCodec codec) throws IOException {
        Pcm pcm = new Pcm();
        MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
        boolean eof = false;
        long start = android.os.SystemClock.elapsedRealtime();
        while (true) {
            if (android.os.SystemClock.elapsedRealtime() - start > 90000)
                throw new IOException("音声の読み込みがタイムアウトしました。");
            if (!eof) {
                int slot = codec.dequeueInputBuffer(10000);
                if (slot >= 0) {
                    int size = input.readSampleData(codec.getInputBuffer(slot), 0);
                    eof = size < 0;
                    codec.queueInputBuffer(slot, 0, Math.max(size, 0), eof ? 0 : input.getSampleTime(),
                            eof ? MediaCodec.BUFFER_FLAG_END_OF_STREAM : 0);
                    if (!eof) input.advance();
                }
            }
            int slot = codec.dequeueOutputBuffer(info, 10000);
            if (slot < 0) continue;
            if (info.size > 0) {
                MediaFormat fmt = codec.getOutputFormat(slot);
                if (fmt.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                        fmt.getInteger(MediaFormat.KEY_PCM_ENCODING) != AudioFormat.ENCODING_PCM_16BIT)
                    throw new IOException("16 bit PCM に変換できません。");
                ByteBuffer data = codec.getOutputBuffer(slot);
                data.position(info.offset);
                data.limit(info.offset + info.size);
                pcm.append(data, fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE),
                           fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT));
            }
            codec.releaseOutputBuffer(slot, false);
            if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) return pcm;
        }
    }
}
