# v0.7.3

- **Instant apply for all local WebUI settings.** Settings that do not need a
  network fetch now take effect immediately when changed in the WebUI (when
  KeepStrong is enabled), without running a full Sync:
  - **TEESimulator mode** and **Security patch** rewrite TEESimulator's
    `config.json` (plus `sync_patch.sh` for patch) and run `killpi.sh`.
  - **Extra target apps** and **Auto-target all apps** update TEESimulator's
    `config.json` and HMA-OSS (if enabled) live.
  - **Extra apps to hide** and turning **Manage HMA-OSS** on merge into HMA-OSS
    immediately.
  - Turning **Re-assert PIF flags**, **Spoof boot state**, or **Spoof patch
    props** on applies immediately (`killpi.sh` for PIF flags; turning the prop
    toggles off notes that a reboot restores original ROM props).

# v0.7.2

- **Vending fingerprint moved to Advanced & applied immediately.** Moved the
  **Vending fingerprint** field under Configuration → Advanced with a cleaner
  hint, and tapping **Apply vending print** now writes `custom.pif.prop` and
  runs PlayIntegrityFork's `killpi.sh` immediately without needing a full Sync.
  Clearing the field back to `auto` immediately reverts `spoofVendingFinger` to
  the SDK default (`1` on A13+ / `0` on ≤A12) while normal syncs continue to
  preserve any custom value set manually in PIFork.

# v0.7.1

- **Custom Vending fingerprint (`spoofVendingFinger`).** Added `vending_fingerprint`
  (WebUI → Configuration → Vending fingerprint) so you can set Play Store's
  `spoofVendingFinger` to your device's official stock fingerprint (e.g.
  `Nothing/Pong/...`), `0` (ROM fingerprint), `1` (PIF fingerprint), or leave it
  on `auto` — which now preserves any custom fingerprint already set in PIFork's
  `custom.pif.prop` instead of resetting it to `1`. Switched PIF flag updates in
  `pif_sync.sh` and `pif_beta.sh` to atomic, metacharacter-safe writes.
- **Fix literal `\n` comments in `custom.pif.prop`.** `sync.sh` now disables
  BusyBox `standalone` mode and runs PIFork's `autopif4.sh` / `action.sh`
  explicitly through `/system/bin/sh` (`mksh`) so `autopif4.sh`'s footer comments
  (`Canary Released` / `Estimated Expiry`) write real newlines instead of literal
  `\n`. `pif_sync.sh` also repairs any existing literal `\n#` comment lines in
  `custom.pif.prop`.

# v0.7.0

- **Keybox certificate validity & dead-mirror skipping.** `keybox_check.sh` now
  parses X.509 `notBefore`/`notAfter` dates across the chain (ignoring expired
  self-signed root anchors) and handles minified single-line XML keyboxes.
  `keybox_fetch.sh` probes each endpoint and skips expired, revoked, or AOSP
  keyboxes so fallback endpoints are tried instead of overwriting a working
  keybox. (Method adapted from Specter.)
- **Direct PlayIntegrityFork `autopif4.sh` invocation.** Calls `autopif4.sh`
  directly (honoring `skipmatchdevice`) instead of `action.sh`, which now opens
  a WebUI without fetching on Magisk and sleeps 20s on APatch.
- **WebUI synced with PlayIntegrityFork.** Added `/internal/insets.css` 4-edge
  safe-area insets for KernelSU/WebUI X, Monet dynamic colors with a tri-state
  Auto / Light / Dark theme toggle, flexbox fullscreen Output, and the Output
  header expand fix. Fixed `#checkKb` and status pills for `AOSP` and expired
  keyboxes, clamped refresh interval to the 300s floor, and made list saves
  atomic.
