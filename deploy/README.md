# Running a relay

You need Docker, a hostname pointing at the server, and these ports open:
443/tcp (your web server), 3478/tcp and udp, and 49160–49260/udp (calls).

1. Build the web app on your own machine, not the server: `cd app && ./tool/build_web.sh`,
   then copy the repository, including `app/build/web`, to the server.
2. `cd deploy && cp .env.example .env` and fill it in.
3. `docker compose up -d --build`
4. Add `Caddyfile` or `nginx.conf` to your existing web server and reload it.
5. `curl https://your-domain/health` should print `ok`.

## With Coolify

Coolify's own proxy forwards the hostname, so steps 2 to 4 are one command from your machine:
`./push.sh root@server chat.example.com 203.0.113.10` (the last part is the server's public IP).
Run it again to update. Everything lives in `/opt/tacitly`; the join code is in `deploy/.env` there.
It runs beside Coolify's apps and does not appear in Coolify's dashboard.

## Later

To update, repeat steps 1 and 3.

**Updates for Android.** “Check for updates” in the app asks this server. To have something to offer, build the Android app after the
web app, then add it: `RELAY=https://chat.example.com ./tool/build_apk.sh && ./tool/offer_update.sh notes.txt`, both in `app`. Each line
of `notes.txt` is shown as one thing that is new. Both land in `app/build/web/app`, which is copied along with the rest. Raise the
version in `app/pubspec.yaml` and `app/lib/core/update.dart` first, and always sign with the same key, or phones refuse the update.
Anyone who knows the address of your server can download the app, but not join without the code.

**Backups.** Stop the relay before copying the `data` volume, because a copy of a database in use can be
broken: `docker compose stop relay`, copy, `docker compose start relay`. Losing the volume loses
undelivered messages and files. Phones sign up again by themselves if the join code is still the same,
but background notifications only return once each person has opened the app.

**Removing someone.** A new join code only stops new people. To remove an account and keep it out:

    docker compose exec relay /tacitly-server -remove-user THEIR_USER_ID

The user id is the part of their invite link after `#`, up to the first dot. They are disconnected within ten minutes.
`-allow-user` undoes it.

**Invite links that open in the app.** Android checks with your server that it trusts the app. The official app is trusted
already, but it only claims the address it was built with. For your own build, use `app/tool/build_apk.sh` with your address, and set
`APP_CERT` in `deploy/.env` to the SHA-256 of your signing certificate, which `apksigner verify --print-certs` prints.

**Limits.** Defaults suit a small server and can be changed in `compose.yaml`: `TACITLY_QUEUE_QUOTA_MB` (2048)
for waiting messages, `TACITLY_BLOB_QUOTA_MB` (10240) for files, `TACITLY_MAX_BLOB_MB` (100) for one file, and
`TACITLY_MIN_FREE_MB` (256), the free disk space below which nothing new is accepted.

**Firewall.** The call relay can send UDP to this server's own public address. If other UDP services
listen there, close them to it, for example:
`iptables -I INPUT -i lo -p udp -d YOUR_IP -m multiport ! --dports 3478,49160:49260 -j DROP`.

If nginx keeps access logs globally, check they are off for this hostname.
