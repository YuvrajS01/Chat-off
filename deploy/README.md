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

To update, repeat steps 1 and 3. To back up the relay, copy the `data` volume; losing it
only loses undelivered messages, because phones publish their keys again when they reconnect.

If nginx keeps access logs globally, check they are off for this hostname.
