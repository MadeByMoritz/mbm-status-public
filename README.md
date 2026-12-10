<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/madebymoritz-dunkel.svg">
    <img src="assets/madebymoritz-hell.svg" alt="made by moritz" width="520">
  </picture>
</p>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="assets/layernx-dunkel.svg"><img src="assets/layernx-hell.svg" alt="LayerNX" height="26"></picture>
  &nbsp;&nbsp;&nbsp;
  <picture><source media="(prefers-color-scheme: dark)" srcset="assets/moritzsoft-dunkel.svg"><img src="assets/moritzsoft-hell.svg" alt="Moritzsoft" height="26"></picture>
  &nbsp;&nbsp;&nbsp;
  <picture><source media="(prefers-color-scheme: dark)" srcset="assets/moritzlabs-dunkel.svg"><img src="assets/moritzlabs-hell.svg" alt="MoritzLabs" height="26"></picture>
  &nbsp;&nbsp;&nbsp;
  <picture><source media="(prefers-color-scheme: dark)" srcset="assets/343im-dunkel.svg"><img src="assets/343im-hell.svg" alt="343.im" height="26"></picture>
</p>

<h1 align="center">mbm-status – Clients</h1>

<p align="center">
  Skripte, mit denen Server und systemd-Dienste ihren Status an
  <a href="https://status.madebymoritz.de">status.madebymoritz.de</a> melden.<br>
  Hier liegt nur, was ein Client braucht. Das Status-Panel selbst ist nicht Teil dieses Repos.
</p>

---

## Server überwachen

```bash
curl -fsSLO https://raw.githubusercontent.com/MadeByMoritz/mbm-status-public/main/install-client-server.sh && sudo bash install-client-server.sh
```

Gefragt wird nur die **Adresse des Status-Panels**: IP-Adresse (z. B. `203.0.113.10`) oder Domain
(z. B. `status.madebymoritz.de`). Enter. Danach den Server im Panel **bestätigen** (siehe unten) – ab dann meldet er sich
alle 30 Sekunden.

## systemd-Dienst überwachen

```bash
curl -fsSLO https://raw.githubusercontent.com/MadeByMoritz/mbm-status-public/main/install-client-service.sh && sudo bash install-client-service.sh
```

Fragt zusätzlich nach dem Namen des Dienstes, so wie bei `systemctl status NAME` (z. B. `moritzsoft-website`).
Für weitere Dienste einfach noch einmal ausführen. Fehlt der Agent, wird er gleich mit eingerichtet.

Ohne Rückfragen: `sudo bash install-client-service.sh --panel status.madebymoritz.de --dienst moritzsoft-website`

## Danach: im Panel bestätigen

Weil diese Skripte öffentlich sind, kann sich jeder anmelden – angenommen wird aber nur, was im Panel **bestätigt** wird:

1. Der neue Server erscheint im Panel unter **Server und Dienste → Wartet auf Bestätigung** (Hostname, IP, System, Dienste).
2. **Innerhalb von 10 Minuten „Bestätigen“** – sonst werden Hostname und IP gesperrt. Gesperrte Server werden abgelehnt,
   auch mit neuem Schlüssel; der Agent fragt dann nur noch alle 5 Minuten.
3. **Freigeben:** im Panel Hostname oder IP eingeben. Das hebt die Sperre auf und lässt die nächste Anmeldung ohne
   Bestätigung zu – das geht auch schon vor der Installation.

Unbestätigte Server bekommen keine Monitore, sind nie öffentlich und lösen keine Benachrichtigung aus.
Nach dem Bestätigen: Namen vergeben, auf eine Seite ziehen und einschalten (neue Monitore sind nie automatisch öffentlich).

Nichts zu tun bei: IP-Wechsel des Servers, Neustart, neu gestarteten oder abgestürzten Diensten, Neustart des Panels.
Der Agent erkennt sich am Hostnamen und an seinem eigenen Schlüssel und meldet sich von selbst wieder.
Wird ein Server neu aufgesetzt (gleicher Hostname, gleiche IP), übernimmt er seinen alten Eintrag samt Verlauf automatisch.

