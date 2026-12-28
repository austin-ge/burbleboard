# burbleboard

An SD card image for the Raspberry Pi Zero 2 W. It joins Wi-Fi and shows one web page full screen. No desktop, no logins, no SSH.

## Set up a board

First build `manifest-board.img.xz` (see [Build](#build) below).

1. Open Raspberry Pi Imager. Pick **Raspberry Pi Zero 2 W**, then **Use custom** and choose `manifest-board.img.xz`. If it offers to apply OS customisation settings, say **No**.
2. When it finishes, unplug the card and plug it back in. A drive called **MANIFEST** appears.
3. Open `manifest.txt` on it and fill in `WIFI_NAME`, `WIFI_PASSWORD` and `PAGE_URL`. Save and eject.
4. Put the card in the Pi and power it on.

For the other boards, flash again and copy the same `manifest.txt` onto each card. To change something later, edit that file again; there is no need to reflash.

## Good to know

- Capital letters in the Wi-Fi name matter.
- The Zero 2 W only sees **2.4 GHz** Wi-Fi, using WPA2 or an open network. WPA3-only networks and "click to accept" login pages won't work.
- The page has to open without anyone logging in. Nothing is remembered between restarts.
- When the page can't be shown, the TV says why (wrong password, no Wi-Fi, page not answering).
- If the page is unreachable for about 90 seconds, it is taken down so nobody reads an old manifest. It returns by itself.
- No TV handy, or something wrong? Set `LOG_TO_CARD=yes` in `manifest.txt`, run the board for 6 minutes, then read `boardlog.txt` on the MANIFEST drive. It never contains the Wi-Fi password.
- The card is never written to while running (unless logging is on), so cutting the power is safe.
- It restarts nightly at `RESTART_AT`, and also after a freeze or 15 minutes without Wi-Fi.
- On a real Zero 2 W, booting, Wi-Fi, the browser, and recovery from power and server outages are tested. The picture on a real TV is not tested yet.
- There are no automatic updates. To update, rebuild and reflash.

## Know when a board is down
Each board can report to [Uptime Kuma](https://github.com/louislam/uptime-kuma) once a minute.

1. In Uptime Kuma, add a monitor of type **Push** for each board. Set **Heartbeat Interval** to 120 and **Retries** to 2.
2. Paste its Push URL into `HEARTBEAT_URL` in that board's `manifest.txt`. The board's network must be able to reach Uptime Kuma. Keep the URL private: anyone who has it can send fake reports.
3. If the boards are switched off at night, add a recurring **Maintenance** window for those hours so nobody gets an alert.

Each report says whether the board is showing, with CPU, memory, swap, temperature, Wi-Fi signal and time since power-on. The monitor's response-time graph is really **memory used, in percent**.

## Build

On Debian or Ubuntu, as root (packages needed are listed at the top of the script):

```bash
sudo ./build.sh
```

The image lands in `out/`. `boot/` holds the files on the MANIFEST drive and `overlay/` holds everything added to the base system; the main script is `overlay/usr/lib/manifest/board`.

Keep `boot/manifest.txt` blank in this repo. Your Wi-Fi password belongs only on the SD card.

## License

[MIT](LICENSE) for the files in this repo. Built images also contain Debian and Raspberry Pi software under their own licenses.