- **HMA-OSS ownership & whitelist safety.** Moves the config backup out of
  HMA-OSS's directory to `/data/adb/keepstrong/hma_config.bak` and ensures
  `system:system` (`1000:1000`) ownership + `0600` mode + `restorecon` after
  in-place writes (HMA-OSS #158). Preserves user-configured whitelist apps,
  handles spaced empty arrays, and accepts TEESimulator `package@user` targets.
- **Reliability & bug fixes.** Atomic metacharacter-safe `ks_set`/`st_set`,
  hard wall-clock `timeout` caps on downloads (from AlwaysStrong), atomic
  `mkdir` sync lock to serialize overlapping boot/hourly/Action runs, single
  TEESimulator config write per sync, active A/B slot `vbmeta` hashing,
  respecting `spoof_boot_state=0` for `ro.boot.vbmeta.*` props, live
  `spoof_patch_props` updates on Action, `pif_beta.sh` scratch cleanup + Pixel
  11 codenames, and auto-chmod of all module scripts in `customize.sh`.

# v0.6.9

- **Cut-off keybox downloads are rejected.** A download that stopped partway
  still started like a keybox and could replace a working one; a keybox must now
  end with its closing tag. (From AlwaysStrong.)
- **AOSP test keybox detected.** The public placeholder keybox that TEESimulator
  and Tricky Store ship is valid and never revoked, but never gives STRONG.
  Sync and the WebUI now flag it ("AOSP test key"), and an endpoint serving it is
  skipped. (From Specter.)
- **TEESimulator's config is only rewritten when it changes.** Every write made
  its daemon reload, even when nothing was different; a new keybox still
  triggers the write, since that's how TEESimulator picks it up. (From AlwaysStrong.)

# v0.6.8

- **Beta / Canary toggle.** New Fingerprint source setting (WebUI → Configuration,
  `pif_source`). `canary` (default) runs PlayIntegrityFork's own fetch as before.
  `beta` fetches the newest Pixel Beta print instead: the exact fingerprint and
  security patch are read from the first few KB of the Beta OTA zip and installed
  through PIFork's own `migrate.sh`, keeping your spoof flags (the old file is kept
  as `custom.pif.prop.bak`). `beta_device` picks the device: empty = random,
  `match` = this phone, or a codename such as `tangorpro` / `grizzly`.
- **Force a security patch.** New `security_patch` setting (WebUI → Configuration →
  Security patch). `auto` (default) keeps using the patch of PlayIntegrityFork's
  fingerprint. A date (`YYYY-MM-DD`) is used instead and written into PIFork's
  `custom.pif.prop` as well, so the patch Build reports and the one TEESimulator
  attests stay equal. Invalid dates are rejected.

# v0.6.7

- **Fetch keybox now removed** from the WebUI; Sync fetches the keybox.
- **Keybox fetch and revocation check no longer depend on ping.** Networks that
  block ping (some Wi-Fi and carriers) made them give up with "no network"
  even though downloads worked.
- **HMA-OSS:** picks the newest `hide_my_applist_*` folder if a reinstall left
  an old one behind, and keeps the hidden apps themselves (root managers, HMA)
  out of the scope.
- Fingerprint values are cleaned before going into TEESimulator's config, so a
  stray quote or backslash can't break it.
- The refresh interval can't go below 5 minutes (0 used to loop nonstop).
- README and comments brought up to date.

# v0.6.6

- **TEESimulator mode is a two-way toggle** (Generation / Patch) like
  PlayIntegrityFork's AutoPIF mode, with a line under it explaining the
  selected mode. It replaces the dropdown.

# v0.6.5

- WebUI follows PlayIntegrityFork's layout more closely:
  - The Sync card has **Sync now** on the left and **Check revocation** on the
    right, like PIFork's Generate / Kill PI Processes.
  - **View log is gone.** Opening Output shows the log until a button prints
    something.
  - All toggles live in one **Configuration** section, with the prop spoofing
    ones under an **Advanced** heading inside it.
  - "HMA-OSS — extra apps to hide" is now just **Extra apps to hide**.

# v0.6.4