| Befehl | Wirkung |
|---|---|
| `sudo mbm-status-agent-update` | sofort aktualisieren (`update.sh`), Einstellungen bleiben |
| `sudo mbm-status-agent-dienste` | überwachte Dienste anzeigen |
| `sudo mbm-status-agent-dienste hinzufuegen NAME` | Dienst dazunehmen (gilt sofort, ohne Neustart) |
| `sudo mbm-status-agent-dienste entfernen NAME` | Dienst nicht mehr melden |
| `systemctl status mbm-status-agent` | läuft der Agent? |
| `journalctl -u mbm-status-agent -n 20` | was meldet er? (nur Änderungen, keine Zeile alle 30 Sekunden) |
| `sudo bash /opt/mbm-status-agent/uninstall.sh` | alles wieder entfernen |

## Updates

Jeder Client holt sich **einmal pro Woche** (Sonntagnacht, zufällig verteilt) selbst die neueste Version – aber nur,
wenn die **Signatur** von `SHA256SUMS` zum Release-Schlüssel von Made by Moritz passt und jede Datei ihre Prüfsumme hat.
Sonst passiert nichts. Abschalten: `sudo bash /opt/mbm-status-agent/install-client-server.sh --update --ohne-auto-update`.

## Was gemeldet wird

| Wert | öffentlich sichtbar |
|---|---|
| läuft / läuft nicht, seit wann (Uptime) | ja |
| Zustand der gewählten systemd-Dienste und seit wann sie laufen | ja |
| Hostname | nur der Name, den du im Panel vergibst |
| CPU, RAM, Platte (`/`), Last, Betriebssystem, Kernel | nein, nur in der Verwaltung |

Sonst nichts: keine Prozesslisten, keine Dateien, keine Logs, keine Benutzer.

## Sicherheit

* **Signiert statt Passwort:** Jeder Server erzeugt beim ersten Start einen eigenen Ed25519-Schlüssel
  (`/var/lib/mbm-status-agent/key`, nur für den Agent lesbar) und signiert jede Meldung. Über die Leitung geht
  nie ein Geheimnis – auch nicht bei reinem HTTP auf die IP. Fälschen, Wiederholen (Zeitstempel muss steigen)
  oder einen laufenden Server übernehmen ist nicht möglich.
* **Signiert und geprüft:** `SHA256SUMS` deckt Skripte und Agent ab und ist mit dem Ed25519-Release-Schlüssel signiert
  (`SHA256SUMS.sig`, öffentlicher Schlüssel `mbm-status-release.pub.pem`, auch im Agent eingebaut). Installiert und
  aktualisiert wird nur bei gültiger Signatur und passenden Prüfsummen.
* **Wenig Rechte:** eigener Systembenutzer `mbm-status-agent` (Fallback ohne D-Bus: root ohne jede Capability),
  System schreibgeschützt, `/home`, `/root`, SSH-Schlüssel und Passwortdateien unsichtbar, nur Netzwerk und
  `systemctl show`, höchstens 32 MB RAM.
* **Klein:** eine Datei in Rust, ca. 2 MB, ca. 2–3 MB RAM, ein Thread; fragt alle 30 Sekunden ab und schläft dazwischen.
* **Dauerlast:** Liegen CPU, RAM oder Platte länger über der Grenze, meldet das Panel das (SMS über mbm-sms, wenn eingerichtet).

## Voraussetzungen

Linux mit systemd (Debian 12/13, Ubuntu 22.04+, Fedora …), x86_64 oder aarch64, `curl`.

## Dateien

```
install-client-server.sh   Server überwachen
install-client-service.sh  systemd-Dienst überwachen (gleiches Skript, fragt nach dem Dienst)
update.sh                  neueste Version holen
uninstall.sh               entfernen
bin/                       mbm-status-agent für x86_64 und aarch64
SHA256SUMS, SHA256SUMS.sig Prüfsummen aller Dateien + Signatur
mbm-status-release.pub.pem öffentlicher Release-Schlüssel
assets/                    Logos für diese Seite
```

---

<p align="center">© Made by Moritz / Moritz Eckhard Nickel · Logos aus Styleguide-for-all, alle Rechte vorbehalten.</p>
