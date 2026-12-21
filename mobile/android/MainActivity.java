package local.chibi.voice;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.media.MediaPlayer;
import android.net.Uri;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.RadioButton;
import android.widget.RadioGroup;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.*;
import java.nio.file.Files;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

public final class MainActivity extends Activity {
    private static final int PICK = 1, ADAPTER = 2, CHECKPOINT = 3;
    private static final int INK = 0xff173c35, GREEN = 0xff006a58, PAPER = 0xfff7f6ef;
    private static final String ADAPTER_NAME = "voice.safetensors";
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private LinearLayout column, result;
    private ProgressBar progress;
    private TextView status, summary;
    private RadioGroup voices;
    private Button pick;
    private File session;
    private MediaPlayer player;

    private int dp(int n) { return Math.round(getResources().getDisplayMetrics().density * n); }

    private void add(LinearLayout parent, View child, int gap) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(-1, -2);
        p.topMargin = dp(gap);
        parent.addView(child, p);
    }

    private TextView label(LinearLayout parent, String s, int size, int gap, boolean bold) {
        TextView v = new TextView(this);
        v.setText(s);
        v.setTextColor(INK);
        v.setTextSize(size);
        v.setLineSpacing(dp(3), 1);
        if (bold) v.setTypeface(Typeface.DEFAULT_BOLD);
        add(parent, v, gap);
        return v;
    }

    private Button button(LinearLayout parent, String s, boolean primary, View.OnClickListener action) {
        Button b = new Button(this);
        b.setAllCaps(false);
        b.setText(s);
        b.setTextSize(16);
        b.setTextColor(primary ? 0xffffffff : GREEN);
        b.setTypeface(Typeface.DEFAULT_BOLD);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(primary ? GREEN : 0xffe1eee8);
        bg.setCornerRadius(dp(14));
        b.setBackground(bg);
        b.setMinHeight(dp(52));
        b.setOnClickListener(action);
        add(parent, b, 10);
        return b;
    }

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        ScrollView scroll = new ScrollView(this);
        scroll.setBackgroundColor(PAPER);
        scroll.setFitsSystemWindows(true);
        column = new LinearLayout(this);
        column.setOrientation(LinearLayout.VERTICAL);
        column.setPadding(dp(24), dp(28), dp(24), dp(36));
        scroll.addView(column);
        setContentView(scroll);
        label(column, "CHIBI  /  SPEAKER LoRA", 13, 0, true).setTextColor(GREEN);
        label(column, "声を学習する", 30, 10, true);
        label(column, "ひとりで話した録音を選びます。静かな場所で、いつもの声で10〜30秒ほど。内容は自由です。", 16, 12, false);
        label(column, "ベースの声", 15, 24, true);
        voices = new RadioGroup(this);
        voices.setOrientation(RadioGroup.HORIZONTAL);
        int id = 10;
        for (String text : new String[]{"自動", "yamato", "mio"}) {
            RadioButton item = new RadioButton(this);
            item.setId(id++);
            item.setText(text);
            item.setTextSize(15);
            item.setTextColor(INK);
            item.setMinHeight(dp(48));
            voices.addView(item, new RadioGroup.LayoutParams(0, -2, 1));
        }
        voices.check(10);
        add(column, voices, 0);
        pick = button(column, "録音を選んで学習", true, v -> {
            stopPlayback();
            startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE).setType("audio/*"), PICK);
        });
        label(column, "WAV・M4A など、最大60秒。使用許可のある音声を選んでください。処理は端末内で完結します。", 13, 10, false);
        progress = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        progress.setIndeterminate(true);
        add(column, progress, 10);
        progress.setVisibility(View.GONE);
        status = label(column, "", 14, 8, false);
        result = new LinearLayout(this);
        result.setOrientation(LinearLayout.VERTICAL);
        add(column, result, 8);
        summary = label(result, "", 15, 0, true);
        label(result, "試聴", 22, 16, true);
        label(result, "「窓を開けると、遠くに海が見えました。」", 15, 6, false);
        button(result, "学習前を聴く", false, v -> play("before.wav"));
        button(result, "学習後を聴く", false, v -> play("after.wav"));
        label(result, "書き出し", 22, 24, true);
        button(result, "LoRA を保存  ·  約10 KB", true, v -> save(ADAPTER));
        button(result, "統合モデルを保存  ·  ZIP", false, v -> save(CHECKPOINT));
        label(result, "再学習すると前の結果を置き換えます。必要なファイルは先に保存してください。", 13, 12, false);
        result.setVisibility(View.GONE);
        if (state != null && state.containsKey("session")) {
            File old = new File(getCacheDir(), state.getString("session"));
            if (new File(old, ADAPTER_NAME).isFile()) show(old, state.getString("summary"));
        }
        TextView credits = label(column, "chibi-tts-small  v0.1.0   /   Apache 2.0", 12, 24, false);
        credits.setGravity(Gravity.CENTER);
    }

    private void busy(boolean running, String message) {
        pick.setEnabled(!running);
        pick.setAlpha(running ? .5f : 1f);
        for (int i = 0; i < voices.getChildCount(); ++i) voices.getChildAt(i).setEnabled(!running);
        progress.setVisibility(running ? View.VISIBLE : View.GONE);
        result.setVisibility(!running && session != null ? View.VISIBLE : View.GONE);
        column.setKeepScreenOn(running);
        status.setText(message);
    }

    private void show(File dir, String message) {
        if (session != null && !session.equals(dir)) clear(session);
        session = dir;
        summary.setText(message);
        busy(false, "");
    }

    private void train(Uri uri, int selected) {
        File dir = new File(getCacheDir(), "voice-" + System.nanoTime());
        long start = SystemClock.elapsedRealtime();
        try {
            if (!dir.mkdir()) throw new IOException("作業領域を確保できません。");
            Recording.convert(this, uri, new File(dir, "input.wav"));
            for (String name : new String[]{"config.json", "model.safetensors"}) {
                try (InputStream in = getAssets().open(name)) {
                    Files.copy(in, new File(dir, name).toPath());
                }
            }
            runOnUiThread(() -> status.setText("声の高さと音色を学習しています…"));
            int index = Trainer.run(dir.getPath(), selected);
            String message = String.format(Locale.JAPAN, "学習完了   ·   %s   /   %.1f 秒",
                    index == 0 ? "yamato" : "mio", (SystemClock.elapsedRealtime() - start) / 1000.);
            runOnUiThread(() -> {
                if (isDestroyed()) clear(dir);
                else show(dir, message);
            });
        } catch (Exception e) {
            clear(dir);
            runOnUiThread(() -> busy(false, "学習できませんでした。声がはっきり聞こえる録音を選んでください。\n" + e.getMessage()));
        } finally {
            for (String name : new String[]{"input.wav", "config.json", "model.safetensors"})
                new File(dir, name).delete();
        }
    }

    private void save(int request) {
        stopPlayback();
        startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType(request == ADAPTER ? "application/octet-stream" : "application/zip")
                .putExtra(Intent.EXTRA_TITLE, request == ADAPTER ? ADAPTER_NAME : "chibi-voice.zip"), request);
    }

    private void export(Uri uri, int request, File dir) {
        try (OutputStream out = getContentResolver().openOutputStream(uri, "wt")) {
            if (out == null) throw new IOException("保存先を開けません。");
            if (request == ADAPTER) Files.copy(new File(dir, ADAPTER_NAME).toPath(), out);
            else try (ZipOutputStream zip = new ZipOutputStream(new BufferedOutputStream(out))) {
                zip.setLevel(1);
                for (String file : new String[]{"model.safetensors", "config.json"}) {
                    zip.putNextEntry(new ZipEntry(file));
                    Files.copy(new File(dir, "model/" + file).toPath(), zip);
                    zip.closeEntry();
                }
                zip.putNextEntry(new ZipEntry("LICENSE"));
                try (InputStream in = getAssets().open("LICENSE")) {
                    byte[] buf = new byte[8192];
                    for (int n; (n = in.read(buf)) != -1;) zip.write(buf, 0, n);
                }
                zip.closeEntry();
            }
        } catch (Exception e) {
            runOnUiThread(() -> busy(false, "保存に失敗しました。 " + e.getMessage()));
            return;
        }
        runOnUiThread(() -> busy(false, "保存しました。"));
    }

    @Override protected void onActivityResult(int request, int code, Intent data) {
        super.onActivityResult(request, code, data);
        if (code != RESULT_OK || data == null || data.getData() == null) return;
        Uri uri = data.getData();
        if (request == PICK) {
            int selected = voices.getCheckedRadioButtonId() - 11;
            busy(true, "録音を読み込んでいます…");
            worker.execute(() -> train(uri, selected));
        } else if (session != null) {
            File dir = session;
            busy(true, "保存しています…");
            worker.execute(() -> export(uri, request, dir));
        } else busy(false, "作業データが消去されました。もう一度学習してください。");
    }

    private void play(String file) {
        stopPlayback();
        try {
            player = new MediaPlayer();
            player.setDataSource(new File(session, file).getPath());
            player.setOnCompletionListener(p -> stopPlayback());
            player.prepare();
            player.start();
        } catch (Exception e) {
            stopPlayback();
            status.setText("再生できませんでした。");
        }
    }

    private void stopPlayback() {
        if (player != null) player.release();
        player = null;
    }

    private static void clear(File dir) {
        File[] files = dir.listFiles();
        if (files != null) for (File f : files) {
            if (f.isDirectory()) clear(f);
            else f.delete();
        }
        dir.delete();
    }

    @Override protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        if (session != null) {
            out.putString("session", session.getName());
            out.putString("summary", summary.getText().toString());
        }
    }

    @Override protected void onStop() {
        stopPlayback();
        super.onStop();
    }

    @Override protected void onDestroy() {
        if (isFinishing() && session != null) {
            File old = session;
            worker.execute(() -> clear(old));
        }
        worker.shutdown();
        super.onDestroy();
    }
}
