package local.chibi.voice;

import java.io.IOException;

final class Trainer {
    static { System.loadLibrary("chibi"); }
    static native int run(String directory, int voice) throws IOException;
}
