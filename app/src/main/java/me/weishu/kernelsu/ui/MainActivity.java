package me.weishu.kernelsu.ui;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Typeface;
import android.os.Bundle;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.io.BufferedReader;
import java.io.File;
import java.io.InputStreamReader;

/**
 * The SU manager screen of the Temporary Root app.
 *
 * This exact class name is load-bearing: the custom ksud (built in
 * kernelsu-manager/ with KSU_PACKAGE_NAME=build.bytes.temproot) restarts the
 * manager after `late-load` with
 * `am start build.bytes.temproot/me.weishu.kernelsu.ui.MainActivity`.
 *
 * The bundled kernelsu.ko recognizes this APK's signing certificate as the
 * manager identity and grants every app root by default (kernelsu-manager/
 * kernel-allow-all.patch), so there is nothing to allow-list manually here -
 * this screen reports the state and offers a quick su test.
 */
public class MainActivity extends Activity {

    private TextView mStatus;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        int pad = (int) (24 * getResources().getDisplayMetrics().density);
        root.setPadding(pad, pad, pad, pad);

        TextView title = new TextView(this);
        title.setText("KernelSU Manager");
        title.setTextSize(22);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        root.addView(title);

        TextView subtitle = new TextView(this);
        subtitle.setText("Temporary Root (build.bytes.temproot)");
        subtitle.setTextSize(13);
        root.addView(subtitle);

        mStatus = new TextView(this);
        mStatus.setTextSize(14);
        mStatus.setPadding(0, pad, 0, pad);
        root.addView(mStatus);

        Button test = new Button(this);
        test.setText("Test root (su -c id)");
        test.setOnClickListener(v -> runSuTest());
        root.addView(test);

        Button openExploit = new Button(this);
        openExploit.setText("Open Temporary Root exploit screen");
        openExploit.setOnClickListener(v -> {
            Intent i = new Intent();
            i.setClassName(getPackageName(), "build.bytes.temproot.MainActivity");
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(i);
        });
        root.addView(openExploit);

        TextView note = new TextView(this);
        note.setTextSize(13);
        note.setText("Every app gets root by default in this build - an app just\n"
                + "executes `su`, no per-app grant needed. Kernel-enforced denies\n"
                + "still apply to system uids. Everything is cleared by a reboot.");
        note.setPadding(0, pad, 0, 0);
        root.addView(note);

        ScrollView scroll = new ScrollView(this);
        scroll.addView(root);
        setContentView(scroll);
        refresh();
    }

    @Override
    protected void onResume() {
        super.onResume();
        refresh();
    }

    private void refresh() {
        StringBuilder sb = new StringBuilder();
        boolean hooked = new File("/sys/module/kernelsu").exists()
                || new File("/proc/kernelsu").exists();
        sb.append("KernelSU kernel module: ").append(hooked ? "loaded" : "not loaded").append('\n');
        sb.append("Root policy: every app allowed by default\n");
        if (!hooked) {
            sb.append("\nRun the exploit from the Temporary Root screen first;\n")
              .append("this screen is also opened automatically after a successful run.");
        }
        mStatus.setText(sb.toString());
    }

    private void runSuTest() {
        new Thread(() -> {
            String out;
            try {
                Process p = new ProcessBuilder("su", "-c", "id")
                        .redirectErrorStream(true).start();
                BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream()));
                StringBuilder b = new StringBuilder();
                String line;
                while ((line = r.readLine()) != null) b.append(line).append('\n');
                if (!p.waitFor(5, java.util.concurrent.TimeUnit.SECONDS)) {
                    p.destroy();
                    b.append("(timed out)");
                }
                out = b.toString().trim();
            } catch (Exception e) {
                out = "su failed: " + e.getMessage();
            }
            String result = out;
            runOnUiThread(() -> mStatus.setText("su -c id:\n" + result + "\n\n"));
        }).start();
    }
}
