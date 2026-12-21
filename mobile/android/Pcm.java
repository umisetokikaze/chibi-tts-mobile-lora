package local.chibi.voice;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

// A short windowed sinc suppresses aliases when converting phone recordings to 24 kHz.
final class Pcm {
    private int rate, count;
    private short[] samples;

    void append(ByteBuffer data, int hz, int channels) throws IOException {
        if (hz < 8000 || hz > 96000 || channels < 1 || channels > 8 ||
            data.remaining() % (2 * channels) != 0 || (rate != 0 && rate != hz))
            throw new IOException("対応していない音声形式です。");
        if (rate == 0) {
            rate = hz;
            samples = new short[rate * 60];
        }
        data.order(ByteOrder.LITTLE_ENDIAN);
        while (data.hasRemaining()) {
            if (count == samples.length) throw new IOException("60秒以内の音声を選んでください。");
            int sum = 0;
            for (int i = 0; i < channels; ++i) sum += data.getShort();
            samples[count++] = (short)(sum / channels);
        }
    }

    void write(File file) throws IOException {
        if (rate == 0 || count < rate) throw new IOException("1秒以上の音声が必要です。");
        int n = (int)((long)count * 24000 / rate);
        ByteBuffer wav = ByteBuffer.allocate(44 + n * 2).order(ByteOrder.LITTLE_ENDIAN);
        wav.putInt(0x46464952).putInt(36 + n*2).putInt(0x45564157).putInt(0x20746d66);
        wav.putInt(16).putShort((short)1).putShort((short)1).putInt(24000).putInt(48000);
        wav.putShort((short)2).putShort((short)16).putInt(0x61746164).putInt(n*2);
        if (rate == 24000) {
            wav.asShortBuffer().put(samples, 0, count);
        } else {
            double cutoff = .95 * Math.min(1., 24000. / rate);
            float[][] table = new float[256][48];
            for (int p = 0; p < 256; ++p) {
                double sum = 0;
                for (int k = 0; k < 48; ++k) {
                    double x = Math.PI * (k - 23 - p / 256.);
                    double sinc = x == 0 ? cutoff : Math.sin(x * cutoff) / x;
                    table[p][k] = (float)(sinc * (.5 + .5 * Math.cos(x / 24)));
                    sum += table[p][k];
                }
                for (int k = 0; k < 48; ++k) table[p][k] /= sum;
            }
            for (int i = 0; i < n; ++i) {
                long pos = (long)i * rate;
                int first = (int)(pos / 24000) - 23;
                float[] weights = table[(int)((pos % 24000) * 256 / 24000)];
                float sample = 0;
                for (int k = Math.max(0, -first); k < Math.min(48, count-first); ++k)
                    sample += samples[first+k] * weights[k];
                wav.putShort((short)Math.min(32767, Math.max(-32768, Math.round(sample))));
            }
        }
        try (FileOutputStream out = new FileOutputStream(file)) { out.write(wav.array()); }
    }
}