- **WebUI laid out like PlayIntegrityFork's:**
  - Header has the theme toggle (remembered) and a refresh button.
  - Stack stays open at the top, followed by a Sync card with **Sync now** and
    **View log**.
  - Keybox endpoints, Toggles, Advanced, Extra target apps and HMA-OSS are
    collapsed sections with lighter titles.
  - Output is its own collapsible section at the bottom, with a fullscreen
    button; any button that prints opens it.

# v0.6.3

- **WebUI sections collapse**, like PlayIntegrityFork's: tap a section title to
  open or close it. Stack, Keybox endpoints and Run start open; the rest start
  closed, and your choice is remembered.
- **View log fixed.** The log is cleaned of control characters before it is
  sent to the page, says where it is when there is none yet, and any error now
  shows in the output box instead of the button silently doing nothing. Every
  Run button opens the Run section so you see the output.
- The log is now kept under ~256 KB (newest 1000 lines), so the hourly loop
  can't grow it forever.

# v0.6.2

- The Action log no longer prints the `stack:` line; the status lines at the
  top (PlayIntegrityFork / TEESimulator / HMA-OSS: installed) already say it.

# v0.6.1

- **Only the STRONG flags are touched.** KeepStrong now sets just `spoofBuild=1`,
  `spoofProps=1` and `spoofVendingFinger` (1 on SDK 33+, 0 on SDK 32 and older).
  Every other PIFork flag (spoofProvider, spoofSignature, spoofVendingSdk, ...)
  is left exactly as PIFork wrote it.
- **Only the `playintegrityfork` id.** The legacy `playintegrityfix` folder is
  no longer looked at.
- Status shows **PlayIntegrityFork: installed** instead of the internal "fork".
- Small cleanups in keybox_fetch.sh (stale comment, unused counter).

# v0.6.0

- **PIFork only.** Dropped PlayIntegrityFix / inject-s support. KeepStrong now
  drives osm0sis PlayIntegrityFork only, identified by module name + author (not
  just the directory id), reads only its `custom.pif.prop`, and treats anything
  else as not installed instead of running its scripts.
- **Security patch comes from PIFork.** The attested patch is read from
  `ro.build.version.security_patch` (falling back to `SECURITY_PATCH`) in
  `custom.pif.prop` — the exact value PIFork spoofs into Build — and the device's
  own patch is no longer used as a fallback. TEESimulator's `patchLevel` uses the
  same helper, so system/vendor/boot stay in lockstep with Build.
- **Restart via PIFork `killpi.sh`.** The end-of-sync bounce now runs PIFork's
  own `killpi.sh` (DroidGuard + Play Store); the internal `killall` fallback is
  gone. It runs once, at the end of the pipeline.
- README documents the exact STRONG flag set KeepStrong re-asserts.

# v0.5.0

- **Keybox revocation check.** After fetching, KeepStrong parses the keybox's
  leaf-certificate serial (ASN.1 in busybox-safe awk, no openssl) and checks it
  against Google's attestation revocation list. A revoked/expired keybox never
  reaches STRONG, so Action and the WebUI now flag it loudly instead of leaving
  you guessing. WebUI shows a Revocation pill + serial and a "Check revocation
  now" button; the list is cached 6h. (Method from Specter.)

# v0.4.0

- **Everything on by default + public mirrors seeded.** A fresh install enables
  every feature and pre-seeds the public keybox mirrors (rawbin.dpejoh.com +
  evoker.qzz.io) into keybox.urls, so it can reach STRONG out of the box; put
  your own endpoint above them in the WebUI. Prop-spoof toggles are now on too.
- **Verbose Action.** The Action button / WebUI sync now print a header for every
  step ([1/6]..[6/6]) with per-step detail, so you can see exactly what is
  running instead of a silent screen.
- **Upgrade-safe config.** New settings are merged into an existing config on
  update without clobbering your choices (so hot-updates keep your settings).
- Audit fixes: corrected a root-manager package typo in the HMA hide-list
  (huskydg), and made the Xposed-exclusion match full lines instead of a fragile
  word match.

