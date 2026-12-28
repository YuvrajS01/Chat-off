package io.github.yuvrajs01.tacitly.ring;

import android.app.Notification;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;

/** Carries the notification of a call for as long as it rings. */
public class RingService extends Service {
    // All of this happens on the main thread.
    private static Notification note;
    private static int id;
    private static int starting; // asked for, but not up yet
    private static boolean over; // stopped meanwhile
    private static boolean up;

    private final Handler clock = new Handler(Looper.getMainLooper());

    static boolean rings() {
        return (up || starting > 0) && !over;
    }

    static boolean start(Context c, int id, Notification n) {
        note = n;
        RingService.id = id;
        over = false;
        Intent i = new Intent(c, RingService.class);
        try {
            if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i);
            else c.startService(i);
            starting++;
            return true;
        } catch (Exception e) {
            return false; // Not allowed from the background just now.
        }
    }

    static void stop(Context c) {
        // Android ends the whole app when a service it was promised never shows up.
        if (starting > 0) over = true;
        else c.stopService(new Intent(c, RingService.class));
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        starting = Math.max(0, starting - 1);
        up = true;
        try {
            if (note != null) startForeground(id, note);
        } catch (Exception e) {
            if (note != null && !over) getSystemService(android.app.NotificationManager.class).notify(id, note);
            stopSelf();
            return START_NOT_STICKY;
        }
        clock.removeCallbacksAndMessages(null);
        if (note == null || over && starting == 0) end();
        else clock.postDelayed(this::end, 48_000); // Should nobody tell us that it is over.
        return START_NOT_STICKY;
    }

    private void end() {
        stopForeground(Service.STOP_FOREGROUND_REMOVE);
        stopSelf();
    }

    @Override
    public void onTimeout(int startId) {
        end();
    }

    @Override
    public void onDestroy() {
        up = false;
        clock.removeCallbacksAndMessages(null);
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
