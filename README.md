# VCF offline depot sync

Keeps a VMware Cloud Foundation (VCF) offline depot up to date by running the VCF Download Tool on a weekly schedule. Written for RHEL 9.

The depot is pinned to **VCF 9.1.1**. New 9.1.1 patches are downloaded automatically. Later releases, such as 9.1.2, are not downloaded until someone changes the version in the config.

## Files

| File | Install location | Purpose |
|---|---|---|
| `vcf-depot-sync.sh` | `/usr/local/sbin/vcf-depot-sync` | Runs the downloads |
| `vcf-depot-sync.conf` | `/etc/vcf-depot-sync.conf` | Settings: version, proxy, paths |
| `vcf-depot-sync.service` | `/etc/systemd/system/` | Lets systemd run the script |
| `vcf-depot-sync.timer` | `/etc/systemd/system/` | Starts the service every Sunday, 02:00 to 02:15 |

## What each run does

1. Checks that the tool, activation code and depot folder exist, that no other sync is running, and that enough disk space is free.
2. Downloads the 9.1.1 binaries needed by the VCF Installer (`INSTALL --automated-install`).
3. Downloads the 9.1.1 upgrade and patch binaries (`UPGRADE`).
4. Restores SELinux labels so the web server can read the new files.

Each download is tried up to three times, five minutes apart. If one still fails, the other still runs and the service is marked as failed.

## Requirements

- VCF Download Tool in `/root/vdt9`, preferably 9.1.1 or later. From that version it selects only the latest versions by default; older tools may download much more.
- The tool has been run by hand once as root, so its first-run question about the Customer Experience Improvement Program is already answered.
- A valid activation code in `/root/vdt9/activation-code.txt`.
- An existing depot folder at `/var/www/build`.
- Access to the Broadcom depot through the proxy set in the config.

Before installing, set `PROXY_SERVER` in `vcf-depot-sync.conf` to your own proxy (the repository has a placeholder), and check the paths. If the depot folder differs, also change `RequiresMountsFor=` in `vcf-depot-sync.service`.

## Install

Copy the four files to the depot server and run this from their folder:

```bash
sudo install -m 755 vcf-depot-sync.sh /usr/local/sbin/vcf-depot-sync
sudo install -m 600 vcf-depot-sync.conf /etc/vcf-depot-sync.conf
sudo install -m 644 vcf-depot-sync.service vcf-depot-sync.timer /etc/systemd/system/
sudo restorecon -v /usr/local/sbin/vcf-depot-sync /etc/vcf-depot-sync.conf /etc/systemd/system/vcf-depot-sync.*
sudo systemctl daemon-reload
```

Preview what matches. This downloads nothing:

```bash
sudo /usr/local/sbin/vcf-depot-sync --list
```

Start the first download and follow the log. Ctrl+C closes the log, not the download:

```bash
sudo systemctl start --no-block vcf-depot-sync.service
sudo journalctl -fu vcf-depot-sync.service
```

When the log ends with `All 2 job(s) finished`, turn on the schedule:

```bash
sudo systemctl enable --now vcf-depot-sync.timer
```

## Daily use

| Task | Command |
|---|---|
| Show the next planned run | `systemctl list-timers vcf-depot-sync.timer` |
| Show the last result | `systemctl status vcf-depot-sync.service` |
| Show the log of the last week | `sudo journalctl -u vcf-depot-sync.service --since "7 days ago"` |
| Run a sync now | `sudo systemctl start --no-block vcf-depot-sync.service` |
| Stop the schedule | `sudo systemctl disable --now vcf-depot-sync.timer` |

## Settings

Edit `/etc/vcf-depot-sync.conf`. Changes apply from the next run.

| Setting | Meaning |
|---|---|
| `VDT` | Path to the VCF Download Tool |
| `DEPOT_STORE` | Depot folder |
| `ACTIVATION_CODE_FILE` | File with the activation code on one line |
| `PROXY_SERVER` | Proxy as `host:port`; leave empty for none |
| `SKU` | `VCF` or `VVF` |
| `JOBS` | What to download: version, type and optional extra flags |
| `MIN_FREE_GB` | A run stops before downloading if less than this is free. 200 is an estimate; adjust it to the size of your downloads |
| `ATTEMPTS`, `RETRY_DELAY` | Tries per download, and seconds between them |

## Moving to a newer VCF version

1. Check whether the new release needs a newer VCF Download Tool.
2. Make sure there is disk space for both releases. Old files stay in the depot.
3. Change `9.1.1` to the new version in both `JOBS` lines of the config.
4. Run `sudo /usr/local/sbin/vcf-depot-sync --list` and check the result.
5. Start a sync, or wait for the Sunday run.

## Known limits

- **No cleanup.** Old binaries are never deleted, so the depot keeps growing.
- **No tool updates.** The VCF Download Tool must be updated by hand.
- **No alerts.** Have your monitoring watch for a failed `vcf-depot-sync.service`.
- **Failure detection relies on the tool's exit code.** Broadcom's options page does not describe exit codes, so read the log of the first few runs.
- **`esx download` is not included.** Broadcom reports that this separate command fails behind a proxy in 9.1 ([KB 442226](https://knowledge.broadcom.com/external/article/442226/vcf-download-tool-vcfdt-esx-metadata-or.html)). The workaround is to download the ESX offline bundle by hand and import it:

  ```bash
  sudo /root/vdt9/bin/vcf-download-tool esx import --depot-store /var/www/build --offline-bundle <zip file>
  ```

## Troubleshooting

| Message | What to do |
|---|---|
| `download tool not found` | Check `VDT` in the config |
| `activation code missing or empty` | Check the file set in `ACTIVATION_CODE_FILE` |
| `depot store not found` | Check that the depot folder exists and its disk is mounted |
| `another sync is already running` | Wait for the current run to finish |
| `only ... GB free` | Free up space, or lower `MIN_FREE_GB` if it is set too high |
| `job failed` | Read the tool's own output just before this line in the log |

## Reference

- [VCF Download Tool general options (Broadcom)](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vcf-9-0-and-later/9-1/lifecycle-management/binary-management-for-vmware-cloud-foundation/what-is-the-vcf-download-tool-/vcf-download-tool-general-options.html)

## License

[MIT](LICENSE). This covers the files in this repository, not the VCF Download Tool or the VCF binaries, which fall under Broadcom's own terms.