# v0.3.0

- **Hot install — no reboot on update.** Flashing a new version over an existing
  one now applies live: the installer swaps the update into the live dir and
  re-runs the full pipeline immediately. Delegates to native hot install (ksud /
  mountify) when present, else a safe swap-with-rollback. First install still
  reboots as normal. (Adapted from Specter.) Dropped the empty sepolicy.rule so
  the module is unambiguously userspace-only and hot-installable.

# v0.2.1

- **Auto-target every user app.** Like AlwaysStrong/Specter, both TEESimulator
  and HMA-OSS now target every installed user app (`pm list packages -3`) plus
  the Play Integrity core, so new installs are covered automatically. Xposed /
  LSPosed managers are excluded (attesting through a hooked process breaks
  STRONG). Toggle `auto_target` (WebUI "Auto-target all apps").
- Confirmed the Action button runs PlayIntegrityFork's own `action.sh` first.

# v0.2.0

Aligned to the latest TEESimulator, one-tap full pipeline, and HMA-OSS config.

- **Latest TEESimulator format.** `mode` is configurable (generation/patch, auto-fallback); osVersion now mirrors the PIF Android release; security patch matches the PIF key on all three partitions; `overrides.json` uses the current field names.
- **Action does everything.** The Action button now also runs PlayIntegrityFork's own fetch (action.sh / autopif4.sh) so Build is fresh before mirroring — one tap: PIF fetch -> keybox -> targets -> patch -> TEESimulator -> HMA -> restart. Hourly skips the PIF fetch to avoid churn.
- **HMA-OSS config.** Merges a managed hide template into your EXISTING HMA-OSS config (preserving your templates, scope and configVersion, backing it up first). Brace-aware merger bails safely if it can't parse. Extra hide packages in hma_hide.list / the WebUI.
- **WebUI** gains the Run-PIF-action and Manage-HMA toggles, a TEESimulator mode selector, and an HMA hide-list editor. Every button tested.

Still untested on a device — the on-device STRONG result is the one thing left to confirm.

# v0.1.2

Leaner, less intrusive — stops stepping on your other modules.

- **Zero system props by default.** `spoof_boot_state` and `spoof_patch_props`
  are now OFF — PlayIntegrityFork already spoofs the locked/verified-boot and
  patch props, so KeepStrong no longer duplicates (and fights) that. Enable
  either only if PIF isn't covering it on your device.
- Trimmed the optional boot-prop set to a minimal core; dropped the broad
  build.tags/build.type sweeps across every partition (PIF's job).
- Gentler GMS restart: kills DroidGuard + force-stops the Play Store, no more
  `pm clear` wiping your Play Store login on every sync.
- Added a "Footprint" section to the README spelling out exactly what it touches.

# v0.1.1

- Keybox endpoints are now a **list**, tried in order with fallback — put yours
  first and add mirrors below for when it drops. WebUI has a multi-line editor
  and a one-tap "+ Public mirrors" button (AlwaysStrong + Specter keybox URLs).
- Stored in /data/adb/keepstrong/keybox.urls (one URL per line); the old single
  keybox_url value still works and is appended.

# v0.1.0

First release. Bring-your-own STRONG orchestrator — bundles nothing, drives your
own PlayIntegrityFork + JingMatrix TEESimulator (+ optional HMA-OSS).

- Detects PlayIntegrityFork (`playintegrityfork`, legacy `playintegrityfix`) and TEESimulator (`teesim`).
- Mirrors the PIF Pixel identity + security patch into TEESimulator's config.
- Writes `overrides.json` to force a locked/Verified root of trust.
- Re-asserts Fork's STRONG spoof flags (version-aware).
- Fetches your keybox from a configurable endpoint (raw or base64 XML).
- KernelSU/APatch WebUI: status, toggles, keybox URL, target apps, sync, logs.
- Boot + hourly refresh. Disables no other module.

Untested on-device at release — check `/data/adb/keepstrong/logs/keepstrong.log`.
