package io.github.yuvrajs01.tacitly.ring;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.media.AudioAttributes;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import androidx.annotation.NonNull;
import androidx.core.app.NotificationCompat;
import androidx.core.app.Person;
import androidx.core.app.RemoteInput;
import androidx.core.graphics.drawable.IconCompat;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.util.List;

/** Shows a call that rings, and takes it away again. */
public class RingPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
    // One for each ringtone, as Android lets no app change that of a channel. The
    // second of each pair rings without a banner over our own screen.
    private static final String[] PHONE = {"calls", "calls_open"}, OWN = {"calls_tacitly", "calls_tacitly_open"};
    private static final long[] SHAKE = {0, 900, 700, 900, 700};

    // How flutter_local_notifications marks taps, so that they arrive in the
    // same place as those on other notifications. Look at these when updating it.
    private static final String TAPS = "com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver";
    private static final String TAPPED = TAPS + ".ACTION_TAPPED";
    private static final String INPUT = "FlutterLocalNotificationsPluginInputResult";

    private Context context;
    private MethodChannel channel;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding b) {
        context = b.getApplicationContext();
        channel = new MethodChannel(b.getBinaryMessenger(), "tacitly/ring");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding b) {
        channel.setMethodCallHandler(null);
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        switch (call.method) {
            case "show":
                try {
                    int id = call.argument("id");
                    Notification n = build(call, id);
                    // Android lets a closed app stand still ten seconds after waking it. As
                    // a service we keep listening, so the ringing ends when they give up.
                    if (!RingService.start(context, id, n)) {
                        context.getSystemService(NotificationManager.class).notify(id, n);
                    }
                    result.success(true);
                } catch (Exception e) {
                    result.success(false);
                }
                break;
            case "mayLightUp":
                result.success(Build.VERSION.SDK_INT < 34 || context.getSystemService(NotificationManager.class).canUseFullScreenIntent());
                break;
            case "askLightUp":
                try {
                    context.startActivity(new Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,
                        Uri.parse("package:" + context.getPackageName())).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                    result.success(true);
                } catch (Exception e) {
                    result.success(false);
                }
                break;
            case "stop":
                RingService.stop(context);
                result.success(null);
                break;
            default:
                result.notImplemented();
        }
    }

    private Notification build(MethodCall call, int id) {
        boolean own = Boolean.TRUE.equals(call.argument("own"));
        // By its name: the number behind it changes from one version to the next.
        Uri sound = own ? Uri.parse("android.resource://" + context.getPackageName() + "/raw/" + context.getResources().getResourceEntryName(R.raw.tacitly_ring))
            : Settings.System.DEFAULT_RINGTONE_URI;
        // One that rings already stays as it is, or its tune would start anew.
        boolean front = Boolean.TRUE.equals(call.argument("shown")) && !RingService.rings();
        String channel = (own ? OWN : PHONE)[front ? 1 : 0];
        if (Build.VERSION.SDK_INT >= 26) {
            // Changes nothing about it once it is there, so people's own choices stay.
            NotificationChannel c = new NotificationChannel(channel, front ? "Calls while Tacitly is open" : "Calls",
                front ? NotificationManager.IMPORTANCE_DEFAULT : NotificationManager.IMPORTANCE_HIGH);
            c.setSound(sound, new AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build());
            c.enableVibration(true);
            c.setVibrationPattern(SHAKE);
            NotificationManager m = context.getSystemService(NotificationManager.class);
            m.createNotificationChannel(c);
            // Only those in use, or Android's settings would list each of them twice.
            for (String old : own ? PHONE : OWN) m.deleteNotificationChannel(old);
        }
        String name = call.argument("name"), body = call.argument("body"), payload = call.argument("payload");
        String note = call.argument("note"), chat = call.argument("chat");
        boolean video = Boolean.TRUE.equals(call.argument("video"));

        Person.Builder who = new Person.Builder().setName(name).setImportant(true);
        Bitmap face = face(call);
        if (face != null) who.setIcon(IconCompat.createWithBitmap(face));

        PendingIntent open = open(id, 0, payload, null);
        NotificationCompat.CallStyle style = NotificationCompat.CallStyle
            .forIncomingCall(who.build(), tap(id, 1, payload, "decline", false), open(id, 2, payload, "answer"))
            .setIsVideo(video);
        if (note != null) style.setVerificationText(note);

        NotificationCompat.Builder b = new NotificationCompat.Builder(context, channel)
            .setSmallIcon(icon())
            .setContentTitle(name)
            .setContentText(body)
            .setStyle(style)
            .setContentIntent(open)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(front ? NotificationCompat.PRIORITY_DEFAULT : NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setSound(sound, android.media.AudioManager.STREAM_RING)
            .setVibrate(SHAKE)
            .setOngoing(true)
            // Opening the app shows it again, which must not start the tune anew.
            .setOnlyAlertOnce(true)
            .setTimeoutAfter(45_000);
        if (!front) b.setFullScreenIntent(open, true);
        if (chat != null) {
            List<String> replies = call.argument("replies");
            b.addAction(new NotificationCompat.Action.Builder(0, "Message", tap(id, 3, chat, "say", true))
                .addRemoteInput(new RemoteInput.Builder(INPUT).setLabel("Decline and say")
                    .setChoices(replies == null ? null : replies.toArray(new CharSequence[0])).build())
                .setAllowGeneratedReplies(false)
                .build());
        }
        Notification n = b.build();
        n.flags |= Notification.FLAG_INSISTENT; // Keep ringing until answered or cancelled.
        return n;
    }

    private Intent mark(Intent i, int id, String payload, String action) {
        i.putExtra("notificationId", id).putExtra("payload", payload);
        // Taken away by the app, once it has dealt with the call.
        if (action != null) i.putExtra("actionId", action).putExtra("cancelNotification", false);
        return i;
    }

    private PendingIntent open(int id, int n, String payload, String action) {
        Intent i = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
        i.setAction(action == null ? "SELECT_NOTIFICATION" : "SELECT_FOREGROUND_NOTIFICATION");
        return PendingIntent.getActivity(context, 7300 + n, mark(i, id, payload, action),
            PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    private PendingIntent tap(int id, int n, String payload, String action, boolean text) {
        Intent i = new Intent(TAPPED).setClassName(context, TAPS);
        // Android puts the text in, so that one may be changed. It names its receiver.
        int may = !text ? PendingIntent.FLAG_IMMUTABLE : Build.VERSION.SDK_INT >= 31 ? PendingIntent.FLAG_MUTABLE : 0;
        return PendingIntent.getBroadcast(context, 7300 + n, mark(i, id, payload, action),
            PendingIntent.FLAG_UPDATE_CURRENT | may);
    }

    private int icon() {
        int i = context.getResources().getIdentifier("ic_stat_tacitly", "drawable", context.getPackageName());
        return i != 0 ? i : context.getApplicationInfo().icon;
    }

    /** Their photo in a circle, or their first letter on a soft colour. */
    private Bitmap face(MethodCall call) {
        int size = Math.round(64 * context.getResources().getDisplayMetrics().density);
        float half = size / 2f;
        Bitmap out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas on = new Canvas(out);
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        byte[] photo = call.argument("photo");
        Bitmap in = photo == null ? null : BitmapFactory.decodeByteArray(photo, 0, photo.length);
        if (in != null) {
            float k = size / (float) Math.min(in.getWidth(), in.getHeight());
            Matrix fit = new Matrix();
            fit.setScale(k, k);
            fit.postTranslate((size - in.getWidth() * k) / 2, (size - in.getHeight() * k) / 2);
            BitmapShader s = new BitmapShader(in, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP);
            s.setLocalMatrix(fit);
            p.setShader(s);
            on.drawCircle(half, half, half, p);
            return out;
        }
        String letter = call.argument("letter");
        if (letter == null || letter.isEmpty()) return null;
        p.setColor(((Number) call.argument("back")).intValue());
        on.drawCircle(half, half, half, p);
        p.setColor(((Number) call.argument("front")).intValue());
        p.setTextAlign(Paint.Align.CENTER);
        p.setTypeface(Typeface.DEFAULT_BOLD);
        p.setTextSize(size * .44f);
        on.drawText(letter, half, half - (p.ascent() + p.descent()) / 2, p);
        return out;
    }
}
